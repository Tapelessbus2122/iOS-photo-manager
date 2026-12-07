import CoreGraphics
import Foundation
import ImageIO
import UIKit
import Vision

@MainActor
final class PhotoCullingPreferences: ObservableObject {
    static let shared = PhotoCullingPreferences()
    static let autoAdvanceDefaultsKey = "photoforge.autoAdvanceAfterCull"

    private let defaults: UserDefaults

    /// Defaults to `false` (OFF) and persists user changes across launches.
    @Published var autoAdvanceAfterCull: Bool {
        didSet {
            defaults.set(autoAdvanceAfterCull, forKey: Self.autoAdvanceDefaultsKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.autoAdvanceDefaultsKey) == nil {
            self.autoAdvanceAfterCull = false
        } else {
            self.autoAdvanceAfterCull = defaults.bool(forKey: Self.autoAdvanceDefaultsKey)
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

struct PhotoFocusSharpnessResult: Sendable {
    let normalizedFocusPoint: CGPoint
    let targetSource: FocusTargetSource
    let sharpnessScore: Double
    let rawVariance: Double
    let qualityTier: SharpnessQualityTier
}

enum PhotoFocusSharpnessAnalyzer {
    static func analyze(_ image: UIImage, maxDimension: Int = 512) async -> PhotoFocusSharpnessResult? {
        await Task.detached(priority: .utility) {
            analyzeSync(image, maxDimension: maxDimension)
        }.value
    }

    static func analyzeSync(_ image: UIImage, maxDimension: Int = 512) -> PhotoFocusSharpnessResult? {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }

        let maxSide = max(sourceSize.width, sourceSize.height)
        let scale = min(1, CGFloat(maxDimension) / maxSide)
        let width = max(12, Int((sourceSize.width * scale).rounded()))
        let height = max(12, Int((sourceSize.height * scale).rounded()))
        let targetSize = CGSize(width: width, height: height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let cgImage = upright.cgImage else { return nil }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        let pixelCount = width * height
        var pixels = [UInt8](repeating: 0, count: pixelCount * bytesPerPixel)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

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
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard drawn else { return nil }

        var luminance = [Double](repeating: 0, count: pixelCount)
        for index in 0..<pixelCount {
            let offset = index * bytesPerPixel
            luminance[index] = 0.2126 * Double(pixels[offset])
                + 0.7152 * Double(pixels[offset + 1])
                + 0.0722 * Double(pixels[offset + 2])
        }

        let detectedTarget = detectVisionTarget(cgImage: cgImage)
        let focusPoint: CGPoint
        let source: FocusTargetSource
        if let detectedTarget {
            focusPoint = clampedPoint(detectedTarget.point)
            source = detectedTarget.source
        } else {
            focusPoint = clampedPoint(sharpestGridCellCenter(luminance: luminance, width: width, height: height))
            source = .sharpestPeak
        }

        let regionRadiusX = 0.14
        let regionRadiusY = 0.14
        let minX = max(1, Int(Double(width) * (focusPoint.x - regionRadiusX)))
        let maxX = min(width - 2, Int(Double(width) * (focusPoint.x + regionRadiusX)))
        let minY = max(1, Int(Double(height) * (focusPoint.y - regionRadiusY)))
        let maxY = min(height - 2, Int(Double(height) * (focusPoint.y + regionRadiusY)))

        let focusVariance = laplacianVariance(
            luminance: luminance,
            width: width,
            xRange: minX...max(minX, maxX),
            yRange: minY...max(minY, maxY)
        )
        let globalVariance = laplacianVariance(
            luminance: luminance,
            width: width,
            xRange: 1...(width - 2),
            yRange: 1...(height - 2)
        )
        let effectiveVariance = max(focusVariance, globalVariance * 0.75)
        let normalizedScore = min(
            100.0,
            max(0.0, ((log10(max(1.0, effectiveVariance)) - 0.85) / 2.25) * 100.0)
        )

        return PhotoFocusSharpnessResult(
            normalizedFocusPoint: focusPoint,
            targetSource: source,
            sharpnessScore: normalizedScore,
            rawVariance: effectiveVariance,
            qualityTier: SharpnessQualityTier(score: normalizedScore)
        )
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
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.draw(in: CGRect(x: originX, y: originY, width: drawWidth, height: drawHeight))
        }
    }

    private static func detectVisionTarget(cgImage: CGImage) -> (point: CGPoint, source: FocusTargetSource)? {
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        let faceRequest = VNDetectFaceRectanglesRequest()
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        do {
            try handler.perform([faceRequest, saliencyRequest])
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

        if let observation = saliencyRequest.results?.first,
           let salientObject = observation.salientObjects?.first {
            let box = salientObject.boundingBox
            return (CGPoint(x: box.midX, y: 1.0 - box.midY), .subject)
        }

        return nil
    }

    private static func sharpestGridCellCenter(luminance: [Double], width: Int, height: Int) -> CGPoint {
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
                    luminance: luminance,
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
        luminance: [Double],
        width: Int,
        xRange: ClosedRange<Int>,
        yRange: ClosedRange<Int>
    ) -> Double {
        var sum = 0.0
        var sqSum = 0.0
        var count = 0

        for y in yRange {
            let row = y * width
            for x in xRange {
                let idx = row + x
                let val = 4.0 * luminance[idx]
                    - luminance[idx - 1]
                    - luminance[idx + 1]
                    - luminance[idx - width]
                    - luminance[idx + width]
                sum += val
                sqSum += val * val
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / Double(count)
        return max(0, (sqSum / Double(count)) - (mean * mean))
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
}

enum FilesBurstScanner {
    @MainActor
    static func scan(
        items: [RemoteItem],
        location: StorageLocation,
        groupingInterval: TimeInterval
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

        let inputs: [MotorsportBurstInput] = await Task.detached(priority: .utility) {
            let exifFormatter = DateFormatter()
            exifFormatter.locale = Locale(identifier: "en_US_POSIX")
            exifFormatter.timeZone = .current
            exifFormatter.dateFormat = "yyyy:MM:dd HH:mm:ss"

            return resolved.map { pair in
                let date = captureDate(for: pair.url, fallback: pair.item.modified, formatter: exifFormatter)
                return MotorsportBurstInput(id: pair.item.id, url: pair.url, captureDate: date)
            }
        }.value

        let groups = await MotorsportBurstAnalyzer.analyze(inputs, groupingInterval: groupingInterval)
        let byID = Dictionary(resolved.map { ($0.item.id, $0.item) }, uniquingKeysWith: { first, _ in first })
        return groups.compactMap { group in
            let rankedItems = group.photos.compactMap { byID[$0.id] }
            guard rankedItems.count > 1 else { return nil }
            return FilesBurstGroup(id: group.id, items: rankedItems, burstGroup: group)
        }
    }

    private static func captureDate(for url: URL, fallback: Date?, formatter: DateFormatter) -> Date {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let dateString = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            if let dateString, let parsed = formatter.date(from: dateString) {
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
