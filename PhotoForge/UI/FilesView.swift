import SwiftUI

struct FilesView: View {
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var externalDrives: ExternalDriveStore
    @State private var showExternalDrivePicker = false
    @State private var externalDriveError: String?
    @State private var pendingExternalDriveError: String?
    @State private var pendingDriveToOpen: ExternalDrive?
    @State private var driveToOpen: ExternalDrive?
    @State private var showConnectedDrive = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    BrowserView(location: .local, path: "/")
                } label: {
                    LocationRow(title: "On My iPhone",
                                subtitle: "App documents and exports",
                                symbol: "iphone",
                                tint: Theme.accent)
                }
                NavigationLink {
                    BrowserView(location: .local, path: LocalStore.exports.path)
                } label: {
                    LocationRow(title: "Exports",
                                subtitle: "Denoised DNG files",
                                symbol: "square.and.arrow.down",
                                tint: Theme.success)
                }
            } header: {
                SectionLabel(text: "This device")
            }

            Section {
                Button {
                    showExternalDrivePicker = true
                } label: {
                    Label("Connect External SSD", systemImage: "externaldrive.badge.plus")
                        .foregroundStyle(Theme.accent)
                }
                ForEach(externalDrives.drives) { drive in
                    NavigationLink {
                        BrowserView(location: .external(drive), path: "/")
                    } label: {
                        LocationRow(title: drive.name,
                                    subtitle: "Browse and transfer files",
                                    symbol: "externaldrive",
                                    tint: Theme.accent)
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            do {
                                try externalDrives.remove(drive)
                            } catch {
                                externalDriveError = error.localizedDescription
                            }
                        } label: {
                            Label("Forget Drive", systemImage: "trash")
                        }
                    }
                }
            } header: {
                SectionLabel(text: "External storage")
            } footer: {
                Text("Connect a drive, then choose its root or a folder in Files.")
            }

            Section {
                if servers.profiles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No servers yet")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Add an SMB, FTP, SFTP or WebDAV server in the Servers tab to browse a NAS from here.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 6)
                }
                ForEach(servers.profiles) { profile in
                    NavigationLink {
                        BrowserView(location: .server(profile), path: profile.basePath)
                    } label: {
                        LocationRow(title: profile.displayName,
                                    subtitle: profile.subtitle,
                                    symbol: profile.kind.symbol,
                                    tint: Theme.textPrimary)
                    }
                }
            } header: {
                SectionLabel(text: "Network")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Files")
        .navigationDestination(isPresented: $showConnectedDrive) {
            if let driveToOpen {
                BrowserView(location: .external(driveToOpen), path: "/")
            }
        }
        .sheet(isPresented: $showExternalDrivePicker, onDismiss: {
            if let pendingDriveToOpen {
                self.pendingDriveToOpen = nil
                driveToOpen = pendingDriveToOpen
                showConnectedDrive = true
            }
            if let pendingExternalDriveError {
                self.pendingExternalDriveError = nil
                externalDriveError = pendingExternalDriveError
            }
        }) {
            ExternalDrivePicker(onPick: { url in
                do {
                    pendingDriveToOpen = try externalDrives.add(url)
                } catch {
                    pendingExternalDriveError = error.localizedDescription
                }
                showExternalDrivePicker = false
            }, onCancel: { showExternalDrivePicker = false })
        }
        .alert("External storage unavailable",
               isPresented: Binding(get: { externalDriveError != nil },
                                    set: { if !$0 { externalDriveError = nil } })) {
            Button("OK", role: .cancel) { externalDriveError = nil }
        } message: {
            Text(externalDriveError ?? "")
        }
    }
}

struct LocationRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    var tint: Color = Theme.textPrimary

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceRaised))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}
