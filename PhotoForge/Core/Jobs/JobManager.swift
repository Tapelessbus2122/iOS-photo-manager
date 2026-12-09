import Foundation
import SwiftUI

enum BackgroundJobOutcome: Sendable {
    case finished(subtitle: String? = nil)
    case needsAttention(String)
    case failed(String)
    case cancelled
    case interrupted
}

struct JobExecutionContext: Sendable {
    let jobID: UUID
    let taskHandle: BackgroundTaskHandle
    let waitIfPaused: @Sendable (_ requiresNetworkOverride: Bool?) async throws -> Void
    let updateProgress: @Sendable (
        _ fraction: Double,
        _ completedItems: Int?,
        _ totalItems: Int?,
        _ subtitle: String?,
        _ cpuFallbackActive: Bool?,
        _ checkpointData: Data?
    ) async -> Void
    let loadCheckpointData: @Sendable () async -> Data?
    let currentGuardRails: @Sendable () async -> JobGuardRailSettings
}

typealias BackgroundJobExecutor = @Sendable (JobExecutionContext) async -> BackgroundJobOutcome
typealias BackgroundJobPayloadResumer = @Sendable (BackgroundJobRecord, JobExecutionContext) async -> BackgroundJobOutcome

enum JobSchedulerPolicy {
    static func nextRunnableJobIDs(
        records: [BackgroundJobRecord],
        concurrencyMode: JobConcurrencyMode
    ) -> [UUID] {
        switch concurrencyMode {
        case .serial, .serialWorkflow:
            if records.contains(where: { $0.state.isActive }) {
                return []
            }
            if let firstQueued = records.first(where: { $0.state == .queued }) {
                return [firstQueued.id]
            }
            return []

        case .parallel:
            var activeKinds = Set(records.filter { $0.state.isActive }.map(\.kind))
            var runnable: [UUID] = []
            for record in records where record.state == .queued {
                if !activeKinds.contains(record.kind) {
                    activeKinds.insert(record.kind)
                    runnable.append(record.id)
                }
            }
            return runnable
        }
    }
}

@MainActor
final class JobManager: ObservableObject {
    static let shared = JobManager()

    private enum DefaultsKeys {
        static let concurrencyMode = "photoforge.jobs.concurrencyMode"
        static let guardRails = "photoforge.jobs.guardRails"
    }

    @Published private(set) var records: [BackgroundJobRecord] = []
    @Published var concurrencyMode: JobConcurrencyMode {
        didSet {
            defaults.set(concurrencyMode.rawValue, forKey: DefaultsKeys.concurrencyMode)
            scheduleNextJobs()
        }
    }
    @Published var guardRails: JobGuardRailSettings {
        didSet {
            if let data = try? JSONEncoder().encode(guardRails) {
                defaults.set(data, forKey: DefaultsKeys.guardRails)
            }
            refreshLiveActivity()
        }
    }

    private let store: BackgroundJobStore
    private let defaults: UserDefaults
    private let taskRunner: BackgroundTaskRunning
    private let conditionMonitor: ConditionMonitor
    private let notifyOnCompletion: Bool

    private var executors: [UUID: BackgroundJobExecutor] = [:]
    private var payloadResumers: [BackgroundJobKind: BackgroundJobPayloadResumer] = [:]
    private var runningTasks: [UUID: Task<Void, Never>] = [:]
    private var handles: [UUID: BackgroundTaskHandle] = [:]

    init(
        store: BackgroundJobStore = BackgroundJobStore(),
        defaults: UserDefaults = .standard,
        taskRunner: BackgroundTaskRunning = SystemBackgroundTaskBridge.shared,
        conditionMonitor: ConditionMonitor = .shared,
        notifyOnCompletion: Bool = true
    ) {
        self.store = store
        self.defaults = defaults
        self.taskRunner = taskRunner
        self.conditionMonitor = conditionMonitor
        self.notifyOnCompletion = notifyOnCompletion

        if let rawMode = defaults.string(forKey: DefaultsKeys.concurrencyMode),
           let mode = JobConcurrencyMode(rawValue: rawMode) {
            self.concurrencyMode = mode
        } else {
            self.concurrencyMode = .parallel
        }

        if let data = defaults.data(forKey: DefaultsKeys.guardRails),
           let decoded = try? JSONDecoder().decode(JobGuardRailSettings.self, from: data) {
            self.guardRails = decoded
        } else {
            self.guardRails = JobGuardRailSettings()
        }

        self.records = store.reconcileInterruptedOnLaunch()
        refreshLiveActivity()
    }

