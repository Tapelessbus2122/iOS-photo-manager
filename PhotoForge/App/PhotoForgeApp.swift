import SwiftUI

@main
struct PhotoForgeApp: App {
    @StateObject private var servers = ServerStore.shared
    @StateObject private var drives = ExternalDriveStore.shared
    @StateObject private var queue = DenoiseQueue()
    @StateObject private var transfers = TransferManager()
    @StateObject private var backup = BackupModel()

    init() {
        AppDiagnostics.record("app.started")
        AppDiagnostics.record("signing.identity \(SigningIdentity.diagnosticsLabel)")
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(servers)
                .environmentObject(drives)
                .environmentObject(queue)
                .environmentObject(transfers)
                .environmentObject(backup)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}
