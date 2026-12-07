import ImageIO
import PhotosUI
import SwiftUI
import UIKit

struct CubeBatchSourceItem: Identifiable {
    enum SourceKind {
        case localURL(URL)
        case remote(item: RemoteItem, location: StorageLocation)
    }

    let id: String
    let title: String
    let fileExtension: String
    let sourceKind: SourceKind
    let remoteItem: RemoteItem?
    let location: StorageLocation?
    let poolItems: [RemoteItem]

    init(remoteItem: RemoteItem, location: StorageLocation, poolItems: [RemoteItem] = []) {
        self.id = "\(location.id)|\(remoteItem.id)"
        self.title = remoteItem.name
        self.fileExtension = remoteItem.extensionLabel
        self.sourceKind = .remote(item: remoteItem, location: location)
        self.remoteItem = remoteItem
        self.location = location
        self.poolItems = poolItems
    }

    init(localURL: URL, title: String? = nil) {
        self.id = "url|\(localURL.standardizedFileURL.path)"
        self.title = title ?? localURL.lastPathComponent
        self.fileExtension = localURL.pathExtension.uppercased()
        self.sourceKind = .localURL(localURL)
        self.remoteItem = nil
        self.location = nil
        self.poolItems = []
    }

    init(motorsportPhoto: MotorsportPhoto, poolItems: [RemoteItem] = []) {
        let remote = RemoteItem(
            name: motorsportPhoto.url.lastPathComponent,
            path: motorsportPhoto.url.path,
            isDirectory: false,
            size: 0,
            modified: motorsportPhoto.captureDate
        )
        self.id = "ms|\(motorsportPhoto.id)"
        self.title = motorsportPhoto.url.lastPathComponent
        self.fileExtension = motorsportPhoto.url.pathExtension.uppercased()
        self.sourceKind = .remote(item: remote, location: .local)
        self.remoteItem = remote
        self.location = .local
        self.poolItems = poolItems
    }
}

