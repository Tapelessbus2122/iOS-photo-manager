import SwiftUI

@main
struct PhotoForgeApp: App {
    @StateObject private var servers = ServerStore.shared
    @StateObject private var drives = ExternalDriveStore.shared
    @StateObject private var queue = DenoiseQueue.shared
    @StateObject private var transfers = TransferManager()
    @StateObject private var backup = BackupModel()
    @StateObject private var motorsport = MotorsportLibrary.shared
    @StateObject private var gearPlanner = GearPlannerStore.shared
    @StateObject private var appearance = AppearanceSettings.shared
    @StateObject private var navigation = AppNavigationState.shared
    @StateObject private var jobManager = JobManager.shared
    @StateObject private var featureFlags = FeatureFlags.shared
    @StateObject private var openClaw = OpenClawManager.shared

    init() {
        AppDiagnostics.record("app.started")
        DispatchQueue.main.async {
            AppDiagnostics.record("signing.identity \(SigningIdentity.diagnosticsLabel)")
            _ = WorkflowEngine.shared
            _ = FTPLiveIngestManager.shared
            _ = CatalogSyncEngine.shared
            _ = AndroidBridgeJobCoordinator.shared
            OpenClawManager.shared.startIfAutoConnectEnabled()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .task {
                    // Seed bundled CC0 LUTs into the library (first launch only).
                    BundledLUTSeeder.seedIfNeeded(library: CubeLUTLibrary.shared)
                }
                .environmentObject(servers)
                .environmentObject(drives)
                .environmentObject(queue)
                .environmentObject(transfers)
                .environmentObject(backup)
                .environmentObject(motorsport)
                .environmentObject(gearPlanner)
                .environmentObject(appearance)
                .environmentObject(navigation)
                .environmentObject(jobManager)
                .environmentObject(featureFlags)
                .environmentObject(openClaw)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { url in
                    navigation.handleIncomingURL(url)
                }
        }
    }
}
