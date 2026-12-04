import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum CropAspectPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case original
    case free
    case ratio3x2
    case ratio16x9
    case ratio4x5
    case square

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Original"
        case .free: return "Free"
        case .ratio3x2: return "3:2"
        case .ratio16x9: return "16:9"
        case .ratio4x5: return "4:5"
        case .square: return "1:1"
        }
    }

    var aspectRatio: Double? {
        switch self {
        case .original, .free: return nil
        case .ratio3x2: return 1.5
        case .ratio16x9: return 16.0 / 9.0
        case .ratio4x5: return 0.8
        case .square: return 1.0
        }
    }
}

struct NormalizedCropRect: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    func clamped() -> NormalizedCropRect {
        let clampedX = min(max(x, 0), 0.95)
        let clampedY = min(max(y, 0), 0.95)
        let clampedW = min(max(width, 0.05), 1.0 - clampedX)
        let clampedH = min(max(height, 0.05), 1.0 - clampedY)
        return NormalizedCropRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }

    static func centered(aspectRatio: Double, imageAspect: Double) -> NormalizedCropRect {
        guard aspectRatio > 0, imageAspect > 0 else {
            return NormalizedCropRect(x: 0, y: 0, width: 1, height: 1)
        }
        if imageAspect > aspectRatio {
            let width = aspectRatio / imageAspect
            let x = (1.0 - width) / 2.0
            return NormalizedCropRect(x: x, y: 0, width: width, height: 1.0).clamped()
        } else {
            let height = imageAspect / aspectRatio
            let y = (1.0 - height) / 2.0
            return NormalizedCropRect(x: 0, y: y, width: 1.0, height: height).clamped()
        }
    }
}

struct PhotoAdjustments: Codable, Equatable, Hashable, Sendable {
    var exposureEV: Double = 0
    var temperatureShift: Double = 0
    var tintShift: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var contrast: Double = 0
    var saturation: Double = 0
    var straightenDegrees: Double = 0
    var cropAspect: CropAspectPreset = .original
    var cropRect: NormalizedCropRect? = nil

    var isIdentity: Bool {
        abs(exposureEV) < 0.001
            && abs(temperatureShift) < 0.5
            && abs(tintShift) < 0.5
            && abs(highlights) < 0.001
            && abs(shadows) < 0.001
            && abs(contrast) < 0.001
            && abs(saturation) < 0.001
            && abs(straightenDegrees) < 0.05
            && cropAspect == .original
            && cropRect == nil
    }

    func xmpCameraRawAttributes() -> String {
        guard !isIdentity else { return "" }
        var attrs: [String] = ["crs:HasSettings=\"True\""]
        if abs(exposureEV) >= 0.001 {
            attrs.append(String(format: "crs:Exposure2012=\"%+.2f\"", exposureEV))
        }
        if abs(temperatureShift) >= 0.5 {
            attrs.append("crs:IncrementalTemperature=\"\(Int((temperatureShift / 25.0).rounded()))\"")
        }
        if abs(tintShift) >= 0.5 {
            attrs.append("crs:IncrementalTint=\"\(Int(tintShift.rounded()))\"")
        }
        if abs(highlights) >= 0.001 {
            attrs.append("crs:Highlights2012=\"\(Int((highlights * 100.0).rounded()))\"")
        }
        if abs(shadows) >= 0.001 {
            attrs.append("crs:Shadows2012=\"\(Int((shadows * 100.0).rounded()))\"")
        }
        if abs(contrast) >= 0.001 {
            attrs.append("crs:Contrast2012=\"\(Int((contrast * 100.0).rounded()))\"")
        }
        if abs(saturation) >= 0.001 {
            attrs.append("crs:Saturation=\"\(Int((saturation * 100.0).rounded()))\"")
        }
        if abs(straightenDegrees) >= 0.05 {
            attrs.append(String(format: "crs:CropAngle=\"%.2f\"", straightenDegrees))
        }
        if let crop = cropRect?.clamped() {
            attrs.append("crs:HasCrop=\"True\"")
            attrs.append(String(format: "crs:CropLeft=\"%.4f\"", crop.x))
            attrs.append(String(format: "crs:CropTop=\"%.4f\"", crop.y))
            attrs.append(String(format: "crs:CropRight=\"%.4f\"", crop.x + crop.width))
            attrs.append(String(format: "crs:CropBottom=\"%.4f\"", crop.y + crop.height))
        }
        return attrs.joined(separator: " ")
    }
}

