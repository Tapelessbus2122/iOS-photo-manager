import SwiftUI

struct PhotoAdjustmentsPanel: View {
    @Binding var adjustments: PhotoAdjustments
    let imageAspectRatio: Double?
    let previewBaseImage: UIImage?
    let cacheKey: String
    let isExporting: Bool
    let onExportJPEG: (AdjustedJPEGDestination) -> Void
    let onExportWithOptions: (() -> Void)?

    @ObservedObject private var clipboard = PhotoAdjustmentClipboard.shared
    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared
    @State private var showLUTPicker = false
    @State private var showToneCurve = false

    init(
        adjustments: Binding<PhotoAdjustments>,
        imageAspectRatio: Double?,
        previewBaseImage: UIImage? = nil,
        cacheKey: String = "",
        isExporting: Bool,
        onExportJPEG: @escaping (AdjustedJPEGDestination) -> Void,
        onExportWithOptions: (() -> Void)? = nil
    ) {
        _adjustments = adjustments
        self.imageAspectRatio = imageAspectRatio
        self.previewBaseImage = previewBaseImage
        self.cacheKey = cacheKey
        self.isExporting = isExporting
        self.onExportJPEG = onExportJPEG
        self.onExportWithOptions = onExportWithOptions
    }

    enum AdjustedJPEGDestination {
        case filesExports
        case share
        case photoLibrary
    }

    private var activeLUTPreset: CubeLUTPreset? {
        guard let lutID = adjustments.lutID else { return nil }
        return lutLibrary.preset(id: lutID)
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    SectionLabel(text: "Quick adjust")
                    Spacer()
                    Button {
                        clipboard.copy(adjustments)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .disabled(adjustments.isIdentity)

                    Button {
                        if let copied = clipboard.copied {
                            adjustments = copied
                        }
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(clipboard.copied != nil ? Theme.accent : Theme.textSecondary)
                    .disabled(clipboard.copied == nil)

                    if !adjustments.isIdentity {
                        Button("Reset") {
                            adjustments = PhotoAdjustments()
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.danger)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(".cube Look")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        if let activeLUTPreset {
                            Pill(text: activeLUTPreset.name, tone: Theme.accent)
                        } else if adjustments.lutID != nil {
                            Pill(text: "Missing LUT", tone: Theme.danger)
                        }
                        Spacer()
                        Button("Library…") {
                            showLUTPicker = true
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                    }

                    CubeLUTPreviewStrip(
                        selectedLUTID: $adjustments.lutID,
                        sampleImage: previewBaseImage,
                        cacheKey: cacheKey,
                        onOpenLibrary: { showLUTPicker = true }
                    )

                    if adjustments.lutID != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("LUT Intensity")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text("\(Int((adjustments.lutIntensity * 100).rounded()))%")
                                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                                    .foregroundStyle(adjustments.lutIntensity < 0.999 ? Theme.accent : Theme.textSecondary)
                                    .onTapGesture(count: 2) {
                                        adjustments.lutIntensity = 1.0
                                    }
                            }
                            Slider(value: $adjustments.lutIntensity, in: 0...1, step: 0.05)
                                .tint(Theme.accent)
                        }
                    }
                }

                Divider().background(Theme.divider)

                adjustmentSlider(
                    title: "Exposure",
                    value: $adjustments.exposureEV,
                    range: -3.0...3.0,
                    step: 0.05,
                    formatted: String(format: "%+.2f EV", adjustments.exposureEV)
                )

                adjustmentSlider(
                    title: "Temp",
                    value: $adjustments.temperatureShift,
                    range: -2500...2500,
                    step: 50,
                    formatted: String(format: "%+.0f K", adjustments.temperatureShift)
                )

                adjustmentSlider(
                    title: "Tint",
                    value: $adjustments.tintShift,
                    range: -100...100,
                    step: 2,
                    formatted: String(format: "%+.0f", adjustments.tintShift)
                )

                adjustmentSlider(
                    title: "Highlights",
                    value: $adjustments.highlights,
                    range: -1.0...1.0,
                    step: 0.05,
                    formatted: String(format: "%+.0f", adjustments.highlights * 100)
                )

