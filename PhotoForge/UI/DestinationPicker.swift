import SwiftUI

struct DestinationPicker: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var drives: ExternalDriveStore

    @State private var location: StorageLocation
    @State private var path: String
    @State private var folders: [RemoteItem] = []
    @State private var isLoading = false
    @State private var errorText: String?

    let isMove: Bool
    let title: String?
    let onChoose: (StorageLocation, String) -> Void

    init(initial: StorageLocation, initialPath: String,
         isMove: Bool,
         title: String? = nil,
         onChoose: @escaping (StorageLocation, String) -> Void) {
        _location = State(initialValue: initial)
        _path = State(initialValue: initialPath)
        self.isMove = isMove
        self.title = title
        self.onChoose = onChoose
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Menu {
                        Button {
                            switchLocation(.local)
                        } label: { Label(StorageLocation.local.title, systemImage: StorageLocation.local.symbol) }
                        ForEach(drives.drives) { drive in
                            Button {
                                switchLocation(.external(drive))
                            } label: { Label(drive.name, systemImage: "externaldrive") }
                        }
                        ForEach(servers.profiles) { profile in
                            Button {
                                switchLocation(.server(profile))
                            } label: {
                                Label("\(profile.displayName) · \(profile.kind.title)",
                                      systemImage: profile.kind.symbol)
                            }
                        }
                    } label: {
                        HStack {
                            Image(systemName: location.symbol)
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(location.title)
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(displayPath)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                } header: {
                    SectionLabel(text: "Destination")
                }

                Section {
                    if path != "/" && !path.isEmpty {
                        Button {
                            path = RemotePath.parent(of: path)
                            Task { await load() }
                        } label: {
                            Label("Up one level", systemImage: "arrow.up.left")
                                .foregroundStyle(Theme.textPrimary)
                        }
                    }
                    if isLoading {
                        ProgressView().tint(Theme.accent)
                    }
                    ForEach(folders) { folder in
                        Button {
                            path = folder.path
                            Task { await load() }
                        } label: {
                            HStack {
                                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                                Text(folder.name)
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                } header: {
                    SectionLabel(text: "Folders")
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.danger)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(title ?? (isMove ? "Move to" : "Copy to"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Choose") {
                        onChoose(location, path)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .task { await load() }
        }
    }

    private var displayPath: String {
        path == "/" ? "Root" : path
    }

    private func switchLocation(_ newLocation: StorageLocation) {
        location = newLocation
        switch newLocation {
        case .local: path = "/"
        case .external: path = "/"
        case .server(let profile): path = profile.basePath.isEmpty ? "/" : profile.basePath
        }
        Task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let items: [RemoteItem]
            switch location {
            case .local:
                items = try LocalStore.list(path: path, in: location)
            case .external(let drive):
                try await ExternalDriveIndex.shared.ensureIndexed(drive)
                items = try LocalStore.list(path: path, in: location)
            case .server(let profile):
                let provider = ServerStore.shared.provider(for: profile)
                try await provider.connect()
                items = try await provider.list(path: path)
            }
            folders = items.filter(\.isDirectory)
            errorText = nil
        } catch {
            folders = []
            errorText = error.localizedDescription
        }
    }
}
