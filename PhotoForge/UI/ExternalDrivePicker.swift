import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ExternalDrivePicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> PresentationHostController {
        let host = PresentationHostController()
        context.coordinator.host = host
        host.onDidAppear = { [weak coordinator = context.coordinator] in
            coordinator?.presentPickerIfNeeded()
        }
        AppDiagnostics.record("external_picker.presentation_host_created")
        return host
    }

    func updateUIViewController(_ host: PresentationHostController, context: Context) {
        context.coordinator.update(parent: self, host: host)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class PresentationHostController: UIViewController {
        var onDidAppear: (() -> Void)?

        override func loadView() {
            let hostView = UIView()
            hostView.backgroundColor = .clear
            hostView.isUserInteractionEnabled = false
            view = hostView
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onDidAppear?()
        }
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var parent: ExternalDrivePicker
        weak var host: PresentationHostController?
        private var isPickerPresented = false
        private var isFinishingPicker = false

        init(_ parent: ExternalDrivePicker) {
            self.parent = parent
        }

        func update(parent: ExternalDrivePicker, host: PresentationHostController) {
            self.parent = parent
            self.host = host
            presentPickerIfNeeded()
        }

        func presentPickerIfNeeded() {
            guard parent.isPresented,
                  !isPickerPresented,
                  !isFinishingPicker,
                  let host,
                  host.viewIfLoaded?.window != nil,
                  host.presentedViewController == nil else { return }

            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.allowsMultipleSelection = false
            picker.delegate = self
            isPickerPresented = true
            AppDiagnostics.record("external_picker.modal_presentation_requested")
            host.present(picker, animated: true) {
                AppDiagnostics.record("external_picker.modal_presentation_completed")
            }
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            AppDiagnostics.record("external_picker.delegate_selection_received url_count=\(urls.count)")
            guard let url = urls.first else {
                AppDiagnostics.record("external_picker.delegate_selection_empty")
                finishPicker(controller) { [weak self] in
                    self?.parent.onCancel()
                }
                return
            }

            finishPicker(controller) { [weak self] in
                self?.parent.onPick(url)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            AppDiagnostics.record("external_picker.delegate_cancelled")
            finishPicker(controller) { [weak self] in
                self?.parent.onCancel()
            }
        }

        private func finishPicker(_ controller: UIDocumentPickerViewController,
                                  completion: @escaping () -> Void) {
            guard !isFinishingPicker else { return }
            isFinishingPicker = true
            parent.isPresented = false
            controller.dismiss(animated: true) { [weak self] in
                self?.isPickerPresented = false
                self?.isFinishingPicker = false
                AppDiagnostics.record("external_picker.modal_dismissal_completed")
                completion()
            }
        }
    }
}
