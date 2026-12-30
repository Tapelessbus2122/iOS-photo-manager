import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum MediaKind: String, Codable, Equatable, Hashable, Sendable {
    case photo
    case video
}

extension PhotoFileFormat {
    static let videoExtensionsUpper: Set<String> = [
        "MP4", "MOV", "M4V", "MTS", "M2TS"
    ]

    static let videoExtensionsLower: Set<String> = Set(videoExtensionsUpper.map { $0.lowercased() })

    static let allMediaExtensionsUpper: Set<String> = allPhotoExtensionsUpper.union(videoExtensionsUpper)
    static let allMediaExtensionsLower: Set<String> = allPhotoExtensionsLower.union(videoExtensionsLower)

    nonisolated static func isVideo(_ filename: String) -> Bool {
        videoExtensionsUpper.contains(extensionUpper(of: filename))
    }

    nonisolated static func isMedia(_ filename: String) -> Bool {
        allMediaExtensionsUpper.contains(extensionUpper(of: filename))
    }

    nonisolated static func mediaKind(for filename: String) -> MediaKind {
        isVideo(filename) ? .video : .photo
    }
}

struct VideoClipMetadata: Codable, Equatable, Hashable, Sendable {
    var durationSeconds: Double
    var nominalFrameRate: Double
    var width: Int
    var height: Int
    var creationDate: Date?
    var cameraModel: String?
    var codecDescription: String?

    var isHighFrameRate: Bool {
        nominalFrameRate >= 99.0
    }

