import Foundation

enum StorageLocation: Hashable, Identifiable {
    case local
    case server(ServerProfile)

    var id: String {
        switch self {
        case .local: return "local"
        case .server(let profile): return profile.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .local: return "On My iPhone"
        case .server(let profile): return profile.displayName
        }
    }

    var symbol: String {
        switch self {
        case .local: return "iphone"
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

    static func list(path: String) throws -> [RemoteItem] {
        let url = path == "/" ? root : URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = try FileManager.default.contentsOfDirectory(at: url,
                                                                   includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])
        return contents.compactMap { item in
            let values = try? item.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false
            return RemoteItem(name: item.lastPathComponent,
                              path: item.path,
                              isDirectory: isDirectory,
                              size: Int64(values?.fileSize ?? 0),
                              modified: values?.contentModificationDate)
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func createDirectory(path: String, name: String) throws -> String {
        let parent = path == "/" ? root : URL(fileURLWithPath: path)
        let target = unique(parent.appendingPathComponent(name, isDirectory: true))
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target.path
    }

    static func delete(_ path: String) throws {
        try FileManager.default.removeItem(atPath: path)
    }

    static func move(from: String, toDirectory: String) throws -> String {
        let destination = unique(URL(fileURLWithPath: toDirectory).appendingPathComponent(URL(fileURLWithPath: from).lastPathComponent))
        try FileManager.default.moveItem(atPath: from, toPath: destination.path)
        return destination.path
    }

    static func copy(from: String, toDirectory: String) throws -> String {
        let destination = unique(URL(fileURLWithPath: toDirectory).appendingPathComponent(URL(fileURLWithPath: from).lastPathComponent))
        try FileManager.default.copyItem(atPath: from, toPath: destination.path)
        return destination.path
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

    static func siblingPath(for path: String, in directory: String) -> String {
        RemotePath.join(directory, URL(fileURLWithPath: path).lastPathComponent)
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
    }

    private func copy(item: RemoteItem, source: StorageLocation, destination: StorageLocation,
                      destinationPath: String, move: Bool, jobID: UUID) async throws {
        let destinationItemPath = uniqueRemotePath(name: item.name, in: destinationPath, location: destination)

        switch (source, destination) {
        case (.local, .local):
            _ = move ? try LocalStore.move(from: item.path, toDirectory: destinationPath)
                     : try LocalStore.copy(from: item.path, toDirectory: destinationPath)

        case (.local, .server(let profile)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder upload") }
            try await provider(profile).upload(localURL: URL(fileURLWithPath: item.path),
                                               to: destinationItemPath) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try? LocalStore.delete(item.path) }

        case (.server(let profile), .local):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder download") }
            let target = LocalStore.unique(URL(fileURLWithPath: destinationPath).appendingPathComponent(item.name))
            try await provider(profile).download(path: item.path, to: target) { [weak self] value in
                Task { @MainActor in self?.update(jobID) { $0.progress = value } }
            }
            if move { try? await provider(profile).remove(path: item.path, isDirectory: false) }

        case (.server(let sourceProfile), .server(let destinationProfile)):
            guard !item.isDirectory else { throw RemoteError.unsupported("folder copy between servers") }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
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
            try? FileManager.default.removeItem(at: temporary)
        }
    }

    private func provider(_ profile: ServerProfile) -> RemoteProvider {
        ServerStore.shared.provider(for: profile)
    }

    private func uniqueRemotePath(name: String, in directory: String, location: StorageLocation) -> String {
        switch location {
        case .local:
            let directoryURL = URL(fileURLWithPath: directory)
            return LocalStore.unique(directoryURL.appendingPathComponent(name)).path
        case .server:
            return RemotePath.join(directory, name)
        }
    }

    private func update(_ id: UUID, _ body: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        body(&jobs[index])
    }
}