                adjustmentSlider(
                    title: "Shadows",
                    value: $adjustments.shadows,
                    range: -1.0...1.0,
                    step: 0.05,
                    formatted: String(format: "%+.0f", adjustments.shadows * 100)
                )

                adjustmentSlider(
                    title: "Contrast",
                    value: $adjustments.contrast,
                    range: -0.5...0.5,
                    step: 0.05,
                    formatted: String(format: "%+.0f", adjustments.contrast * 100)
                )

                adjustmentSlider(
                    title: "Saturation",
                    value: $adjustments.saturation,
                    range: -1.0...1.0,
                    step: 0.05,
                    formatted: String(format: "%+.0f", adjustments.saturation * 100)
                )

                Button {
                    showToneCurve.toggle()
                } label: {
                    HStack {
                        Text("Tone Curve")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(adjustments.toneCurvePoints.isEmpty ? "Off" : "On")
                            .font(.system(size: 11, design: .rounded).monospacedDigit())
                            .foregroundStyle(adjustments.toneCurvePoints.isEmpty ? Theme.textSecondary : Theme.accent)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .sheet(isPresented: $showToneCurve) {
                    ToneCurveView(points: $adjustments.toneCurvePoints)
                }

                Divider().background(Theme.divider)

                adjustmentSlider(
                    title: "Straighten",
                    value: $adjustments.straightenDegrees,
                    range: -45...45,
                    step: 0.5,
                    formatted: String(format: "%+.1f°", adjustments.straightenDegrees)
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text("Crop Aspect")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(CropAspectPreset.allCases.filter { $0 != .free }) { preset in
                                let selected = adjustments.cropAspect == preset
                                Button(preset.title) {
                                    adjustments.cropAspect = preset
                                    if let ratio = preset.aspectRatio, let imageAspectRatio {
                                        adjustments.cropRect = NormalizedCropRect.centered(
                                            aspectRatio: ratio,
                                            imageAspect: imageAspectRatio
                                        )
                                    } else {
                                        adjustments.cropRect = nil
                                    }
                                }
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(selected ? Theme.accentSoft : Theme.surfaceRaised)
                                )
                                .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Divider().background(Theme.divider)

                Menu {
                    Button {
                        onExportJPEG(.filesExports)
                    } label: {
                        Label("Save JPEG to Files → Exports", systemImage: "folder.badge.plus")
                    }
                    Button {
                        onExportJPEG(.photoLibrary)
                    } label: {
                        Label("Save JPEG to Photos", systemImage: "photo.badge.plus")
                    }
                    Button {
                        onExportJPEG(.share)
                    } label: {
                        Label("Share Adjusted JPEG", systemImage: "square.and.arrow.up")
                    }
                    if let onExportWithOptions {
                        Divider()
                        Button(action: onExportWithOptions) {
                            Label("Export Options (HEIF / PNG / TIFF / Resize)…", systemImage: "slider.horizontal.2.square")
                        }
                    }
                } label: {
                    HStack {
                        if isExporting {
                            ProgressView().controlSize(.small).tint(Theme.accent)
                            Text("Exporting Photo…")
                        } else {
                            Label("Export Processed Photo", systemImage: "square.and.arrow.down")
                        }
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceRaised))
                }
                .disabled(isExporting)
            }
        }
        .sheet(isPresented: $showLUTPicker) {
            NavigationStack {
                CubeLUTLibraryView(sampleImage: previewBaseImage) { preset in
                    adjustments.lutID = preset.id
                }
            }
        }
    }

    private func adjustmentSlider(title: String,
                                  value: Binding<Double>,
                                  range: ClosedRange<Double>,
                                  step: Double,
                                  formatted: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(formatted)
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(abs(value.wrappedValue) > 0.001 ? Theme.accent : Theme.textSecondary)
                    .onTapGesture(count: 2) {
                        value.wrappedValue = 0
                    }
            }
            Slider(value: value, in: range, step: step)
                .tint(Theme.accent)
        }
    }
}

