import Combine
import Foundation

/// Health is inferred only from completed catalog attempts. The monitor never
/// starts another catalog loop; it schedules a single foreground task and delegates
/// the actual refresh to AndroidPreviewAutoRefreshController.
@MainActor
final class ShootHealthMonitor: ObservableObject {
    static let shared = ShootHealthMonitor()

    @Published private(set) var snapshots: [UUID: ShootHealthServerSnapshot] = [:]
    @Published private(set) var activeAlert: ShootHealthAlertIssue?

    private let preferences: ShootHealthPreferenceStore
    private let previewPreferences: AndroidPreviewPreferences
    private let refresher: AndroidPreviewAutoRefreshController
    private let coordinator: AndroidBridgeJobCoordinator
    private let notifier: ShootHealthNotifying
    private let now: () -> Date
    private let sleep: (TimeInterval) async throws -> Void
    private let profilesProvider: () -> [ServerProfile]

    private var isApplicationActive = false
    private var healthTask: Task<Void, Never>?
    private var inFlight: Set<UUID> = []
    private var preferenceObserver: AnyCancellable?
    private var previewPreferenceObserver: AnyCancellable?

    init(
        preferences: ShootHealthPreferenceStore? = nil,
        previewPreferences: AndroidPreviewPreferences? = nil,
        refresher: AndroidPreviewAutoRefreshController? = nil,
        coordinator: AndroidBridgeJobCoordinator? = nil,
        notifier: ShootHealthNotifying? = nil,
        now: @escaping () -> Date = Date.init,
        profilesProvider: (() -> [ServerProfile])? = nil,
        sleep: ((TimeInterval) async throws -> Void)? = nil
    ) {
        let resolvedPreferences = preferences ?? .shared
        let resolvedPreviewPreferences = previewPreferences ?? .shared
        self.preferences = resolvedPreferences
        self.previewPreferences = resolvedPreviewPreferences
        self.refresher = refresher ?? .shared
        self.coordinator = coordinator ?? .shared
        self.notifier = notifier ?? ShootHealthNotificationManager.shared
        self.now = now
        self.profilesProvider = profilesProvider ?? { ServerStore.shared.profiles }
        self.sleep = sleep ?? { interval in
            try await Task.sleep(nanoseconds: UInt64(max(0.01, interval) * 1_000_000_000))
        }
        preferenceObserver = resolvedPreferences.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.reconcile()
            }
        }
        previewPreferenceObserver = resolvedPreviewPreferences.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.reconcile()
            }
        }
    }

    func setApplicationActive(_ active: Bool) {
        guard isApplicationActive != active else { return }
        isApplicationActive = active
        reconcile()
    }

    func snapshot(for serverID: UUID) -> ShootHealthServerSnapshot {
        snapshots[serverID] ?? ShootHealthServerSnapshot()
    }

    func setDismissed(_ dismissed: Bool, serverID: UUID) {
        var snapshot = snapshot(for: serverID)
        snapshot.isDismissedByUser = dismissed
        snapshots[serverID] = snapshot
        if dismissed {
            activeAlert = nil
            notifier.notify(ShootHealthAlertIssue(
                key: "\(serverID.uuidString)-outage",
                kind: .recovered,
                serverID: serverID,
                title: "Shoot Health",
                message: "Dismissed"
            ))
        }
    }

    func retryNow(profile: ServerProfile) async {
        guard !inFlight.contains(profile.id) else { return }
        inFlight.insert(profile.id)
        defer { inFlight.remove(profile.id) }
        var snapshot = snapshot(for: profile.id)
        let previousState = snapshot.state
        snapshot.state = .checking
        snapshot.isDismissedByUser = false
        snapshot.nextAttemptAt = nil
        snapshots[profile.id] = snapshot
        let outcome = await refresher.refresh(profile: profile, manual: true)
        await process(outcome, profile: profile, fallbackState: previousState)
    }

    private func reconcile() {
        healthTask?.cancel()
        healthTask = nil
        let shouldSchedule = isApplicationActive
            && previewPreferences.isEnabled
            && !previewPreferences.manualRefreshOnly
            && preferences.preferences.autoRecoveryEnabled
            && !previewPreferences.enabledServerIDs.isEmpty
        refresher.setHealthRecoveryManaged(shouldSchedule)
        guard shouldSchedule else {
            snapshots.removeAll()
            healthTask = nil
            return
        }
        healthTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Always perform one immediate foreground reconciliation.
            await runScheduledChecks()
        }
    }

    private func runScheduledChecks() async {
        while !Task.isCancelled, isApplicationActive,
              previewPreferences.isEnabled,
              !previewPreferences.manualRefreshOnly,
              preferences.preferences.autoRecoveryEnabled,
              !previewPreferences.enabledServerIDs.isEmpty {
            let profiles = profilesProvider().filter {
                $0.kind == .ftp && previewPreferences.isServerEnabled($0.id)
            }
            for profile in profiles where !Task.isCancelled {
                var snapshot = snapshot(for: profile.id)
                if snapshot.isDismissedByUser || snapshot.state == .needsAttention || inFlight.contains(profile.id) { continue }
                if let next = snapshot.nextAttemptAt, next > now() { continue }
                if snapshot.automaticAttempts >= preferences.preferences.maximumAutomaticAttempts { continue }
                if refresher.refreshingServers.contains(profile.id) { continue }
                let previousState = snapshot.state
                if snapshot.nextAttemptAt == nil && snapshot.state != .healthy {
                    snapshot.state = .checking
                    snapshots[profile.id] = snapshot
                }
                inFlight.insert(profile.id)
                let outcome = await refresher.refresh(
                    profile: profile,
                    manual: false,
                    respectRetryBackoff: false
                )
                inFlight.remove(profile.id)
                await process(outcome, profile: profile, fallbackState: previousState)
            }

            let nowDate = now()
            var earliestNextAttempt: Date?
            for profile in profiles {
                let snap = snapshot(for: profile.id)
                guard !snap.isDismissedByUser,
                      snap.state != .healthy,
                      snap.state != .needsAttention,
                      snap.automaticAttempts < preferences.preferences.maximumAutomaticAttempts else {
                    continue
                }
                if let next = snap.nextAttemptAt, next > nowDate {
                    if let current = earliestNextAttempt {
                        if next < current { earliestNextAttempt = next }
                    } else {
                        earliestNextAttempt = next
                    }
                }
            }
            let baseInterval: TimeInterval = {
                let thermal = ProcessInfo.processInfo.thermalState
                if thermal == .serious || thermal == .critical { return 60 }
                return ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 15
            }()
            let interval: TimeInterval
            if let earliestNextAttempt {
                interval = max(1, min(baseInterval, earliestNextAttempt.timeIntervalSince(nowDate)))
            } else {
                interval = baseInterval
            }
            do {
                try await sleep(interval)
            } catch {
                return
            }
        }
    }

    private func process(
        _ outcome: AndroidPreviewRefreshOutcome,
        profile: ServerProfile,
        fallbackState: ShootHealthState? = nil
    ) async {
        switch outcome {
        case .suppressed, .cancelled:
            if let fallbackState,
               var current = snapshots[profile.id],
               current.state == .checking {
                current.state = fallbackState
                snapshots[profile.id] = current
            }
            return
        case .success(let catalog):
            let previous = snapshot(for: profile.id)
            var snapshot = previous
            snapshot.state = .healthy
            snapshot.consecutiveFailures = 0
            snapshot.automaticAttempts = 0
            snapshot.lastError = nil
            snapshot.nextAttemptAt = nil
            let hadSuccessfulBaseline = snapshot.lastSuccessfulCheck != nil
            if !hadSuccessfulBaseline || catalog.revision != previous.lastCatalogRevision {
                snapshot.lastCatalogRevision = catalog.revision
                let newIDs = Set(catalog.entries.map(\.photoID))
                if !hadSuccessfulBaseline || !newIDs.isSubset(of: snapshot.knownOriginalIDs) {
                    snapshot.quietSince = now()
                }
                snapshot.knownOriginalIDs = newIDs
            }
            evaluateInactivity(snapshot: &snapshot, profile: profile)

            var comparePrevious = previous
            comparePrevious.lastSuccessfulCheck = snapshot.lastSuccessfulCheck
            if !hadSuccessfulBaseline || snapshot != comparePrevious {
                snapshot.lastSuccessfulCheck = now()
            }
            if snapshots[profile.id] != snapshot {
                snapshots[profile.id] = snapshot
            }
            coordinator.resumeInterrupted(serverID: profile.id)
            notifier.notify(ShootHealthAlertIssue(
                key: "\(profile.id.uuidString)-outage",
                kind: .recovered,
                serverID: profile.id,
                title: "\(profile.displayName) Recovered",
                message: "Preview checks and pending Android bridge work can resume."
            ))
            if activeAlert?.serverID == profile.id { activeAlert = nil }

        case .failure(let error):
            switch ShootHealthErrorClassifier.classify(error) {
            case .attention(let message):
                var snapshot = snapshot(for: profile.id)
                snapshot.state = .needsAttention
                snapshot.lastError = message
                snapshot.automaticAttempts = preferences.preferences.maximumAutomaticAttempts
                snapshot.nextAttemptAt = nil
                snapshots[profile.id] = snapshot
                emitOutage(profile: profile, message: message, snapshot: snapshot)
            case .transient(let message):
                var snapshot = snapshot(for: profile.id)
                snapshot.consecutiveFailures += 1
                snapshot.automaticAttempts += 1
                snapshot.lastError = message
                let retryDelays = [5.0, 10.0, 20.0, 40.0, 60.0]
                let delay = retryDelays[min(retryDelays.count - 1, max(0, snapshot.automaticAttempts - 1))]
                if snapshot.automaticAttempts >= preferences.preferences.maximumAutomaticAttempts {
                    snapshot.state = .needsAttention
                    snapshot.nextAttemptAt = nil
                } else {
                    snapshot.state = snapshot.automaticAttempts >= 2 ? .recovering : .retryScheduled
                    snapshot.nextAttemptAt = now().addingTimeInterval(delay)
                }
                snapshots[profile.id] = snapshot
                if snapshot.consecutiveFailures >= preferences.preferences.failureThreshold {
                    emitOutage(profile: profile, message: message, snapshot: snapshot)
                }
            }
        }
    }

    private func evaluateInactivity(
        snapshot: inout ShootHealthServerSnapshot,
        profile: ServerProfile
    ) {
        guard preferences.preferences.inactivityAlertsEnabled,
              let quietSince = snapshot.quietSince else { return }
        let elapsed = now().timeIntervalSince(quietSince)
        guard elapsed >= preferences.preferences.inactivityIntervalSeconds else { return }
        let key = "\(profile.id.uuidString)-inactivity-\(Int(quietSince.timeIntervalSince1970))"
        guard snapshot.lastInactivityAlertKey != key else { return }
        snapshot.lastInactivityAlertKey = key
        notifier.notify(ShootHealthAlertIssue(
            key: key,
            kind: .inactivity,
            serverID: profile.id,
            title: "No New Photos — Check Camera/Android",
            message: "Catalog checks are healthy, but no new original photos have appeared recently. This does not prove a connection failure."
        ))
    }

    private func emitOutage(
        profile: ServerProfile,
        message: String,
        snapshot: ShootHealthServerSnapshot
    ) {
        let issue = ShootHealthAlertIssue(
            key: "\(profile.id.uuidString)-outage",
            kind: .outage,
            serverID: profile.id,
            title: "Android Ingest Interrupted",
            message: "\(profile.displayName): \(message). Automatic recovery is limited to previously requested work."
        )
        if preferences.preferences.alertsEnabled && activeAlert != issue {
            activeAlert = issue
        }
        notifier.notify(issue)
    }
}
