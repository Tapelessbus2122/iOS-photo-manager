import Foundation
import XCTest
@testable import PhotoForge

final class AndroidBridgeJobCoordinatorTests: XCTestCase {
    func testAndroidBridgePayloadsRoundTripThroughDurableJobStore() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("android-bridge-payloads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let serverID = UUID()
        let reference = PhotoBridgeOriginalReference(
            path: "/DCIM/Trip/IMG_0001.ARW",
            name: "IMG_0001.ARW",
            size: 12_345_678,
            modifiedMilliseconds: 1_700_000_000_125
        )
        let downloadPayload = AndroidBridgePayload(
            serverID: serverID,
            operation: .downloadOriginals([reference])
        )
        let receiptPayload = AndroidBridgePayload(serverID: serverID, operation: .publishReceipt)
        let downloadID = UUID()
        let receiptID = UUID()
        let store = BackgroundJobStore(storageURL: directory.appendingPathComponent("jobs.json"))

        store.save([
            BackgroundJobRecord(
                id: downloadID,
                kind: .androidBridge,
                title: "Download originals",
                payload: .androidBridge(downloadPayload),
                requiresNetwork: true
            ),
            BackgroundJobRecord(
                id: receiptID,
                kind: .androidBridge,
                title: "Publish receipt",
                payload: .androidBridge(receiptPayload),
                requiresNetwork: true
            )
        ])

        let reloaded = BackgroundJobStore(storageURL: store.storageURL).load()
        XCTAssertEqual(reloaded.count, 2)
        XCTAssertEqual(reloaded.first(where: { $0.id == downloadID })?.payload, .androidBridge(downloadPayload))
        XCTAssertEqual(reloaded.first(where: { $0.id == receiptID })?.payload, .androidBridge(receiptPayload))
        XCTAssertEqual(reloaded.first(where: { $0.id == downloadID })?.requiresNetwork, true)

        let decodedDownload = try XCTUnwrap(reloaded.first(where: { $0.id == downloadID }))
        guard case .androidBridge(let decodedPayload) = decodedDownload.payload,
              case .downloadOriginals(let decodedReferences) = decodedPayload.operation else {
            return XCTFail("Expected a durable Android originals payload")
        }
        XCTAssertEqual(decodedReferences, [reference])
        XCTAssertEqual(decodedReferences[0].photoID, reference.photoID)
        XCTAssertEqual(
            decodedReferences[0].photoID,
            AndroidPreviewHub.photoID(
                relativePath: "DCIM/Trip/IMG_0001.ARW",
                size: 12_345_678,
                modifiedMilliseconds: 1_700_000_000_125
            )
        )
        XCTAssertEqual(decodedReferences[0].item.path, reference.path)
        XCTAssertEqual(decodedReferences[0].item.size, reference.size)
        XCTAssertEqual(
            decodedReferences[0].item.modified,
            Date(timeIntervalSince1970: 1_700_000_000.125)
        )
    }

    @MainActor
    func testEnqueueOriginalsDeduplicatesRunningAndInterruptedJobsOnlyForSameServer() throws {
        let runningReference = makeReference("running")
        let interruptedReference = makeReference("interrupted")
        let finishedReference = makeReference("finished")
        let attentionReference = makeReference("attention")
        let otherServerReference = makeReference("other-server")
        let newReference = makeReference("new")
        let profile = makeProfile()
        let otherServerID = UUID()
        let fixture = try makeFixture(
            seedRecords: [
                makeOriginalsRecord(
                    serverID: profile.id,
                    references: [interruptedReference],
                    state: .interrupted
                ),
                makeOriginalsRecord(serverID: profile.id, references: [finishedReference], state: .finished),
                makeOriginalsRecord(serverID: profile.id, references: [attentionReference], state: .needsAttention),
                makeOriginalsRecord(
                    serverID: otherServerID,
                    references: [otherServerReference],
                    state: .interrupted
                )
            ],
            blockerPayload: .androidBridge(AndroidBridgePayload(
                serverID: profile.id,
                operation: .downloadOriginals([runningReference])
            ))
        )
        defer { fixture.tearDown() }

        let result = fixture.coordinator.enqueueOriginals(
            profile: profile,
            references: [
                runningReference,
                interruptedReference,
                finishedReference,
                attentionReference,
                otherServerReference,
                newReference
            ]
        )

        XCTAssertEqual(result.skippedOriginals, 2)
        let jobID = try XCTUnwrap(result.jobIDs.singleElement)
        let record = try XCTUnwrap(fixture.manager.record(for: jobID))
        XCTAssertEqual(record.state, .queued)
        XCTAssertEqual(record.totalItems, 4)
        XCTAssertEqual(record.requiresNetwork, true)
        guard case .androidBridge(let payload) = record.payload,
              case .downloadOriginals(let references) = payload.operation else {
            return XCTFail("Expected an Android originals job")
        }
        XCTAssertEqual(payload.serverID, profile.id)
        XCTAssertEqual(references, [finishedReference, attentionReference, otherServerReference, newReference])
    }

