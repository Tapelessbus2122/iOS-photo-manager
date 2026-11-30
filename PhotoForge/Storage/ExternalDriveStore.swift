import Combine
import Foundation

struct ExternalDrive: Codable, Hashable, Identifiable {
    let id: UUID
    var name: String
    var bookmarkData: Data

    init(id: UUID = UUID(), name: String, bookmarkData: Data) {
        self.id = id
        self.name = name
        self.bookmarkData = bookmarkData
    }
}

struct ExternalDriveAccess {
    let url: URL
    private let scopeURL: URL

    init(url: URL, scopeURL: URL) {
        self.url = url
        self.scopeURL = scopeURL
    }

    func close() {
        scopeURL.stopAccessingSecurityScopedResource()
    }
}

@MainActor
final class ExternalDriveStore: ObservableObject {
    static let shared = ExternalDriveStore()

    @Published private(set) var drives: [ExternalDrive] = []

    private let defaultsKey = "photoforge.externalDrives"

    private init() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let saved = try? JSONDecoder().decode([ExternalDrive].self, from: data) else { return }
        drives = saved
    }

    func add(_ url: URL) throws -> ExternalDrive {
        AppDiagnostics.record("external_drive.add_access_request")
        guard url.startAccessingSecurityScopedResource() else {
            AppDiagnostics.record("external_drive.add_access_denied")
            throw ExternalDriveError.accessDenied
        }
        defer { url.stopAccessingSecurityScopedResource() }
        AppDiagnostics.record("external_drive.add_access_granted")

        do {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else {
                throw RemoteError.protocolError("Select an external folder to continue")
            }
            let name = url.lastPathComponent.isEmpty ? "External Drive" : url.lastPathComponent
            let bookmark = try url.bookmarkData(options: .minimalBookmark,
                                                includingResourceValuesForKeys: nil,
                                                relativeTo: nil)
            let drive = ExternalDrive(name: name, bookmarkData: bookmark)
            AppDiagnostics.record("external_drive.bookmark_created")
            try persist(drives + [drive])
            AppDiagnostics.record("external_drive.saved")
            return drive
        } catch {
            AppDiagnostics.recordError("external_drive.add_failed", error: error)
            throw error
        }
    }

    func remove(_ drive: ExternalDrive) throws {
        try persist(drives.filter { $0.id != drive.id })
    }

    func access(_ drive: ExternalDrive, path: String) throws -> ExternalDriveAccess {
        let components = path.split(separator: "/").map(String.init)
        guard components.allSatisfy({ $0 != "." && $0 != ".." && !$0.contains("\0") }) else {
            throw RemoteError.protocolError("Invalid external drive path")
        }

        let current = drives.first(where: { $0.id == drive.id }) ?? drive
        var isStale = false
        let root = try URL(resolvingBookmarkData: current.bookmarkData,
                           options: [],
                           relativeTo: nil,
                           bookmarkDataIsStale: &isStale)
        AppDiagnostics.record("external_drive.bookmark_resolved stale=\(isStale)")
        guard root.startAccessingSecurityScopedResource() else {
            AppDiagnostics.record("external_drive.access_denied")
            throw ExternalDriveError.accessDenied
        }
        AppDiagnostics.record("external_drive.access_granted")

        do {
            if isStale {
                let refreshed = ExternalDrive(id: current.id,
                                              name: current.name,
                                              bookmarkData: try root.bookmarkData(options: .minimalBookmark,
                                                                                 includingResourceValuesForKeys: nil,
                                                                                 relativeTo: nil))
                try persist(drives.map { $0.id == current.id ? refreshed : $0 })
            }

            let target = components.reduce(root) { $0.appendingPathComponent($1) }
            return ExternalDriveAccess(url: target, scopeURL: root)
        } catch {
            AppDiagnostics.recordError("external_drive.access_failed", error: error)
            root.stopAccessingSecurityScopedResource()
            throw error
        }
    }

    func list(_ drive: ExternalDrive, path: String) throws -> [RemoteItem] {
        AppDiagnostics.record("external_drive.list_started")
        let directory = try access(drive, path: path)
        defer { directory.close() }

        let items = try Self.coordinateRead(at: directory.url) { coordinatedURL in
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
            let contents = try FileManager.default.contentsOfDirectory(at: coordinatedURL,
                                                                       includingPropertiesForKeys: keys,
                                                                       options: [.skipsHiddenFiles])
            return contents.compactMap { item in
                let values = try? item.resourceValues(forKeys: Set(keys))
                return RemoteItem(name: item.lastPathComponent,
                                  path: RemotePath.join(path, item.lastPathComponent),
                                  isDirectory: values?.isDirectory ?? false,
                                  size: Int64(values?.fileSize ?? 0),
                                  modified: values?.contentModificationDate)
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
        AppDiagnostics.record("external_drive.list_succeeded item_count=\(items.count)")
        return items
    }

    func createDirectory(_ drive: ExternalDrive, path: String, name: String) throws -> String {
        try validateComponent(name)
        let directory = try access(drive, path: path)
        defer { directory.close() }

        let target = uniqueURL(named: name, in: directory.url)
        let targetName = target.lastPathComponent
        try Self.coordinateWrite(at: directory.url) { coordinatedDirectory in
            try FileManager.default.createDirectory(at: coordinatedDirectory.appendingPathComponent(targetName),
                                                    withIntermediateDirectories: false)
        }
        return RemotePath.join(path, targetName)
    }

    func delete(_ drive: ExternalDrive, path: String) async throws {
        let item = try access(drive, path: path)
        defer { item.close() }
        let itemURL = item.url
        try await Task.detached(priority: .userInitiated) {
            try Self.coordinateDelete(at: itemURL)
        }.value
    }

    func rename(_ drive: ExternalDrive, path: String, to name: String) async throws {
        try validateComponent(name)
        try await copyWithin(drive,
                             path: path,
                             directory: RemotePath.parent(of: path),
                             name: name,
                             move: true)
    }

    @discardableResult
    func copyOut(_ drive: ExternalDrive, path: String, to destination: URL) async throws -> URL {
        let source = try access(drive, path: path)
        defer { source.close() }
        let sourceURL = source.url
        try await Task.detached(priority: .userInitiated) {
            try Self.coordinateRead(at: sourceURL) { coordinatedURL in
                try FileManager.default.copyItem(at: coordinatedURL, to: destination)
            }
        }.value
        return destination
    }

    @discardableResult
    func copyIn(_ source: URL,
                to drive: ExternalDrive,
                directory: String,
                name: String) async throws -> String {
        try validateComponent(name)
        let parent = try access(drive, path: directory)
        defer { parent.close() }
        let target = uniqueURL(named: name, in: parent.url)
        let sourceURL = source
        try await Task.detached(priority: .userInitiated) {
            try Self.coordinateWrite(at: target) { coordinatedURL in
                try FileManager.default.copyItem(at: sourceURL, to: coordinatedURL)
            }
        }.value
        return RemotePath.join(directory, target.lastPathComponent)
    }

    @discardableResult
    func copyWithin(_ drive: ExternalDrive,
                    path: String,
                    directory: String,
                    name: String,
                    move: Bool) async throws -> String {
        try validateComponent(name)
        let source = try access(drive, path: path)
        defer { source.close() }
        let parent = try access(drive, path: directory)
        defer { parent.close() }
        let target = uniqueURL(named: name, in: parent.url)
        let sourceURL = source.url
        try await Task.detached(priority: .userInitiated) {
            if move {
                try Self.coordinateMove(from: sourceURL, to: target)
            } else {
                try Self.coordinateCopy(from: sourceURL, to: target)
            }
        }.value
        return RemotePath.join(directory, target.lastPathComponent)
    }

    private func persist(_ updated: [ExternalDrive]) throws {
        let data = try JSONEncoder().encode(updated)
        UserDefaults.standard.set(data, forKey: defaultsKey)
        drives = updated
    }

    private func uniqueURL(named name: String, in directory: URL) -> URL {
        let candidate = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }

        let fileName = URL(fileURLWithPath: name)
        let base = fileName.deletingPathExtension().lastPathComponent
        let ext = fileName.pathExtension
        var counter = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            let next = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: next.path) { return next }
            counter += 1
        }
    }

    private func validateComponent(_ name: String) throws {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\0"), name != ".", name != ".." else {
            throw RemoteError.protocolError("Enter a valid file or folder name")
        }
    }

    nonisolated private static func coordinateRead<T>(at url: URL, operation: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            result = Result { try operation(coordinatedURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw ExternalDriveError.coordinationFailed }
        return try result.get()
    }

    nonisolated private static func coordinateWrite<T>(at url: URL, operation: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            result = Result { try operation(coordinatedURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw ExternalDriveError.coordinationFailed }
        return try result.get()
    }

    nonisolated private static func coordinateDelete(at url: URL) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var operationError: Error?
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { coordinatedURL in
            do {
                try FileManager.default.removeItem(at: coordinatedURL)
            } catch {
                operationError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }

    nonisolated private static func coordinateCopy(from source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var operationError: Error?
        coordinator.coordinate(readingItemAt: source,
                                options: [],
                                writingItemAt: destination,
                                options: [],
                                error: &coordinationError) { coordinatedSource, coordinatedDestination in
            do {
                try FileManager.default.copyItem(at: coordinatedSource, to: coordinatedDestination)
            } catch {
                operationError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }

    nonisolated private static func coordinateMove(from source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var operationError: Error?
        coordinator.coordinate(writingItemAt: source,
                               options: .forMoving,
                               writingItemAt: destination,
                               options: [],
                               error: &coordinationError) { coordinatedSource, coordinatedDestination in
            do {
                try FileManager.default.moveItem(at: coordinatedSource, to: coordinatedDestination)
            } catch {
                operationError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }

    private enum ExternalDriveError: LocalizedError {
        case accessDenied
        case coordinationFailed

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                return "PhotoForge could not access this folder. Select it again in Files to restore permission."
            case .coordinationFailed:
                return "The Files app could not coordinate access to this item. Try again."
            }
        }
    }
}
