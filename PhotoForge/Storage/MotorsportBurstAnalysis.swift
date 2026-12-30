import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Vision

enum VisionWorkQueue {
    /// Dedicated serial GCD queue backed by libdispatch's overcommit pool.
    /// Vision's `VNImageRequestHandler.perform` internally enqueues GCD work and
    /// blocks the calling thread on a dispatch group; running it on Swift Concurrency's
    /// fixed-width cooperative pool deadlocks once all pool threads are occupied.
    private static let queue = DispatchQueue(
        label: "com.tapelessbus.photoforge.vision",
        qos: .userInitiated
    )

    static func run<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                let result = autoreleasepool { work() }
                continuation.resume(returning: result)
            }
        }
    }
}

enum BurstScoringProfile: String, CaseIterable, Identifiable, Codable, Sendable {
    case motorsportPanning
    case freezeAction
    case portraitEyes

    var id: String { rawValue }

    var label: String {
        switch self {
        case .motorsportPanning: return "Motorsport Panning"
        case .freezeAction: return "Freeze Action"
        case .portraitEyes: return "Portrait / Eyes"
        }
    }

    var shortLabel: String {
        switch self {
        case .motorsportPanning: return "Panning"
        case .freezeAction: return "Action"
        case .portraitEyes: return "Portrait"
        }
    }

    var description: String {
        switch self {
        case .motorsportPanning:
            return "Prioritizes subject tack-sharpness against a motion-streaked background."
        case .freezeAction:
            return "Prioritizes crisp peak subject detail and full-frame clarity."
        case .portraitEyes:
            return "Prioritizes detected faces and well-exposed skin tones."
        }
    }
}

enum BurstSubjectTargetKind: String, Codable, Sendable {
    case face
    case salientSubject
    case centerFallback

    var badgeLabel: String {
        switch self {
        case .face: return "Face"
        case .salientSubject: return "Subject"
        case .centerFallback: return "Center"
        }
    }

    var symbolName: String {
        switch self {
        case .face: return "face.smiling"
        case .salientSubject: return "viewfinder"
        case .centerFallback: return "scope"
        }
    }
}

struct BurstPickPlan: Identifiable, Sendable {
    let id = UUID()
    let profile: BurstScoringProfile
    let burstCount: Int
    let winnerIDs: [String]
    let nonWinnerIDs: [String]
    let winnerStarRating: Int
    let rejectNonWinners: Bool

    var winnerCount: Int { winnerIDs.count }
    var nonWinnerCount: Int { nonWinnerIDs.count }
}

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
    let subjectFocusScore: Double?
    let subjectConfidence: Double?
    let subjectTargetKind: BurstSubjectTargetKind?
    let normalizedSubjectBox: CGRect?
    let isAdvisorySoft: Bool
    let rawSubjectVariance: Double?

    var id: String { input.id }

    init(
        input: MotorsportBurstInput,
        sharpness: Double?,
        exposureQuality: Double?,
        panningSignal: Double?,
        recommendationScore: Double?,
        rank: Int?,
        subjectFocusScore: Double? = nil,
        subjectConfidence: Double? = nil,
        subjectTargetKind: BurstSubjectTargetKind? = nil,
        normalizedSubjectBox: CGRect? = nil,
        isAdvisorySoft: Bool = false,
        rawSubjectVariance: Double? = nil
    ) {
        self.input = input
        self.sharpness = sharpness
        self.exposureQuality = exposureQuality
        self.panningSignal = panningSignal
        self.recommendationScore = recommendationScore
        self.rank = rank
        self.subjectFocusScore = subjectFocusScore
        self.subjectConfidence = subjectConfidence
        self.subjectTargetKind = subjectTargetKind
        self.normalizedSubjectBox = normalizedSubjectBox
        self.isAdvisorySoft = isAdvisorySoft
        self.rawSubjectVariance = rawSubjectVariance
    }
}

struct MotorsportBurstGroup: Identifiable {
    let photos: [MotorsportBurstPhotoScore]

