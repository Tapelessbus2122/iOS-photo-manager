import Foundation
import UIKit

enum StorageLocation: Hashable, Identifiable {
    case local
    case external(ExternalDrive)
    case server(ServerProfile)

    var id: String {
        switch self {
        case .local: return "local"
        case .external(let drive): return "external-\(drive.id.uuidString)"
        case .server(let profile): return profile.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .local:
            return UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone"
        case .external(let drive): return drive.name
        case .server(let profile): return profile.displayName
        }
    }

    var symbol: String {
        switch self {
        case .local:
            return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        case .external: return "externaldrive"
        case .server(let profile): return profile.kind.symbol
        }
    }

    var profile: ServerProfile? {
        if case .server(let profile) = self { return profile }
        return nil
    }

    var drive: ExternalDrive? {
        if case .external(let drive) = self { return drive }
        return nil
    }

    var isLocalFilesystem: Bool {
        switch self {
        case .local, .external: return true
        case .server: return false
        }
    }
}

enum LocalStore {
    static var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var exports: URL {
        root.appendingPathComponent("Exports", isDirectory: true)
    }

    static func prepare() {
        try? FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
    }

    @MainActor
    static func localURL(path: String, in location: StorageLocation) throws -> URL {
        switch location {
        case .local:
            return path == "/" ? root : URL(fileURLWithPath: path)
        case .external(let drive):
            guard let rootURL = ExternalDriveStore.shared.resolvedURL(for: drive) else {
                throw RemoteError.connection("Drive “\(drive.name)” is not available. Reconnect it and try again.")
            }
            return externalURL(path: path, root: rootURL)
        case .server:
            throw RemoteError.unsupported("Local file access is unavailable for network servers")
        }
    }

