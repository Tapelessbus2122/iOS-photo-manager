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
    var lutID: String? = nil
    var lutIntensity: Double = 1.0
    var toneCurvePoints: [CurvePoint] = []

    enum CodingKeys: String, CodingKey {
        case exposureEV
        case temperatureShift
        case tintShift
        case highlights
        case shadows
        case contrast
        case saturation
        case straightenDegrees
        case cropAspect
        case cropRect
        case lutID
        case lutIntensity
        case toneCurvePoints
    }

    struct CurvePoint: Codable, Equatable, Hashable, Sendable {
        var x: Double
        var y: Double
    }

    init(
        exposureEV: Double = 0,
        temperatureShift: Double = 0,
        tintShift: Double = 0,
        highlights: Double = 0,
        shadows: Double = 0,
        contrast: Double = 0,
        saturation: Double = 0,
        straightenDegrees: Double = 0,
        cropAspect: CropAspectPreset = .original,
        cropRect: NormalizedCropRect? = nil,
        lutID: String? = nil,
        lutIntensity: Double = 1.0,
        toneCurvePoints: [CurvePoint] = []
    ) {
        self.exposureEV = exposureEV
        self.temperatureShift = temperatureShift
        self.tintShift = tintShift
        self.highlights = highlights
        self.shadows = shadows
        self.contrast = contrast
        self.saturation = saturation
        self.straightenDegrees = straightenDegrees
        self.cropAspect = cropAspect
        self.cropRect = cropRect
        self.lutID = lutID
        self.lutIntensity = min(max(lutIntensity, 0), 1)
        self.toneCurvePoints = toneCurvePoints
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exposureEV = try container.decodeIfPresent(Double.self, forKey: .exposureEV) ?? 0
        temperatureShift = try container.decodeIfPresent(Double.self, forKey: .temperatureShift) ?? 0
        tintShift = try container.decodeIfPresent(Double.self, forKey: .tintShift) ?? 0
        highlights = try container.decodeIfPresent(Double.self, forKey: .highlights) ?? 0
        shadows = try container.decodeIfPresent(Double.self, forKey: .shadows) ?? 0
        contrast = try container.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        saturation = try container.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        straightenDegrees = try container.decodeIfPresent(Double.self, forKey: .straightenDegrees) ?? 0
        cropAspect = try container.decodeIfPresent(CropAspectPreset.self, forKey: .cropAspect) ?? .original
        cropRect = try container.decodeIfPresent(NormalizedCropRect.self, forKey: .cropRect)
        lutID = try container.decodeIfPresent(String.self, forKey: .lutID)
        lutIntensity = min(max(try container.decodeIfPresent(Double.self, forKey: .lutIntensity) ?? 1.0, 0), 1)
        toneCurvePoints = (try? container.decodeIfPresent([CurvePoint].self, forKey: .toneCurvePoints)) ?? []
    }

    var hasActiveLUT: Bool {
        guard let lutID, !lutID.isEmpty else { return false }
        return lutIntensity >= 0.001
    }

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
            && !hasActiveLUT
            && toneCurvePoints.isEmpty
    }

    func xmpCameraRawAttributes() -> String {
        var attrs: [String] = []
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
        if !toneCurvePoints.isEmpty {
            let flattened = toneCurvePoints.map { String(format: "%.4f %.4f", $0.x, $0.y) }.joined(separator: ",")
            attrs.append("crs:ToneCurve=\"\(flattened)\"")
        }
        if let crop = cropRect?.clamped() {
            attrs.append("crs:HasCrop=\"True\"")
            attrs.append(String(format: "crs:CropLeft=\"%.4f\"", crop.x))
            attrs.append(String(format: "crs:CropTop=\"%.4f\"", crop.y))
            attrs.append(String(format: "crs:CropRight=\"%.4f\"", crop.x + crop.width))
            attrs.append(String(format: "crs:CropBottom=\"%.4f\"", crop.y + crop.height))
        }
        guard !attrs.isEmpty else { return "" }
        attrs.insert("crs:HasSettings=\"True\"", at: 0)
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

struct PhotoExportVariantRequest {
    let options: PhotoExportOptions
    let overrideMaxLongEdge: Int?
    let stripLocation: Bool
    let imageTransform: ((CIImage) -> CIImage)?
    let destinationURL: URL
}

enum PhotoAdjustmentRenderer {
    private static let srgbColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static let context: CIContext = {
        _ = registerMemoryWarningObserver
        return CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: true,
            .outputColorSpace: srgbColorSpace
        ])
    }()

    static let exportContext: CIContext = {
        _ = registerMemoryWarningObserver
        return CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: false,
            .outputColorSpace: srgbColorSpace
        ])
    }()

    static let cpuContext: CIContext = {
        _ = registerMemoryWarningObserver
        return CIContext(options: [
            .useSoftwareRenderer: true,
            .cacheIntermediates: false,
            .outputColorSpace: srgbColorSpace
        ])
    }()

    private static let registerMemoryWarningObserver: NSObjectProtocol = {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            context.clearCaches()
            exportContext.clearCaches()
            cpuContext.clearCaches()
        }
    }()

    static func apply(_ adjustments: PhotoAdjustments,
                      to input: CIImage,
                      lutCube: PreparedColorCube? = nil) -> CIImage {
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

        if !adjustments.toneCurvePoints.isEmpty {
            if let toneCube = toneCubeImage(points: adjustments.toneCurvePoints),
               let filter = CIFilter(name: "CIColorCube") {
                filter.setValue(image, forKey: kCIInputImageKey)
                filter.setValue(toneCube, forKey: "inputCubeImage")
                filter.setValue(Float(toneCube.extent.width), forKey: "inputCubeDimension")
                if let out = filter.outputImage {
                    image = out
                }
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

        if adjustments.hasActiveLUT,
           let cube = lutCube ?? adjustments.lutID.flatMap({ CubeLUTRuntimeResolver.shared.preparedCube(for: $0) }) {
            image = CubeLUTBuilder.applyCube(
                cube,
                intensity: adjustments.lutIntensity,
                to: image,
                colorSpace: srgbColorSpace
            )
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

    static func renderPreview(_ adjustments: PhotoAdjustments,
                              baseImage: UIImage,
                              lutCube: PreparedColorCube? = nil) -> UIImage? {
        guard !adjustments.isIdentity else { return baseImage }
        guard let ciInput = orientedCIImage(from: baseImage) else { return baseImage }
        let processed = apply(adjustments, to: ciInput, lutCube: lutCube)
        let extent = processed.extent
        guard extent.width > 0, extent.height > 0,
              let cgImage = context.createCGImage(processed, from: extent, format: .RGBA8, colorSpace: srgbColorSpace) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: baseImage.scale, orientation: .up)
    }

    static func renderThumbnailStripPreview(baseImage: UIImage,
                                            cube: PreparedColorCube,
                                            intensity: Double = 1.0,
                                            maxDimension: CGFloat = 140) -> UIImage? {
        guard let ciInput = orientedCIImage(from: baseImage) else { return nil }
        let extent = ciInput.extent
        let maxSide = max(extent.width, extent.height)
        var working = ciInput.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        if maxSide > maxDimension && maxSide > 0 {
            let scaler = CIFilter.lanczosScaleTransform()
            scaler.inputImage = working
            scaler.scale = Float(maxDimension / maxSide)
            scaler.aspectRatio = 1.0
            if let scaled = scaler.outputImage {
                working = scaled
            }
        }
        let graded = CubeLUTBuilder.applyCube(cube, intensity: intensity, to: working, colorSpace: srgbColorSpace)
        let outExtent = graded.extent
        guard outExtent.width > 0, outExtent.height > 0,
              let cgImage = context.createCGImage(graded, from: outExtent, format: .RGBA8, colorSpace: srgbColorSpace) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    static func suggestedExportFilename(sourceName: String,
                                        adjustments: PhotoAdjustments,
                                        lutName: String? = nil,
                                        format: PhotoExportFormat) -> String {
        let baseName = URL(fileURLWithPath: sourceName).deletingPathExtension().lastPathComponent
        let cleanBase = baseName.isEmpty ? "PhotoForge" : baseName
        let resolvedLUTName = lutName ?? adjustments.lutID.flatMap { CubeLUTRuntimeResolver.shared.presetName(for: $0) }
        let suffix: String
        if adjustments.hasActiveLUT, let resolvedLUTName, !resolvedLUTName.isEmpty {
            let slug = CubeLUTPreset(
                id: "",
                name: resolvedLUTName,
                packName: "",
                isBuiltIn: false,
                isFavorite: false,
                kind: .lut3D,
                sourceSize: 17,
                hasCustomDomain: false
            ).filenameSlug
            suffix = "_\(slug)"
        } else if !adjustments.isIdentity {
            suffix = "_edited"
        } else {
            suffix = "_export"
        }
        return "\(cleanBase)\(suffix).\(format.fileExtension)"
    }

    static func exportAdjustedJPEG(from sourceURL: URL,
                                   adjustments: PhotoAdjustments,
                                   maxLongEdge: Int? = nil,
                                   quality: CGFloat = 0.92,
                                   to destinationURL: URL) throws {
        try exportAdjustedImage(
            from: sourceURL,
            adjustments: adjustments,
            options: PhotoExportOptions(
                format: .jpeg,
                quality: Double(quality),
                resize: .original,
                preserveMetadata: true
            ),
            overrideMaxLongEdge: maxLongEdge,
            to: destinationURL
        )
    }

    static func exportAdjustedImage(from sourceURL: URL,
                                    adjustments: PhotoAdjustments,
                                    options: PhotoExportOptions = PhotoExportOptions(),
                                    lutCube: PreparedColorCube? = nil,
                                    overrideMaxLongEdge: Int? = nil,
                                    useCPU: Bool = false,
                                    stripLocation: Bool = false,
                                    imageTransform: ((CIImage) -> CIImage)? = nil,
                                    to destinationURL: URL) throws {
        try autoreleasepool {
            let effectiveMaxEdge = overrideMaxLongEdge ?? options.resize.maxLongEdge
            let canPreScale = canPreDownscaleSource(for: adjustments)
            let decoded = try decodeForExport(
                from: sourceURL,
                preferredMaxLongEdge: effectiveMaxEdge,
                canPreScale: canPreScale
            )
            let output = apply(adjustments, to: decoded.image, lutCube: lutCube)
            try renderAndWriteVariant(
                baseAdjusted: output,
                sourceProps: decoded.sourceProps,
                options: options,
                overrideMaxLongEdge: overrideMaxLongEdge,
                useCPU: useCPU,
                stripLocation: stripLocation,
                imageTransform: imageTransform,
                to: destinationURL
            )
        }
    }

    static func exportVariants(from sourceURL: URL,
                               adjustments: PhotoAdjustments,
                               lutCube: PreparedColorCube? = nil,
                               useCPU: Bool = false,
                               variants: [PhotoExportVariantRequest]) throws -> [Result<URL, Error>] {
        guard !variants.isEmpty else { return [] }

        return try autoreleasepool {
            let canPreScale: Bool
            let sharedMaxEdge: Int?
            if canPreDownscaleSource(for: adjustments) {
                var maxRequested = 0
                var allBounded = true
                for variant in variants {
                    if let edge = variant.overrideMaxLongEdge ?? variant.options.resize.maxLongEdge, edge > 0 {
                        maxRequested = max(maxRequested, edge)
                    } else {
                        allBounded = false
                        break
                    }
                }
                canPreScale = allBounded && maxRequested > 0
                sharedMaxEdge = canPreScale ? maxRequested : nil
            } else {
                canPreScale = false
                sharedMaxEdge = nil
            }

            let decoded = try decodeForExport(
                from: sourceURL,
                preferredMaxLongEdge: sharedMaxEdge,
                canPreScale: canPreScale
            )
            let baseAdjusted = apply(adjustments, to: decoded.image, lutCube: lutCube)

            var results: [Result<URL, Error>] = []
            results.reserveCapacity(variants.count)
            for variant in variants {
                let outcome: Result<URL, Error> = autoreleasepool {
                    do {
                        try renderAndWriteVariant(
                            baseAdjusted: baseAdjusted,
                            sourceProps: decoded.sourceProps,
                            options: variant.options,
                            overrideMaxLongEdge: variant.overrideMaxLongEdge,
                            useCPU: useCPU,
                            stripLocation: variant.stripLocation,
                            imageTransform: variant.imageTransform,
                            to: variant.destinationURL
                        )
                        return .success(variant.destinationURL)
                    } catch {
                        return .failure(error)
                    }
                }
                results.append(outcome)
            }
            return results
        }
    }

    private static func canPreDownscaleSource(for adjustments: PhotoAdjustments) -> Bool {
        abs(adjustments.straightenDegrees) < 0.05
            && adjustments.cropAspect == .original
            && adjustments.cropRect == nil
    }

    private static func decodeForExport(from sourceURL: URL,
                                        preferredMaxLongEdge: Int?,
                                        canPreScale: Bool) throws -> (image: CIImage, sourceProps: [CFString: Any]) {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let imageSource = CGImageSourceCreateWithURL(sourceURL as CFURL, sourceOptions as CFDictionary)
        let sourceProps = imageSource.flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, sourceOptions as CFDictionary) as? [CFString: Any]
        } ?? [:]
        let exifOrientationRaw = (sourceProps[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let cgOrientation = CGImagePropertyOrientation(rawValue: exifOrientationRaw) ?? .up
        let pixelW = (sourceProps[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let pixelH = (sourceProps[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let nativeMax = max(pixelW, pixelH)

        let ext = sourceURL.pathExtension.uppercased()
        var ciImage: CIImage?
        if ImportedFileStore.denoisableExtensions.contains(ext) {
            let rawFilter = CIRAWFilter(imageURL: sourceURL)
                ?? (try? Data(contentsOf: sourceURL, options: .mappedIfSafe)).flatMap { CIRAWFilter(imageData: $0) }
            if let rawFilter {
                rawFilter.isDraftModeEnabled = false
                rawFilter.orientation = cgOrientation
                if canPreScale,
                   let maxEdge = preferredMaxLongEdge,
                   maxEdge > 0,
                   nativeMax > Double(maxEdge) * 1.25 {
                    rawFilter.scaleFactor = Float(min(1.0, Double(maxEdge + 4) / nativeMax))
                }
                ciImage = rawFilter.outputImage
            }
        }
        if ciImage == nil,
           canPreScale,
           let maxEdge = preferredMaxLongEdge,
           maxEdge > 0,
           nativeMax > Double(maxEdge),
           let imageSource {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxEdge,
                kCGImageSourceShouldCache: false,
            ]
            if let thumbCG = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary) {
                ciImage = CIImage(cgImage: thumbCG)
            }
        }
        if ciImage == nil {
            ciImage = CIImage(contentsOf: sourceURL, options: [.applyOrientationProperty: true])
        }
        if ciImage == nil,
           let imageSource,
           let cgFallback = CGImageSourceCreateImageAtIndex(imageSource, 0, sourceOptions as CFDictionary) {
            let rawCI = CIImage(cgImage: cgFallback)
            ciImage = cgOrientation == .up ? rawCI : rawCI.oriented(cgOrientation)
        }
        guard let resolvedImage = ciImage else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (resolvedImage, sourceProps)
    }

    private static func renderAndWriteVariant(baseAdjusted: CIImage,
                                              sourceProps: [CFString: Any],
                                              options: PhotoExportOptions,
                                              overrideMaxLongEdge: Int?,
                                              useCPU: Bool,
                                              stripLocation: Bool,
                                              imageTransform: ((CIImage) -> CIImage)?,
                                              to destinationURL: URL) throws {
        var output = baseAdjusted

        let effectiveMaxEdge = overrideMaxLongEdge ?? options.resize.maxLongEdge
        if let maxLongEdge = effectiveMaxEdge, maxLongEdge > 0 {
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

        if let imageTransform {
            output = imageTransform(output)
        }

        let extent = output.extent
        guard extent.width > 0, extent.height > 0 else {
            throw CocoaError(.fileWriteUnknown)
        }

        var metadata: [CFString: Any] = options.preserveMetadata ? sourceProps : [:]
        metadata.removeValue(forKey: kCGImagePropertyJFIFDictionary)
        metadata.removeValue(forKey: kCGImagePropertyPNGDictionary)
        if stripLocation {
            metadata.removeValue(forKey: kCGImagePropertyGPSDictionary)
        }
        metadata[kCGImagePropertyDepth] = options.format == .tiff16 ? 16 : 8
        metadata[kCGImagePropertyOrientation] = 1
        if var tiff = metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            metadata[kCGImagePropertyTIFFDictionary] = tiff
        }

        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let activeContext = useCPU ? cpuContext : exportContext
        if options.format == .tiff16 {
            var normalized = output
            if normalized.extent.origin != .zero {
                normalized = normalized.transformed(by: CGAffineTransform(translationX: -normalized.extent.minX, y: -normalized.extent.minY))
            }
            let outExtent = normalized.extent
            metadata[kCGImagePropertyPixelWidth] = Int(outExtent.width.rounded())
            metadata[kCGImagePropertyPixelHeight] = Int(outExtent.height.rounded())
            var ciProperties: [AnyHashable: Any] = [:]
            for (key, value) in metadata {
                ciProperties[key as NSString] = value
            }
            let tagged = normalized.settingProperties(ciProperties)
            try activeContext.writeTIFFRepresentation(
                of: tagged,
                to: destinationURL,
                format: .RGBA16,
                colorSpace: srgbColorSpace,
                options: [:]
            )
            return
        }

        if options.format == .jpeg || options.format == .heif {
            var normalized = output
            if normalized.extent.origin != .zero {
                normalized = normalized.transformed(by: CGAffineTransform(translationX: -normalized.extent.minX, y: -normalized.extent.minY))
            }
            let outExtent = normalized.extent
            metadata[kCGImagePropertyPixelWidth] = Int(outExtent.width.rounded())
            metadata[kCGImagePropertyPixelHeight] = Int(outExtent.height.rounded())
            var ciProperties: [AnyHashable: Any] = [:]
            for (key, value) in metadata {
                ciProperties[key as NSString] = value
            }
            let tagged = normalized.settingProperties(ciProperties)
            let writeOptions: [CIImageRepresentationOption: Any] = [
                CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): min(max(options.quality, 0.1), 1.0)
            ]
            if options.format == .jpeg {
                try activeContext.writeJPEGRepresentation(
                    of: tagged,
                    to: destinationURL,
                    colorSpace: srgbColorSpace,
                    options: writeOptions
                )
            } else {
                try activeContext.writeHEIFRepresentation(
                    of: tagged,
                    to: destinationURL,
                    format: .RGBA8,
                    colorSpace: srgbColorSpace,
                    options: writeOptions
                )
            }
            return
        }

        guard let renderedCG = activeContext.createCGImage(output, from: extent, format: .RGBA8, colorSpace: srgbColorSpace) else {
            throw CocoaError(.fileWriteUnknown)
        }

        metadata[kCGImagePropertyPixelWidth] = renderedCG.width
        metadata[kCGImagePropertyPixelHeight] = renderedCG.height
        if options.format.supportsQuality {
            metadata[kCGImageDestinationLossyCompressionQuality] = min(max(options.quality, 0.1), 1.0)
        }

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            options.format.utType.identifier as CFString,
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

    private static func toneCubeImage(points: [PhotoAdjustments.CurvePoint]) -> CIImage? {
        let dimension = 16
        guard dimension * dimension * dimension > 0 else { return nil }

        var buffer = [Float](repeating: 0, count: dimension * dimension * dimension * 4)

        func clamp(_ v: Float) -> Float { max(0, min(1, v)) }

        func curve(_ channelPoints: [PhotoAdjustments.CurvePoint], _ x: Float) -> Float {
            guard !channelPoints.isEmpty else { return x }
            var pts = channelPoints
            pts.append(contentsOf: [PhotoAdjustments.CurvePoint(x: 0, y: 0), PhotoAdjustments.CurvePoint(x: 1, y: 1)])
            pts.sort { $0.x < $1.x }
            var lo = pts[0], hi = pts[pts.count - 1]
            for i in pts.indices.dropLast() {
                if x >= Float(pts[i].x) && x <= Float(pts[i + 1].x) {
                    lo = pts[i]; hi = pts[i + 1]; break
                }
            }
            let t = hi.x == lo.x ? 0 : (Float(x) - Float(lo.x)) / Float(hi.x - lo.x)
            return Float(lo.y) + (Float(hi.y) - Float(lo.y)) * t
        }

        var index = 0
        for z in 0..<dimension {
            let b = Float(z) / Float(dimension - 1)
            for y in 0..<dimension {
                let g = Float(y) / Float(dimension - 1)
                for x in 0..<dimension {
                    let r = Float(x) / Float(dimension - 1)
                    buffer[index + 0] = clamp(curve(points, r))
                    buffer[index + 1] = clamp(curve(points, g))
                    buffer[index + 2] = clamp(curve(points, b))
                    buffer[index + 3] = 1.0
                    index += 4
                }
            }
        }

        let data = buffer.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        guard let cgImage = CGImage(
            width: dimension,
            height: dimension,
            bitsPerComponent: 32,
            bitsPerPixel: 32 * 4,
            bytesPerRow: dimension * 4 * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else { return nil }
        return CIImage(cgImage: cgImage)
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