    var id: String { photos.first?.id ?? UUID().uuidString }
    var suggestedPhoto: MotorsportBurstPhotoScore? {
        photos.first { $0.rank == 1 }
    }
    var nonWinnerPhotos: [MotorsportBurstPhotoScore] {
        guard let winnerID = suggestedPhoto?.id ?? photos.first?.id else { return [] }
        return photos.filter { $0.id != winnerID }
    }
    var unscoredCount: Int {
        photos.filter { $0.recommendationScore == nil }.count
    }

    func pickPlan(
        profile: BurstScoringProfile,
        winnerStarRating: Int = 5,
        rejectNonWinners: Bool = false
    ) -> BurstPickPlan {
        let winner = suggestedPhoto ?? photos.first
        let winnerIDs = winner.map { [$0.id] } ?? []
        let winnerSet = Set(winnerIDs)
        let nonWinnerIDs = photos.map(\.id).filter { !winnerSet.contains($0) }
        return BurstPickPlan(
            profile: profile,
            burstCount: 1,
            winnerIDs: winnerIDs,
            nonWinnerIDs: nonWinnerIDs,
            winnerStarRating: min(5, max(1, winnerStarRating)),
            rejectNonWinners: rejectNonWinners
        )
    }

    static func batchPickPlan(
        groups: [MotorsportBurstGroup],
        profile: BurstScoringProfile,
        winnerStarRating: Int = 5,
        rejectNonWinners: Bool = false
    ) -> BurstPickPlan {
        var winnerIDs: [String] = []
        var winnerSet: Set<String> = []
        var nonWinnerIDs: [String] = []
        for group in groups {
            if let winner = group.suggestedPhoto ?? group.photos.first {
                if winnerSet.insert(winner.id).inserted {
                    winnerIDs.append(winner.id)
                }
                for photo in group.photos where photo.id != winner.id {
                    nonWinnerIDs.append(photo.id)
                }
            }
        }
        let dedupedNonWinners = nonWinnerIDs.filter { !winnerSet.contains($0) }
        return BurstPickPlan(
            profile: profile,
            burstCount: groups.count,
            winnerIDs: winnerIDs,
            nonWinnerIDs: dedupedNonWinners,
            winnerStarRating: min(5, max(1, winnerStarRating)),
            rejectNonWinners: rejectNonWinners
        )
    }
}

enum MotorsportBurstAnalyzer {
    private static let deviceRGBSpace = CGColorSpaceCreateDeviceRGB()
    private struct Metrics: Sendable {
        let input: MotorsportBurstInput
        let globalSharpness: Double?
        let subjectSharpness: Double?
        let exposureQuality: Double?
        let panningSignal: Double?
        let subjectConfidence: Double?
        let subjectTargetKind: BurstSubjectTargetKind?
        let normalizedSubjectBox: CGRect?
    }

    static func analyze(
        _ inputs: [MotorsportBurstInput],
        groupingInterval: TimeInterval,
        profile: BurstScoringProfile = .motorsportPanning
    ) async -> [MotorsportBurstGroup] {
        let candidateGroups = groupInputs(inputs, groupingInterval: groupingInterval)
        guard !candidateGroups.isEmpty else { return [] }

        let maxConcurrent = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 4
        let flattened: [(groupIndex: Int, photoIndex: Int, input: MotorsportBurstInput)] = candidateGroups.enumerated().flatMap { gIdx, group in
            group.enumerated().map { pIdx, input in
                (gIdx, pIdx, input)
            }
        }

        let groupedMetrics = await Task.detached(priority: .userInitiated) { () -> [[Metrics]] in
            var slots: [[Metrics?]] = candidateGroups.map { Array(repeating: nil, count: $0.count) }
            await withTaskGroup(of: (Int, Int, Metrics).self) { group in
                var nextIndex = 0
                let initial = min(maxConcurrent, flattened.count)
                while nextIndex < initial {
                    let taskItem = flattened[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        let metric = await computeMetric(for: taskItem.input, profile: profile)
                        return (taskItem.groupIndex, taskItem.photoIndex, metric)
                    }
                }
                while let (gIdx, pIdx, metric) = await group.next() {
                    slots[gIdx][pIdx] = metric
                    if nextIndex < flattened.count {
                        let taskItem = flattened[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            let metric = await computeMetric(for: taskItem.input, profile: profile)
                            return (taskItem.groupIndex, taskItem.photoIndex, metric)
                        }
                    }
                }
            }
            return slots.map { $0.compactMap { $0 } }
        }.value

        return groupedMetrics.map { makeGroup($0, profile: profile) }
    }

