import SwiftUI

@main
struct PhotoForgeApp: App {
    @StateObject private var servers = ServerStore.shared
    @StateObject private var externalFolders = ExternalFolderStore.shared
    @StateObject private var queue = DenoiseQueue()
    @StateObject private var transfers = TransferManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(servers)
                .environmentObject(externalFolders)
                .environmentObject(queue)
                .environmentObject(transfers)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}
