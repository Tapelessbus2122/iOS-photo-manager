import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var drives: ExternalDriveStore
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared
    @ObservedObject private var workflowStore = WorkflowStore.shared
    @ObservedObject private var featureFlags = FeatureFlags.shared
    @State private var showDiagnosticsShare = false
    @State private var diagnosticsExportURL: URL?
    @State private var errorAlertTitle = "Something went wrong"
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    BrowserView(location: .local, path: "/")
                } label: {
                    LocationRow(title: StorageLocation.local.title,
                                subtitle: "App documents and exports",
                                symbol: StorageLocation.local.symbol,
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
                NavigationLink {
                    CubeLUTLibraryView()
                } label: {
                    LocationRow(title: "LUT Library (.cube)",
                                subtitle: "\(lutLibrary.builtInPresets.count) built-in · \(lutLibrary.importedPresets.count) imported",
                                symbol: "camera.filters",
                                tint: Theme.accent)
                }
                if featureFlags.workflowsEnabled {
                    NavigationLink {
                        WorkflowLibraryView()
                    } label: {
                        LocationRow(title: "Workflows",
                                    subtitle: "\(workflowStore.workflows.count) automation pipeline\(workflowStore.workflows.count == 1 ? "" : "s")",
                                    symbol: "flowchart",
                                    tint: Theme.accent)
                    }
                }
                if featureFlags.ftpLiveIngestEnabled {
                    NavigationLink {
                        FTPLiveIngestView()
                    } label: {
                        LocationRow(title: "Camera FTP Live Ingest",
                                    subtitle: "Sony Wi-Fi / Personal Hotspot receiver",
                                    symbol: "antenna.radiowaves.left.and.right",
                                    tint: Theme.accent)
                    }
                }
                if featureFlags.catalogSyncEnabled {
                    NavigationLink {
                        CatalogSyncView()
                    } label: {
                        LocationRow(title: "iPhone & iPad Catalog Sync",
                                    subtitle: "Encrypted P2P & NAS Hub catalog/photo sync",
                                    symbol: "arrow.triangle.2.circlepath.circle",
                                    tint: Theme.accent)
                    }
                    NavigationLink {
                        RecentlyDeletedView()
                    } label: {
                        LocationRow(title: "Recently Deleted (30 Days)",
                                    subtitle: "Recover synced photo deletions",
                                    symbol: "trash",
                                    tint: .red)
                    }
                }
            } header: {
                SectionLabel(text: "This device")
            }

            Section {
                if let warning = SigningIdentity.folderAccessWarning {
                    Label {
                        Text(warning)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.danger)
                    }
                    .padding(.vertical, 4)
                }
                Button {
                    addExternalDrive()
                } label: {
                    Label("Add External Drive", systemImage: "externaldrive.badge.plus")
                        .foregroundStyle(Theme.accent)
                }
                ForEach(drives.drives) { drive in
                    NavigationLink {
                        BrowserView(location: .external(drive), path: "/")
                    } label: {
                        LocationRow(title: drive.name,
                                    subtitle: "External drive",
                                    symbol: "externaldrive",
                                    tint: Theme.textPrimary)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            drives.delete(drive)
                        } label: { Label("Remove", systemImage: "eject") }
                    }
                }
            } header: {
                SectionLabel(text: "External storage")
            } footer: {
                Text("Plug in a USB-C or Lightning drive and grant access to browse, copy, move and delete files on it.")
            }

            Section {
                Button {
                    AppDiagnostics.record("diagnostics.export_button_tapped")
                    do {
                        diagnosticsExportURL = try AppDiagnostics.exportFile()
                        showDiagnosticsShare = true
                        AppDiagnostics.record("diagnostics.export_ready")
                    } catch {
                        AppDiagnostics.recordError("diagnostics.export_failed", error: error)
                        errorAlertTitle = "Could not export logs"
                        errorMessage = error.localizedDescription
                    }
                } label: {
                    Label("Export App Logs", systemImage: "square.and.arrow.up")
                        .foregroundStyle(Theme.accent)
                }
            } header: {
                SectionLabel(text: "Troubleshooting")
            } footer: {
                Text("Exports diagnostic events for troubleshooting. File names and folder paths are not included.")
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
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle("Files")
        .tint(appearance.accentColor)
        .toolbar { AppSettingsToolbar() }
        .sheet(isPresented: $showDiagnosticsShare, onDismiss: { diagnosticsExportURL = nil }) {
            if let diagnosticsExportURL {
                ShareSheet(items: [diagnosticsExportURL])
            }
        }
        .alert(errorAlertTitle,
               isPresented: Binding(get: { errorMessage != nil },
                                    set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @MainActor
    private func addExternalDrive() {
        AppDiagnostics.record("external_picker.open_button_tapped")
        let presented = DrivePicker.present { outcome in
            switch outcome {
            case .picked(let url):
                do {
                    try drives.register(url: url)
                } catch {
                    showDriveError(error.localizedDescription)
                }
            case .emptySelection:
                showDriveError(SigningIdentity.folderAccessWarning
                               ?? "iOS did not give PhotoForge access to that folder. Select it again in the Files picker.")
            case .cancelled:
                // iOS reports a refused in-place grant after "Open" as a
                // cancel, so explain it when the signature is the known cause.
                if let warning = SigningIdentity.folderAccessWarning {
                    showDriveError(warning)
                }
            }
        }
        if !presented {
            showDriveError("PhotoForge could not open the Files picker. Try again.")
        }
    }

    @MainActor
    private func showDriveError(_ message: String) {
        errorAlertTitle = "External storage unavailable"
        errorMessage = message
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
