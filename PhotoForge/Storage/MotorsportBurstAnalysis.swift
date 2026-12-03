import CoreGraphics
import Foundation
import ImageIO

struct MotorsportBurstInput: Sendable {
    let id: String
    let url: URL
    let captureDate: Date
}

struct MotorsportBurstPhotoScore: Identifiable {
    let input: MotorsportBurstInput
    let sharpness: Double?
    let exposureQuality: Double?
    let recommendationScore: Double?
    let rank: Int?

    var id: String { input.id }
}

struct MotorsportBurstGroup: Identifiable {
    let photos: [MotorsportBurstPhotoScore]

    var id: String { photos.first?.id ?? UUID().uuidString }
    var suggestedPhoto: MotorsportBurstPhotoScore? {
        photos.first { $0.rank == 1 }
    }
    var unscoredCount: Int {
        photos.filter { $0.recommendationScore == nil }.count
    }
}

enum MotorsportBurstAnalyzer {
    private struct Metrics: Sendable {
        let input: MotorsportBurstInput
        let sharpness: Double?
        let exposureQuality: Double?
    }

    static func analyze(_ inputs: [MotorsportBurstInput],
                        groupingInterval: TimeInterval) async -> [MotorsportBurstGroup] {
        let candidateGroups = groupInputs(inputs, groupingInterval: groupingInterval)
        let groupedMetrics = await Task.detached(priority: .utility) {
            candidateGroups.map { group in
                group.map { input in
                    let values = imageMetrics(at: input.url)
                    return Metrics(input: input,
                                   sharpness: values?.sharpness,
                                   exposureQuality: values?.exposureQuality)
                }
            }
        }.value

        return groupedMetrics.map(makeGroup)
    }

    private static func groupInputs(_ inputs: [MotorsportBurstInput],
                                    groupingInterval: TimeInterval) -> [[MotorsportBurstInput]] {
        let sorted = inputs.sorted { $0.captureDate < $1.captureDate }
        var groups: [[MotorsportBurstInput]] = []
        for input in sorted {
            if let previous = groups.last?.last,
               input.captureDate.timeIntervalSince(previous.captureDate) <= groupingInterval {
                groups[groups.count - 1].append(input)
            } else {
                groups.append([input])
            }
        }
        return groups.filter { $0.count > 1 }
    }

    private static func makeGroup(_ metrics: [Metrics]) -> MotorsportBurstGroup {
        let sharpnessValues = metrics.compactMap(\.sharpness)
        let minimumSharpness = sharpnessValues.min() ?? 0
        let maximumSharpness = sharpnessValues.max() ?? 0
        let sharpnessRange = maximumSharpness - minimumSharpness

        let ranked = metrics.map { metric -> (Metrics, Double?) in
            guard let sharpness = metric.sharpness,
                  let exposureQuality = metric.exposureQuality else {
                return (metric, nil)
            }
            let normalizedSharpness = sharpnessRange > 0
                ? (sharpness - minimumSharpness) / sharpnessRange
                : 0.5
            return (metric, normalizedSharpness * 0.7 + exposureQuality * 0.3)
        }
        let sorted = ranked.sorted {
            switch ($0.1, $1.1) {
            case let (left?, right?): return left > right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return $0.0.input.captureDate < $1.0.input.captureDate
            }
        }
        var nextRank = 1
        let photos = sorted.map { metric, score -> MotorsportBurstPhotoScore in
            let rank = score == nil ? nil : nextRank
            if score != nil { nextRank += 1 }
            let sharpnessScore: Double?
            if let value = metric.sharpness {
                sharpnessScore = sharpnessRange > 0
                    ? (value - minimumSharpness) / sharpnessRange
                    : 0.5
            } else {
                sharpnessScore = nil
            }
            return MotorsportBurstPhotoScore(input: metric.input,
                                             sharpness: sharpnessScore,
                                             exposureQuality: metric.exposureQuality,
                                             recommendationScore: score,
                                             rank: rank)
        }
        return MotorsportBurstGroup(photos: photos)
    }

    private static func imageMetrics(at url: URL) -> (sharpness: Double, exposureQuality: Double)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 192
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let width = image.width
        let height = image.height
        guard width > 2, height > 2 else { return nil }
        let bytesPerPixel = 4
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress,
                                          width: width,
                                          height: height,
                                          bitsPerComponent: 8,
                                          bytesPerRow: width * bytesPerPixel,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                            | CGBitmapInfo.byteOrder32Big.rawValue) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0,
                                           y: 0,
                                           width: CGFloat(width),
                                           height: CGFloat(height)))
            return true
        }
        guard rendered else { return nil }

        var luminance = [Double](repeating: 0, count: width * height)
        var clippedPixels = 0
        for index in 0..<(width * height) {
            let pixelIndex = index * bytesPerPixel
            let value = 0.2126 * Double(pixels[pixelIndex])
                + 0.7152 * Double(pixels[pixelIndex + 1])
                + 0.0722 * Double(pixels[pixelIndex + 2])
            luminance[index] = value
            if value <= 6 || value >= 249 { clippedPixels += 1 }
        }

        var laplacianSum = 0.0
        var laplacianSquaredSum = 0.0
        var sampleCount = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let value = 4 * luminance[index]
                    - luminance[index - 1]
                    - luminance[index + 1]
                    - luminance[index - width]
                    - luminance[index + width]
                laplacianSum += value
                laplacianSquaredSum += value * value
                sampleCount += 1
            }
        }
        guard sampleCount > 0 else { return nil }
        let mean = laplacianSum / Double(sampleCount)
        let variance = max(0, laplacianSquaredSum / Double(sampleCount) - mean * mean)
        let exposureQuality = 1 - Double(clippedPixels) / Double(width * height)
        return (variance, exposureQuality)
    }
}
