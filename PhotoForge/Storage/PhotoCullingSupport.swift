import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UIKit
import Vision

@MainActor
final class PhotoCullingPreferences: ObservableObject {
    static let shared = PhotoCullingPreferences()
    static let autoAdvanceDefaultsKey = "photoforge.autoAdvanceAfterCull"
    static let panCheckRegionSizeDefaultsKey = "photoforge.panCheckRegionSize"

    private let defaults: UserDefaults

    /// Defaults to `false` (OFF) and persists user changes across launches.
    @Published var autoAdvanceAfterCull: Bool {
        didSet {
            defaults.set(autoAdvanceAfterCull, forKey: Self.autoAdvanceDefaultsKey)
        }
    }

    /// Defaults to `.medium` and persists across photos and launches.
    @Published var panCheckRegionSize: PanCheckRegionSize {
        didSet {
            defaults.set(panCheckRegionSize.rawValue, forKey: Self.panCheckRegionSizeDefaultsKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.autoAdvanceDefaultsKey) == nil {
            self.autoAdvanceAfterCull = false
        } else {
            self.autoAdvanceAfterCull = defaults.bool(forKey: Self.autoAdvanceDefaultsKey)
        }
        if let raw = defaults.string(forKey: Self.panCheckRegionSizeDefaultsKey),
           let decoded = PanCheckRegionSize(rawValue: raw) {
            self.panCheckRegionSize = decoded
        } else {
            self.panCheckRegionSize = .medium
        }
    }
}

enum PhotoCompareLayoutMode: Int, CaseIterable, Identifiable, Sendable {
    case twoUp = 2
    case threeUp = 3
    case fourUp = 4

    var id: Int { rawValue }

    var title: String {
        "\(rawValue)-Up"
    }

    var symbol: String {
        switch self {
        case .twoUp: return "rectangle.split.2x1"
        case .threeUp: return "rectangle.split.3x1"
        case .fourUp: return "square.grid.2x2"
        }
    }
}

struct PhotoCompareLoserState: Equatable, Sendable {
    let id: String
    let previousRejected: Bool
}

enum PhotoCompareUndoRecord: Equatable, Sendable {
    case cut(
        itemID: String,
        slotIndex: Int,
        previousRejected: Bool,
        swappedInID: String?
    )
    case pickWinner(
        winnerID: String,
        previousWinnerRating: Int,
        previousWinnerRejected: Bool,
        losers: [PhotoCompareLoserState],
        rejectApplied: Bool,
        previousActiveIDs: [String],
        previousQueuedIDs: [String]
    )
}

struct PhotoCompareQueueState: Equatable, Sendable {
    var activeIDs: [String]
    var queuedIDs: [String]
    var layoutMode: PhotoCompareLayoutMode
    var undoStack: [PhotoCompareUndoRecord] = []

    init(itemIDs: [String], preferredLayout: PhotoCompareLayoutMode? = nil) {
        var seen = Set<String>()
        var deduplicated: [String] = []
        for id in itemIDs where seen.insert(id).inserted {
            deduplicated.append(id)
        }

        let resolvedLayout: PhotoCompareLayoutMode
        if let preferredLayout {
            resolvedLayout = preferredLayout
        } else if deduplicated.count >= 4 {
            resolvedLayout = .fourUp
        } else if deduplicated.count == 3 {
            resolvedLayout = .threeUp
        } else {
            resolvedLayout = .twoUp
        }

        self.layoutMode = resolvedLayout
        let slotCount = min(resolvedLayout.rawValue, deduplicated.count)
        self.activeIDs = Array(deduplicated.prefix(slotCount))
        self.queuedIDs = Array(deduplicated.dropFirst(slotCount))
    }

    var totalRemainingCount: Int {
        activeIDs.count + queuedIDs.count
    }

    var lastUndoTitle: String? {
        switch undoStack.last {
        case .cut?: return "Undo Cut"
        case .pickWinner?: return "Undo Winner"
        case nil: return nil
        }
    }

    mutating func setLayoutMode(_ mode: PhotoCompareLayoutMode) {
        layoutMode = mode
        let targetSlots = mode.rawValue
        while activeIDs.count < targetSlots, !queuedIDs.isEmpty {
            activeIDs.append(queuedIDs.removeFirst())
        }
        if activeIDs.count > targetSlots {
            let overflow = Array(activeIDs.dropFirst(targetSlots))
            activeIDs = Array(activeIDs.prefix(targetSlots))
            queuedIDs.insert(contentsOf: overflow, at: 0)
        }
    }

