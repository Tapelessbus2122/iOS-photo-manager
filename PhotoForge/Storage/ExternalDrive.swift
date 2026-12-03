import Foundation

/// A folder the user granted PhotoForge access to — typically the root of an
/// external USB-C or Lightning drive. The security-scoped bookmark keeps access
/// working across launches without needing a fresh picker session every time.
struct ExternalDrive: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var bookmarkData: Data
}

@MainActor
final class ExternalDriveStore: ObservableObject {
    static let shared = ExternalDriveStore()

    @Published private(set) var drives: [ExternalDrive] = []

    private let defaultsKey = "photoforge.externalDrives"
    private var resolvedURLs: [UUID: URL] = [:]

    init() {
        load()
    }

    func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([ExternalDrive].self, from: data) else { return }
        drives = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(drives) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    /// Creates a bookmark for the folder the user picked and remembers the drive.
    func register(url: URL) throws {
        AppDiagnostics.record("external_drive.register_requested is_file_url=\(url.isFileURL) has_directory_path=\(url.hasDirectoryPath)")
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard accessed else {
            AppDiagnostics.record("external_drive.register_access_denied")
            throw RemoteError.connection("PhotoForge could not access the selected folder.")
        }
        // LiveContainer widens every picker to files as well as folders, so a
        // tap on a file comes back as the selection.
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            AppDiagnostics.record("external_drive.register_not_directory")
            throw RemoteError.connection("Select the drive itself or a folder on it, then tap Open.")
        }

        // On iOS the bookmark is security scoped implicitly; `.withSecurityScope`
        // is macOS only, so create and resolve with the default options.
        do {
            let bookmark = try url.bookmarkData(options: .minimalBookmark,
                                                includingResourceValuesForKeys: nil,
                                                relativeTo: nil)
            let name = url.lastPathComponent.isEmpty ? "External Drive" : url.lastPathComponent

            drives.append(ExternalDrive(name: name, bookmarkData: bookmark))
            persist()
            AppDiagnostics.record("external_drive.register_succeeded name=\(name)")
        } catch {
            AppDiagnostics.recordError("external_drive.register_failed", error: error)
            throw error
        }
    }

    func delete(_ drive: ExternalDrive) {
        ExternalDriveIndex.shared.invalidate(drive)
        resolvedURLs.removeValue(forKey: drive.id)
        drives.removeAll { $0.id == drive.id }
        persist()
    }

    /// Resolves the bookmark back to a URL. The URL is cached so that
    /// `beginAccess` and `endAccess` always pair up on the same URL object.
    func resolvedURL(for drive: ExternalDrive) -> URL? {
        if let cached = resolvedURLs[drive.id] { return cached }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: drive.bookmarkData,
                                 options: [],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else {
            resolvedURLs.removeValue(forKey: drive.id)
            return nil
        }
        resolvedURLs[drive.id] = url
        return url
    }

    /// Starts security-scoped access for the drive and returns its root URL.
    /// Call `endAccess(_:)` on the same drive when the operation is done.
    func beginAccess(_ drive: ExternalDrive) throws -> URL {
        guard let url = resolvedURL(for: drive) else {
            throw RemoteError.connection("Drive “\(drive.name)” is not available. Reconnect it and try again.")
        }
        _ = url.startAccessingSecurityScopedResource()
        return url
    }

    func endAccess(_ drive: ExternalDrive) {
        resolvedURLs[drive.id]?.stopAccessingSecurityScopedResource()
    }
}
