import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// UIKit document picker that hands back private copies of the chosen files.
/// Every caller copies the files it imports anyway, and copy mode does not
/// depend on iOS granting PhotoForge in-place access: an in-place picker stays
/// stuck on screen after "Open" when that grant fails (see `SigningIdentity`),
/// the same symptom RAW imports hit with SwiftUI's fileImporter.
struct DocumentPicker: UIViewControllerRepresentable {
    let multiple: Bool
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        init(_ parent: DocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