    @MainActor
    func testReceiptSyncEnqueueSkipsInterruptedAndQueuedDuplicatesButNotTerminalHistory() throws {
        let profile = makeProfile()
        let interrupted = makeReceiptRecord(serverID: profile.id, state: .interrupted)
        let finished = makeReceiptRecord(serverID: profile.id, state: .finished)
        let fixture = try makeFixture(seedRecords: [interrupted, finished])
        defer { fixture.tearDown() }

        XCTAssertNil(fixture.coordinator.enqueueReceiptSync(profile: profile))

        fixture.coordinator.resumeInterrupted(serverID: profile.id)
        XCTAssertEqual(fixture.manager.record(for: interrupted.id)?.state, .queued)
        XCTAssertNil(fixture.coordinator.enqueueReceiptSync(profile: profile))
        XCTAssertEqual(fixture.manager.record(for: finished.id)?.state, .finished)

        let otherProfile = makeProfile()
        XCTAssertNotNil(fixture.coordinator.enqueueReceiptSync(profile: otherProfile))

        fixture.manager.cancel(jobID: interrupted.id)
        let replacementID = try XCTUnwrap(fixture.coordinator.enqueueReceiptSync(profile: profile))
        XCTAssertNotEqual(replacementID, interrupted.id)
        XCTAssertEqual(fixture.manager.record(for: replacementID)?.state, .queued)
    }

    @MainActor
    func testCoordinatorRegistersDurablePayloadResumerOnInitialization() async throws {
        let profile = makeProfile()
        let interrupted = makeReceiptRecord(serverID: profile.id, state: .interrupted)
        let fixture = try makeFixture(seedRecords: [interrupted], startBlocker: false)
        defer { fixture.tearDown() }

        fixture.coordinator.resumeInterrupted(serverID: profile.id)
        let finished = await waitUntil {
            fixture.manager.record(for: interrupted.id)?.state == .needsAttention
        }

        XCTAssertTrue(finished, "The registered payload resumer should execute the reloaded job")
        let record = try XCTUnwrap(fixture.manager.record(for: interrupted.id))
        XCTAssertNil(record.errorMessage)
        XCTAssertEqual(record.needsAttentionMessage, "The Android server profile no longer exists.")
    }

    @MainActor
    func testResumeInterruptedChangesOnlyMatchingInterruptedJobs() throws {
        let profile = makeProfile()
        let interrupted = makeReceiptRecord(serverID: profile.id, state: .interrupted)
        let finished = makeReceiptRecord(serverID: profile.id, state: .finished)
        let attention = makeReceiptRecord(serverID: profile.id, state: .needsAttention)
        let cancelled = makeReceiptRecord(serverID: profile.id, state: .cancelled)
        let otherServerInterrupted = makeReceiptRecord(serverID: UUID(), state: .interrupted)
        let fixture = try makeFixture(
            seedRecords: [interrupted, finished, attention, cancelled, otherServerInterrupted]
        )
        defer { fixture.tearDown() }

        fixture.coordinator.resumeInterrupted(serverID: profile.id)

        XCTAssertEqual(fixture.manager.record(for: interrupted.id)?.state, .queued)
        XCTAssertEqual(fixture.manager.record(for: finished.id)?.state, .finished)
        XCTAssertEqual(fixture.manager.record(for: attention.id)?.state, .needsAttention)
        XCTAssertEqual(fixture.manager.record(for: cancelled.id)?.state, .cancelled)
        XCTAssertEqual(fixture.manager.record(for: otherServerInterrupted.id)?.state, .interrupted)
    }

