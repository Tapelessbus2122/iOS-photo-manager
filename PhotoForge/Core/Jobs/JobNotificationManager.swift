import AudioToolbox
import Foundation
import UIKit
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class JobNotificationManager {
    static let shared = JobNotificationManager()

    private var didRequestPermission = false

    func requestAuthorizationIfNeeded() {
        guard !didRequestPermission else { return }
        didRequestPermission = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func notifyJobCompleted(_ record: BackgroundJobRecord, settings: JobGuardRailSettings) {
        let isBackground = AppRuntimeState.shared.isBackgrounded

        if !isBackground && settings.hapticAndSoundInForeground {
            let feedback = UINotificationFeedbackGenerator()
            switch record.state {
            case .finished:
                feedback.notificationOccurred(.success)
                AudioServicesPlaySystemSound(1057)
            case .needsAttention:
                feedback.notificationOccurred(.warning)
                AudioServicesPlaySystemSound(1057)
            case .failed:
                feedback.notificationOccurred(.error)
                AudioServicesPlaySystemSound(1053)
            default:
                break
            }
        }

        let shouldPostBanner = settings.notificationsEnabled &&
            (isBackground || record.state == .failed || record.state == .needsAttention)
        guard shouldPostBanner else { return }

        let content = UNMutableNotificationContent()
        switch record.state {
        case .finished:
            content.title = "\(record.title) Complete"
            content.body = record.subtitle.isEmpty ? "Finished successfully." : record.subtitle
        case .failed:
            content.title = "\(record.title) Failed"
            content.body = record.errorMessage ?? "Check the Jobs Center for details."
        case .needsAttention:
            content.title = "\(record.title) Needs Attention"
            content.body = record.needsAttentionMessage ?? "One or more items need review in the Jobs Center."
        default:
            return
        }
        content.sound = .default
        content.userInfo = ["jobID": record.id.uuidString]

        let request = UNNotificationRequest(
            identifier: "photoforge-job-\(record.id.uuidString)-\(record.state.rawValue)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}

@MainActor
final class JobLiveActivityController {
    static let shared = JobLiveActivityController()

    static let hasWidgetExtension: Bool = {
        guard let plugInsURL = Bundle.main.builtInPlugInsURL,
              let contents = try? FileManager.default.contentsOfDirectory(
                at: plugInsURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              ) else {
            return false
        }
        return contents.contains { $0.pathExtension.lowercased() == "appex" }
    }()

    #if canImport(ActivityKit)
    private var activeActivity: Activity<PhotoForgeJobActivityAttributes>?
    private var trackedJobID: UUID?
    private var lastActivityState: PhotoForgeJobActivityAttributes.ContentState?
    private var cachedActivitiesEnabled: Bool?
    private var cachedActivitiesCheckedAt: CFAbsoluteTime = 0

    private func areActivitiesEnabledCached() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        if let cached = cachedActivitiesEnabled, (now - cachedActivitiesCheckedAt) < 30.0 {
            return cached
        }
        let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
        cachedActivitiesEnabled = enabled
        cachedActivitiesCheckedAt = now
        return enabled
    }
    #endif

    func sync(
        records: [BackgroundJobRecord],
        settings: JobGuardRailSettings,
        lastBackupSummary: String? = nil,
        lastBackupAt: Date? = nil,
        lastSyncAt: Date? = nil,
        reloadWidgetTimelines: Bool = true
    ) {
        let running = records.filter { $0.state == .running || $0.state == .paused }
        let queued = records.filter { $0.state == .queued }
        let interrupted = records.filter { $0.state == .interrupted }

        let primary = running.first
        let snapshot = JobWidgetSnapshot(
            updatedAt: Date(),
            activeJobTitle: primary?.title,
            activeJobSubtitle: primary?.pauseReason?.title ?? primary?.subtitle,
            activeJobProgress: primary?.progress ?? 0,
            runningCount: running.count,
            queuedCount: queued.count,
            interruptedCount: interrupted.count,
            lastBackupSummary: lastBackupSummary,
            lastBackupAt: lastBackupAt,
            lastSyncAt: lastSyncAt
        )
        JobWidgetSnapshotStore.write(snapshot, reloadTimelines: reloadWidgetTimelines)

        #if canImport(ActivityKit)
        guard Self.hasWidgetExtension,
              settings.liveActivityEnabled,
              areActivitiesEnabledCached() else {
            endActivityIfNeeded()
            return
        }

        guard let primary else {
            endActivityIfNeeded()
            return
        }

        let state = PhotoForgeJobActivityAttributes.ContentState(
            jobTitle: primary.title,
            subtitle: primary.subtitle.isEmpty ? primary.kind.title : primary.subtitle,
            kindRaw: primary.kind.rawValue,
            progress: primary.progress,
            statusRaw: primary.state.rawValue,
            activeCount: running.count + queued.count,
            isPaused: primary.state == .paused,
            pauseReason: primary.pauseReason?.title
        )

        if let existing = activeActivity, trackedJobID == primary.id {
            if let previous = lastActivityState, Self.isEquivalentActivityState(previous, state) {
                return
            }
            lastActivityState = state
            let content = ActivityContent(state: state, staleDate: nil)
            Task { await existing.update(content) }
        } else {
            endActivityIfNeeded()
            let attributes = PhotoForgeJobActivityAttributes(
                jobID: primary.id.uuidString,
                startedAt: primary.startedAt ?? Date()
            )
            let content = ActivityContent(state: state, staleDate: nil)
            if let created = try? Activity<PhotoForgeJobActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            ) {
                activeActivity = created
                trackedJobID = primary.id
                lastActivityState = state
            }
        }
        #endif
    }

    #if canImport(ActivityKit)
    private static func isEquivalentActivityState(
        _ lhs: PhotoForgeJobActivityAttributes.ContentState,
        _ rhs: PhotoForgeJobActivityAttributes.ContentState
    ) -> Bool {
        lhs.jobTitle == rhs.jobTitle
            && lhs.subtitle == rhs.subtitle
            && lhs.kindRaw == rhs.kindRaw
            && Int((lhs.progress * 100).rounded()) == Int((rhs.progress * 100).rounded())
            && lhs.statusRaw == rhs.statusRaw
            && lhs.activeCount == rhs.activeCount
            && lhs.isPaused == rhs.isPaused
            && lhs.pauseReason == rhs.pauseReason
    }
    #endif

    private func endActivityIfNeeded() {
        #if canImport(ActivityKit)
        guard let existing = activeActivity else { return }
        activeActivity = nil
        trackedJobID = nil
        let finalState = existing.content.state
        lastActivityState = nil
        Task {
            await existing.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
        }
        #endif
    }
}