    @discardableResult
    mutating func cut(itemID: String, previousRejected: Bool) -> String? {
        guard let slotIndex = activeIDs.firstIndex(of: itemID) else { return nil }
        activeIDs.remove(at: slotIndex)
        var swappedIn: String?
        if !queuedIDs.isEmpty {
            let nextID = queuedIDs.removeFirst()
            activeIDs.insert(nextID, at: slotIndex)
            swappedIn = nextID
        }
        undoStack.append(.cut(
            itemID: itemID,
            slotIndex: slotIndex,
            previousRejected: previousRejected,
            swappedInID: swappedIn
        ))
        return swappedIn
    }

    mutating func pickWinner(
        winnerID: String,
        previousWinnerRating: Int,
        previousWinnerRejected: Bool,
        rejectRemaining: Bool,
        currentRejectedStates: [String: Bool]
    ) -> (winnerNewRating: Int, loserIDsToReject: [String]) {
        let otherIDs = activeIDs.filter { $0 != winnerID } + queuedIDs
        let losers = otherIDs.map {
            PhotoCompareLoserState(id: $0, previousRejected: currentRejectedStates[$0] ?? false)
        }

        undoStack.append(.pickWinner(
            winnerID: winnerID,
            previousWinnerRating: previousWinnerRating,
            previousWinnerRejected: previousWinnerRejected,
            losers: losers,
            rejectApplied: rejectRemaining,
            previousActiveIDs: activeIDs,
            previousQueuedIDs: queuedIDs
        ))

        if rejectRemaining {
            activeIDs = activeIDs.contains(winnerID) ? [winnerID] : Array(activeIDs.prefix(1))
            queuedIDs = []
            return (max(4, previousWinnerRating), otherIDs)
        } else {
            return (max(4, previousWinnerRating), [])
        }
    }

    mutating func undo() -> PhotoCompareUndoRecord? {
        guard let record = undoStack.popLast() else { return nil }
        switch record {
        case .cut(let itemID, let slotIndex, _, let swappedInID):
            if let swappedInID, let swappedIndex = activeIDs.firstIndex(of: swappedInID) {
                activeIDs.remove(at: swappedIndex)
                queuedIDs.insert(swappedInID, at: 0)
            }
            let clampedIndex = min(max(0, slotIndex), activeIDs.count)
            activeIDs.insert(itemID, at: clampedIndex)
        case .pickWinner(_, _, _, _, _, let previousActiveIDs, let previousQueuedIDs):
            activeIDs = previousActiveIDs
            queuedIDs = previousQueuedIDs
        }
        return record
    }
}

enum FocusTargetSource: String, Sendable {
    case face
    case subject
    case sharpestPeak

    var title: String {
        switch self {
        case .face: return "Face / Eye"
        case .subject: return "Subject"
        case .sharpestPeak: return "Sharp Peak"
        }
    }

    var symbol: String {
        switch self {
        case .face: return "person.crop.circle"
        case .subject: return "viewfinder.circle"
        case .sharpestPeak: return "scope"
        }
    }
}

enum SharpnessQualityTier: String, Sendable {
    case sharp
    case acceptable
    case soft

    var title: String {
        switch self {
        case .sharp: return "Sharp"
        case .acceptable: return "OK"
        case .soft: return "Soft"
        }
    }

    init(score: Double) {
        if score >= 65 {
            self = .sharp
        } else if score >= 35 {
            self = .acceptable
        } else {
            self = .soft
        }
    }
}

enum FocusLoupeMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case standard
    case panCheck

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "100% Loupe"
        case .panCheck: return "Pan Check"
        }
    }

    var shortTitle: String {
        switch self {
        case .standard: return "Loupe"
        case .panCheck: return "Pan Check"
        }
    }

    var symbol: String {
        switch self {
        case .standard: return "viewfinder.circle"
        case .panCheck: return "gauge.with.dots.needle.67percent"
        }
    }
}

enum PanCheckRegionSize: String, CaseIterable, Identifiable, Hashable, Sendable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .small: return "S"
        case .medium: return "M"
        case .large: return "L"
        }
    }

    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    var halfSpan: Double {
        switch self {
        case .small: return 0.06
        case .medium: return 0.10
        case .large: return 0.15
        }
    }

    var exclusionHalfSpan: Double {
        switch self {
        case .small: return 0.16
        case .medium: return 0.22
        case .large: return 0.28
        }
    }

    var steppedSmaller: PanCheckRegionSize {
        switch self {
        case .small: return .small
        case .medium: return .small
        case .large: return .medium
        }
    }

    var steppedLarger: PanCheckRegionSize {
        switch self {
        case .small: return .medium
        case .medium: return .large
        case .large: return .large
        }
    }
}

