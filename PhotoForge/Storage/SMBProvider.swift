import AMSMB2
import Foundation

final class SMBProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .smb
    var supportsResumableUpload: Bool { true }

    private let profile: ServerProfile
    private let password: String
    private let lock = NSLock()
    private var manager: SMB2Manager?
    private var connectedShare: String?

    init(profile: ServerProfile, password: String) {
        self.profile = profile
        self.password = password
    }

    private func makeManager() throws -> SMB2Manager {
        lock.lock()
        defer { lock.unlock() }
        if let manager { return manager }
        guard let url = URL(string: "smb://\(profile.host)") else {
            throw RemoteError.connection("invalid host")
        }
        let credential = URLCredential(user: profile.username.isEmpty ? "guest" : profile.username,
                                       password: password,
                                       persistence: .forSession)
        guard let created = SMB2Manager(url: url, domain: profile.smbDomain, credential: credential) else {
            throw RemoteError.connection("could not create an SMB session")
        }
        created.timeout = 30
        manager = created
        return created
    }

    func connect() async throws {
        _ = try makeManager()
    }

    func disconnect() async {
        lock.lock()
        let current = manager
        manager = nil
        connectedShare = nil
        lock.unlock()
        try? await current?.disconnectShare()
    }

    /// Splits "/share/folder/file" into the share name and the path inside it.
    private func split(_ path: String) -> (share: String?, inner: String) {
        let components = path.split(separator: "/").map(String.init)
        guard let share = components.first else { return (nil, "") }
        return (share, components.dropFirst().joined(separator: "/"))
    }

    private func shareManager(for share: String) async throws -> SMB2Manager {
        let manager = try makeManager()
        lock.lock()
        let alreadyConnected = connectedShare == share
        lock.unlock()
        if !alreadyConnected {
            try await manager.connectShare(name: share)
            lock.lock()
            connectedShare = share
            lock.unlock()
        }
        return manager
    }

    func list(path: String) async throws -> [RemoteItem] {
        let (share, inner) = split(path)
        guard let share else {
            let manager = try makeManager()
            let shares = try await manager.listShares()
            return shares.map { item in
                RemoteItem(name: item.name, path: "/\(item.name)", isDirectory: true, size: 0, modified: nil)
            }
        }
        let manager = try await shareManager(for: share)
        let entries = try await manager.contentsOfDirectory(atPath: inner)
        return entries.compactMap { entry -> RemoteItem? in
            guard let name = entry[.nameKey] as? String, name != ".", name != ".." else { return nil }
            let isDirectory = (entry[.fileResourceTypeKey] as? URLFileResourceType) == .directory
            let size = (entry[.fileSizeKey] as? NSNumber)?.int64Value ?? 0
            let modified = entry[.contentModificationDateKey] as? Date
            return RemoteItem(name: name,
                              path: RemotePath.join("/\(share)", RemotePath.join(inner, name)),
                              isDirectory: isDirectory,
                              size: size,
                              modified: modified)
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func download(path: String, to localURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let (share, inner) = split(path)
        guard let share else { throw RemoteError.notFound(path) }
        let manager = try await shareManager(for: share)
        try? FileManager.default.removeItem(at: localURL)
        let throttle = ProgressThrottle()
        try await manager.downloadItem(atPath: inner, to: localURL) { received, total in
            let fraction = total > 0 ? min(1, Double(received) / Double(total)) : 0
            if throttle.shouldEmit(fraction) {
                progress(fraction)
            }
            return true
        }
        progress(1)
    }

    func fileSize(at path: String) async throws -> Int64? {
        let (share, inner) = split(path)
        guard let share else { return nil }
        let manager = try await shareManager(for: share)
        guard let attributes = try? await manager.attributesOfItem(atPath: inner),
              let size = attributes[.fileSizeKey] as? NSNumber else {
            return nil
        }
        return size.int64Value
    }

    func downloadRange(path: String, offset: Int64, length: Int) async throws -> Data {
        guard length > 0, offset >= 0 else { return Data() }
        let (share, inner) = split(path)
        guard let share else { throw RemoteError.notFound(path) }
        let manager = try await shareManager(for: share)
        let range = UInt64(offset)..<UInt64(offset + Int64(length))
        return try await manager.contents(atPath: inner, range: range, progress: { _, _ in true })
    }

    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        let (share, inner) = split(path)
        guard let share else { throw RemoteError.connection("choose a share first") }
        let manager = try await shareManager(for: share)
        let total = (try? FileManager.default.attributesOfItem(atPath: localURL.path)[.size] as? NSNumber)?.doubleValue ?? 0
        let throttle = ProgressThrottle()
        try await manager.uploadItem(at: localURL, toPath: inner) { written in
            let fraction = total > 0 ? min(1, Double(written) / total) : 0
            if throttle.shouldEmit(fraction) {
                progress(fraction)
            }
            return true
        }
        progress(1)
    }

    func uploadResuming(localURL: URL, to path: String, offset: Int64, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard offset > 0 else {
            try await upload(localURL: localURL, to: path, progress: progress)
            return
        }
        let (share, inner) = split(path)
        guard let share else { throw RemoteError.connection("choose a share first") }
        let manager = try await shareManager(for: share)
        let total = (try? FileManager.default.attributesOfItem(atPath: localURL.path)[.size] as? NSNumber)?.doubleValue ?? 0
        let handle = try FileHandle(forReadingFrom: localURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))

        let throttle = ProgressThrottle()
        var currentOffset = offset
        let chunkSize = 512 * 1024
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            guard !chunk.isEmpty else { break }
            try await manager.append(data: chunk, toPath: inner, offset: currentOffset) { _ in true }
            currentOffset += Int64(chunk.count)
            if total > 0 {
                let fraction = min(1, Double(currentOffset) / total)
                if throttle.shouldEmit(fraction) {
                    progress(fraction)
                }
            }
        }
        progress(1)
    }

    func createDirectory(path: String) async throws {
        let (share, inner) = split(path)
        guard let share else { throw RemoteError.unsupported("creating shares") }
        let manager = try await shareManager(for: share)
        try await manager.createDirectory(atPath: inner)
    }

    func remove(path: String, isDirectory: Bool) async throws {
        let (share, inner) = split(path)
        guard let share else { throw RemoteError.unsupported("removing shares") }
        let manager = try await shareManager(for: share)
        try await manager.removeItem(atPath: inner)
    }

    func move(from: String, to: String) async throws {
        let (share, inner) = split(from)
        let (targetShare, targetInner) = split(to)
        guard let share, share == targetShare else {
            throw RemoteError.unsupported("moving between shares")
        }
        let manager = try await shareManager(for: share)
        try await manager.moveItem(atPath: inner, toPath: targetInner)
    }

    func rename(from: String, to: String) async throws {
        try await move(from: from, to: to)
    }
}
