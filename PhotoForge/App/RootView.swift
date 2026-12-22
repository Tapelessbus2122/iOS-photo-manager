import SwiftUI

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var transfers: TransferManager
    @EnvironmentObject private var backup: BackupModel
    @EnvironmentObject private var motorsport: MotorsportLibrary
    @EnvironmentObject private var denoiseQueue: DenoiseQueue
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var navigation: AppNavigationState
    @ObservedObject private var jobManager = JobManager.shared
    @ObservedObject private var shootHealth = ShootHealthMonitor.shared
    @ObservedObject private var openClaw = OpenClawManager.shared

    enum Tab: Hashable {
        case files
        case backup
        case motorsport
        case gear
        case denoise
        case servers
    }

    private var bannerText: String? {
        if let name = transfers.activeText { return "Transferring \(name)" }
        if let text = backup.bannerText { return text }
        return motorsport.bannerText
    }

    private static let supportedImageExtensions: Set<String> = [
        "DNG", "CR2", "CR3", "NEF", "ARW", "RAF", "ORF", "RW2",
        "TIF", "TIFF", "JPG", "JPEG", "HEIC", "HEIF", "HIF", "PNG"
    ]

    var body: some View {
        ZStack {
            AppAppearanceBackground(appearance: appearance)
            TabView(selection: $navigation.selectedTab) {
                NavigationStack {
                    FilesView()
                }
                .tabItem { Label("Files", systemImage: "folder") }
                .tag(Tab.files)

                NavigationStack {
                    BackupView()
                }
                .tabItem { Label("Transfer", systemImage: "arrow.left.arrow.right") }
                .tag(Tab.backup)

                NavigationStack {
                    MotorsportView()
                }
                .tabItem { Label("Motorsport", systemImage: "flag.checkered") }
                .tag(Tab.motorsport)

                NavigationStack {
                    GearPlannerView()
                }
                .tabItem { Label("Gear", systemImage: "checklist") }
                .tag(Tab.gear)

                NavigationStack {
                    DenoiseView()
                }
                .tabItem { Label("Denoise", systemImage: "wand.and.stars") }
                .tag(Tab.denoise)

                NavigationStack {
                    ServersView()
                }
                .tabItem { Label("Servers", systemImage: "server.rack") }
                .tag(Tab.servers)
            }
            .background(.clear)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if let approval = openClaw.pendingApprovals.first {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("OpenClaw Requests Approval")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Text(approval.summary)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Button("Approve") {
                            openClaw.resolveApproval(id: approval.id, approved: true)
                        }
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.green)
                        Button("Deny") {
                            openClaw.resolveApproval(id: approval.id, approved: false)
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.red)
                        Button("Details") {
                            navigation.showOpenClaw = true
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Theme.surfaceRaised)
                }
                if let issue = shootHealth.activeAlert {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.title)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Text(issue.message)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        if let profile = ServerStore.shared.profiles.first(where: { $0.id == issue.serverID }) {
                            Button("Retry") {
                                Task { await shootHealth.retryNow(profile: profile) }
                            }
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                        }
                        Button("Jobs") {
                            navigation.showJobsCenter = true
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Theme.surfaceRaised)
                }
                if jobManager.interruptedCount > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .foregroundStyle(Theme.accent)
                        Text("\(jobManager.interruptedCount) job\(jobManager.interruptedCount == 1 ? "" : "s") interrupted")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Button("Resume All") {
                            jobManager.resumeAllInterrupted()
                        }
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                        Button("Jobs") {
                            navigation.showJobsCenter = true
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Theme.surfaceRaised)
                }
                if let text = bannerText {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text(text)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button("Jobs") {
                            navigation.showJobsCenter = true
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Theme.surface)
                }
            }
        }
        .confirmationDialog(
            "Open “\(navigation.incomingFileURL?.lastPathComponent ?? "file")” in PhotoForge",
            isPresented: Binding(
                get: { navigation.incomingFileURL != nil },
                set: { if !$0 { navigation.incomingFileURL = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let url = navigation.incomingFileURL {
                let ext = url.pathExtension.uppercased()
                if ImportedFileStore.denoisableExtensions.contains(ext) {
                    Button("Add to Denoise Queue") {
                        denoiseQueue.add(urls: [url])
                        navigation.incomingFileURL = nil
                        navigation.selectedTab = .denoise
                    }
                }
                if (Self.supportedImageExtensions.contains(ext)
                    || (FeatureFlags.shared.videoSupportEnabled && PhotoFileFormat.videoExtensionsUpper.contains(ext)))
                    && motorsport.selectedSession != nil {
                    Button("Import to Motorsport Session") {
                        importIncomingToMotorsport(url)
                    }
                }
                if ext == "GPX" && motorsport.selectedEvent != nil {
                    Button("Import GPX Track to Event") {
                        importIncomingGPX(url)
                    }
                }
                if (ext == "CSV" || ext == "JSON") && motorsport.selectedEvent != nil {
                    Button("Import Entry List to Event") {
                        importIncomingEntryList(url)
                    }
                }
                if ext == "CUBE" {
                    Button("Import .cube Preset to LUT Library") {
                        importIncomingCubeLUT(url)
                    }
                }
                if ext == "PFWORKFLOW" {
                    Button("Import Workflow (.pfworkflow)") {
                        importIncomingWorkflow(url)
                    }
                }
                Button("Keep in Files → Inbox") {
                    keepIncomingInInbox(url)
                }
                Button("Cancel", role: .cancel) {
                    cleanupIncomingIfTemporary(url)
                    navigation.incomingFileURL = nil
                }
            }
        }
        .alert("PhotoForge", isPresented: Binding(
            get: { navigation.incomingBannerMessage != nil },
            set: { if !$0 { navigation.incomingBannerMessage = nil } }
        )) {
            Button("OK", role: .cancel) { navigation.incomingBannerMessage = nil }
        } message: {
            Text(navigation.incomingBannerMessage ?? "")
        }
        .onAppear {
            ConditionMonitor.shared.setScenePhase(scenePhase)
            AndroidPreviewAutoRefreshController.shared.setApplicationActive(scenePhase == .active)
            ShootHealthMonitor.shared.setApplicationActive(scenePhase == .active)
            openClaw.handleScenePhase(scenePhase, hasActiveJobs: jobManager.records.contains(where: { $0.state.isActive }))
        }
        .onChange(of: scenePhase) { _, phase in
            ConditionMonitor.shared.setScenePhase(phase)
            AndroidPreviewAutoRefreshController.shared.setApplicationActive(phase == .active)
            ShootHealthMonitor.shared.setApplicationActive(phase == .active)
            let hasActive = jobManager.records.contains(where: { $0.state.isActive })
            openClaw.handleScenePhase(phase, hasActiveJobs: hasActive)
            if phase == .background {
                CatalogSyncEngine.shared.flushPendingPersistence()
                PhotoAnnotationStore.flushPendingPersistence()
                let activeRecords = jobManager.records.filter { $0.state.isActive }
                if !activeRecords.contains(where: { $0.kind == .catalogSync }) {
                    PeerSyncTransport.shared.stop()
                }
                if !activeRecords.contains(where: { $0.requiresNetwork ?? $0.kind.usesNetwork }) {
                    ServerStore.shared.disconnectIdleConnections()
                }
            }
        }
        .onChange(of: jobManager.activeBadgeCount) { _, _ in
            openClaw.recheckBackgroundPolicy(hasActiveJobs: jobManager.records.contains(where: { $0.state.isActive }))
        }
        .sheet(isPresented: $navigation.showJobsCenter) {
            JobsCenterView()
        }
        .sheet(isPresented: $navigation.showWorkflows) {
            NavigationStack {
                WorkflowLibraryView()
            }
        }
        .sheet(isPresented: $navigation.showCatalogSync) {
            NavigationStack {
                CatalogSyncView()
            }
        }
        .sheet(isPresented: $navigation.showOpenClaw) {
            OpenClawHubView()
        }
    }

    private func importIncomingToMotorsport(_ url: URL) {
        navigation.incomingFileURL = nil
        Task {
            do {
                let plan = try await motorsport.prepareImport([url])
                try await motorsport.importFiles(plan, includingDuplicates: false)
                navigation.selectedTab = .motorsport
            } catch {
                navigation.incomingBannerMessage = error.localizedDescription
            }
        }
    }

    private func importIncomingGPX(_ url: URL) {
        navigation.incomingFileURL = nil
        defer { cleanupIncomingIfTemporary(url) }
        do {
            try motorsport.importTrack(from: url)
            navigation.selectedTab = .motorsport
        } catch {
            navigation.incomingBannerMessage = error.localizedDescription
        }
    }

    private func importIncomingEntryList(_ url: URL) {
        navigation.incomingFileURL = nil
        defer { cleanupIncomingIfTemporary(url) }
        do {
            _ = try motorsport.importEntryList(from: url, replaceExisting: false)
            navigation.selectedTab = .motorsport
        } catch {
            navigation.incomingBannerMessage = error.localizedDescription
        }
    }

    private func importIncomingCubeLUT(_ url: URL) {
        navigation.incomingFileURL = nil
        defer { cleanupIncomingIfTemporary(url) }
        do {
            let preset = try CubeLUTLibrary.shared.importCube(from: url)
            navigation.incomingBannerMessage = "Imported “\(preset.name)” (\(preset.specBadge)) into LUT Library."
        } catch {
            navigation.incomingBannerMessage = "Could not import .cube preset: \(error.localizedDescription)"
        }
    }

    private func importIncomingWorkflow(_ url: URL) {
        navigation.incomingFileURL = nil
        defer { cleanupIncomingIfTemporary(url) }
        do {
            let count = try WorkflowStore.shared.importWorkflowFile(from: url)
            navigation.incomingBannerMessage = "Imported \(count) workflow\(count == 1 ? "" : "s") into PhotoForge Workflows."
            navigation.showWorkflows = true
        } catch {
            navigation.incomingBannerMessage = "Could not import workflow: \(error.localizedDescription)"
        }
    }

    private func keepIncomingInInbox(_ url: URL) {
        navigation.incomingFileURL = nil
        let inboxPath = ImportedFileStore.inbox.standardizedFileURL.path
        if !url.standardizedFileURL.path.hasPrefix(inboxPath) {
            let destination = LocalStore.unique(ImportedFileStore.inbox.appendingPathComponent(url.lastPathComponent))
            try? FileManager.default.moveItem(at: url, to: destination)
        }
        navigation.selectedTab = .files
    }

    private func cleanupIncomingIfTemporary(_ url: URL) {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-Incoming", isDirectory: true)
            .standardizedFileURL.path
        if url.standardizedFileURL.path.hasPrefix(tempRoot) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
