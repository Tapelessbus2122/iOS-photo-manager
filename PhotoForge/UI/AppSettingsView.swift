import SwiftUI
import PhotosUI
import UIKit

struct AppSettingsView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var selectedBackground: PhotosPickerItem?
    @State private var showingClearConfirmation = false
    @State private var showingClearExportsConfirmation = false
    @State private var alertTitle = "App Settings"
    @State private var alertMessage: String?

    var body: some View {
        List {
            Section("Theme") {
                Picker("Color theme", selection: $appearance.themePreset) {
                    ForEach(ThemePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }

                ColorPicker("Accent color", selection: accentColorBinding, supportsOpacity: false)
                if appearance.hasCustomAccent {
                    Button("Use theme accent") {
                        appearance.resetAccentColor()
                    }
                }
            }

            Section("Background") {
                PhotosPicker(
                    selection: $selectedBackground,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Label(
                        appearance.backgroundImageURL == nil ? "Choose Background Photo" : "Change Background Photo",
                        systemImage: "photo"
                    )
                }

                if let image = appearance.backgroundImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 130)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Photo visibility: \(Int(appearance.backgroundOpacity * 100))%")
                        Slider(value: $appearance.backgroundOpacity, in: 0.1...1)
                    }
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Background blur: \(Int(appearance.backgroundBlur))")
                        Slider(value: $appearance.backgroundBlur, in: 0...16, step: 1)
                    }
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)

                    Button("Remove Background Photo", role: .destructive, action: removeBackground)
                } else {
                    Text("Choose a photo to personalize the background across the app.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            Section("Storage") {
                Button(role: .destructive) {
                    showingClearConfirmation = true
                } label: {
                    Label("Clear App Cache", systemImage: "trash")
                }

                Text("Clears cached thumbnails, loaded denoising models, external-drive indexes, and network responses. Imported photos, exports, events, sessions, server profiles, and credentials are kept.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)

                Button(role: .destructive) {
                    showingClearExportsConfirmation = true
                } label: {
                    Label("Clear Exported Files", systemImage: "folder")
                }
                .confirmationDialog("Clear exported files?",
                                    isPresented: $showingClearExportsConfirmation,
                                    titleVisibility: .visible) {
                    Button("Delete Exported Files", role: .destructive, action: clearExports)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Permanently deletes all files and folders inside Files → Exports. Imported photos, Motorsport events, and backup copies are not affected.")
                }

                Text("Removes denoised exports and other files stored in Files → Exports.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle("App Settings")
        .confirmationDialog("Clear app cache?", isPresented: $showingClearConfirmation) {
            Button("Clear Cache", role: .destructive, action: clearCache)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cached data will be rebuilt as needed. Your photos and app data will not be deleted.")
        }
        .onChange(of: selectedBackground) { _, item in
            guard let item else { return }
            Task { await loadBackground(item) }
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var accentColorBinding: Binding<Color> {
        Binding(
            get: { appearance.accentColor },
            set: { appearance.setAccentColor($0) }
        )
    }

    private func loadBackground(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                alertTitle = "Background Photo"
                alertMessage = "The selected photo could not be loaded."
                return
            }
            try appearance.setBackgroundImage(data: data)
        } catch {
            alertTitle = "Background Photo"
            alertMessage = error.localizedDescription
        }
    }

    private func removeBackground() {
        do {
            try appearance.clearBackgroundImage()
        } catch {
            alertTitle = "Background Photo"
            alertMessage = error.localizedDescription
        }
    }

    private func clearCache() {
        alertTitle = "App Cache"
        Thumbnails.clearCache()
        Task { await RemoteThumbnailCache.shared.clearCache() }
        ModelCache.shared.clear()
        URLCache.shared.removeAllCachedResponses()

        do {
            try ExternalDriveIndex.shared.clearCachedIndexes()
            alertMessage = "The app cache was cleared. External-drive indexes will be rebuilt when needed."
        } catch {
            alertMessage = "Some cached data could not be removed: \(error.localizedDescription)"
        }
    }

    private func clearExports() {
        alertTitle = "Exported Files"
        let exportsFolder = LocalStore.exports
        guard FileManager.default.fileExists(atPath: exportsFolder.path) else {
            alertMessage = "The Exports folder is already empty."
            return
        }

        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: exportsFolder,
                includingPropertiesForKeys: nil,
                options: []
            )
            for entry in entries {
                try FileManager.default.removeItem(at: entry)
            }
            alertMessage = entries.isEmpty
                ? "The Exports folder is already empty."
                : "Removed \(entries.count) item\(entries.count == 1 ? "" : "s") from Files → Exports."
        } catch {
            alertMessage = "Could not clear the Exports folder completely: \(error.localizedDescription)"
        }
    }
}

struct AppSettingsToolbar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink {
                AppSettingsView()
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")
        }
    }
}
