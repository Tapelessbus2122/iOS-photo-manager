import SwiftUI

struct AppSettingsView: View {
    @State private var showingClearConfirmation = false
    @State private var resultMessage: String?

    var body: some View {
        List {
            Section("Storage") {
                Button(role: .destructive) {
                    showingClearConfirmation = true
                } label: {
                    Label("Clear App Cache", systemImage: "trash")
                }

                Text("Clears cached thumbnails, loaded denoising models, external-drive indexes, and network responses. Imported photos, exports, events, sessions, server profiles, and credentials are kept.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("App Settings")
        .confirmationDialog("Clear app cache?", isPresented: $showingClearConfirmation) {
            Button("Clear Cache", role: .destructive, action: clearCache)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cached data will be rebuilt as needed. Your photos and app data will not be deleted.")
        }
        .alert("App Cache", isPresented: Binding(
            get: { resultMessage != nil },
            set: { if !$0 { resultMessage = nil } }
        )) {
            Button("OK", role: .cancel) { resultMessage = nil }
        } message: {
            Text(resultMessage ?? "")
        }
    }

    private func clearCache() {
        Thumbnails.clearCache()
        ModelCache.shared.clear()
        URLCache.shared.removeAllCachedResponses()

        do {
            try ExternalDriveIndex.shared.clearCachedIndexes()
            resultMessage = "The app cache was cleared. External-drive indexes will be rebuilt when needed."
        } catch {
            resultMessage = "Some cached data could not be removed: \(error.localizedDescription)"
        }
    }
}
