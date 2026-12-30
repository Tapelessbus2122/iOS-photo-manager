import BackgroundTasks
import Foundation
import UIKit

final class BackgroundTaskHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var _isExpired = false
    private var _isCancelled = false
    private var _expireHandlers: [@Sendable () -> Void] = []
    private let onProgressUpdate: @Sendable (Double, String) -> Void

    init(onProgressUpdate: @escaping @Sendable (Double, String) -> Void = { _, _ in }) {
        self.onProgressUpdate = onProgressUpdate
    }

    var isExpired: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isExpired
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isCancelled || _isExpired
    }

    func onExpire(_ handler: @escaping @Sendable () -> Void) {
        var shouldInvokeImmediately = false
        lock.lock()
        if _isExpired || _isCancelled {
            shouldInvokeImmediately = true
        } else {
            _expireHandlers.append(handler)
        }
        lock.unlock()
        if shouldInvokeImmediately {
            handler()
        }
    }

    func markExpired() {
        lock.lock()
        let shouldNotify = !_isExpired
        _isExpired = true
        let handlers = _expireHandlers
        lock.unlock()
        if shouldNotify {
            for handler in handlers { handler() }
        }
    }

    func markCancelled() {
        lock.lock()
        let shouldNotify = !_isCancelled
        _isCancelled = true
        let handlers = _expireHandlers
        lock.unlock()
        if shouldNotify {
            for handler in handlers { handler() }
        }
    }

    func reportProgress(fraction: Double, subtitle: String) {
        let clamped = min(max(fraction, 0), 1)
        onProgressUpdate(clamped, subtitle)
    }
}

protocol BackgroundTaskRunning: Sendable {
    func runContinuedTask(
        jobID: UUID,
        title: String,
        subtitle: String,
        work: @escaping @Sendable (BackgroundTaskHandle) async -> Bool
    ) async -> (succeeded: Bool, expired: Bool)
}

final class SystemBackgroundTaskBridge: BackgroundTaskRunning, @unchecked Sendable {
    static let shared = SystemBackgroundTaskBridge()

    private let registryLock = NSLock()
    private var registeredIdentifiers = Set<String>()
    private let taskQueue = DispatchQueue(label: "com.tapelessbus.photoforge.bgjob", qos: .userInitiated)

    func runContinuedTask(
        jobID: UUID,
        title: String,
        subtitle: String,
        work: @escaping @Sendable (BackgroundTaskHandle) async -> Bool
    ) async -> (succeeded: Bool, expired: Bool) {
        let identifier = Self.taskIdentifier(for: jobID, attemptID: UUID())

        if !Self.canUseBGContinuedTask(for: identifier) {
            return await runWithFallbackBackgroundGrace(title: title, work: work)
        }

        let alreadyRegistered: Bool = {
            registryLock.lock()
            defer { registryLock.unlock() }
            if registeredIdentifiers.contains(identifier) {
                return true
            }
            registeredIdentifiers.insert(identifier)
            return false
        }()

        if alreadyRegistered {
            return await runWithFallbackBackgroundGrace(title: title, work: work)
        }

        let outcomeGate = BGOutcomeGate()

        final class WorkBox: @unchecked Sendable {
            private let lock = NSLock()
            private var work: (@Sendable (BackgroundTaskHandle) async -> Bool)?
            private var handle: BackgroundTaskHandle?

            init(_ work: @escaping @Sendable (BackgroundTaskHandle) async -> Bool) {
                self.work = work
            }

            func setHandle(_ handle: BackgroundTaskHandle) {
                lock.lock()
                self.handle = handle
                lock.unlock()
            }

            func takeWork() -> (@Sendable (BackgroundTaskHandle) async -> Bool)? {
                lock.lock()
                defer { lock.unlock() }
                let fn = work
                work = nil
                return fn
            }

            func cancelHandle() {
                lock.lock()
                let h = handle
                handle = nil
                work = nil
                lock.unlock()
                h?.markCancelled()
            }

            func clear() {
                lock.lock()
                work = nil
                handle = nil
                lock.unlock()
            }
        }
        let workBox = WorkBox(work)

        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: taskQueue) { task in
            guard let continuedTask = task as? BGContinuedProcessingTask else {
                workBox.clear()
                task.setTaskCompleted(success: false)
                outcomeGate.finish((false, false))
                return
            }

            let completionOnce = BGOnceFlag()

            continuedTask.progress.totalUnitCount = 1000
            continuedTask.progress.completedUnitCount = 0

            final class BGReportThrottle: @unchecked Sendable {
                private let lock = NSLock()
                private var lastReportTime: CFAbsoluteTime = 0
                private var lastUnits: Int64 = -1
                private var lastSubtitle: String

                init(subtitle: String) {
                    self.lastSubtitle = subtitle
                }

                func shouldEmit(units: Int64, subtitle: String, now: CFAbsoluteTime) -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    let isTerminal = (units >= 1000 && lastUnits < 1000)
                    let emit = isTerminal
                        || lastReportTime == 0
                        || ((now - lastReportTime) >= 0.75 && (units != lastUnits || subtitle != lastSubtitle))
                    if emit {
                        lastReportTime = now
                        lastUnits = units
                        lastSubtitle = subtitle
                    }
                    return emit
                }
            }
            let reportThrottle = BGReportThrottle(subtitle: subtitle)

