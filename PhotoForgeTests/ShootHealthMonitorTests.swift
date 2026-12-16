import Foundation
import XCTest
@testable import PhotoForge

@MainActor
private final class ShootHealthClock {
    var date = Date(timeIntervalSince1970: 1_700_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

@MainActor
private final class ShootHealthNotifierSpy: ShootHealthNotifying {
    var issues: [ShootHealthAlertIssue] = []
    func notify(_ issue: ShootHealthAlertIssue) { issues.append(issue) }
}

private actor ShootHealthLoader {
    private(set) var shouldFail = true
    private(set) var attentionFailure = false
    private(set) var count = 0

    func setShouldFail(_ value: Bool) {
        shouldFail = value
    }

    func setAttentionFailure(_ value: Bool) {
        attentionFailure = value
    }

    func load(profile: ServerProfile) async throws -> AndroidPreviewCatalog {
        count += 1
        if shouldFail {
            if attentionFailure { throw AndroidPreviewCatalogError.invalidHeader }
            throw RemoteError.connection("connection reset")
        }
        return AndroidPreviewCatalog(
            revision: "1",
            updatedAtMilliseconds: 1_000,
            entries: []
        )
    }
}

final class ShootHealthMonitorTests: XCTestCase {
    @MainActor
    func testFailureThresholdBackoffAndSuccessfulRecoveryReset() async throws {
        let context = try makeContext()
        await context.loader.setShouldFail(true)
        context.monitor.setApplicationActive(true)
        await waitUntil { context.monitor.snapshot(for: context.profile.id).consecutiveFailures >= 3 }

        let failed = context.monitor.snapshot(for: context.profile.id)
        XCTAssertEqual(failed.consecutiveFailures, 3)
        XCTAssertEqual(failed.state, .recovering)
        XCTAssertEqual(failed.automaticAttempts, 3)
        XCTAssertEqual(Set(context.notifier.issues.filter { $0.kind == .outage }.map(\.key)).count, 1)
        let failureCount = await context.loader.count
        XCTAssertGreaterThanOrEqual(failureCount, 3)

        await context.loader.setShouldFail(false)
        await waitUntil { context.monitor.snapshot(for: context.profile.id).state == .healthy }
        let recovered = context.monitor.snapshot(for: context.profile.id)
        XCTAssertEqual(recovered.consecutiveFailures, 0)
        XCTAssertEqual(recovered.automaticAttempts, 0)
        XCTAssertNil(recovered.nextAttemptAt)
        XCTAssertTrue(context.notifier.issues.contains { $0.kind == .recovered })
        context.monitor.setApplicationActive(false)
    }

    @MainActor
    func testMaximumAttemptsStopAndManualRetryWorks() async throws {
        let context = try makeContext()
        context.monitor.setApplicationActive(true)
        await waitUntil {
            context.monitor.snapshot(for: context.profile.id).automaticAttempts >= 5
        }
        let countAtStop = await context.loader.count
        try await Task.sleep(nanoseconds: 30_000_000)
        let countAfterStop = await context.loader.count
        XCTAssertEqual(countAfterStop, countAtStop)
        XCTAssertEqual(context.monitor.snapshot(for: context.profile.id).state, .needsAttention)
        XCTAssertEqual(Set(context.notifier.issues.filter { $0.kind == .outage }.map(\.key)).count, 1)

        await context.loader.setShouldFail(false)
        await context.monitor.retryNow(profile: context.profile)
        XCTAssertEqual(context.monitor.snapshot(for: context.profile.id).state, .healthy)
        context.monitor.setApplicationActive(false)
    }

    @MainActor
    func testManualRefreshOnlyDoesNotStartHealthPolling() async throws {
        let context = try makeContext()
        context.previewPreferences.manualRefreshOnly = true
        context.monitor.setApplicationActive(true)
        try await Task.sleep(nanoseconds: 30_000_000)
        let scheduledCount = await context.loader.count
        XCTAssertEqual(scheduledCount, 0)
        context.monitor.setApplicationActive(false)
    }

    @MainActor
    func testAttentionFailureStopsScheduledRecovery() async throws {
        let context = try makeContext()
        await context.loader.setAttentionFailure(true)
        context.monitor.setApplicationActive(true)
        await waitUntil {
            context.monitor.snapshot(for: context.profile.id).state == .needsAttention
        }
        let failedCount = await context.loader.count
        try await Task.sleep(nanoseconds: 30_000_000)
        let countAfterWait = await context.loader.count
        XCTAssertEqual(countAfterWait, failedCount)
        context.monitor.setApplicationActive(false)
    }

    @MainActor
    func testInactivityAlertUsesOriginalIDsAndDoesNotRepeat() async throws {
        let context = try makeContext()
        await context.loader.setShouldFail(false)
        context.preferences.preferences.inactivityAlertsEnabled = true
        context.monitor.setApplicationActive(true)
        await waitUntil { context.monitor.snapshot(for: context.profile.id).lastSuccessfulCheck != nil }

        context.clock.advance(121)
        await waitUntil { context.notifier.issues.contains { $0.kind == .inactivity } }
        XCTAssertTrue(context.notifier.issues.contains { $0.kind == .inactivity }, "Quiet period should produce one informational alert")
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(context.notifier.issues.filter { $0.kind == .inactivity }.count, 1)
        XCTAssertEqual(context.monitor.snapshot(for: context.profile.id).state, .healthy)
        context.monitor.setApplicationActive(false)
    }

    @MainActor
    func testAlertJournalDeduplicatesAcrossReload() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shoot-health-journal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("alerts.json")
        let first = ShootHealthAlertJournal(storageURL: url)
        let key = "\(UUID().uuidString)-outage"
        XCTAssertFalse(first.contains(key))
        first.record(key)
        first.record(key)

        let reloaded = ShootHealthAlertJournal(storageURL: url)
        XCTAssertTrue(reloaded.contains(key))
        reloaded.remove { $0 == key }
        XCTAssertFalse(ShootHealthAlertJournal(storageURL: url).contains(key))
    }

    @MainActor
    func testHealthyServerStaysHealthyDuringPollAndSuppressedRefresh() async throws {
        let context = try makeContext()
        await context.loader.setShouldFail(false)
        context.monitor.setApplicationActive(true)
        await waitUntil {
            context.monitor.snapshot(for: context.profile.id).lastSuccessfulCheck != nil
                && context.monitor.snapshot(for: context.profile.id).state == .healthy
        }

        // Routine polls while healthy and suppressed refreshes (e.g. during an active import)
        // must keep the server healthy rather than flickering or sticking on .checking.
        context.refresher.setImporting(true, for: context.profile.id)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(context.monitor.snapshot(for: context.profile.id).state, .healthy)

        // Manual retry while suppressed must also restore .healthy instead of getting stuck in .checking.
        await context.monitor.retryNow(profile: context.profile)
        XCTAssertEqual(context.monitor.snapshot(for: context.profile.id).state, .healthy)

        context.refresher.setImporting(false, for: context.profile.id)
        context.monitor.setApplicationActive(false)
    }

    @MainActor
    private func makeContext() throws -> (
        monitor: ShootHealthMonitor,
        profile: ServerProfile,
        loader: ShootHealthLoader,
        notifier: ShootHealthNotifierSpy,
        clock: ShootHealthClock,
        preferences: ShootHealthPreferenceStore,
        previewPreferences: AndroidPreviewPreferences,
        refresher: AndroidPreviewAutoRefreshController
    ) {
        let suite = "shoot-health-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let preferences = ShootHealthPreferenceStore(defaults: defaults)
        preferences.preferences.inactivityIntervalSeconds = 120
        let previewPreferences = AndroidPreviewPreferences(defaults: defaults)
        previewPreferences.isEnabled = true
        let profile = ServerProfile(name: "Android", kind: .ftp, host: "127.0.0.1", port: 2121)
        previewPreferences.setServerEnabled(true, profile.id)
        let loader = ShootHealthLoader()
        let refresher = AndroidPreviewAutoRefreshController(
            preferences: previewPreferences,
            automaticInterval: 0.005,
            retryDelay: 60,
            profilesProvider: { [profile] },
            loader: { profile in try await loader.load(profile: profile) }
        )
        let monitorDefaults = try XCTUnwrap(UserDefaults(suiteName: "shoot-health-jobs-\(UUID().uuidString)"))
        let manager = JobManager(
            store: BackgroundJobStore(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent("shoot-health-jobs-\(UUID().uuidString).json")),
            defaults: monitorDefaults,
            taskRunner: SystemBackgroundTaskBridge.shared,
            conditionMonitor: ConditionMonitor(startMonitoring: false),
            notifyOnCompletion: false
        )
        let coordinator = AndroidBridgeJobCoordinator(jobManager: manager)
        let notifier = ShootHealthNotifierSpy()
        let clock = ShootHealthClock()
        let monitor = ShootHealthMonitor(
            preferences: preferences,
            previewPreferences: previewPreferences,
            refresher: refresher,
            coordinator: coordinator,
            notifier: notifier,
            now: { clock.date },
            profilesProvider: { [profile] },
            sleep: { interval in
                clock.advance(interval)
                try await Task.sleep(nanoseconds: 5_000_000)
            }
        )
        return (monitor, profile, loader, notifier, clock, preferences, previewPreferences, refresher)
    }

    @MainActor
    private func waitUntil(
        _ predicate: @escaping @MainActor () -> Bool,
        attempts: Int = 500
    ) async {
        for _ in 0..<attempts {
            if predicate() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}
