import SwiftUI
import UniformTypeIdentifiers

private enum PhotoReviewFilter: String, CaseIterable, Identifiable, Hashable {
    case all
    case unrated
    case hideRejected
    case rated
    case keepers
    case rejected

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All photos"
        case .unrated: return "Unrated only"
        case .hideRejected: return "Hide rejected"
        case .rated: return "Rated (1★+)"
        case .keepers: return "Keepers (4★+)"
        case .rejected: return "Rejected"
        }
    }
}

struct BrowserView: View {
    @StateObject private var model: BrowserModel
    @EnvironmentObject private var transfers: TransferManager
    @EnvironmentObject private var denoiseQueue: DenoiseQueue
    @ObservedObject private var pairingPrefs = PhotoPairingPreferences.shared
    @ObservedObject private var annotationObserver = PhotoAnnotationObserver.shared
    @ObservedObject private var androidPreviewPrefs = AndroidPreviewPreferences.shared

    @State private var selection = Set<String>()
    @State private var editing = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showImporter = false
    @State private var showDateImporter = false
    @State private var showPhotoBridgeImport = false
    @State private var showAndroidPreviewHub = false
    @State private var showDestination = false
    @State private var destinationIsMove = false
    @State private var showRename = false
    @State private var renameTarget: RemoteItem?
    @State private var renameText = ""
    @State private var showBatchRename = false
    @State private var batchRenamePrefix = ""
    @State private var showCompare = false
    @State private var showBurstAssist = false
    @State private var showCleanupSheet = false
    @State private var showBatchCubeSheet = false
    @State private var showRunWorkflowSheet = false
    @State private var confirmDelete = false
    @State private var searchText = ""
    @State private var reviewFilter = PhotoReviewFilter.all
    @State private var denoiseQueueMessage: String?
    @State private var cubeImportMessage: String?
    @State private var isAddingToDenoise = false
    @State private var isImportingCube = false

    init(location: StorageLocation, path: String) {
        _model = StateObject(wrappedValue: BrowserModel(location: location, path: path))
    }

    private var selectedItems: [RemoteItem] {
        pairPoolItems.filter { selection.contains($0.id) }
    }

    private var pairPoolItems: [RemoteItem] {
        if searchText.isEmpty {
            return model.items
        }
        return Array(
            Dictionary((model.items + displayedItems).map { ($0.id, $0) },
                       uniquingKeysWith: { first, _ in first }).values
        )
    }

    private func expandedItems(_ targets: [RemoteItem]) -> [RemoteItem] {
        RawCompanionPairer.siblingItems(
            for: targets,
            in: pairPoolItems,
            enabled: pairingPrefs.groupRawCompanionPairs,
            folderPath: { RemotePath.parent(of: $0.path) },
            filename: \.name,
            isDirectory: \.isDirectory
        )
    }

    private var actionTargetItems: [RemoteItem] {
        expandedItems(selectedItems)
    }

    private var selectedDenoiseItems: [RemoteItem] {
        selectedItems.filter {
            !$0.isDirectory && ImportedFileStore.denoisableExtensions.contains($0.extensionLabel)
        }
    }

    private var selectedPhotoItems: [RemoteItem] {
        selectedItems.filter(Self.isPhoto)
    }

    private var selectedCubeItems: [RemoteItem] {
        selectedItems.filter(Self.isCubeLUT)
    }

