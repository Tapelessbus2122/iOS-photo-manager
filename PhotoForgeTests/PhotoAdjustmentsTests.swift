import CoreGraphics
import UIKit
import XCTest
@testable import PhotoForge

final class PhotoAdjustmentsTests: XCTestCase {
    func testIdentityAndBackwardsCompatibleAnnotationDecoding() throws {
        let identity = PhotoAdjustments()
        XCTAssertTrue(identity.isIdentity)
        XCTAssertEqual(identity.xmpCameraRawAttributes(), "")

        var edited = PhotoAdjustments()
        edited.exposureEV = 1.25
        edited.highlights = -0.4
        edited.straightenDegrees = 2.5
        XCTAssertFalse(edited.isIdentity)
        let attrs = edited.xmpCameraRawAttributes()
        XCTAssertTrue(attrs.contains("crs:HasSettings=\"True\""))
        XCTAssertTrue(attrs.contains("crs:Exposure2012=\"+1.25\""))
        XCTAssertTrue(attrs.contains("crs:Highlights2012=\"-40\""))
        XCTAssertTrue(attrs.contains("crs:CropAngle=\"2.50\""))

        // Legacy JSON without adjustments key decodes cleanly
        let legacyJSON = """
        {
          "rating": 4,
          "rejected": false,
          "event": "Monza",
          "track": "Autodromo Nazionale Monza",
          "session": "Qualifying",
          "carNumber": "42",
          "driver": "Jane Doe",
          "corner": "Parabolica",
          "captureDetails": "ISO 800"
        }
        """
        let decoded = try JSONDecoder().decode(PhotoAnnotation.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.rating, 4)
        XCTAssertEqual(decoded.carNumber, "42")
        XCTAssertNil(decoded.adjustments)
    }

    func testCenteredCropAspectComputation() {
        let squareOnWide = NormalizedCropRect.centered(aspectRatio: 1.0, imageAspect: 1.5)
        XCTAssertEqual(squareOnWide.height, 1.0, accuracy: 0.001)
        XCTAssertEqual(squareOnWide.width, 1.0 / 1.5, accuracy: 0.001)
        XCTAssertEqual(squareOnWide.x, (1.0 - squareOnWide.width) / 2.0, accuracy: 0.001)

        let wideOnSquare = NormalizedCropRect.centered(aspectRatio: 16.0 / 9.0, imageAspect: 1.0)
        XCTAssertEqual(wideOnSquare.width, 1.0, accuracy: 0.001)
        XCTAssertEqual(wideOnSquare.height, 9.0 / 16.0, accuracy: 0.001)
    }

    func testRendererExposureDesaturationAndStraighten() throws {
        let size = CGSize(width: 80, height: 60)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        let baseImage = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.35, green: 0.15, blue: 0.10, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }

        var bright = PhotoAdjustments()
        bright.exposureEV = 1.5
        let brightResult = try XCTUnwrap(PhotoAdjustmentRenderer.renderPreview(bright, baseImage: baseImage))
        XCTAssertGreaterThan(averageRGB(brightResult).r, averageRGB(baseImage).r)

        var bw = PhotoAdjustments()
        bw.saturation = -1.0
        let bwResult = try XCTUnwrap(PhotoAdjustmentRenderer.renderPreview(bw, baseImage: baseImage))
        let bwRGB = averageRGB(bwResult)
        XCTAssertEqual(bwRGB.r, bwRGB.g, accuracy: 8)
        XCTAssertEqual(bwRGB.g, bwRGB.b, accuracy: 8)

        var rotated = PhotoAdjustments()
        rotated.straightenDegrees = 5.0
        let rotatedResult = try XCTUnwrap(PhotoAdjustmentRenderer.renderPreview(rotated, baseImage: baseImage))
        XCTAssertGreaterThan(rotatedResult.size.width, 10)
        XCTAssertGreaterThan(rotatedResult.size.height, 10)
    }

    func testMotorsportXMPIncludesCameraRawSettingsWhenEdited() throws {
        var adjustments = PhotoAdjustments()
        adjustments.exposureEV = 0.75
        adjustments.shadows = 0.30

        let xmpData = MotorsportLibrary.buildXMP(
            keywords: ["Le Mans", "Race"],
            position: "Dunlop Chicane",
            rating: 5,
            rejected: false,
            colorLabel: "Green",
            adjustments: adjustments
        )
        let xml = try XCTUnwrap(String(data: xmpData, encoding: .utf8))
        XCTAssertTrue(xml.contains("xmlns:crs=\"http://ns.adobe.com/camera-raw-settings/1.0/\""))
        XCTAssertTrue(xml.contains("crs:Exposure2012=\"+0.75\""))
        XCTAssertTrue(xml.contains("crs:Shadows2012=\"30\""))
        XCTAssertTrue(xml.contains("<xmp:Rating xmlns:xmp=\"http://ns.adobe.com/xap/1.0/\">5</xmp:Rating>"))

        let uneditedData = MotorsportLibrary.buildXMP(
            keywords: ["Le Mans"],
            position: "",
            rating: 3,
            rejected: false,
            colorLabel: "",
            adjustments: PhotoAdjustments()
        )
        let uneditedXML = try XCTUnwrap(String(data: uneditedData, encoding: .utf8))
        XCTAssertFalse(uneditedXML.contains("xmlns:crs="))
    }

    private func averageRGB(_ image: UIImage) -> (r: Double, g: Double, b: Double) {
        guard let cg = image.cgImage else { return (0, 0, 0) }
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(bytes[0]), Double(bytes[1]), Double(bytes[2]))
    }
}
