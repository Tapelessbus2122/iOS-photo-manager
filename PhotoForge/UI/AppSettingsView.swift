import SwiftUI
import PhotosUI
import UIKit

struct AppSettingsView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    @EnvironmentObject private var motorsport: MotorsportLibrary
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var denoiseQueue: DenoiseQueue
    @ObservedObject private var pairingPrefs = PhotoPairingPreferences.shared
    @ObservedObject private var presetStore = BackupPresetStore.shared
    @ObservedObject private var transferHistory = TransferHistoryStore.shared
    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared
    @ObservedObject private var jobManager = JobManager.shared
    @ObservedObject private var featureFlags = FeatureFlags.shared
    @ObservedObject private var thumbCachePrefs = ThumbnailCachePreferences.shared
    @ObservedObject private var androidPreviewPrefs = AndroidPreviewPreferences.shared
    @ObservedObject private var shootHealthPrefs = ShootHealthPreferenceStore.shared
    @State private var showFeatureFlags = false

    @State private var selectedBackground: PhotosPickerItem?
    @State private var showingClearConfirmation = false
    @State private var showingClearExportsConfirmation = false
    @State private var snapshotExportURL: URL?
    @State private var showSnapshotExporter = false
    @State private var showSnapshotImporter = false
    @State private var pendingSnapshot: PhotoForgeAppSnapshot?
    @State private var showSnapshotImportConfirmation = false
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

            Section {
                Toggle("Group RAW + JPEG/HEIF Pairs", isOn: $pairingPrefs.groupRawCompanionPairs)
            } header: {
                Text("Photo Browsing")
            } footer: {
                Text("Defaults to Off and persists across launches. When enabled, matching RAW + JPEG / HEIF / HEIC / HIF shots collapse into one item in Browser and Motorsport and sync ratings, rejects, tags, renames, and deletes.")
            }

            Section {
                Toggle("Android Preview Hub", isOn: $androidPreviewPrefs.isEnabled)
                if androidPreviewPrefs.isEnabled {
                    Toggle("Manual Refresh Only", isOn: $androidPreviewPrefs.manualRefreshOnly)
                    Toggle("Shoot Health Alerts", isOn: $shootHealthPrefs.preferences.alertsEnabled)
                    Toggle("Automatic Recovery", isOn: $shootHealthPrefs.preferences.autoRecoveryEnabled)
                    Toggle("No New Photo Alerts", isOn: $shootHealthPrefs.preferences.inactivityAlertsEnabled)
                    if shootHealthPrefs.preferences.inactivityAlertsEnabled {
                        Picker("Quiet Period", selection: $shootHealthPrefs.preferences.inactivityIntervalSeconds) {
                            Text("2 minutes").tag(120.0)
                            Text("5 minutes").tag(300.0)
                            Text("10 minutes").tag(600.0)
                            Text("15 minutes").tag(900.0)
                        }
                    }
                }
            } header: {
                Text("Android Photo Bridge")
            } footer: {
                Text("Optional low-power Sony ingest through the Android companion. Automatic refresh and bounded health recovery run only while PhotoForge is open and enabled for a server; Manual Refresh Only disables scheduled checks and automatic recovery. Quiet alerts mean check camera/Android, not confirmed disconnection. Originals import only when selected or included in 4★+ keepers.")
            }

            Section {
                Button {
                    AppNavigationState.shared.showOpenClaw = true
                } label: {
                    HStack {
                        Label("OpenClaw Hub", systemImage: "sparkles")
                        Spacer()
                        Text(OpenClawManager.shared.statusSummary)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
            } header: {
                Text("OpenClaw Agent")
            } footer: {
                Text("Connect PhotoForge to your OpenClaw Gateway on LAN or VPN for bidirectional chat, node tools, optional local MCP, permissions, and workflow steps.")
            }

            Section("Storage") {
                NavigationLink {
                    StorageBreakdownView()
                } label: {
                    Label("Storage Breakdown", systemImage: "internaldrive")
                }

                Picker("Thumbnail Disk Cache", selection: $thumbCachePrefs.diskCap) {
                    ForEach(ThumbnailDiskCacheCap.allCases) { cap in
                        Text(cap.title).tag(cap)
                    }
                }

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

            Section {
                Button {
                    exportAppSnapshot()
                } label: {
                    Label("Export App Snapshot (JSON)", systemImage: "square.and.arrow.up")
                }

                Button {
                    showSnapshotImporter = true
                } label: {
                    Label("Import App Snapshot…", systemImage: "square.and.arrow.down")
                }

                Toggle("Include imported .cube files in snapshot", isOn: $lutLibrary.embedFilesInAppSnapshot)

                if lutLibrary.embedFilesInAppSnapshot && lutLibrary.totalImportedBytes > 20_000_000 {
                    Text("Imported .cube files total \(lutLibrary.totalImportedBytes.byteString) — snapshot JSON will embed all imported LUTs for one-file restore.")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.orange)
                }

                Text("Bundles Gear Planner items and packing lists, Motorsport events, routes, pins, and tag presets, Backup presets, transfer audit history, non-secret server profiles, appearance settings, pairing/culling preferences, and .cube LUT Library presets/settings into one portable JSON file. Keychain passwords and SSH private keys are never exported.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            } header: {
                Text("App Backup Snapshot")
            }

            if featureFlags.workflowsEnabled || featureFlags.catalogSyncEnabled {
                Section {
                    if featureFlags.workflowsEnabled {
                        NavigationLink {
                            WorkflowLibraryView()
                        } label: {
                            Label("Workflows & Automations", systemImage: "flowchart")
                        }
                    }
                    if featureFlags.catalogSyncEnabled {
                        NavigationLink {
                            CatalogSyncView()
                        } label: {
                            Label("iPhone & iPad Catalog Sync", systemImage: "arrow.triangle.2.circlepath.circle")
                        }
                        NavigationLink {
                            RecentlyDeletedView()
                        } label: {
                            Label("Recently Deleted (30 Days)", systemImage: "trash")
                        }
                    }
                } header: {
                    Text("Automation & Sync")
                } footer: {
                    Text("Build linear or branching pipelines combining Denoise, LUTs, watermarks, multi-variant export, Files/Photos delivery, and verified backups, or sync catalogs and non-video photos between your iPhone and iPad.")
                }
            }

            Section {
                Button {
                    AppNavigationState.shared.showJobsCenter = true
                } label: {
                    HStack {
                        Label("Open Jobs Center", systemImage: "tray.full")
                        Spacer()
                        if jobManager.activeBadgeCount > 0 {
                            Pill(text: "\(jobManager.activeBadgeCount)", tone: Theme.accent)
                        }
                    }
                }

                Picker("Concurrency Mode", selection: $jobManager.concurrencyMode) {
                    ForEach(JobConcurrencyMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Text(jobManager.concurrencyMode.summary)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)

                Toggle("Pause CPU Jobs on Serious Heat", isOn: $jobManager.guardRails.pauseCPUOnSeriousThermal)
                Toggle("Pause CPU Jobs on Low Battery", isOn: $jobManager.guardRails.pauseCPUOnLowBattery)

                if jobManager.guardRails.pauseCPUOnLowBattery {
                    Stepper(
                        "Battery Threshold: \(jobManager.guardRails.lowBatteryThresholdPercent)%",
                        value: $jobManager.guardRails.lowBatteryThresholdPercent,
                        in: 5...50,
                        step: 5
                    )
                }

                Toggle("Pause CPU Jobs in Low Power Mode", isOn: $jobManager.guardRails.pauseCPUOnLowPowerMode)
                Toggle("Allow Network Transfers on Cellular", isOn: $jobManager.guardRails.allowNetworkTransfersOnCellular)
                Toggle("Completion Notifications", isOn: $jobManager.guardRails.notificationsEnabled)
                Toggle("Foreground Sound & Haptics", isOn: $jobManager.guardRails.hapticAndSoundInForeground)
                Toggle("Live Activity Progress", isOn: $jobManager.guardRails.liveActivityEnabled)

                Text(JobLiveActivityController.hasWidgetExtension
                     ? "Live Activities and Widgets extension detected. Background denoise automatically uses CPU fallback while locked or backgrounded."
                     : "Optional widget extension not embedded — progress continues via iOS Jobs notifications and the in-app Jobs Center. Background denoise automatically uses CPU fallback while locked.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            } header: {
                Text("Background Jobs & Guard Rails")
            }

            Section {
                DisclosureGroup("Feature Flags (v1.15.0)", isExpanded: $showFeatureFlags) {
                    Toggle("Background Job Continuation", isOn: $featureFlags.backgroundJobsEnabled)
                    Toggle("User Workflows", isOn: $featureFlags.workflowsEnabled)
                    Toggle("Branching Graph Workflow Editor", isOn: $featureFlags.graphWorkflowEditorEnabled)
                    Toggle("Camera Wi-Fi / FTP Live Ingest", isOn: $featureFlags.ftpLiveIngestEnabled)
                    Toggle("iPhone <-> iPad Catalog Sync", isOn: $featureFlags.catalogSyncEnabled)
                    Toggle("Video Clip Browsing & Frame Grab", isOn: $featureFlags.videoSupportEnabled)
                    Button("Reset All Feature Flags to Defaults") {
                        featureFlags.resetAllToDefaults()
                    }
                    .foregroundStyle(Theme.accent)
                }
            } header: {
                Text("Feature Flags")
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
        .confirmationDialog("Import App Snapshot?",
                            isPresented: $showSnapshotImportConfirmation,
                            titleVisibility: .visible) {
            Button("Merge Snapshot") {
                applyPendingSnapshot()
            }
            Button("Cancel", role: .cancel) {
                pendingSnapshot = nil
            }
        } message: {
            Text(snapshotConfirmationMessage)
        }
        .sheet(isPresented: $showSnapshotExporter, onDismiss: {
            if let snapshotExportURL {
                try? FileManager.default.removeItem(at: snapshotExportURL)
            }
            snapshotExportURL = nil
        }) {
            if let snapshotExportURL {
                DocumentExporter(documentURL: snapshotExportURL) {
                    showSnapshotExporter = false
                }
            }
        }
        .sheet(isPresented: $showSnapshotImporter) {
            DocumentPicker(multiple: false, onPick: { urls in
                showSnapshotImporter = false
                if let url = urls.first {
                    loadPendingSnapshot(from: url)
                }
            }, onCancel: {
                showSnapshotImporter = false
            })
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

    private var snapshotConfirmationMessage: String {
        guard let snapshot = pendingSnapshot else {
            return "Merges snapshot data into your current PhotoForge library."
        }
        let gearItems = snapshot.gearPlanner?.inventory.count ?? 0
        let gearLists = snapshot.gearPlanner?.lists.count ?? 0
        let events = snapshot.motorsportProfile?.events.count ?? 0
        let backups = snapshot.backupPresets.count
        let historyCount = snapshot.transferHistory.count
        let serverCount = snapshot.serverProfiles.count
        let lutCount = snapshot.cubeLUTLibrary?.importedPresets.count ?? 0
        let lutSuffix = lutCount > 0 ? ", and \(lutCount) .cube LUT preset\(lutCount == 1 ? "" : "s")" : ""
        return "Merges \(gearItems) gear items, \(gearLists) packing lists, \(events) Motorsport event\(events == 1 ? "" : "s"), \(backups) backup preset\(backups == 1 ? "" : "s"), \(historyCount) history record\(historyCount == 1 ? "" : "s"), \(serverCount) server profile\(serverCount == 1 ? "" : "s")\(lutSuffix). Existing local data is kept."
    }

    private func exportAppSnapshot() {
        alertTitle = "App Backup Snapshot"
        do {
            snapshotExportURL = try AppBackupSnapshotManager.exportSnapshotFile(
                gearPlanner: gearPlanner,
                motorsport: motorsport,
                backupPresets: presetStore,
                transferHistory: transferHistory,
                servers: servers,
                appearance: appearance,
                pairingPreferences: pairingPrefs,
                cubeLUTLibrary: lutLibrary,
                denoiseQueue: denoiseQueue,
                includeEmbeddedCubeFiles: lutLibrary.embedFilesInAppSnapshot
            )
            showSnapshotExporter = true
        } catch {
            alertMessage = "Could not export app snapshot: \(error.localizedDescription)"
        }
    }

    private func loadPendingSnapshot(from url: URL) {
        alertTitle = "App Backup Snapshot"
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            pendingSnapshot = try AppBackupSnapshotManager.loadSnapshot(from: url)
            showSnapshotImportConfirmation = true
        } catch {
            alertMessage = "Could not open snapshot file: \(error.localizedDescription)"
        }
    }

    private func applyPendingSnapshot() {
        guard let snapshot = pendingSnapshot else { return }
        pendingSnapshot = nil
        alertTitle = "App Backup Snapshot"
        do {
            let summary = try AppBackupSnapshotManager.importSnapshot(
                snapshot,
                gearPlanner: gearPlanner,
                motorsport: motorsport,
                backupPresets: presetStore,
                transferHistory: transferHistory,
                servers: servers,
                appearance: appearance,
                pairingPreferences: pairingPrefs,
                cubeLUTLibrary: lutLibrary,
                denoiseQueue: denoiseQueue
            )
            alertMessage = summary.message
        } catch {
            alertMessage = "Could not import snapshot: \(error.localizedDescription)"
        }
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
        CubeLUTRuntimeResolver.shared.clearCache()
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
    @ObservedObject private var jobManager = JobManager.shared
    @ObservedObject private var navigation = AppNavigationState.shared
    @ObservedObject private var openClaw = OpenClawManager.shared

    private var openClawDotColor: Color {
        switch openClaw.statusTone {
        case .connected: return .green
        case .warning: return .orange
        case .offline: return .gray.opacity(0.65)
        }
    }

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                navigation.showOpenClaw = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "sparkles")
                    if openClaw.pendingApprovalCount > 0 {
                        Text("\(min(openClaw.pendingApprovalCount, 99))")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange))
                            .offset(x: 6, y: -5)
                    } else {
                        Circle()
                            .fill(openClawDotColor)
                            .frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: 1))
                            .offset(x: 4, y: -3)
                    }
                }
            }
            .accessibilityLabel("OpenClaw Agent")

            Button {
                navigation.showJobsCenter = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: jobManager.activeBadgeCount > 0 ? "gearshape.2.fill" : "gearshape.2")
                    if jobManager.activeBadgeCount > 0 {
                        Text("\(min(jobManager.activeBadgeCount, 99))")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Theme.accent))
                            .offset(x: 6, y: -5)
                    }
                }
            }
            .accessibilityLabel("Jobs Center")

            NavigationLink {
                AppSettingsView()
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")
        }
    }
}