enum PanCheckVerdict: String, Equatable, Hashable, Sendable {
    case panKeeper
    case borderlinePan
    case staticSharp
    case mushyReject
    case missedPanReject

    var title: String {
        switch self {
        case .panKeeper: return "Pan Keeper"
        case .borderlinePan: return "Borderline"
        case .staticSharp: return "Static Sharp"
        case .mushyReject: return "Mushy · Reject"
        case .missedPanReject: return "Missed · Reject"
        }
    }

    var shortTitle: String {
        switch self {
        case .panKeeper: return "Keeper"
        case .borderlinePan: return "Borderline"
        case .staticSharp: return "Static"
        case .mushyReject: return "Mushy"
        case .missedPanReject: return "Missed"
        }
    }

    var subtitle: String {
        switch self {
        case .panKeeper: return "Car sharp · BG streaked"
        case .borderlinePan: return "Check 1:1 edge"
        case .staticSharp: return "Sharp · low pan blur"
        case .mushyReject: return "Subject & BG soft"
        case .missedPanReject: return "Subject soft · BG sharper"
        }
    }

    var symbol: String {
        switch self {
        case .panKeeper: return "checkmark.seal.fill"
        case .borderlinePan: return "exclamationmark.triangle.fill"
        case .staticSharp: return "camera.aperture"
        case .mushyReject: return "xmark.octagon.fill"
        case .missedPanReject: return "xmark.circle.fill"
        }
    }
}

struct PanCheckEvaluation: Equatable, Sendable {
    let normalizedPoint: CGPoint
    let regionSize: PanCheckRegionSize
    let subjectScore: Double
    let backgroundScore: Double
    let separationRatio: Double
    let alongPanRatio: Double
    let backgroundStreakiness: Double
    let subjectVariance: Double
    let backgroundVariance: Double
    let verdict: PanCheckVerdict
}

struct FocusSharpnessField: Sendable {
    let width: Int
    let height: Int
    let laplacian: [Float]
    let gradX: [Float]
    let gradY: [Float]
    let totalLapSum: Double
    let totalLapSqSum: Double
    let totalInteriorCount: Int
    let totalJxx: Double
    let totalJyy: Double
    let totalJxy: Double

