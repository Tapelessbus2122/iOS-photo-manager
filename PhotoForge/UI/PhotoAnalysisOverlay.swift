import CoreGraphics
import Foundation
import SwiftUI
import UIKit

struct PhotoHistogramData: Sendable {
    let red: [Float]
    let green: [Float]
    let blue: [Float]
    let luminance: [Float]
    let highlightClipPercent: Double
    let shadowClipPercent: Double
}

struct PhotoAnalysisResult: Sendable {
    let histogram: PhotoHistogramData
    let clippingOverlay: UIImage?
    let focusPeakingOverlay: UIImage?
}

enum PhotoImageAnalyzer {
    static func analyze(
        _ image: UIImage,
        maxDimension: Int = 512,
        includeClipping: Bool = true,
        includeFocusPeaking: Bool = true
    ) async -> PhotoAnalysisResult? {
        await Task.detached(priority: .utility) {
            analyzeSync(
                image,
                maxDimension: maxDimension,
                includeClipping: includeClipping,
                includeFocusPeaking: includeFocusPeaking
            )
        }.value
    }

    private static func analyzeSync(
        _ image: UIImage,
        maxDimension: Int,
        includeClipping: Bool,
        includeFocusPeaking: Bool
    ) -> PhotoAnalysisResult? {
        autoreleasepool {
            let sourceSize = image.size
            guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }

            let maxSide = max(sourceSize.width, sourceSize.height)
            let scale = min(1, CGFloat(maxDimension) / maxSide)
            let width = max(4, Int((sourceSize.width * scale).rounded()))
            let height = max(4, Int((sourceSize.height * scale).rounded()))
            let targetSize = CGSize(width: width, height: height)

            let drawCGImage: CGImage
            if image.imageOrientation == .up, let directCG = image.cgImage {
                drawCGImage = directCG
            } else {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let normalized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: targetSize))
                }
                guard let renderedCG = normalized.cgImage else { return nil }
                drawCGImage = renderedCG
            }

            let bytesPerPixel = 4
            let bytesPerRow = width * bytesPerPixel
            let pixelCount = width * height
            var pixels = [UInt8](repeating: 0, count: pixelCount * bytesPerPixel)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

            let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress,
                                              width: width,
                                              height: height,
                                              bitsPerComponent: 8,
                                              bytesPerRow: bytesPerRow,
                                              space: colorSpace,
                                              bitmapInfo: bitmapInfo) else {
                    return false
                }
                context.draw(drawCGImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
                return true
            }
            guard rendered else { return nil }

            var redBins = [Int](repeating: 0, count: 64)
            var greenBins = [Int](repeating: 0, count: 64)
            var blueBins = [Int](repeating: 0, count: 64)
            var lumBins = [Int](repeating: 0, count: 64)
            var luminance = includeFocusPeaking ? [Float](repeating: 0, count: pixelCount) : []
            var clippingBytes = includeClipping ? [UInt8](repeating: 0, count: pixelCount * bytesPerPixel) : []

            var highlightClipped = 0
            var shadowClipped = 0

            pixels.withUnsafeBufferPointer { pixelPtr in
                let src = pixelPtr.baseAddress!
                if includeFocusPeaking {
                    luminance.withUnsafeMutableBufferPointer { lumBuf in
                        let lumPtr = lumBuf.baseAddress!
                        if includeClipping {
                            clippingBytes.withUnsafeMutableBufferPointer { clipBuf in
                                let clipPtr = clipBuf.baseAddress!
                                for index in 0..<pixelCount {
                                    let offset = index * bytesPerPixel
                                    let r = src[offset]
                                    let g = src[offset + 1]
                                    let b = src[offset + 2]

                                    let lumFloat = 0.2126 * Float(r) + 0.7152 * Float(g) + 0.0722 * Float(b)
                                    lumPtr[index] = lumFloat
                                    let lumByte = min(255, max(0, Int(lumFloat.rounded())))

                                    redBins[Int(r >> 2)] += 1
                                    greenBins[Int(g >> 2)] += 1
                                    blueBins[Int(b >> 2)] += 1
                                    lumBins[lumByte >> 2] += 1

                                    if r >= 250 || g >= 250 || b >= 250 {
                                        highlightClipped += 1
                                        clipPtr[offset] = 210
                                        clipPtr[offset + 1] = 32
                                        clipPtr[offset + 2] = 32
                                        clipPtr[offset + 3] = 210
                                    } else if r <= 5 && g <= 5 && b <= 5 {
                                        shadowClipped += 1
                                        clipPtr[offset] = 36
                                        clipPtr[offset + 1] = 108
                                        clipPtr[offset + 2] = 210
                                        clipPtr[offset + 3] = 210
                                    }
                                }
                            }
                        } else {
                            for index in 0..<pixelCount {
                                let offset = index * bytesPerPixel
                                let r = src[offset]
                                let g = src[offset + 1]
                                let b = src[offset + 2]

                                let lumFloat = 0.2126 * Float(r) + 0.7152 * Float(g) + 0.0722 * Float(b)
                                lumPtr[index] = lumFloat
                                let lumByte = min(255, max(0, Int(lumFloat.rounded())))

                                redBins[Int(r >> 2)] += 1
                                greenBins[Int(g >> 2)] += 1
                                blueBins[Int(b >> 2)] += 1
                                lumBins[lumByte >> 2] += 1

                                if r >= 250 || g >= 250 || b >= 250 {
                                    highlightClipped += 1
                                } else if r <= 5 && g <= 5 && b <= 5 {
                                    shadowClipped += 1
                                }
                            }
                        }
                    }
                } else if includeClipping {
                    clippingBytes.withUnsafeMutableBufferPointer { clipBuf in
                        let clipPtr = clipBuf.baseAddress!
                        for index in 0..<pixelCount {
                            let offset = index * bytesPerPixel
                            let r = src[offset]
                            let g = src[offset + 1]
                            let b = src[offset + 2]

                            let lumFloat = 0.2126 * Float(r) + 0.7152 * Float(g) + 0.0722 * Float(b)
                            let lumByte = min(255, max(0, Int(lumFloat.rounded())))

                            redBins[Int(r >> 2)] += 1
                            greenBins[Int(g >> 2)] += 1
                            blueBins[Int(b >> 2)] += 1
                            lumBins[lumByte >> 2] += 1

                            if r >= 250 || g >= 250 || b >= 250 {
                                highlightClipped += 1
                                clipPtr[offset] = 210
                                clipPtr[offset + 1] = 32
                                clipPtr[offset + 2] = 32
                                clipPtr[offset + 3] = 210
                            } else if r <= 5 && g <= 5 && b <= 5 {
                                shadowClipped += 1
                                clipPtr[offset] = 36
                                clipPtr[offset + 1] = 108
                                clipPtr[offset + 2] = 210
                                clipPtr[offset + 3] = 210
                            }
                        }
                    }
                } else {
                    for index in 0..<pixelCount {
                        let offset = index * bytesPerPixel
                        let r = src[offset]
                        let g = src[offset + 1]
                        let b = src[offset + 2]

                        let lumFloat = 0.2126 * Float(r) + 0.7152 * Float(g) + 0.0722 * Float(b)
                        let lumByte = min(255, max(0, Int(lumFloat.rounded())))

                        redBins[Int(r >> 2)] += 1
                        greenBins[Int(g >> 2)] += 1
                        blueBins[Int(b >> 2)] += 1
                        lumBins[lumByte >> 2] += 1

                        if r >= 250 || g >= 250 || b >= 250 {
                            highlightClipped += 1
                        } else if r <= 5 && g <= 5 && b <= 5 {
                            shadowClipped += 1
                        }
                    }
                }
            }

            let peak = max(
                1,
                interiorPeak(redBins),
                interiorPeak(greenBins),
                interiorPeak(blueBins),
                interiorPeak(lumBins)
            )
            let normScale = Float(peak)
            let histogram = PhotoHistogramData(
                red: redBins.map { min(1, Float($0) / normScale) },
                green: greenBins.map { min(1, Float($0) / normScale) },
                blue: blueBins.map { min(1, Float($0) / normScale) },
                luminance: lumBins.map { min(1, Float($0) / normScale) },
                highlightClipPercent: (Double(highlightClipped) / Double(pixelCount)) * 100.0,
                shadowClipPercent: (Double(shadowClipped) / Double(pixelCount)) * 100.0
            )

            let focusPeakingOverlay: UIImage?
            if includeFocusPeaking {
                var magnitudes = [Float](repeating: 0, count: pixelCount)
                var sum: Double = 0
                var sumSq: Double = 0
                var sampleCount = 0

                luminance.withUnsafeBufferPointer { lumBuf in
                    let lum = lumBuf.baseAddress!
                    magnitudes.withUnsafeMutableBufferPointer { magBuf in
                        let magPtr = magBuf.baseAddress!
                        for y in 1..<(height - 1) {
                            let row = y * width
                            let prevRow = (y - 1) * width
                            let nextRow = (y + 1) * width
                            for x in 1..<(width - 1) {
                                let tl = lum[prevRow + x - 1]
                                let tc = lum[prevRow + x]
                                let tr = lum[prevRow + x + 1]
                                let ml = lum[row + x - 1]
                                let mr = lum[row + x + 1]
                                let bl = lum[nextRow + x - 1]
                                let bc = lum[nextRow + x]
                                let br = lum[nextRow + x + 1]

                                let gx = -tl + tr - 2 * ml + 2 * mr - bl + br
                                let gy = -tl - 2 * tc - tr + bl + 2 * bc + br
                                let mag = abs(gx) + abs(gy)

                                magPtr[row + x] = mag
                                sum += Double(mag)
                                sumSq += Double(mag * mag)
                                sampleCount += 1
                            }
                        }
                    }
                }

                var peakingBytes = [UInt8](repeating: 0, count: pixelCount * bytesPerPixel)
                if sampleCount > 0 {
                    let mean = sum / Double(sampleCount)
                    let variance = max(0, sumSq / Double(sampleCount) - mean * mean)
                    let stddev = sqrt(variance)
                    let threshold = Float(max(140.0, mean + 2.2 * stddev))
                    let range = max(40.0, threshold * 0.75)

                    magnitudes.withUnsafeBufferPointer { magBuf in
                        let magPtr = magBuf.baseAddress!
                        peakingBytes.withUnsafeMutableBufferPointer { peakBuf in
                            let dst = peakBuf.baseAddress!
                            for y in 1..<(height - 1) {
                                let row = y * width
                                for x in 1..<(width - 1) {
                                    let index = row + x
                                    let mag = magPtr[index]
                                    guard mag >= threshold else { continue }
                                    let t = min(1, (mag - threshold) / range)
                                    let alpha = UInt8(min(240, max(125, Int(130 + 110 * t))))
                                    let offset = index * bytesPerPixel
                                    dst[offset] = UInt8((Int(alpha) * 45) / 255)
                                    dst[offset + 1] = alpha
                                    dst[offset + 2] = UInt8((Int(alpha) * 110) / 255)
                                    dst[offset + 3] = alpha
                                }
                            }
                        }
                    }
                }

                focusPeakingOverlay = makeOverlayImage(bytes: peakingBytes,
                                                       width: width,
                                                       height: height,
                                                       bytesPerRow: bytesPerRow,
                                                       colorSpace: colorSpace,
                                                       bitmapInfo: bitmapInfo)
            } else {
                focusPeakingOverlay = nil
            }

            let clippingOverlay: UIImage? = includeClipping
                ? makeOverlayImage(bytes: clippingBytes,
                                   width: width,
                                   height: height,
                                   bytesPerRow: bytesPerRow,
                                   colorSpace: colorSpace,
                                   bitmapInfo: bitmapInfo)
                : nil

            return PhotoAnalysisResult(
                histogram: histogram,
                clippingOverlay: clippingOverlay,
                focusPeakingOverlay: focusPeakingOverlay
            )
        }
    }

    private static func interiorPeak(_ bins: [Int]) -> Int {
        guard bins.count > 2 else { return bins.max() ?? 0 }
        let interior = bins[1..<(bins.count - 1)].max() ?? 0
        return interior > 0 ? interior : (bins.max() ?? 0)
    }

    private static func makeOverlayImage(bytes: [UInt8],
                                         width: Int,
                                         height: Int,
                                         bytesPerRow: Int,
                                         colorSpace: CGColorSpace,
                                         bitmapInfo: UInt32) -> UIImage? {
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

struct RGBHistogramView: View {
    let histogram: PhotoHistogramData
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            Canvas { context, size in
                let width = size.width
                let height = size.height
                guard width > 0, height > 0 else { return }

                for fraction in [0.25, 0.5, 0.75] {
                    let x = width * fraction
                    var guide = Path()
                    guide.move(to: CGPoint(x: x, y: 0))
                    guide.addLine(to: CGPoint(x: x, y: height))
                    context.stroke(guide, with: .color(.white.opacity(0.08)), lineWidth: 1)
                }

                fillChannel(histogram.luminance, in: &context, size: size, color: .white.opacity(0.24))
                fillChannel(histogram.red, in: &context, size: size, color: Color(red: 0.95, green: 0.28, blue: 0.28).opacity(0.45))
                fillChannel(histogram.green, in: &context, size: size, color: Color(red: 0.25, green: 0.85, blue: 0.42).opacity(0.42))
                fillChannel(histogram.blue, in: &context, size: size, color: Color(red: 0.28, green: 0.58, blue: 0.98).opacity(0.48))
            }
            .frame(height: compact ? 52 : 74)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.45)))

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color(red: 0.28, green: 0.58, blue: 0.98))
                        .frame(width: 6, height: 6)
                    Text(String(format: "Shadows %.1f%%", histogram.shadowClipPercent))
                }
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color(red: 0.95, green: 0.28, blue: 0.28))
                        .frame(width: 6, height: 6)
                    Text(String(format: "Highlights %.1f%%", histogram.highlightClipPercent))
                }
            }
            .font(.system(size: compact ? 9 : 10, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(compact ? 8 : 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func fillChannel(_ bins: [Float], in context: inout GraphicsContext, size: CGSize, color: Color) {
        guard bins.count > 1 else { return }
        let step = size.width / CGFloat(bins.count - 1)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for (index, value) in bins.enumerated() {
            let x = CGFloat(index) * step
            let clamped = CGFloat(min(1, max(0, value)))
            let y = size.height - clamped * (size.height - 2)
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }
}

struct PhotoOverlayControlsBar: View {
    @Binding var showHistogram: Bool
    @Binding var showClipping: Bool
    @Binding var showFocusPeaking: Bool
    var isAnalyzing: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            togglePill(
                title: "Histogram",
                systemImage: "chart.bar.xaxis",
                isActive: $showHistogram
            )
            togglePill(
                title: "Clipping",
                systemImage: "sun.max.trianglebadge.exclamationmark",
                isActive: $showClipping
            )
            togglePill(
                title: "Focus",
                systemImage: "viewfinder",
                isActive: $showFocusPeaking
            )
            if isAnalyzing {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.accent)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
    }

    private func togglePill(title: String, systemImage: String, isActive: Binding<Bool>) -> some View {
        Button {
            isActive.wrappedValue.toggle()
        } label: {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(isActive.wrappedValue ? Theme.accent : Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(isActive.wrappedValue ? Theme.accentSoft : Theme.surfaceRaised)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(isActive.wrappedValue ? Theme.accent.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}
