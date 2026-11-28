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
    func connect() async throws
    func disconnect() async
    func list(path: String) async throws -> [RemoteItem]
    func download(path: String, to localURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws
    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws
    func createDirectory(path: String) async throws
    func remove(path: String, isDirectory: Bool) async throws
    func move(from: String, to: String) async throws
    func rename(from: String, to: String) async throws
}

enum RemoteProviderFactory {
    static func make(profile: ServerProfile, password: String) -> RemoteProvider {
        switch profile.kind {
        case .smb:
            return SMBProvider(profile: profile, password: password)
        case .ftp:
            return FTPProvider(profile: profile, password: password)
        case .sftp:
            return SFTPProvider(profile: profile, password: password)
        case .webdav:
            return WebDAVProvider(profile: profile, password: password)
        }
    }
}

/// Shared helpers for POSIX style paths used by FTP, SFTP and WebDAV.
enum RemotePath {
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
