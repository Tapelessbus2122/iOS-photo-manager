import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

#if canImport(ActivityKit)
struct PhotoForgeJobActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var jobTitle: String
        var subtitle: String
        var kindRaw: String
        var progress: Double
        var statusRaw: String
        var activeCount: Int
        var isPaused: Bool
        var pauseReason: String?
    }

    var jobID: String
    var startedAt: Date
}
#endif

struct JobWidgetSnapshot: Codable, Equatable, Sendable {
    var updatedAt: Date
    var activeJobTitle: String?
    var activeJobSubtitle: String?
    var activeJobProgress: Double
    var runningCount: Int
    var queuedCount: Int
    var interruptedCount: Int
    var lastBackupSummary: String?
    var lastBackupAt: Date?
    var lastSyncAt: Date?

    static let empty = JobWidgetSnapshot(
        updatedAt: Date(),
        activeJobTitle: nil,
        activeJobSubtitle: nil,
        activeJobProgress: 0,
        runningCount: 0,
        queuedCount: 0,
        interruptedCount: 0,
        lastBackupSummary: nil,
        lastBackupAt: nil,
        lastSyncAt: nil
    )
}

enum JobWidgetSnapshotStore {
    static var resolvedAppGroupIdentifier: String? {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.tapelessbus.photoforge"
        let baseBundleID: String
        if bundleID.hasSuffix(".widgets") {
            baseBundleID = String(bundleID.dropLast(".widgets".count))
        } else {
            baseBundleID = bundleID
        }
        return "group.\(baseBundleID)"
    }

    private static var containerSnapshotURL: URL? {
        guard let groupID = resolvedAppGroupIdentifier,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            return nil
        }
        return container.appendingPathComponent("widget-snapshot.json")
    }

    static func read() -> JobWidgetSnapshot? {
        guard let url = containerSnapshotURL,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(JobWidgetSnapshot.self, from: data)
    }

    static func write(_ snapshot: JobWidgetSnapshot) {
        if let url = containerSnapshotURL {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
