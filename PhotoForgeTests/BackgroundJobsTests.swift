import Foundation
import XCTest
@testable import PhotoForge

final class BackgroundJobsTests: XCTestCase {
    func testSchedulerPolicyParallelVsSerialAndSerialWorkflow() {
        let denoise1 = BackgroundJobRecord(kind: .denoise, title: "Denoise 1", state: .running)
        let denoise2 = BackgroundJobRecord(kind: .denoise, title: "Denoise 2", state: .queued)
        let backup1 = BackgroundJobRecord(kind: .transferBackup, title: "NAS Backup", state: .queued)
        let wf1 = BackgroundJobRecord(kind: .workflowRun, title: "Workflow 1", state: .queued)

        // Parallel mode allows one active job per kind
        let parallelRunnable = JobSchedulerPolicy.nextRunnableJobIDs(
            records: [denoise1, denoise2, backup1, wf1],
            concurrencyMode: .parallel
        )
        XCTAssertEqual(Set(parallelRunnable), Set([backup1.id, wf1.id]))
        XCTAssertFalse(parallelRunnable.contains(denoise2.id))

        // Serial and serialWorkflow block while any job is active
        XCTAssertTrue(JobSchedulerPolicy.nextRunnableJobIDs(
            records: [denoise1, backup1],
            concurrencyMode: .serial
        ).isEmpty)
        XCTAssertTrue(JobSchedulerPolicy.nextRunnableJobIDs(
            records: [denoise1, wf1],
            concurrencyMode: .serialWorkflow
        ).isEmpty)

        // When idle, serial starts only the first queued job
        let idleRunnable = JobSchedulerPolicy.nextRunnableJobIDs(
            records: [denoise2, backup1, wf1],
            concurrencyMode: .serial
        )
        XCTAssertEqual(idleRunnable, [denoise2.id])
    }

    func testGuardRailEvaluatorThermalBatteryLowPowerAndCellular() {
        let defaultSettings = JobGuardRailSettings(
            pauseCPUOnSeriousThermal: true,
            pauseCPUOnLowBattery: true,
            lowBatteryThresholdPercent: 20,
            pauseCPUOnLowPowerMode: true,
            allowNetworkTransfersOnCellular: false,
            notificationsEnabled: true,
            hapticAndSoundInForeground: true,
            liveActivityEnabled: true
        )

        // 1. Serious thermal pauses CPU-heavy jobs, not network transfers
        let hotSnap = DeviceConditionSnapshot(thermalState: .serious, batteryLevel: 0.9, isCharging: false, isLowPowerMode: false, isExpensiveNetwork: false, isNetworkSatisfied: true)
        XCTAssertEqual(
            JobGuardRailEvaluator.pauseReason(for: .denoise, snapshot: hotSnap, settings: defaultSettings, isBackgrounded: false),
            .thermalSerious
        )
        XCTAssertNil(
            JobGuardRailEvaluator.pauseReason(for: .transferBackup, snapshot: hotSnap, settings: defaultSettings, isBackgrounded: false)
        )

        // 2. Low battery pauses CPU jobs only when unplugged
        let lowBatteryUnplugged = DeviceConditionSnapshot(thermalState: .nominal, batteryLevel: 0.12, isCharging: false)
        XCTAssertEqual(
            JobGuardRailEvaluator.pauseReason(for: .workflowRun, snapshot: lowBatteryUnplugged, settings: defaultSettings, isBackgrounded: false),
            .lowBattery
        )
        var lowBatteryCharging = lowBatteryUnplugged
        lowBatteryCharging.isCharging = true
        XCTAssertNil(
            JobGuardRailEvaluator.pauseReason(for: .workflowRun, snapshot: lowBatteryCharging, settings: defaultSettings, isBackgrounded: false)
        )

        // 3. Low Power Mode pauses CPU jobs only when backgrounded
        let lpmSnap = DeviceConditionSnapshot(thermalState: .nominal, batteryLevel: 0.85, isCharging: false, isLowPowerMode: true)
        XCTAssertNil(
            JobGuardRailEvaluator.pauseReason(for: .cubeBatch, snapshot: lpmSnap, settings: defaultSettings, isBackgrounded: false)
        )
        XCTAssertEqual(
            JobGuardRailEvaluator.pauseReason(for: .cubeBatch, snapshot: lpmSnap, settings: defaultSettings, isBackgrounded: true),
            .lowPowerMode
        )

        // 4. Cellular guard rail pauses network jobs and workflows overridden with requiresNetworkOverride
        let cellularSnap = DeviceConditionSnapshot(isExpensiveNetwork: true, isNetworkSatisfied: true)
        XCTAssertEqual(
            JobGuardRailEvaluator.pauseReason(for: .catalogSync, snapshot: cellularSnap, settings: defaultSettings, isBackgrounded: false),
            .cellularDisallowed
        )
        XCTAssertEqual(
            JobGuardRailEvaluator.pauseReason(for: .workflowRun, snapshot: cellularSnap, settings: defaultSettings, isBackgrounded: false, requiresNetworkOverride: true),
            .cellularDisallowed
        )
        var cellularAllowed = defaultSettings
        cellularAllowed.allowNetworkTransfersOnCellular = true
        XCTAssertNil(
            JobGuardRailEvaluator.pauseReason(for: .catalogSync, snapshot: cellularSnap, settings: cellularAllowed, isBackgrounded: false)
        )
    }

