import Foundation
import UIKit

/// Thread-safe runtime state read synchronously from worker threads (Core ML tiling,
/// Core Image export) so CPU-only background fallbacks kick in immediately when
/// iOS revokes Neural Engine / Metal access in the background.
final class AppRuntimeState: @unchecked Sendable {
    static let shared = AppRuntimeState()

    private let lock = NSLock()
    private var _isBackgrounded = false

    var isBackgrounded: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isBackgrounded
        }
        set {
            lock.lock()
            _isBackgrounded = newValue
            lock.unlock()
        }
    }

    func updateFromApplicationState() {
        if Thread.isMainThread {
            isBackgrounded = UIApplication.shared.applicationState == .background
        }
    }
}
