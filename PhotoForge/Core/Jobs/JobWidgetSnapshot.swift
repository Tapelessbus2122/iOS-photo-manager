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
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static var pendingSnapshot: JobWidgetSnapshot?
    private static var pendingReloadTimelines = false
    private static var isWriteScheduled = false
    private static var lastWrittenSnapshot: JobWidgetSnapshot?
    private static var lastTimelineReloadAt: CFAbsoluteTime = 0

    static func read() -> JobWidgetSnapshot? {
        guard let url = cachedContainerSnapshotURL,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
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

    private static func contentMatches(_ lhs: JobWidgetSnapshot, _ rhs: JobWidgetSnapshot) -> Bool {
        lhs.activeJobTitle == rhs.activeJobTitle
            && lhs.activeJobSubtitle == rhs.activeJobSubtitle
            && abs((lhs.activeJobProgress ?? -1) - (rhs.activeJobProgress ?? -1)) < 0.005
            && lhs.runningCount == rhs.runningCount
            && lhs.queuedCount == rhs.queuedCount
            && lhs.interruptedCount == rhs.interruptedCount
            && lhs.lastBackupSummary == rhs.lastBackupSummary
            && lhs.lastBackupAt == rhs.lastBackupAt
            && lhs.lastSyncAt == rhs.lastSyncAt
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

            var wroteChange = false
            if let snapshot = nextSnapshot, let url = cachedContainerSnapshotURL {
                let isSame = lastWrittenSnapshot.map { contentMatches($0, snapshot) } ?? false
                if !isSame {
                    if let data = try? encoder.encode(snapshot) {
                        if (try? data.write(to: url, options: .atomic)) != nil {
                            lastWrittenSnapshot = snapshot
                            wroteChange = true
                        }
                    }
                }
            }
            #if canImport(WidgetKit)
            if shouldReload && wroteChange {
                let now = CFAbsoluteTimeGetCurrent()
                let isIdle = (nextSnapshot?.runningCount ?? 0) == 0
                if isIdle || (now - lastTimelineReloadAt) >= 3.0 {
                    lastTimelineReloadAt = now
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
            #endif
        }
    }
}
