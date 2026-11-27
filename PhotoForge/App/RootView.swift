import SwiftUI

struct RootView: View {
    @State private var selection: Tab = .files
    @EnvironmentObject private var transfers: TransferManager

    enum Tab: Hashable {
        case files
        case denoise
        case servers
    }

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack {
                FilesView()
            }
            .tabItem { Label("Files", systemImage: "folder") }
            .tag(Tab.files)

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
        .safeAreaInset(edge: .top, spacing: 0) {
            if let text = transfers.activeText {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text("Transferring \(text)")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Theme.surface)
            }
        }
    }
}
