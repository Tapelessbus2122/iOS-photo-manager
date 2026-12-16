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

    init() {
        AppDiagnostics.record("app.started")
        AppDiagnostics.record("signing.identity \(SigningIdentity.diagnosticsLabel)")
        _ = WorkflowEngine.shared
        _ = FTPLiveIngestManager.shared
        _ = CatalogSyncEngine.shared
        _ = AndroidBridgeJobCoordinator.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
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
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { url in
                    navigation.handleIncomingURL(url)
                }
        }
    }
}
