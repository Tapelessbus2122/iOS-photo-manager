import Foundation

enum StorageLocation: Hashable, Identifiable {
    case local
    case external(ExternalFolder)
    case server(ServerProfile)

    var id: String {
        switch self {
        case .local: return "local"
        case .external(let folder): return folder.id.uuidString
        case .server(let profile): return profile.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .local: return "On My iPhone"
        case .external(let folder): return folder.name
        case .server(let profile): return profile.displayName
        }
    }

    var symbol: String {
        switch self {
        case .local: return "iphone"
        case .external: return "externaldrive"
        case .server(let profile): return profile.kind.symbol
        }
    }

    var profile: ServerProfile? {
        if case .server(let profile) = self { return profile }
        return nil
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
    static func scopedURL(path: String, in location: StorageLocation) throws -> ScopedFileURL {
        switch location {
        case .local:
            return ScopedFileURL(url: path == "/" ? root : URL(fileURLWithPath: path))
        case .external(let folder):
            return try ExternalFolderStore.shared.access(folder, path: path)
        case .server:
            throw RemoteError.unsupported("Local file access is unavailable for network servers")
        }
    }

    @MainActor
    static func list(path: String, in location: StorageLocation = .local) throws -> [RemoteItem] {
        if case .external(let folder) = location {
            return try ExternalFolderStore.shared.items(for: folder, at: path)
        }
        let scoped = try scopedURL(path: path, in: location)
        defer { scoped.close() }
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = try FileManager.default.contentsOfDirectory(at: scoped.url,
                                                                   includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])
        return contents.compactMap { item in
            let values = try? item.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false
            return RemoteItem(name: item.lastPathComponent,
                              path: itemPath(item, parent: path, in: location),
                              isDirectory: isDirectory,
                              size: Int64(values?.fileSize ?? 0),
                              modified: values?.contentModificationDate)
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    @MainActor
    static func createDirectory(path: String, name: String, in location: StorageLocation = .local) throws -> String {
        try validateComponent(name)
        let parent = try scopedURL(path: path, in: location)
        defer { parent.close() }
        let targetName = try uniqueName(name, in: path, location: location, directoryURL: parent.url)
        let target = parent.url.appendingPathComponent(targetName, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return itemPath(target, parent: path, in: location)
    }

    @MainActor
    static func delete(_ path: String, in location: StorageLocation = .local) throws {
        let item = try scopedURL(path: path, in: location)
        defer { item.close() }
        try FileManager.default.removeItem(at: item.url)
    }

    @MainActor
    static func transfer(from path: String,
                         source: StorageLocation,
                         toDirectory: String,
                         destination: StorageLocation,
                         move: Bool) throws {
        let sourceFile = try scopedURL(path: path, in: source)
        defer { sourceFile.close() }
        let destinationFolder = try scopedURL(path: toDirectory, in: destination)
        defer { destinationFolder.close() }
        let targetName = try uniqueName(sourceFile.url.lastPathComponent,
                                        in: toDirectory,
                                        location: destination,
                                        directoryURL: destinationFolder.url)
        let target = destinationFolder.url.appendingPathComponent(targetName)

        if move && source.id == destination.id {
            try FileManager.default.moveItem(at: sourceFile.url, to: target)
        } else {
            try FileManager.default.copyItem(at: sourceFile.url, to: target)
            if move {
                try FileManager.default.removeItem(at: sourceFile.url)
            }
        }
    }

    @MainActor
    static func rename(path: String, to name: String, in location: StorageLocation) throws {
        try validateComponent(name)
        let parentPath: String
        switch location {
        case .local:
            parentPath = URL(fileURLWithPath: path).deletingLastPathComponent().path
        case .external:
            parentPath = RemotePath.parent(of: path)
        case .server:
            throw RemoteError.unsupported("Local file access is unavailable for network servers")
        }
        let source = try scopedURL(path: path, in: location)
        defer { source.close() }
        let parent = try scopedURL(path: parentPath, in: location)
        defer { parent.close() }
        let targetName = try uniqueName(name, in: parentPath, location: location, directoryURL: parent.url)
        let target = parent.url.appendingPathComponent(targetName)
        try FileManager.default.moveItem(at: source.url, to: target)
    }

    @MainActor
    static func uniqueTarget(name: String, in directory: String, location: StorageLocation) throws -> ScopedFileURL {
        let folder = try scopedURL(path: directory, in: location)
        let targetName = try uniqueName(name, in: directory, location: location, directoryURL: folder.url)
        let target = folder.url.appendingPathComponent(targetName)
        folder.close()
        if case .external(let externalFolder) = location {
            let targetPath = RemotePath.join(directory, targetName)
            return try ExternalFolderStore.shared.accessTarget(externalFolder, path: targetPath)
        }
        return ScopedFileURL(url: target)
    }

    @MainActor
    static func uniqueName(_ name: String,
                          in directory: String,
                          location: StorageLocation,
                          directoryURL: URL) throws -> String {
        if case .external(let folder) = location {
            return try ExternalFolderStore.shared.uniqueName(name, in: folder, directory: directory)
        }
        return unique(directoryURL.appendingPathComponent(name)).lastPathComponent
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

    private static func itemPath(_ item: URL, parent: String, in location: StorageLocation) -> String {
        switch location {
        case .local:
            return item.path
        case .external:
            return RemotePath.join(parent, item.lastPathComponent)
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
    @Published var indexError: String?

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
        Task { await run(snapshot, source: source, destination: destination, destinationPath: destinationPath, move: move) }
    }

    private func run(_ entries: [(RemoteItem, UUID)], source: StorageLocation,
                     destination: StorageLocation, destinationPath: String, move: Bool) async {
        isBusy = true
        defer { isBusy = false }

        for (item, id) in entries {
            update(id) { $0.status = .running }
            do {
                try await copy(item: item, source: source, destination: destination,
                               destinationPath: destinationPath, move: move, jobID: id)
                update(id) { $0.status = .finished; $0.progress = 1 }
            } catch {
                update(id) { $0.status = .failed; $0.message = error.localizedDescription }
            }
        }

        var foldersToReindex: [UUID: (folder: ExternalFolder, paths: Set<String>)] = [:]
        func addIndexPath(_ path: String, for folder: ExternalFolder) {
            if var current = foldersToReindex[folder.id] {
                current.paths.insert(path)
                foldersToReindex[folder.id] = current
            } else {
                foldersToReindex[folder.id] = (folder, [path])
            }
        }

        if case .external(let folder) = destination {
            addIndexPath(destinationPath, for: folder)
        }
        if move, case .external(let folder) = source {
            for (item, _) in entries {
                addIndexPath(RemotePath.parent(of: item.path), for: folder)
            }
        }
        var indexErrors: [String] = []
        for target in foldersToReindex.values {
            for path in target.paths.sorted() {
                do {
                    try await ExternalFolderStore.shared.reindex(target.folder, at: path)
                } catch {
                    indexErrors.append("\(target.folder.name) \(path): \(error.localizedDescription)")
                }
            }
        }
        indexError = indexErrors.isEmpty ? nil : indexErrors.joined(separator: "\n")
        completionRevision += 1
    }

    private func copy(item: RemoteItem, source: StorageLocation, destination: StorageLocation,
                      destinationPath: String, move: Bool, jobID: UUID) async throws {
        switch (source, destination) {
        case (.local, .local),
             (.local, .external(_)),
             (.external(_), .local),
             (.external(_), .external(_)):
            try LocalStore.transfer(from: item.path,
                                    source: source,
                                    toDirectory: destinationPath,
                                    destination: destination,
                                    move: move)

        case (.local, .server(let profile)),
             (.external(_), .server(let profile)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder upload") }
            let sourceFile = try LocalStore.scopedURL(path: item.path, in: source)
            defer { sourceFile.close() }
            try await provider(profile).upload(localURL: sourceFile.url,
                                               to: RemotePath.join(destinationPath, item.name)) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try LocalStore.delete(item.path, in: source) }

        case (.server(let profile), .local),
             (.server(let profile), .external(_)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder download") }
            let target = try LocalStore.uniqueTarget(name: item.name, in: destinationPath, location: destination)
            defer { target.close() }
            try await provider(profile).download(path: item.path, to: target.url) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try? await provider(profile).remove(path: item.path, isDirectory: false) }

        case (.server(let sourceProfile), .server(let destinationProfile)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder copy between servers") }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let destinationItemPath = RemotePath.join(destinationPath, item.name)
            try await provider(sourceProfile).download(path: item.path, to: temporary) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value * 0.5 } }
            }
            if sourceProfile.id == destinationProfile.id && move {
                try await provider(sourceProfile).move(from: item.path, to: destinationItemPath)
            } else {
                try await provider(destinationProfile).upload(localURL: temporary, to: destinationItemPath) { [weak self] value in
                    Task { @MainActor in self?.update(jobID) { $0.progress = 0.5 + value * 0.5 } }
                }
                if move { try? await provider(sourceProfile).remove(path: item.path, isDirectory: false) }
            }
        }
    }

    private func provider(_ profile: ServerProfile) -> RemoteProvider {
        ServerStore.shared.provider(for: profile)
    }

    private func update(_ id: UUID, _ body: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        body(&jobs[index])
    }
}
