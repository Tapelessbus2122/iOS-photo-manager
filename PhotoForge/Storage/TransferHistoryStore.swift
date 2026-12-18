import Foundation

enum TransferHistoryKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case backup
    case move
    case dualBackup = "dual_backup"
    case motorsportDualBackup = "motorsport_dual_backup"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .backup: return "Backup"
        case .move: return "Move"
        case .dualBackup: return "Dual Backup"
        case .motorsportDualBackup: return "Motorsport Dual Copy"
        }
    }
}

struct TransferHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var startedAt: Date
    var finishedAt: Date
    var kind: TransferHistoryKind
    var sourceTitle: String
    var destinationTitle: String
    var secondaryDestinationTitle: String? = nil
    var filesTransferred: Int
    var filesFailed: Int
    var bytesTransferred: Int64
    var verifiedFiles: Int
    var sha256Verified: Bool
    var cancelled: Bool
    var presetName: String? = nil
    var errorSummary: String? = nil
    var primaryManifestID: UUID? = nil
    var secondaryManifestID: UUID? = nil
    var primaryManifestSidecarPath: String? = nil
    var secondaryManifestSidecarPath: String? = nil

    var hasManifest: Bool {
        primaryManifestID != nil || secondaryManifestID != nil
    }

    enum CodingKeys: String, CodingKey {
        case id, startedAt, finishedAt, kind, sourceTitle, destinationTitle
        case secondaryDestinationTitle, filesTransferred, filesFailed, bytesTransferred
        case verifiedFiles, sha256Verified, cancelled, presetName, errorSummary
        case primaryManifestID, secondaryManifestID
        case primaryManifestSidecarPath, secondaryManifestSidecarPath
    }

    init(
        id: UUID = UUID(),
        startedAt: Date,
        finishedAt: Date = Date(),
        kind: TransferHistoryKind,
        sourceTitle: String,
        destinationTitle: String,
        secondaryDestinationTitle: String? = nil,
        filesTransferred: Int,
        filesFailed: Int = 0,
        bytesTransferred: Int64,
        verifiedFiles: Int = 0,
        sha256Verified: Bool = false,
        cancelled: Bool = false,
        presetName: String? = nil,
        errorSummary: String? = nil,
        primaryManifestID: UUID? = nil,
        secondaryManifestID: UUID? = nil,
        primaryManifestSidecarPath: String? = nil,
        secondaryManifestSidecarPath: String? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.kind = kind
        self.sourceTitle = sourceTitle
        self.destinationTitle = destinationTitle
        self.secondaryDestinationTitle = secondaryDestinationTitle
        self.filesTransferred = filesTransferred
        self.filesFailed = filesFailed
        self.bytesTransferred = bytesTransferred
        self.verifiedFiles = verifiedFiles
        self.sha256Verified = sha256Verified
        self.cancelled = cancelled
        self.presetName = presetName
        self.errorSummary = errorSummary
        self.primaryManifestID = primaryManifestID
        self.secondaryManifestID = secondaryManifestID
        self.primaryManifestSidecarPath = primaryManifestSidecarPath
        self.secondaryManifestSidecarPath = secondaryManifestSidecarPath
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        finishedAt = try container.decodeIfPresent(Date.self, forKey: .finishedAt) ?? startedAt
        kind = try container.decodeIfPresent(TransferHistoryKind.self, forKey: .kind) ?? .backup
        sourceTitle = try container.decodeIfPresent(String.self, forKey: .sourceTitle) ?? ""
        destinationTitle = try container.decodeIfPresent(String.self, forKey: .destinationTitle) ?? ""
        secondaryDestinationTitle = try container.decodeIfPresent(String.self, forKey: .secondaryDestinationTitle)
        filesTransferred = try container.decodeIfPresent(Int.self, forKey: .filesTransferred) ?? 0
        filesFailed = try container.decodeIfPresent(Int.self, forKey: .filesFailed) ?? 0
        bytesTransferred = try container.decodeIfPresent(Int64.self, forKey: .bytesTransferred) ?? 0
        verifiedFiles = try container.decodeIfPresent(Int.self, forKey: .verifiedFiles) ?? 0
        sha256Verified = try container.decodeIfPresent(Bool.self, forKey: .sha256Verified) ?? false
        cancelled = try container.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
        presetName = try container.decodeIfPresent(String.self, forKey: .presetName)
        errorSummary = try container.decodeIfPresent(String.self, forKey: .errorSummary)
        primaryManifestID = try container.decodeIfPresent(UUID.self, forKey: .primaryManifestID)
        secondaryManifestID = try container.decodeIfPresent(UUID.self, forKey: .secondaryManifestID)
        primaryManifestSidecarPath = try container.decodeIfPresent(String.self, forKey: .primaryManifestSidecarPath)
        secondaryManifestSidecarPath = try container.decodeIfPresent(String.self, forKey: .secondaryManifestSidecarPath)
    }
}

