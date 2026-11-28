import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var externalFolders: ExternalFolderStore
    @State private var showExternalFolderPicker = false
    @State private var isIndexingExternalDrive = false
    @State private var folderToBrowse: ExternalFolder?
    @State private var showIndexedFolder = false
    @State private var externalFolderError: String?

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
                ForEach(externalFolders.folders) { folder in
                    NavigationLink {
                        BrowserView(location: .external(folder), path: "/")
                    } label: {
                        LocationRow(title: folder.name,
                                    subtitle: "External storage folder",
                                    symbol: "externaldrive",
                                    tint: Theme.accent)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            do {
                                try externalFolders.remove(folder)
                            } catch {
                                externalFolderError = error.localizedDescription
                            }
                        } label: {
                            Label("Remove", systemImage: "link.badge.minus")
                        }
                    }
                }
                Button {
                    showExternalFolderPicker = true
                } label: {
                    if isIndexingExternalDrive {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Indexing external drive…")
                        }
                        .foregroundStyle(Theme.accent)
                    } else {
                        Label("Add external drive folder", systemImage: "externaldrive")
                            .foregroundStyle(Theme.accent)
                    }
                }
                .disabled(isIndexingExternalDrive)
            } header: {
                SectionLabel(text: "External storage")
            } footer: {
                Text("Choose the connected SSD or a folder on it. PhotoForge indexes names only and reads file contents during transfers.")
                    .font(.system(size: 11, design: .rounded))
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
        .navigationDestination(isPresented: $showIndexedFolder) {
            if let folderToBrowse {
                BrowserView(location: .external(folderToBrowse), path: "/")
            }
        }
        .fileImporter(
            isPresented: $showExternalFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else {
                    externalFolderError = "Files did not return a folder. Choose the SSD or a folder on it, then tap Open."
                    return
                }
                isIndexingExternalDrive = true
                Task { @MainActor in
                    do {
                        folderToBrowse = try await externalFolders.add(url)
                        showIndexedFolder = true
                    } catch {
                        externalFolderError = error.localizedDescription
                    }
                    isIndexingExternalDrive = false
                }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    externalFolderError = error.localizedDescription
                }
            }
        }
        .alert("External storage unavailable",
               isPresented: Binding(get: { externalFolderError != nil },
                                    set: { if !$0 { externalFolderError = nil } })) {
            Button("OK", role: .cancel) { externalFolderError = nil }
        } message: {
            Text(externalFolderError ?? "")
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