struct ToneCurveView: View {
    @Binding var points: [PhotoAdjustments.CurvePoint]

    @State private var dragIndex: Int?

    var body: some View {
        VStack(spacing: 0) {
            Text("Tone Curve")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 14)

            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Theme.surfaceRaised)

                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 0, y: size))
                    path.addLine(to: CGPoint(x: size, y: size))
                    path.addLine(to: CGPoint(x: size, y: 0))
                    path.closeSubpath()
                }
                .fill(Theme.surface)

                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: size, y: size))
                }
                .stroke(Theme.divider, lineWidth: 1)

                Path { path in
                    path.move(to: .zero)
                    for i in stride(from: 0, through: CGFloat(steps), by: 1) {
                        let x = i / CGFloat(steps) * size
                        let y = (1.0 - curveValue(at: i / CGFloat(steps))) * size
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(Theme.accent, lineWidth: 2)

                ForEach(Array(points.enumerated()), id: \.element) { i, point in
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 12, height: 12)
                        .position(x: point.x * size, y: (1.0 - point.y) * size)
                }
            }
            .frame(maxHeight: 260)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let nx = min(max(value.location.x / size, 0), 1)
                        let ny = min(max(1.0 - value.location.y / size, 0), 1)
                        if let idx = dragIndex {
                            var updated = points
                            updated[idx].x = nx
                            updated[idx].y = ny
                            points = updated
                        } else {
                            let start = CGPoint(x: min(max(value.startLocation.x / size, 0), 1),
                                                y: min(max(1.0 - value.startLocation.y / size, 0), 1))
                            if let nearest = nearestPointIndex(to: start),
                               hypot(Double(points[nearest].x) - Double(start.x), Double(points[nearest].y) - Double(start.y)) < 0.08 {
                                dragIndex = nearest
                            } else {
                                var updated = points
                                updated.append(PhotoAdjustments.CurvePoint(x: nx, y: ny))
                                updated.sort { $0.x < $1.x }
                                points = updated
                                dragIndex = updated.firstIndex { abs($0.x - nx) < 0.001 && abs($0.y - ny) < 0.001 } ?? updated.count - 1
                            }
                        }
                    }
                    .onEnded { _ in dragIndex = nil }
            )

            HStack(spacing: 12) {
                Button("Reset") {
                    points = []
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.danger)
                .buttonStyle(.plain)

                Spacer()

                if points.isEmpty {
                    Text("Tap curve to add a point")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
    }

    private var size: CGFloat { 220 }
    private var steps: CGFloat { 100 }

    private func curveValue(at x: CGFloat) -> CGFloat {
        guard !points.isEmpty else { return x }
        var pts = points
        pts.append(contentsOf: [PhotoAdjustments.CurvePoint(x: 0, y: 0), PhotoAdjustments.CurvePoint(x: 1, y: 1)])
        pts.sort { $0.x < $1.x }
        var lo = pts.first!, hi = pts.last!
        for i in pts.indices.dropLast() {
            if x >= pts[i].x && x <= pts[i + 1].x {
                lo = pts[i]; hi = pts[i + 1]; break
            }
        }
        let t = hi.x == lo.x ? 0 : (x - lo.x) / (hi.x - lo.x)
        return lo.y + (hi.y - lo.y) * t
    }

    private func nearestPointIndex(to location: CGPoint) -> Int? {
        guard !points.isEmpty else { return nil }
        return points.indices.min { a, b in
            let da = hypot(Double(points[a].x) - Double(location.x), Double(points[a].y) - Double(location.y))
            let db = hypot(Double(points[b].x) - Double(location.x), Double(points[b].y) - Double(location.y))
            return da < db
        }
    }
}

struct ToneCurveView_Previews: PreviewProvider {
    static var previews: some View {
        ToneCurveView(points: .constant([
            PhotoAdjustments.CurvePoint(x: 0.1, y: 0.2),
            PhotoAdjustments.CurvePoint(x: 0.5, y: 0.6),
            PhotoAdjustments.CurvePoint(x: 0.9, y: 0.95)
        ]))
    }
}
