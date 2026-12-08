import CryptoKit
import Foundation
import UniformTypeIdentifiers

struct CubeLUTPreset: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    var name: String
    var packName: String
    let isBuiltIn: Bool
    var isFavorite: Bool
    let kind: CubeLUTKind
    let sourceSize: Int
    let hasCustomDomain: Bool
    var originalFilename: String?
    var fileSizeBytes: Int64
    var sha256Hex: String?
    var importedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case packName
        case isBuiltIn
        case isFavorite
        case kind
        case sourceSize
        case hasCustomDomain
        case originalFilename
        case fileSizeBytes
        case sha256Hex
        case importedAt
    }

    init(
        id: String,
        name: String,
        packName: String,
        isBuiltIn: Bool,
        isFavorite: Bool,
        kind: CubeLUTKind,
        sourceSize: Int,
        hasCustomDomain: Bool,
        originalFilename: String? = nil,
        fileSizeBytes: Int64 = 0,
        sha256Hex: String? = nil,
        importedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.packName = packName
        self.isBuiltIn = isBuiltIn
        self.isFavorite = isFavorite
        self.kind = kind
        self.sourceSize = sourceSize
        self.hasCustomDomain = hasCustomDomain
        self.originalFilename = originalFilename
        self.fileSizeBytes = fileSizeBytes
        self.sha256Hex = sha256Hex
        self.importedAt = importedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        packName = try container.decodeIfPresent(String.self, forKey: .packName) ?? "Imported"
        isBuiltIn = try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        kind = try container.decodeIfPresent(CubeLUTKind.self, forKey: .kind) ?? .lut3D
        sourceSize = try container.decodeIfPresent(Int.self, forKey: .sourceSize) ?? 33
        hasCustomDomain = try container.decodeIfPresent(Bool.self, forKey: .hasCustomDomain) ?? false
        originalFilename = try container.decodeIfPresent(String.self, forKey: .originalFilename)
        fileSizeBytes = try container.decodeIfPresent(Int64.self, forKey: .fileSizeBytes) ?? 0
        sha256Hex = try container.decodeIfPresent(String.self, forKey: .sha256Hex)
        importedAt = try container.decodeIfPresent(Date.self, forKey: .importedAt) ?? Date()
    }

    var specBadge: String {
        switch kind {
        case .lut3D:
            if sourceSize > CubeLUTBuilder.maxCoreImageDimension {
                return "\(sourceSize)³ → \(CubeLUTBuilder.maxCoreImageDimension)³"
            }
            return "\(sourceSize)³ 3D"
        case .lut1D:
            return "\(sourceSize) 1D"
        }
    }

    var filenameSlug: String {
        let sanitized = name
            .replacingOccurrences(of: " ", with: "_")
            .map { ch -> Character in
                if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") {
                    return ch
                }
                return "_"
            }
        var collapsed = String(sanitized)
        while collapsed.contains("__") {
            collapsed = collapsed.replacingOccurrences(of: "__", with: "_")
        }
        let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        let prefix = String(trimmed.prefix(32))
        return prefix.isEmpty ? "LUT" : prefix
    }
}

enum PhotoExportFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case jpeg
    case heif
    case png
    case tiff16

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jpeg: return "JPEG"
        case .heif: return "HEIF"
        case .png: return "PNG"
        case .tiff16: return "TIFF 16-bit"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heif: return "heic"
        case .png: return "png"
        case .tiff16: return "tif"
        }
    }

    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heif: return .heic
        case .png: return .png
        case .tiff16: return .tiff
        }
    }

    var supportsQuality: Bool {
        switch self {
        case .jpeg, .heif: return true
        case .png, .tiff16: return false
        }
    }
}

enum PhotoExportResizePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case original
    case px4096
    case px2048
    case px1600

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Original"
        case .px4096: return "4096 px"
        case .px2048: return "2048 px"
        case .px1600: return "1600 px"
        }
    }

    var maxLongEdge: Int? {
        switch self {
        case .original: return nil
        case .px4096: return 4096
        case .px2048: return 2048
        case .px1600: return 1600
        }
    }
}

struct PhotoExportOptions: Codable, Equatable, Hashable, Sendable {
    var format: PhotoExportFormat = .jpeg
    var quality: Double = 0.92
    var resize: PhotoExportResizePreset = .original
    var preserveMetadata: Bool = true

    enum CodingKeys: String, CodingKey {
        case format, quality, resize, preserveMetadata
    }

