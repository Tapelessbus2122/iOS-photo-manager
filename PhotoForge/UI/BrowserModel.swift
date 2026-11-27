import Foundation

@MainActor
final class BrowserModel: ObservableObject {
    let location: StorageLocation
    @Published var path: String
    @Published var items: [RemoteItem] = []
    @Published var isLoading = false
    @Published var errorText: String?
    @Published var statusText: String?

    init(location: StorageLocation, path: String? = nil) {
        self.location = location
        if let path {
            self.path = path
        } else {
            switch location {
            case .local: self.path = "/"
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
                items = try LocalStore.list(path: path)
            case .server:
                guard let provider else { return }
                try await provider.connect()
                items = try await provider.list(path: path)
            }
            errorText = nil
        } catch {
            errorText = error.localizedDescription
            items = []
        }
    }

    func createFolder(named name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            switch location {
            case .local:
                _ = try LocalStore.createDirectory(path: path, name: trimmed)
            case .server:
                guard let provider else { return }
                try await provider.createDirectory(path: RemotePath.join(path, trimmed))
            }
            await load()
        } catch {
            errorText = error.localizedDescription
        }
    }

    func delete(_ targets: [RemoteItem]) async {
        for item in targets {
            do {
                switch location {
                case .local:
                    try LocalStore.delete(item.path)
                case .server:
                    guard let provider else { return }
                    try await provider.remove(path: item.path, isDirectory: item.isDirectory)
                }
            } catch {
                errorText = error.localizedDescription
                return
            }
        }
        await load()
    }

    func rename(_ item: RemoteItem, to newName: String) async {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name else { return }
        do {
            switch location {
            case .local:
                let parent = URL(fileURLWithPath: item.path).deletingLastPathComponent()
                let destination = LocalStore.unique(parent.appendingPathComponent(trimmed))
                try FileManager.default.moveItem(atPath: item.path, toPath: destination.path)
            case .server:
                guard let provider else { return }
                try await provider.rename(from: item.path, to: RemotePath.join(RemotePath.parent(of: item.path), trimmed))
            }
            await load()
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// Copies picked files into the current folder (local) or uploads them.
    func importFiles(_ urls: [URL]) async {
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                switch location {
                case .local:
                    let target = LocalStore.unique(URL(fileURLWithPath: path == "/" ? LocalStore.root.path : path)
                        .appendingPathComponent(url.lastPathComponent))
                    try FileManager.default.copyItem(at: url, to: target)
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
        await load()
    }
}
