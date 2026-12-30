import CryptoKit
import Foundation
import Network
import Security
import UIKit

struct FTPLiveIngestEvent: Identifiable, Equatable, Sendable {
    let id: UUID
    let filename: String
    let destinationURL: URL
    let byteCount: Int64
    let sha256: String
    let wasDuplicate: Bool
    let receivedAt: Date

    init(
        id: UUID = UUID(),
        filename: String,
        destinationURL: URL,
        byteCount: Int64,
        sha256: String,
        wasDuplicate: Bool,
        receivedAt: Date = Date()
    ) {
        self.id = id
        self.filename = filename
        self.destinationURL = destinationURL
        self.byteCount = byteCount
        self.sha256 = sha256
        self.wasDuplicate = wasDuplicate
        self.receivedAt = receivedAt
    }
}

private final class FTPOnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func tryFire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !fired else { return false }
        fired = true
        return true
    }
}

actor FTPLiveIngestServer {
    let config: FTPServerConfig
    let rootDirectory: URL
    private var knownDigests: Set<String>
    private let eventHandler: (@Sendable (FTPLiveIngestEvent) async -> Void)?

    private var controlListener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.tapelessbus.photoforge.ftp-server")
    private var sessions: [UUID: FTPLiveSessionConnection] = [:]
    private(set) var boundPort: UInt16?
    private var cachedTLSIdentity: SecIdentity?

    init(
        config: FTPServerConfig,
        rootDirectory: URL,
        existingDigests: Set<String> = [],
        eventHandler: (@Sendable (FTPLiveIngestEvent) async -> Void)? = nil
    ) {
        self.config = config
        self.rootDirectory = rootDirectory
        self.knownDigests = existingDigests
        self.eventHandler = eventHandler
    }

    @discardableResult
    func start() async throws -> UInt16 {
        if let boundPort {
            return boundPort
        }

        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)

        let parameters = try makeListenerParameters(useTLS: config.useFTPS)
        let listener: NWListener
        if config.port == 0 {
            listener = try NWListener(using: parameters)
        } else if let nwPort = NWEndpoint.Port(rawValue: config.port) {
            listener = try NWListener(using: parameters, on: nwPort)
        } else {
            throw RemoteError.protocolError("Invalid FTP port \(config.port).")
        }

        listener.newConnectionHandler = { [weak self] connection in
            Task {
                await self?.acceptControlConnection(connection)
            }
        }

        let resolvedPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = FTPOnceFlag()
            let configuredPort = self.config.port

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.tryFire() {
                        continuation.resume(returning: listener.port?.rawValue ?? configuredPort)
                    }
                case .failed(let error):
                    if once.tryFire() {
                        continuation.resume(throwing: error)
                    }
                case .cancelled:
                    if once.tryFire() {
                        continuation.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }

            listener.start(queue: self.listenerQueue)
        }

        self.controlListener = listener
        self.boundPort = resolvedPort
        return resolvedPort
    }

    func stop() async {
        controlListener?.cancel()
        controlListener = nil
        boundPort = nil
        cachedTLSIdentity = nil
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        for session in activeSessions {
            await session.close()
        }
    }

    func isKnownDigest(_ digest: String) -> Bool {
        knownDigests.contains(digest)
    }

    func registerSavedFile(
        digest: String,
        filename: String,
        destinationURL: URL,
        byteCount: Int64
    ) async -> Bool {
        let wasDuplicate = knownDigests.contains(digest)
        if !wasDuplicate {
            knownDigests.insert(digest)
        }
        let event = FTPLiveIngestEvent(
            filename: filename,
            destinationURL: destinationURL,
            byteCount: byteCount,
            sha256: digest,
            wasDuplicate: wasDuplicate
        )
        await eventHandler?(event)
        return wasDuplicate
    }

    fileprivate func removeSession(id: UUID) {
        sessions.removeValue(forKey: id)
    }

    private func acceptControlConnection(_ connection: NWConnection) {
        let id = UUID()
        let session = FTPLiveSessionConnection(
            id: id,
            connection: connection,
            server: self,
            config: config,
            rootDirectory: rootDirectory,
            queue: listenerQueue
        )
        sessions[id] = session
        Task {
            await session.start()
        }
    }

    fileprivate func makeListenerParameters(useTLS: Bool) throws -> NWParameters {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true

        if useTLS {
            let resolvedIdentity: SecIdentity
            if let cachedTLSIdentity {
                resolvedIdentity = cachedTLSIdentity
            } else {
                let identityInfo = try FTPSIdentityManager.loadOrCreateIdentity()
                cachedTLSIdentity = identityInfo.secIdentity
                resolvedIdentity = identityInfo.secIdentity
            }
            let tlsOptions = NWProtocolTLS.Options()
            if let secIdentity = sec_identity_create(resolvedIdentity) {
                sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, secIdentity)
            }
            return NWParameters(tls: tlsOptions, tcp: tcpOptions)
        }
        return NWParameters(tls: nil, tcp: tcpOptions)
    }
}