    init(
        format: PhotoExportFormat = .jpeg,
        quality: Double = 0.92,
        resize: PhotoExportResizePreset = .original,
        preserveMetadata: Bool = true
    ) {
        self.format = format
        self.quality = min(max(quality, 0.1), 1.0)
        self.resize = resize
        self.preserveMetadata = preserveMetadata
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decodeIfPresent(PhotoExportFormat.self, forKey: .format) ?? .jpeg
        quality = min(max(try container.decodeIfPresent(Double.self, forKey: .quality) ?? 0.92, 0.1), 1.0)
        resize = try container.decodeIfPresent(PhotoExportResizePreset.self, forKey: .resize) ?? .original
        preserveMetadata = try container.decodeIfPresent(Bool.self, forKey: .preserveMetadata) ?? true
    }
}

struct DenoisePostLUTSettings: Codable, Equatable, Hashable, Sendable {
    var isEnabled: Bool = false
    var lutID: String? = nil
    var intensity: Double = 1.0
    var exportOptions: PhotoExportOptions = PhotoExportOptions()
    var alsoSaveToPhotos: Bool = false

    enum CodingKeys: String, CodingKey {
        case isEnabled, lutID, intensity, exportOptions, alsoSaveToPhotos
    }

    init(
        isEnabled: Bool = false,
        lutID: String? = nil,
        intensity: Double = 1.0,
        exportOptions: PhotoExportOptions = PhotoExportOptions(),
        alsoSaveToPhotos: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.lutID = lutID
        self.intensity = min(max(intensity, 0), 1)
        self.exportOptions = exportOptions
        self.alsoSaveToPhotos = alsoSaveToPhotos
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        lutID = try container.decodeIfPresent(String.self, forKey: .lutID)
        intensity = min(max(try container.decodeIfPresent(Double.self, forKey: .intensity) ?? 1.0, 0), 1)
        exportOptions = try container.decodeIfPresent(PhotoExportOptions.self, forKey: .exportOptions) ?? PhotoExportOptions()
        alsoSaveToPhotos = try container.decodeIfPresent(Bool.self, forKey: .alsoSaveToPhotos) ?? false
    }
}

struct CubeLUTLibrarySnapshot: Codable, Equatable, Sendable {
    var importedPresets: [CubeLUTPreset] = []
    var favoriteBuiltInIDs: [String] = []
    var embeddedCubeFiles: [String: Data] = [:]
    var defaultExportOptions: PhotoExportOptions? = nil
    var denoisePostLUTSettings: DenoisePostLUTSettings? = nil
    var embedFilesInAppSnapshot: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case importedPresets
        case favoriteBuiltInIDs
        case embeddedCubeFiles
        case defaultExportOptions
        case denoisePostLUTSettings
        case embedFilesInAppSnapshot
    }

    init(
        importedPresets: [CubeLUTPreset] = [],
        favoriteBuiltInIDs: [String] = [],
        embeddedCubeFiles: [String: Data] = [:],
        defaultExportOptions: PhotoExportOptions? = nil,
        denoisePostLUTSettings: DenoisePostLUTSettings? = nil,
        embedFilesInAppSnapshot: Bool? = nil
    ) {
        self.importedPresets = importedPresets
        self.favoriteBuiltInIDs = favoriteBuiltInIDs
        self.embeddedCubeFiles = embeddedCubeFiles
        self.defaultExportOptions = defaultExportOptions
        self.denoisePostLUTSettings = denoisePostLUTSettings
        self.embedFilesInAppSnapshot = embedFilesInAppSnapshot
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        importedPresets = try container.decodeIfPresent([CubeLUTPreset].self, forKey: .importedPresets) ?? []
        favoriteBuiltInIDs = try container.decodeIfPresent([String].self, forKey: .favoriteBuiltInIDs) ?? []
        embeddedCubeFiles = try container.decodeIfPresent([String: Data].self, forKey: .embeddedCubeFiles) ?? [:]
        defaultExportOptions = try container.decodeIfPresent(PhotoExportOptions.self, forKey: .defaultExportOptions)
        denoisePostLUTSettings = try container.decodeIfPresent(DenoisePostLUTSettings.self, forKey: .denoisePostLUTSettings)
        embedFilesInAppSnapshot = try container.decodeIfPresent(Bool.self, forKey: .embedFilesInAppSnapshot)
    }
}

