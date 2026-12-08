import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

enum Thumbnails {
    private static let cache = NSCache<NSString, UIImage>()

    static func clearCache() {
        cache.removeAllObjects()
    }

    static func load(url: URL, maxPixel: CGFloat = 240) -> UIImage? {
        if let cached = cache.object(forKey: url.path as NSString) { return cached }
        if PhotoFileFormat.isVideo(url.lastPathComponent) {
            if let frame = VideoToolkit.generateThumbnailSync(url: url, maxPixel: maxPixel) {
                cache.setObject(frame, forKey: url.path as NSString)
                return frame
            }
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let uiImage = UIImage(cgImage: image)
        cache.setObject(uiImage, forKey: url.path as NSString)
        return uiImage
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DenoiseView: View {
    @EnvironmentObject private var queue: DenoiseQueue
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared
    @State private var showImporter = false
    @State private var showDestinationPicker = false
    @State private var showPostLUTPicker = false
    @State private var compareJob: DenoiseJob?
    @State private var previewJob: DenoiseJob?
    @State private var cubeProcessJob: DenoiseJob?
    @State private var workflowJob: DenoiseJob?
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var isImportingPhotos = false
    @State private var photosImportAlert: String?
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var exportURL: URL?
    @State private var showExporter = false

    private let isoPresets: [Double] = [400, 800, 1600, 3200, 6400, 12800]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                modelPicker
                tuningSection
                destinationPicker
                postDenoiseLUTSection
                actions
                jobs
            }
            .padding(16)
            .padding(.bottom, 40)
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle("Denoise")
        .tint(appearance.accentColor)
        .toolbar {
            AppSettingsToolbar()
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    BrowserView(location: .local, path: LocalStore.exports.path)
                } label: {
                    Image(systemName: "folder")
                }
            }
        }
        .sheet(isPresented: $showImporter) {
            DocumentPicker(multiple: true, onPick: { urls in
                showImporter = false
                Task {
                    let copied = await Task.detached(priority: .userInitiated) {
                        ImportedFileStore.copy(urls: urls)
                    }.value
                    queue.add(urls: copied)
                }
            }, onCancel: { showImporter = false })
        }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                ShareSheet(items: [shareURL])
            }
        }
        .sheet(isPresented: $showExporter) {
            if let exportURL {
                DocumentExporter(documentURL: exportURL) {
                    showExporter = false
                    self.exportURL = nil
                }
            }
        }
        .sheet(isPresented: $showDestinationPicker) {
            DestinationPicker(
                initial: queue.exportDestination.location,
                initialPath: queue.exportDestination.isDefaultLocal ? "/" : queue.exportDestination.path,
                isMove: false,
                title: "Export destination"
            ) { location, path in
                queue.exportDestination = DenoiseExportDestination(location: location, path: path)
            }
        }
        .sheet(isPresented: $showPostLUTPicker) {
            NavigationStack {
                CubeLUTLibraryView { preset in
                    queue.postLUTSettings.lutID = preset.id
                }
            }
        }
        .sheet(item: $previewJob) { job in
            DenoiseTilePreviewView(job: job)
        }
        .sheet(item: $cubeProcessJob) { job in
            if let outputURL = job.outputURL {
                NavigationStack {
                    BatchCubeProcessorSheet(
                        initialItems: [CubeBatchSourceItem(localURL: outputURL, title: "\(job.title)_denoised.dng")]
                    )
                }
            }
        }
        .sheet(item: $workflowJob) { job in
            if let outputURL = job.outputURL {
                RunWorkflowSheet(title: job.title, inputURLs: [outputURL])
            }
        }
        .fullScreenCover(item: $compareJob) { job in
            if let outputURL = job.outputURL {
                NavigationStack {
                    DenoiseCompareView(
                        originalURL: job.url,
                        denoisedURL: outputURL,
                        title: job.title,
                        modelTitle: job.model.title
                    )
                }
            }
        }
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            selectedPhotoItems = []
            Task { await importFromPhotos(items) }
        }
        .onChange(of: queue.postLUTSettings.isEnabled) { _, enabled in
            if enabled && queue.postLUTSettings.lutID == nil {
                queue.postLUTSettings.lutID = lutLibrary.allPresets.first?.id
            }
        }
        .alert("Photos Import",
               isPresented: Binding(get: { photosImportAlert != nil },
                                    set: { if !$0 { photosImportAlert = nil } })) {
            Button("OK", role: .cancel) { photosImportAlert = nil }
        } message: {
            Text(photosImportAlert ?? "")
        }
    }

    private var header: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.accent)
                    Text("TreeNet denoise")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                }
                Text("RAW files are decoded to linear Rec.2020, denoised in 256 px tiles with a 64 px overlap, then written back as uncompressed 16-bit linear DNG files.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Pill(text: "16-bit DNG", tone: Theme.accent)
                    Pill(text: "Batch", tone: Theme.textSecondary)
                    Pill(text: "On-device", tone: Theme.success)
                }
            }
        }
    }

    private var modelPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Model")
            VStack(spacing: 8) {
                ForEach(DenoiseModel.allCases) { model in
                    Button {
                        queue.selectedModel = model
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: queue.selectedModel == model ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(queue.selectedModel == model ? Theme.accent : Theme.textSecondary)
                                .font(.system(size: 18))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.title)
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(model.summary)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 6)
                            speedBars(model.speed)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(queue.selectedModel == model ? Theme.accentSoft : Theme.surface)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func speedBars(_ speed: Int) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { level in
                RoundedRectangle(cornerRadius: 1)
                    .fill(level <= speed ? Theme.accent : Theme.divider)
                    .frame(width: 3, height: CGFloat(4 + level * 3))
            }
        }
    }

    private var tuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Tuning")
                Spacer()
                if !queue.settings.isDefault {
                    Button("Reset") {
                        queue.settings = DenoiseSettings()
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .disabled(queue.isRunning)
                }
            }

            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Denoise strength")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Text("\(Int((queue.settings.clampedStrength * 100).rounded()))%")
                                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }
                        Slider(value: $queue.settings.strength, in: 0...1, step: 0.05)
                            .tint(Theme.accent)
                            .disabled(queue.isRunning)
                        Text("Lower strength blends back original detail and natural sensor grain.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Divider().background(Theme.divider)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("ISO conditioning")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Menu {
                                Button("Auto (from EXIF)") {
                                    queue.settings.isoOverride = nil
                                }
                                Divider()
                                ForEach(isoPresets, id: \.self) { iso in
                                    Button("ISO \(Int(iso))") {
                                        queue.settings.isoOverride = iso
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(queue.settings.isoOverride.map { "ISO \(Int($0.rounded()))" } ?? "Auto (EXIF)")
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 10))
                                }
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                            }
                            .disabled(queue.isRunning)
                        }

                        if let override = queue.settings.isoOverride {
                            Slider(
                                value: Binding(
                                    get: { override },
                                    set: { queue.settings.isoOverride = $0 }
                                ),
                                in: 100...25600,
                                step: 100
                            )
                            .tint(Theme.accent)
                            .disabled(queue.isRunning)
                        }
                    }
                }
            }
        }
    }

    private var destinationPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Export destination")
                Spacer()
                if !queue.exportDestination.isDefaultLocal {
                    Button("Reset") {
                        queue.exportDestination = .defaultLocal
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .disabled(queue.isRunning)
                }
            }

            Card(padding: 12) {
                HStack(spacing: 12) {
                    Image(systemName: queue.exportDestination.location.symbol)
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surfaceRaised))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(queue.exportDestination.displayTitle)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(queue.exportDestination.isDefaultLocal
                             ? "Default local folder · preserves EXIF, GPS, and XMP"
                             : "Uploads denoised DNG and XMP sidecar after processing")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 6)

                    Button("Change") {
                        showDestinationPicker = true
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .disabled(queue.isRunning)
                }
            }
        }
    }

    private var postDenoiseLUTSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Post-denoise .cube look")

            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Also export .cube-graded copy", isOn: $queue.postLUTSettings.isEnabled)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .disabled(queue.isRunning)

                    if queue.postLUTSettings.isEnabled {
                        Divider().background(Theme.divider)

                        HStack {
                            Text("Preset")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                            Spacer()
                            Button {
                                showPostLUTPicker = true
                            } label: {
                                HStack(spacing: 4) {
                                    Text(queue.postLUTSettings.lutID.flatMap { lutLibrary.preset(id: $0)?.name } ?? "Choose Preset…")
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                            .disabled(queue.isRunning)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("LUT Intensity")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                Spacer()
                                Text("\(Int((queue.postLUTSettings.intensity * 100).rounded()))%")
                                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.accent)
                            }
                            Slider(value: $queue.postLUTSettings.intensity, in: 0...1, step: 0.05)
                                .tint(Theme.accent)
                                .disabled(queue.isRunning)
                        }

                        Picker("Format", selection: $queue.postLUTSettings.exportOptions.format) {
                            ForEach(PhotoExportFormat.allCases) { format in
                                Text(format.title).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(queue.isRunning)

                        if queue.postLUTSettings.exportOptions.format.supportsQuality {
                            HStack {
                                Text("Quality: \(Int((queue.postLUTSettings.exportOptions.quality * 100).rounded()))%")
                                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                                Slider(value: $queue.postLUTSettings.exportOptions.quality, in: 0.5...1.0, step: 0.02)
                                    .tint(Theme.accent)
                                    .disabled(queue.isRunning)
                            }
                        }

                        HStack {
                            Text("Resize")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                            Spacer()
                            Picker("Resize", selection: $queue.postLUTSettings.exportOptions.resize) {
                                ForEach(PhotoExportResizePreset.allCases) { preset in
                                    Text(preset.title).tag(preset)
                                }
                            }
                            .labelsHidden()
                            .disabled(queue.isRunning)
                        }

                        Toggle("Also save graded copy to Photos", isOn: $queue.postLUTSettings.alsoSaveToPhotos)
                            .font(.system(size: 12, design: .rounded))
                            .disabled(queue.isRunning)

                        Text("Keeps your 16-bit Linear DNG untouched and writes a separate .cube-graded copy alongside it.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Text("Optional — keeps every Denoise output as an ungraded 16-bit Linear DNG unless enabled.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    showImporter = true
                } label: {
                    Label("Add from Files", systemImage: "folder.badge.plus")
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)

                PhotosPicker(
                    selection: $selectedPhotoItems,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Label(isImportingPhotos ? "Importing…" : "Add from Photos", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)
                .disabled(isImportingPhotos)
            }

            HStack(spacing: 10) {
                Button {
                    queue.start()
                } label: {
                    Text(queue.isRunning ? "Working…" : "Start batch")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(queue.pendingCount == 0 || queue.isRunning)
                .opacity(queue.pendingCount == 0 || queue.isRunning ? 0.5 : 1)

                if queue.isRunning {
                    Button {
                        queue.cancelAll()
                    } label: {
                        Text("Cancel")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }

            Toggle(isOn: $queue.computeOnNeuralEngine) {
                Text("Prefer Neural Engine")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            .toggleStyle(.switch)
        }
    }

    private var jobs: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Queue")
                Spacer()
                if !queue.jobs.isEmpty {
                    Button("Clear finished") { queue.clearFinished() }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if queue.jobs.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Nothing queued")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Add RAW files from Files, Photos, External Drives, or NAS servers, tune strength/ISO or inspect a 1:1 tile preview, then start the batch.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            ForEach(queue.jobs) { job in
                JobRow(job: job,
                       onPreview: {
                           previewJob = job
                       },
                       onCompare: {
                           compareJob = job
                       },
                       onProcessCube: {
                           cubeProcessJob = job
                       },
                       onRunWorkflow: {
                           workflowJob = job
                       },
                       onShare: {
                           shareURL = job.outputURL
                           showShare = true
                       },
                       onExportToFiles: {
                           exportURL = job.outputURL
                           showExporter = true
                       },
                       onRemove: { queue.remove(job) })
            }
        }
    }

    @MainActor
    private func importFromPhotos(_ items: [PhotosPickerItem]) async {
        isImportingPhotos = true
        defer { isImportingPhotos = false }

        let identifiers = items.compactMap(\.itemIdentifier)
        var added = 0
        var skippedNonRAW = 0
        var failures: [String] = []

        if !identifiers.isEmpty {
            let result = await queue.importFromPhotos(identifiers: identifiers)
            added += result.added
            skippedNonRAW += result.skippedNonRAW
            failures.append(contentsOf: result.failures)
        }

        let itemsWithoutID = items.filter { $0.itemIdentifier == nil }
        for item in itemsWithoutID {
            let rawType = item.supportedContentTypes.first { $0.conforms(to: .rawImage) }
            guard let rawType else {
                skippedNonRAW += 1
                continue
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    skippedNonRAW += 1
                    continue
                }
                let ext = rawType.preferredFilenameExtension ?? "dng"
                let destination = LocalStore.unique(
                    ImportedFileStore.inbox.appendingPathComponent("photos-\(UUID().uuidString.prefix(6)).\(ext)")
                )
                try data.write(to: destination, options: .atomic)
                queue.add(urls: [destination])
                added += 1
            } catch {
                failures.append(error.localizedDescription)
            }
        }

        if skippedNonRAW > 0 || !failures.isEmpty {
            var parts: [String] = []
            if added > 0 {
                parts.append("Queued \(added) RAW photo\(added == 1 ? "" : "s").")
            }
            if skippedNonRAW > 0 {
                parts.append("Skipped \(skippedNonRAW) non-RAW item\(skippedNonRAW == 1 ? "" : "s") (Denoise requires DNG/RAW files).")
            }
            if !failures.isEmpty {
                parts.append(failures.prefix(3).joined(separator: "\n"))
            }
            photosImportAlert = parts.joined(separator: "\n")
        }
    }
}

private struct JobRow: View {
    let job: DenoiseJob
    let onPreview: () -> Void
    let onCompare: () -> Void
    let onProcessCube: () -> Void
    let onRunWorkflow: () -> Void
    let onShare: () -> Void
    let onExportToFiles: () -> Void
    let onRemove: () -> Void

    @EnvironmentObject private var queue: DenoiseQueue
    @State private var thumbnail: UIImage?

    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Group {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "camera.aperture")
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surfaceRaised))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.title)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(job.fileExtension)
                            Text("·")
                            Text(job.model.title.replacingOccurrences(of: "TreeNet Denoise", with: "TreeNet"))
                            if job.settings.clampedStrength < 0.999 {
                                Text("·")
                                Text("\(Int((job.settings.clampedStrength * 100).rounded()))%")
                            }
                            if let iso = job.settings.isoOverride {
                                Text("·")
                                Text("ISO \(Int(iso.rounded()))")
                            }
                        }
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    statusBadge
                }

                if job.status == .queued {
                    Button(action: onPreview) {
                        Label("Preview 1:1 & Tune", systemImage: "slider.horizontal.below.rectangle")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(queue.isRunning)
                }

                if job.status == .running {
                    ProgressView(value: job.progress)
                        .tint(Theme.accent)
                }

                if job.status == .finished {
                    if let summary = job.exportedDestinationSummary {
                        Text(summary)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.success)
                            .lineLimit(2)
                    }
                    if let gradedSummary = job.gradedDestinationSummary {
                        Text(gradedSummary)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(gradedSummary.contains("failed") ? .orange : Theme.accent)
                            .lineLimit(2)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            Button(action: onCompare) {
                                Label("Compare", systemImage: "slider.horizontal.below.rectangle")
                            }
                            if job.outputURL != nil {
                                Button(action: onProcessCube) {
                                    Label("Process with .cube", systemImage: "camera.filters")
                                }
                                if FeatureFlags.shared.workflowsEnabled {
                                    Button(action: onRunWorkflow) {
                                        Label("Workflow", systemImage: "flowchart")
                                    }
                                }
                            }
                            Button {
                                queue.exportToPhotoLibrary(job)
                            } label: {
                                Label("Save to Photos", systemImage: "photo.badge.plus")
                            }
                            Button(action: onShare) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            Button(action: onExportToFiles) {
                                Label("Save to Files", systemImage: "folder.badge.plus")
                            }
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                    }
                }

                if !job.message.isEmpty {
                    Text(job.message)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.danger)
                }
            }
        }
        .contextMenu {
            if job.status == .queued && !queue.isRunning {
                Button("Preview 1:1 & Tune") { onPreview() }
            }
            if job.status == .finished {
                Button("Before / After Compare") { onCompare() }
                if job.outputURL != nil {
                    Button("Process with .cube…") { onProcessCube() }
                    if FeatureFlags.shared.workflowsEnabled {
                        Button("Run Workflow…") { onRunWorkflow() }
                    }
                }
                Button("Save to Photos") { queue.exportToPhotoLibrary(job) }
                Button("Share") { onShare() }
                Button("Save to Files") { onExportToFiles() }
            }
            Button("Remove", role: .destructive) { onRemove() }
        }
        .task {
            thumbnail = await Task.detached(priority: .utility) {
                Thumbnails.load(url: job.url)
            }.value
        }
    }

    private var statusBadge: some View {
        Group {
            switch job.status {
            case .queued: Pill(text: "Queued")
            case .running: Pill(text: "\(Int(job.progress * 100))%", tone: Theme.accent)
            case .finished: Pill(text: "Done", tone: Theme.success)
            case .failed: Pill(text: "Failed", tone: Theme.danger)
            case .cancelled: Pill(text: "Cancelled", tone: Theme.textSecondary)
            }
        }
    }
}