    func testShootHealthPreferencesDefaultsAndLegacyDecoding() throws {
        let decoder = JSONDecoder()
        let defaults = try decoder.decode(ShootHealthPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(defaults, ShootHealthPreferences())

        let legacyJSON = """
        {
          "alertsEnabled": false,
          "inactivityIntervalSeconds": 30,
          "failureThreshold": 0,
          "maximumAutomaticAttempts": 0
        }
        """
        let legacy = try decoder.decode(ShootHealthPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(legacy.alertsEnabled)
        XCTAssertTrue(legacy.autoRecoveryEnabled)
        XCTAssertFalse(legacy.inactivityAlertsEnabled)
        XCTAssertEqual(legacy.inactivityIntervalSeconds, 120)
        XCTAssertEqual(legacy.failureThreshold, 1)
        XCTAssertEqual(legacy.maximumAutomaticAttempts, 1)

        let custom = ShootHealthPreferences(
            alertsEnabled: false,
            autoRecoveryEnabled: false,
            inactivityAlertsEnabled: true,
            inactivityIntervalSeconds: 600,
            failureThreshold: 4,
            maximumAutomaticAttempts: 2
        )
        let roundTripped = try decoder.decode(
            ShootHealthPreferences.self,
            from: JSONEncoder().encode(custom)
        )
        XCTAssertEqual(roundTripped, custom)
    }

    @MainActor
    func testShootHealthPreferenceStoreReadsLegacyDataAndPersistsUpdates() throws {
        let suiteName = "android-bridge-preferences-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Data("{}".utf8), forKey: "photoforge.shootHealth.preferences")

        let store = ShootHealthPreferenceStore(defaults: defaults)
        XCTAssertEqual(store.preferences, ShootHealthPreferences())

        store.preferences = ShootHealthPreferences(
            alertsEnabled: false,
            autoRecoveryEnabled: false,
            inactivityAlertsEnabled: true,
            inactivityIntervalSeconds: 420,
            failureThreshold: 2,
            maximumAutomaticAttempts: 3
        )

        let reloaded = ShootHealthPreferenceStore(defaults: defaults)
        XCTAssertEqual(reloaded.preferences, store.preferences)
    }

    func testShootHealthErrorClassifierSeparatesTransientAndAttentionFailures() {
        XCTAssertEqual(
            ShootHealthErrorClassifier.classify(RemoteError.connection("connection reset")),
            .transient("connection reset")
        )
        XCTAssertEqual(
            ShootHealthErrorClassifier.classify(RemoteError.protocolError("FTP (425) data connection unavailable")),
            .transient("FTP (425) data connection unavailable")
        )
        XCTAssertEqual(
            ShootHealthErrorClassifier.classify(RemoteError.protocolError("FTP 451 transfer aborted")),
            .transient("FTP 451 transfer aborted")
        )
        assertTransient(NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost))
        assertTransient(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut))
        assertTransient(CancellationError())

        XCTAssertEqual(
            ShootHealthErrorClassifier.classify(RemoteError.notFound("/DCIM/missing.jpg")),
            .attention("The requested original is no longer available: /DCIM/missing.jpg")
        )
        XCTAssertEqual(
            ShootHealthErrorClassifier.classify(RemoteError.unsupported("ranged reads")),
            .attention("This server does not support ranged reads.")
        )
        assertAttention(RemoteError.protocolError("530 Authentication required"))
        assertAttention(AndroidPreviewCatalogError.invalidHeader)
        assertAttention(NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse))
        assertAttention(NSError(domain: "PhotoForgeTests", code: 1))
    }

    private func makeReference(_ label: String) -> PhotoBridgeOriginalReference {
        let name = "\(label)-\(UUID().uuidString).jpg"
        return PhotoBridgeOriginalReference(
            path: "/DCIM/\(name)",
            name: name,
            size: 1_024,
            modifiedMilliseconds: 1_700_000_000_000
        )
    }

    private func makeProfile() -> ServerProfile {
        ServerProfile(name: "Android", kind: .ftp, host: "127.0.0.1", port: 2121)
    }

    private func makeOriginalsRecord(
        serverID: UUID,
        references: [PhotoBridgeOriginalReference],
        state: BackgroundJobState
    ) -> BackgroundJobRecord {
        BackgroundJobRecord(
            kind: .androidBridge,
            title: "Android originals",
            state: state,
            payload: .androidBridge(AndroidBridgePayload(
                serverID: serverID,
                operation: .downloadOriginals(references)
            ))
        )
    }

    private func makeReceiptRecord(
        serverID: UUID,
        state: BackgroundJobState
    ) -> BackgroundJobRecord {
        BackgroundJobRecord(
            kind: .androidBridge,
            title: "Android receipt",
            state: state,
            payload: .androidBridge(AndroidBridgePayload(serverID: serverID, operation: .publishReceipt))
        )
    }

    private func assertTransient(
        _ error: Error,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .transient = ShootHealthErrorClassifier.classify(error) else {
            return XCTFail("Expected a transient failure, got \(ShootHealthErrorClassifier.classify(error))", file: file, line: line)
        }
    }

    private func assertAttention(
        _ error: Error,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .attention = ShootHealthErrorClassifier.classify(error) else {
            return XCTFail("Expected an attention failure, got \(ShootHealthErrorClassifier.classify(error))", file: file, line: line)
        }
    }

    @MainActor
    private func makeFixture(
        seedRecords: [BackgroundJobRecord],
        startBlocker: Bool = true,
        blockerPayload: BackgroundJobPayload = .none
    ) throws -> AndroidBridgeCoordinatorFixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("android-bridge-coordinator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let suiteName = "android-bridge-jobs-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(JobConcurrencyMode.serial.rawValue, forKey: "photoforge.jobs.concurrencyMode")
        defaults.set(
            try JSONEncoder().encode(JobGuardRailSettings(notificationsEnabled: false)),
            forKey: "photoforge.jobs.guardRails"
        )

        let store = BackgroundJobStore(storageURL: directory.appendingPathComponent("jobs.json"))
        store.save(seedRecords)
        let manager = JobManager(
            store: store,
            defaults: defaults,
            taskRunner: AndroidBridgeMockBackgroundTaskRunner(),
            conditionMonitor: ConditionMonitor(startMonitoring: false),
            notifyOnCompletion: false
        )

        var blockerID: UUID?
        if startBlocker {
            blockerID = manager.enqueue(
                kind: .androidBridge,
                title: "Test scheduler blocker",
                payload: blockerPayload
            ) { _ in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
                return .cancelled
            }
        }
        let coordinator = AndroidBridgeJobCoordinator(jobManager: manager)
        return AndroidBridgeCoordinatorFixture(
            manager: manager,
            coordinator: coordinator,
            blockerID: blockerID,
            directory: directory,
            defaults: defaults,
            suiteName: suiteName
        )
    }

    @MainActor
    private func waitUntil(
        attempts: Int = 200,
        predicate: @escaping @MainActor () -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if predicate() { return true }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return predicate()
    }
}

