import CoreImage
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Decodes a RAW file with Apple's RAW pipeline and exposes it in linear
/// Rec.2020, the colour space the RawForge TreeNet models were trained in.
struct DecodedRaw {
    let url: URL
    let filter: CIRAWFilter
    let image: CIImage
    let width: Int
    let height: Int
    let iso: Double
    let make: String
    let model: String
    let orientation: UInt32
    let captureDate: Date?
    let exposureTime: Double?
    let fNumber: Double?
    let focalLength: Double?
    let focalLengthIn35mm: UInt16?
    let exposureBias: Double?
    let lensMake: String?
    let lensModel: String?
    let gpsLatitude: Double?
    let gpsLongitude: Double?
    let gpsAltitude: Double?

    var megapixels: Double { Double(width * height) / 1_000_000 }
}

enum RawDecoderError: LocalizedError {
    case unreadable(URL)
    case noImage(URL)
    case unsupported(URL)

    var errorDescription: String? {
        switch self {
        case .unreadable(let url): return "Could not open \(url.lastPathComponent)."
        case .noImage(let url): return "No image data found in \(url.lastPathComponent)."
        case .unsupported(let url): return "This device cannot decode \(url.lastPathComponent) as RAW."
        }
    }
}

enum RawDecoder {
    private static let exifDateLock = NSLock()
    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    /// Neutral settings: leave the decode as close to scene-referred data as
    /// Apple allows, with all of Core Image's look controls disabled.
    static func makeFilter(url: URL) throws -> CIRAWFilter {
        let filter = CIRAWFilter(imageURL: url)
            ?? (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { CIRAWFilter(imageData: $0) }
        guard let filter else { throw RawDecoderError.unreadable(url) }
        filter.isDraftModeEnabled = false
        filter.isLensCorrectionEnabled = false
        filter.isGamutMappingEnabled = false
        filter.extendedDynamicRangeAmount = 0
        filter.boostAmount = 0
        filter.boostShadowAmount = 0
        filter.contrastAmount = 0
        filter.detailAmount = 0
        filter.sharpnessAmount = 0
        filter.localToneMapAmount = 0
        filter.luminanceNoiseReductionAmount = 0
        filter.colorNoiseReductionAmount = 0
        // Keep sensor orientation in the pixels; the DNG carries the tag.
        filter.orientation = .up
        return filter
    }

    static func decode(url: URL) throws -> DecodedRaw {
        let filter = try makeFilter(url: url)
        guard let output = filter.outputImage, output.extent.width > 0, output.extent.height > 0 else {
            throw RawDecoderError.noImage(url)
        }

        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let props = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary).flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, sourceOptions as CFDictionary) as? [CFString: Any]
        } ?? [:]

        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]

        var iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue ?? 0
        if iso <= 0 { iso = 400 }

        let make = (tiff[kCGImagePropertyTIFFMake] as? String) ?? "Camera"
        let model = (tiff[kCGImagePropertyTIFFModel] as? String) ?? "Unknown"
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let date = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        let captureDate: Date?
        if let date {
            exifDateLock.lock()
            captureDate = exifDateFormatter.date(from: date)
            exifDateLock.unlock()
        } else {
            captureDate = nil
        }

        let exposureTime = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
        let fNumber = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
        let focalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
        let focalLengthIn35mm = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber).flatMap {
            $0.intValue > 0 && $0.intValue <= Int(UInt16.max) ? UInt16($0.intValue) : nil
        }
        let exposureBias = (exif[kCGImagePropertyExifExposureBiasValue] as? NSNumber)?.doubleValue
        let rawLensMake = (exif[kCGImagePropertyExifLensMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lensMake = rawLensMake?.isEmpty == false ? rawLensMake : nil
        let rawLensModel = (exif[kCGImagePropertyExifLensModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lensModel = rawLensModel?.isEmpty == false ? rawLensModel : nil

        let rawLatitude = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue
        let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased()
        let gpsLatitude = rawLatitude.map { latRef == "S" ? -abs($0) : abs($0) }

        let rawLongitude = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue
        let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased()
        let gpsLongitude = rawLongitude.map { lonRef == "W" ? -abs($0) : abs($0) }

        let rawAltitude = (gps[kCGImagePropertyGPSAltitude] as? NSNumber)?.doubleValue
        let altRef = (gps[kCGImagePropertyGPSAltitudeRef] as? NSNumber)?.intValue
        let gpsAltitude = rawAltitude.map { altRef == 1 ? -abs($0) : abs($0) }

        return DecodedRaw(
            url: url,
            filter: filter,
            image: output,
            width: Int(output.extent.width.rounded()),
            height: Int(output.extent.height.rounded()),
            iso: iso,
            make: make,
            model: model,
            orientation: orientation,
            captureDate: captureDate,
            exposureTime: exposureTime,
            fNumber: fNumber,
            focalLength: focalLength,
            focalLengthIn35mm: focalLengthIn35mm,
            exposureBias: exposureBias,
            lensMake: lensMake,
            lensModel: lensModel,
            gpsLatitude: gpsLatitude,
            gpsLongitude: gpsLongitude,
            gpsAltitude: gpsAltitude
        )
    }

    static let srgbSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static let sharedGPUContext: CIContext = {
        registerMemoryWarningObserverIfNeeded()
        return makeContext(softwareRenderer: false)
    }()

    static let sharedCPUContext: CIContext = {
        registerMemoryWarningObserverIfNeeded()
        return makeContext(softwareRenderer: true)
    }()

    static let linearToSRGBDisplayContext: CIContext = {
        registerMemoryWarningObserverIfNeeded()
        return CIContext(options: [
            .workingColorSpace: linearSpace,
            .outputColorSpace: srgbSpace,
            .cacheIntermediates: false,
        ])
    }()

    private static let memoryObserverLock = NSLock()
    private static var memoryObserver: NSObjectProtocol?

    private static func registerMemoryWarningObserverIfNeeded() {
        memoryObserverLock.lock()
        defer { memoryObserverLock.unlock() }
        guard memoryObserver == nil else { return }
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            sharedGPUContext.clearCaches()
            sharedCPUContext.clearCaches()
            linearToSRGBDisplayContext.clearCaches()
        }
    }

    /// Linear Rec.2020 working space, half float, no intermediate caching so
    /// large tiles do not pile up in memory.
    static func makeContext(softwareRenderer: Bool = false) -> CIContext {
        let space = linearSpace
        let options: [CIContextOption: Any] = [
            .workingColorSpace: space,
            .outputColorSpace: space,
            .workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue),
            .cacheIntermediates: false,
            .useSoftwareRenderer: softwareRenderer,
        ]
        return CIContext(options: options)
    }

    /// Linear Rec.2020: CoreGraphics exposes it only through its ICC name.
    static let linearSpace: CGColorSpace = {
        for name in ["kCGColorSpaceExtendedLinearITUR_2020", "kCGColorSpaceExtendedLinearSRGB"] {
            if let space = CGColorSpace(name: name as CFString) { return space }
        }
        return CGColorSpaceCreateDeviceRGB()
    }()
}
