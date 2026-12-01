import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Grants access to an external drive or a folder on it. The document picker is
/// presented modally from a transparent host controller and returns an in-place,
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
        private weak var picker: UIDocumentPickerViewController?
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
            guard let host, host.viewIfLoaded?.window != nil else {
                AppDiagnostics.record("external_picker.host_not_ready")
                return
            }
            didPresent = true

            // Apple's directory-grant API uses public.folder in open mode.
            // Volume and mount-point types are not directory-grant document types.
            let picker = UIDocumentPickerViewController(
                documentTypes: [UTType.folder.identifier],
                in: .open
            )
            picker.allowsMultipleSelection = false
            picker.delegate = self
            picker.modalPresentationStyle = .fullScreen
            picker.presentationController?.delegate = self
            self.picker = picker

            AppDiagnostics.record("external_picker.controller_created mode=open type=public.folder")
            AppDiagnostics.record("external_picker.picker_presenting")
            host.present(picker, animated: true) { [weak self] in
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

            // Do not rely on UIKit to remove a picker nested in a SwiftUI sheet.
            // Dismiss it explicitly before changing the sheet's presentation state.
            record("dismissal_requested has_selection=\(url != nil)")
            controller.dismiss(animated: true)

            guard let url else {
                parent.onCancel()
                return
            }
            record("delegate_selection name=\(url.lastPathComponent) is_file_url=\(url.isFileURL)")
            parent.onPick(url)
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            record("presentation_controller_did_dismiss")
            guard !didFinish else { return }
            didFinish = true
            parent.onCancel()
        }

        private func record(_ event: String) {
            AppDiagnostics.record("external_picker \(event)")
        }
    }
}
