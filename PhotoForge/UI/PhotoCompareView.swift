import ImageIO
import SwiftUI
import UIKit

struct PhotoCompareView: View {
    let items: [RemoteItem]
    let location: StorageLocation
    var title: String = "Compare photos"

    @Environment(\.dismiss) private var dismiss

    @State private var sharedScale: CGFloat = 1
    @State private var sharedLastScale: CGFloat = 1
    @State private var sharedOffset: CGSize = .zero
    @State private var sharedLastOffset: CGSize = .zero
    @State private var syncZoom = true
    @State private var fullResolution = false
    @State private var showHistogram = false
    @State private var showClipping = false
    @State private var showFocusPeaking = false
    @State private var showDetails = true
    @State private var sideBySideOverride: Bool?
    @State private var autoSideBySide = false
    @State private var resetTrigger = 0

    private var effectiveSideBySide: Bool {
        sideBySideOverride ?? autoSideBySide
    }

    var body: some View {
        GeometryReader { geometry in
            let isSideBySide = effectiveSideBySide
            let visibleItems = items.count > 2 ? Array(items.prefix(2)) : items

            Group {
                if visibleItems.isEmpty {
                    ContentUnavailableView(
                        "No photos to compare",
                        systemImage: "rectangle.split.2x1",
                        description: Text("Select two photos to compare them side by side.")
                    )
                } else if isSideBySide {
                    HStack(spacing: 6) {
                        ForEach(visibleItems) { item in
                            pane(for: item)
                        }
                    }
                    .padding(8)
                } else {
                    VStack(spacing: 6) {
                        ForEach(visibleItems) { item in
                            pane(for: item)
                        }
                    }
                    .padding(8)
                }
            }
            .onAppear {
                autoSideBySide = geometry.size.width >= geometry.size.height
            }
            .onChange(of: geometry.size) { _, newSize in
                autoSideBySide = newSize.width >= newSize.height
            }
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    sideBySideOverride = !effectiveSideBySide
                } label: {
                    Image(systemName: effectiveSideBySide ? "rectangle.split.1x2" : "rectangle.split.2x1")
                }
                .accessibilityLabel("Toggle split orientation")

                Button {
                    syncZoom.toggle()
                } label: {
                    Image(systemName: syncZoom ? "lock.fill" : "lock.open")
                        .foregroundStyle(syncZoom ? Theme.accent : Theme.textSecondary)
                }
                .accessibilityLabel(syncZoom ? "Unlock zoom and pan" : "Sync zoom and pan")

                Button {
                    fullResolution.toggle()
                    if fullResolution && sharedScale < 1.5 {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            sharedScale = 3
                            sharedLastScale = 3
                        }
                    }
                } label: {
                    Text(fullResolution ? "1:1" : "Fit")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(fullResolution ? Theme.accent : Theme.textPrimary)
                }
                .accessibilityLabel(fullResolution ? "Full resolution 1:1 enabled" : "Switch to 1:1 full resolution")

