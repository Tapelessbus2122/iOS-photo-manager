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

    private static let cachedContainerSnapshotURL: URL? = {
        guard let groupID = resolvedAppGroupIdentifier,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            return nil
        }
        return container.appendingPathComponent("widget-snapshot.json")
    }()

    private static let stateLock = NSLock()
    private static let writeQueue = DispatchQueue(label: "com.tapelessbus.photoforge.widget-snapshot", qos: .utility)
    private static var pendingSnapshot: JobWidgetSnapshot?
    private static var pendingReloadTimelines = false
    private static var isWriteScheduled = false

    static func read() -> JobWidgetSnapshot? {
        guard let url = cachedContainerSnapshotURL,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(JobWidgetSnapshot.self, from: data)
    }

    static func write(_ snapshot: JobWidgetSnapshot, reloadTimelines: Bool = true) {
        let shouldSchedule: Bool
        stateLock.lock()
        pendingSnapshot = snapshot
        if reloadTimelines {
            pendingReloadTimelines = true
        }
        if !isWriteScheduled {
            isWriteScheduled = true
            shouldSchedule = true
        } else {
            shouldSchedule = false
        }
        stateLock.unlock()

        guard shouldSchedule else { return }
        writeQueue.async {
            flushPendingWrite()
        }
    }

    private static func flushPendingWrite() {
        while true {
            let nextSnapshot: JobWidgetSnapshot?
            let shouldReload: Bool
            stateLock.lock()
            nextSnapshot = pendingSnapshot
            shouldReload = pendingReloadTimelines
            pendingSnapshot = nil
            pendingReloadTimelines = false
            if nextSnapshot == nil {
                isWriteScheduled = false
                stateLock.unlock()
                return
            }
            stateLock.unlock()

            if let snapshot = nextSnapshot, let url = cachedContainerSnapshotURL {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                if let data = try? encoder.encode(snapshot) {
                    try? data.write(to: url, options: .atomic)
                }
            }
            #if canImport(WidgetKit)
            if shouldReload {
                WidgetCenter.shared.reloadAllTimelines()
            }
            #endif
        }
    }
}