    @MainActor
    func testStoreReconcileInterruptedAndJobManagerExpirationResume() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-jobs-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let storeURL = tmp.appendingPathComponent("jobs.json")
        let suiteName = "photoforge.jobs.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Seed store with a running and finished record to simulate post-crash relaunch reconciliation
        let preCrashStore = BackgroundJobStore(storageURL: storeURL)
        let activeID = UUID()
        let doneID = UUID()
        preCrashStore.save([
            BackgroundJobRecord(id: activeID, kind: .denoise, title: "Was Running", state: .running),
            BackgroundJobRecord(id: doneID, kind: .transferBackup, title: "Done Backup", state: .finished)
        ])

        let reconciled = preCrashStore.reconcileInterruptedOnLaunch()
        XCTAssertEqual(reconciled.first(where: { $0.id == activeID })?.state, .interrupted)
        XCTAssertEqual(reconciled.first(where: { $0.id == doneID })?.state, .finished)

        // Test JobManager expiration -> .interrupted -> resumeAllInterrupted() -> .finished
        let prevBGFlag = FeatureFlags.shared.backgroundJobsEnabled
        FeatureFlags.shared.backgroundJobsEnabled = true
        defer { FeatureFlags.shared.backgroundJobsEnabled = prevBGFlag }

        let mockRunner = MockBackgroundTaskRunner(expireFirstAttempt: true)
        let monitor = ConditionMonitor(startMonitoring: false)
        let manager = JobManager(
            store: BackgroundJobStore(storageURL: storeURL),
            defaults: defaults,
            taskRunner: mockRunner,
            conditionMonitor: monitor,
            notifyOnCompletion: false
        )

        final class ResumedFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func mark() { lock.lock(); value = true; lock.unlock() }
            var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        }
        let resumerCalled = ResumedFlag()
        manager.registerPayloadResumer(for: .cubeBatch) { _, context in
            await context.updateProgress(1.0, 1, 1, "Resumed Done", false, nil)
            resumerCalled.mark()
            return .finished(subtitle: "Resumed Done")
        }

        let jobID = manager.enqueue(
            kind: .cubeBatch,
            title: "LUT Batch",
            payload: .cubeBatch(lutID: "warm", intensity: 0.8, itemPaths: ["/a.jpg"])
        ) { context in
            while !context.taskHandle.isExpired && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            return .interrupted
        }

        // Wait until expiration moves job to .interrupted
        for _ in 0..<120 {
            if manager.record(for: jobID)?.state == .interrupted {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(manager.record(for: jobID)?.state, .interrupted)
        XCTAssertGreaterThanOrEqual(manager.interruptedCount, 1)

        // Resume all interrupted jobs
        mockRunner.expireFirstAttempt = false
        manager.resumeAllInterrupted()

        for _ in 0..<200 {
            if resumerCalled.isSet && manager.record(for: jobID)?.state == .finished {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(resumerCalled.isSet, "Resumer should have run after Resume All")
        XCTAssertEqual(manager.record(for: jobID)?.state, .finished)
    }

    @MainActor
    func testAppBackupSnapshotIncludesV115FieldsAndExcludesSecrets() throws {
        let wf = WorkflowTemplates.builtIn().first!
        let nasConfig = NASHubSyncConfig(
            isEnabled: true,
            serverID: UUID(),
            remoteFolderPath: "/PhotoForgeSync",
            syncOriginalPhotos: true
        )
        let rails = JobGuardRailSettings(
            pauseCPUOnSeriousThermal: false,
            pauseCPUOnLowBattery: true,
            lowBatteryThresholdPercent: 30,
            pauseCPUOnLowPowerMode: false,
            allowNetworkTransfersOnCellular: true,
            notificationsEnabled: false,
            hapticAndSoundInForeground: false,
            liveActivityEnabled: true
        )

        let snap = PhotoForgeAppSnapshot(
            workflows: [wf],
            jobConcurrencyMode: .serialWorkflow,
            jobGuardRails: rails,
            nasHubSyncConfig: nasConfig
        )
        let data = try AppBackupSnapshotManager.encodeSnapshot(snap)
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        let decoded = try isoDecoder.decode(PhotoForgeAppSnapshot.self, from: data)
        XCTAssertNoThrow(try decoded.validate())
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.workflows?.count, 1)
        XCTAssertEqual(decoded.jobConcurrencyMode, .serialWorkflow)
        XCTAssertEqual(decoded.jobGuardRails, rails)
        XCTAssertEqual(decoded.nasHubSyncConfig, nasConfig)

        let jsonStr = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(jsonStr.contains("sshPrivateKey"))
        XCTAssertFalse(jsonStr.contains("pairingKeyBase64"))
        XCTAssertFalse(jsonStr.contains("keychainSecrets"))
    }
}

private final class MockBackgroundTaskRunner: BackgroundTaskRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _expireFirstAttempt: Bool

    var expireFirstAttempt: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _expireFirstAttempt
        }
        set {
            lock.lock()
            _expireFirstAttempt = newValue
            lock.unlock()
        }
    }

    init(expireFirstAttempt: Bool) {
        self._expireFirstAttempt = expireFirstAttempt
    }

    func runContinuedTask(
        jobID: UUID,
        title: String,
        subtitle: String,
        work: @escaping @Sendable (BackgroundTaskHandle) async -> Bool
    ) async -> (succeeded: Bool, expired: Bool) {
        let handle = BackgroundTaskHandle()
        let shouldExpire = expireFirstAttempt
        if shouldExpire {
            Task {
                try? await Task.sleep(nanoseconds: 40_000_000)
                handle.markExpired()
            }
        }
        let ok = await work(handle)
        return (ok, handle.isExpired)
    }
}
