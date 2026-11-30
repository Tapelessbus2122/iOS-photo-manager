import Combine
import Foundation

struct ExternalDrive: Codable, Hashable, Identifiable {
    let id: UUID
    var name: String
    var bookmarkData: Data

    init(id: UUID = UUID(), name: String, bookmarkData: Data) {
        self.id = id
        self.name = name
        self.bookmarkData = bookmarkData
    }
}

struct ExternalDriveAccess {
    let url: URL
    private let scopeURL: URL
    private let didStartAccessing: Bool

    init(url: URL, scopeURL: URL, didStartAccessing: Bool) {
        self.url = url
        self.scopeURL = scopeURL
        self.didStartAccessing = didStartAccessing
    }

    func close() {
        if didStartAccessing {
            scopeURL.stopAccessingSecurityScopedResource()
        }
    }
}

@MainActor
final class ExternalDriveStore: ObservableObject {
    static let shared = ExternalDriveStore()

    @Published private(set) var drives: [ExternalDrive] = []

    private let defaultsKey = "photoforge.externalDrives"

    private init() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let saved = try? JSONDecoder().decode([ExternalDrive].self, from: data) else { return }
        drives = saved
    }

    func add(_ url: URL) throws -> ExternalDrive {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let name = url.lastPathComponent.isEmpty ? "External Drive" : url.lastPathComponent
        let drive = ExternalDrive(name: name,
                                  bookmarkData: try url.bookmarkData(options: []))
        try persist(drives + [drive])
        return drive
    }

    func remove(_ drive: ExternalDrive) throws {
        try persist(drives.filter { $0.id != drive.id })
    }

    func access(_ drive: ExternalDrive, path: String) throws -> ExternalDriveAccess {
        let components = path.split(separator: "/").map(String.init)
        guard components.allSatisfy({ $0 != "." && $0 != ".." && !$0.contains("\0") }) else {
            throw RemoteError.protocolError("Invalid external drive path")
        }

        let current = drives.first(where: { $0.id == drive.id }) ?? drive
        var isStale = false
        let root = try URL(resolvingBookmarkData: current.bookmarkData,
                           options: [],
                           relativeTo: nil,
                           bookmarkDataIsStale: &isStale)
        let didStartAccessing = root.startAccessingSecurityScopedResource()

        if isStale {
            do {
                let refreshed = ExternalDrive(id: current.id,
                                              name: current.name,
                                              bookmarkData: try root.bookmarkData(options: []))
                try persist(drives.map { $0.id == current.id ? refreshed : $0 })
            } catch {
                if didStartAccessing {
                    root.stopAccessingSecurityScopedResource()
                }
                throw error
            }
        }

        let target = components.reduce(root) { $0.appendingPathComponent($1) }
        return ExternalDriveAccess(url: target,
                                   scopeURL: root,
                                   didStartAccessing: didStartAccessing)
    }

    func list(_ drive: ExternalDrive, path: String) throws -> [RemoteItem] {
        let directory = try access(drive, path: path)
        defer { directory.close() }

        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = try FileManager.default.contentsOfDirectory(at: directory.url,
                                                                   includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])
        return contents.compactMap { item in
            let values = try? item.resourceValues(forKeys: Set(keys))
            return RemoteItem(name: item.lastPathComponent,
                              path: RemotePath.join(path, item.lastPathComponent),
                              isDirectory: values?.isDirectory ?? false,
                              size: Int64(values?.fileSize ?? 0),
                              modified: values?.contentModificationDate)
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func createDirectory(_ drive: ExternalDrive, path: String, name: String) throws -> String {
        try validateComponent(name)
        let directory = try access(drive, path: path)
        defer { directory.close() }

        let target = uniqueURL(named: name, in: directory.url)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return RemotePath.join(path, target.lastPathComponent)
    }

    func delete(_ drive: ExternalDrive, path: String) throws {
        let item = try access(drive, path: path)
        defer { item.close() }
        try FileManager.default.removeItem(at: item.url)
    }

    func rename(_ drive: ExternalDrive, path: String, to name: String) throws {
        try validateComponent(name)
        let parentPath = RemotePath.parent(of: path)
        let directory = try access(drive, path: parentPath)
        defer { directory.close() }

        let source = directory.url.appendingPathComponent(RemotePath.lastComponent(path))
        let target = uniqueURL(named: name, in: directory.url)
        try FileManager.default.moveItem(at: source, to: target)
    }

    private func persist(_ updated: [ExternalDrive]) throws {
        let data = try JSONEncoder().encode(updated)
        UserDefaults.standard.set(data, forKey: defaultsKey)
        drives = updated
    }

    private func uniqueURL(named name: String, in directory: URL) -> URL {
        let candidate = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }

        let fileName = URL(fileURLWithPath: name)
        let base = fileName.deletingPathExtension().lastPathComponent
        let ext = fileName.pathExtension
        var counter = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            let next = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: next.path) { return next }
            counter += 1
        }
    }

    private func validateComponent(_ name: String) throws {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\0"), name != ".", name != ".." else {
            throw RemoteError.protocolError("Enter a valid file or folder name")
        }
    }
}
