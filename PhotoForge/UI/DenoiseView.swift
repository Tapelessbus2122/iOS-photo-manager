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
    @State private var showImporter = false
    @State private var showDestinationPicker = false
    @State private var compareJob: DenoiseJob?
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var exportURL: URL?
    @State private var showExporter = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                modelPicker
                destinationPicker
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

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                showImporter = true
            } label: {
                Label("Add RAW files", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle())
            .frame(maxWidth: .infinity)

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
                        Text("Add RAW files, choose a model, then start the batch. Exports land in Files → Exports; use Save to Files to copy a DNG to another location.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            ForEach(queue.jobs) { job in
                JobRow(job: job,
                       onCompare: {
                           compareJob = job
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
}

private struct JobRow: View {
    let job: DenoiseJob
    let onCompare: () -> Void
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
                        }
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    statusBadge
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
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            Button(action: onCompare) {
                                Label("Compare", systemImage: "slider.horizontal.below.rectangle")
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
            if job.status == .finished {
                Button("Before / After Compare") { onCompare() }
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
