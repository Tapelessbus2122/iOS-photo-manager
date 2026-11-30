import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ExternalDrivePicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        AppDiagnostics.record("external_picker.controller_created")
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: ExternalDrivePicker

        init(_ parent: ExternalDrivePicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            AppDiagnostics.record("external_picker.delegate_selection_received url_count=\(urls.count)")
            guard let url = urls.first else {
                AppDiagnostics.record("external_picker.delegate_selection_empty")
                parent.onCancel()
                return
            }
            parent.onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            AppDiagnostics.record("external_picker.delegate_cancelled")
            parent.onCancel()
        }
    }
}