            let handle = BackgroundTaskHandle { fraction, newSubtitle in
                let units = max(1, Int64((min(max(fraction, 0), 1) * 1000).rounded()))
                let resolvedSubtitle = newSubtitle.isEmpty ? "Running…" : newSubtitle
                let now = CFAbsoluteTimeGetCurrent()

                guard reportThrottle.shouldEmit(units: units, subtitle: resolvedSubtitle, now: now) else { return }
                continuedTask.progress.completedUnitCount = units
                continuedTask.updateTitle(title, subtitle: resolvedSubtitle)
            }
            workBox.setHandle(handle)

            continuedTask.expirationHandler = {
                handle.markExpired()
                workBox.clear()
                if completionOnce.tryMark() {
                    continuedTask.setTaskCompleted(success: false)
                }
                outcomeGate.finish((false, true))
            }

            Task.detached(priority: .utility) {
                let ok: Bool
                if let jobWork = workBox.takeWork() {
                    ok = await jobWork(handle)
                } else {
                    ok = false
                }
                let expired = handle.isExpired
                workBox.clear()
                if completionOnce.tryMark() {
                    continuedTask.setTaskCompleted(success: ok && !expired)
                }
                outcomeGate.finish((ok, expired))
            }
        }

        guard registered else {
            workBox.clear()
            return await runWithFallbackBackgroundGrace(title: title, work: work)
        }

        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: title,
            subtitle: subtitle.isEmpty ? "Running…" : subtitle
        )
        request.strategy = .queue
        request.requiredResources = []

        do {
            try await Task.detached(priority: .utility) {
                try BGTaskScheduler.shared.submit(request)
            }.value
        } catch {
            workBox.clear()
            AppDiagnostics.record("jobs.bgtask_submit_fallback reason=\(error.localizedDescription)")
            return await runWithFallbackBackgroundGrace(title: title, work: work)
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                outcomeGate.attach(continuation)
            }
        } onCancel: {
            workBox.cancelHandle()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            outcomeGate.finish((false, false))
        }
    }

    private func runWithFallbackBackgroundGrace(
        title: String,
        work: @escaping @Sendable (BackgroundTaskHandle) async -> Bool
    ) async -> (succeeded: Bool, expired: Bool) {
        let handle = BackgroundTaskHandle()
        let taskIDBox = BGTaskIDBox()
        await MainActor.run {
            let identifier = UIApplication.shared.beginBackgroundTask(withName: title) {
                handle.markExpired()
                let endedID = taskIDBox.take()
                if endedID != .invalid {
                    UIApplication.shared.endBackgroundTask(endedID)
                }
            }
            taskIDBox.set(identifier)
        }

        let succeeded = await withTaskCancellationHandler {
            await work(handle)
        } onCancel: {
            handle.markCancelled()
            Task { @MainActor in
                let endedID = taskIDBox.take()
                if endedID != .invalid {
                    UIApplication.shared.endBackgroundTask(endedID)
                }
            }
        }

        await MainActor.run {
            let endedID = taskIDBox.take()
            if endedID != .invalid {
                UIApplication.shared.endBackgroundTask(endedID)
            }
        }
        return (succeeded, handle.isExpired)
    }

    static func taskIdentifier(for jobID: UUID) -> String {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.tapelessbus.photoforge"
        return "\(bundleID).job.\(jobID.uuidString)"
    }

    static func taskIdentifier(for jobID: UUID, attemptID: UUID) -> String {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.tapelessbus.photoforge"
        return "\(bundleID).job.\(jobID.uuidString.prefix(8))-\(attemptID.uuidString.prefix(8))"
    }

    private static let cachedPermittedIdentifiers: [String] = {
        (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]) ?? []
    }()

    private static func canUseBGContinuedTask(for identifier: String) -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        for pattern in cachedPermittedIdentifiers {
            if pattern.hasSuffix("*") {
                let prefix = String(pattern.dropLast())
                if identifier.hasPrefix(prefix) { return true }
            } else if pattern == identifier {
                return true
            }
        }
        return false
        #endif
    }
}

private final class BGOnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var marked = false

    func tryMark() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !marked else { return false }
        marked = true
        return true
    }
}

private final class BGTaskIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var taskID: UIBackgroundTaskIdentifier = .invalid

    func set(_ newID: UIBackgroundTaskIdentifier) {
        lock.lock()
        taskID = newID
        lock.unlock()
    }

    func take() -> UIBackgroundTaskIdentifier {
        lock.lock()
        defer { lock.unlock() }
        let current = taskID
        taskID = .invalid
        return current
    }
}

private final class BGOutcomeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuationBox: CheckedContinuation<(Bool, Bool), Never>?
    private var pendingOutcome: (Bool, Bool)?
    private var hasFinished = false

    func finish(_ result: (Bool, Bool)) {
        lock.lock()
        guard !hasFinished else {
            lock.unlock()
            return
        }
        hasFinished = true
        if let continuation = continuationBox {
            continuationBox = nil
            lock.unlock()
            continuation.resume(returning: result)
        } else {
            pendingOutcome = result
            lock.unlock()
        }
    }

    func attach(_ continuation: CheckedContinuation<(Bool, Bool), Never>) {
        lock.lock()
        if let existing = pendingOutcome {
            pendingOutcome = nil
            lock.unlock()
            continuation.resume(returning: existing)
        } else if hasFinished {
            lock.unlock()
            continuation.resume(returning: (false, false))
        } else {
            continuationBox = continuation
            lock.unlock()
        }
    }
}