@MainActor
final class TransferHistoryStore: ObservableObject {
    static let shared = TransferHistoryStore()
    static let maxEntries = 200

    @Published private(set) var entries: [TransferHistoryEntry] = []

    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let root = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
            self.storageURL = root.appendingPathComponent("transfer-history.json")
        }
        load()
    }

    func record(_ entry: TransferHistoryEntry) {
        var updated = entries
        if let existingIndex = updated.firstIndex(where: { $0.id == entry.id }) {
            updated[existingIndex] = entry
        } else {
            updated.append(entry)
        }
        entries = Self.normalized(updated)
        persist()
    }

    func clear() {
        entries = []
        persist()
    }

    @discardableResult
    func mergeImported(_ incoming: [TransferHistoryEntry]) -> Int {
        var byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var addedOrUpdated = 0
        for entry in incoming {
            if let existing = byID[entry.id] {
                if existing != entry {
                    byID[entry.id] = entry
                    addedOrUpdated += 1
                }
            } else {
                byID[entry.id] = entry
                addedOrUpdated += 1
            }
        }
        entries = Self.normalized(Array(byID.values))
        if addedOrUpdated > 0 {
            persist()
        }
        return addedOrUpdated
    }

    var lastVerifiedBackupDate: Date? {
        entries
            .filter { $0.sha256Verified && !$0.cancelled && $0.filesFailed == 0 }
            .map(\.finishedAt)
            .max()
    }

    func lastVerifiedBackupDate(matchingSourceContains query: String) -> Date? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return entries
            .filter {
                $0.sha256Verified
                    && !$0.cancelled
                    && $0.filesFailed == 0
                    && $0.sourceTitle.localizedCaseInsensitiveContains(trimmed)
            }
            .map(\.finishedAt)
            .max()
    }

    func exportCSV() -> String {
        let formatter = ISO8601DateFormatter()
        var lines = [
            "Finished At,Started At,Kind,Source,Destination,Secondary Destination,Files Transferred,Files Failed,Bytes Transferred,Verified Files,SHA-256 Verified,Cancelled,Preset,Error Summary"
        ]
        for entry in entries {
            let fields = [
                csvEscape(formatter.string(from: entry.finishedAt)),
                csvEscape(formatter.string(from: entry.startedAt)),
                csvEscape(entry.kind.title),
                csvEscape(entry.sourceTitle),
                csvEscape(entry.destinationTitle),
                csvEscape(entry.secondaryDestinationTitle ?? ""),
                String(entry.filesTransferred),
                String(entry.filesFailed),
                String(entry.bytesTransferred),
                String(entry.verifiedFiles),
                entry.sha256Verified ? "true" : "false",
                entry.cancelled ? "true" : "false",
                csvEscape(entry.presetName ?? ""),
                csvEscape(entry.errorSummary ?? "")
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(entries)
    }

    private static func normalized(_ list: [TransferHistoryEntry]) -> [TransferHistoryEntry] {
        Array(
            list.sorted {
                if $0.finishedAt != $1.finishedAt {
                    return $0.finishedAt > $1.finishedAt
                }
                return $0.id.uuidString < $1.id.uuidString
            }
            .prefix(maxEntries)
        )
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([TransferHistoryEntry].self, from: data) else {
            return
        }
        entries = Self.normalized(decoded)
    }

    private func persist() {
        let directory = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    private func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }
}
