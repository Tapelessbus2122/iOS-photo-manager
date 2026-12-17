import CoreImage
import CoreML
import SwiftUI
import UIKit

private struct TilePreviewSource: @unchecked Sendable {
    let image: CIImage
    let width: Int
    let height: Int
    let iso: Double
    let orientation: UInt32
    let overviewThumbnail: UIImage?
}

struct DenoiseTilePreviewView: View {
    let job: DenoiseJob

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var queue: DenoiseQueue

    @State private var model: DenoiseModel
    @State private var strength: Double
    @State private var useAutoISO: Bool
    @State private var manualISO: Double
    @State private var normalizedCenter = CGPoint(x: 0.5, y: 0.5)
    @State private var splitFraction: CGFloat = 0.5
    @State private var isHoldingOriginal = false

    private struct TilePreviewCacheKey: Equatable {
        let model: DenoiseModel
        let useAutoISO: Bool
        let manualISO: Double
        let centerX: Int
        let centerY: Int
        let useANE: Bool

        init(model: DenoiseModel, useAutoISO: Bool, manualISO: Double, center: CGPoint, useANE: Bool) {
            self.model = model
            self.useAutoISO = useAutoISO
            self.manualISO = manualISO
            self.centerX = Int((center.x * 1000).rounded())
            self.centerY = Int((center.y * 1000).rounded())
            self.useANE = useANE
        }
    }

    @State private var source: TilePreviewSource?
    @State private var previewResult: DenoiseTilePreviewResult?
    @State private var cachedPlanes: DenoiseTilePreviewPlanes?
    @State private var cachedPlanesKey: TilePreviewCacheKey?
    @State private var isRendering = false
    @State private var errorText: String?
    @State private var renderTask: Task<Void, Never>?

    private let isoPresets: [Double] = [400, 800, 1600, 3200, 6400, 12800, 25600]

    init(job: DenoiseJob) {
        self.job = job
        _model = State(initialValue: job.model)
        _strength = State(initialValue: job.settings.clampedStrength)
        _useAutoISO = State(initialValue: job.settings.isoOverride == nil)
        _manualISO = State(initialValue: job.settings.isoOverride ?? 3200)
    }