    @MainActor
    static func list(path: String, in location: StorageLocation = .local) throws -> [RemoteItem] {
        try withLocalAccess(location) { root in
            if let drive = location.drive,
               let cached = ExternalDriveIndex.shared.cachedListing(for: drive, path: path) {
                return cached
            }
            let directory = url(path: path, root: root, location: location)
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
            let contents = try FileManager.default.contentsOfDirectory(at: directory,
                                                                       includingPropertiesForKeys: keys,
                                                                       options: [.skipsHiddenFiles])
            return contents.compactMap { item in
                let values = try? item.resourceValues(forKeys: Set(keys))
                let isDirectory = values?.isDirectory ?? false
                return RemoteItem(name: item.lastPathComponent,
                                  path: itemPath(item, location: location, root: root),
                                  isDirectory: isDirectory,
                                  size: Int64(values?.fileSize ?? 0),
                                  modified: values?.contentModificationDate)
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    @MainActor
    static func createDirectory(path: String, name: String, in location: StorageLocation = .local) throws -> String {
        try validateComponent(name)
        let createdPath = try withLocalAccess(location) { root in
            let parent = url(path: path, root: root, location: location)
            let targetName = try uniqueName(name, in: parent)
            let target = parent.appendingPathComponent(targetName, isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            return itemPath(target, location: location, root: root)
        }
        invalidateIndex(for: location)
        return createdPath
    }

    @MainActor
    static func delete(_ path: String, in location: StorageLocation = .local) throws {
        try withLocalAccess(location) { root in
            try FileManager.default.removeItem(at: url(path: path, root: root, location: location))
        }
        invalidateIndex(for: location)
    }

    @MainActor
    static func transfer(from path: String,
                         source: StorageLocation,
                         toDirectory: String,
                         destination: StorageLocation,
                         move: Bool) throws {
        try withLocalAccess(source) { sourceRoot in
            try withLocalAccess(destination) { destinationRoot in
                let sourceFile = url(path: path, root: sourceRoot, location: source)
                let destinationFolder = url(path: toDirectory, root: destinationRoot, location: destination)
                let targetName = try uniqueName(sourceFile.lastPathComponent, in: destinationFolder)
                let target = destinationFolder.appendingPathComponent(targetName)

                if move && source.id == destination.id {
                    try FileManager.default.moveItem(at: sourceFile, to: target)
                } else {
                    try FileManager.default.copyItem(at: sourceFile, to: target)
                    if move {
                        try FileManager.default.removeItem(at: sourceFile)
                    }
                }
                invalidateIndex(for: source)
                invalidateIndex(for: destination)
            }
        }
    }

    @MainActor
    static func rename(path: String, to name: String, in location: StorageLocation) throws {
        try validateComponent(name)
        try withLocalAccess(location) { root in
            let source = url(path: path, root: root, location: location)
            let parent = source.deletingLastPathComponent()
            let targetName = try uniqueName(name, in: parent)
            let target = parent.appendingPathComponent(targetName)
            try FileManager.default.moveItem(at: source, to: target)
        }
        invalidateIndex(for: location)
    }

    @MainActor
    static func uniqueTarget(name: String, in directory: String, location: StorageLocation) throws -> URL {
        try withLocalAccess(location) { root in
            let folder = url(path: directory, root: root, location: location)
            let targetName = try uniqueName(name, in: folder)
            return folder.appendingPathComponent(targetName)
        }
    }

    /// Copies a file (typically from the document picker) into the given folder.
    @MainActor
    static func importFile(_ source: URL, to path: String, in location: StorageLocation) throws {
        try withLocalAccess(location) { root in
            let targetDirectory = url(path: path, root: root, location: location)
            let targetName = try uniqueName(source.lastPathComponent, in: targetDirectory)
            let target = targetDirectory.appendingPathComponent(targetName)
            try FileManager.default.copyItem(at: source, to: target)
        }
        invalidateIndex(for: location)
    }

    private static func uniqueName(_ name: String, in directory: URL) throws -> String {
        unique(directory.appendingPathComponent(name)).lastPathComponent
    }

    @MainActor
    private static func invalidateIndex(for location: StorageLocation) {
        if let drive = location.drive {
            ExternalDriveIndex.shared.invalidate(drive)
        }
    }

    static func unique(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var counter = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            counter += 1
        }
    }

    // MARK: - URL helpers

    /// Runs `body` with the location's root URL, holding security-scoped access
    /// open for external drives while the body executes.
    @MainActor
    private static func withLocalAccess<T>(_ location: StorageLocation, _ body: (URL) throws -> T) throws -> T {
        switch location {
        case .local:
            return try body(root)
        case .external(let drive):
            let rootURL = try ExternalDriveStore.shared.beginAccess(drive)
            defer { ExternalDriveStore.shared.endAccess(drive) }
            return try body(rootURL)
        case .server:
            throw RemoteError.unsupported("Local file access is unavailable for network servers")
        }
    }

    private static func url(path: String, root: URL, location: StorageLocation) -> URL {
        switch location {
        case .local:
            return path == "/" ? root : URL(fileURLWithPath: path)
        case .external:
            return externalURL(path: path, root: root)
        case .server:
            return root
        }
    }

    private static func externalURL(path: String, root: URL) -> URL {
        guard path != "/" && !path.isEmpty else { return root }
        return path.split(separator: "/").map(String.init).reduce(root) { $0.appendingPathComponent($1) }
    }

    private static func itemPath(_ item: URL, location: StorageLocation, root: URL) -> String {
        switch location {
        case .local:
            return item.path
        case .external:
            let rootPath = root.standardizedFileURL.path
            let itemPathString = item.standardizedFileURL.path
            guard itemPathString.hasPrefix(rootPath) else { return "/" + item.lastPathComponent }
            let relative = itemPathString.dropFirst(rootPath.count)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return relative.isEmpty ? "/" : "/" + relative
        case .server:
            return item.path
        }
    }

    private static func validateComponent(_ name: String) throws {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\0"), name != ".", name != ".." else {
            throw RemoteError.protocolError("Enter a valid file or folder name")
        }
    }
}

@MainActor
final class TransferManager: ObservableObject {
    struct Job: Identifiable {
        let id = UUID()
        var title: String
        var detail: String
        var progress: Double = 0
        var status: JobStatus = .queued
        var message: String = ""
    }

    @Published private(set) var jobs: [Job] = []
    @Published private(set) var isBusy = false
    @Published private(set) var completionRevision = 0

    var activeText: String? {
        jobs.first(where: { $0.status == .running })?.title
    }

    func transfer(_ items: [RemoteItem], from source: StorageLocation, to destination: StorageLocation,
                  destinationPath: String, move: Bool) {
        guard !items.isEmpty else { return }
        for item in items {
            jobs.append(Job(title: item.name,
                            detail: "\(source.title) → \(destination.title)",
                            status: .queued))
        }
        let snapshot = Array(zip(items, jobs.suffix(items.count).map(\.id)))
        let usesNetwork = !source.isLocalFilesystem || !destination.isLocalFilesystem
        let verb = move ? "Move" : "Copy"
        let payload = BackgroundJobPayload.filesOperation(
            itemNames: items.map(\.name),
            move: move,
            destinationTitle: destination.title
        )
        _ = JobManager.shared.enqueue(
            kind: .filesOperation,
            title: "\(verb) \(items.count) item\(items.count == 1 ? "" : "s")",
            subtitle: "\(source.title) → \(destination.title)",
            totalItems: items.count,
            payload: payload,
            requiresNetwork: usesNetwork
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.run(
                snapshot,
                source: source,
                destination: destination,
                destinationPath: destinationPath,
                move: move,
                jobContext: context
            )
        }
    }

    private func run(_ entries: [(RemoteItem, UUID)], source: StorageLocation,
                     destination: StorageLocation, destinationPath: String, move: Bool,
                     jobContext: JobExecutionContext) async -> BackgroundJobOutcome {
        isBusy = true
        defer { isBusy = false }

        var failures = 0
        var lastError: String?
        let total = max(1, entries.count)

        for (index, pair) in entries.enumerated() {
            let (item, id) = pair
            if Task.isCancelled || jobContext.taskHandle.isCancelled {
                update(id) { $0.status = .cancelled }
                return jobContext.taskHandle.isExpired ? .interrupted : .cancelled
            }
            do {
                try await jobContext.waitIfPaused(nil)
            } catch {
                update(id) { $0.status = .cancelled }
                return jobContext.taskHandle.isExpired ? .interrupted : .cancelled
            }

            await jobContext.updateProgress(
                Double(index) / Double(total),
                index,
                entries.count,
                "\(item.name) (\(index + 1)/\(entries.count))",
                nil,
                nil
            )
            update(id) { $0.status = .running }
            do {
                try await copy(item: item, source: source, destination: destination,
                               destinationPath: destinationPath, move: move, jobID: id)
                update(id) { $0.status = .finished; $0.progress = 1 }
            } catch {
                update(id) { $0.status = .failed; $0.message = error.localizedDescription }
                failures += 1
                lastError = error.localizedDescription
            }
            completionRevision += 1
        }

        pruneCompletedJobsIfNeeded()

        if jobContext.taskHandle.isExpired {
            return .interrupted
        }
        if failures > 0 {
            return .needsAttention("\(failures) file\(failures == 1 ? "" : "s") failed: \(lastError ?? "Unknown error")")
        }
        let verb = move ? "Moved" : "Copied"
        return .finished(subtitle: "\(verb) \(entries.count) item\(entries.count == 1 ? "" : "s")")
    }

    private func copy(item: RemoteItem, source: StorageLocation, destination: StorageLocation,
                      destinationPath: String, move: Bool, jobID: UUID) async throws {
        if move, source == destination, RemotePath.parent(of: item.path) == destinationPath {
            return
        }

        let sourceAcquired = acquire(source)
        let destinationAcquired = acquire(destination)
        defer {
            if sourceAcquired { release(source) }
            if destinationAcquired { release(destination) }
        }

        switch (source.isLocalFilesystem, destination.isLocalFilesystem) {
        case (true, true):
            let sourceFile = try LocalStore.localURL(path: item.path, in: source)
            let destinationFolder = try LocalStore.localURL(path: destinationPath, in: destination)
            let moveOnSameLocation = move && source.id == destination.id
            try await Task.detached(priority: .userInitiated) {
                let candidate = destinationFolder.appendingPathComponent(sourceFile.lastPathComponent)
                let target = LocalStore.unique(candidate)
                if moveOnSameLocation {
                    try FileManager.default.moveItem(at: sourceFile, to: target)
                } else {
                    try FileManager.default.copyItem(at: sourceFile, to: target)
                    if move {
                        try FileManager.default.removeItem(at: sourceFile)
                    }
                }
            }.value
            if let drive = source.drive {
                ExternalDriveIndex.shared.invalidate(drive)
            }
            if let drive = destination.drive {
                ExternalDriveIndex.shared.invalidate(drive)
            }

        case (true, false):
            guard let profile = destination.profile else { return }
            guard !item.isDirectory else { throw RemoteError.unsupported("folder upload") }
            let sourceFile = try LocalStore.localURL(path: item.path, in: source)
            let throttle = ProgressThrottle()
            try await provider(profile).upload(localURL: sourceFile,
                                               to: RemotePath.join(destinationPath, item.name)) { [weak self] value in
                guard throttle.shouldEmit(value) else { return }
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try LocalStore.delete(item.path, in: source) }

        case (false, true):
            guard let profile = source.profile else { return }
            guard !item.isDirectory else { throw RemoteError.unsupported("folder download") }
            let target = try LocalStore.uniqueTarget(name: item.name, in: destinationPath, location: destination)
            let throttle = ProgressThrottle()
            try await provider(profile).download(path: item.path, to: target) { [weak self] value in
                guard throttle.shouldEmit(value) else { return }
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try? await provider(profile).remove(path: item.path, isDirectory: false) }

        case (false, false):
            guard let sourceProfile = source.profile, let destinationProfile = destination.profile else { return }
            guard !item.isDirectory else { throw RemoteError.unsupported("folder copy between servers") }
            let destinationItemPath = RemotePath.join(destinationPath, item.name)
            if sourceProfile.id == destinationProfile.id && move {
                try await provider(sourceProfile).move(from: item.path, to: destinationItemPath)
                update(jobID) { $0.progress = 1 }
                return
            }

            let temporary = temporaryURL(for: item.name)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let dlThrottle = ProgressThrottle()
            try await provider(sourceProfile).download(path: item.path, to: temporary) { [weak self] value in
                let scaled = value * 0.5
                guard dlThrottle.shouldEmit(scaled) else { return }
                Task { @MainActor in self?.update(jobID) { $0.progress = scaled } }
            }
            let ulThrottle = ProgressThrottle()
            try await provider(destinationProfile).upload(localURL: temporary,
                                                          to: destinationItemPath) { [weak self] value in
                let scaled = 0.5 + value * 0.5
                guard ulThrottle.shouldEmit(scaled) else { return }
                Task { @MainActor in self?.update(jobID) { $0.progress = scaled } }
            }
            if move { try? await provider(sourceProfile).remove(path: item.path, isDirectory: false) }
        }
    }

    private func pruneCompletedJobsIfNeeded(limit: Int = 100) {
        var terminalCount = 0
        for job in jobs where job.status != .queued && job.status != .running {
            terminalCount += 1
        }
        guard terminalCount > limit else { return }
        var toDrop = terminalCount - limit
        jobs.removeAll { job in
            guard toDrop > 0, job.status != .queued, job.status != .running else { return false }
            toDrop -= 1
            return true
        }
    }

    /// Holds security-scoped access open for an external drive while an async
    /// network operation reads from or writes to it.
    private func acquire(_ location: StorageLocation) -> Bool {
        guard case .external(let drive) = location else { return false }
        do {
            _ = try ExternalDriveStore.shared.beginAccess(drive)
            return true
        } catch {
            return false
        }
    }

    private func release(_ location: StorageLocation) {
        guard case .external(let drive) = location else { return }
        ExternalDriveStore.shared.endAccess(drive)
    }

    private func provider(_ profile: ServerProfile) -> RemoteProvider {
        ServerStore.shared.provider(for: profile)
    }

    private func temporaryURL(for name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ext = URL(fileURLWithPath: name).pathExtension
        return ext.isEmpty ? url : url.appendingPathExtension(ext)
    }

    private func update(_ id: UUID, _ body: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        body(&jobs[index])
    }
}