    var formattedDuration: String {
        let total = max(0, Int(durationSeconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    var frameRateBadge: String? {
        guard nominalFrameRate >= 47.0 else { return nil }
        return "\(Int(nominalFrameRate.rounded()))fps"
    }

    var resolutionBadge: String? {
        guard width > 0, height > 0 else { return nil }
        let longEdge = max(width, height)
        if longEdge >= 7600 { return "8K" }
        if longEdge >= 3800 { return "4K" }
        if longEdge >= 1900 { return "1080p" }
        return "\(width)×\(height)"
    }
}

enum VideoCompanionMatcher {
    /// Finds Sony M01.XML / .XML metadata sidecars and S03.MP4 / SUB proxy clips paired with a camera video file.
    static func companionFiles(for videoURL: URL, fileManager: FileManager = .default) -> [URL] {
        guard PhotoFileFormat.isVideo(videoURL.lastPathComponent) else { return [] }
        let folder = videoURL.deletingLastPathComponent()
        let contents = (try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let subDir = folder.appendingPathComponent("SUB", isDirectory: true)
        let subContents: [URL]
        if fileManager.fileExists(atPath: subDir.path) {
            subContents = (try? fileManager.contentsOfDirectory(
                at: subDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        } else {
            subContents = []
        }
        return companionFiles(for: videoURL, inDirectoryContents: contents, subDirectoryContents: subContents)
    }

    static func companionFiles(
        for videoURL: URL,
        inDirectoryContents contents: [URL],
        subDirectoryContents: [URL] = []
    ) -> [URL] {
        guard PhotoFileFormat.isVideo(videoURL.lastPathComponent) else { return [] }
        let stem = videoURL.deletingPathExtension().lastPathComponent
        let upperStem = stem.uppercased()
        let expectedXMLM01 = "\(upperStem)M01"
        let expectedProxyS03 = "\(upperStem)S03"

        var matches: [URL] = []
        var seenPaths = Set<String>([videoURL.standardizedFileURL.path])

        @inline(__always)
        func scan(_ items: [URL], isSubDirectory: Bool) {
            for item in items where !item.hasDirectoryPath {
                let filename = item.lastPathComponent
                let ext = PhotoFileFormat.extensionUpper(of: filename)
                guard ext == "XML" || ext == "MP4" || ext == "MOV" || ext == "XMP" else {
                    continue
                }
                let itemStem = item.deletingPathExtension().lastPathComponent.uppercased()
                let isXMCSidecar = (ext == "XML") && (itemStem == upperStem || itemStem == expectedXMLM01)
                let isProxyMP4 = (ext == "MP4" || ext == "MOV") &&
                    (itemStem == expectedProxyS03 || (isSubDirectory && itemStem.hasPrefix(upperStem)))
                let isXMPSidecar = (ext == "XMP") && itemStem == upperStem

                guard isXMCSidecar || isProxyMP4 || isXMPSidecar else {
                    continue
                }
                let path = item.standardizedFileURL.path
                if seenPaths.insert(path).inserted {
                    matches.append(item)
                }
            }
        }

        scan(contents, isSubDirectory: false)
        scan(subDirectoryContents, isSubDirectory: true)
        return matches.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func companionTargetFilename(
        for companionURL: URL,
        renamedVideoStem: String,
        originalVideoURL: URL
    ) -> String {
        let origStem = originalVideoURL.deletingPathExtension().lastPathComponent
        let compStem = companionURL.deletingPathExtension().lastPathComponent
        let suffix: String
        if compStem.count > origStem.count, compStem.uppercased().hasPrefix(origStem.uppercased()) {
            suffix = String(compStem.dropFirst(origStem.count))
        } else {
            suffix = ""
        }
        let ext = companionURL.pathExtension
        return ext.isEmpty ? "\(renamedVideoStem)\(suffix)" : "\(renamedVideoStem)\(suffix).\(ext)"
    }

    static func parseSonyXMLCameraModel(from xmlURL: URL) -> String? {
        guard let data = try? Data(contentsOf: xmlURL),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        if let range = text.range(of: "modelName=\"") {
            let tail = text[range.upperBound...]
            if let endQuote = tail.firstIndex(of: "\"") {
                let value = String(tail[..<endQuote]).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }
}

enum VideoToolkit {
    private static let metadataCache: NSCache<NSString, BoxedVideoMetadata> = {
        let cache = NSCache<NSString, BoxedVideoMetadata>()
        cache.countLimit = 500
        _ = memoryWarningObserver
        return cache
    }()

    private static let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 100
        cache.totalCostLimit = 32 * 1024 * 1024
        _ = memoryWarningObserver
        return cache
    }()

    private static let memoryWarningObserver: NSObjectProtocol = {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            metadataCache.removeAllObjects()
            thumbnailCache.removeAllObjects()
        }
    }()

    private final class BoxedVideoMetadata: NSObject {
        let metadata: VideoClipMetadata
        init(_ metadata: VideoClipMetadata) { self.metadata = metadata }
    }

    static func loadMetadata(url: URL, asset: AVURLAsset? = nil) async -> VideoClipMetadata {
        let key = url.standardizedFileURL.path as NSString
        if let cached = metadataCache.object(forKey: key) {
            return cached.metadata
        }

        let resolvedAsset = asset ?? AVURLAsset(url: url)
        var durationSeconds: Double = 0
        var fps: Double = 0
        var width = 0
        var height = 0
        var creationDate: Date?
        var cameraModel: String?

        if let (duration, creationItem, tracks) = try? await resolvedAsset.load(.duration, .creationDate, .tracks) {
            let secs = CMTimeGetSeconds(duration)
            if secs.isFinite && secs > 0 {
                durationSeconds = secs
            }
            if let creationItem {
                creationDate = try? await creationItem.load(.dateValue)
            }
            if let videoTrack = tracks.first(where: { $0.mediaType == .video }) {
                if let (nominal, size, transform) = try? await videoTrack.load(.nominalFrameRate, .naturalSize, .preferredTransform) {
                    if nominal.isFinite {
                        fps = Double(nominal)
                    }
                    let oriented = size.applying(transform)
                    width = Int(abs(oriented.width).rounded())
                    height = Int(abs(oriented.height).rounded())
                }
            }
        }

        let companions = VideoCompanionMatcher.companionFiles(for: url)
        for comp in companions where PhotoFileFormat.extensionUpper(of: comp.lastPathComponent) == "XML" {
            if let model = VideoCompanionMatcher.parseSonyXMLCameraModel(from: comp) {
                cameraModel = model
                break
            }
        }

        if creationDate == nil {
            creationDate = (try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate]) as? Date
        }

        let result = VideoClipMetadata(
            durationSeconds: durationSeconds,
            nominalFrameRate: fps,
            width: width,
            height: height,
            creationDate: creationDate,
            cameraModel: cameraModel,
            codecDescription: nil
        )
        metadataCache.setObject(BoxedVideoMetadata(result), forKey: key)
        return result
    }

    static func generateThumbnailSync(url: URL, maxPixel: CGFloat = 360, cacheInMemory: Bool = true) -> UIImage? {
        let cacheKey = "\(url.standardizedFileURL.path)#\(Int(maxPixel))" as NSString
        if cacheInMemory, let cached = thumbnailCache.object(forKey: cacheKey) {
            return cached
        }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity

        var imageRef: CGImage?
        imageRef = try? generator.copyCGImage(at: .zero, actualTime: nil)
        if imageRef == nil {
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
            let fallbackTime = CMTime(seconds: 0.1, preferredTimescale: 600)
            imageRef = try? generator.copyCGImage(at: fallbackTime, actualTime: nil)
        }
        guard let cgImage = imageRef else { return nil }
        let uiImage = UIImage(cgImage: cgImage)
        if cacheInMemory {
            let cost = max(1, cgImage.bytesPerRow * cgImage.height)
            thumbnailCache.setObject(uiImage, forKey: cacheKey, cost: cost)
        }
        return uiImage
    }

    static func extractFrame(
        from videoURL: URL,
        atSeconds seconds: Double,
        format: PhotoExportFormat,
        quality: Double = 0.95,
        to destinationURL: URL
    ) async throws {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        let cgImage: CGImage = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                generator.generateCGImageAsynchronously(for: time) { image, _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let image {
                        continuation.resume(returning: image)
                    } else {
                        continuation.resume(throwing: RemoteError.protocolError("Could not extract frame at \(seconds)s."))
                    }
                }
            }
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }

        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }

        var props: [CFString: Any] = [:]
        if format.supportsQuality {
            props[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.1), 1.0)
        }
        CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
