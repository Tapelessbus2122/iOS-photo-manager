import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import PhotoForge

final class DeeperCullingTests: XCTestCase {
    @MainActor
    func testPhotoCullingPreferencesDefaultsOffAndPersistsAcrossInstances() throws {
        let suiteName = "photoforge.culling.prefs.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs1 = PhotoCullingPreferences(defaults: defaults)
        XCTAssertFalse(prefs1.autoAdvanceAfterCull)
        XCTAssertEqual(prefs1.panCheckRegionSize, .medium)

        prefs1.autoAdvanceAfterCull = true
        prefs1.panCheckRegionSize = .small
        let prefs2 = PhotoCullingPreferences(defaults: defaults)
        XCTAssertTrue(prefs2.autoAdvanceAfterCull)
        XCTAssertEqual(prefs2.panCheckRegionSize, .small)

        prefs2.autoAdvanceAfterCull = false
        prefs2.panCheckRegionSize = .large
        let prefs3 = PhotoCullingPreferences(defaults: defaults)
        XCTAssertFalse(prefs3.autoAdvanceAfterCull)
        XCTAssertEqual(prefs3.panCheckRegionSize, .large)
    }

    func testMultiUpCompareQueueStateLayoutsCutWinnerAndUndo() {
        // Default layout selection
        XCTAssertEqual(PhotoCompareQueueState(itemIDs: ["a", "b"]).layoutMode, .twoUp)
        XCTAssertEqual(PhotoCompareQueueState(itemIDs: ["a", "b", "c"]).layoutMode, .threeUp)

        var state = PhotoCompareQueueState(itemIDs: ["1", "2", "3", "4", "5", "6"])
        XCTAssertEqual(state.layoutMode, .fourUp)
        XCTAssertEqual(state.activeIDs, ["1", "2", "3", "4"])
        XCTAssertEqual(state.queuedIDs, ["5", "6"])

        // Switch 4-Up -> 2-Up and back to 4-Up preserving queue order
        state.setLayoutMode(.twoUp)
        XCTAssertEqual(state.activeIDs, ["1", "2"])
        XCTAssertEqual(state.queuedIDs, ["3", "4", "5", "6"])
        state.setLayoutMode(.fourUp)
        XCTAssertEqual(state.activeIDs, ["1", "2", "3", "4"])
        XCTAssertEqual(state.queuedIDs, ["5", "6"])

        // Cut swaps next queued photo into exact slot; Undo restores
        let swappedIn = state.cut(itemID: "2", previousRejected: false)
        XCTAssertEqual(swappedIn, "5")
        XCTAssertEqual(state.activeIDs, ["1", "5", "3", "4"])
        XCTAssertEqual(state.queuedIDs, ["6"])
        XCTAssertEqual(state.lastUndoTitle, "Undo Cut")

        let cutUndo = state.undo()
        XCTAssertNotNil(cutUndo)
        XCTAssertEqual(state.activeIDs, ["1", "2", "3", "4"])
        XCTAssertEqual(state.queuedIDs, ["5", "6"])

        // Winner without rejecting remaining frames
        let keepResult = state.pickWinner(
            winnerID: "3",
            previousWinnerRating: 1,
            previousWinnerRejected: false,
            rejectRemaining: false,
            currentRejectedStates: [:]
        )
        XCTAssertEqual(keepResult.winnerNewRating, 4)
        XCTAssertTrue(keepResult.loserIDsToReject.isEmpty)
        XCTAssertEqual(state.activeIDs, ["1", "2", "3", "4"])
        _ = state.undo()

        // Winner rejecting remaining frames leaves winner solo; Undo restores entire pool
        let rejectResult = state.pickWinner(
            winnerID: "3",
            previousWinnerRating: 5,
            previousWinnerRejected: false,
            rejectRemaining: true,
            currentRejectedStates: ["1": false, "2": true, "4": false]
        )
        XCTAssertEqual(rejectResult.winnerNewRating, 5)
        XCTAssertEqual(Set(rejectResult.loserIDsToReject), Set(["1", "2", "4", "5", "6"]))
        XCTAssertEqual(state.activeIDs, ["3"])
        XCTAssertTrue(state.queuedIDs.isEmpty)
        XCTAssertEqual(state.lastUndoTitle, "Undo Winner")

        let winnerUndo = state.undo()
        XCTAssertNotNil(winnerUndo)
        XCTAssertEqual(state.activeIDs, ["1", "2", "3", "4"])
        XCTAssertEqual(state.queuedIDs, ["5", "6"])
    }

