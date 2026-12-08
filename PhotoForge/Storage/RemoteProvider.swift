import Foundation

struct RemoteItem: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date?

    var extensionLabel: String {
        isDirectory ? "Folder" : URL(fileURLWithPath: name).pathExtension.uppercased()
    }
}

enum RemoteError: LocalizedError {
    case connection(String)
    case protocolError(String)
    case notFound(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .connection(let message): return "Connection failed: \(message)"
        case .protocolError(let message): return message
        case .notFound(let path): return "Not found: \(path)"
        case .unsupported(let feature): return "This server does not support \(feature)."
        }
    }
}

protocol RemoteProvider: AnyObject, Sendable {
    var kind: ServerKind { get }
    var supportsResumableUpload: Bool { get }
    func connect() async throws
    func disconnect() async
    func list(path: String) async throws -> [RemoteItem]
    func fileSize(at path: String) async throws -> Int64?
    func download(path: String, to localURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws
    func downloadRange(path: String, offset: Int64, length: Int) async throws -> Data
    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws
    func uploadResuming(localURL: URL, to path: String, offset: Int64, progress: @escaping @Sendable (Double) -> Void) async throws
    func createDirectory(path: String) async throws
    func remove(path: String, isDirectory: Bool) async throws
    func move(from: String, to: String) async throws
    func rename(from: String, to: String) async throws
}

extension RemoteProvider {
    var supportsResumableUpload: Bool { false }

    func fileSize(at path: String) async throws -> Int64? { nil }

    func downloadRange(path: String, offset: Int64, length: Int) async throws -> Data {
        throw RemoteError.unsupported("ranged reads")
    }

    func uploadResuming(localURL: URL, to path: String, offset: Int64, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await upload(localURL: localURL, to: path, progress: progress)
    }
}

enum RemoteUploadResumer {
    private static let sampleWindow: Int = 65_536

    static func uploadResumingIfPossible(localURL: URL,
                                         to partialPath: String,
                                         provider: RemoteProvider,
                                         progress: @escaping @Sendable (Double) -> Void) async throws {
        if provider.supportsResumableUpload {
            let attributes = try FileManager.default.attributesOfItem(atPath: localURL.path)
            let localSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            if localSize > 0,
               let remoteSize = try? await provider.fileSize(at: partialPath),
               remoteSize > 0,
               remoteSize <= localSize {
                if try await prefixMatches(localURL: localURL,
                                           remotePath: partialPath,
                                           remoteSize: remoteSize,
                                           provider: provider) {
                    if remoteSize == localSize {
                        progress(1)
                        return
                    }
                    try await provider.uploadResuming(localURL: localURL,
                                                      to: partialPath,
                                                      offset: remoteSize,
                                                      progress: progress)
                    return
                }
            }
        }

        try? await provider.remove(path: partialPath, isDirectory: false)
        try await provider.upload(localURL: localURL, to: partialPath, progress: progress)
    }

    private static func prefixMatches(localURL: URL,
                                      remotePath: String,
                                      remoteSize: Int64,
                                      provider: RemoteProvider) async throws -> Bool {
        let headLength = Int(min(Int64(sampleWindow), remoteSize))
        let remoteHead = try await provider.downloadRange(path: remotePath, offset: 0, length: headLength)
        guard remoteHead.count == headLength else { return false }

        let localHead = try readLocalSlice(url: localURL, offset: 0, length: headLength)
        guard localHead == remoteHead else { return false }

        if remoteSize > Int64(sampleWindow) {
            let tailLength = sampleWindow
            let tailOffset = remoteSize - Int64(tailLength)
            let remoteTail = try await provider.downloadRange(path: remotePath, offset: tailOffset, length: tailLength)
            guard remoteTail.count == tailLength else { return false }
            let localTail = try readLocalSlice(url: localURL, offset: UInt64(tailOffset), length: tailLength)
            guard localTail == remoteTail else { return false }
        }
        return true
    }

    private static func readLocalSlice(url: URL, offset: UInt64, length: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: length) ?? Data()
    }
}

enum RemoteProviderFactory {
    static func make(profile: ServerProfile, password: String, sshPrivateKey: String = "") -> RemoteProvider {
        switch profile.kind {
        case .smb:
            return SMBProvider(profile: profile, password: password)
        case .ftp:
            return FTPProvider(profile: profile, password: password)
        case .sftp:
            return SFTPProvider(profile: profile, password: password, sshPrivateKey: sshPrivateKey)
        case .webdav:
            return WebDAVProvider(profile: profile, password: password)
        }
    }
}

/// Shared helpers for POSIX style paths used by FTP, SFTP and WebDAV.
enum RemotePath {
    static func normalized(_ path: String) -> String {
        let parts = path.split(separator: "/").filter { !$0.isEmpty && $0 != "." }
        return "/" + parts.joined(separator: "/")
    }

    static func join(_ base: String, _ component: String) -> String {
        let trimmed = component.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let root = base.hasPrefix("/") ? base : "/" + base
        if trimmed.isEmpty { return root }
        return root.hasSuffix("/") ? root + trimmed : root + "/" + trimmed
    }

    static func parent(of path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        guard let index = trimmed.lastIndex(of: "/"), index != trimmed.startIndex else { return "/" }
        return String(trimmed[..<index])
    }

    static func lastComponent(_ path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        return String(trimmed.split(separator: "/").last ?? "")
    }
}
