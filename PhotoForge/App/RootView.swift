import SwiftUI

struct RootView: View {
    @State private var selection: Tab = .files
    @EnvironmentObject private var transfers: TransferManager
    @EnvironmentObject private var backup: BackupModel
    @EnvironmentObject private var motorsport: MotorsportLibrary
    @EnvironmentObject private var appearance: AppearanceSettings

    enum Tab: Hashable {
        case files
        case backup
        case motorsport
        case denoise
        case servers
    }

    private var bannerText: String? {
        if let name = transfers.activeText { return "Transferring \(name)" }
        if let text = backup.bannerText { return text }
        return motorsport.bannerText
    }

    var body: some View {
        ZStack {
            AppAppearanceBackground(appearance: appearance)
            TabView(selection: $selection) {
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
            if let text = bannerText {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text(text)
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
