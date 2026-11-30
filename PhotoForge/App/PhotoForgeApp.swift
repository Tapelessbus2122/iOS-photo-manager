import SwiftUI

@main
struct PhotoForgeApp: App {
    @StateObject private var servers = ServerStore.shared
    @StateObject private var queue = DenoiseQueue()
    @StateObject private var transfers = TransferManager()

    init() {
        AppDiagnostics.record("app.started")
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(servers)
                .environmentObject(queue)
                .environmentObject(transfers)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}
