import Foundation
import UIKit

/// Thread-safe runtime state read synchronously from worker threads (Core ML tiling,
/// Core Image export) so CPU-only background fallbacks kick in immediately when
/// iOS revokes Neural Engine / Metal access in the background.
final class AppRuntimeState: @unchecked Sendable {
    static let shared = AppRuntimeState()

    private let lock = NSLock()
    private let pauseCondition = NSCondition()
    private var _isBackgrounded = false
    private var _shouldPauseCPUHeavyWork = false

    var isBackgrounded: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isBackgrounded
        }
        set {
            pauseCondition.lock()
            lock.lock()
            _isBackgrounded = newValue
            lock.unlock()
            pauseCondition.broadcast()
            pauseCondition.unlock()
        }
    }

    var shouldPauseCPUHeavyWork: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _shouldPauseCPUHeavyWork
        }
        set {
            pauseCondition.lock()
            lock.lock()
            _shouldPauseCPUHeavyWork = newValue
            lock.unlock()
            pauseCondition.broadcast()
            pauseCondition.unlock()
        }
    }

    func signalPauseStateChanged() {
        pauseCondition.lock()
        pauseCondition.broadcast()
        pauseCondition.unlock()
    }

    /// Blocks a worker thread cleanly while `pauseGate()` returns true, waking immediately
    /// when `shouldPauseCPUHeavyWork` or `isBackgrounded` changes (with a coarse fallback
    /// timeout for external caller gates).
    func waitWhilePaused(pauseGate: (() -> Bool)?, isCancelled: () -> Bool) -> Bool {
        guard let pauseGate else { return !isCancelled() }
        while pauseGate() {
            if isCancelled() { return false }
            pauseCondition.lock()
            if pauseGate() && !isCancelled() {
                pauseCondition.wait(until: Date().addingTimeInterval(5.0))
            }
            pauseCondition.unlock()
        }
        return !isCancelled()
    }

    func updateFromApplicationState() {
        if Thread.isMainThread {
            isBackgrounded = UIApplication.shared.applicationState == .background
        }
    }
}

/// Thread-safe progress callback throttle to avoid spawning thousands of
/// `@MainActor` tasks per file transfer or tile-denoise pass.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private let minInterval: TimeInterval
    private let minDelta: Double
    private var lastEmitTime: CFAbsoluteTime = 0
    private var lastValue: Double = -1

    init(minInterval: TimeInterval = 0.15, minDelta: Double = 0.015) {
        self.minInterval = minInterval
        self.minDelta = minDelta
    }

    func shouldEmit(_ value: Double, forceEndpoints: Bool = true) -> Bool {
        let clamped = min(max(value, 0), 1)
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if forceEndpoints && (clamped <= 0.001 || clamped >= 0.999) {
            if abs(clamped - lastValue) < 0.0001 && lastEmitTime > 0 {
                return false
            }
            lastEmitTime = now
            lastValue = clamped
            return true
        }
        let elapsed = now - lastEmitTime
        let floorInterval = min(0.05, minInterval)
        if lastEmitTime == 0 || elapsed >= minInterval || (elapsed >= floorInterval && abs(clamped - lastValue) >= minDelta) {
            lastEmitTime = now
            lastValue = clamped
            return true
        }
        return false
    }

    func reset() {
        lock.lock()
        lastEmitTime = 0
        lastValue = -1
        lock.unlock()
    }
}

