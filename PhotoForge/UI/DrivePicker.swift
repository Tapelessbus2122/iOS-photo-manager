import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Grants access to an external drive or a folder on it. The document picker is
/// isolated from the SwiftUI sheet hierarchy and returns an in-place,
/// security-scoped URL for the selected directory.
struct DrivePicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> PickerHostController {
        let host = PickerHostController()
        host.onViewDidAppear = { [weak coordinator = context.coordinator] in
            coordinator?.presentPickerIfNeeded()
        }
        AppDiagnostics.record("external_picker.presentation_host_created")
        return host
    }

    func updateUIViewController(_ host: PickerHostController, context: Context) {
        context.coordinator.update(host: host, parent: self)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class PickerHostController: UIViewController {
        var onViewDidAppear: (() -> Void)?

        override func loadView() {
            let background = UIView()
            background.backgroundColor = .clear
            background.isUserInteractionEnabled = false
            view = background
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onViewDidAppear?()
        }
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        private var parent: DrivePicker
        private weak var host: PickerHostController?
        private weak var previousKeyWindow: UIWindow?
        private var pickerWindow: UIWindow?
        private var picker: UIDocumentPickerViewController?
        private var didPresent = false
        private var didFinish = false

        init(_ parent: DrivePicker) {
            self.parent = parent
        }

        func update(host: PickerHostController, parent: DrivePicker) {
            self.host = host
            self.parent = parent
        }

        func presentPickerIfNeeded() {
            guard !didPresent, !didFinish else { return }
            guard let host,
                  let hostWindow = host.viewIfLoaded?.window,
                  let windowScene = hostWindow.windowScene else {
                AppDiagnostics.record("external_picker.host_not_ready")
                return
            }
            didPresent = true

            let picker = UIDocumentPickerViewController(
                forOpeningContentTypes: [.folder],
                asCopy: false
            )
            picker.allowsMultipleSelection = false
            picker.delegate = self
            picker.modalPresentationStyle = .fullScreen
            picker.presentationController?.delegate = self

            let pickerHost = UIViewController()
            pickerHost.view.backgroundColor = .clear
            let window = UIWindow(windowScene: windowScene)
            window.frame = windowScene.coordinateSpace.bounds
            window.backgroundColor = .clear
            window.rootViewController = pickerHost
            window.windowLevel = .alert

            previousKeyWindow = hostWindow
            pickerWindow = window
            self.picker = picker

            AppDiagnostics.record("external_picker.controller_created mode=open type=public.folder dedicated_window=true")
            AppDiagnostics.record("external_picker.picker_presenting")
            window.makeKeyAndVisible()
            pickerHost.present(picker, animated: false) { [weak self] in
                picker.presentationController?.delegate = self
                self?.record("picker_presented")
            }
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            record("delegate_selection_received url_count=\(urls.count)")
            if urls.isEmpty { record("delegate_selection_empty") }
            finish(controller, url: urls.first)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentAt url: URL) {
            record("legacy_delegate_selection_received")
            finish(controller, url: url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            record("delegate_cancelled")
            finish(controller, url: nil)
        }

        private func finish(_ controller: UIDocumentPickerViewController, url: URL?) {
            guard !didFinish else { return }
            didFinish = true

            record("dismissal_requested has_selection=\(url != nil)")
            controller.dismiss(animated: false)
            tearDownPickerWindow()

            guard let url else {
                parent.onCancel()
                return
            }
            record("delegate_selection_url url=\(url.absoluteString)")
            parent.onPick(url)
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            record("presentation_controller_did_dismiss")
            guard !didFinish else { return }
            didFinish = true
            tearDownPickerWindow()
            parent.onCancel()
        }

        private func tearDownPickerWindow() {
            pickerWindow?.isHidden = true
            pickerWindow = nil
            picker = nil
            previousKeyWindow?.makeKey()
            previousKeyWindow = nil
        }

        private func record(_ event: String) {
            AppDiagnostics.record("external_picker \(event)")
        }
    }
}
