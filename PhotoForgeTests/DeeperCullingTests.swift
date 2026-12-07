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

        prefs1.autoAdvanceAfterCull = true
        let prefs2 = PhotoCullingPreferences(defaults: defaults)
        XCTAssertTrue(prefs2.autoAdvanceAfterCull)

        prefs2.autoAdvanceAfterCull = false
        let prefs3 = PhotoCullingPreferences(defaults: defaults)
        XCTAssertFalse(prefs3.autoAdvanceAfterCull)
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
                path: "/\(folderName)/\(name)",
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