    // MARK: - Derived Collections

    var activeRecords: [BackgroundJobRecord] {
        records.filter { $0.state == .running || $0.state == .paused }
    }

    var queuedRecords: [BackgroundJobRecord] {
        records.filter { $0.state == .queued }
    }

    var interruptedRecords: [BackgroundJobRecord] {
        records.filter { $0.state == .interrupted }
    }

    var attentionRecords: [BackgroundJobRecord] {
        records.filter { $0.state == .needsAttention || $0.state == .failed }
    }

    var recentRecords: [BackgroundJobRecord] {
        records.filter { $0.state == .finished || $0.state == .cancelled }
            .sorted { ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt) }
    }

    var activeBadgeCount: Int {
        records.filter {
            $0.state == .running
                || $0.state == .paused
                || $0.state == .queued
                || $0.state == .interrupted
                || $0.state == .needsAttention
        }.count
    }

    var interruptedCount: Int {
        interruptedRecords.count
    }

    // MARK: - Registration & Enqueue

    func registerPayloadResumer(for kind: BackgroundJobKind, handler: @escaping BackgroundJobPayloadResumer) {
        payloadResumers[kind] = handler
    }

    @discardableResult
    func enqueue(
        kind: BackgroundJobKind,
        title: String,
        subtitle: String = "",
        totalItems: Int = 0,
        payload: BackgroundJobPayload = .none,
        requiresNetwork: Bool? = nil,
        executor: @escaping BackgroundJobExecutor
    ) -> UUID {
        if guardRails.notificationsEnabled {
            JobNotificationManager.shared.requestAuthorizationIfNeeded()
        }
        let record = BackgroundJobRecord(
            kind: kind,
            title: title,
            subtitle: subtitle,
            state: .queued,
            progress: 0,
            completedItems: 0,
            totalItems: totalItems,
            payload: payload,
            createdAt: Date(),
            requiresNetwork: requiresNetwork
        )
        records.append(record)
        executors[record.id] = executor
        persistAndRefresh()
        scheduleNextJobs()
        return record.id
    }

    func record(for id: UUID) -> BackgroundJobRecord? {
        records.first { $0.id == id }
    }

    func updateProgress(
        jobID: UUID,
        fraction: Double,
        completedItems: Int? = nil,
        totalItems: Int? = nil,
        subtitle: String? = nil,
        cpuFallbackActive: Bool? = nil,
        checkpointData: Data? = nil
    ) {
        guard let index = records.firstIndex(where: { $0.id == jobID }) else { return }
        records[index].progress = min(max(fraction, 0), 1)
        if let completedItems {
            records[index].completedItems = completedItems
        }
        if let totalItems {
            records[index].totalItems = totalItems
        }
        if let subtitle {
            records[index].subtitle = subtitle
        }
        if let cpuFallbackActive {
            records[index].isBackgroundComputeFallbackActive = cpuFallbackActive
        }
        if let checkpointData {
            records[index].checkpointData = checkpointData
            store.save(records)
        }
        handles[jobID]?.reportProgress(
            fraction: records[index].progress,
            subtitle: records[index].subtitle
        )
        refreshLiveActivity()
    }

    func currentPauseReason(for jobID: UUID, requiresNetworkOverride: Bool? = nil) -> JobPauseReason? {
        guard let record = record(for: jobID) else { return nil }
        conditionMonitor.refreshDeviceState()
        return JobGuardRailEvaluator.pauseReason(
            for: record.kind,
            snapshot: conditionMonitor.snapshot,
            settings: guardRails,
            isBackgrounded: conditionMonitor.isBackgrounded,
            requiresNetworkOverride: requiresNetworkOverride ?? record.requiresNetwork
        )
    }

    func waitIfPaused(for jobID: UUID, requiresNetworkOverride: Bool? = nil) async throws {
        while true {
            try Task.checkCancellation()
            if handles[jobID]?.isCancelled == true {
                throw CancellationError()
            }
            guard let reason = currentPauseReason(for: jobID, requiresNetworkOverride: requiresNetworkOverride) else {
                if let index = records.firstIndex(where: { $0.id == jobID }),
                   records[index].state == .paused {
                    records[index].state = .running
                    records[index].pauseReason = nil
                    persistAndRefresh()
                }
                return
            }
            if let index = records.firstIndex(where: { $0.id == jobID }) {
                if records[index].state != .paused || records[index].pauseReason != reason {
                    records[index].state = .paused
                    records[index].pauseReason = reason
                    persistAndRefresh()
                }
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    // MARK: - Controls

    func cancel(jobID: UUID) {
        handles[jobID]?.markCancelled()
        runningTasks[jobID]?.cancel()
        runningTasks.removeValue(forKey: jobID)
        executors.removeValue(forKey: jobID)
        if let index = records.firstIndex(where: { $0.id == jobID }) {
            records[index].state = .cancelled
            records[index].pauseReason = nil
            records[index].finishedAt = Date()
            records[index].isBackgroundComputeFallbackActive = false
            persistAndRefresh()
        }
        scheduleNextJobs()
    }

    func retry(jobID: UUID) {
        guard let index = records.firstIndex(where: { $0.id == jobID }) else { return }
        let existing = records[index]
        guard existing.state == .failed || existing.state == .needsAttention || existing.state == .interrupted || existing.state == .cancelled else {
            return
        }
        records[index].state = .queued
        records[index].errorMessage = nil
        records[index].needsAttentionMessage = nil
        records[index].pauseReason = nil
        records[index].finishedAt = nil
        records[index].isBackgroundComputeFallbackActive = false
        persistAndRefresh()
        scheduleNextJobs()
    }

    func resumeAllInterrupted() {
        var resumedAny = false
        for index in records.indices where records[index].state == .interrupted {
            records[index].state = .queued
            records[index].errorMessage = nil
            records[index].pauseReason = nil
            records[index].finishedAt = nil
            resumedAny = true
        }
        if resumedAny {
            persistAndRefresh()
            scheduleNextJobs()
        }
    }

    func dismissInterrupted(jobID: UUID) {
        guard let index = records.firstIndex(where: { $0.id == jobID }),
              records[index].state == .interrupted else { return }
        records[index].state = .cancelled
        records[index].finishedAt = Date()
        persistAndRefresh()
    }

    func clearRecent() {
        records.removeAll { $0.state == .finished || $0.state == .cancelled }
        persistAndRefresh()
    }

    func removeRecord(jobID: UUID) {
        if let record = record(for: jobID), record.state.isActive {
            cancel(jobID: jobID)
        }
        records.removeAll { $0.id == jobID }
        executors.removeValue(forKey: jobID)
        persistAndRefresh()
    }

    // MARK: - Scheduling Loop

    private func scheduleNextJobs() {
        let runnableIDs = JobSchedulerPolicy.nextRunnableJobIDs(
            records: records,
            concurrencyMode: concurrencyMode
        )
        for jobID in runnableIDs {
            startJob(jobID)
        }
    }

    private func startJob(_ jobID: UUID) {
        guard runningTasks[jobID] == nil,
              let index = records.firstIndex(where: { $0.id == jobID }),
              records[index].state == .queued else { return }

        let recordSnapshot = records[index]
        let executor: BackgroundJobExecutor
        if let registered = executors[jobID] {
            executor = registered
        } else if let resumer = payloadResumers[recordSnapshot.kind] {
            executor = { context in
                await resumer(recordSnapshot, context)
            }
        } else {
            records[index].state = .failed
            records[index].errorMessage = "This job could not be resumed because its session state is no longer available."
            records[index].finishedAt = Date()
            persistAndRefresh()
            scheduleNextJobs()
            return
        }

        records[index].state = .running
        records[index].startedAt = records[index].startedAt ?? Date()
        records[index].pauseReason = nil
        persistAndRefresh()

        let task = Task { [weak self] in
            guard let self else { return }
            let useBackgroundBridge = FeatureFlags.shared.backgroundJobsEnabled
            let outcomeBox = OutcomeBox()

            if useBackgroundBridge {
                let result = await self.taskRunner.runContinuedTask(
                    jobID: jobID,
                    title: recordSnapshot.title,
                    subtitle: recordSnapshot.subtitle
                ) { [weak self] handle in
                    guard let self else { return false }
                    await MainActor.run {
                        self.handles[jobID] = handle
                    }
                    let ctx = await MainActor.run {
                        self.makeExecutionContext(jobID: jobID, handle: handle)
                    }
                    let outcome = await executor(ctx)
                    await outcomeBox.set(outcome)
                    switch outcome {
                    case .finished:
                        return true
                    case .needsAttention, .failed, .cancelled, .interrupted:
                        return false
                    }
                }
                let captured = await outcomeBox.get()
                await self.completeJob(
                    jobID: jobID,
                    outcome: result.expired ? .interrupted : (captured ?? (result.succeeded ? .finished() : .failed("Background task did not complete.")))
                )
            } else {
                let handle = BackgroundTaskHandle()
                self.handles[jobID] = handle
                let ctx = self.makeExecutionContext(jobID: jobID, handle: handle)
                let outcome = await executor(ctx)
                await self.completeJob(jobID: jobID, outcome: outcome)
            }
        }

        runningTasks[jobID] = task
    }

    private func makeExecutionContext(jobID: UUID, handle: BackgroundTaskHandle) -> JobExecutionContext {
        JobExecutionContext(
            jobID: jobID,
            taskHandle: handle,
            waitIfPaused: { [weak self] overrideNetwork in
                guard let self else { return }
                try await self.waitIfPaused(for: jobID, requiresNetworkOverride: overrideNetwork)
            },
            updateProgress: { [weak self] fraction, completed, total, subtitle, cpuFallback, checkpoint in
                await MainActor.run {
                    self?.updateProgress(
                        jobID: jobID,
                        fraction: fraction,
                        completedItems: completed,
                        totalItems: total,
                        subtitle: subtitle,
                        cpuFallbackActive: cpuFallback,
                        checkpointData: checkpoint
                    )
                }
            },
            loadCheckpointData: { [weak self] in
                await MainActor.run {
                    self?.record(for: jobID)?.checkpointData
                }
            },
            currentGuardRails: { [weak self] in
                await MainActor.run {
                    self?.guardRails ?? JobGuardRailSettings()
                }
            }
        )
    }

    private func completeJob(jobID: UUID, outcome: BackgroundJobOutcome) {
        runningTasks.removeValue(forKey: jobID)
        handles.removeValue(forKey: jobID)
        executors.removeValue(forKey: jobID)

        if let index = records.firstIndex(where: { $0.id == jobID }) {
            let finalOutcome: BackgroundJobOutcome
            if records[index].state == .cancelled {
                finalOutcome = .cancelled
            } else {
                finalOutcome = outcome
            }

            records[index].pauseReason = nil
            records[index].isBackgroundComputeFallbackActive = false

            switch finalOutcome {
            case .finished(let subtitle):
                records[index].state = .finished
                records[index].progress = 1.0
                if let subtitle {
                    records[index].subtitle = subtitle
                }
                records[index].finishedAt = Date()
            case .needsAttention(let message):
                records[index].state = .needsAttention
                records[index].needsAttentionMessage = message
                records[index].finishedAt = Date()
            case .failed(let message):
                records[index].state = .failed
                records[index].errorMessage = message
                records[index].finishedAt = Date()
            case .cancelled:
                records[index].state = .cancelled
                records[index].finishedAt = Date()
            case .interrupted:
                records[index].state = .interrupted
                records[index].subtitle = "Interrupted — tap Resume to continue"
            }

            if notifyOnCompletion {
                JobNotificationManager.shared.notifyJobCompleted(records[index], settings: guardRails)
            }
            persistAndRefresh()
        }

        scheduleNextJobs()
    }

    private func persistAndRefresh() {
        store.save(records)
        refreshLiveActivity()
    }

    private func refreshLiveActivity() {
        let lastHistory = TransferHistoryStore.shared.entries.first
        let summary = lastHistory.map { "\($0.kind.title): \($0.filesTransferred) files" }
        JobLiveActivityController.shared.sync(
            records: records,
            settings: guardRails,
            lastBackupSummary: summary,
            lastBackupAt: lastHistory?.finishedAt,
            lastSyncAt: nil
        )
    }
}

private actor OutcomeBox {
    private var value: BackgroundJobOutcome?
    func set(_ outcome: BackgroundJobOutcome) { value = outcome }
    func get() -> BackgroundJobOutcome? { value }
}
