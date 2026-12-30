import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum OpenClawMediaHelper {
    struct EncodedJPEG: Equatable, Sendable {
        let data: Data
        let width: Int
        let height: Int
        let fileName: String
    }

    static func prepareJPEGAttachment(
        from url: URL,
        maxLongEdge: Int = 1600,
        quality: Double = 0.82,
        maxDecodedBytes: Int = 4 * 1024 * 1024,
        stripGPS: Bool = true
    ) -> EncodedJPEG? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else {
            return nil
        }

        let safeBaseName = sanitizedJPEGFileName(from: url.lastPathComponent)
        let metadata = copySafeMetadata(from: source, stripGPS: stripGPS)
        return encodeFromImageSource(
            source,
            metadata: metadata,
            fileName: safeBaseName,
            maxLongEdge: maxLongEdge,
            quality: quality,
            maxDecodedBytes: maxDecodedBytes,
            stripGPS: stripGPS
        )
    }

    static func prepareJPEGAttachment(
        from image: UIImage,
        fileName: String = "photo.jpg",
        maxLongEdge: Int = 1600,
        quality: Double = 0.82,
        maxDecodedBytes: Int = 4 * 1024 * 1024,
        stripGPS: Bool = true
    ) -> EncodedJPEG? {
        let safeBaseName = sanitizedJPEGFileName(from: fileName)
        let clampedEdge = max(128, min(4096, maxLongEdge))
        let clampedQuality = min(0.95, max(0.35, quality))
        let targetLimit = max(32_768, maxDecodedBytes)

        var edge = clampedEdge
        var currentQuality = clampedQuality
        var cachedEdge = -1
        var cachedCGImage: CGImage?
        for _ in 0..<6 {
            let cgImage: CGImage
            if cachedEdge == edge, let existing = cachedCGImage {
                cgImage = existing
            } else {
                let resized = resize(image: image, maxLongEdge: edge)
                guard let rendered = resized.cgImage else { return nil }
                cachedEdge = edge
                cachedCGImage = rendered
                cgImage = rendered
            }
            if let data = encodeJPEG(cgImage: cgImage, metadata: [:], quality: currentQuality, stripGPS: stripGPS),
               data.count <= targetLimit {
                return EncodedJPEG(
                    data: data,
                    width: cgImage.width,
                    height: cgImage.height,
                    fileName: safeBaseName
                )
            }
            if currentQuality > 0.50 {
                currentQuality = max(0.45, currentQuality - 0.14)
            } else {
                edge = max(320, Int(Double(edge) * 0.72))
            }
        }
        return nil
    }

    static func extractSafeEXIF(from url: URL, includeGPS: Bool) -> [String: OpenClawJSONValue] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return [:]
        }

        var result: [String: OpenClawJSONValue] = [:]
        if let width = props[kCGImagePropertyPixelWidth] as? Int {
            result["width"] = .int(Int64(width))
        }
        if let height = props[kCGImagePropertyPixelHeight] as? Int {
            result["height"] = .int(Int64(height))
        }

        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        if let make = tiff[kCGImagePropertyTIFFMake] as? String, !make.isEmpty {
            result["cameraMake"] = .string(make)
        }
        if let model = tiff[kCGImagePropertyTIFFModel] as? String, !model.isEmpty {
            result["cameraModel"] = .string(model)
        }

        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty {
            result["lens"] = .string(lens)
        }
        if let focal = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue {
            result["focalLengthMM"] = .double(focal)
        }
        if let fNumber = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue {
            result["apertureFNumber"] = .double(fNumber)
        }
        if let exposure = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, exposure > 0 {
            result["shutterSeconds"] = .double(exposure)
            result["shutterFormatted"] = .string(formatShutter(exposure))
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue {
            result["iso"] = .int(Int64(iso))
        }
        if let dateStr = exif[kCGImagePropertyExifDateTimeOriginal] as? String, !dateStr.isEmpty {
            result["dateTimeOriginal"] = .string(dateStr)
        }

        if includeGPS, let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let latRaw = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
           let lonRaw = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue {
            let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N").uppercased()
            let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E").uppercased()
            let lat = latRef == "S" ? -abs(latRaw) : abs(latRaw)
            let lon = lonRef == "W" ? -abs(lonRaw) : abs(lonRaw)
            result["gps"] = .object([
                "latitude": .double(lat),
                "longitude": .double(lon)
            ])
        }

        return result
    }

    static func containsGPSMetadata(in data: Data) -> Bool {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return false
        }
        guard let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any] else {
            return false
        }
        return !gps.isEmpty
    }

    // MARK: - Helpers

    private static func encodeFromImageSource(
        _ source: CGImageSource,
        metadata: [CFString: Any],
        fileName: String,
        maxLongEdge: Int,
        quality: Double,
        maxDecodedBytes: Int,
        stripGPS: Bool
    ) -> EncodedJPEG? {
        var edge = max(128, min(4096, maxLongEdge))
        var currentQuality = min(0.95, max(0.35, quality))
        let targetLimit = max(32_768, maxDecodedBytes)

        var cachedEdge = -1
        var cachedCGImage: CGImage?
        for _ in 0..<6 {
            let cgImage: CGImage
            if cachedEdge == edge, let existing = cachedCGImage {
                cgImage = existing
            } else {
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: edge,
                    kCGImageSourceShouldCacheImmediately: false
                ]
                guard let rendered = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
                    return nil
                }
                cachedEdge = edge
                cachedCGImage = rendered
                cgImage = rendered
            }
            if let data = encodeJPEG(cgImage: cgImage, metadata: metadata, quality: currentQuality, stripGPS: stripGPS),
               data.count <= targetLimit {
                return EncodedJPEG(
                    data: data,
                    width: cgImage.width,
                    height: cgImage.height,
                    fileName: fileName
                )
            }
            if currentQuality > 0.50 {
                currentQuality = max(0.45, currentQuality - 0.14)
            } else {
                edge = max(320, Int(Double(edge) * 0.72))
            }
        }
        return nil
    }

    private static func encodeJPEG(
        cgImage: CGImage,
        metadata: [CFString: Any],
        quality: Double,
        stripGPS: Bool
    ) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            out,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        var props = metadata
        if stripGPS {
            props.removeValue(forKey: kCGImagePropertyGPSDictionary)
            props[kCGImagePropertyGPSDictionary] = kCFNull
        }
        props[kCGImageDestinationLossyCompressionQuality] = quality
        props[kCGImagePropertyOrientation] = 1

        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    private static func copySafeMetadata(from source: CGImageSource, stripGPS: Bool) -> [CFString: Any] {
        guard let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return [:]
        }
        var copy: [CFString: Any] = [:]
        if let exif = raw[kCGImagePropertyExifDictionary] {
            copy[kCGImagePropertyExifDictionary] = exif
        }
        if let tiff = raw[kCGImagePropertyTIFFDictionary] {
            copy[kCGImagePropertyTIFFDictionary] = tiff
        }
        if !stripGPS, let gps = raw[kCGImagePropertyGPSDictionary] {
            copy[kCGImagePropertyGPSDictionary] = gps
        }
        return copy
    }

    private static func resize(image: UIImage, maxLongEdge: Int) -> UIImage {
        let maxEdge = CGFloat(maxLongEdge)
        let currentMax = max(image.size.width, image.size.height)
        let scale = currentMax > maxEdge ? (maxEdge / currentMax) : 1.0
        let targetSize = CGSize(
            width: max(1, (image.size.width * scale).rounded()),
            height: max(1, (image.size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private static func sanitizedJPEGFileName(from name: String) -> String {
        let stem = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
        let cleaned = stem.replacingOccurrences(of: " ", with: "_")
        return (cleaned.isEmpty ? "photo" : cleaned) + ".jpg"
    }

    private static func formatShutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        if seconds >= 1.0 {
            return String(format: "%.1fs", seconds)
        }
        let denom = max(1, Int((1.0 / seconds).rounded()))
        return "1/\(denom)s"
    }
}