    func testFocusSharpnessAnalyzerAndOrientedLoupeCrop() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        // Crisp high-contrast checkerboard in center
        let sharpImage = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 180), format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 180))
            UIColor.white.setFill()
            for y in stride(from: 40, to: 140, by: 8) {
                for x in stride(from: 60, to: 180, by: 8) where ((x / 8) + (y / 8)).isMultiple(of: 2) {
                    ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }

        // Low-contrast soft gradient image
        let softImage = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 180), format: format).image { ctx in
            UIColor(white: 0.45, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 180))
            UIColor(white: 0.47, alpha: 1).setFill()
            ctx.fill(CGRect(x: 80, y: 60, width: 80, height: 60))
        }

        let sharpResult = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeSync(sharpImage))
        let softResult = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeSync(softImage))

        XCTAssertGreaterThan(sharpResult.sharpnessScore, softResult.sharpnessScore + 25)
        XCTAssertTrue((0.0...1.0).contains(sharpResult.normalizedFocusPoint.x))
        XCTAssertTrue((0.0...1.0).contains(sharpResult.normalizedFocusPoint.y))

        let uprightPatch = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.cropLoupePatch(
            from: sharpImage,
            normalizedCenter: CGPoint(x: 0.5, y: 0.5),
            outputPixelSize: 160
        ))
        XCTAssertEqual(uprightPatch.size, CGSize(width: 160, height: 160))

        // Verify EXIF .right rotated image also produces exact loupe dimensions
        let cg = try XCTUnwrap(sharpImage.cgImage)
        let rotated = UIImage(cgImage: cg, scale: 1, orientation: .right)
        let rotatedPatch = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.cropLoupePatch(
            from: rotated,
            normalizedCenter: CGPoint(x: 0.5, y: 0.5),
            outputPixelSize: 140
        ))
        XCTAssertEqual(rotatedPatch.size, CGSize(width: 140, height: 140))
    }

    func testPanCheckLoupeScoringVerdictsAndRegionSizes() throws {
        let size = CGSize(width: 320, height: 240)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        func drawCheckerboard(in rect: CGRect, cell: CGFloat, ctx: UIGraphicsImageRendererContext) {
            UIColor.black.setFill()
            ctx.fill(rect)
            UIColor.white.setFill()
            var y = rect.minY
            var row = 0
            while y < rect.maxY {
                var x = rect.minX
                var col = 0
                while x < rect.maxX {
                    if (row + col).isMultiple(of: 2) {
                        ctx.fill(CGRect(x: x, y: y, width: cell, height: cell))
                    }
                    x += cell
                    col += 1
                }
                y += cell
                row += 1
            }
        }

        func drawSmoothBands(angleDegrees: CGFloat, ctx: UIGraphicsImageRendererContext) {
            let cg = ctx.cgContext
            cg.saveGState()
            cg.translateBy(x: size.width / 2, y: size.height / 2)
            cg.rotate(by: angleDegrees * .pi / 180.0)
            let span: CGFloat = 520
            for y in stride(from: -span, to: span, by: 1) {
                let tone = 0.5 + 0.30 * sin(Double(y) * 0.24)
                cg.setFillColor(UIColor(white: CGFloat(tone), alpha: 1).cgColor)
                cg.fill(CGRect(x: -span, y: y, width: span * 2, height: 1))
            }
            cg.restoreGState()
        }

        // 1. Horizontal pan: sharp center subject + horizontally streaked smooth background
        let horizontalPan = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            drawSmoothBands(angleDegrees: 0, ctx: ctx)
            drawCheckerboard(in: CGRect(x: 112, y: 78, width: 96, height: 84), cell: 4, ctx: ctx)
        }
        let horizAnalysis = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeWithFieldSync(horizontalPan))
        let horizCenter = horizAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .medium)
        XCTAssertEqual(horizCenter.verdict, .panKeeper)
        XCTAssertGreaterThan(horizCenter.backgroundStreakiness, 50)
        XCTAssertGreaterThan(horizCenter.subjectScore, horizCenter.backgroundScore + 20)

        let horizCorner = horizAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.12, y: 0.15), regionSize: .medium)
        XCTAssertTrue(horizCorner.verdict == .missedPanReject || horizCorner.verdict == .mushyReject)

        // 2. Diagonal 35° pan: directional anisotropy should stay high regardless of pan angle
        let diagonalPan = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            drawSmoothBands(angleDegrees: 35, ctx: ctx)
            drawCheckerboard(in: CGRect(x: 112, y: 78, width: 96, height: 84), cell: 4, ctx: ctx)
        }
        let diagAnalysis = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeWithFieldSync(diagonalPan))
        let diagCenter = diagAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .medium)
        XCTAssertEqual(diagCenter.verdict, .panKeeper)
        XCTAssertGreaterThanOrEqual(diagCenter.backgroundStreakiness, 45)

        // 3. Everything mushy: gentle low-contrast gradient with no sharp edges anywhere
        let mushyImage = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            for y in 0..<Int(size.height) {
                let tone = 0.44 + 0.08 * sin(Double(y) * 0.05)
                cg.setFillColor(UIColor(white: CGFloat(tone), alpha: 1).cgColor)
                cg.fill(CGRect(x: 0, y: CGFloat(y), width: size.width, height: 1))
            }
        }
        let mushyAnalysis = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeWithFieldSync(mushyImage))
        let mushyCenter = mushyAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .medium)
        XCTAssertEqual(mushyCenter.verdict, .mushyReject)

        // 4. Static sharp: crisp high-contrast checkerboard across the entire frame
        let staticSharp = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            drawCheckerboard(in: CGRect(origin: .zero, size: size), cell: 6, ctx: ctx)
        }
        let staticAnalysis = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeWithFieldSync(staticSharp))
        let staticCenter = staticAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .medium)
        XCTAssertEqual(staticCenter.verdict, .staticSharp)

        // 5. Missed pan focus: soft center patch surrounded by crisp background detail
        let missedFocus = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            drawCheckerboard(in: CGRect(origin: .zero, size: size), cell: 6, ctx: ctx)
            UIColor(white: 0.5, alpha: 1).setFill()
            ctx.fill(CGRect(x: 112, y: 78, width: 96, height: 84))
        }
        let missedAnalysis = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeWithFieldSync(missedFocus))
        let missedCenter = missedAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .medium)
        XCTAssertEqual(missedCenter.verdict, .missedPanReject)

        // 6. Box size sensitivity: small sharp target inside a soft field scores higher with .small than .large
        let smallTarget = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(white: 0.48, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            drawCheckerboard(in: CGRect(x: 146, y: 108, width: 28, height: 24), cell: 4, ctx: ctx)
        }
        let smallTargetAnalysis = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeWithFieldSync(smallTarget))
        let smallBox = smallTargetAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .small)
        let largeBox = smallTargetAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .large)
        XCTAssertGreaterThan(smallBox.subjectVariance, largeBox.subjectVariance)

        // 7. EXIF .right orientation evaluates cleanly
        let cg = try XCTUnwrap(horizontalPan.cgImage)
        let rotatedPan = UIImage(cgImage: cg, scale: 1, orientation: .right)
        let rotatedAnalysis = try XCTUnwrap(PhotoFocusSharpnessAnalyzer.analyzeWithFieldSync(rotatedPan))
        let rotatedEval = rotatedAnalysis.field.evaluatePanCheck(at: CGPoint(x: 0.5, y: 0.5), regionSize: .medium)
        XCTAssertEqual(rotatedEval.verdict, .panKeeper)
    }

    @MainActor
    func testFilesBurstScannerGroupsLocalBurstFrames() async throws {
        let folderName = "BurstScanTest-\(UUID().uuidString)"
        let folderURL = LocalStore.root.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folderURL) }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let sampleImage = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 180), format: format).image { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 180))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 80, y: 50, width: 80, height: 80))
        }
        let cgImage = try XCTUnwrap(sampleImage.cgImage)

        let timestamps = ["2026:12:07 10:00:00", "2026:12:07 10:00:00", "2026:12:07 10:00:01"]
        let subsecs = ["100", "400", "050"]
        var items: [RemoteItem] = []

        for index in 0..<3 {
            let name = "FRAME_\(index + 1).JPG"
            let fileURL = folderURL.appendingPathComponent(name)
            guard let dest = CGImageDestinationCreateWithURL(
                fileURL as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                XCTFail("Failed to create JPEG destination")
                return
            }
            let props: [CFString: Any] = [
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifDateTimeOriginal: timestamps[index],
                    kCGImagePropertyExifSubsecTimeOriginal: subsecs[index],
                ]
            ]
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(dest))

            items.append(RemoteItem(
                name: name,
                path: fileURL.path,
                isDirectory: false,
                size: 1024,
                modified: Date()
            ))
        }

        let groups = await FilesBurstScanner.scan(items: items, location: .local, groupingInterval: 1.5)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.items.count, 3)
        XCTAssertNotNil(groups.first?.suggestedItem)
    }
}