struct BatchCubeProcessorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared
    @ObservedObject private var pairingPrefs = PhotoPairingPreferences.shared

    let onCompleted: (() -> Void)?

    @State private var items: [CubeBatchSourceItem]
    @State private var ownedTemporaryURLs: [URL] = []

    @State private var selectedLUTID: String?
    @State private var lutIntensity: Double = 1.0
    @State private var includeExistingEdits: Bool = true
    @State private var exportOptions: PhotoExportOptions = CubeLUTLibrary.shared.defaultExportOptions
    @State private var destination: PhotoExportTarget = .filesExports

    @State private var sampleBaseImage: UIImage?
    @State private var sampleGradedImage: UIImage?
    @State private var isHoldingOriginal = false
    @State private var isLoadingPreview = false
    @State private var previewTask: Task<Void, Never>?

    @State private var isProcessing = false
    @State private var processingCancelled = false
    @State private var processedCount = 0
    @State private var currentItemName = ""

    @State private var showLUTLibraryPicker = false
    @State private var showDestinationPicker = false
    @State private var showFilesPicker = false
    @State private var selectedPhotoPickerItems: [PhotosPickerItem] = []
    @State private var shareURLs: [URL] = []
    @State private var showShareSheet = false
    @State private var resultTitle = "Batch .cube Processing"
    @State private var resultMessage: String?

    init(
        initialItems: [CubeBatchSourceItem] = [],
        initialLUTID: String? = nil,
        onCompleted: (() -> Void)? = nil
    ) {
        _items = State(initialValue: initialItems)
        let defaultLUT = initialLUTID ?? CubeLUTLibrary.shared.allPresets.first?.id
        _selectedLUTID = State(initialValue: defaultLUT)
        self.onCompleted = onCompleted
    }

    private var annotatableCount: Int {
        items.filter { $0.remoteItem != nil && $0.location != nil }.count
    }

    private var selectedPresetName: String {
        guard let selectedLUTID else { return "None" }
        return lutLibrary.preset(id: selectedLUTID)?.name ?? "Custom LUT"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sourceSection
                if !items.isEmpty {
                    previewSection
                    lutControlsSection
                    exportSettingsSection
                    actionsSection
                }
            }
            .padding(16)
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle(items.count == 1 ? "Process with .cube" : "Batch .cube Processor")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(isProcessing ? "Cancel Run" : "Close") {
                    if isProcessing {
                        processingCancelled = true
                    } else {
                        dismiss()
                    }
                }
            }
        }
        .sheet(isPresented: $showLUTLibraryPicker) {
            NavigationStack {
                CubeLUTLibraryView(sampleImage: sampleBaseImage) { chosen in
                    selectedLUTID = chosen.id
                }
            }
        }
        .sheet(isPresented: $showDestinationPicker) {
            DestinationPicker(
                initial: .local,
                initialPath: "/",
                isMove: false,
                title: "Export Destination"
            ) { location, path in
                destination = .folder(location: location, path: path)
            }
        }
        .sheet(isPresented: $showFilesPicker) {
            DocumentPicker(multiple: true, onPick: { urls in
                showFilesPicker = false
                appendPickedFiles(urls)
            }, onCancel: {
                showFilesPicker = false
            })
        }
        .sheet(isPresented: $showShareSheet, onDismiss: {
            for url in shareURLs {
                try? FileManager.default.removeItem(at: url)
            }
            shareURLs.removeAll()
        }) {
            if !shareURLs.isEmpty {
                ShareSheet(items: shareURLs)
            }
        }
        .onChange(of: selectedPhotoPickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task { await appendPhotosPickerItems(newItems) }
        }
        .onChange(of: selectedLUTID) { _, _ in
            schedulePreviewRender()
        }
        .onChange(of: lutIntensity) { _, _ in
            schedulePreviewRender()
        }
        .onChange(of: includeExistingEdits) { _, _ in
            schedulePreviewRender()
        }
        .task(id: items.first?.id) {
            await loadSamplePreview()
        }
        .onDisappear {
            previewTask?.cancel()
            cleanupOwnedTemporaries()
        }
        .alert(resultTitle, isPresented: Binding(
            get: { resultMessage != nil },
            set: { if !$0 { resultMessage = nil } }
        )) {
            Button("OK", role: .cancel) { resultMessage = nil }
        } message: {
            Text(resultMessage ?? "")
        }
    }

    // MARK: - Sections

    private var sourceSection: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel(text: "Selected Photos (\(items.count))")
                    Spacer()
                    Menu {
                        Button {
                            showFilesPicker = true
                        } label: {
                            Label("Add from Files", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Label("Add Files", systemImage: "plus.circle")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(isProcessing)

                    PhotosPicker(selection: $selectedPhotoPickerItems, maxSelectionCount: 25, matching: .images) {
                        Label("Photos", systemImage: "photo.badge.plus")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(isProcessing)
                }

                if items.isEmpty {
                    Text("Add one or more photos (RAW, DNG, JPEG, HEIF, PNG, TIFF) to preview and apply a .cube LUT.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Text(items.prefix(3).map(\.title).joined(separator: ", ")
                         + (items.count > 3 ? " +\(items.count - 3) more" : ""))
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
        }
    }

    private var previewSection: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel(text: "Live Look Preview")
                    Spacer()
                    if let first = items.first {
                        Text(first.title)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }

                ZStack(alignment: .bottomTrailing) {
                    if let image = isHoldingOriginal ? sampleBaseImage : (sampleGradedImage ?? sampleBaseImage) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .frame(maxHeight: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else if isLoadingPreview {
                        ProgressView("Loading preview…")
                            .frame(maxWidth: .infinity)
                            .frame(height: 180)
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.surfaceRaised)
                            .frame(height: 160)
                            .overlay(
                                Text("Preview unavailable until processing")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            )
                    }

                    if sampleBaseImage != nil {
                        Text(isHoldingOriginal ? "Original" : "Hold Before")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(isHoldingOriginal ? Theme.accent : .white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(8)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { _ in isHoldingOriginal = true }
                                    .onEnded { _ in isHoldingOriginal = false }
                            )
                    }
                }
            }
        }
    }

    private var lutControlsSection: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: ".cube Preset")
                    Spacer()
                    Pill(text: selectedPresetName, tone: selectedLUTID == nil ? Theme.textSecondary : Theme.accent)
                    Button("Library…") {
                        showLUTLibraryPicker = true
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                }

                CubeLUTPreviewStrip(
                    selectedLUTID: $selectedLUTID,
                    sampleImage: sampleBaseImage,
                    cacheKey: items.first?.id ?? "empty",
                    onOpenLibrary: { showLUTLibraryPicker = true }
                )

                if selectedLUTID != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("LUT Intensity")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Text("\(Int((lutIntensity * 100).rounded()))%")
                                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }
                        Slider(value: $lutIntensity, in: 0...1, step: 0.05)
                            .tint(Theme.accent)
                    }
                }

                if annotatableCount > 0 {
                    Toggle("Include saved Exposure, WB & Crop edits", isOn: $includeExistingEdits)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                }
            }
        }
    }

    private var exportSettingsSection: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Export Format & Destination")

                Picker("Format", selection: $exportOptions.format) {
                    ForEach(PhotoExportFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .pickerStyle(.segmented)

                if exportOptions.format.supportsQuality {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Quality")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                            Spacer()
                            Text("\(Int((exportOptions.quality * 100).rounded()))%")
                                .font(.system(size: 12, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }
                        Slider(value: $exportOptions.quality, in: 0.5...1.0, step: 0.02)
                            .tint(Theme.accent)
                    }
                }

                HStack {
                    Text("Resize Long Edge")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                    Spacer()
                    Picker("Resize", selection: $exportOptions.resize) {
                        ForEach(PhotoExportResizePreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .labelsHidden()
                }

                Toggle("Preserve EXIF & GPS Metadata", isOn: $exportOptions.preserveMetadata)
                    .font(.system(size: 13, weight: .medium, design: .rounded))

                Divider().background(Theme.divider)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Destination")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                        Text(destination.title)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                    }
                    Spacer()
                    Menu("Change") {
                        Button {
                            destination = .filesExports
                        } label: {
                            Label("Files → Exports", systemImage: "folder.badge.plus")
                        }
                        Button {
                            showDestinationPicker = true
                        } label: {
                            Label("Choose Folder, Drive or NAS…", systemImage: "externaldrive.badge.plus")
                        }
                        Button {
                            destination = .photoLibrary
                        } label: {
                            Label("Apple Photos", systemImage: "photo.badge.plus")
                        }
                        if items.count <= 8 {
                            Button {
                                destination = .share
                            } label: {
                                Label("Share Sheet", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                }
            }
        }
    }

    private var actionsSection: some View {
        VStack(spacing: 10) {
            if isProcessing {
                Card(padding: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: Double(processedCount), total: Double(max(1, items.count)))
                            .tint(Theme.accent)
                        HStack {
                            Text("Processed \(processedCount) of \(items.count)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                            Spacer()
                            Text(currentItemName)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                        Button("Cancel Remaining") {
                            processingCancelled = true
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.danger)
                    }
                }
            } else {
                Button {
                    Task { await runBatchExport() }
                } label: {
                    Label(
                        "Process & Export \(items.count) Photo\(items.count == 1 ? "" : "s")",
                        systemImage: "square.and.arrow.down.on.square"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(selectedLUTID == nil && !includeExistingEdits)

                if annotatableCount > 0 {
                    Button {
                        applyNonDestructively()
                    } label: {
                        Label(
                            selectedLUTID == nil
                                ? "Clear .cube Look on \(annotatableCount) Photo\(annotatableCount == 1 ? "" : "s")"
                                : "Apply Non-Destructively to \(annotatableCount) Photo\(annotatableCount == 1 ? "" : "s")",
                            systemImage: "camera.filters"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    // MARK: - Actions

    @MainActor
    private func loadSamplePreview() async {
        guard let first = items.first else {
            sampleBaseImage = nil
            sampleGradedImage = nil
            return
        }
        isLoadingPreview = true
        defer { isLoadingPreview = false }
        do {
            let localURL: URL
            var tempToCleanup: URL?
            var externalDrive: ExternalDrive?
            switch first.sourceKind {
            case .localURL(let url):
                localURL = url
            case .remote(let remoteItem, let location):
                switch location {
                case .local:
                    localURL = try LocalStore.localURL(path: remoteItem.path, in: .local)
                case .external(let drive):
                    _ = try ExternalDriveStore.shared.beginAccess(drive)
                    externalDrive = drive
                    localURL = try LocalStore.localURL(path: remoteItem.path, in: .external(drive))
                case .server(let profile):
                    let temp = FileManager.default.temporaryDirectory
                        .appendingPathComponent("PhotoForge-BatchPreview-\(UUID().uuidString)")
                        .appendingPathExtension(first.fileExtension.lowercased())
                    let provider = ServerStore.shared.provider(for: profile)
                    try await provider.connect()
                    try await provider.download(path: remoteItem.path, to: temp) { _ in }
                    localURL = temp
                    tempToCleanup = temp
                }
            }
            defer {
                if let tempToCleanup {
                    try? FileManager.default.removeItem(at: tempToCleanup)
                }
                if let externalDrive {
                    ExternalDriveStore.shared.endAccess(externalDrive)
                }
            }

            let thumb = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithURL(localURL as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1200,
                ]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else {
                    return nil
                }
                return UIImage(cgImage: cg)
            }.value
            sampleBaseImage = thumb
            schedulePreviewRender()
        } catch {
            sampleBaseImage = nil
            sampleGradedImage = nil
        }
    }

    @MainActor
    private func schedulePreviewRender() {
        previewTask?.cancel()
        guard let sampleBaseImage else {
            sampleGradedImage = nil
            return
        }
        var adjustments: PhotoAdjustments
        if includeExistingEdits,
           let first = items.first,
           let remote = first.remoteItem,
           let loc = first.location {
            adjustments = PhotoAnnotationStore.annotation(for: remote, in: loc).adjustments ?? PhotoAdjustments()
        } else {
            adjustments = PhotoAdjustments()
        }
        adjustments.lutID = selectedLUTID
        adjustments.lutIntensity = lutIntensity

        if adjustments.isIdentity {
            sampleGradedImage = sampleBaseImage
            return
        }

        let snapshot = adjustments
        let resolvedCube = selectedLUTID.flatMap { lutLibrary.preparedCube(for: $0) }
        previewTask = Task {
            let rendered = await Task.detached(priority: .userInitiated) {
                PhotoAdjustmentRenderer.renderPreview(snapshot, baseImage: sampleBaseImage, lutCube: resolvedCube)
            }.value
            guard !Task.isCancelled else { return }
            sampleGradedImage = rendered ?? sampleBaseImage
        }
    }

    @MainActor
    private func applyNonDestructively() {
        let groupedByLocation = Dictionary(grouping: items.compactMap { entry -> (StorageLocation, RemoteItem, [RemoteItem])? in
            guard let item = entry.remoteItem, let location = entry.location else { return nil }
            return (location, item, entry.poolItems)
        }, by: { $0.0.id })

        var updatedPhotos = 0
        do {
            for (_, entries) in groupedByLocation {
                guard let location = entries.first?.0 else { continue }
                var updatesByID: [String: (item: RemoteItem, annotation: PhotoAnnotation)] = [:]
                for (_, item, pool) in entries {
                    let targetItems: [RemoteItem]
                    if pairingPrefs.groupRawCompanionPairs && !pool.isEmpty {
                        targetItems = RawCompanionPairer.siblingItems(
                            for: [item],
                            in: pool,
                            enabled: true,
                            folderPath: { RemotePath.parent(of: $0.path) },
                            filename: \.name,
                            isDirectory: \.isDirectory
                        )
                    } else {
                        targetItems = [item]
                    }

                    for target in targetItems {
                        var current = PhotoAnnotationStore.annotation(for: target, in: location)
                        var adj = includeExistingEdits ? (current.adjustments ?? PhotoAdjustments()) : PhotoAdjustments()
                        adj.lutID = selectedLUTID
                        adj.lutIntensity = lutIntensity
                        current.adjustments = adj.isIdentity ? nil : adj
                        updatesByID[target.id] = (item: target, annotation: current)
                    }
                    updatedPhotos += 1
                }
                let batch = Array(updatesByID.values)
                try PhotoAnnotationStore.save(batch, in: location)
            }
            resultTitle = ".cube Preset Applied"
            if let selectedLUTID {
                resultMessage = "Saved “\(selectedPresetName)” (\(Int((lutIntensity * 100).rounded()))%) non-destructively to \(updatedPhotos) photo\(updatedPhotos == 1 ? "" : "s")."
            } else {
                resultMessage = "Cleared .cube preset on \(updatedPhotos) photo\(updatedPhotos == 1 ? "" : "s")."
            }
            onCompleted?()
        } catch {
            resultTitle = "Could Not Apply Preset"
            resultMessage = error.localizedDescription
        }
    }

    @MainActor
    private func runBatchExport() async {
        guard !isProcessing else { return }
        lutLibrary.defaultExportOptions = exportOptions

        isProcessing = true
        processingCancelled = false
        processedCount = 0
        currentItemName = ""
        defer { isProcessing = false }

        let chosenOptions = exportOptions
        let chosenDestination = destination
        let lutIDSnapshot = selectedLUTID
        let lutIntensitySnapshot = lutIntensity
        let lutNameSnapshot = lutIDSnapshot.flatMap { lutLibrary.preset(id: $0)?.name }
        let preparedCube = lutIDSnapshot.flatMap { lutLibrary.preparedCube(for: $0) }
        let keepEdits = includeExistingEdits

        var succeeded = 0
        var failures: [String] = []
        var collectedShareURLs: [URL] = []

        for entry in items {
            if processingCancelled { break }
            currentItemName = entry.title

            var adjustments: PhotoAdjustments
            if keepEdits, let remote = entry.remoteItem, let loc = entry.location {
                adjustments = PhotoAnnotationStore.annotation(for: remote, in: loc).adjustments ?? PhotoAdjustments()
            } else {
                adjustments = PhotoAdjustments()
            }
            adjustments.lutID = lutIDSnapshot
            adjustments.lutIntensity = lutIntensitySnapshot

            let outFilename = PhotoAdjustmentRenderer.suggestedExportFilename(
                sourceName: entry.title,
                adjustments: adjustments,
                lutName: lutNameSnapshot,
                format: chosenOptions.format
            )

            let renderTempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-BatchOut-\(UUID().uuidString)")
                .appendingPathExtension(chosenOptions.format.fileExtension)
            var downloadedSourceURL: URL?
            var activeDrive: ExternalDrive?

            do {
                let sourceURL: URL
                switch entry.sourceKind {
                case .localURL(let url):
                    sourceURL = url
                case .remote(let remoteItem, let location):
                    switch location {
                    case .local:
                        sourceURL = try LocalStore.localURL(path: remoteItem.path, in: .local)
                    case .external(let drive):
                        _ = try ExternalDriveStore.shared.beginAccess(drive)
                        activeDrive = drive
                        sourceURL = try LocalStore.localURL(path: remoteItem.path, in: .external(drive))
                    case .server(let profile):
                        let tempDL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("PhotoForge-BatchSrc-\(UUID().uuidString)")
                            .appendingPathExtension(entry.fileExtension.lowercased())
                        let provider = ServerStore.shared.provider(for: profile)
                        try await provider.connect()
                        try await provider.download(path: remoteItem.path, to: tempDL) { _ in }
                        sourceURL = tempDL
                        downloadedSourceURL = tempDL
                    }
                }

                try await Task.detached(priority: .userInitiated) {
                    try PhotoAdjustmentRenderer.exportAdjustedImage(
                        from: sourceURL,
                        adjustments: adjustments,
                        options: chosenOptions,
                        lutCube: preparedCube,
                        to: renderTempURL
                    )
                }.value

                let delivered = try await PhotoExportDelivery.deliverFile(
                    at: renderTempURL,
                    preferredFilename: outFilename,
                    to: chosenDestination
                )
                if case .share = chosenDestination, let shareURL = delivered.deliveredURL {
                    collectedShareURLs.append(shareURL)
                }
                succeeded += 1
            } catch {
                failures.append("\(entry.title): \(error.localizedDescription)")
            }

            if let activeDrive {
                ExternalDriveStore.shared.endAccess(activeDrive)
            }
            if let downloadedSourceURL {
                try? FileManager.default.removeItem(at: downloadedSourceURL)
            }
            try? FileManager.default.removeItem(at: renderTempURL)
            processedCount += 1
        }

        if !collectedShareURLs.isEmpty {
            shareURLs = collectedShareURLs
            showShareSheet = true
        }

        if processingCancelled {
            resultTitle = "Batch Export Cancelled"
            resultMessage = "Exported \(succeeded) of \(items.count) photo\(items.count == 1 ? "" : "s") before cancellation."
        } else if failures.isEmpty {
            resultTitle = "Export Complete"
            resultMessage = "Exported \(succeeded) \(chosenOptions.format.title) photo\(succeeded == 1 ? "" : "s") to \(chosenDestination.title)."
            onCompleted?()
        } else {
            resultTitle = "Export Finished With Issues"
            let prefix = succeeded > 0 ? "Exported \(succeeded) photo\(succeeded == 1 ? "" : "s").\n\n" : ""
            resultMessage = prefix + failures.prefix(4).joined(separator: "\n")
        }
    }

    private func appendPickedFiles(_ urls: [URL]) {
        for url in urls {
            ownedTemporaryURLs.append(url)
            items.append(CubeBatchSourceItem(localURL: url))
        }
    }

    @MainActor
    private func appendPhotosPickerItems(_ picked: [PhotosPickerItem]) async {
        for item in picked {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-Picked-\(UUID().uuidString)")
                    .appendingPathExtension(ext)
                if (try? data.write(to: tempURL, options: .atomic)) != nil {
                    ownedTemporaryURLs.append(tempURL)
                    items.append(CubeBatchSourceItem(localURL: tempURL, title: "Photo_\(items.count + 1).\(ext)"))
                }
            }
        }
        selectedPhotoPickerItems.removeAll()
    }

    private func cleanupOwnedTemporaries() {
        for url in ownedTemporaryURLs {
            try? FileManager.default.removeItem(at: url)
        }
        ownedTemporaryURLs.removeAll()
    }
}