@MainActor
private final class AndroidBridgeCoordinatorFixture {
    let manager: JobManager
    let coordinator: AndroidBridgeJobCoordinator
    private let blockerID: UUID?
    private let directory: URL
    private let defaults: UserDefaults
    private let suiteName: String

    init(
        manager: JobManager,
        coordinator: AndroidBridgeJobCoordinator,
        blockerID: UUID?,
        directory: URL,
        defaults: UserDefaults,
        suiteName: String
    ) {
        self.manager = manager
        self.coordinator = coordinator
        self.blockerID = blockerID
        self.directory = directory
        self.defaults = defaults
        self.suiteName = suiteName
    }

    func tearDown() {
        for record in manager.records where record.id != blockerID && !record.state.isTerminal {
            manager.cancel(jobID: record.id)
        }
        if let blockerID {
            manager.cancel(jobID: blockerID)
        }
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
    }
}

private final class AndroidBridgeMockBackgroundTaskRunner: BackgroundTaskRunning, @unchecked Sendable {
    func runContinuedTask(
        jobID: UUID,
        title: String,
        subtitle: String,
        work: @escaping @Sendable (BackgroundTaskHandle) async -> Bool
    ) async -> (succeeded: Bool, expired: Bool) {
        let handle = BackgroundTaskHandle()
        let succeeded = await work(handle)
        return (succeeded, handle.isExpired)
    }
}

private extension Array {
    var singleElement: Element? {
        count == 1 ? first : nil
    }
}
