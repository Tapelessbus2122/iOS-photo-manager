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
    var verifyCopies: Bool
    var syncMode: BackupSyncMode
    var lastRunAt: Date? = nil
    var lastSummary: String? = nil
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
    }

    func delete(_ id: UUID) {
        presets.removeAll { $0.id == id }
        persist()
    }

    func recordRun(presetID: UUID, summary: String, at date: Date = Date()) {
        guard let index = presets.firstIndex(where: { $0.id == presetID }) else { return }
        presets[index].lastRunAt = date
        presets[index].lastSummary = summary
        persist()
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