    private static func computeMetric(for input: MotorsportBurstInput, profile: BurstScoringProfile) async -> Metrics {
        let values = await imageMetrics(at: input.url, profile: profile)
        return Metrics(
            input: input,
            globalSharpness: values?.globalSharpness,
            subjectSharpness: values?.subjectSharpness,
            exposureQuality: values?.exposureQuality,
            panningSignal: values?.panningSignal,
            subjectConfidence: values?.subjectConfidence,
            subjectTargetKind: values?.subjectTargetKind,
            normalizedSubjectBox: values?.normalizedSubjectBox
        )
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

    private static func makeGroup(_ metrics: [Metrics], profile: BurstScoringProfile) -> MotorsportBurstGroup {
        let subjectValues = metrics.compactMap(\.subjectSharpness)
        let minSubject = subjectValues.min() ?? 0
        let maxSubject = subjectValues.max() ?? 0
        let subjectRange = maxSubject - minSubject

        let globalValues = metrics.compactMap(\.globalSharpness)
        let minGlobal = globalValues.min() ?? 0
        let maxGlobal = globalValues.max() ?? 0
        let globalRange = maxGlobal - minGlobal

        let ranked = metrics.map { metric -> (Metrics, Double?) in
            guard let subjectSharpness = metric.subjectSharpness,
                  let exposureQuality = metric.exposureQuality else {
                return (metric, nil)
            }
            let normalizedSubject = subjectRange > 0
                ? (subjectSharpness - minSubject) / subjectRange
                : 0.5
            let globalSharpness = metric.globalSharpness ?? subjectSharpness
            let normalizedGlobal = globalRange > 0
                ? (globalSharpness - minGlobal) / globalRange
                : 0.5
            let panningSignal = metric.panningSignal ?? 0.5

            let score: Double
            switch profile {
            case .motorsportPanning:
                score = normalizedSubject * 0.50
                    + exposureQuality * 0.20
                    + panningSignal * 0.30
            case .freezeAction:
                score = normalizedSubject * 0.65
                    + normalizedGlobal * 0.15
                    + exposureQuality * 0.20
            case .portraitEyes:
                let faceBonus = metric.subjectTargetKind == .face ? 0.15 : 0.03
                score = normalizedSubject * 0.60
                    + exposureQuality * 0.25
                    + faceBonus
            }
            return (metric, score)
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
            if let value = metric.subjectSharpness {
                sharpnessScore = subjectRange > 0
                    ? (value - minSubject) / subjectRange
                    : 0.5
            } else {
                sharpnessScore = nil
            }

            let isAdvisorySoft: Bool
            if let raw = metric.subjectSharpness {
                isAdvisorySoft = raw < 55.0 || (maxSubject >= 150.0 && raw < maxSubject * 0.28)
            } else {
                isAdvisorySoft = false
            }

            return MotorsportBurstPhotoScore(
                input: metric.input,
                sharpness: sharpnessScore,
                exposureQuality: metric.exposureQuality,
                panningSignal: metric.panningSignal,
                recommendationScore: score,
                rank: rank,
                subjectFocusScore: sharpnessScore,
                subjectConfidence: metric.subjectConfidence,
                subjectTargetKind: metric.subjectTargetKind,
                normalizedSubjectBox: metric.normalizedSubjectBox,
                isAdvisorySoft: isAdvisorySoft,
                rawSubjectVariance: metric.subjectSharpness
            )
        }
        return MotorsportBurstGroup(photos: photos)
    }

    private struct RawImageMetrics {
        let globalSharpness: Double
        let subjectSharpness: Double
        let exposureQuality: Double
        let panningSignal: Double?
        let subjectConfidence: Double
        let subjectTargetKind: BurstSubjectTargetKind
        let normalizedSubjectBox: CGRect
    }

    private struct DecodedBurstFrame {
        let width: Int
        let height: Int
        let visionImage: CGImage
        let luminance: [Float]
        let clippedPixels: Int
    }

    private static func imageMetrics(at url: URL, profile: BurstScoringProfile) async -> RawImageMetrics? {
        guard let frame = decodeAndRender(at: url) else { return nil }
        let subject = await VisionWorkQueue.run {
            detectSubjectBox(in: frame.visionImage, width: frame.width, height: frame.height, profile: profile)
        }
        return computeLaplacianMetrics(from: frame, subject: subject)
    }

    private static func decodeAndRender(at url: URL) -> DecodedBurstFrame? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(
                url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) else { return nil }

            let fastOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceShouldCache: false
            ]
            var decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOptions as CFDictionary)
            if decoded == nil || max(decoded!.width, decoded!.height) < 96 {
                let fullOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512,
                    kCGImageSourceShouldCache: false
                ]
                if let fallback = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOptions as CFDictionary) {
                    decoded = fallback
                }
            }
            guard let image = decoded else { return nil }

            let width = image.width
            let height = image.height
            guard width > 4, height > 4 else { return nil }

            let bytesPerPixel = 4
            let pixelCount = width * height
            var pixels = [UInt8](repeating: 0, count: pixelCount * bytesPerPixel)
            var visionCGImage: CGImage?
            let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * bytesPerPixel,
                    space: Self.deviceRGBSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        | CGBitmapInfo.byteOrder32Big.rawValue
                ) else {
                    return false
                }
                context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
                visionCGImage = context.makeImage()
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

            return DecodedBurstFrame(
                width: width,
                height: height,
                visionImage: visionCGImage ?? image,
                luminance: luminance,
                clippedPixels: clippedPixels
            )
        }
    }

    private static func computeLaplacianMetrics(
        from frame: DecodedBurstFrame,
        subject: (box: CGRect, kind: BurstSubjectTargetKind, confidence: Double)
    ) -> RawImageMetrics? {
        let width = frame.width
        let height = frame.height
        let pixelCount = width * height
        let luminance = frame.luminance
        let clippedPixels = frame.clippedPixels

        let box = subject.box
        let xStart = max(1, min(width - 2, Int(floor(box.minX * Double(width)))))
        let xEnd = max(xStart + 1, min(width - 1, Int(ceil(box.maxX * Double(width)))))
        let yStart = max(1, min(height - 2, Int(floor(box.minY * Double(height)))))
        let yEnd = max(yStart + 1, min(height - 1, Int(ceil(box.maxY * Double(height)))))

        var allSum = 0.0
        var allSqSum = 0.0
        var allCount = 0

        var subjSum = 0.0
        var subjSqSum = 0.0
        var subjCount = 0

        var laplacianRow = [Float](repeating: 0, count: width)
        luminance.withUnsafeBufferPointer { lumBuf in
            let lumPtr = lumBuf.baseAddress!
            laplacianRow.withUnsafeMutableBufferPointer { lapBuf in
                let lapPtr = lapBuf.baseAddress!
                let interiorLen = vDSP_Length(width - 2)
                let subjCols = xEnd - xStart
                let subjLen = vDSP_Length(max(0, subjCols))

                for y in 1..<(height - 1) {
                    let row = y * width
                    for x in 1..<(width - 1) {
                        let idx = row + x
                        lapPtr[x] = 4 * lumPtr[idx]
                            - lumPtr[idx - 1]
                            - lumPtr[idx + 1]
                            - lumPtr[idx - width]
                            - lumPtr[idx + width]
                    }

                    var rowSum: Float = 0
                    var rowSqSum: Float = 0
                    vDSP_sve(lapPtr + 1, 1, &rowSum, interiorLen)
                    vDSP_svesq(lapPtr + 1, 1, &rowSqSum, interiorLen)
                    allSum += Double(rowSum)
                    allSqSum += Double(rowSqSum)
                    allCount += (width - 2)

                    if y >= yStart && y < yEnd && subjCols > 0 {
                        var sSum: Float = 0
                        var sSqSum: Float = 0
                        vDSP_sve(lapPtr + xStart, 1, &sSum, subjLen)
                        vDSP_svesq(lapPtr + xStart, 1, &sSqSum, subjLen)
                        subjSum += Double(sSum)
                        subjSqSum += Double(sSqSum)
                        subjCount += subjCols
                    }
                }
            }
        }

        guard allCount > 0 else { return nil }
        let allMean = allSum / Double(allCount)
        let globalVariance = max(0, allSqSum / Double(allCount) - allMean * allMean)

        let subjectVariance: Double
        if subjCount > 0 {
            let sMean = subjSum / Double(subjCount)
            subjectVariance = max(0, subjSqSum / Double(subjCount) - sMean * sMean)
        } else {
            subjectVariance = globalVariance
        }

        let bgCount = allCount - subjCount
        let panningSignal: Double?
        if subjCount > 0, bgCount > 0 {
            let bgSum = allSum - subjSum
            let bgSqSum = allSqSum - subjSqSum
            let bMean = bgSum / Double(bgCount)
            let bgVariance = max(0, bgSqSum / Double(bgCount) - bMean * bMean)
            let total = subjectVariance + bgVariance
            panningSignal = total > 0 ? subjectVariance / total : nil
        } else {
            panningSignal = nil
        }

        let exposureQuality = 1 - Double(clippedPixels) / Double(pixelCount)
        return RawImageMetrics(
            globalSharpness: globalVariance,
            subjectSharpness: subjectVariance,
            exposureQuality: exposureQuality,
            panningSignal: panningSignal,
            subjectConfidence: subject.confidence,
            subjectTargetKind: subject.kind,
            normalizedSubjectBox: box
        )
    }

    private static func detectSubjectBox(
        in cgImage: CGImage,
        width: Int,
        height: Int,
        profile: BurstScoringProfile
    ) -> (box: CGRect, kind: BurstSubjectTargetKind, confidence: Double) {
        let fallback = (
            box: CGRect(x: 0.28, y: 0.28, width: 0.44, height: 0.44),
            kind: BurstSubjectTargetKind.centerFallback,
            confidence: 0.0
        )
        guard width >= 32, height >= 32 else { return fallback }

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])

        if profile == .portraitEyes {
            if let face = runFaceDetection(handler: handler) {
                return face
            }
            if let salient = runSaliencyDetection(handler: handler) {
                return salient
            }
            return fallback
        } else {
            if let salient = runSaliencyDetection(handler: handler) {
                return salient
            }
            if let face = runFaceDetection(handler: handler) {
                return face
            }
            return fallback
        }
    }

    private static func runFaceDetection(
        handler: VNImageRequestHandler
    ) -> (box: CGRect, kind: BurstSubjectTargetKind, confidence: Double)? {
        let request = VNDetectFaceRectanglesRequest()
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let bestFace = request.results?.max(by: {
            ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height)
        }) else {
            return nil
        }
        let rect = topLeftClampedBox(fromVisionBoundingBox: bestFace.boundingBox)
        return (rect, .face, Double(bestFace.confidence))
    }

    private static func runSaliencyDetection(
        handler: VNImageRequestHandler
    ) -> (box: CGRect, kind: BurstSubjectTargetKind, confidence: Double)? {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first,
              let objects = observation.salientObjects,
              let best = objects.max(by: {
                  ($0.boundingBox.width * $0.boundingBox.height) * CGFloat($0.confidence)
                      < ($1.boundingBox.width * $1.boundingBox.height) * CGFloat($1.confidence)
              }) else {
            return nil
        }
        let rect = topLeftClampedBox(fromVisionBoundingBox: best.boundingBox)
        guard rect.width >= 0.05 && rect.height >= 0.05 else { return nil }
        return (rect, .salientSubject, Double(best.confidence))
    }

    private static func topLeftClampedBox(fromVisionBoundingBox visionBox: CGRect) -> CGRect {
        let minSpan = 0.14
        let rawWidth = max(minSpan, Double(visionBox.width))
        let rawHeight = max(minSpan, Double(visionBox.height))
        let cx = Double(visionBox.midX)
        let cy = 1.0 - Double(visionBox.midY)

        let x0 = max(0.0, min(1.0 - minSpan, cx - rawWidth / 2))
        let y0 = max(0.0, min(1.0 - minSpan, cy - rawHeight / 2))
        let x1 = min(1.0, max(x0 + minSpan, cx + rawWidth / 2))
        let y1 = min(1.0, max(y0 + minSpan, cy + rawHeight / 2))
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