    private var currentSettings: DenoiseSettings {
        DenoiseSettings(
            strength: strength,
            isoOverride: useAutoISO ? nil : manualISO
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    tileComparisonCard
                    samplePointCard
                    tuningControlsCard
                    applyButtons
                }
                .padding(16)
                .padding(.bottom, 30)
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("1:1 Tile Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await loadRawSource()
            }
            .onChange(of: model) { _, _ in scheduleTileRender() }
            .onChange(of: strength) { _, _ in scheduleStrengthReblend() }
            .onChange(of: useAutoISO) { _, _ in scheduleTileRender() }
            .onChange(of: manualISO) { _, _ in scheduleTileRender() }
            .onChange(of: normalizedCenter) { _, _ in scheduleTileRender() }
            .onDisappear {
                renderTask?.cancel()
            }
        }
    }

    private var tileComparisonCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Pill(text: isHoldingOriginal ? "Original" : "Original | Denoised", tone: Theme.textPrimary)
                    Spacer()
                    if isRendering {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                    } else if let previewResult {
                        Pill(
                            text: "ISO \(Int(previewResult.effectiveISO.rounded())) · \(Int((strength * 100).rounded()))%",
                            tone: Theme.accent
                        )
                    }
                }

                GeometryReader { geometry in
                    let side = geometry.size.width
                    ZStack {
                        Color.black

                        if let previewResult {
                            Image(uiImage: previewResult.denoised)
                                .resizable()
                                .interpolation(.none)
                                .scaledToFit()
                                .frame(width: side, height: side)

                            if !isHoldingOriginal {
                                Image(uiImage: previewResult.original)
                                    .resizable()
                                    .interpolation(.none)
                                    .scaledToFit()
                                    .frame(width: side, height: side)
                                    .mask(alignment: .leading) {
                                        Rectangle()
                                            .frame(width: max(0, min(side, side * splitFraction)))
                                    }

                                splitHandle(side: side)
                            }
                        } else if let errorText {
                            ContentUnavailableView("Preview unavailable", systemImage: "exclamationmark.triangle", description: Text(errorText))
                        } else {
                            VStack(spacing: 10) {
                                ProgressView().tint(Theme.accent)
                                Text("Decoding RAW tile…")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .aspectRatio(1, contentMode: .fit)

                HStack {
                    Text("Drag divider to wipe · Hold button to inspect original")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("Hold Original")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(isHoldingOriginal ? Theme.accent : Theme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.surfaceRaised, in: Capsule())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in isHoldingOriginal = true }
                                .onEnded { _ in isHoldingOriginal = false }
                        )
                }
            }
        }
    }

    private func splitHandle(side: CGFloat) -> some View {
        let clampedX = max(12, min(side - 12, side * splitFraction))
        return ZStack {
            Rectangle()
                .fill(.white.opacity(0.9))
                .frame(width: 2, height: side)
                .shadow(color: .black.opacity(0.6), radius: 2)
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: "chevron.left.and.chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5)
                }
        }
        .frame(width: 44, height: side)
        .contentShape(Rectangle())
        .position(x: clampedX, y: side / 2)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard side > 0 else { return }
                    splitFraction = max(0.05, min(0.95, value.location.x / side))
                }
        )
    }

    @ViewBuilder
    private var samplePointCard: some View {
        if let thumb = source?.overviewThumbnail {
            Card(padding: 12) {
                HStack(spacing: 12) {
                    GeometryReader { geo in
                        let size = geo.size
                        ZStack {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                                .frame(width: size.width, height: size.height)
                                .clipped()

                            Circle()
                                .strokeBorder(Theme.accent, lineWidth: 2)
                                .background(Circle().fill(Theme.accent.opacity(0.25)))
                                .frame(width: 18, height: 18)
                                .position(
                                    x: normalizedCenter.x * size.width,
                                    y: normalizedCenter.y * size.height
                                )
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onEnded { value in
                                    guard size.width > 0, size.height > 0 else { return }
                                    let nx = min(max(value.location.x / size.width, 0.05), 0.95)
                                    let ny = min(max(value.location.y / size.height, 0.05), 0.95)
                                    normalizedCenter = CGPoint(x: nx, y: ny)
                                }
                        )
                    }
                    .frame(width: 112, height: 78)

                    VStack(alignment: .leading, spacing: 4) {
                        SectionLabel(text: "Sample point")
                        Text("Tap anywhere on the frame to inspect shadows, highlights, or car details at 1:1.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        if let source {
                            Text("EXIF ISO \(Int(source.iso.rounded())) · \(source.width)×\(source.height)")
                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var tuningControlsCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(text: "Denoise tuning")

                Picker("Model", selection: $model) {
                    ForEach(DenoiseModel.allCases) { item in
                        Text(item.title.replacingOccurrences(of: "TreeNet Denoise ", with: "")
                            .replacingOccurrences(of: "TreeNet Denoise", with: "Standard"))
                        .tag(item)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Strength")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("\(Int((strength * 100).rounded()))%")
                            .font(.system(size: 12, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }
                    Slider(value: $strength, in: 0...1, step: 0.05)
                        .tint(Theme.accent)
                    Text("100% applies full TreeNet denoising; 65–85% preserves natural sensor grain.")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }

                Divider().background(Theme.divider)

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Auto ISO from EXIF", isOn: $useAutoISO)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .tint(Theme.accent)

                    if !useAutoISO {
                        HStack {
                            Text("Conditioning ISO")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text("ISO \(Int(manualISO.rounded()))")
                                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }
                        Slider(value: $manualISO, in: 100...25600, step: 100)
                            .tint(Theme.accent)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(isoPresets, id: \.self) { iso in
                                    Button("ISO \(Int(iso))") {
                                        manualISO = iso
                                    }
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(abs(manualISO - iso) < 50 ? Theme.accentSoft : Theme.surfaceRaised)
                                    )
                                    .foregroundStyle(abs(manualISO - iso) < 50 ? Theme.accent : Theme.textSecondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var applyButtons: some View {
        VStack(spacing: 10) {
            Button {
                queue.updateJob(job.id, model: model, settings: currentSettings)
                dismiss()
            } label: {
                Text("Apply to This Photo")
            }
            .buttonStyle(PrimaryButtonStyle())

            Button {
                queue.applySettingsToAllQueued(model: model, settings: currentSettings)
                dismiss()
            } label: {
                Text("Apply to All Queued Photos")
            }
            .buttonStyle(SecondaryButtonStyle())
            .frame(maxWidth: .infinity)
        }
    }

    @MainActor
    private func loadRawSource() async {
        let url = job.url
        do {
            let loaded = try await Task.detached(priority: .userInitiated) { () throws -> TilePreviewSource in
                let raw = try RawDecoder.decode(url: url)
                let thumb = Thumbnails.load(url: url, maxPixel: 360)
                return TilePreviewSource(
                    image: raw.image,
                    width: raw.width,
                    height: raw.height,
                    iso: raw.iso,
                    orientation: raw.orientation,
                    overviewThumbnail: thumb
                )
            }.value
            source = loaded
            scheduleTileRender(delayNanoseconds: 0)
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func scheduleTileRender(delayNanoseconds: UInt64 = 150_000_000) {
        guard let source else { return }
        renderTask?.cancel()
        let selectedModel = model
        let autoISO = useAutoISO
        let selectedManualISO = manualISO
        let settingsSnapshot = currentSettings
        let useANE = queue.computeOnNeuralEngine
        let units: MLComputeUnits = useANE ? .cpuAndNeuralEngine : .cpuOnly
        let center = normalizedCenter
        let targetKey = TilePreviewCacheKey(
            model: selectedModel,
            useAutoISO: autoISO,
            manualISO: selectedManualISO,
            center: center,
            useANE: useANE
        )

        isRendering = true
        renderTask = Task {
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled else { return }
            do {
                let (planes, result) = try await Task.detached(priority: .userInitiated) { () throws -> (DenoiseTilePreviewPlanes, DenoiseTilePreviewResult) in
                    let mlModel = try ModelCache.shared.model(for: selectedModel, computeUnits: units)
                    let configuration = DenoiseConfiguration(
                        model: selectedModel,
                        computeUnits: units,
                        settings: settingsSnapshot
                    )
                    let denoiser = TiledDenoiser(configuration: configuration, model: mlModel)
                    let planes = try denoiser.previewTilePlanes(
                        image: source.image,
                        width: source.width,
                        height: source.height,
                        iso: source.iso,
                        exifOrientation: source.orientation,
                        normalizedCenter: center
                    )
                    let rendered = try TiledDenoiser.renderBlendedPreview(
                        planes: planes,
                        strength: settingsSnapshot.clampedStrength
                    )
                    return (planes, rendered)
                }.value
                guard !Task.isCancelled else { return }
                cachedPlanes = planes
                cachedPlanesKey = targetKey
                previewResult = result
                errorText = nil
            } catch {
                guard !Task.isCancelled else { return }
                errorText = error.localizedDescription
            }
            isRendering = false
        }
    }

    @MainActor
    private func scheduleStrengthReblend() {
        let useANE = queue.computeOnNeuralEngine
        let targetKey = TilePreviewCacheKey(
            model: model,
            useAutoISO: useAutoISO,
            manualISO: manualISO,
            center: normalizedCenter,
            useANE: useANE
        )
        guard let planes = cachedPlanes, cachedPlanesKey == targetKey else {
            scheduleTileRender()
            return
        }
        renderTask?.cancel()
        let currentStrength = currentSettings.clampedStrength
        renderTask = Task {
            try? await Task.sleep(nanoseconds: 25_000_000)
            guard !Task.isCancelled else { return }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try TiledDenoiser.renderBlendedPreview(planes: planes, strength: currentStrength)
                }.value
                guard !Task.isCancelled else { return }
                previewResult = result
                errorText = nil
            } catch {
                guard !Task.isCancelled else { return }
                errorText = error.localizedDescription
            }
        }
    }
}