    func evaluatePanCheck(
        at normalizedPoint: CGPoint,
        regionSize: PanCheckRegionSize = .medium
    ) -> PanCheckEvaluation {
        let clamped = CGPoint(
            x: min(0.96, max(0.04, normalizedPoint.x)),
            y: min(0.96, max(0.04, normalizedPoint.y))
        )

        func boxRange(center: Double, halfSpan: Double, limit: Int) -> ClosedRange<Int> {
            guard limit >= 3 else { return 0...0 }
            let lo = max(1, min(limit - 2, Int((Double(limit) * (center - halfSpan)).rounded(.down))))
            let hi = max(lo, min(limit - 2, Int((Double(limit) * (center + halfSpan)).rounded(.up))))
            return lo...hi
        }

        struct RegionStats {
            var lapSum = 0.0
            var lapSqSum = 0.0
            var jxx = 0.0
            var jyy = 0.0
            var jxy = 0.0
            var count = 0
        }

        func accumulate(xRange: ClosedRange<Int>, yRange: ClosedRange<Int>) -> RegionStats {
            var stats = RegionStats()
            let cols = xRange.upperBound - xRange.lowerBound + 1
            let rows = yRange.upperBound - yRange.lowerBound + 1
            guard cols > 0, rows > 0 else { return stats }
            let length = vDSP_Length(cols)
            laplacian.withUnsafeBufferPointer { lapBuf in
                gradX.withUnsafeBufferPointer { gxBuf in
                    gradY.withUnsafeBufferPointer { gyBuf in
                        let lapBase = lapBuf.baseAddress!
                        let gxBase = gxBuf.baseAddress!
                        let gyBase = gyBuf.baseAddress!
                        for y in yRange {
                            let offset = y * width + xRange.lowerBound
                            var rowLapSum: Float = 0
                            var rowLapSqSum: Float = 0
                            var rowJxx: Float = 0
                            var rowJyy: Float = 0
                            var rowJxy: Float = 0
                            vDSP_sve(lapBase + offset, 1, &rowLapSum, length)
                            vDSP_svesq(lapBase + offset, 1, &rowLapSqSum, length)
                            vDSP_svesq(gxBase + offset, 1, &rowJxx, length)
                            vDSP_svesq(gyBase + offset, 1, &rowJyy, length)
                            vDSP_dotpr(gxBase + offset, 1, gyBase + offset, 1, &rowJxy, length)
                            stats.lapSum += Double(rowLapSum)
                            stats.lapSqSum += Double(rowLapSqSum)
                            stats.jxx += Double(rowJxx)
                            stats.jyy += Double(rowJyy)
                            stats.jxy += Double(rowJxy)
                            stats.count += cols
                        }
                    }
                }
            }
            return stats
        }

        let subjX = boxRange(center: clamped.x, halfSpan: regionSize.halfSpan, limit: width)
        let subjY = boxRange(center: clamped.y, halfSpan: regionSize.halfSpan, limit: height)
        let subj = accumulate(xRange: subjX, yRange: subjY)

        let exclX = boxRange(center: clamped.x, halfSpan: regionSize.exclusionHalfSpan, limit: width)
        let exclY = boxRange(center: clamped.y, halfSpan: regionSize.exclusionHalfSpan, limit: height)
        var excl = accumulate(xRange: exclX, yRange: exclY)
        if totalInteriorCount - excl.count < max(16, totalInteriorCount / 5) {
            excl = subj
        }

        let subjCount = max(1, subj.count)
        let subjMean = subj.lapSum / Double(subjCount)
        let subjVariance = max(0.0, (subj.lapSqSum / Double(subjCount)) - (subjMean * subjMean))

        let bgCount = max(1, totalInteriorCount - excl.count)
        let bgLapSum = totalLapSum - excl.lapSum
        let bgLapSqSum = totalLapSqSum - excl.lapSqSum
        let bgMean = bgLapSum / Double(bgCount)
        let bgVariance = max(0.0, (bgLapSqSum / Double(bgCount)) - (bgMean * bgMean))

        let bgJxx = max(0.0, totalJxx - excl.jxx)
        let bgJyy = max(0.0, totalJyy - excl.jyy)
        let bgJxy = totalJxy - excl.jxy

        let trace = bgJxx + bgJyy
        let diff = bgJxx - bgJyy
        let disc = sqrt(diff * diff + 4.0 * bgJxy * bgJxy)
        let anisotropy = trace > 1e-3 ? min(1.0, max(0.0, disc / trace)) : 0.0
        let backgroundStreakiness = anisotropy * 100.0

        // Dominant gradient orientation; perpendicular vector points along the pan streak axis.
        let thetaGrad = 0.5 * atan2(2.0 * bgJxy, diff)
        let ux = -sin(thetaGrad)
        let uy = cos(thetaGrad)
        let bgAlongPan = max(0.0, 0.5 * (trace - disc)) / Double(bgCount)
        let subjAlongPan = max(
            0.0,
            (subj.jxx * ux * ux + 2.0 * subj.jxy * ux * uy + subj.jyy * uy * uy)
        ) / Double(subjCount)
        let alongPanRatio = subjAlongPan / max(1.0, bgAlongPan)

        let subjectScore = PhotoFocusSharpnessAnalyzer.normalizedScore(for: subjVariance)
        let backgroundScore = PhotoFocusSharpnessAnalyzer.normalizedScore(for: bgVariance)
        let separationRatio = max(1.0, subjVariance) / max(1.0, bgVariance)
        let scoreDelta = subjectScore - backgroundScore

        let isStrongPanSeparation =
            separationRatio >= 1.75
            || scoreDelta >= 12.0
            || (backgroundStreakiness >= 48.0 && backgroundScore < 62.0 && alongPanRatio >= 2.2)

        let verdict: PanCheckVerdict
        if subjectScore >= 55.0 {
            if isStrongPanSeparation {
                verdict = .panKeeper
            } else if backgroundScore >= 46.0 {
                verdict = .staticSharp
            } else {
                verdict = .borderlinePan
            }
        } else if subjectScore >= 38.0 {
            if separationRatio < 0.85 && backgroundScore >= 48.0 {
                verdict = .missedPanReject
            } else {
                verdict = .borderlinePan
            }
        } else {
            if backgroundScore >= 45.0 || (backgroundScore >= 25.0 && separationRatio < 0.80) {
                verdict = .missedPanReject
            } else {
                verdict = .mushyReject
            }
        }

        return PanCheckEvaluation(
            normalizedPoint: clamped,
            regionSize: regionSize,
            subjectScore: subjectScore,
            backgroundScore: backgroundScore,
            separationRatio: separationRatio,
            alongPanRatio: alongPanRatio,
            backgroundStreakiness: backgroundStreakiness,
            subjectVariance: subjVariance,
            backgroundVariance: bgVariance,
            verdict: verdict
        )
    }
}

