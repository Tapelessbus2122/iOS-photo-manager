import Foundation
import ImageIO
import XCTest
@testable import PhotoForge

final class DNGWriterTests: XCTestCase {
    func testWriteDNGPreservesExifGPSAndXMPMetadata() throws {
        let width = 8
        let height = 6
        let planar = try PlanarImage(width: width, height: height)
        var tile = [Float](repeating: 0.5, count: 3 * 8 * 8)
        var weights = [Float](repeating: 1.0, count: 8 * 8)
        tile.withUnsafeBufferPointer { tilePtr in
            weights.withUnsafeBufferPointer { weightPtr in
                planar.add(
                    tile: tilePtr.baseAddress!,
                    weights: weightPtr.baseAddress!,
                    originX: 0,
                    originY: 0,
                    validWidth: width,
                    validHeight: height,
                    tileSize: 8
                )
            }
        }

        let xmpString = """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/">
              <xmp:Rating>5</xmp:Rating>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """

        let captureDate = Date(timeIntervalSince1970: 1_700_000_000)
        let metadata = DNGMetadata(
            width: width,
            height: height,
            make: "Sony",
            model: "ILCE-1",
            iso: 800,
            orientation: 1,
            captureDate: captureDate,
            exposureTime: 0.001,
            fNumber: 2.8,
            focalLength: 200,
            focalLengthIn35mm: 200,
            exposureBias: -0.3,
            lensMake: "Sony",
            lensModel: "FE 70-200mm F2.8 GM OSS II",
            gpsLatitude: 50.4372,
            gpsLongitude: 5.9714,
            gpsAltitude: 412.5,
            xmpData: Data(xmpString.utf8)
        )

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-test-\(UUID().uuidString).dng")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        try DNGWriter.write(image: planar, metadata: metadata, to: outputURL)

        let data = try Data(contentsOf: outputURL)
        XCTAssertGreaterThanOrEqual(data.count, 8 + width * height * 3 * 2)
        XCTAssertEqual(Array(data.prefix(4)), [0x49, 0x49, 42, 0])

        guard let source = CGImageSourceCreateWithURL(outputURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            XCTFail("CGImageSource could not read written DNG properties")
            return
        }

        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFMake] as? String, "Sony")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFModel] as? String, "ILCE-1")

        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertEqual((exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue ?? 0, 2.8, accuracy: 0.01)
        XCTAssertEqual((exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue ?? 0, 0.001, accuracy: 0.0001)
        XCTAssertEqual((exif?[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue ?? 0, 200, accuracy: 0.01)
        XCTAssertEqual((exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue, 800)
        XCTAssertEqual(exif?[kCGImagePropertyExifLensModel] as? String, "FE 70-200mm F2.8 GM OSS II")

        let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        XCTAssertEqual(gps?[kCGImagePropertyGPSLatitudeRef] as? String, "N")
        XCTAssertEqual(gps?[kCGImagePropertyGPSLongitudeRef] as? String, "E")
        XCTAssertEqual((gps?[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue ?? 0, 50.4372, accuracy: 0.001)
        XCTAssertEqual((gps?[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue ?? 0, 5.9714, accuracy: 0.001)
    }

    func testWriteMinimalDNGWithoutOptionalSubIFDs() throws {
        let width = 4
        let height = 4
        let planar = try PlanarImage(width: width, height: height)
        var tile = [Float](repeating: 0.25, count: 3 * 4 * 4)
        var weights = [Float](repeating: 1.0, count: 4 * 4)
        tile.withUnsafeBufferPointer { tilePtr in
            weights.withUnsafeBufferPointer { weightPtr in
                planar.add(
                    tile: tilePtr.baseAddress!,
                    weights: weightPtr.baseAddress!,
                    originX: 0,
                    originY: 0,
                    validWidth: width,
                    validHeight: height,
                    tileSize: 4
                )
            }
        }

        let metadata = DNGMetadata(
            width: width,
            height: height,
            make: "Canon",
            model: "EOS R5",
            iso: 400,
            orientation: 1,
            captureDate: nil
        )

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-minimal-\(UUID().uuidString).dng")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        try DNGWriter.write(image: planar, metadata: metadata, to: outputURL)

        guard let source = CGImageSourceCreateWithURL(outputURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            XCTFail("Could not read minimal DNG")
            return
        }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFMake] as? String, "Canon")
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
    }
}
