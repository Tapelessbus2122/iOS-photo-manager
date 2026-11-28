import Combine
import Foundation

struct ExternalFolder: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var bookmarkData: Data

    init(id: UUID = UUID(), name: String, bookmarkData: Data) {
        self.id = id
        self.name = name
        self.bookmarkData = bookmarkData
    }
}

@MainActor
final class ExternalFolderStore: ObservableObject {
    static let shared = ExternalFolderStore()

    @Published private(set) var folders: [ExternalFolder] = []

    private let defaultsKey = "photoforge.externalFolders"

    private init() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([ExternalFolder].self, from: data) else { return }
        folders = decoded
    }

    func add(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else {
            throw ExternalFolderError.accessDenied
        }
        defer { url.stopAccessingSecurityScopedResource() }

        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw ExternalFolderError.notDirectory
        }

        let bookmarkData = try url.bookmarkData(options: [.withSecurityScope])
        var updated = folders
        updated.append(ExternalFolder(name: url.lastPathComponent, bookmarkData: bookmarkData))
        try persist(updated)
    }

    func remove(_ folder: ExternalFolder) throws {
        try persist(folders.filter { $0.id != folder.id })
    }

    func access(_ folder: ExternalFolder, path: String) throws -> ScopedFileURL {
        let components = path.split(separator: "/").map(String.init)
        guard components.allSatisfy({ $0 != "." && $0 != ".." }) else {
            throw ExternalFolderError.invalidPath
        }

        let currentFolder = folders.first(where: { $0.id == folder.id }) ?? folder
        var isStale = false
        let root = try URL(
            resolvingBookmarkData: currentFolder.bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        guard root.startAccessingSecurityScopedResource() else {
            throw ExternalFolderError.accessDenied
        }

        let target = components.reduce(root) { $0.appendingPathComponent($1) }
        let scopedURL = ScopedFileURL(url: target, scopeURL: root, alreadyAccessing: true)
        if isStale {
            do {
                let refreshedData = try root.bookmarkData(options: [.withSecurityScope])
                var updated = folders
                if let index = updated.firstIndex(where: { $0.id == folder.id }) {
                    updated[index].bookmarkData = refreshedData
                    try persist(updated)
                }
            } catch {
                scopedURL.close()
                throw error
            }
        }
        return scopedURL
    }

    private func persist(_ updated: [ExternalFolder]) throws {
        let data = try JSONEncoder().encode(updated)
        UserDefaults.standard.set(data, forKey: defaultsKey)
        folders = updated
    }
}

final class ScopedFileURL {
    let url: URL

    private let scopeURL: URL?
    private var isAccessing: Bool

    init(url: URL, scopeURL: URL? = nil, alreadyAccessing: Bool = false) {
        self.url = url
        self.scopeURL = scopeURL
        isAccessing = alreadyAccessing
    }

    func close() {
        guard isAccessing, let scopeURL else { return }
        isAccessing = false
        scopeURL.stopAccessingSecurityScopedResource()
    }

    deinit {
        close()
    }
}

private enum ExternalFolderError: LocalizedError {
    case accessDenied
    case notDirectory
    case invalidPath

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "PhotoForge could not access this folder. Re-add it from the Files picker."
        case .notDirectory:
            return "Choose a folder on the external drive."
        case .invalidPath:
            return "The selected path is invalid."
        }
    }
}
