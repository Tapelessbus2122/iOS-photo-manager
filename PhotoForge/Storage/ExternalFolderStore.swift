import Combine
import Foundation
import UniformTypeIdentifiers

struct ExternalFolderEntry: Codable, Hashable, Identifiable, Sendable {
    let path: String
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date?

    var id: String { path }
}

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
    @Published private(set) var indexes: [UUID: [ExternalFolderEntry]] = [:]

    private let defaultsKey = "photoforge.externalFolders"
    private var indexDirectoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExternalFolderIndexes", isDirectory: true)
    }

    private init() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([ExternalFolder].self, from: data) else { return }
        folders = decoded
    }

    func add(_ url: URL) async throws -> ExternalFolder {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let bookmarkData = try url.bookmarkData(options: [])
        let entries = try await Task.detached(priority: .utility) {
            try Self.scan(root: url)
        }.value
        let folderName = url.lastPathComponent.isEmpty ? "External Drive" : url.lastPathComponent
        let folder = ExternalFolder(name: folderName, bookmarkData: bookmarkData)
        try writeIndex(entries, for: folder.id)

        var updated = folders
        updated.append(folder)
        do {
            try persist(updated)
        } catch {
            try? FileManager.default.removeItem(at: indexURL(for: folder.id))
            throw error
        }
        indexes[folder.id] = entries
        return folder
    }

    func remove(_ folder: ExternalFolder) throws {
        try persist(folders.filter { $0.id != folder.id })
        indexes.removeValue(forKey: folder.id)
        let indexURL = indexURL(for: folder.id)
        if FileManager.default.fileExists(atPath: indexURL.path) {
            try FileManager.default.removeItem(at: indexURL)
        }
    }

    func ensureIndexed(_ folder: ExternalFolder) async throws {
        guard indexes[folder.id] == nil else { return }
        let url = indexURL(for: folder.id)
        if FileManager.default.fileExists(atPath: url.path),
           let entries = try? await Task.detached(priority: .utility, operation: {
               let data = try Data(contentsOf: url)
               return try JSONDecoder().decode([ExternalFolderEntry].self, from: data)
           }).value {
            indexes[folder.id] = entries
            return
        }
        try await reindex(folder)
    }

    func reindex(_ folder: ExternalFolder) async throws {
        let root = try access(folder, path: "/")
        defer { root.close() }
        let rootURL = root.url
        let entries = try await Task.detached(priority: .utility) {
            try Self.scan(root: rootURL)
        }.value
        try writeIndex(entries, for: folder.id)
        indexes[folder.id] = entries
    }

    func items(for folder: ExternalFolder, at path: String) throws -> [RemoteItem] {
        guard let entries = indexes[folder.id] else {
            throw ExternalFolderError.indexUnavailable
        }
        return entries
            .filter { RemotePath.parent(of: $0.path) == path }
            .map {
                RemoteItem(name: $0.name,
                           path: $0.path,
                           isDirectory: $0.isDirectory,
                           size: $0.size,
                           modified: $0.modified)
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    func uniqueName(_ name: String, in folder: ExternalFolder, directory: String) throws -> String {
        guard let entries = indexes[folder.id] else {
            throw ExternalFolderError.indexUnavailable
        }
        let existing = Set(entries.lazy
            .filter { RemotePath.parent(of: $0.path) == directory }
            .map(\.name))
        guard existing.contains(name) else { return name }

        let fileName = URL(fileURLWithPath: name)
        let ext = fileName.pathExtension
        let base = ext.isEmpty ? name : fileName.deletingPathExtension().lastPathComponent
        var counter = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            if !existing.contains(candidate) { return candidate }
            counter += 1
        }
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
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        let didStartAccessing = root.startAccessingSecurityScopedResource()

        let target = components.reduce(root) { $0.appendingPathComponent($1) }
        let scopedURL = ScopedFileURL(url: target, scopeURL: root, alreadyAccessing: didStartAccessing)
        if isStale {
            do {
                let refreshedData = try root.bookmarkData(options: [])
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

    private func indexURL(for id: UUID) -> URL {
        indexDirectoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    private func writeIndex(_ entries: [ExternalFolderEntry], for id: UUID) throws {
        try FileManager.default.createDirectory(at: indexDirectoryURL,
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(entries)
        try data.write(to: indexURL(for: id), options: .atomic)
    }

    nonisolated private static func scan(root: URL) throws -> [ExternalFolderEntry] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .contentTypeKey
        ]
        var entries: [ExternalFolderEntry] = []

        func visit(_ directory: URL, at path: String) throws {
            let children = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
            for child in children {
                let values = try? child.resourceValues(forKeys: keys)
                guard values?.isSymbolicLink != true else { continue }
                var isDirectory = values?.isDirectory == true
                    || values?.contentType?.conforms(to: .folder) == true
                if !isDirectory {
                    var isFileSystemDirectory = ObjCBool(false)
                    _ = FileManager.default.fileExists(atPath: child.path,
                                                       isDirectory: &isFileSystemDirectory)
                    isDirectory = isFileSystemDirectory.boolValue || child.hasDirectoryPath
                }
                let childPath = RemotePath.join(path, child.lastPathComponent)
                entries.append(ExternalFolderEntry(
                    path: childPath,
                    name: child.lastPathComponent,
                    isDirectory: isDirectory,
                    size: Int64(values?.fileSize ?? 0),
                    modified: values?.contentModificationDate
                ))
                if isDirectory {
                    try visit(child, at: childPath)
                }
            }
        }

        try visit(root, at: "/")
        return entries.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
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
    case invalidPath
    case indexUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidPath:
            return "The selected path is invalid."
        case .indexUnavailable:
            return "This drive has not been indexed yet. Refresh the drive and try again."
        }
    }
}