struct PhotoFocusSharpnessResult: Sendable {
    let normalizedFocusPoint: CGPoint
    let targetSource: FocusTargetSource
    let sharpnessScore: Double
    let rawVariance: Double
    let qualityTier: SharpnessQualityTier
}

enum PhotoFocusSharpnessAnalyzer {
    private static let deviceRGBSpace = CGColorSpaceCreateDeviceRGB()
    fileprivate static func normalizedScore(for variance: Double) -> Double {
        min(
            100.0,
            max(0.0, ((log10(max(1.0, variance)) - 0.85) / 2.25) * 100.0)
        )
    }

    static func analyze(_ image: UIImage, maxDimension: Int = 512) async -> PhotoFocusSharpnessResult? {
        await analyzeWithField(image, maxDimension: maxDimension)?.result
    }

    static func analyzeSync(_ image: UIImage, maxDimension: Int = 512) -> PhotoFocusSharpnessResult? {
        analyzeWithFieldSync(image, maxDimension: maxDimension)?.result
    }

    static func analyzeWithField(
        _ image: UIImage,
        maxDimension: Int = 512
    ) async -> (result: PhotoFocusSharpnessResult, field: FocusSharpnessField)? {
        await VisionWorkQueue.run {
            analyzeWithFieldSync(image, maxDimension: maxDimension)
        }
    }

