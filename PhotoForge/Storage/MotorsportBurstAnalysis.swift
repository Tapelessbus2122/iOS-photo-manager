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
    let panningSignal: Double?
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
        let panningSignal: Double?
    }

    static func analyze(_ inputs: [MotorsportBurstInput],
                        groupingInterval: TimeInterval) async -> [MotorsportBurstGroup] {
        let candidateGroups = groupInputs(inputs, groupingInterval: groupingInterval)
        guard !candidateGroups.isEmpty else { return [] }

        let maxConcurrent = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 4
        let flattened: [(groupIndex: Int, photoIndex: Int, input: MotorsportBurstInput)] = candidateGroups.enumerated().flatMap { gIdx, group in
            group.enumerated().map { pIdx, input in
                (gIdx, pIdx, input)
            }
        }

        let groupedMetrics = await Task.detached(priority: .utility) { () -> [[Metrics]] in
            var slots: [[Metrics?]] = candidateGroups.map { Array(repeating: nil, count: $0.count) }
            await withTaskGroup(of: (Int, Int, Metrics).self) { group in
                var nextIndex = 0
                let initial = min(maxConcurrent, flattened.count)
                while nextIndex < initial {
                    let taskItem = flattened[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        let values = imageMetrics(at: taskItem.input.url)
                        let metric = Metrics(
                            input: taskItem.input,
                            sharpness: values?.sharpness,
                            exposureQuality: values?.exposureQuality,
                            panningSignal: values?.panningSignal
                        )
                        return (taskItem.groupIndex, taskItem.photoIndex, metric)
                    }
                }
                while let (gIdx, pIdx, metric) = await group.next() {
                    slots[gIdx][pIdx] = metric
                    if nextIndex < flattened.count {
                        let taskItem = flattened[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            let values = imageMetrics(at: taskItem.input.url)
                            let metric = Metrics(
                                input: taskItem.input,
                                sharpness: values?.sharpness,
                                exposureQuality: values?.exposureQuality,
                                panningSignal: values?.panningSignal
                            )
                            return (taskItem.groupIndex, taskItem.photoIndex, metric)
                        }
                    }
                }
            }
            return slots.map { $0.compactMap { $0 } }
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
            let panningSignal = metric.panningSignal ?? 0.5
            return (metric, normalizedSharpness * 0.6
                    + exposureQuality * 0.25
                    + panningSignal * 0.15)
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
                                             panningSignal: metric.panningSignal,
                                             recommendationScore: score,
                                             rank: rank)
        }
        return MotorsportBurstGroup(photos: photos)
    }

    private static func imageMetrics(at url: URL) -> (sharpness: Double,
                                                       exposureQuality: Double,
                                                       panningSignal: Double?)? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(
                url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) else { return nil }

            let fastOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 192,
                kCGImageSourceShouldCache: false
            ]
            var decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOptions as CFDictionary)
            if decoded == nil || max(decoded!.width, decoded!.height) < 64 {
                let fullOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 192,
                    kCGImageSourceShouldCache: false
                ]
                if let fallback = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOptions as CFDictionary) {
                    decoded = fallback
                }
            }
            guard let image = decoded else { return nil }

            let width = image.width
            let height = image.height
            guard width > 2, height > 2 else { return nil }
            let bytesPerPixel = 4
            let pixelCount = width * height
            var pixels = [UInt8](repeating: 0, count: pixelCount * bytesPerPixel)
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

            var luminance = [Float](repeating: 0, count: pixelCount)
            var clippedPixels = 0
            pixels.withUnsafeBufferPointer { pixelPtr in
                let base = pixelPtr.baseAddress!
                luminance.withUnsafeMutableBufferPointer { lumBuf in
                    let lumPtr = lumBuf.baseAddress!
                    for index in 0..<pixelCount {
                        let pixelIndex = index * bytesPerPixel
                        let value = 0.2126 * Float(base[pixelIndex])
                            + 0.7152 * Float(base[pixelIndex + 1])
                            + 0.0722 * Float(base[pixelIndex + 2])
                        lumPtr[index] = value
                        if value <= 6 || value >= 249 { clippedPixels += 1 }
                    }
                }
            }

            let centerXStart = Int(Double(width) * 0.3)
            let centerXEnd = Int(Double(width) * 0.7)
            let centerYStart = Int(Double(height) * 0.3)
            let centerYEnd = Int(Double(height) * 0.7)

            var allSum = 0.0
            var allSqSum = 0.0
            var allCount = 0

            var centerSum = 0.0
            var centerSqSum = 0.0
            var centerCount = 0

            var bgSum = 0.0
            var bgSqSum = 0.0
            var bgCount = 0

            luminance.withUnsafeBufferPointer { lumBuf in
                let lumPtr = lumBuf.baseAddress!
                for y in 1..<(height - 1) {
                    let row = y * width
                    let inCenterY = y >= centerYStart && y < centerYEnd
                    for x in 1..<(width - 1) {
                        let index = row + x
                        let value = Double(
                            4 * lumPtr[index]
                                - lumPtr[index - 1]
                                - lumPtr[index + 1]
                                - lumPtr[index - width]
                                - lumPtr[index + width]
                        )
                        let sq = value * value
                        allSum += value
                        allSqSum += sq
                        allCount += 1

                        if inCenterY && x >= centerXStart && x < centerXEnd {
                            centerSum += value
                            centerSqSum += sq
                            centerCount += 1
                        } else {
                            bgSum += value
                            bgSqSum += sq
                            bgCount += 1
                        }
                    }
                }
            }

            guard allCount > 0 else { return nil }
            let allMean = allSum / Double(allCount)
            let variance = max(0, allSqSum / Double(allCount) - allMean * allMean)

            let panningSignal: Double?
            if centerCount > 0, bgCount > 0 {
                let cMean = centerSum / Double(centerCount)
                let cVar = max(0, centerSqSum / Double(centerCount) - cMean * cMean)
                let bMean = bgSum / Double(bgCount)
                let bVar = max(0, bgSqSum / Double(bgCount) - bMean * bMean)
                let total = cVar + bVar
                panningSignal = total > 0 ? cVar / total : nil
            } else {
                panningSignal = nil
            }

            let exposureQuality = 1 - Double(clippedPixels) / Double(pixelCount)
            return (variance, exposureQuality, panningSignal)
        }
    }
}
