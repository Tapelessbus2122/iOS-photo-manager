import Foundation
import ImageIO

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
        } catch {
            errorText = error.localizedDescription
            await refresh()
            return
        }
        do {
            try PhotoAnnotationStore.renameAnnotation(
                for: item,
                to: RemotePath.join(RemotePath.parent(of: item.path), trimmed),
                in: location
            )
        } catch {
            errorText = "Renamed \(item.name), but could not keep its photo tags: \(error.localizedDescription)"
        }
        await refresh()
    }

    func batchRenamePhotos(_ targets: [RemoteItem], prefix: String) async {
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        for (index, item) in targets.enumerated() {
            let ext = URL(fileURLWithPath: item.name).pathExtension
            let baseName = "\(trimmed)_\(String(format: "%03d", index + 1))"
            let newName = ext.isEmpty ? baseName : "\(baseName).\(ext)"
            do {
                switch location {
                case .local, .external:
                    try LocalStore.rename(path: item.path, to: newName, in: location)
                case .server:
                    guard let provider else { return }
                    try await provider.rename(from: item.path,
                                              to: RemotePath.join(RemotePath.parent(of: item.path), newName))
                }
            } catch {
                errorText = "Could not rename \(item.name): \(error.localizedDescription)"
                await refresh()
                return
            }
            do {
                try PhotoAnnotationStore.renameAnnotation(
                    for: item,
                    to: RemotePath.join(RemotePath.parent(of: item.path), newName),
                    in: location
                )
            } catch {
                errorText = "Renamed \(item.name), but could not keep its photo tags: \(error.localizedDescription)"
                await refresh()
                return
            }
        }
        await refresh()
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

    func importPhotosByCaptureDate(_ urls: [URL]) async {
        let supportedExtensions: Set<String> = FeatureFlags.isVideoSupportEnabled
            ? PhotoFileFormat.allMediaExtensionsLower
            : [
                "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2",
                "tif", "tiff", "jpg", "jpeg", "heic", "heif", "hif", "png"
            ]
        var folderPaths: [String: String] = [:]
        var failures: [String] = []
        var serverProvider: RemoteProvider?
        var remoteFolders: [String: String] = [:]

        do {
            if case .server = location {
                guard let provider else { return }
                try await provider.connect()
                serverProvider = provider
                let entries = try await provider.list(path: path)
                remoteFolders = Dictionary(uniqueKeysWithValues:
                    entries.filter { $0.isDirectory }.map { ($0.name, $0.path) })
            }

            for url in urls {
                statusText = "Organizing \(url.lastPathComponent)"
                guard supportedExtensions.contains(url.pathExtension.lowercased()) else {
                    failures.append("\(url.lastPathComponent): unsupported media type")
                    continue
                }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let folderName = Self.captureDateFolderName(for: url)
                do {
                    let folderPath: String
                    if let cached = folderPaths[folderName] {
                        folderPath = cached
                    } else {
                        switch location {
                        case .local, .external:
                            if let existing = try LocalStore.list(path: path, in: location)
                                .first(where: { $0.isDirectory && $0.name == folderName }) {
                                folderPath = existing.path
                            } else {
                                folderPath = try LocalStore.createDirectory(path: path, name: folderName, in: location)
                            }
                        case .server:
                            guard let serverProvider else { return }
                            if let existing = remoteFolders[folderName] {
                                folderPath = existing
                            } else {
                                let newPath = RemotePath.join(path, folderName)
                                try await serverProvider.createDirectory(path: newPath)
                                folderPath = newPath
                                remoteFolders[folderName] = newPath
                            }
                        }
                        folderPaths[folderName] = folderPath
                    }

                    switch location {
                    case .local, .external:
                        try LocalStore.importFile(url, to: folderPath, in: location)
                    case .server:
                        guard let serverProvider else { return }
                        let existingNames = Set(try await serverProvider.list(path: folderPath)
                            .filter { !$0.isDirectory }
                            .map(\.name))
                        let destinationName = Self.uniqueImportName(url.lastPathComponent,
                                                                    existingNames: existingNames)
                        try await serverProvider.upload(localURL: url,
                                                        to: RemotePath.join(folderPath, destinationName)) { _ in }
                    }
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        } catch {
            errorText = error.localizedDescription
        }

        if !failures.isEmpty {
            errorText = failures.prefix(4).joined(separator: "\n")
        }
        statusText = nil
        await refresh()
    }

    private final class BrowserCaptureDateFormatterBox: @unchecked Sendable {
        private let lock = NSLock()
        private let exifCaptureDateFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            return formatter
        }()
        private let folderDateFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter
        }()

        nonisolated init() {}

        nonisolated func parseExifDate(_ text: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            return exifCaptureDateFormatter.date(from: text)
        }

        nonisolated func formatFolderDate(_ date: Date) -> String {
            lock.lock()
            defer { lock.unlock() }
            return folderDateFormatter.string(from: date)
        }
    }

    private nonisolated static let captureDateFormatters = BrowserCaptureDateFormatterBox()

    private nonisolated static func captureDateFolderName(for url: URL) -> String {
        var date: Date?
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOpts as CFDictionary) as? [CFString: Any] {
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            let dateString = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (tiff[kCGImagePropertyTIFFDateTime] as? String)
            if let dateString {
                date = captureDateFormatters.parseExifDate(dateString)
            }
        }
        guard let date else { return "Undated" }
        return captureDateFormatters.formatFolderDate(date)
    }

    private nonisolated static func uniqueImportName(_ name: String, existingNames: Set<String>) -> String {
        guard existingNames.contains(name) else { return name }
        let url = URL(fileURLWithPath: name)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var index = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            if !existingNames.contains(candidate) { return candidate }
            index += 1
        }
    }
}