    static func analyzeWithFieldSync(
        _ image: UIImage,
        maxDimension: Int = 512
    ) -> (result: PhotoFocusSharpnessResult, field: FocusSharpnessField)? {
        autoreleasepool {
            let sourceSize = image.size
            guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }

            let maxSide = max(sourceSize.width, sourceSize.height)
            let scale = min(1, CGFloat(maxDimension) / maxSide)
            let width = max(12, Int((sourceSize.width * scale).rounded()))
            let height = max(12, Int((sourceSize.height * scale).rounded()))
            let targetSize = CGSize(width: width, height: height)

            let drawCGImage: CGImage
            if image.imageOrientation == .up, let directCG = image.cgImage {
                drawCGImage = directCG
            } else {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let upright = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: targetSize))
                }
                guard let renderedCG = upright.cgImage else { return nil }
                drawCGImage = renderedCG
            }

            let bytesPerPixel = 4
            let bytesPerRow = width * bytesPerPixel
            let pixelCount = width * height
            var pixels = [UInt8](repeating: 0, count: pixelCount * bytesPerPixel)
            let colorSpace = Self.deviceRGBSpace
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

            var visionCGImage: CGImage?
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                ) else { return false }
                context.draw(drawCGImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
                visionCGImage = context.makeImage()
                return true
            }
            guard drawn else { return nil }

            var luminance = [Float](repeating: 0, count: pixelCount)
            pixels.withUnsafeBufferPointer { pixelPtr in
                let src = pixelPtr.baseAddress!
                luminance.withUnsafeMutableBufferPointer { lumBuf in
                    let dst = lumBuf.baseAddress!
                    for index in 0..<pixelCount {
                        let offset = index * bytesPerPixel
                        dst[index] = 0.2126 * Float(src[offset])
                            + 0.7152 * Float(src[offset + 1])
                            + 0.0722 * Float(src[offset + 2])
                    }
                }
            }

            var laplacian = [Float](repeating: 0, count: pixelCount)
            var gradX = [Float](repeating: 0, count: pixelCount)
            var gradY = [Float](repeating: 0, count: pixelCount)
            var totalLapSum = 0.0
            var totalLapSqSum = 0.0
            var totalJxx = 0.0
            var totalJyy = 0.0
            var totalJxy = 0.0
            let totalInteriorCount = max(0, (width - 2) * (height - 2))

            luminance.withUnsafeBufferPointer { lumBuf in
                let lum = lumBuf.baseAddress!
                laplacian.withUnsafeMutableBufferPointer { lapBuf in
                    gradX.withUnsafeMutableBufferPointer { gxBuf in
                        gradY.withUnsafeMutableBufferPointer { gyBuf in
                            let lapDst = lapBuf.baseAddress!
                            let gxDst = gxBuf.baseAddress!
                            let gyDst = gyBuf.baseAddress!
                            for y in 1..<(height - 1) {
                                let row = y * width
                                for x in 1..<(width - 1) {
                                    let idx = row + x
                                    let l = 4.0 * lum[idx]
                                        - lum[idx - 1]
                                        - lum[idx + 1]
                                        - lum[idx - width]
                                        - lum[idx + width]
                                    let gx = 0.5 * (lum[idx + 1] - lum[idx - 1])
                                    let gy = 0.5 * (lum[idx + width] - lum[idx - width])
                                    lapDst[idx] = l
                                    gxDst[idx] = gx
                                    gyDst[idx] = gy
                                    let dl = Double(l)
                                    let dgx = Double(gx)
                                    let dgy = Double(gy)
                                    totalLapSum += dl
                                    totalLapSqSum += dl * dl
                                    totalJxx += dgx * dgx
                                    totalJyy += dgy * dgy
                                    totalJxy += dgx * dgy
                                }
                            }
                        }
                    }
                }
            }

            let detectedTarget = detectVisionTarget(cgImage: visionCGImage ?? drawCGImage)
            let focusPoint: CGPoint
            let source: FocusTargetSource
            if let detectedTarget {
                focusPoint = clampedPoint(detectedTarget.point)
                source = detectedTarget.source
            } else {
                focusPoint = clampedPoint(sharpestGridCellCenter(laplacian: laplacian, width: width, height: height))
                source = .sharpestPeak
            }

            let regionRadiusX = 0.14
            let regionRadiusY = 0.14
            let minX = max(1, Int(Double(width) * (focusPoint.x - regionRadiusX)))
            let maxX = min(width - 2, Int(Double(width) * (focusPoint.x + regionRadiusX)))
            let minY = max(1, Int(Double(height) * (focusPoint.y - regionRadiusY)))
            let maxY = min(height - 2, Int(Double(height) * (focusPoint.y + regionRadiusY)))

            let focusVariance = laplacianVariance(
                laplacian: laplacian,
                width: width,
                xRange: minX...max(minX, maxX),
                yRange: minY...max(minY, maxY)
            )
            let globalVariance = laplacianVariance(
                laplacian: laplacian,
                width: width,
                xRange: 1...(width - 2),
                yRange: 1...(height - 2)
            )
            let effectiveVariance = max(focusVariance, globalVariance * 0.75)
            let score = normalizedScore(for: effectiveVariance)

            let result = PhotoFocusSharpnessResult(
                normalizedFocusPoint: focusPoint,
                targetSource: source,
                sharpnessScore: score,
                rawVariance: effectiveVariance,
                qualityTier: SharpnessQualityTier(score: score)
            )
            let field = FocusSharpnessField(
                width: width,
                height: height,
                laplacian: laplacian,
                gradX: gradX,
                gradY: gradY,
                totalLapSum: totalLapSum,
                totalLapSqSum: totalLapSqSum,
                totalInteriorCount: totalInteriorCount,
                totalJxx: totalJxx,
                totalJyy: totalJyy,
                totalJxy: totalJxy
            )
            return (result, field)
        }
    }

    static func cropLoupePatch(
        from image: UIImage,
        normalizedCenter: CGPoint,
        outputPixelSize: Int = 220,
        magnification: CGFloat = 1.0
    ) -> UIImage? {
        let side = CGFloat(max(40, outputPixelSize))
        let mag = max(0.5, magnification)
        let nativeWidth = image.size.width * image.scale
        let nativeHeight = image.size.height * image.scale
        guard nativeWidth > 4, nativeHeight > 4 else { return nil }

        let drawWidth = nativeWidth * mag
        let drawHeight = nativeHeight * mag
        let center = clampedPoint(normalizedCenter)
        let focusX = center.x * drawWidth
        let focusY = center.y * drawHeight

        let originX: CGFloat
        if drawWidth <= side {
            originX = (side - drawWidth) / 2
        } else {
            originX = min(0, max(side - drawWidth, (side / 2) - focusX))
        }

        let originY: CGFloat
        if drawHeight <= side {
            originY = (side - drawHeight) / 2
        } else {
            originY = min(0, max(side - drawHeight, (side / 2) - focusY))
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        if image.imageOrientation == .up,
           let cgImage = image.cgImage,
           (drawWidth > side || drawHeight > side) {
            let visX0 = max(0, originX)
            let visY0 = max(0, originY)
            let visX1 = min(side, originX + drawWidth)
            let visY1 = min(side, originY + drawHeight)
            let pixelScaleX = CGFloat(cgImage.width) / nativeWidth
            let pixelScaleY = CGFloat(cgImage.height) / nativeHeight
            let srcRect = CGRect(
                x: ((visX0 - originX) / mag) * pixelScaleX,
                y: ((visY0 - originY) / mag) * pixelScaleY,
                width: max(1, ((visX1 - visX0) / mag) * pixelScaleX),
                height: max(1, ((visY1 - visY0) / mag) * pixelScaleY)
            )
            .integral
            .intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))

            if !srcRect.isEmpty, let cropped = cgImage.cropping(to: srcRect) {
                let destRect = CGRect(
                    x: originX + (srcRect.minX / pixelScaleX) * mag,
                    y: originY + (srcRect.minY / pixelScaleY) * mag,
                    width: (srcRect.width / pixelScaleX) * mag,
                    height: (srcRect.height / pixelScaleY) * mag
                )
                return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
                    UIColor.black.setFill()
                    ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
                    UIImage(cgImage: cropped, scale: 1, orientation: .up).draw(in: destRect)
                }
            }
        }

        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.draw(in: CGRect(x: originX, y: originY, width: drawWidth, height: drawHeight))
        }
    }

    private static func detectVisionTarget(cgImage: CGImage) -> (point: CGPoint, source: FocusTargetSource)? {
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        let faceRequest = VNDetectFaceRectanglesRequest()
        do {
            try handler.perform([faceRequest])
        } catch {
            return nil
        }

        if let bestFace = faceRequest.results?.max(by: {
            ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height)
        }) {
            let box = bestFace.boundingBox
            let vx = box.midX
            let vy = min(1.0, box.midY + box.height * 0.14)
            return (CGPoint(x: vx, y: 1.0 - vy), .face)
        }

        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        do {
            try handler.perform([saliencyRequest])
        } catch {
            return nil
        }

        if let observation = saliencyRequest.results?.first,
           let salientObject = observation.salientObjects?.first {
            let box = salientObject.boundingBox
            return (CGPoint(x: box.midX, y: 1.0 - box.midY), .subject)
        }

        return nil
    }

    private static func sharpestGridCellCenter(laplacian: [Float], width: Int, height: Int) -> CGPoint {
        let gridCols = 6
        let gridRows = 6
        var bestVariance = -1.0
        var bestPoint = CGPoint(x: 0.5, y: 0.5)

        for row in 0..<gridRows {
            let y0 = max(1, (row * height) / gridRows)
            let y1 = min(height - 2, ((row + 1) * height) / gridRows - 1)
            guard y1 >= y0 else { continue }
            for col in 0..<gridCols {
                let x0 = max(1, (col * width) / gridCols)
                let x1 = min(width - 2, ((col + 1) * width) / gridCols - 1)
                guard x1 >= x0 else { continue }
                let variance = laplacianVariance(
                    laplacian: laplacian,
                    width: width,
                    xRange: x0...x1,
                    yRange: y0...y1
                )
                if variance > bestVariance {
                    bestVariance = variance
                    bestPoint = CGPoint(
                        x: (Double(col) + 0.5) / Double(gridCols),
                        y: (Double(row) + 0.5) / Double(gridRows)
                    )
                }
            }
        }
        return bestPoint
    }

    private static func laplacianVariance(
        laplacian: [Float],
        width: Int,
        xRange: ClosedRange<Int>,
        yRange: ClosedRange<Int>
    ) -> Double {
        let cols = xRange.upperBound - xRange.lowerBound + 1
        let rows = yRange.upperBound - yRange.lowerBound + 1
        let count = cols * rows
        guard cols > 0, rows > 0, count > 0 else { return 0 }

        let length = vDSP_Length(cols)
        var totalSum = 0.0
        var totalSqSum = 0.0

        laplacian.withUnsafeBufferPointer { buf in
            let base = buf.baseAddress!
            for y in yRange {
                let rowPtr = base + y * width + xRange.lowerBound
                var rowSum: Float = 0
                var rowSqSum: Float = 0
                vDSP_sve(rowPtr, 1, &rowSum, length)
                vDSP_svesq(rowPtr, 1, &rowSqSum, length)
                totalSum += Double(rowSum)
                totalSqSum += Double(rowSqSum)
            }
        }

        let mean = totalSum / Double(count)
        return max(0, (totalSqSum / Double(count)) - (mean * mean))
    }

    private static func clampedPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(0.92, max(0.08, point.x)),
            y: min(0.92, max(0.08, point.y))
        )
    }
}

