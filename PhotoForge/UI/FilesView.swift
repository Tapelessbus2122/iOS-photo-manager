import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var externalDrives: ExternalDriveStore
    @State private var showExternalDrivePicker = false
    @State private var errorAlertTitle = "External storage unavailable"
    @State private var errorMessage: String?
    @State private var driveToOpen: ExternalDrive?
    @State private var showConnectedDrive = false
    @State private var diagnosticsExportURL: URL?
    @State private var showDiagnosticsShare = false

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
                    AppDiagnostics.record("external_picker.open_button_tapped")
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
                                AppDiagnostics.recordError("external_drive.remove_failed", error: error)
                                presentError("External storage unavailable", message: error.localizedDescription)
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
                Button {
                    AppDiagnostics.record("diagnostics.export_button_tapped")
                    do {
                        diagnosticsExportURL = try AppDiagnostics.exportFile()
                        showDiagnosticsShare = true
                        AppDiagnostics.record("diagnostics.export_ready")
                    } catch {
                        AppDiagnostics.recordError("diagnostics.export_failed", error: error)
                        presentError("Could not export logs", message: error.localizedDescription)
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
        .background(Theme.background)
        .navigationTitle("Files")
        .navigationDestination(isPresented: $showConnectedDrive) {
            if let driveToOpen {
                BrowserView(location: .external(driveToOpen), path: "/")
                    .onAppear {
                        AppDiagnostics.record("external_drive.browser_screen_appeared")
                    }
            }
        }
        .onChange(of: showExternalDrivePicker) { _, isPresented in
            if isPresented {
                AppDiagnostics.record("external_picker.presentation_requested")
            }
        }
        .fileImporter(isPresented: $showExternalDrivePicker,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                AppDiagnostics.record("external_picker.selection_received url_count=\(urls.count)")
                guard let url = urls.first else {
                    AppDiagnostics.record("external_picker.selection_empty")
                    return
                }
                do {
                    driveToOpen = try externalDrives.add(url)
                    AppDiagnostics.record("external_picker.drive_added_navigation_requested")
                    showConnectedDrive = true
                } catch {
                    AppDiagnostics.recordError("external_picker.add_failed", error: error)
                    presentError("External storage unavailable", message: error.localizedDescription)
                }
            case .failure(let error):
                AppDiagnostics.recordError("external_picker.failed", error: error)
                presentError("External storage unavailable", message: error.localizedDescription)
            }
        } onCancellation: {
            AppDiagnostics.record("external_picker.cancelled")
            showExternalDrivePicker = false
        }
        .sheet(isPresented: $showDiagnosticsShare) {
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

    private func presentError(_ title: String, message: String) {
        errorAlertTitle = title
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