private actor FTPLiveSessionConnection {
    let id: UUID
    private let connection: NWConnection
    private weak var server: FTPLiveIngestServer?
    private let config: FTPServerConfig
    private let rootDirectory: URL
    private let queue: DispatchQueue

    private var state = FTPSessionState()
    private var readBuffer = Data()
    private var passiveListener: NWListener?
    private var passiveConnectionContinuation: CheckedContinuation<NWConnection, Error>?
    private var pendingPassiveConnection: NWConnection?
    private var advertisedIP: String
    private var isClosed = false

    init(
        id: UUID,
        connection: NWConnection,
        server: FTPLiveIngestServer,
        config: FTPServerConfig,
        rootDirectory: URL,
        queue: DispatchQueue
    ) {
        self.id = id
        self.connection = connection
        self.server = server
        self.config = config
        self.rootDirectory = rootDirectory
        self.queue = queue
        self.advertisedIP = LocalIPAddressResolver.preferredIPv4Address()?.ipAddress ?? "127.0.0.1"
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] newState in
            if case .ready = newState {
                Task {
                    await self?.refreshEndpointIP()
                    await self?.sendReply("220 PhotoForge FTP Live Ingest ready.")
                    await self?.receiveControlLoop()
                }
            } else if case .failed = newState {
                Task { await self?.close() }
            } else if case .cancelled = newState {
                Task { await self?.close() }
            }
        }
        connection.start(queue: queue)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        cleanupPassive()
        connection.cancel()
        Task {
            await server?.removeSession(id: id)
        }
    }

    private func refreshEndpointIP() {
        if case .hostPort(let host, _) = connection.currentPath?.localEndpoint {
            switch host {
            case .ipv4(let ipv4):
                advertisedIP = ipv4.debugDescription.components(separatedBy: "%").first ?? advertisedIP
            default:
                break
            }
        }
    }

    private func sendReply(_ message: String) {
        let data = Data("\(message)\r\n".utf8)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendReplyAsync(_ message: String) async {
        let data = Data("\(message)\r\n".utf8)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.send(content: data, completion: .contentProcessed { _ in
                continuation.resume()
            })
        }
    }

    private func receiveControlLoop() async {
        while !isClosed {
            do {
                let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, isComplete, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else if let data, !data.isEmpty {
                            continuation.resume(returning: data)
                        } else if isComplete {
                            continuation.resume(throwing: EOFMarker())
                        } else {
                            continuation.resume(returning: Data())
                        }
                    }
                }
                readBuffer.append(chunk)
                while let newlineIndex = readBuffer.firstIndex(of: 0x0A) {
                    let upperBound = readBuffer.index(after: newlineIndex)
                    let lineData = readBuffer.subdata(in: readBuffer.startIndex..<upperBound)
                    readBuffer.removeSubrange(readBuffer.startIndex..<upperBound)
                    if let line = String(data: lineData, encoding: .utf8) {
                        await handleCommandLine(line)
                    }
                }
            } catch {
                close()
                return
            }
        }
    }

    private func handleCommandLine(_ line: String) async {
        guard let command = FTPCommandParser.parse(line: line) else { return }

        switch command {
        case .user(let username):
            state.pendingUsername = username
            if config.allowAnonymous && username.lowercased() == "anonymous" {
                state.isAuthenticated = true
                sendReply("230 Anonymous login ok.")
            } else {
                sendReply("331 User name okay, need password.")
            }

        case .pass(let password):
            let validUser = state.pendingUsername == config.username
            let validPass = password == config.password
            if config.allowAnonymous || (validUser && validPass) {
                state.isAuthenticated = true
                sendReply("230 User logged in, proceed.")
            } else {
                state.isAuthenticated = false
                sendReply("530 Login incorrect.")
            }

        case .syst:
            sendReply("215 UNIX Type: L8")

        case .feat:
            sendReply("211-Features:\r\n UTF8\r\n SIZE\r\n REST STREAM\r\n EPSV\r\n PASV\r\n211 End")

        case .type(let mode):
            state.transferType = mode.uppercased()
            sendReply("200 Type set to \(state.transferType).")

        case .opts:
            sendReply("200 UTF8 mode enabled.")

        case .noop:
            sendReply("200 NOOP ok.")

        case .quit:
            await sendReplyAsync("221 Goodbye.")
            close()

        case .auth:
            if config.useFTPS {
                sendReply("534 Start in implicit/local mode or use plain FTP on personal hotspot.")
            } else {
                sendReply("502 TLS not enabled for this session.")
            }

        case .pbsz:
            sendReply("200 PBSZ=0")

        case .prot(let level):
            state.protectionLevel = level
            sendReply("200 Protection level set to \(level).")

        default:
            guard state.isAuthenticated else {
                sendReply("530 Please login with USER and PASS.")
                return
            }
            await handleAuthenticatedCommand(command)
        }
    }

    private func handleAuthenticatedCommand(_ command: FTPCommand) async {
        switch command {
        case .pwd:
            sendReply("257 \"\(state.currentVirtualDirectory)\" is current directory.")

        case .cwd(let arg):
            do {
                let target = try state.safeLocalURL(for: arg, rootDirectory: rootDirectory)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue {
                    state.currentVirtualDirectory = state.resolveVirtualPath(arg)
                    sendReply("250 Directory changed to \(state.currentVirtualDirectory).")
                } else {
                    sendReply("550 Directory not found.")
                }
            } catch {
                sendReply("550 Access denied.")
            }

        case .cdup:
            state.currentVirtualDirectory = state.resolveVirtualPath("..")
            sendReply("250 Directory changed to \(state.currentVirtualDirectory).")

        case .mkd(let arg):
            do {
                let target = try state.safeLocalURL(for: arg, rootDirectory: rootDirectory)
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                let virtual = state.resolveVirtualPath(arg)
                sendReply("257 \"\(virtual)\" created.")
            } catch {
                sendReply("550 Could not create directory.")
            }

        case .pasv:
            do {
                let port = try await startPassiveListener()
                sendReply(FTPSessionState.formatPASVResponse(ipAddress: advertisedIP, port: port))
            } catch {
                sendReply("425 Can't open passive connection.")
            }

        case .epsv:
            do {
                let port = try await startPassiveListener()
                sendReply(FTPSessionState.formatEPSVResponse(port: port))
            } catch {
                sendReply("425 Can't open extended passive connection.")
            }

        case .size(let arg):
            do {
                let target = try state.safeLocalURL(for: arg, rootDirectory: rootDirectory)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: target.path),
                   let size = attrs[.size] as? NSNumber {
                    sendReply("213 \(size.int64Value)")
                } else {
                    sendReply("550 Could not get file size.")
                }
            } catch {
                sendReply("550 Access denied.")
            }

        case .rest(let offset):
            state.restartOffset = max(0, offset)
            sendReply("350 Restarting at \(state.restartOffset). Send STOR.")

        case .rnfr(let arg):
            state.renameFromRelativePath = arg
            sendReply("350 Ready for RNTO.")

        case .rnto(let arg):
            defer { state.renameFromRelativePath = nil }
            guard let fromArg = state.renameFromRelativePath else {
                sendReply("503 Bad sequence of commands.")
                return
            }
            do {
                let src = try state.safeLocalURL(for: fromArg, rootDirectory: rootDirectory)
                let dst = try state.safeLocalURL(for: arg, rootDirectory: rootDirectory)
                try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: dst.path) {
                    try FileManager.default.removeItem(at: dst)
                }
                try FileManager.default.moveItem(at: src, to: dst)
                sendReply("250 Rename successful.")
            } catch {
                sendReply("550 Rename failed.")
            }

        case .dele(let arg):
            do {
                let target = try state.safeLocalURL(for: arg, rootDirectory: rootDirectory)
                try FileManager.default.removeItem(at: target)
                sendReply("250 File deleted.")
            } catch {
                sendReply("550 Delete failed.")
            }

        case .list(let arg), .nlst(let arg):
            await handleListCommand(pathArg: arg)

        case .stor(let arg):
            await handleStoreCommand(pathArg: arg, appendMode: false)

        case .appe(let arg):
            await handleStoreCommand(pathArg: arg, appendMode: true)

        default:
            sendReply("502 Command not implemented.")
        }
    }

    private func handleListCommand(pathArg: String?) async {
        do {
            let target = try state.safeLocalURL(for: pathArg ?? ".", rootDirectory: rootDirectory)
            let dataConn = try await waitForPassiveDataConnection()
            defer {
                dataConn.cancel()
                cleanupPassive()
            }
            await sendReplyAsync("150 Here comes the directory listing.")
            let items = (try? FileManager.default.contentsOfDirectory(
                at: target,
                includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            let lines = items.map { url -> String in
                let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                let isDir = vals?.isDirectory == true
                let size = vals?.fileSize ?? 0
                let perm = isDir ? "drwxr-xr-x" : "-rw-r--r--"
                return "\(perm) 1 photoforge staff \(size) Jan  1 00:00 \(url.lastPathComponent)"
            }
            let payload = Data((lines.joined(separator: "\r\n") + (lines.isEmpty ? "" : "\r\n")).utf8)
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                dataConn.send(content: payload, completion: .contentProcessed { _ in
                    cont.resume()
                })
            }
            sendReply("226 Directory send OK.")
        } catch {
            cleanupPassive()
            sendReply("425 Can't open data connection.")
        }
    }

    private func handleStoreCommand(pathArg: String, appendMode: Bool) async {
        let resumeOffset = state.restartOffset
        state.restartOffset = 0

        let targetURL: URL
        do {
            targetURL = try state.safeLocalURL(for: pathArg, rootDirectory: rootDirectory)
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            cleanupPassive()
            sendReply("550 Invalid destination path.")
            return
        }

        let dataConn: NWConnection
        do {
            dataConn = try await waitForPassiveDataConnection()
        } catch {
            cleanupPassive()
            sendReply("425 Failed to establish data connection.")
            return
        }

        await sendReplyAsync("150 Ok to send data.")

        let parentDir = targetURL.deletingLastPathComponent()
        let partialURL = parentDir.appendingPathComponent(".pf-incoming-\(UUID().uuidString).part")
        FileManager.default.createFile(atPath: partialURL.path, contents: nil)

        do {
            var streamedDigest: String?
            if appendMode || resumeOffset > 0, FileManager.default.fileExists(atPath: targetURL.path) {
                try? FileManager.default.removeItem(at: partialURL)
                try FileManager.default.copyItem(at: targetURL, to: partialURL)
                let handle = try FileHandle(forWritingTo: partialURL)
                do {
                    if resumeOffset > 0 {
                        try handle.truncate(atOffset: UInt64(resumeOffset))
                        try handle.seek(toOffset: UInt64(resumeOffset))
                    } else {
                        try handle.seekToEnd()
                    }
                    streamedDigest = try await streamFromDataConnection(dataConn, to: handle, computeSHA256: false)
                    try handle.close()
                } catch {
                    try? handle.close()
                    throw error
                }
            } else {
                let handle = try FileHandle(forWritingTo: partialURL)
                do {
                    streamedDigest = try await streamFromDataConnection(dataConn, to: handle, computeSHA256: true)
                    try handle.close()
                } catch {
                    try? handle.close()
                    throw error
                }
            }

            dataConn.cancel()
            cleanupPassive()

            // Stream SHA-256 verification and dedup against existing Motorsport library
            let digest: String
            if let streamedDigest {
                digest = streamedDigest
            } else {
                digest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(partialURL)
                }.value
            }
            let attrs = try FileManager.default.attributesOfItem(atPath: partialURL.path)
            let byteCount = (attrs[.size] as? NSNumber)?.int64Value ?? 0

            guard let server else {
                try? FileManager.default.removeItem(at: partialURL)
                sendReply("421 Server closing.")
                return
            }

            if await server.isKnownDigest(digest) {
                try? FileManager.default.removeItem(at: partialURL)
                _ = await server.registerSavedFile(
                    digest: digest,
                    filename: targetURL.lastPathComponent,
                    destinationURL: targetURL,
                    byteCount: byteCount
                )
                sendReply("226 Transfer complete (duplicate skipped).")
                return
            }

            let finalURL = LocalStore.unique(targetURL)
            try FileManager.default.moveItem(at: partialURL, to: finalURL)
            _ = await server.registerSavedFile(
                digest: digest,
                filename: finalURL.lastPathComponent,
                destinationURL: finalURL,
                byteCount: byteCount
            )
            sendReply("226 Transfer complete.")
        } catch {
            try? FileManager.default.removeItem(at: partialURL)
            dataConn.cancel()
            cleanupPassive()
            sendReply("451 Local write error: \(error.localizedDescription)")
        }
    }

    private func streamFromDataConnection(
        _ dataConn: NWConnection,
        to fileHandle: FileHandle,
        computeSHA256: Bool = false
    ) async throws -> String? {
        var hasher: SHA256? = computeSHA256 ? SHA256() : nil
        let flushThreshold = 512 * 1024
        var writeBuffer = Data()
        writeBuffer.reserveCapacity(flushThreshold)
        while true {
            let (chunk, isComplete) = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data?, Bool), Error>) in
                dataConn.receive(minimumIncompleteLength: 1, maximumLength: 131_072) { data, _, complete, error in
                    if let error {
                        cont.resume(throwing: error)
                    } else {
                        cont.resume(returning: (data, complete))
                    }
                }
            }
            if let chunk, !chunk.isEmpty {
                writeBuffer.append(chunk)
                hasher?.update(data: chunk)
                if writeBuffer.count >= flushThreshold {
                    try fileHandle.write(contentsOf: writeBuffer)
                    writeBuffer.removeAll(keepingCapacity: true)
                }
            }
            if isComplete {
                break
            }
        }
        if !writeBuffer.isEmpty {
            try fileHandle.write(contentsOf: writeBuffer)
        }
        return hasher?.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func startPassiveListener() async throws -> UInt16 {
        cleanupPassive()
        let useTLS = config.useFTPS
        let params = (try? await server?.makeListenerParameters(useTLS: useTLS))
            ?? NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        let listener = try NWListener(using: params)
        self.passiveListener = listener

        listener.newConnectionHandler = { [weak self] conn in
            Task {
                await self?.fulfillPassiveConnection(conn)
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            let once = FTPOnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.tryFire() {
                        continuation.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let error):
                    if once.tryFire() {
                        continuation.resume(throwing: error)
                    }
                case .cancelled:
                    if once.tryFire() {
                        continuation.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func fulfillPassiveConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        if let continuation = passiveConnectionContinuation {
            passiveConnectionContinuation = nil
            continuation.resume(returning: conn)
        } else {
            pendingPassiveConnection = conn
        }
    }

    private func waitForPassiveDataConnection() async throws -> NWConnection {
        if let existing = pendingPassiveConnection {
            pendingPassiveConnection = nil
            return existing
        }
        return try await withCheckedThrowingContinuation { continuation in
            passiveConnectionContinuation = continuation
        }
    }

    private func cleanupPassive() {
        passiveListener?.cancel()
        passiveListener = nil
        pendingPassiveConnection?.cancel()
        pendingPassiveConnection = nil
        if let continuation = passiveConnectionContinuation {
            passiveConnectionContinuation = nil
            continuation.resume(throwing: CancellationError())
        }
    }

    private struct EOFMarker: Error {}
}

@MainActor
final class FTPLiveIngestManager: ObservableObject {
    static let shared = FTPLiveIngestManager()

    @Published private(set) var isRunning = false
    @Published private(set) var activePort: UInt16 = 2121
    @Published private(set) var activeIPAddress: String = "172.20.10.1"
    @Published private(set) var activeInterfaceLabel: String = "Personal Hotspot (bridge100)"
    @Published private(set) var isUsingHotspot: Bool = true
    @Published private(set) var receivedCount: Int = 0
    @Published private(set) var duplicateCount: Int = 0
    @Published private(set) var recentEvents: [FTPLiveIngestEvent] = []
    @Published var isPocketModeActive = false
    @Published var statusText: String = "Stopped"
    @Published var errorMessage: String?
    @Published var selectedDurationMinutes: Int = 60
    @Published var config = FTPServerConfig()

    private var server: FTPLiveIngestServer?
    private var activeJobID: UUID?
    private var stopRequested = false
    private var stopWakeContinuation: CheckedContinuation<Void, Never>?
    private var stopSleepTimerTask: Task<Void, Never>?
    private var pendingWorkflowURLs: [URL] = []
    private var workflowDebounceTask: Task<Void, Never>?
    private var libraryRefreshDebounceTask: Task<Void, Never>?
    private var activeEventID: UUID?
    private var activeSessionID: UUID?

    private init() {
        if let info = LocalIPAddressResolver.preferredIPv4Address() {
            activeIPAddress = info.ipAddress
            activeInterfaceLabel = info.label
            isUsingHotspot = info.isHotspot
        }
        registerJobResumer()
    }

    func registerJobResumer() {
        JobManager.shared.registerPayloadResumer(for: .ftpLiveIngest) { [weak self] record, context in
            guard let self else { return .cancelled }
            guard case .ftpLiveIngest(let eventID, let sessionID, let durationMinutes) = record.payload else {
                return .failed("Missing FTP live ingest parameters.")
            }
            return await self.runServerSession(
                eventID: eventID,
                sessionID: sessionID,
                durationMinutes: durationMinutes,
                jobContext: context
            )
        }
    }

    func refreshNetworkInfo() {
        if let info = LocalIPAddressResolver.preferredIPv4Address() {
            activeIPAddress = info.ipAddress
            activeInterfaceLabel = info.label
            isUsingHotspot = info.isHotspot
        } else {
            activeIPAddress = "172.20.10.1"
            activeInterfaceLabel = "Enable Personal Hotspot or Wi-Fi"
            isUsingHotspot = true
        }
    }

    func regeneratePassword() {
        config.password = FTPServerConfig.generateRandomPassword()
    }

    func startSession(eventID: UUID, sessionID: UUID) {
        guard !isRunning else { return }
        errorMessage = nil
        receivedCount = 0
        duplicateCount = 0
        recentEvents.removeAll()
        stopRequested = false
        refreshNetworkInfo()

        let duration = max(5, selectedDurationMinutes)
        let payload = BackgroundJobPayload.ftpLiveIngest(
            eventID: eventID,
            sessionID: sessionID,
            durationMinutes: duration
        )

        activeJobID = JobManager.shared.enqueue(
            kind: .ftpLiveIngest,
            title: "Camera FTP Live Ingest",
            subtitle: "ftp://\(activeIPAddress):\(config.port)",
            totalItems: duration * 60,
            payload: payload,
            requiresNetwork: false
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.runServerSession(
                eventID: eventID,
                sessionID: sessionID,
                durationMinutes: duration,
                jobContext: context
            )
        }
    }

    func stopSession() {
        stopRequested = true
        resumeStopWakeWaiter()
        setPocketMode(false)
        if let activeJobID {
            JobManager.shared.cancel(jobID: activeJobID)
            self.activeJobID = nil
        }
    }

    func setPocketMode(_ enabled: Bool) {
        isPocketModeActive = enabled
        UIApplication.shared.isIdleTimerDisabled = enabled && isRunning
    }

    private func resumeStopWakeWaiter() {
        stopSleepTimerTask?.cancel()
        stopSleepTimerTask = nil
        if let cont = stopWakeContinuation {
            stopWakeContinuation = nil
            cont.resume()
        }
    }

    private func sleepOrStop(seconds: Int) async {
        guard !stopRequested && !Task.isCancelled else { return }
        let clampedSeconds = max(1, seconds)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if self.stopRequested || Task.isCancelled {
                    continuation.resume()
                    return
                }
                self.stopWakeContinuation = continuation
                self.stopSleepTimerTask?.cancel()
                self.stopSleepTimerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(clampedSeconds) * 1_000_000_000)
                    self?.resumeStopWakeWaiter()
                }
            }
            self.stopSleepTimerTask?.cancel()
            self.stopSleepTimerTask = nil
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resumeStopWakeWaiter()
            }
        }
    }

    private func runServerSession(
        eventID: UUID,
        sessionID: UUID,
        durationMinutes: Int,
        jobContext: JobExecutionContext
    ) async -> BackgroundJobOutcome {
        let library = MotorsportLibrary.shared
        guard library.events.first(where: { $0.id == eventID })?.sessions.contains(where: { $0.id == sessionID }) == true else {
            return .needsAttention("Select a valid Motorsport event and session before starting FTP Live Ingest.")
        }

        let targetFolder = MotorsportLibrary.libraryRoot
            .appendingPathComponent(eventID.uuidString, isDirectory: true)
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)

        activeEventID = eventID
        activeSessionID = sessionID
        jobContext.taskHandle.onExpire { [weak self] in
            Task { @MainActor [weak self] in
                self?.resumeStopWakeWaiter()
            }
        }

        let existingDigests = await computeExistingDigests(in: targetFolder)
        let ftpServer = FTPLiveIngestServer(
            config: config,
            rootDirectory: targetFolder,
            existingDigests: existingDigests
        ) { [weak self] event in
            await MainActor.run {
                self?.recordEvent(event)
            }
        }

        do {
            let port = try await ftpServer.start()
            server = ftpServer
            activePort = port
            isRunning = true
            statusText = "Listening on \(activeIPAddress):\(port)"

            let totalSeconds = max(60, durationMinutes * 60)
            let start = Date()
            var lastReportedCount = -1
            var lastReportedRemainingMin = -1

            while !stopRequested && !Task.isCancelled && !jobContext.taskHandle.isCancelled {
                let elapsed = Int(Date().timeIntervalSince(start))
                if elapsed >= totalSeconds {
                    break
                }
                let remainingMin = max(1, (totalSeconds - elapsed + 59) / 60)
                if receivedCount != lastReportedCount || remainingMin != lastReportedRemainingMin {
                    lastReportedCount = receivedCount
                    lastReportedRemainingMin = remainingMin
                    await jobContext.updateProgress(
                        Double(elapsed) / Double(totalSeconds),
                        receivedCount,
                        0,
                        "\(receivedCount) received · \(remainingMin)m left on :\(port)",
                        nil,
                        nil
                    )
                }
                let secondsToNextMinute = 60 - (elapsed % 60)
                await sleepOrStop(seconds: min(max(1, secondsToNextMinute), max(1, totalSeconds - elapsed)))
            }

            resumeStopWakeWaiter()
            await ftpServer.stop()
            flushPendingWorkflowBatch()
            libraryRefreshDebounceTask?.cancel()
            libraryRefreshDebounceTask = nil
            server = nil
            isRunning = false
            setPocketMode(false)
            statusText = "Stopped (\(receivedCount) received)"
            try? MotorsportLibrary.shared.refreshPhotos()

            if jobContext.taskHandle.isExpired {
                return .interrupted
            }
            if stopRequested || Task.isCancelled || jobContext.taskHandle.isCancelled {
                return .finished(subtitle: "Stopped after receiving \(receivedCount) file(s)")
            }
            return .finished(subtitle: "Session ended · \(receivedCount) file(s) received")
        } catch {
            resumeStopWakeWaiter()
            libraryRefreshDebounceTask?.cancel()
            libraryRefreshDebounceTask = nil
            await ftpServer.stop()
            server = nil
            isRunning = false
            setPocketMode(false)
            errorMessage = error.localizedDescription
            statusText = "Failed: \(error.localizedDescription)"
            return .failed(error.localizedDescription)
        }
    }

    private func recordEvent(_ event: FTPLiveIngestEvent) {
        if event.wasDuplicate {
            duplicateCount += 1
        } else {
            receivedCount += 1
            pendingWorkflowURLs.append(event.destinationURL)
            scheduleDebouncedWorkflowTrigger()
            scheduleDebouncedLibraryRefresh()
        }
        recentEvents.insert(event, at: 0)
        if recentEvents.count > 100 {
            recentEvents.removeLast(recentEvents.count - 100)
        }
    }

    private func scheduleDebouncedLibraryRefresh() {
        libraryRefreshDebounceTask?.cancel()
        libraryRefreshDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.libraryRefreshDebounceTask = nil
            try? MotorsportLibrary.shared.refreshPhotos()
        }
    }

    private func scheduleDebouncedWorkflowTrigger() {
        workflowDebounceTask?.cancel()
        workflowDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.flushPendingWorkflowBatch()
        }
    }

    private func flushPendingWorkflowBatch() {
        workflowDebounceTask?.cancel()
        workflowDebounceTask = nil
        guard !pendingWorkflowURLs.isEmpty else { return }
        let urls = pendingWorkflowURLs
        pendingWorkflowURLs.removeAll()
        WorkflowEngine.shared.triggerOnIngest(
            source: .onFTPIngest,
            fileURLs: urls,
            eventID: activeEventID,
            sessionID: activeSessionID
        )
    }

    private func computeExistingDigests(in folder: URL) async -> Set<String> {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let digestCache = CatalogSyncEngine.shared.digestCache
        return await Task.detached(priority: .utility) {
            var set = Set<String>()
            for url in urls where !url.hasDirectoryPath {
                if let digest = try? digestCache.sha256(for: url) {
                    set.insert(digest)
                }
            }
            digestCache.persistIfDirty()
            return set
        }.value
    }
}
