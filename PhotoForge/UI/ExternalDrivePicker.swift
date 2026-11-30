import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ExternalDrivePicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        context.coordinator.recordControllerCreated()
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {
        context.coordinator.update(parent: self)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var parent: ExternalDrivePicker
        private let attemptID = UUID().uuidString
        private var didFinish = false

        init(_ parent: ExternalDrivePicker) {
            self.parent = parent
        }

        func update(parent: ExternalDrivePicker) {
            self.parent = parent
        }

        func recordControllerCreated() {
            record("controller_created type=\(UTType.folder.identifier)")
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let summary = urls.first.map {
                "scheme=\($0.scheme ?? "none"),is_file_url=\($0.isFileURL),has_directory_path=\($0.hasDirectoryPath)"
            } ?? "none"
            record("delegate_selection_received url_count=\(urls.count) selection=\(summary)")

            guard let url = urls.first else {
                finish(cancelled: true)
                return
            }

            finish(cancelled: false, selectedURL: url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            record("delegate_cancelled")
            finish(cancelled: true)
        }

        private func finish(cancelled: Bool, selectedURL: URL? = nil) {
            guard !didFinish else { return }
            didFinish = true
            if let selectedURL {
                parent.onPick(selectedURL)
            }
            if cancelled {
                parent.onCancel()
            }
            parent.isPresented = false
        }

        private func record(_ event: String) {
            AppDiagnostics.record("external_picker attempt_id=\(attemptID) \(event)")
        }
    }
}
