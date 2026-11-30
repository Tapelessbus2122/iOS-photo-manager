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
            coordinator?.recordHostEvent("host_view_did_appear")
            coordinator?.presentPickerIfNeeded()
        }
        host.onWillAppear = { [weak coordinator = context.coordinator] in
            coordinator?.recordHostEvent("host_view_will_appear")
        }
        host.onWillDisappear = { [weak coordinator = context.coordinator] in
            coordinator?.recordHostEvent("host_view_will_disappear")
        }
        host.onDidDisappear = { [weak coordinator = context.coordinator] in
            coordinator?.recordHostEvent("host_view_did_disappear")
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
        var onWillAppear: (() -> Void)?
        var onDidAppear: (() -> Void)?
        var onWillDisappear: (() -> Void)?
        var onDidDisappear: (() -> Void)?

        override func loadView() {
            let hostView = UIView()
            hostView.backgroundColor = .clear
            hostView.isUserInteractionEnabled = false
            view = hostView
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            onWillAppear?()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onDidAppear?()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            onWillDisappear?()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            onDidDisappear?()
        }
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        private var parent: ExternalDrivePicker
        weak var host: PresentationHostController?
        private weak var picker: UIDocumentPickerViewController?
        private var isPickerPresented = false
        private var isFinishingPicker = false
        private var wantsPickerPresented = false
        private var attemptID: String?
        private var lastPresentationBlock: String?

        init(_ parent: ExternalDrivePicker) {
            self.parent = parent
        }

        func update(parent: ExternalDrivePicker, host: PresentationHostController) {
            self.parent = parent
            self.host = host
            if parent.isPresented != wantsPickerPresented {
                wantsPickerPresented = parent.isPresented
                if parent.isPresented {
                    attemptID = UUID().uuidString
                    lastPresentationBlock = nil
                    record("swiftui_binding_changed is_presented=true")
                } else {
                    record("swiftui_binding_changed is_presented=false")
                }
            }
            presentPickerIfNeeded()
        }

        func recordHostEvent(_ event: String) {
            let windowAttached = host?.viewIfLoaded?.window != nil
            let presentedType = host?.presentedViewController.map { String(describing: type(of: $0)) } ?? "none"
            record("\(event) window_attached=\(windowAttached) presented_controller=\(presentedType)")
        }

        func presentPickerIfNeeded() {
            guard parent.isPresented else { return }
            guard !isPickerPresented, !isFinishingPicker else {
                recordPresentationBlock("picker_already_active")
                return
            }
            guard let host else {
                recordPresentationBlock("host_unavailable")
                return
            }
            guard host.viewIfLoaded?.window != nil else {
                recordPresentationBlock("host_not_attached_to_window")
                return
            }
            guard host.presentedViewController == nil else {
                let presentedType = host.presentedViewController.map { String(describing: type(of: $0)) } ?? "none"
                recordPresentationBlock("host_already_presenting_\(presentedType)")
                return
            }

            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.allowsMultipleSelection = false
            picker.delegate = self
            picker.presentationController?.delegate = self
            self.picker = picker
            isPickerPresented = true
            record("modal_presentation_requested type=\(UTType.folder.identifier) as_copy=false allows_multiple=false host_window_attached=true")
            host.present(picker, animated: true) {
                picker.presentationController?.delegate = self
                self.record("modal_presentation_completed picker_presented=\(picker.presentingViewController != nil) host_presented_controller=\(host.presentedViewController.map { String(describing: type(of: $0)) } ?? "none")")
            }
            schedulePresentationChecks(for: picker)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let selectionDetails = urls.first.map(selectionSummary(for:)) ?? "none"
            record("delegate_selection_received url_count=\(urls.count) selection=\(selectionDetails)")
            guard let url = urls.first else {
                record("delegate_selection_empty")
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
            record("delegate_cancelled")
            finishPicker(controller) { [weak self] in
                self?.parent.onCancel()
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            record("presentation_controller_did_dismiss picker_presented=\(picker?.presentingViewController != nil)")
        }

        private func finishPicker(_ controller: UIDocumentPickerViewController,
                                  completion: @escaping () -> Void) {
            guard !isFinishingPicker else {
                record("finish_ignored_already_finishing")
                return
            }
            isFinishingPicker = true
            parent.isPresented = false
            record("modal_dismissal_requested")
            controller.dismiss(animated: true) { [weak self] in
                self?.isPickerPresented = false
                self?.isFinishingPicker = false
                self?.picker = nil
                self?.record("modal_dismissal_completed")
                completion()
            }
        }

        private func schedulePresentationChecks(for picker: UIDocumentPickerViewController) {
            for delay in [3, 10, 30] {
                DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay)) { [weak self, weak picker] in
                    guard let self,
                          let picker,
                          !self.isFinishingPicker,
                          self.picker === picker else { return }
                    let pickerPresented = picker.presentingViewController != nil
                    let hostAttached = self.host?.viewIfLoaded?.window != nil
                    let topController = self.host?.presentedViewController
                        .map { String(describing: type(of: $0)) } ?? "none"
                    self.record("modal_status_after_\(delay)s picker_presented=\(pickerPresented) host_window_attached=\(hostAttached) host_presented_controller=\(topController)")
                }
            }
        }

        private func selectionSummary(for url: URL) -> String {
            "scheme=\(url.scheme ?? "none"),is_file_url=\(url.isFileURL),has_directory_path=\(url.hasDirectoryPath)"
        }

        private func recordPresentationBlock(_ reason: String) {
            guard lastPresentationBlock != reason else { return }
            lastPresentationBlock = reason
            record("presentation_deferred reason=\(reason)")
        }

        private func record(_ event: String) {
            let attempt = attemptID ?? "unassigned"
            AppDiagnostics.record("external_picker attempt_id=\(attempt) \(event)")
        }
    }
}