@MainActor
final class PhotoAdjustmentClipboard: ObservableObject {
    static let shared = PhotoAdjustmentClipboard()

    @Published private(set) var copied: PhotoAdjustments?

    func copy(_ adjustments: PhotoAdjustments) {
        copied = adjustments
    }
}

enum PhotoAdjustmentRenderer {
    private static let srgbColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static let context: CIContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: true,
        .outputColorSpace: srgbColorSpace
    ])

    static func apply(_ adjustments: PhotoAdjustments, to input: CIImage) -> CIImage {
        guard !adjustments.isIdentity else { return input }

        let initialOrigin = input.extent.origin
        var image = input.transformed(by: CGAffineTransform(translationX: -initialOrigin.x, y: -initialOrigin.y))

        if abs(adjustments.exposureEV) >= 0.001 {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = image
            filter.ev = Float(adjustments.exposureEV)
            if let out = filter.outputImage {
                image = out
            }
        }

        if abs(adjustments.temperatureShift) >= 0.5 || abs(adjustments.tintShift) >= 0.5 {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            filter.neutral = CIVector(x: 6500, y: 0)
            filter.targetNeutral = CIVector(
                x: CGFloat(6500 - adjustments.temperatureShift),
                y: CGFloat(adjustments.tintShift)
            )
            if let out = filter.outputImage {
                image = out
            }
        }

        if adjustments.highlights < -0.001 || abs(adjustments.shadows) >= 0.001 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            filter.highlightAmount = adjustments.highlights < 0
                ? Float(max(0, 1.0 + adjustments.highlights * 0.75))
                : 1.0
            filter.shadowAmount = Float(min(max(adjustments.shadows, -1.0), 1.0))
            if let out = filter.outputImage {
                image = out
            }
        }

        if adjustments.highlights > 0.001 {
            let filter = CIFilter.toneCurve()
            filter.inputImage = image
            filter.point0 = CGPoint(x: 0, y: 0)
            filter.point1 = CGPoint(x: 0.25, y: 0.25)
            filter.point2 = CGPoint(x: 0.5, y: 0.5)
            filter.point3 = CGPoint(x: 0.75, y: min(0.94, 0.75 + adjustments.highlights * 0.14))
            filter.point4 = CGPoint(x: 1, y: 1)
            if let out = filter.outputImage {
                image = out
            }
        }

        if abs(adjustments.contrast) >= 0.001 || abs(adjustments.saturation) >= 0.001 {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            filter.contrast = Float(max(0.25, 1.0 + adjustments.contrast))
            filter.saturation = Float(max(0.0, 1.0 + adjustments.saturation))
            if let out = filter.outputImage {
                image = out
            }
        }

        if abs(adjustments.straightenDegrees) >= 0.05 {
            let extent = image.extent
            let width = extent.width
            let height = extent.height
            if width > 1, height > 1 {
                let radians = -adjustments.straightenDegrees * .pi / 180.0
                let cx = extent.midX
                let cy = extent.midY
                let transform = CGAffineTransform(translationX: cx, y: cy)
                    .rotated(by: radians)
                    .translatedBy(x: -cx, y: -cy)
                let rotated = image.transformed(by: transform)

                let angle = abs(radians)
                let aspect = max(width / height, height / width)
                let scale = 1.0 / (cos(angle) + aspect * sin(angle))
                let inscribedW = max(1, width * scale)
                let inscribedH = max(1, height * scale)
                let cropRect = CGRect(
                    x: cx - inscribedW / 2.0,
                    y: cy - inscribedH / 2.0,
                    width: inscribedW,
                    height: inscribedH
                )
                image = rotated.cropped(to: cropRect)
                let shifted = image.extent
                image = image.transformed(by: CGAffineTransform(translationX: -shifted.minX, y: -shifted.minY))
            }
        }

        if let normalizedCrop = resolvedCropRect(for: adjustments, extent: image.extent) {
            let extent = image.extent
            let cropX = extent.minX + normalizedCrop.x * extent.width
            let cropY = extent.minY + (1.0 - normalizedCrop.y - normalizedCrop.height) * extent.height
            let cropW = max(2, normalizedCrop.width * extent.width)
            let cropH = max(2, normalizedCrop.height * extent.height)
            let targetRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH).intersection(extent)
            if !targetRect.isNull && targetRect.width >= 2 && targetRect.height >= 2 {
                image = image.cropped(to: targetRect)
                let shifted = image.extent
                image = image.transformed(by: CGAffineTransform(translationX: -shifted.minX, y: -shifted.minY))
            }
        }

        return image
    }

    static func renderPreview(_ adjustments: PhotoAdjustments, baseImage: UIImage) -> UIImage? {
        guard !adjustments.isIdentity else { return baseImage }
        guard let ciInput = orientedCIImage(from: baseImage) else { return baseImage }
        let processed = apply(adjustments, to: ciInput)
        let extent = processed.extent
        guard extent.width > 0, extent.height > 0,
              let cgImage = context.createCGImage(processed, from: extent, format: .RGBA8, colorSpace: srgbColorSpace) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: baseImage.scale, orientation: .up)
    }

    static func exportAdjustedJPEG(from sourceURL: URL,
                                   adjustments: PhotoAdjustments,
                                   maxLongEdge: Int? = nil,
                                   quality: CGFloat = 0.92,
                                   to destinationURL: URL) throws {
        let imageSource = CGImageSourceCreateWithURL(sourceURL as CFURL, nil)
        let sourceProps = imageSource.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        let exifOrientationRaw = (sourceProps[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let cgOrientation = CGImagePropertyOrientation(rawValue: exifOrientationRaw) ?? .up

        let ext = sourceURL.pathExtension.uppercased()
        var ciImage: CIImage?
        if ImportedFileStore.denoisableExtensions.contains(ext) {
            let rawFilter = CIRAWFilter(imageURL: sourceURL) ?? (try? Data(contentsOf: sourceURL)).flatMap { CIRAWFilter(imageData: $0) }
            if let rawFilter {
                rawFilter.isDraftModeEnabled = false
                rawFilter.orientation = cgOrientation
                ciImage = rawFilter.outputImage
            }
        }
        if ciImage == nil {
            ciImage = CIImage(contentsOf: sourceURL, options: [.applyOrientationProperty: true])
        }
        guard var output = ciImage else {
            throw CocoaError(.fileReadCorruptFile)
        }

        output = apply(adjustments, to: output)

        if let maxLongEdge, maxLongEdge > 0 {
            let maxSide = max(output.extent.width, output.extent.height)
            if maxSide > CGFloat(maxLongEdge) {
                let scaleFilter = CIFilter.lanczosScaleTransform()
                scaleFilter.inputImage = output
                scaleFilter.scale = Float(CGFloat(maxLongEdge) / maxSide)
                scaleFilter.aspectRatio = 1.0
                if let scaled = scaleFilter.outputImage {
                    output = scaled
                }
            }
        }

        let extent = output.extent
        guard extent.width > 0, extent.height > 0,
              let renderedCG = context.createCGImage(output, from: extent, format: .RGBA8, colorSpace: srgbColorSpace) else {
            throw CocoaError(.fileWriteUnknown)
        }

        var metadata = sourceProps
        metadata[kCGImagePropertyOrientation] = 1
        metadata[kCGImagePropertyPixelWidth] = renderedCG.width
        metadata[kCGImagePropertyPixelHeight] = renderedCG.height
        metadata[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.1), 1.0)
        if var tiff = metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            metadata[kCGImagePropertyTIFFDictionary] = tiff
        }

        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, renderedCG, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func resolvedCropRect(for adjustments: PhotoAdjustments, extent: CGRect) -> NormalizedCropRect? {
        if let rect = adjustments.cropRect {
            return rect.clamped()
        }
        if let ratio = adjustments.cropAspect.aspectRatio, extent.height > 0 {
            let imageAspect = Double(extent.width / extent.height)
            return NormalizedCropRect.centered(aspectRatio: ratio, imageAspect: imageAspect)
        }
        return nil
    }

    private static func orientedCIImage(from uiImage: UIImage) -> CIImage? {
        let base: CIImage?
        if let existing = uiImage.ciImage {
            base = existing
        } else if let cg = uiImage.cgImage {
            base = CIImage(cgImage: cg)
        } else {
            base = nil
        }
        guard let ci = base else { return nil }
        let orientation = cgImageOrientation(from: uiImage.imageOrientation)
        return orientation == .up ? ci : ci.oriented(orientation)
    }

    private static func cgImageOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
