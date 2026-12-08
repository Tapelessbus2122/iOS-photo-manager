import Foundation
import UIKit

enum BackupSyncMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case missingOnly
    case updateSidecars
    case updateModified

    var id: String { rawValue }

    var title: String {
        switch self {
        case .missingOnly: return "Missing files only"
        case .updateSidecars: return "Update changed sidecars"
        case .updateModified: return "Update all modified files"
        }
    }

    var summary: String {
        switch self {
        case .missingOnly:
            return "Skips any file that already exists at the destination by name."
        case .updateSidecars:
            return "Skips existing photos/videos, and updates .xmp, .gpx, .json, or .csv sidecars when size or timestamp changes."
        case .updateModified:
            return "Overwrites any destination file whose source size differs or modification time is newer."
        }
    }

    static let sidecarExtensions: Set<String> = ["xmp", "gpx", "json", "csv"]

    static func isSidecar(filename: String) -> Bool {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        return sidecarExtensions.contains(ext)
    }
}

enum StorageLocationRef: Codable, Hashable, Sendable {
    case local
    case external(id: UUID, fallbackName: String)
    case server(id: UUID, fallbackName: String, kind: ServerKind)

    init(_ location: StorageLocation) {
        switch location {
        case .local:
            self = .local
        case .external(let drive):
            self = .external(id: drive.id, fallbackName: drive.name)
        case .server(let profile):
            self = .server(id: profile.id, fallbackName: profile.displayName, kind: profile.kind)
        }
    }

    @MainActor
    var fallbackTitle: String {
        switch self {
        case .local:
            return UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone"
        case .external(_, let name):
            return name
        case .server(_, let name, _):
            return name
        }
    }

    var symbol: String {
        switch self {
        case .local: return "iphone"
        case .external: return "externaldrive"
        case .server(_, _, let kind): return kind.symbol
        }
    }

    @MainActor
    func resolve(drives: [ExternalDrive], servers: [ServerProfile]) -> StorageLocation? {
        switch self {
        case .local:
            return .local
        case .external(let id, _):
            guard let drive = drives.first(where: { $0.id == id }) else { return nil }
            return .external(drive)
        case .server(let id, _, _):
            guard let profile = servers.first(where: { $0.id == id }) else { return nil }
            return .server(profile)
        }
    }
}

struct BackupPresetItem: Codable, Hashable, Identifiable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool

    var remoteItem: RemoteItem {
        RemoteItem(name: name, path: path, isDirectory: isDirectory, size: 0, modified: nil)
    }
}

struct BackupPreset: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var mode: BackupModel.Mode
    var source: StorageLocationRef
    var selection: [BackupPresetItem]
    var destination: StorageLocationRef
    var destinationPath: String
    var secondaryDestination: StorageLocationRef? = nil
    var secondaryDestinationPath: String? = nil
    var verifyCopies: Bool
    var syncMode: BackupSyncMode
    var lastRunAt: Date? = nil
    var lastSummary: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, mode, source, selection, destination, destinationPath
        case secondaryDestination, secondaryDestinationPath, verifyCopies, syncMode, lastRunAt, lastSummary
    }

    init(
        id: UUID = UUID(),
        name: String,
        mode: BackupModel.Mode,
        source: StorageLocationRef,
        selection: [BackupPresetItem],
        destination: StorageLocationRef,
        destinationPath: String,
        secondaryDestination: StorageLocationRef? = nil,
        secondaryDestinationPath: String? = nil,
        verifyCopies: Bool,
        syncMode: BackupSyncMode,
        lastRunAt: Date? = nil,
        lastSummary: String? = nil
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.source = source
        self.selection = selection
        self.destination = destination
        self.destinationPath = destinationPath
        self.secondaryDestination = secondaryDestination
        self.secondaryDestinationPath = secondaryDestinationPath
        self.verifyCopies = verifyCopies
        self.syncMode = syncMode
        self.lastRunAt = lastRunAt
        self.lastSummary = lastSummary
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        mode = try container.decode(BackupModel.Mode.self, forKey: .mode)
        source = try container.decode(StorageLocationRef.self, forKey: .source)
        selection = try container.decodeIfPresent([BackupPresetItem].self, forKey: .selection) ?? []
        destination = try container.decode(StorageLocationRef.self, forKey: .destination)
        destinationPath = try container.decodeIfPresent(String.self, forKey: .destinationPath) ?? "/"
        secondaryDestination = try container.decodeIfPresent(StorageLocationRef.self, forKey: .secondaryDestination)
        secondaryDestinationPath = try container.decodeIfPresent(String.self, forKey: .secondaryDestinationPath)
        verifyCopies = try container.decodeIfPresent(Bool.self, forKey: .verifyCopies) ?? false
        syncMode = try container.decodeIfPresent(BackupSyncMode.self, forKey: .syncMode) ?? .missingOnly
        lastRunAt = try container.decodeIfPresent(Date.self, forKey: .lastRunAt)
        lastSummary = try container.decodeIfPresent(String.self, forKey: .lastSummary)
    }
}

@MainActor
final class BackupPresetStore: ObservableObject {
    static let shared = BackupPresetStore()

    @Published private(set) var presets: [BackupPreset] = []

    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("backup-presets.json")
        }
        load()
    }

    func save(_ preset: BackupPreset) {
        let trimmed = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var normalized = preset
        normalized.name = trimmed
        if let index = presets.firstIndex(where: { $0.id == normalized.id }) {
            presets[index] = normalized
        } else {
            presets.insert(normalized, at: 0)
        }
        persist()
        CatalogSyncEngine.shared.recordLocalChange(entityKind: .backupPreset, entityKey: normalized.id.uuidString)
    }

    func delete(_ id: UUID) {
        presets.removeAll { $0.id == id }
        persist()
        CatalogSyncEngine.shared.recordLocalChange(entityKind: .backupPreset, entityKey: id.uuidString, isDelete: true)
    }

    func recordRun(presetID: UUID, summary: String, at date: Date = Date()) {
        guard let index = presets.firstIndex(where: { $0.id == presetID }) else { return }
        presets[index].lastRunAt = date
        presets[index].lastSummary = summary
        persist()
    }

    @discardableResult
    func mergeImported(_ incoming: [BackupPreset]) -> Int {
        var changed = 0
        for preset in incoming {
            let trimmed = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            var normalized = preset
            normalized.name = trimmed
            if let idx = presets.firstIndex(where: { $0.id == normalized.id }) {
                if presets[idx] != normalized {
                    presets[idx] = normalized
                    changed += 1
                }
            } else if let idx = presets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                if presets[idx] != normalized {
                    presets[idx] = normalized
                    changed += 1
                }
            } else {
                presets.append(normalized)
                changed += 1
            }
        }
        if changed > 0 {
            persist()
        }
        return changed
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([BackupPreset].self, from: data) {
            presets = decoded
        }
    }

    private func persist() {
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(presets)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            AppDiagnostics.recordError("backup_presets.persist_failed", error: error)
        }
    }
}