final class CubeLUTRuntimeResolver: @unchecked Sendable {
    static let shared = CubeLUTRuntimeResolver()

    private let lock = NSLock()
    private var fileURLsByID: [String: URL] = [:]
    private var namesByID: [String: String] = [:]
    private var cachedCubes: [String: PreparedColorCube] = [:]
    private var cacheOrder: [String] = []
    private let maxCachedCubes = 24

    init() {
        for def in BuiltInCubeLUTs.definitions {
            namesByID[def.id] = def.name
        }
    }

    func register(fileURLsByID: [String: URL], namesByID: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        self.fileURLsByID = fileURLsByID
        var mergedNames = namesByID
        for def in BuiltInCubeLUTs.definitions {
            mergedNames[def.id] = def.name
        }
        self.namesByID = mergedNames
    }

    func invalidate(id: String) {
        lock.lock()
        defer { lock.unlock() }
        cachedCubes.removeValue(forKey: id)
        cacheOrder.removeAll { $0 == id }
    }

    func clearCache() {
        lock.lock()
        defer { lock.unlock() }
        cachedCubes.removeAll()
        cacheOrder.removeAll()
    }

    func presetName(for id: String) -> String? {
        lock.lock()
        let name = namesByID[id]
        lock.unlock()
        return name ?? BuiltInCubeLUTs.definition(for: id)?.name
    }

    func preparedCube(for id: String) -> PreparedColorCube? {
        lock.lock()
        if let cached = cachedCubes[id] {
            touchCacheKeyLocked(id)
            lock.unlock()
            return cached
        }
        let diskURL = fileURLsByID[id]
        lock.unlock()

        if let builtIn = BuiltInCubeLUTs.makeCube(id: id) {
            storeInCache(builtIn, for: id)
            return builtIn
        }

        guard let diskURL,
              let data = try? Data(contentsOf: diskURL),
              let parsed = try? CubeLUTParser.parse(data: data),
              let built = try? CubeLUTBuilder.prepare(parsed) else {
            return nil
        }
        storeInCache(built, for: id)
        return built
    }

    private func storeInCache(_ cube: PreparedColorCube, for id: String) {
        lock.lock()
        defer { lock.unlock() }
        cachedCubes[id] = cube
        touchCacheKeyLocked(id)
        while cacheOrder.count > maxCachedCubes, let evicted = cacheOrder.first {
            cacheOrder.removeFirst()
            cachedCubes.removeValue(forKey: evicted)
        }
    }

    private func touchCacheKeyLocked(_ id: String) {
        cacheOrder.removeAll { $0 == id }
        cacheOrder.append(id)
    }
}

private struct PersistedCubeLibraryIndex: Codable {
    var importedPresets: [CubeLUTPreset] = []
    var favoriteBuiltInIDs: [String] = []

    enum CodingKeys: String, CodingKey {
        case importedPresets, favoriteBuiltInIDs
    }

    init(importedPresets: [CubeLUTPreset] = [], favoriteBuiltInIDs: [String] = []) {
        self.importedPresets = importedPresets
        self.favoriteBuiltInIDs = favoriteBuiltInIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        importedPresets = try container.decodeIfPresent([CubeLUTPreset].self, forKey: .importedPresets) ?? []
        favoriteBuiltInIDs = try container.decodeIfPresent([String].self, forKey: .favoriteBuiltInIDs) ?? []
    }
}

@MainActor
final class CubeLUTLibrary: ObservableObject {
    static let shared = CubeLUTLibrary()

    private static let exportOptionsDefaultsKey = "PhotoForge.lutDefaultExportOptions"
    private static let embedFilesDefaultsKey = "PhotoForge.lutEmbedFilesInAppSnapshot"

    @Published private(set) var importedPresets: [CubeLUTPreset] = []
    @Published private(set) var favoriteBuiltInIDs: Set<String> = []
    @Published var defaultExportOptions: PhotoExportOptions {
        didSet {
            persistExportOptions()
        }
    }
    @Published var embedFilesInAppSnapshot: Bool {
        didSet {
            defaults.set(embedFilesInAppSnapshot, forKey: Self.embedFilesDefaultsKey)
        }
    }

    private let rootDirectory: URL
    private let filesDirectory: URL
    private let indexURL: URL
    private let defaults: UserDefaults
    private let registerWithGlobalResolver: Bool
    private let localResolver = CubeLUTRuntimeResolver()

