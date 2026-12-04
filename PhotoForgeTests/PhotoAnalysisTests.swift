import UIKit
import XCTest
@testable import PhotoForge

final class PhotoAnalysisTests: XCTestCase {
    func testHistogramAndClippingOverlaysOnSplitBlackWhiteImage() async {
        let size = CGSize(width: 64, height: 64)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 64))
            UIColor.white.setFill()
            context.fill(CGRect(x: 32, y: 0, width: 32, height: 64))
        }

        let result = await PhotoImageAnalyzer.analyze(image)
        XCTAssertNotNil(result)
        guard let result else { return }

        XCTAssertEqual(result.histogram.red.count, 64)
        XCTAssertEqual(result.histogram.green.count, 64)
        XCTAssertEqual(result.histogram.blue.count, 64)
        XCTAssertEqual(result.histogram.luminance.count, 64)

        XCTAssertEqual(result.histogram.shadowClipPercent, 50.0, accuracy: 5.0)
        XCTAssertEqual(result.histogram.highlightClipPercent, 50.0, accuracy: 5.0)

        XCTAssertNotNil(result.clippingOverlay)
        XCTAssertNotNil(result.focusPeakingOverlay)
        XCTAssertEqual(Int(result.clippingOverlay?.size.width ?? 0), 64)
        XCTAssertEqual(Int(result.focusPeakingOverlay?.size.height ?? 0), 64)
    }
}
