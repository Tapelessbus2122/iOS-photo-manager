import SwiftUI
import UniformTypeIdentifiers

struct BrowserView: View {
    @StateObject private var model: BrowserModel
    @EnvironmentObject private var transfers: TransferManager

    @State private var selection = Set<String>()
    @State private var editing = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showImporter = false
    @State private var showDestination = false
    @State private var destinationIsMove = false
    @State private var showRename = false
    @State private var renameTarget: RemoteItem?
    @State private var renameText = ""
    @State private var confirmDelete = false

    init(location: StorageLocation, path: String) {
        _model = StateObject(wrappedValue: BrowserModel(location: location, path: path))
    }

    private var selectedItems: [RemoteItem] {
        model.items.filter { selection.contains($0.id) }
    }

    var body: some View {
        browserList
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .overlay {
                if model.isLoading && model.items.isEmpty {
                    ProgressView().tint(Theme.accent)
                } else if !model.isLoading && model.items.isEmpty {
                    ContentUnavailableView {
                        Label("Empty folder", systemImage: "folder")
                    } description: {
                        Text("Import files or create a folder.")
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .refreshable { await model.refresh() }
            .task { await model.load() }
            .onChange(of: transfers.completionRevision) { _, _ in
                if case .external = model.location {
                    Task { await model.load() }
                }
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom) {
                if editing && !selection.isEmpty {
                    actionBar
                }
            }
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .animation(.easeInOut(duration: 0.18), value: editing)
            .alert("New folder", isPresented: $showNewFolder) {
                TextField("Name", text: $newFolderName)
                Button("Create") {
                    let name = newFolderName
                    newFolderName = ""
                    Task { await model.createFolder(named: name) }
                }
                Button("Cancel", role: .cancel) { newFolderName = "" }
            }
            .alert("Rename", isPresented: $showRename) {
                TextField("Name", text: $renameText)
                Button("Rename") {
                    if let target = renameTarget {
                        let name = renameText
                        Task { await model.rename(target, to: name) }
                    }
                    renameTarget = nil
                }
                Button("Cancel", role: .cancel) { renameTarget = nil }
            }
            .alert("Delete \(selectedItems.count) item\(selectedItems.count == 1 ? "" : "s")?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    let items = selectedItems
                    selection.removeAll()
                    Task { await model.delete(items) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Something went wrong",
                   isPresented: Binding(get: { model.errorText != nil },
                                        set: { if !$0 { model.errorText = nil } })) {
                Button("OK", role: .cancel) { model.errorText = nil }
            } message: {
                Text(model.errorText ?? "")
            }
            .sheet(isPresented: $showImporter) {
                DocumentPicker(multiple: true, onPick: { urls in
                    showImporter = false
                    Task { await model.importFiles(urls) }
                }, onCancel: { showImporter = false })
            }
            .sheet(isPresented: $showDestination) {
                DestinationPicker(initial: model.location,
                                  initialPath: model.path,
                                  isMove: destinationIsMove) { location, path in
                    let items = selectedItems
                    selection.removeAll()
                    editing = false
                    transfers.transfer(items, from: model.location, to: location,
                                       destinationPath: path, move: destinationIsMove)
                }
            }
    }

    private var browserList: some View {
        List(selection: $selection) {
            if let status = model.statusText {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text(status)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            ForEach(model.items) { item in
                browserRow(item)
            }
        }
    }

    @ViewBuilder
    private func browserRow(_ item: RemoteItem) -> some View {
        if item.isDirectory {
            NavigationLink {
                BrowserView(location: model.location, path: item.path)
            } label: {
                ItemRow(item: item)
            }
            .tag(item.id)
        } else {
            ItemRow(item: item)
                .tag(item.id)
                .contextMenu {
                    Button {
                        beginRename(item)
                    } label: { Label("Rename", systemImage: "pencil") }
                    Button(role: .destructive) {
                        Task { await model.delete([item]) }
                    } label: { Label("Delete", systemImage: "trash") }
                }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showNewFolder = true
                } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                Button {
                    showImporter = true
                } label: { Label("Import Files", systemImage: "square.and.arrow.down") }
                Divider()
                Button {
                    editing.toggle()
                    if !editing { selection.removeAll() }
                } label: { Label(editing ? "Done" : "Select", systemImage: "checkmark.circle") }
                Button {
                    Task { await model.refresh() }
                } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                destinationIsMove = false
                showDestination = true
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(SecondaryButtonStyle())

            Button {
                destinationIsMove = true
                showDestination = true
            } label: {
                Label("Move", systemImage: "arrow.turn.down.right")
            }
            .buttonStyle(SecondaryButtonStyle())

            Button {
                confirmDelete = true
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(Theme.danger)
                    .padding(.vertical, 11)
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceRaised))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func beginRename(_ item: RemoteItem) {
        renameTarget = item
        renameText = item.name
        showRename = true
    }
}

struct ItemRow: View {
    let item: RemoteItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.isDirectory ? "folder.fill" : iconName)
                .font(.system(size: 17))
                .foregroundStyle(item.isDirectory ? Theme.accent : Theme.textSecondary)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !item.isDirectory {
                        Text(item.size.byteString)
                    } else {
                        Text("Folder")
                    }
                    if let modified = item.modified {
                        Text("·")
                        Text(modified.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .font(.system(size: 11, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var iconName: String {
        switch item.extensionLabel {
        case "DNG", "CR2", "CR3", "NEF", "ARW", "RAF", "ORF", "RW2", "TIF", "TIFF":
            return "camera.aperture"
        case "JPG", "JPEG", "HEIC", "PNG":
            return "photo"
        case "MP4", "MOV":
            return "video"
        default:
            return "doc"
        }
    }
}