    init(
        directoryURL: URL? = nil,
        defaults: UserDefaults = .standard,
        registerWithGlobalResolver: Bool = true
    ) {
        let baseDir: URL
        if let directoryURL {
            baseDir = directoryURL
        } else {
            baseDir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("CubeLUTs", isDirectory: true)
        }
        self.rootDirectory = baseDir
        self.filesDirectory = baseDir.appendingPathComponent("files", isDirectory: true)
        self.indexURL = baseDir.appendingPathComponent("library.json")
        self.defaults = defaults
        self.registerWithGlobalResolver = registerWithGlobalResolver

        if let data = defaults.data(forKey: Self.exportOptionsDefaultsKey),
           let decoded = try? JSONDecoder().decode(PhotoExportOptions.self, from: data) {
            self.defaultExportOptions = decoded
        } else {
            self.defaultExportOptions = PhotoExportOptions()
        }

        if defaults.object(forKey: Self.embedFilesDefaultsKey) != nil {
            self.embedFilesInAppSnapshot = defaults.bool(forKey: Self.embedFilesDefaultsKey)
        } else {
            self.embedFilesInAppSnapshot = true
        }

        try? FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        loadFromDisk()
        syncResolvers()
    }

    var builtInPresets: [CubeLUTPreset] {
        BuiltInCubeLUTs.definitions.map { def in
            CubeLUTPreset(
                id: def.id,
                name: def.name,
                packName: def.packName,
                isBuiltIn: true,
                isFavorite: favoriteBuiltInIDs.contains(def.id),
                kind: .lut3D,
                sourceSize: BuiltInCubeLUTs.cubeDimension,
                hasCustomDomain: false,
                originalFilename: nil,
                fileSizeBytes: 0,
                sha256Hex: nil,
                importedAt: Date.distantPast
            )
        }
    }

