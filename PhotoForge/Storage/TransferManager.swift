import Foundation

enum StorageLocation: Hashable, Identifiable {
    case local
    case external(ExternalDrive)
    case server(ServerProfile)

    var id: String {
        switch self {
        case .local: return "local"
        case .external(let drive): return "external:\(drive.id.uuidString)"
        case .server(let profile): return profile.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .local: return "On My iPhone"
        case .external(let drive): return drive.name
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

    var externalDrive: ExternalDrive? {
        if case .external(let drive) = self { return drive }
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
    static func localURL(path: String, in location: StorageLocation) throws -> URL {
        switch location {
        case .local:
            return path == "/" ? root : URL(fileURLWithPath: path)
        case .external:
            throw RemoteError.unsupported("Local file access is unavailable for external drives")
        case .server:
            throw RemoteError.unsupported("Local file access is unavailable for network servers")
        }
    }

    @MainActor
    static func list(path: String, in location: StorageLocation = .local) throws -> [RemoteItem] {
        let scoped = try localURL(path: path, in: location)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = try FileManager.default.contentsOfDirectory(at: scoped,
                                                                   includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])
        return contents.compactMap { item in
            let values = try? item.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false
            return RemoteItem(name: item.lastPathComponent,
                              path: itemPath(item, in: location),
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
        let parent = try localURL(path: path, in: location)
        let targetName = try uniqueName(name, location: location, directoryURL: parent)
        let target = parent.appendingPathComponent(targetName, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return itemPath(target, in: location)
    }

    @MainActor
    static func delete(_ path: String, in location: StorageLocation = .local) throws {
        let item = try localURL(path: path, in: location)
        try FileManager.default.removeItem(at: item)
    }

    @MainActor
    static func transfer(from path: String,
                         source: StorageLocation,
                         toDirectory: String,
                         destination: StorageLocation,
                         move: Bool) throws {
        let sourceFile = try localURL(path: path, in: source)
        let destinationFolder = try localURL(path: toDirectory, in: destination)
        let targetName = try uniqueName(sourceFile.lastPathComponent,
                                        location: destination,
                                        directoryURL: destinationFolder)
        let target = destinationFolder.appendingPathComponent(targetName)

        if move && source.id == destination.id {
            try FileManager.default.moveItem(at: sourceFile, to: target)
        } else {
            try FileManager.default.copyItem(at: sourceFile, to: target)
            if move {
                try FileManager.default.removeItem(at: sourceFile)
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
            throw RemoteError.unsupported("Use the external drive browser to rename files")
        case .server:
            throw RemoteError.unsupported("Local file access is unavailable for network servers")
        }
        let source = try localURL(path: path, in: location)
        let parent = try localURL(path: parentPath, in: location)
        let targetName = try uniqueName(name, location: location, directoryURL: parent)
        let target = parent.appendingPathComponent(targetName)
        try FileManager.default.moveItem(at: source, to: target)
    }

    @MainActor
    static func uniqueTarget(name: String, in directory: String, location: StorageLocation) throws -> URL {
        let folder = try localURL(path: directory, in: location)
        let targetName = try uniqueName(name, location: location, directoryURL: folder)
        return folder.appendingPathComponent(targetName)
    }

    @MainActor
    static func uniqueName(_ name: String, location: StorageLocation, directoryURL: URL) throws -> String {
        switch location {
        case .local:
            break
        case .external:
            throw RemoteError.unsupported("Use the external drive browser for external storage")
        case .server:
            throw RemoteError.unsupported("Local file access is unavailable for network servers")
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

    private static func itemPath(_ item: URL, in location: StorageLocation) -> String {
        switch location {
        case .local:
            return item.path
        case .external:
            return item.path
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
            completionRevision += 1
        }
    }

    private func copy(item: RemoteItem, source: StorageLocation, destination: StorageLocation,
                      destinationPath: String, move: Bool, jobID: UUID) async throws {
        if move,
           source.id == destination.id,
           source.externalDrive != nil,
           RemotePath.parent(of: item.path) == destinationPath {
            return
        }
        if move, source == destination, RemotePath.parent(of: item.path) == destinationPath {
            return
        }
        switch (source, destination) {
        case (.local, .local):
            try LocalStore.transfer(from: item.path,
                                    source: source,
                                    toDirectory: destinationPath,
                                    destination: destination,
                                    move: move)

        case (.local, .external(let drive)):
            let sourceFile = try LocalStore.localURL(path: item.path, in: source)
            try await ExternalDriveStore.shared.copyIn(sourceFile,
                                                       to: drive,
                                                       directory: destinationPath,
                                                       name: item.name)
            if move { try LocalStore.delete(item.path, in: source) }

        case (.external(let drive), .local):
            let target = try LocalStore.uniqueTarget(name: item.name, in: destinationPath, location: destination)
            try await ExternalDriveStore.shared.copyOut(drive, path: item.path, to: target)
            if move { try await ExternalDriveStore.shared.delete(drive, path: item.path) }

        case (.external(let sourceDrive), .external(let destinationDrive)):
            if item.isDirectory, sourceDrive.id == destinationDrive.id {
                let sourcePath = item.path
                let destinationPrefix = sourcePath.hasSuffix("/") ? sourcePath : sourcePath + "/"
                if destinationPath == sourcePath || destinationPath.hasPrefix(destinationPrefix) {
                    throw RemoteError.protocolError("A folder cannot be copied into itself or one of its subfolders.")
                }
            }
            if sourceDrive.id == destinationDrive.id {
                try await ExternalDriveStore.shared.copyWithin(sourceDrive,
                                                               path: item.path,
                                                               directory: destinationPath,
                                                               name: item.name,
                                                               move: move)
            } else {
                let temporary = temporaryURL(for: item.name)
                defer { try? FileManager.default.removeItem(at: temporary) }
                try await ExternalDriveStore.shared.copyOut(sourceDrive, path: item.path, to: temporary)
                try await ExternalDriveStore.shared.copyIn(temporary,
                                                           to: destinationDrive,
                                                           directory: destinationPath,
                                                           name: item.name)
                if move { try await ExternalDriveStore.shared.delete(sourceDrive, path: item.path) }
            }

        case (.external(let drive), .server(let profile)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder upload") }
            let temporary = temporaryURL(for: item.name)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try await ExternalDriveStore.shared.copyOut(drive, path: item.path, to: temporary)
            try await provider(profile).upload(localURL: temporary,
                                               to: RemotePath.join(destinationPath, item.name)) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try await ExternalDriveStore.shared.delete(drive, path: item.path) }

        case (.server(let profile), .external(let drive)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder download") }
            let temporary = temporaryURL(for: item.name)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try await provider(profile).download(path: item.path, to: temporary) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            try await ExternalDriveStore.shared.copyIn(temporary,
                                                       to: drive,
                                                       directory: destinationPath,
                                                       name: item.name)
            if move { try? await provider(profile).remove(path: item.path, isDirectory: false) }

        case (.local, .server(let profile)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder upload") }
            let sourceFile = try LocalStore.localURL(path: item.path, in: source)
            try await provider(profile).upload(localURL: sourceFile,
                                               to: RemotePath.join(destinationPath, item.name)) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try LocalStore.delete(item.path, in: source) }

        case (.server(let profile), .local):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder download") }
            let target = try LocalStore.uniqueTarget(name: item.name, in: destinationPath, location: destination)
            try await provider(profile).download(path: item.path, to: target) { [weak self] value in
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
