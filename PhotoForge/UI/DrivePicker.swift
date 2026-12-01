import UIKit
import UniformTypeIdentifiers

/// Presents the system folder picker so the user can grant PhotoForge access to
/// an external drive, or a folder on it, in place.
///
/// The picker is presented straight from the top-most UIKit view controller, as
/// in Apple's "Providing access to directories" sample, rather than inside a
/// SwiftUI sheet or a separate window. The picker dismisses itself after "Open"
/// and the selection is handed back once that dismissal has finished, so any
/// alert that follows is not presented over a picker that is still leaving.
@MainActor
final class DrivePicker: NSObject, UIDocumentPickerDelegate {
    enum Outcome {
        /// The security-scoped URL of the chosen folder.
        case picked(URL)
        /// iOS reported a selection but handed over no URL, which is how a
        /// refused in-place access grant shows up.
        case emptySelection
        /// The picker closed without a selection: the user tapped Cancel, or
        /// iOS refused the in-place grant after "Open" and reported a cancel.
        case cancelled
    }

    /// Keeps the delegate alive while its picker is on screen; the picker only
    /// holds its delegate weakly.
    private static var active: DrivePicker?

    private let onFinish: @MainActor (Outcome) -> Void
    private weak var picker: UIDocumentPickerViewController?
    private var didFinish = false

    private init(onFinish: @escaping @MainActor (Outcome) -> Void) {
        self.onFinish = onFinish
    }

    /// Presents the folder picker. Returns false when there is no view
    /// controller to present from.
    @discardableResult
    static func present(onFinish: @escaping @MainActor (Outcome) -> Void) -> Bool {
        if let active {
            if active.picker?.viewIfLoaded?.window != nil {
                record("already_presented")
                return true
            }
            // The previous picker went away without a delegate callback.
            record("stale_session_discarded")
            self.active = nil
        }

        guard let presenter = topViewController() else {
            record("presenter_unavailable")
            return false
        }

        let session = DrivePicker(onFinish: onFinish)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.delegate = session
        session.picker = picker
        active = session

        record("picker_presenting \(SigningIdentity.diagnosticsLabel)")
        presenter.present(picker, animated: true) {
            Self.record("picker_presented")
        }
        return true
    }

    // MARK: UIDocumentPickerDelegate

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Self.record("delegate_selection_received url_count=\(urls.count)")
        if let url = urls.first {
            finish(controller, outcome: .picked(url))
        } else {
            finish(controller, outcome: .emptySelection)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Self.record("delegate_cancelled")
        finish(controller, outcome: .cancelled)
    }

    // MARK: Private

    private func finish(_ controller: UIDocumentPickerViewController, outcome: Outcome) {
        guard !didFinish else { return }
        didFinish = true
        if Self.active === self { Self.active = nil }

        // The picker normally dismisses itself before calling its delegate.
        // Only dismiss it here when it is still fully on screen: calling
        // dismiss on a picker that has already gone would dismiss whatever
        // presented it instead.
        if controller.presentingViewController != nil, !controller.isBeingDismissed {
            Self.record("dismissal_requested")
            controller.dismiss(animated: true) { self.deliver(outcome) }
        } else if let coordinator = controller.transitionCoordinator,
                  coordinator.animate(alongsideTransition: nil, completion: { _ in self.deliver(outcome) }) {
            // Delivered when the picker's own dismissal finishes.
        } else {
            deliver(outcome)
        }
    }

    private func deliver(_ outcome: Outcome) {
        onFinish(outcome)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.keyWindow ?? scene?.windows.first else { return nil }

        var top = window.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private static func record(_ event: String) {
        AppDiagnostics.record("external_picker \(event)")
    }
}
