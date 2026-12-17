import ImageIO
import SwiftUI
import UIKit

struct DenoiseCompareView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case split = "Split"
        case hold = "Hold"

        var id: String { rawValue }
    }

    let originalURL: URL
    let denoisedURL: URL
    let title: String
    let modelTitle: String

    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .split
    @State private var splitFraction: CGFloat = 0.5
    @State private var isHoldingOriginal = false
    @State private var fullResolution = false

    @State private var originalImage: UIImage?
    @State private var denoisedImage: UIImage?
    @State private var isLoading = true
    @State private var errorText: String?

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private var shortModelTitle: String {
        modelTitle.replacingOccurrences(of: "TreeNet Denoise ", with: "")
            .replacingOccurrences(of: "TreeNet Denoise", with: "Standard")
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let denoisedImage, let originalImage {
                GeometryReader { geometry in
                    let size = geometry.size
                    ZStack {
                        Image(uiImage: denoisedImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: size.width, height: size.height)
                            .scaleEffect(scale)
                            .offset(offset)

                        if mode == .split {
                            Image(uiImage: originalImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: size.width, height: size.height)
                                .scaleEffect(scale)
                                .offset(offset)
                                .mask(alignment: .leading) {
                                    Rectangle()
                                        .frame(width: max(0, min(size.width, size.width * splitFraction)))
                                }

                            splitHandle(in: size)
                        } else if isHoldingOriginal {
                            Image(uiImage: originalImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: size.width, height: size.height)
                                .scaleEffect(scale)
                                .offset(offset)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(zoomAndPanGesture(in: size))
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                if mode == .hold && !isHoldingOriginal {
                                    isHoldingOriginal = true
                                }
                            }
                            .onEnded { _ in
                                if isHoldingOriginal {
                                    isHoldingOriginal = false
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            if scale > 1.05 {
                                resetZoom()
                            } else {
                                scale = 3
                                lastScale = 3
                            }
                        }
                    }
                }
            } else if isLoading {
                VStack(spacing: 12) {
                    ProgressView().tint(Theme.accent)
                    Text("Loading comparison…")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                ContentUnavailableView(
                    "Could not load images",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorText ?? "One of the files is unavailable.")
                )
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    fullResolution.toggle()
                } label: {
                    Text(fullResolution ? "1:1" : "Fit")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .accessibilityLabel(fullResolution ? "Using full resolution" : "Switch to full resolution")
            }
        }
        .task(id: fullResolution) {
            await loadImages()
        }
    }

    private func splitHandle(in size: CGSize) -> some View {
        let clampedX = max(12, min(size.width - 12, size.width * splitFraction))
        return ZStack {
            Rectangle()
                .fill(.white.opacity(0.9))
                .frame(width: 2, height: size.height)
                .shadow(color: .black.opacity(0.6), radius: 2)

            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: "chevron.left.and.chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5)
                }
                .shadow(color: .black.opacity(0.5), radius: 4)
        }
        .frame(width: 44, height: size.height)
        .contentShape(Rectangle())
        .position(x: clampedX, y: size.height / 2)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard size.width > 0 else { return }
                    splitFraction = max(0.02, min(0.98, value.location.x / size.width))
                }
        )
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if mode == .split {
                Pill(text: "Original", tone: Theme.textPrimary)
                Spacer()
                if scale > 1.05 {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            resetZoom()
                        }
                    } label: {
                        Pill(text: String(format: "%.1f× · Reset", scale), tone: Theme.accent)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("Pinch or double-tap to zoom")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Pill(text: "Denoised · \(shortModelTitle)", tone: Theme.accent)
            } else {
                Pill(text: isHoldingOriginal ? "Showing Original" : "Showing Denoised · \(shortModelTitle)",
                     tone: isHoldingOriginal ? Theme.textPrimary : Theme.accent)
                Spacer()
                if scale > 1.05 {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            resetZoom()
                        }
                    } label: {
                        Pill(text: String(format: "%.1f× · Reset", scale), tone: Theme.accent)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("Press and hold photo for original")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func zoomAndPanGesture(in size: CGSize) -> some Gesture {
        let magnify = MagnificationGesture()
            .onChanged { value in
                scale = max(1, min(8, lastScale * value))
                if scale <= 1.01 {
                    offset = .zero
                    lastOffset = .zero
                } else {
                    offset = clampedOffset(offset, in: size, scale: scale)
                }
            }
            .onEnded { _ in
                lastScale = scale
                lastOffset = offset
            }

        let pan = DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard scale > 1.01 else { return }
                let proposed = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
                offset = clampedOffset(proposed, in: size, scale: scale)
            }
            .onEnded { _ in
                lastOffset = offset
            }

        return magnify.simultaneously(with: pan)
    }

    private func clampedOffset(_ proposed: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (size.width * (scale - 1)) / 2)
        let maxY = max(0, (size.height * (scale - 1)) / 2)
        return CGSize(
            width: max(-maxX, min(maxX, proposed.width)),
            height: max(-maxY, min(maxY, proposed.height))
        )
    }

    private func resetZoom() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }

    @MainActor
    private func loadImages() async {
        isLoading = true
        defer { isLoading = false }
        let fullRes = fullResolution
        let orig = originalURL
        let denoised = denoisedURL
        do {
            let pair = try await Task.detached(priority: .userInitiated) { () throws -> (UIImage, UIImage) in
                let a = try Self.loadImage(at: orig, fullResolution: fullRes)
                let b = try Self.loadImage(at: denoised, fullResolution: fullRes)
                return (a, b)
            }.value
            guard !Task.isCancelled else { return }
            originalImage = pair.0
            denoisedImage = pair.1
            errorText = nil
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
    }

    private static func loadImage(at url: URL, fullResolution: Bool) throws -> UIImage {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if fullResolution {
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOpts as CFDictionary) as? [CFString: Any] ?? [:]
            let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOpts as CFDictionary) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return UIImage(cgImage: cgImage, scale: 1, orientation: uiImageOrientation(from: rawOrientation))
        }
        let fastOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2800,
            kCGImageSourceShouldCache: false,
        ]
        if let fastCG = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOptions as CFDictionary),
           max(fastCG.width, fastCG.height) >= 1600 {
            return UIImage(cgImage: fastCG)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2800,
            kCGImageSourceShouldCache: false,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return UIImage(cgImage: cgImage)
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
