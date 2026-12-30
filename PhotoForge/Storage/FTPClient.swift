import Foundation

/// A deliberately small FTP / FTPS client: one control connection, passive data
/// connections, binary transfers. Supports plain FTP, Explicit FTPS (`AUTH TLS`),
/// and Implicit FTPS using `URLSessionStreamTask`.
final class FTPClient {
    private let host: String
    private let port: UInt16
    private let username: String
    private let password: String
    private let tlsMode: FTPTLSMode
    private let operationLock = FTPAsyncLock()
    private var session: URLSession?
    private var control: FTPSocket?
    private var serverHost: String
    private var supportsMLSD: Bool?

    private static let dateLock = NSLock()
    private static let machineDateFormatters: [DateFormatter] = ["yyyyMMddHHmmss.SSS", "yyyyMMddHHmmss"].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }
    private static let unixDateFormatters: [DateFormatter] = ["MMM d HH:mm", "MMM d yyyy"].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    init(host: String,
         port: UInt16,
         username: String,
         password: String,
         tlsMode: FTPTLSMode = .none) {
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.tlsMode = tlsMode
        self.serverHost = host
    }

    func connect() async throws {
        try await withExclusiveAccess {
            try await connectUnlocked()
        }
    }

    private func ensureSession() -> URLSession {
        if let session { return session }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        let created = URLSession(configuration: configuration)
        session = created
        return created
    }

    private func connectUnlocked() async throws {
        guard control == nil else { return }
        let activeSession = ensureSession()
        let socket = FTPSocket(
            session: activeSession,
            host: host,
            port: port,
            startWithTLS: tlsMode == .implicitTLS
        )
        try await socket.start()
        control = socket
        do {
            _ = try await readReply()
            if tlsMode == .explicitTLS {
                _ = try await command("AUTH TLS", expecting: 234...234)
                socket.upgradeToTLS()
            }
            let user = try await command("USER \(username)", expecting: 230...331)
            if user.0 == 331 {
                _ = try await command("PASS \(password)", expecting: 230...332)
            }
            if tlsMode != .none {
                _ = try await command("PBSZ 0")
                _ = try await command("PROT P")
            }
            _ = try await command("TYPE I")
        } catch {
            socket.close()
            control = nil
            throw error
        }
    }

    func disconnect() async {
        try? await withExclusiveAccess {
            disconnectUnlocked()
        }
    }

    /// Single-flight recovery for Shoot Health. The caller's operation gate must
    /// not overlap another request while this socket/session is replaced.
    func reconnect() async throws {
        try await withExclusiveAccess {
            disconnectUnlocked()
            try Task.checkCancellation()
            try await connectUnlocked()
        }
    }

    private func disconnectUnlocked() {
        if let socket = control {
            socket.close()
        }
        control = nil
        supportsMLSD = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func withExclusiveAccess<T>(_ operation: () async throws -> T) async throws -> T {
        try await operationLock.acquire()
        do {
            let result = try await operation()
            await operationLock.release()
            return result
        } catch {
            await operationLock.release()
            throw error
        }
    }

    // MARK: - Commands

    private func sendLine(_ line: String) async throws {
        guard let control else { throw RemoteError.connection("not connected") }
        try await control.send(Data((line + "\r\n").utf8))
    }

    private func readReply() async throws -> (Int, String) {
        guard let control else { throw RemoteError.connection("not connected") }
        let first = try await control.readLine()
        guard first.count >= 3, let code = Int(first.prefix(3)) else {
            throw RemoteError.protocolError("Unexpected FTP reply: \(first)")
        }
        var lines = [first]
        if first.count > 3, first[first.index(first.startIndex, offsetBy: 3)] == "-" {
            while true {
                let line = try await control.readLine()
                lines.append(line)
                if line.hasPrefix("\(code) ") { break }
            }
        }
        return (code, lines.joined(separator: "\n"))
    }

    @discardableResult
    private func command(_ line: String, expecting: ClosedRange<Int> = 200...299) async throws -> (Int, String) {
        try await sendLine(line)
        let reply = try await readReply()
        guard expecting.contains(reply.0) else {
            throw FTPResponseError(
                code: reply.0,
                response: reply.1,
                operation: line.components(separatedBy: " ").first ?? "FTP"
            )
        }
        return reply
    }

    // MARK: - Data connections

    private func enterPassive() async throws -> FTPSocket {
        var reply = try await command("PASV", expecting: 226...227)
        if reply.0 == 226 {
            reply = try await readReply()
        }
        guard reply.0 == 227 else {
            throw RemoteError.protocolError("PASV failed (\(reply.0)): \(reply.1)")
        }
        guard let numbers = Self.passiveNumbers(from: reply.1), numbers.count == 6 else {
            throw RemoteError.protocolError("Could not parse PASV reply: \(reply.1)")
        }
        let dataHost = "\(numbers[0]).\(numbers[1]).\(numbers[2]).\(numbers[3])"
        let dataPort = UInt16(numbers[4] * 256 + numbers[5])
        serverHost = dataHost == "0.0.0.0" ? host : dataHost
        let activeSession = ensureSession()
        let socket = FTPSocket(
            session: activeSession,
            host: serverHost,
            port: dataPort,
            startWithTLS: tlsMode != .none
        )
        try await socket.start()
        return socket
    }

    private static func passiveNumbers(from text: String) -> [Int]? {
        guard let start = text.firstIndex(of: "("), let end = text.firstIndex(of: ")"), start < end else { return nil }
        let inner = text[text.index(after: start)..<end]
        let parts = inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        return parts.count == 6 ? parts : nil
    }

    // MARK: - Directory listing

    func list(path: String) async throws -> [RemoteItem] {
        try await withExclusiveAccess {
            if self.supportsMLSD == false {
                return try await listing(path: path, command: "LIST")
            }
            do {
                let items = try await listing(path: path, command: "MLSD")
                self.supportsMLSD = true
                return items
            } catch {
                if let ftpError = error as? FTPResponseError,
                   [500, 502, 504].contains(ftpError.code) {
                    self.supportsMLSD = false
                }
                return try await listing(path: path, command: "LIST")
            }
        }
    }

    private func listing(path: String, command name: String) async throws -> [RemoteItem] {
        let data = try await enterPassive()
        defer { data.close() }
        _ = try await command("\(name) \(path)", expecting: 125...150)
        let payload = try await data.readToEnd()
        _ = try await readReply()
        return Self.parse(payload: payload, machineList: name == "MLSD", parent: path)
    }

    private static func parse(payload: Data, machineList: Bool, parent: String) -> [RemoteItem] {
        let text = String(decoding: payload, as: UTF8.self)
        var items: [RemoteItem] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.isEmpty { continue }
            if machineList {
                guard let separator = line.firstIndex(of: " ") else { continue }
                let name = String(line[line.index(after: separator)...])
                let facts = line[..<separator]
                var isDirectory = false
                var size: Int64 = 0
                var modified: Date?
                for fact in facts.split(separator: ";") {
                    let pair = fact.split(separator: "=", maxSplits: 1).map(String.init)
                    guard pair.count == 2 else { continue }
                    switch pair[0].lowercased() {
                    case "type": isDirectory = pair[1].lowercased() == "dir"
                    case "size": size = Int64(pair[1]) ?? 0
                    case "modify":
                        modified = Self.parseMachineDate(pair[1])
                    default: break
                    }
                }
                let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedName == "." || trimmedName == ".." || trimmedName.isEmpty { continue }
                items.append(RemoteItem(name: trimmedName,
                                        path: RemotePath.join(parent, trimmedName),
                                        isDirectory: isDirectory,
                                        size: size,
                                        modified: modified))
            } else {
                guard let item = parseUnixLine(line, parent: parent) else { continue }
                items.append(item)
            }
        }
        return items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func parseMachineDate(_ value: String) -> Date? {
        dateLock.lock()
        defer { dateLock.unlock() }
        for formatter in machineDateFormatters {
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    private static func parseUnixLine(_ line: String, parent: String) -> RemoteItem? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 9, let size = Int64(parts[4]) else { return nil }
        let name = parts[8...].joined(separator: " ")
        if name == "." || name == ".." { return nil }
        let isDirectory = line.hasPrefix("d")
        let dateString = "\(parts[5]) \(parts[6]) \(parts[7])"
        dateLock.lock()
        let modified = unixDateFormatters[0].date(from: dateString)
            ?? unixDateFormatters[1].date(from: dateString)
        dateLock.unlock()
        return RemoteItem(name: name,
                          path: RemotePath.join(parent, name),
                          isDirectory: isDirectory,
                          size: isDirectory ? 0 : size,
                          modified: modified)
    }

    // MARK: - File transfer

    func size(path: String) async throws -> Int64? {
        try await withExclusiveAccess {
            try await sizeUnlocked(path: path)
        }
    }

    private func sizeUnlocked(path: String) async throws -> Int64? {
        let reply = try await command("SIZE \(path)", expecting: 200...299)
        let digits = reply.1.split(separator: " ").compactMap { Int64($0) }
        return digits.first
    }

    func download(path: String, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withExclusiveAccess {
            let throttle = ProgressThrottle()
            let total = (try? await sizeUnlocked(path: path)).flatMap { $0 }
            let data = try await enterPassive()
            do {
                _ = try await command("RETR \(path)", expecting: 125...150)

                FileManager.default.createFile(atPath: destination.path, contents: nil)
                let handle = try FileHandle(forWritingTo: destination)
                do {
                    var received: Int64 = 0
                    while true {
                        guard let chunk = try await data.readChunk(), !chunk.isEmpty else { break }
                        try handle.write(contentsOf: chunk)
                        received += Int64(chunk.count)
                        if let total, total > 0 {
                            let fraction = min(1, Double(received) / Double(total))
                            if throttle.shouldEmit(fraction) {
                                progress(fraction)
                            }
                        }
                    }
                    try handle.close()
                } catch {
                    try? handle.close()
                    throw error
                }
                data.close()
                _ = try await readReply()
                progress(1)
            } catch {
                data.close()
                throw error
            }
        }
    }

    func upload(file: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withExclusiveAccess {
            let throttle = ProgressThrottle()
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            let total = (attributes[.size] as? NSNumber)?.doubleValue ?? 0
            let data = try await enterPassive()
            do {
                _ = try await command("STOR \(path)", expecting: 125...150)
                let handle = try FileHandle(forReadingFrom: file)
                do {
                    var sent: Double = 0
                    while true {
                        let chunk = try handle.read(upToCount: 1 << 16) ?? Data()
                        if chunk.isEmpty { break }
                        try await data.send(chunk)
                        sent += Double(chunk.count)
                        if total > 0 {
                            let fraction = min(1, sent / total)
                            if throttle.shouldEmit(fraction) {
                                progress(fraction)
                            }
                        }
                    }
                    try handle.close()
                } catch {
                    try? handle.close()
                    throw error
                }
                data.closeWrite()
                _ = try await readReply()
                data.close()
                progress(1)
            } catch {
                data.close()
                throw error
            }
        }
    }

    func createDirectory(path: String) async throws {
        _ = try await withExclusiveAccess {
            try await command("MKD \(path)", expecting: 200...299)
        }
    }

    func remove(path: String, isDirectory: Bool) async throws {
        _ = try await withExclusiveAccess {
            try await command(isDirectory ? "RMD \(path)" : "DELE \(path)", expecting: 200...299)
        }
    }

    func rename(from: String, to: String) async throws {
        try await withExclusiveAccess {
            try await command("RNFR \(from)", expecting: 300...399)
            try await command("RNTO \(to)", expecting: 200...299)
        }
    }
}

private actor FTPAsyncLock {
    private var isLocked = false
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]

    func acquire() async throws {
        try Task.checkCancellation()
        if !isLocked {
            isLocked = true
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                waiters[id] = continuation
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func cancelWaiter(id: UUID) {
        waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    func release() {
        if waiters.isEmpty {
            isLocked = false
        } else if let first = waiters.first {
            waiters.removeValue(forKey: first.key)
            first.value.resume()
        }
    }
}

// MARK: - Socket

final class FTPSocket {
    private let task: URLSessionStreamTask
    private var buffer = Data()
    private var started = false

    init(session: URLSession, host: String, port: UInt16, startWithTLS: Bool) {
        task = session.streamTask(withHostName: host, port: Int(port))
        if startWithTLS {
            task.startSecureConnection()
        }
    }

    func start(timeout: TimeInterval = 25) async throws {
        guard !started else { return }
        started = true
        final class StartState: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            private var observation: NSKeyValueObservation?
            private var timeoutWork: DispatchWorkItem?
            private var continuation: CheckedContinuation<Void, Error>?

            func set(
                observation: NSKeyValueObservation,
                timeoutWork: DispatchWorkItem,
                continuation: CheckedContinuation<Void, Error>
            ) {
                lock.lock()
                if finished {
                    lock.unlock()
                    observation.invalidate()
                    timeoutWork.cancel()
                    return
                }
                self.observation = observation
                self.timeoutWork = timeoutWork
                self.continuation = continuation
                lock.unlock()
            }

            func finish(_ result: Result<Void, Error>) {
                lock.lock()
                guard !finished else {
                    lock.unlock()
                    return
                }
                finished = true
                let obs = observation
                let work = timeoutWork
                let cont = continuation
                observation = nil
                timeoutWork = nil
                continuation = nil
                lock.unlock()

                obs?.invalidate()
                work?.cancel()
                cont?.resume(with: result)
            }
        }

        let state = StartState()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let handleTaskState: (URLSessionTask.State) -> Void = { taskState in
                        switch taskState {
                        case .running:
                            state.finish(.success(()))
                        case .completed, .canceling:
                            state.finish(.failure(RemoteError.connection("The FTP connection closed before login.")))
                        default:
                            break
                        }
                    }

                    let observation = task.observe(\.state, options: [.new]) { observedTask, _ in
                        handleTaskState(observedTask.state)
                    }
                    let timeoutWork = DispatchWorkItem { [weak self] in
                        self?.close()
                        state.finish(.failure(RemoteError.connection("Connection to the FTP server timed out.")))
                    }
                    state.set(observation: observation, timeoutWork: timeoutWork, continuation: continuation)
                    DispatchQueue.global(qos: .utility).asyncAfter(
                        deadline: .now() + max(0.01, timeout),
                        execute: timeoutWork
                    )
                    task.resume()
                    handleTaskState(task.state)
                }
            } onCancel: {
                self.close()
                state.finish(.failure(CancellationError()))
            }
        } catch {
            close()
            started = false
            throw error
        }
    }

    func upgradeToTLS() {
        task.startSecureConnection()
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.write(data, timeout: 30) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private func receive() async throws -> Data? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            task.readData(ofMinLength: 1, maxLength: 1 << 16, timeout: 30) { data, eof, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if let error {
                    continuation.resume(throwing: error)
                } else if eof {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    func readLine() async throws -> String {
        while true {
            if let index = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<index]
                buffer.removeSubrange(buffer.startIndex...index)
                return String(decoding: lineData, as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            }
            guard let chunk = try await receive() else {
                let remainder = String(decoding: buffer, as: UTF8.self)
                buffer.removeAll()
                return remainder
            }
            buffer.append(chunk)
        }
    }

    func readChunk() async throws -> Data? {
        if !buffer.isEmpty {
            let chunk = buffer
            buffer.removeAll()
            return chunk
        }
        return try await receive()
    }

    func readToEnd() async throws -> Data {
        var result = Data()
        if !buffer.isEmpty {
            result.append(buffer)
            buffer.removeAll()
        }
        while let chunk = try await receive(), !chunk.isEmpty {
            result.append(chunk)
        }
        return result
    }

    func closeWrite() {
        task.closeWrite()
    }

    func close() {
        task.cancel()
    }
}