struct FilesBurstGroup: Identifiable {
    let id: String
    let items: [RemoteItem]
    let burstGroup: MotorsportBurstGroup

    var suggestedItem: RemoteItem? {
        guard let suggestedID = burstGroup.suggestedPhoto?.id else { return nil }
        return items.first { $0.id == suggestedID }
    }

    var nonWinnerItems: [RemoteItem] {
        guard let suggestedID = burstGroup.suggestedPhoto?.id else {
            return Array(items.dropFirst())
        }
        return items.filter { $0.id != suggestedID }
    }

    func pickPlan(
        profile: BurstScoringProfile,
        winnerStarRating: Int = 5,
        rejectNonWinners: Bool = false
    ) -> BurstPickPlan {
        burstGroup.pickPlan(
            profile: profile,
            winnerStarRating: winnerStarRating,
            rejectNonWinners: rejectNonWinners
        )
    }
}

enum FilesBurstScanner {
    private static let exifFormatterLock = NSLock()
    private static let exifFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    private static func parseExifDate(_ text: String) -> Date? {
        exifFormatterLock.lock()
        defer { exifFormatterLock.unlock() }
        return exifFormatter.date(from: text)
    }

    @MainActor
    static func scan(
        items: [RemoteItem],
        location: StorageLocation,
        groupingInterval: TimeInterval,
        profile: BurstScoringProfile = .motorsportPanning
    ) async -> [FilesBurstGroup] {
        guard location.isLocalFilesystem else { return [] }

        var startedExternalDrive: ExternalDrive?
        if case .external(let drive) = location {
            _ = try? ExternalDriveStore.shared.beginAccess(drive)
            startedExternalDrive = drive
        }
        defer {
            if let startedExternalDrive {
                ExternalDriveStore.shared.endAccess(startedExternalDrive)
            }
        }

        let resolved: [(item: RemoteItem, url: URL)] = items.compactMap { item in
            guard !item.isDirectory,
                  PhotoFileFormat.isPhoto(item.name),
                  let url = try? LocalStore.localURL(path: item.path, in: location) else {
                return nil
            }
            return (item, url)
        }

        guard resolved.count > 1 else { return [] }

        let maxConcurrent = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 4
        let pairs: [(index: Int, id: String, url: URL, modified: Date?)] = resolved.enumerated().map { idx, entry in
            (idx, entry.item.id, entry.url, entry.item.modified)
        }

        let inputs: [MotorsportBurstInput] = await Task.detached(priority: .utility) {
            var slots = [MotorsportBurstInput?](repeating: nil, count: pairs.count)
            await withTaskGroup(of: (Int, MotorsportBurstInput).self) { group in
                var next = 0
                let initial = min(maxConcurrent, pairs.count)
                while next < initial {
                    let job = pairs[next]
                    next += 1
                    group.addTask {
                        let date = captureDate(for: job.url, fallback: job.modified)
                        return (job.index, MotorsportBurstInput(id: job.id, url: job.url, captureDate: date))
                    }
                }
                while let (idx, input) = await group.next() {
                    slots[idx] = input
                    if next < pairs.count {
                        let job = pairs[next]
                        next += 1
                        group.addTask {
                            let date = captureDate(for: job.url, fallback: job.modified)
                            return (job.index, MotorsportBurstInput(id: job.id, url: job.url, captureDate: date))
                        }
                    }
                }
            }
            return slots.compactMap { $0 }
        }.value

        let groups = await MotorsportBurstAnalyzer.analyze(
            inputs,
            groupingInterval: groupingInterval,
            profile: profile
        )
        let byID = Dictionary(resolved.map { ($0.item.id, $0.item) }, uniquingKeysWith: { first, _ in first })
        return groups.compactMap { group in
            let rankedItems = group.photos.compactMap { byID[$0.id] }
            guard rankedItems.count > 1 else { return nil }
            return FilesBurstGroup(id: group.id, items: rankedItems, burstGroup: group)
        }
    }

    private static func captureDate(for url: URL, fallback: Date?) -> Date {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOpts as CFDictionary) as? [CFString: Any],
           let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let dateString = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            if let dateString, let parsed = parseExifDate(dateString) {
                let subsecString = (exif[kCGImagePropertyExifSubsecTimeOriginal] as? String)
                    ?? (exif[kCGImagePropertyExifSubsecTimeDigitized] as? String)
                if let subsecString {
                    let digits = subsecString.filter(\.isNumber)
                    if !digits.isEmpty, let value = Double("0.\(digits)") {
                        return parsed.addingTimeInterval(value)
                    }
                }
                return parsed
            }
        }
        if let fallback {
            return fallback
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.modificationDate] as? Date)
            ?? (attrs?[.creationDate] as? Date)
            ?? .distantPast
    }
}