                Button {
                    showDetails.toggle()
                } label: {
                    Image(systemName: showDetails ? "info.circle.fill" : "info.circle")
                        .foregroundStyle(showDetails ? Theme.accent : Theme.textSecondary)
                }
                .accessibilityLabel("Toggle EXIF details")
            }
        }
    }

    private func pane(for item: RemoteItem) -> some View {
        PhotoComparePane(
            item: item,
            location: location,
            sharedScale: $sharedScale,
            sharedLastScale: $sharedLastScale,
            sharedOffset: $sharedOffset,
            sharedLastOffset: $sharedLastOffset,
            syncZoom: syncZoom,
            fullResolution: fullResolution,
            showHistogram: showHistogram,
            showClipping: showClipping,
            showFocusPeaking: showFocusPeaking,
            showDetails: showDetails,
            resetTrigger: resetTrigger
        )
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            PhotoOverlayControlsBar(
                showHistogram: $showHistogram,
                showClipping: $showClipping,
                showFocusPeaking: $showFocusPeaking
            )

            if sharedScale > 1.05 || !syncZoom {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        sharedScale = 1
                        sharedLastScale = 1
                        sharedOffset = .zero
                        sharedLastOffset = .zero
                        resetTrigger += 1
                    }
                } label: {
                    Pill(
                        text: sharedScale > 1.05 ? String(format: "%.1f× · Reset", sharedScale) : "Reset",
                        tone: Theme.accent
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}

private struct PhotoComparePane: View {
    let item: RemoteItem
    let location: StorageLocation
    @Binding var sharedScale: CGFloat
    @Binding var sharedLastScale: CGFloat
    @Binding var sharedOffset: CGSize
    @Binding var sharedLastOffset: CGSize
    let syncZoom: Bool
    let fullResolution: Bool
    let showHistogram: Bool
    let showClipping: Bool
    let showFocusPeaking: Bool
    let showDetails: Bool
    let resetTrigger: Int

    @State private var image: UIImage?
    @State private var exifSummary = ""
    @State private var errorText: String?
    @State private var isLoading = true
    @State private var cachedRemoteURL: URL?

    @State private var analysis: PhotoAnalysisResult?
    @State private var isAnalyzing = false

    @State private var localScale: CGFloat = 1
    @State private var localLastScale: CGFloat = 1
    @State private var localOffset: CGSize = .zero
    @State private var localLastOffset: CGSize = .zero

    private var activeScale: CGFloat {
        syncZoom ? sharedScale : localScale
    }

    private var activeOffset: CGSize {
        syncZoom ? sharedOffset : localOffset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.name)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if activeScale > 1.05 {
                    Text(String(format: "%.1f×", activeScale))
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
                if isAnalyzing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.accent)
                }
            }

            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    Color.black.opacity(0.4)

                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .overlay {
                                if showClipping, let clipping = analysis?.clippingOverlay {
                                    Image(uiImage: clipping)
                                        .resizable()
                                        .scaledToFit()
                                        .allowsHitTesting(false)
                                }
                            }
                            .overlay {
                                if showFocusPeaking, let peaking = analysis?.focusPeakingOverlay {
                                    Image(uiImage: peaking)
                                        .resizable()
                                        .scaledToFit()
                                        .allowsHitTesting(false)
                                }
                            }
                            .frame(width: size.width, height: size.height)
                            .scaleEffect(activeScale)
                            .offset(activeOffset)
                    } else if isLoading {
                        ProgressView().tint(Theme.accent)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(Theme.textSecondary)
                            if let errorText {
                                Text(errorText)
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(Theme.danger)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 8)
                            }
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .gesture(zoomAndPanGesture(in: size))
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        toggleDoubleTapZoom()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if showDetails && !exifSummary.isEmpty {
                Text(exifSummary)
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            if showHistogram, let histogram = analysis?.histogram {
                RGBHistogramView(histogram: histogram, compact: true)
            }
        }
        .padding(8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: fullResolution) {
            await load()
        }
        .onChange(of: syncZoom) { _, nowSynced in
            if !nowSynced {
                localScale = sharedScale
                localLastScale = sharedLastScale
                localOffset = sharedOffset
                localLastOffset = sharedLastOffset
            }
        }
        .onChange(of: resetTrigger) { _, _ in
            localScale = 1
            localLastScale = 1
            localOffset = .zero
            localLastOffset = .zero
        }
        .onChange(of: showHistogram) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showClipping) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showFocusPeaking) { _, _ in ensureAnalysisIfNeeded() }
        .onDisappear {
            if let cachedRemoteURL {
                try? FileManager.default.removeItem(at: cachedRemoteURL)
                self.cachedRemoteURL = nil
            }
        }
    }

    private func zoomAndPanGesture(in size: CGSize) -> some Gesture {
        let magnify = MagnificationGesture()
            .onChanged { value in
                let base = syncZoom ? sharedLastScale : localLastScale
                let nextScale = max(1, min(8, base * value))
                let currentOffset = syncZoom ? sharedOffset : localOffset
                let nextOffset = nextScale <= 1.01 ? .zero : clampedOffset(currentOffset, in: size, scale: nextScale)
                if syncZoom {
                    sharedScale = nextScale
                    sharedOffset = nextOffset
                    if nextScale <= 1.01 { sharedLastOffset = .zero }
                } else {
                    localScale = nextScale
                    localOffset = nextOffset
                    if nextScale <= 1.01 { localLastOffset = .zero }
                }
            }
            .onEnded { _ in
                if syncZoom {
                    sharedLastScale = sharedScale
                    sharedLastOffset = sharedOffset
                } else {
                    localLastScale = localScale
                    localLastOffset = localOffset
                }
            }

        let pan = DragGesture(minimumDistance: 4)
            .onChanged { value in
                let scale = syncZoom ? sharedScale : localScale
                guard scale > 1.01 else { return }
                let baseOffset = syncZoom ? sharedLastOffset : localLastOffset
                let proposed = CGSize(
                    width: baseOffset.width + value.translation.width,
                    height: baseOffset.height + value.translation.height
                )
                let clamped = clampedOffset(proposed, in: size, scale: scale)
                if syncZoom {
                    sharedOffset = clamped
                } else {
                    localOffset = clamped
                }
            }
            .onEnded { _ in
                if syncZoom {
                    sharedLastOffset = sharedOffset
                } else {
                    localLastOffset = localOffset
                }
            }

        return magnify.simultaneously(with: pan)
    }

    private func toggleDoubleTapZoom() {
        let current = syncZoom ? sharedScale : localScale
        if current > 1.05 {
            if syncZoom {
                sharedScale = 1
                sharedLastScale = 1
                sharedOffset = .zero
                sharedLastOffset = .zero
            } else {
                localScale = 1
                localLastScale = 1
                localOffset = .zero
                localLastOffset = .zero
            }
        } else {
            if syncZoom {
                sharedScale = 3
                sharedLastScale = 3
            } else {
                localScale = 3
                localLastScale = 3
            }
        }
    }

    private func clampedOffset(_ proposed: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (size.width * (scale - 1)) / 2)
        let maxY = max(0, (size.height * (scale - 1)) / 2)
        return CGSize(
            width: max(-maxX, min(maxX, proposed.width)),
            height: max(-maxY, min(maxY, proposed.height))
        )
    }

    @MainActor
    private func ensureAnalysisIfNeeded() {
        guard showHistogram || showClipping || showFocusPeaking else { return }
        guard analysis == nil, !isAnalyzing, let currentImage = image else { return }
        isAnalyzing = true
        Task {
            let result = await PhotoImageAnalyzer.analyze(currentImage)
            analysis = result
            isAnalyzing = false
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let fullRes = fullResolution
        do {
            let loaded: (UIImage, String)
            switch location {
            case .local:
                let url = try LocalStore.localURL(path: item.path, in: location)
                loaded = try await Self.preview(url, fullResolution: fullRes)
            case .external(let drive):
                _ = try ExternalDriveStore.shared.beginAccess(drive)
                defer { ExternalDriveStore.shared.endAccess(drive) }
                let url = try LocalStore.localURL(path: item.path, in: location)
                loaded = try await Self.preview(url, fullResolution: fullRes)
            case .server(let profile):
                let fileURL: URL
                if let cachedRemoteURL, FileManager.default.fileExists(atPath: cachedRemoteURL.path) {
                    fileURL = cachedRemoteURL
                } else {
                    let temporary = FileManager.default.temporaryDirectory
                        .appendingPathComponent("PhotoForge-compare-\(UUID().uuidString)")
                        .appendingPathExtension(item.extensionLabel.lowercased())
                    let provider = ServerStore.shared.provider(for: profile)
                    try await provider.connect()
                    try await provider.download(path: item.path, to: temporary) { _ in }
                    cachedRemoteURL = temporary
                    fileURL = temporary
                }
                loaded = try await Self.preview(fileURL, fullResolution: fullRes)
            }
            guard !Task.isCancelled else { return }
            image = loaded.0
            exifSummary = loaded.1
            errorText = nil
            ensureAnalysisIfNeeded()
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
    }

    private static func preview(_ url: URL, fullResolution: Bool) async throws -> (UIImage, String) {
        try await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw CocoaError(.fileReadCorruptFile)
            }

            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]

            let resultImage: UIImage
            if fullResolution {
                let rawOrientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
                guard let fullCG = CGImageSourceCreateImageAtIndex(
                    source,
                    0,
                    [kCGImageSourceShouldCache: false] as CFDictionary
                ) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                resultImage = UIImage(cgImage: fullCG, scale: 1, orientation: uiImageOrientation(from: rawOrientation))
            } else {
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                    source,
                    0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1800
                    ] as CFDictionary
                ) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                resultImage = UIImage(cgImage: thumbnail)
            }

            var parts: [String] = []
            if let exposure = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, exposure > 0 {
                if exposure < 1 {
                    let denom = max(1, Int((1.0 / exposure).rounded()))
                    parts.append("1/\(denom)s")
                } else {
                    parts.append(String(format: "%.1fs", exposure))
                }
            }
            if let fNumber = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue, fNumber > 0 {
                parts.append(String(format: "f/%.1f", fNumber).replacingOccurrences(of: ".0", with: ""))
            }
            if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue, iso > 0 {
                parts.append("ISO \(iso)")
            }
            if let focal = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue, focal > 0 {
                parts.append("\(Int(focal.rounded()))mm")
            }

            return (resultImage, parts.joined(separator: " · "))
        }.value
    }

    private static func uiImageOrientation(from exifOrientation: UInt32) -> UIImage.Orientation {
        switch exifOrientation {
        case 2: return .upMirrored
        case 3: return .down
        case 4: return .downMirrored
        case 5: return .leftMirrored
        case 6: return .right
        case 7: return .rightMirrored
        case 8: return .left
        default: return .up
        }
    }
}
