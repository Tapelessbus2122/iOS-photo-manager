import Foundation
import UIKit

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

    private final class PersistGenerationCoordinator: @unchecked Sendable {
        private let lock = NSLock()
        private var generations: [UUID: Int] = [:]

        func setGeneration(_ generation: Int, for driveID: UUID) {
            lock.lock()
            generations[driveID] = generation
            lock.unlock()
        }

        func matches(_ generation: Int, for driveID: UUID) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return generations[driveID, default: 0] == generation
        }
    }

    private var snapshots: [UUID: Snapshot] = [:]
    private var indexingTasks: [UUID: IndexingTask] = [:]
    private var generations: [UUID: Int] = [:]
    private let persistQueue = DispatchQueue(
        label: "com.tapelessbus.photoforge.external-drive-index-persist",
        qos: .utility
    )
    private let persistCoordinator = PersistGenerationCoordinator()
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.snapshots.removeAll()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func isIndexed(_ drive: ExternalDrive) -> Bool {
        snapshot(for: drive) != nil
    }

    func clearCachedIndexes() throws {
        snapshots.removeAll()
        for driveID in generations.keys {
            let nextGen = generations[driveID, default: 0] + 1
            generations[driveID] = nextGen
            persistCoordinator.setGeneration(nextGen, for: driveID)
        }
        indexingTasks.removeAll()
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

        if snapshots[drive.id] != nil { return }
        let generation = generations[drive.id, default: 0]

        let diskURL = indexURL(for: drive)
        if let cachedFromDisk = await Task.detached(priority: .utility, operation: {
            Self.loadSnapshotFromDisk(at: diskURL)
        }).value {
            guard generations[drive.id, default: 0] == generation else {
                try await ensureIndexed(drive)
                return
            }
            if snapshots[drive.id] == nil {
                snapshots[drive.id] = cachedFromDisk
            }
            return
        }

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
        let photos = snapshot(for: drive)?.photos ?? []
        return await Task.detached(priority: .userInitiated) {
            let needle = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return photos.filter { item in
                item.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).contains(needle)
                    || item.path.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).contains(needle)
            }.map(\.remoteItem)
        }.value
    }

    func invalidate(_ drive: ExternalDrive) {
        snapshots.removeValue(forKey: drive.id)
        let nextGeneration = generations[drive.id, default: 0] + 1
        generations[drive.id] = nextGeneration
        persistCoordinator.setGeneration(nextGeneration, for: drive.id)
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
        guard let decoded = Self.loadSnapshotFromDisk(at: indexURL(for: drive)) else {
            return nil
        }
        snapshots[drive.id] = decoded
        return decoded
    }

    private nonisolated static func loadSnapshotFromDisk(at url: URL) -> Snapshot? {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Snapshot.self, from: data),
              decoded.version == 1 else {
            return nil
        }
        return decoded
    }

    private func persist(_ snapshot: Snapshot, for drive: ExternalDrive) {
        let driveID = drive.id
        let generation = generations[driveID, default: 0]
        persistCoordinator.setGeneration(generation, for: driveID)
        let directory = indexDirectory
        let fileURL = indexURL(for: drive)
        let coordinator = persistCoordinator

        persistQueue.async {
            guard coordinator.matches(generation, for: driveID) else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                guard coordinator.matches(generation, for: driveID) else { return }
                try data.write(to: fileURL, options: .atomic)
            } catch {
                AppDiagnostics.recordError("external_drive.index_cache_write_failed", error: error)
            }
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
            try autoreleasepool {
                let children = try fileManager.contentsOfDirectory(at: directory,
                                                                   includingPropertiesForKeys: Array(keys),
                                                                   options: [.skipsHiddenFiles])
                var entries: [IndexedItem] = []
                entries.reserveCapacity(children.count)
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
