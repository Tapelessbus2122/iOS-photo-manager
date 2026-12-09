import Foundation

@MainActor
final class ExternalDriveIndex {
    static let shared = ExternalDriveIndex()

    private struct IndexedItem: Codable, Sendable {
        let name: String
        let path: String
        let isDirectory: Bool
        let size: Int64
        let modified: Date?

        var remoteItem: RemoteItem {
            RemoteItem(name: name, path: path, isDirectory: isDirectory, size: size, modified: modified)
        }
    }

    private struct Snapshot: Codable, Sendable {
        let version: Int
        let folders: [String: [IndexedItem]]
        let photos: [IndexedItem]
    }

    private struct IndexingTask {
        let token: UUID
        let task: Task<Snapshot, Error>
    }

    private var snapshots: [UUID: Snapshot] = [:]
    private var indexingTasks: [UUID: IndexingTask] = [:]
    private var generations: [UUID: Int] = [:]

    private init() {}

    func isIndexed(_ drive: ExternalDrive) -> Bool {
        snapshot(for: drive) != nil
    }

    func clearCachedIndexes() throws {
        snapshots.removeAll()
        let directory = indexDirectory
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            AppDiagnostics.recordError("external_drive.index_cache_clear_failed", error: error)
            throw error
        }
    }

    func ensureIndexed(_ drive: ExternalDrive) async throws {
        let root = try ExternalDriveStore.shared.beginAccess(drive)
        defer { ExternalDriveStore.shared.endAccess(drive) }

        if snapshot(for: drive) != nil { return }
        let generation = generations[drive.id, default: 0]
        if let indexing = indexingTasks[drive.id] {
            do {
                let result = try await indexing.task.value
                guard generations[drive.id, default: 0] == generation else {
                    try await ensureIndexed(drive)
                    return
                }
                if snapshots[drive.id] == nil {
                    snapshots[drive.id] = result
                    persist(result, for: drive)
                }
                return
            } catch {
                guard generations[drive.id, default: 0] == generation else {
                    try await ensureIndexed(drive)
                    return
                }
                throw error
            }
        }

        AppDiagnostics.record("external_drive.index_started")
        let task = Task.detached(priority: .utility) {
            try Self.scan(root: root)
        }
        let token = UUID()
        indexingTasks[drive.id] = IndexingTask(token: token, task: task)

        do {
            let result = try await task.value
            guard generations[drive.id, default: 0] == generation else {
                if indexingTasks[drive.id]?.token == token {
                    indexingTasks.removeValue(forKey: drive.id)
                }
                try await ensureIndexed(drive)
                return
            }
            let snapshot = result
            snapshots[drive.id] = snapshot
            if indexingTasks[drive.id]?.token == token {
                indexingTasks.removeValue(forKey: drive.id)
            }
            persist(snapshot, for: drive)
            AppDiagnostics.record("external_drive.index_completed folders=\(snapshot.folders.count) photos=\(snapshot.photos.count)")
        } catch {
            if indexingTasks[drive.id]?.token == token {
                indexingTasks.removeValue(forKey: drive.id)
            }
            if generations[drive.id, default: 0] != generation {
                try await ensureIndexed(drive)
                return
            }
            AppDiagnostics.recordError("external_drive.index_failed", error: error)
            throw error
        }
    }

    func cachedListing(for drive: ExternalDrive, path: String) -> [RemoteItem]? {
        snapshot(for: drive)?.folders[path]?.map(\.remoteItem)
    }

    func allPhotos(on drive: ExternalDrive) async throws -> [RemoteItem] {
        try await ensureIndexed(drive)
        return (snapshot(for: drive)?.photos ?? []).map(\.remoteItem)
    }

    func searchPhotos(on drive: ExternalDrive, query: String) async throws -> [RemoteItem] {
        guard !query.isEmpty else { return [] }
        try await ensureIndexed(drive)
        let needle = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return (snapshot(for: drive)?.photos ?? []).filter { item in
            item.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).contains(needle)
                || item.path.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).contains(needle)
        }.map(\.remoteItem)
    }

    func invalidate(_ drive: ExternalDrive) {
        snapshots.removeValue(forKey: drive.id)
        generations[drive.id, default: 0] += 1
        indexingTasks.removeValue(forKey: drive.id)
        do {
            try FileManager.default.removeItem(at: indexURL(for: drive))
        } catch {
            if (error as? CocoaError)?.code != .fileNoSuchFile {
                AppDiagnostics.recordError("external_drive.index_cache_remove_failed", error: error)
            }
        }
    }

    private func snapshot(for drive: ExternalDrive) -> Snapshot? {
        if let cached = snapshots[drive.id] { return cached }
        guard let data = try? Data(contentsOf: indexURL(for: drive)),
              let decoded = try? JSONDecoder().decode(Snapshot.self, from: data),
              decoded.version == 1 else {
            return nil
        }
        snapshots[drive.id] = decoded
        return decoded
    }

    private func persist(_ snapshot: Snapshot, for drive: ExternalDrive) {
        do {
            let directory = indexDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: indexURL(for: drive), options: .atomic)
        } catch {
            AppDiagnostics.recordError("external_drive.index_cache_write_failed", error: error)
        }
    }

    private var indexDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExternalDriveIndex", isDirectory: true)
    }

    private func indexURL(for drive: ExternalDrive) -> URL {
        indexDirectory.appendingPathComponent("\(drive.id.uuidString).json")
    }

    private nonisolated static func scan(root: URL) throws -> Snapshot {
        let fileManager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var folders: [String: [IndexedItem]] = ["/": []]
        var photos: [IndexedItem] = []
        var pending: [(url: URL, path: String)] = [(root, "/")]
        let rootPath = root.standardizedFileURL.path

        while let (directory, directoryPath) = pending.popLast() {
            let children = try fileManager.contentsOfDirectory(at: directory,
                                                               includingPropertiesForKeys: Array(keys),
                                                               options: [.skipsHiddenFiles])
            var entries: [IndexedItem] = []
            for child in children {
                let values = try? child.resourceValues(forKeys: keys)
                let itemPath = relativePath(of: child, rootPath: rootPath)
                let isDirectory = values?.isDirectory ?? false
                let item = IndexedItem(name: child.lastPathComponent,
                                       path: itemPath,
                                       isDirectory: isDirectory,
                                       size: Int64(values?.fileSize ?? 0),
                                       modified: values?.contentModificationDate)
                entries.append(item)

                if isDirectory {
                    folders[itemPath] = []
                    if values?.isSymbolicLink != true {
                        pending.append((child, itemPath))
                    }
                } else if photoExtensions.contains(child.pathExtension.lowercased()) {
                    photos.append(item)
                }
            }
            folders[directoryPath] = sorted(entries)
        }

        return Snapshot(version: 1,
                        folders: folders,
                        photos: photos.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending })
    }

    private nonisolated static func relativePath(of url: URL, rootPath: String) -> String {
        let path = url.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard path.hasPrefix(prefix) else { return "/" + url.lastPathComponent }
        return "/" + String(path.dropFirst(prefix.count))
    }

    private nonisolated static func sorted(_ items: [IndexedItem]) -> [IndexedItem] {
        items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private nonisolated static let photoExtensions: Set<String> = [
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2",
        "tif", "tiff", "jpg", "jpeg", "heic", "heif", "hif", "png",
        "mp4", "mov", "m4v", "mts", "m2ts"
    ]
}
