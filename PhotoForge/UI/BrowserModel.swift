import Foundation

@MainActor
final class BrowserModel: ObservableObject {
    let location: StorageLocation
    @Published var path: String
    @Published var items: [RemoteItem] = []
    @Published var photoResults: [RemoteItem] = []
    @Published var isLoading = false
    @Published var errorText: String?
    @Published var statusText: String?
    private var currentPhotoQuery = ""

    init(location: StorageLocation, path: String? = nil) {
        self.location = location
        if let path {
            self.path = path
        } else {
            switch location {
            case .local: self.path = "/"
            case .external: self.path = "/"
            case .server(let profile): self.path = profile.basePath.isEmpty ? "/" : profile.basePath
            }
        }
    }

    var title: String {
        if path == "/" { return location.title }
        return RemotePath.lastComponent(path).isEmpty ? location.title : RemotePath.lastComponent(path)
    }

    private var provider: RemoteProvider? {
        guard let profile = location.profile else { return nil }
        return ServerStore.shared.provider(for: profile)
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            switch location {
            case .local:
                items = try LocalStore.list(path: path, in: location)
            case .external(let drive):
                statusText = ExternalDriveIndex.shared.isIndexed(drive) ? nil : "Indexing drive photos and folders…"
                try await ExternalDriveIndex.shared.ensureIndexed(drive)
                items = try LocalStore.list(path: path, in: location)
                statusText = nil
            case .server:
                guard let provider else { return }
                try await provider.connect()
                items = try await provider.list(path: path)
            }
            errorText = nil
        } catch {
            statusText = nil
            errorText = error.localizedDescription
            items = []
        }
    }

    func refresh() async {
        if let drive = location.drive {
            ExternalDriveIndex.shared.invalidate(drive)
        }
        await load()
        if !currentPhotoQuery.isEmpty {
            await searchPhotos(query: currentPhotoQuery)
        }
    }

    func searchPhotos(query: String) async {
        currentPhotoQuery = query
        guard let drive = location.drive, !query.isEmpty else {
            photoResults = []
            return
        }
        photoResults = []
        do {
            let results = try await ExternalDriveIndex.shared.searchPhotos(on: drive, query: query)
            guard !Task.isCancelled else { return }
            photoResults = results
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
            photoResults = []
        }
    }

    func createFolder(named name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            switch location {
            case .local, .external:
                _ = try LocalStore.createDirectory(path: path, name: trimmed, in: location)
            case .server:
                guard let provider else { return }
                try await provider.createDirectory(path: RemotePath.join(path, trimmed))
            }
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    func delete(_ targets: [RemoteItem]) async {
        for item in targets {
            do {
                switch location {
                case .local, .external:
                    try LocalStore.delete(item.path, in: location)
                case .server:
                    guard let provider else { return }
                    try await provider.remove(path: item.path, isDirectory: item.isDirectory)
                }
            } catch {
                errorText = error.localizedDescription
                await refresh()
                return
            }
        }
        await refresh()
    }

    func rename(_ item: RemoteItem, to newName: String) async {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name else { return }
        do {
            switch location {
            case .local, .external:
                try LocalStore.rename(path: item.path, to: trimmed, in: location)
            case .server:
                guard let provider else { return }
                try await provider.rename(from: item.path,
                                          to: RemotePath.join(RemotePath.parent(of: item.path), trimmed))
            }
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// Copies picked files into local storage or uploads them to a server.
    func importFiles(_ urls: [URL]) async {
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                switch location {
                case .local, .external:
                    try LocalStore.importFile(url, to: path, in: location)
                case .server:
                    guard let provider else { return }
                    let target = RemotePath.join(path, url.lastPathComponent)
                    statusText = "Uploading \(url.lastPathComponent)"
                    try await provider.upload(localURL: url, to: target) { _ in }
                }
            } catch {
                errorText = error.localizedDescription
                statusText = nil
                return
            }
        }
        statusText = nil
        await refresh()
    }
}