    private var displayedItems: [RemoteItem] {
        _ = annotationObserver.revision
        let results: [RemoteItem]
        if searchText.isEmpty {
            results = model.items
        } else {
            let taggedResults = PhotoAnnotationStore.searchResults(query: searchText, in: model.location)
            if model.location.drive != nil {
                results = Dictionary((model.photoResults + taggedResults).map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first }).values
                    .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            } else {
                results = Dictionary((model.items.filter {
                    $0.name.localizedCaseInsensitiveContains(searchText)
                        || $0.path.localizedCaseInsensitiveContains(searchText)
                } + taggedResults).map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first }).values
                    .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            }
        }
        return results.filter { item in
            guard !item.isDirectory, reviewFilter != .all else { return true }
            let annotation = PhotoAnnotationStore.annotation(for: item, in: model.location)
            switch reviewFilter {
            case .all: return true
            case .unrated: return annotation.rating == 0 && !annotation.rejected
            case .hideRejected: return !annotation.rejected
            case .rated: return annotation.rating > 0
            case .keepers: return annotation.rating >= 4 && !annotation.rejected
            case .rejected: return annotation.rejected
            }
        }
    }

    private var displayedGroups: [PairedPhotoGroup<RemoteItem>] {
        RawCompanionPairer.group(
            displayedItems,
            enabled: pairingPrefs.groupRawCompanionPairs,
            folderPath: { RemotePath.parent(of: $0.path) },
            filename: \.name,
            isDirectory: \.isDirectory
        )
    }

    private var cleanupEntries: [CleanupFileEntry] {
        guard model.location.isLocalFilesystem else { return [] }
        let pool = model.items
        let rejectedKeys: Set<String> = {
            guard pairingPrefs.groupRawCompanionPairs else { return [] }
            var keys = Set<String>()
            for item in pool where !item.isDirectory {
                let annotation = PhotoAnnotationStore.annotation(for: item, in: model.location)
                if annotation.rejected && (PhotoFileFormat.isRAW(item.name) || PhotoFileFormat.isCompanion(item.name)) {
                    let key = "\(RemotePath.parent(of: item.path).lowercased())|\(PhotoFileFormat.stem(of: item.name).lowercased())"
                    keys.insert(key)
                }
            }
            return keys
        }()

        return pool.compactMap { item -> CleanupFileEntry? in
            guard !item.isDirectory,
                  let url = try? LocalStore.localURL(path: item.path, in: model.location) else {
                return nil
            }
            let annotation = PhotoAnnotationStore.annotation(for: item, in: model.location)
            let pairKey = "\(RemotePath.parent(of: item.path).lowercased())|\(PhotoFileFormat.stem(of: item.name).lowercased())"
            let isRejected = annotation.rejected || (pairingPrefs.groupRawCompanionPairs && rejectedKeys.contains(pairKey))
            return CleanupFileEntry(
                url: url,
                folderPath: RemotePath.parent(of: item.path),
                sizeBytes: item.size,
                isRejected: isRejected
            )
        }
    }

    var body: some View {
        browserList
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .overlay {
                if model.isLoading && model.items.isEmpty {
                    ProgressView().tint(Theme.accent)
                } else if !model.isLoading && displayedGroups.isEmpty {
                    ContentUnavailableView {
                        Label(searchText.isEmpty ? "Empty folder" : "No matching photos",
                              systemImage: searchText.isEmpty ? "folder" : "magnifyingglass")
                    } description: {
                        Text(searchText.isEmpty ? "Import files or create a folder." : "Try a different name or folder.")
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .searchable(text: $searchText,
                        prompt: model.location.drive == nil ? "Search this folder" : "Search photos on drive")
            .task(id: searchText) {
                await model.searchPhotos(query: searchText)
            }
            .refreshable { await model.refresh() }
            .task { await model.load() }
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
                        Task { await renameWithPairs(target, to: name) }
                    }
                    renameTarget = nil
                }
                Button("Cancel", role: .cancel) { renameTarget = nil }
            }
            .alert("Batch rename photos", isPresented: $showBatchRename) {
                TextField("Name prefix", text: $batchRenamePrefix)
                Button("Rename") {
                    let prefix = batchRenamePrefix
                    let targets = selectedItems
                    batchRenamePrefix = ""
                    Task { await batchRenameWithPairs(targets, prefix: prefix) }
                }
                Button("Cancel", role: .cancel) { batchRenamePrefix = "" }
            } message: {
                Text("Selected photos will be named prefix_001, prefix_002, and so on. File extensions are kept.")
            }
            .alert("Delete \(actionTargetItems.count) item\(actionTargetItems.count == 1 ? "" : "s")?",
                   isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    let items = actionTargetItems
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
            .alert("Denoise queue",
                   isPresented: Binding(get: { denoiseQueueMessage != nil },
                                        set: { if !$0 { denoiseQueueMessage = nil } })) {
                Button("OK", role: .cancel) { denoiseQueueMessage = nil }
            } message: {
                Text(denoiseQueueMessage ?? "")
            }
            .alert("LUT Library (.cube)",
                   isPresented: Binding(get: { cubeImportMessage != nil },
                                        set: { if !$0 { cubeImportMessage = nil } })) {
                Button("OK", role: .cancel) { cubeImportMessage = nil }
            } message: {
                Text(cubeImportMessage ?? "")
            }
            .sheet(isPresented: $showImporter) {
                DocumentPicker(multiple: true, onPick: { urls in
                    showImporter = false
                    Task { await model.importFiles(urls) }
                }, onCancel: { showImporter = false })
            }
            .sheet(isPresented: $showDateImporter) {
                DocumentPicker(multiple: true, onPick: { urls in
                    showDateImporter = false
                    Task { await model.importPhotosByCaptureDate(urls) }
                }, onCancel: { showDateImporter = false })
            }
            .sheet(isPresented: $showPhotoBridgeImport) {
                if let profile = model.location.profile {
                    PhotoBridgeImportSheet(
                        profile: profile,
                        path: model.path,
                        provider: ServerStore.shared.provider(for: profile)
                    )
                }
            }
            .sheet(isPresented: $showAndroidPreviewHub) {
                if let profile = model.location.profile {
                    AndroidPreviewHubView(profile: profile)
                }
            }
            .sheet(isPresented: $showDestination) {
                DestinationPicker(initial: model.location,
                                  initialPath: model.path,
                                  isMove: destinationIsMove) { location, path in
                    let items = actionTargetItems
                    selection.removeAll()
                    editing = false
                    transfers.transfer(items, from: model.location, to: location,
                                       destinationPath: path, move: destinationIsMove)
                }
            }
            .sheet(isPresented: $showCompare) {
                NavigationStack {
                    PhotoCompareView(
                        items: selectedItems.filter(Self.isPhoto),
                        location: model.location,
                        poolItems: pairPoolItems
                    )
                }
            }
            .sheet(isPresented: $showBatchCubeSheet) {
                let batchItems = selectedPhotoItems.map {
                    CubeBatchSourceItem(remoteItem: $0, location: model.location, poolItems: pairPoolItems)
                }
                NavigationStack {
                    BatchCubeProcessorSheet(initialItems: batchItems)
                }
            }
            .sheet(isPresented: $showRunWorkflowSheet) {
                let urls = selectedItems.compactMap { item -> URL? in
                    guard model.location.isLocalFilesystem else { return nil }
                    return try? LocalStore.localURL(path: item.path, in: model.location)
                }
                RunWorkflowSheet(
                    title: "Browser Selection",
                    inputURLs: urls
                )
            }
            .sheet(isPresented: $showBurstAssist) {
                FilesBurstAssistView(
                    items: displayedGroups.map(\.primary).filter(Self.isPhoto),
                    poolItems: pairPoolItems,
                    location: model.location
                )
            }
            .sheet(isPresented: $showCleanupSheet) {
                PhotoCleanupSheet(title: "Folder Cleanup", entries: cleanupEntries) { plan in
                    let candidatePaths = Set(plan.candidates.map { $0.url.standardizedFileURL.path })
                    let targets = model.items.filter { item in
                        guard !item.isDirectory,
                              let localURL = try? LocalStore.localURL(path: item.path, in: model.location) else {
                            return false
                        }
                        return candidatePaths.contains(localURL.standardizedFileURL.path)
                    }
                    guard !targets.isEmpty else {
                        return "No matching files remained."
                    }
                    await model.delete(targets)
                    if let errorText = model.errorText {
                        throw RemoteError.protocolError(errorText)
                    }
                    return "Removed \(targets.count) file\(targets.count == 1 ? "" : "s") (\(plan.totalBytes.byteString))."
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
            ForEach(displayedGroups) { group in
                let item = group.primary
                if !searchText.isEmpty, model.location.drive != nil, !item.isDirectory {
                    NavigationLink {
                        if Self.isVideo(item) {
                            VideoReviewView(item: item, location: model.location)
                        } else if Self.isPhoto(item) {
                            PhotoReviewPager(items: displayedGroups.map(\.primary).filter(Self.isPhoto),
                                             selectedItemID: item.id,
                                             location: model.location)
                        } else {
                            BrowserView(location: model.location, path: RemotePath.parent(of: item.path))
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            ItemRow(item: item, pairBadge: group.badgeText)
                            Text(RemotePath.parent(of: item.path))
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                } else {
                    browserRow(item, pairBadge: group.badgeText)
                }
            }
        }
    }

    @ViewBuilder
    private func browserRow(_ item: RemoteItem, pairBadge: String? = nil) -> some View {
        if item.isDirectory {
            NavigationLink {
                BrowserView(location: model.location, path: item.path)
            } label: {
                ItemRow(item: item)
            }
            .tag(item.id)
        } else if Self.isVideo(item) {
            NavigationLink {
                VideoReviewView(item: item, location: model.location)
            } label: {
                ItemRow(item: item, pairBadge: pairBadge)
            }
            .tag(item.id)
            .contextMenu {
                Button {
                    beginRename(item)
                } label: { Label("Rename", systemImage: "pencil") }
                Button(role: .destructive) {
                    let targets = expandedItems([item])
                    Task { await model.delete(targets) }
                } label: { Label("Delete", systemImage: "trash") }
            }
        } else if Self.isPhoto(item) {
            NavigationLink {
                PhotoReviewPager(items: displayedGroups.map(\.primary).filter(Self.isPhoto),
                                 selectedItemID: item.id,
                                 location: model.location)
            } label: {
                ItemRow(item: item, pairBadge: pairBadge)
            }
            .tag(item.id)
            .contextMenu {
                if ImportedFileStore.denoisableExtensions.contains(item.extensionLabel) {
                    Button {
                        addToDenoise([item])
                    } label: {
                        Label(isAddingToDenoise ? "Adding…" : "Add to Denoise",
                              systemImage: "wand.and.stars")
                    }
                    .disabled(isAddingToDenoise)
                }
                Button {
                    beginRename(item)
                } label: { Label("Rename", systemImage: "pencil") }
                Button(role: .destructive) {
                    let targets = expandedItems([item])
                    Task { await model.delete(targets) }
                } label: { Label("Delete", systemImage: "trash") }
            }
        } else if Self.isCubeLUT(item) {
            Button {
                importCubeLUTs([item])
            } label: {
                ItemRow(item: item, pairBadge: "LUT")
            }
            .buttonStyle(.plain)
            .tag(item.id)
            .contextMenu {
                Button {
                    importCubeLUTs([item])
                } label: { Label("Import to LUT Library", systemImage: "camera.filters") }
                Button {
                    beginRename(item)
                } label: { Label("Rename", systemImage: "pencil") }
                Button(role: .destructive) {
                    let targets = expandedItems([item])
                    Task { await model.delete(targets) }
                } label: { Label("Delete", systemImage: "trash") }
            }
        } else {
            ItemRow(item: item, pairBadge: pairBadge)
                .tag(item.id)
                .contextMenu {
                    Button {
                        beginRename(item)
                    } label: { Label("Rename", systemImage: "pencil") }
                    Button(role: .destructive) {
                        let targets = expandedItems([item])
                        Task { await model.delete(targets) }
                    } label: { Label("Delete", systemImage: "trash") }
                }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if let drive = model.location.drive {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    DrivePhotoView(drive: drive, path: model.path)
                } label: {
                    Image(systemName: "square.grid.3x3")
                }
                .accessibilityLabel("Photo view")
            }
        } else if let profile = model.location.profile {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    ServerPhotoView(profile: profile, path: model.path)
                } label: {
                    Image(systemName: "square.grid.3x3")
                }
                .accessibilityLabel("Photo view")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showNewFolder = true
                } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                Button {
                    showImporter = true
                } label: { Label("Import Files", systemImage: "square.and.arrow.down") }
                Button {
                    showDateImporter = true
                } label: { Label("Import by Capture Date", systemImage: "calendar.badge.plus") }
                if let profile = model.location.profile, profile.kind == .ftp {
                    if androidPreviewPrefs.isEnabled {
                        Button {
                            showAndroidPreviewHub = true
                        } label: { Label("Android Preview Hub", systemImage: "photo.on.rectangle.angled") }
                    }
                    Button {
                        showPhotoBridgeImport = true
                    } label: { Label("Import New Photos…", systemImage: "photo.badge.arrow.down") }
                }
                Picker("Photo review", selection: $reviewFilter) {
                    ForEach(PhotoReviewFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                Toggle(isOn: $pairingPrefs.groupRawCompanionPairs) {
                    Label("Group RAW + JPEG/HEIF", systemImage: "square.stack")
                }
                if model.location.isLocalFilesystem {
                    Button {
                        showBurstAssist = true
                    } label: { Label("Burst Assist & Ranking…", systemImage: "square.stack.3d.up") }
                    Button {
                        showCleanupSheet = true
                    } label: { Label("Safe Cleanup…", systemImage: "sparkles") }
                }
                Divider()
                Button {
                    editing.toggle()
                    if !editing { selection.removeAll() }
                } label: { Label(editing ? "Done" : "Select", systemImage: "checkmark.circle") }
                if editing && !selectedCubeItems.isEmpty {
                    Button {
                        importCubeLUTs(selectedCubeItems)
                    } label: {
                        Label(
                            isImportingCube
                                ? "Importing .cube…"
                                : "Import \(selectedCubeItems.count) .cube Preset\(selectedCubeItems.count == 1 ? "" : "s")",
                            systemImage: "camera.filters"
                        )
                    }
                    .disabled(isImportingCube)
                }
                if editing && !selectedPhotoItems.isEmpty {
                    Button {
                        showBatchCubeSheet = true
                    } label: {
                        Label("Apply .cube to \(selectedPhotoItems.count) Photo\(selectedPhotoItems.count == 1 ? "" : "s")…",
                              systemImage: "camera.filters")
                    }
                    Button {
                        batchRenamePrefix = ""
                        showBatchRename = true
                    } label: { Label("Batch Rename Photos", systemImage: "textformat") }
                }
                if editing && model.location.isLocalFilesystem && FeatureFlags.shared.workflowsEnabled && !selectedItems.isEmpty {
                    Button {
                        showRunWorkflowSheet = true
                    } label: {
                        Label("Run Workflow on \(selectedItems.count) Item\(selectedItems.count == 1 ? "" : "s")…",
                              systemImage: "flowchart")
                    }
                }
                if editing && !selectedDenoiseItems.isEmpty {
                    Button {
                        addToDenoise(selectedDenoiseItems)
                    } label: {
                        Label(isAddingToDenoise
                              ? "Adding to Denoise…"
                              : "Add \(selectedDenoiseItems.count) to Denoise",
                              systemImage: "wand.and.stars")
                    }
                    .disabled(isAddingToDenoise)
                }
                if editing && selectedItems.filter(Self.isPhoto).count >= 2 {
                    Button {
                        showCompare = true
                    } label: { Label("Compare \(selectedItems.filter(Self.isPhoto).count) Selected Photos", systemImage: "rectangle.split.2x1") }
                }
                Button {
                    Task { await model.refresh() }
                } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private var actionBar: some View {
        let selectedPhotoCount = selectedPhotoItems.count
        return HStack(spacing: 8) {
            if selectedPhotoCount >= 1 {
                Button {
                    showBatchCubeSheet = true
                } label: {
                    Label(".cube", systemImage: "camera.filters")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            if model.location.isLocalFilesystem && FeatureFlags.shared.workflowsEnabled && !selectedItems.isEmpty {
                Button {
                    showRunWorkflowSheet = true
                } label: {
                    Label("Workflow", systemImage: "flowchart")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            if selectedPhotoCount >= 2 {
                Button {
                    showCompare = true
                } label: {
                    Label("\(selectedPhotoCount)", systemImage: selectedPhotoCount >= 4 ? "square.grid.2x2" : "rectangle.split.2x1")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func beginRename(_ item: RemoteItem) {
        renameTarget = item
        renameText = item.name
        showRename = true
    }

    @MainActor
    private func renameWithPairs(_ target: RemoteItem, to newName: String) async {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != target.name else { return }
        let siblings = expandedItems([target]).filter { $0.id != target.id }
        await model.rename(target, to: trimmed)
        guard model.errorText == nil, !siblings.isEmpty else { return }
        let newStem = PhotoFileFormat.stem(of: trimmed)
        guard !newStem.isEmpty else { return }
        for sibling in siblings {
            let ext = URL(fileURLWithPath: sibling.name).pathExtension
            let siblingNewName = ext.isEmpty ? newStem : "\(newStem).\(ext)"
            if siblingNewName != sibling.name {
                await model.rename(sibling, to: siblingNewName)
                if model.errorText != nil { return }
            }
        }
    }

    @MainActor
    private func batchRenameWithPairs(_ selected: [RemoteItem], prefix: String) async {
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let photoTargets = selected.filter(Self.isPhoto)
        guard !photoTargets.isEmpty else { return }
        guard pairingPrefs.groupRawCompanionPairs else {
            await model.batchRenamePhotos(photoTargets, prefix: trimmed)
            return
        }
        let allTargets = expandedItems(photoTargets)
        let groups = RawCompanionPairer.group(
            allTargets,
            enabled: true,
            folderPath: { RemotePath.parent(of: $0.path) },
            filename: \.name,
            isDirectory: \.isDirectory
        )
        for (index, group) in groups.enumerated() {
            let baseName = "\(trimmed)_\(String(format: "%03d", index + 1))"
            for item in group.allItems {
                let ext = URL(fileURLWithPath: item.name).pathExtension
                let newName = ext.isEmpty ? baseName : "\(baseName).\(ext)"
                if newName != item.name {
                    await model.rename(item, to: newName)
                    if model.errorText != nil { return }
                }
            }
        }
    }

    @MainActor
    private func addToDenoise(_ items: [RemoteItem]) {
        guard !isAddingToDenoise else { return }
        let targets = items.filter {
            !$0.isDirectory && ImportedFileStore.denoisableExtensions.contains($0.extensionLabel)
        }
        guard !targets.isEmpty else { return }

        isAddingToDenoise = true
        Task {
            defer {
                isAddingToDenoise = false
                model.statusText = nil
            }
            do {
                var copiedURLs: [URL] = []
                var failures: [String] = []

                switch model.location {
                case .local:
                    let sourceURLs = try targets.map {
                        try LocalStore.localURL(path: $0.path, in: .local)
                    }
                    let result = await Task.detached(priority: .userInitiated) {
                        var copied: [URL] = []
                        var errs: [String] = []
                        for (item, sourceURL) in zip(targets, sourceURLs) {
                            do {
                                copied.append(try ImportedFileStore.copy(url: sourceURL))
                            } catch {
                                errs.append("\(item.name): \(error.localizedDescription)")
                            }
                        }
                        return (copied, errs)
                    }.value
                    copiedURLs = result.0
                    failures = result.1

                case .external(let drive):
                    _ = try ExternalDriveStore.shared.beginAccess(drive)
                    defer { ExternalDriveStore.shared.endAccess(drive) }
                    let sourceURLs = try targets.map {
                        try LocalStore.localURL(path: $0.path, in: model.location)
                    }
                    let result = await Task.detached(priority: .userInitiated) {
                        var copied: [URL] = []
                        var errs: [String] = []
                        for (item, sourceURL) in zip(targets, sourceURLs) {
                            do {
                                copied.append(try ImportedFileStore.copy(url: sourceURL))
                            } catch {
                                errs.append("\(item.name): \(error.localizedDescription)")
                            }
                        }
                        return (copied, errs)
                    }.value
                    copiedURLs = result.0
                    failures = result.1

                case .server(let profile):
                    let provider = ServerStore.shared.provider(for: profile)
                    try await provider.connect()
                    for (index, item) in targets.enumerated() {
                        model.statusText = "Downloading \(index + 1) of \(targets.count) for Denoise: \(item.name)"
                        let tempURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("PhotoForge-DenoiseDL-\(UUID().uuidString)")
                            .appendingPathExtension(item.extensionLabel.lowercased())
                        do {
                            try await provider.download(path: item.path, to: tempURL) { _ in }
                            let destination = LocalStore.unique(ImportedFileStore.inbox.appendingPathComponent(item.name))
                            try FileManager.default.moveItem(at: tempURL, to: destination)
                            copiedURLs.append(destination)
                        } catch {
                            try? FileManager.default.removeItem(at: tempURL)
                            failures.append("\(item.name): \(error.localizedDescription)")
                        }
                    }
                }

                if !copiedURLs.isEmpty {
                    denoiseQueue.add(urls: copiedURLs)
                    selection.removeAll()
                    editing = false
                }
                if failures.isEmpty {
                    denoiseQueueMessage = "Added \(copiedURLs.count) file\(copiedURLs.count == 1 ? "" : "s") to the Denoise queue."
                } else {
                    let addedCount = copiedURLs.count
                    let addedText = addedCount == 0
                        ? "No files were added."
                        : "Added \(addedCount) file\(addedCount == 1 ? "" : "s")."
                    let failureLines = failures.prefix(4).joined(separator: "\n")
                    let remainingCount = failures.count - min(failures.count, 4)
                    let remainingText = remainingCount == 0 ? "" : "\nAnd \(remainingCount) more."
                    denoiseQueueMessage = "\(addedText)\nCould not queue:\n\(failureLines)\(remainingText)"
                }
            } catch {
                denoiseQueueMessage = "Could not add files to Denoise: \(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func importCubeLUTs(_ targets: [RemoteItem]) {
        guard !isImportingCube else { return }
        let cubes = targets.filter(Self.isCubeLUT)
        guard !cubes.isEmpty else { return }

        isImportingCube = true
        Task {
            defer {
                isImportingCube = false
                model.statusText = nil
            }
            var importedNames: [String] = []
            var failures: [String] = []

            do {
                switch model.location {
                case .local:
                    for item in cubes {
                        do {
                            let sourceURL = try LocalStore.localURL(path: item.path, in: .local)
                            let preset = try CubeLUTLibrary.shared.importCube(from: sourceURL)
                            importedNames.append(preset.name)
                        } catch {
                            failures.append("\(item.name): \(error.localizedDescription)")
                        }
                    }

                case .external(let drive):
                    _ = try ExternalDriveStore.shared.beginAccess(drive)
                    defer { ExternalDriveStore.shared.endAccess(drive) }
                    for item in cubes {
                        do {
                            let sourceURL = try LocalStore.localURL(path: item.path, in: .external(drive))
                            let preset = try CubeLUTLibrary.shared.importCube(from: sourceURL)
                            importedNames.append(preset.name)
                        } catch {
                            failures.append("\(item.name): \(error.localizedDescription)")
                        }
                    }

                case .server(let profile):
                    let provider = ServerStore.shared.provider(for: profile)
                    try await provider.connect()
                    for (index, item) in cubes.enumerated() {
                        model.statusText = "Downloading LUT \(index + 1) of \(cubes.count): \(item.name)"
                        let tempURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("PhotoForge-CubeDL-\(UUID().uuidString).cube")
                        defer { try? FileManager.default.removeItem(at: tempURL) }
                        do {
                            try await provider.download(path: item.path, to: tempURL) { _ in }
                            let data = try Data(contentsOf: tempURL)
                            let preset = try CubeLUTLibrary.shared.importCube(data: data, filename: item.name)
                            importedNames.append(preset.name)
                        } catch {
                            failures.append("\(item.name): \(error.localizedDescription)")
                        }
                    }
                }

                if !importedNames.isEmpty {
                    selection.removeAll()
                    editing = false
                }
                if failures.isEmpty {
                    if importedNames.count == 1, let single = importedNames.first {
                        cubeImportMessage = "Imported “\(single)” into LUT Library (.cube)."
                    } else {
                        cubeImportMessage = "Imported \(importedNames.count) .cube presets into LUT Library."
                    }
                } else {
                    let prefix = importedNames.isEmpty ? "" : "Imported \(importedNames.count) preset\(importedNames.count == 1 ? "" : "s").\n\n"
                    cubeImportMessage = prefix + failures.prefix(4).joined(separator: "\n")
                }
            } catch {
                cubeImportMessage = "Could not import .cube preset: \(error.localizedDescription)"
            }
        }
    }

    private static func isPhoto(_ item: RemoteItem) -> Bool {
        ["DNG", "CR2", "CR3", "NEF", "ARW", "RAF", "ORF", "RW2",
         "TIF", "TIFF", "JPG", "JPEG", "HEIC", "HEIF", "HIF", "PNG"].contains(item.extensionLabel)
    }

    private static func isVideo(_ item: RemoteItem) -> Bool {
        !item.isDirectory
            && FeatureFlags.isVideoSupportEnabled
            && PhotoFileFormat.videoExtensionsUpper.contains(item.extensionLabel)
    }

    private static func isCubeLUT(_ item: RemoteItem) -> Bool {
        !item.isDirectory && item.extensionLabel == "CUBE"
    }
}

struct ItemRow: View {
    let item: RemoteItem
    var pairBadge: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.isDirectory ? "folder.fill" : iconName)
                .font(.system(size: 17))
                .foregroundStyle(item.isDirectory ? Theme.accent : Theme.textSecondary)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let pairBadge {
                        Pill(text: pairBadge, tone: Theme.accent)
                    }
                }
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
        case "JPG", "JPEG", "HEIC", "HEIF", "HIF", "PNG":
            return "photo"
        case "CUBE":
            return "camera.filters"
        case "MP4", "MOV", "M4V", "MTS", "M2TS":
            return "video"
        default:
            return "doc"
        }
    }
}