    var allPresets: [CubeLUTPreset] {
        let combined = importedPresets + builtInPresets
        return combined.sorted { lhs, rhs in
            if lhs.isFavorite != rhs.isFavorite {
                return lhs.isFavorite && !rhs.isFavorite
            }
            if lhs.isBuiltIn != rhs.isBuiltIn {
                return !lhs.isBuiltIn && rhs.isBuiltIn
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var packNames: [String] {
        let names = Set(importedPresets.map(\.packName).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var totalImportedBytes: Int64 {
        importedPresets.reduce(0) { $0 + max(0, $1.fileSizeBytes) }
    }

    func preset(id: String) -> CubeLUTPreset? {
        if let imported = importedPresets.first(where: { $0.id == id }) {
            return imported
        }
        return builtInPresets.first { $0.id == id }
    }

    func fileURL(for id: String) -> URL? {
        guard let preset = importedPresets.first(where: { $0.id == id }), !preset.isBuiltIn else {
            return nil
        }
        return filesDirectory.appendingPathComponent("\(preset.id).cube")
    }

    func preparedCube(for id: String) -> PreparedColorCube? {
        if registerWithGlobalResolver {
            return CubeLUTRuntimeResolver.shared.preparedCube(for: id)
        }
        return localResolver.preparedCube(for: id)
    }

    @discardableResult
    func importCube(data: Data, filename: String, packName: String? = nil) throws -> CubeLUTPreset {
        let fallbackTitle = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let parsed = try CubeLUTParser.parse(data: data, fallbackTitle: fallbackTitle)
        _ = try CubeLUTBuilder.prepare(parsed)

        let digest = Self.sha256Hex(data: data)
        let resolvedPack = Self.normalizedPackName(packName)

        if let existingIndex = importedPresets.firstIndex(where: { $0.sha256Hex == digest }),
           FileManager.default.fileExists(atPath: filesDirectory.appendingPathComponent("\(importedPresets[existingIndex].id).cube").path) {
            if let packName, !resolvedPack.isEmpty, importedPresets[existingIndex].packName == "Imported" {
                importedPresets[existingIndex].packName = resolvedPack
                try? persistIndex()
            }
            return importedPresets[existingIndex]
        }

        try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let targetURL = filesDirectory.appendingPathComponent("\(id).cube")
        try data.write(to: targetURL, options: .atomic)

        let displayName = parsed.title ?? (fallbackTitle.isEmpty ? "Imported LUT" : fallbackTitle)
        let preset = CubeLUTPreset(
            id: id,
            name: displayName,
            packName: resolvedPack,
            isBuiltIn: false,
            isFavorite: false,
            kind: parsed.kind,
            sourceSize: parsed.size,
            hasCustomDomain: parsed.hasCustomDomain,
            originalFilename: filename,
            fileSizeBytes: Int64(data.count),
            sha256Hex: digest,
            importedAt: Date()
        )
        importedPresets.append(preset)
        try persistIndex()
        syncResolvers()
        return preset
    }

    @discardableResult
    func importCube(from url: URL, packName: String? = nil) throws -> CubeLUTPreset {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try importCube(data: data, filename: url.lastPathComponent, packName: packName)
    }

    func importCubeFolder(at folderURL: URL) throws -> (imported: Int, skipped: Int) {
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer { if accessed { folderURL.stopAccessingSecurityScopedResource() } }

        let pack = Self.normalizedPackName(folderURL.lastPathComponent)
        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return (0, 0)
        }

        var cubeURLs: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension.caseInsensitiveCompare("cube") == .orderedSame {
                cubeURLs.append(fileURL)
            }
        }
        cubeURLs.sort { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        var importedCount = 0
        var skippedCount = 0
        for fileURL in cubeURLs {
            do {
                let data = try Data(contentsOf: fileURL)
                let parentName = fileURL.deletingLastPathComponent().lastPathComponent
                let resolvedPack = (fileURL.deletingLastPathComponent().standardizedFileURL == folderURL.standardizedFileURL || parentName.isEmpty)
                    ? pack
                    : parentName
                _ = try importCube(data: data, filename: fileURL.lastPathComponent, packName: resolvedPack)
                importedCount += 1
            } catch {
                skippedCount += 1
            }
        }
        return (importedCount, skippedCount)
    }

    func toggleFavorite(id: String) {
        if BuiltInCubeLUTs.definition(for: id) != nil {
            if favoriteBuiltInIDs.contains(id) {
                favoriteBuiltInIDs.remove(id)
            } else {
                favoriteBuiltInIDs.insert(id)
            }
            try? persistIndex()
            return
        }
        guard let index = importedPresets.firstIndex(where: { $0.id == id }) else { return }
        importedPresets[index].isFavorite.toggle()
        try? persistIndex()
    }

    func rename(id: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let index = importedPresets.firstIndex(where: { $0.id == id }) else { return }
        importedPresets[index].name = trimmed
        try? persistIndex()
        syncResolvers()
    }

    func setPack(id: String, packName: String) {
        guard let index = importedPresets.firstIndex(where: { $0.id == id }) else { return }
        importedPresets[index].packName = Self.normalizedPackName(packName)
        try? persistIndex()
    }

    func delete(id: String) {
        guard let index = importedPresets.firstIndex(where: { $0.id == id }) else { return }
        let removed = importedPresets.remove(at: index)
        let fileURL = filesDirectory.appendingPathComponent("\(removed.id).cube")
        try? FileManager.default.removeItem(at: fileURL)
        localResolver.invalidate(id: removed.id)
        if registerWithGlobalResolver {
            CubeLUTRuntimeResolver.shared.invalidate(id: removed.id)
        }
        try? persistIndex()
        syncResolvers()
    }

    func makeSnapshot(
        includeEmbeddedFiles: Bool? = nil,
        denoisePostLUTSettings: DenoisePostLUTSettings? = nil
    ) -> CubeLUTLibrarySnapshot {
        let embed = includeEmbeddedFiles ?? embedFilesInAppSnapshot
        var embeddedFiles: [String: Data] = [:]
        if embed {
            for preset in importedPresets {
                let url = filesDirectory.appendingPathComponent("\(preset.id).cube")
                if let data = try? Data(contentsOf: url) {
                    embeddedFiles[preset.id] = data
                }
            }
        }

        return CubeLUTLibrarySnapshot(
            importedPresets: importedPresets,
            favoriteBuiltInIDs: Array(favoriteBuiltInIDs).sorted(),
            embeddedCubeFiles: embeddedFiles,
            defaultExportOptions: defaultExportOptions,
            denoisePostLUTSettings: denoisePostLUTSettings,
            embedFilesInAppSnapshot: embedFilesInAppSnapshot
        )
    }

    @discardableResult
    func importSnapshot(_ snapshot: CubeLUTLibrarySnapshot) throws -> (addedPresets: Int, updatedFavorites: Int, restoredFiles: Int) {
        try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)

        var addedPresets = 0
        var updatedFavorites = 0
        var restoredFiles = 0

        for builtInID in snapshot.favoriteBuiltInIDs where BuiltInCubeLUTs.definition(for: builtInID) != nil {
            if !favoriteBuiltInIDs.contains(builtInID) {
                favoriteBuiltInIDs.insert(builtInID)
                updatedFavorites += 1
            }
        }

        for incoming in snapshot.importedPresets where !incoming.isBuiltIn {
            let embeddedData = snapshot.embeddedCubeFiles[incoming.id]
            let existingIndex = importedPresets.firstIndex(where: { $0.id == incoming.id })
                ?? incoming.sha256Hex.flatMap { digest in
                    importedPresets.firstIndex(where: { $0.sha256Hex == digest })
                }

            if let existingIndex {
                if incoming.isFavorite && !importedPresets[existingIndex].isFavorite {
                    importedPresets[existingIndex].isFavorite = true
                    updatedFavorites += 1
                }
                if importedPresets[existingIndex].packName == "Imported" && incoming.packName != "Imported" {
                    importedPresets[existingIndex].packName = incoming.packName
                }
                let localURL = filesDirectory.appendingPathComponent("\(importedPresets[existingIndex].id).cube")
                if let embeddedData, !FileManager.default.fileExists(atPath: localURL.path) {
                    if let parsed = try? CubeLUTParser.parse(data: embeddedData),
                       (try? CubeLUTBuilder.prepare(parsed)) != nil {
                        try embeddedData.write(to: localURL, options: .atomic)
                        importedPresets[existingIndex].fileSizeBytes = Int64(embeddedData.count)
                        importedPresets[existingIndex].sha256Hex = Self.sha256Hex(data: embeddedData)
                        restoredFiles += 1
                    }
                }
                continue
            }

            if let embeddedData,
               let parsed = try? CubeLUTParser.parse(data: embeddedData, fallbackTitle: incoming.name),
               (try? CubeLUTBuilder.prepare(parsed)) != nil {
                let targetURL = filesDirectory.appendingPathComponent("\(incoming.id).cube")
                try embeddedData.write(to: targetURL, options: .atomic)
                var saved = incoming
                saved.fileSizeBytes = Int64(embeddedData.count)
                saved.sha256Hex = Self.sha256Hex(data: embeddedData)
                importedPresets.append(saved)
                addedPresets += 1
                restoredFiles += 1
            }
        }

        if let exportedOpts = snapshot.defaultExportOptions {
            defaultExportOptions = exportedOpts
        }
        if let embedPref = snapshot.embedFilesInAppSnapshot {
            embedFilesInAppSnapshot = embedPref
        }

        try persistIndex()
        syncResolvers()
        return (addedPresets, updatedFavorites, restoredFiles)
    }

    // MARK: - Persistence & Resolver Sync

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(PersistedCubeLibraryIndex.self, from: data) else {
            return
        }
        let validImported = decoded.importedPresets.filter { preset in
            let url = filesDirectory.appendingPathComponent("\(preset.id).cube")
            return FileManager.default.fileExists(atPath: url.path)
        }
        importedPresets = validImported
        favoriteBuiltInIDs = Set(decoded.favoriteBuiltInIDs.filter { BuiltInCubeLUTs.definition(for: $0) != nil })
    }

    private func persistIndex() throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let payload = PersistedCubeLibraryIndex(
            importedPresets: importedPresets,
            favoriteBuiltInIDs: Array(favoriteBuiltInIDs).sorted()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        try data.write(to: indexURL, options: .atomic)
        CatalogSyncEngine.shared.recordLocalChange(entityKind: .cubeLUTPreset, entityKey: "luts")
    }

    private func persistExportOptions() {
        guard let data = try? JSONEncoder().encode(defaultExportOptions) else { return }
        defaults.set(data, forKey: Self.exportOptionsDefaultsKey)
    }

    private func syncResolvers() {
        var urls: [String: URL] = [:]
        var names: [String: String] = [:]
        for preset in importedPresets {
            urls[preset.id] = filesDirectory.appendingPathComponent("\(preset.id).cube")
            names[preset.id] = preset.name
        }
        localResolver.register(fileURLsByID: urls, namesByID: names)
        if registerWithGlobalResolver {
            CubeLUTRuntimeResolver.shared.register(fileURLsByID: urls, namesByID: names)
        }
    }

    private static func normalizedPackName(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Imported" : trimmed
    }

    private static func sha256Hex(data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
