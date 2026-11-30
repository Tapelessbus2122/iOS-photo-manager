import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Lets the user grant access to an external drive (or a folder on it). The
/// folder is handed back as an in-place URL so the caller can create a
/// security-scoped bookmark for persistent access.
struct DrivePicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // `asCopy` must remain the default (true). Passing `asCopy: false` for a
        // `.folder` picker prevents `didPickDocumentsAt` from firing on some iOS
        // versions, so tapping "Open" does nothing. Directories are still handed
        // back as in-place, security-scoped URLs regardless of this flag.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        AppDiagnostics.record("external_picker.controller_created type=folder")
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DrivePicker
        init(_ parent: DrivePicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            AppDiagnostics.record("external_picker.delegate_selection_received url_count=\(urls.count)")
            if let url = urls.first {
                parent.onPick(url)
            } else {
                parent.onCancel()
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            AppDiagnostics.record("external_picker.delegate_cancelled")
            parent.onCancel()
        }
    }
}
