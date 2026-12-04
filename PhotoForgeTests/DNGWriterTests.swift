import Foundation
import ImageIO
import XCTest
@testable import PhotoForge

final class DNGWriterTests: XCTestCase {
    func testWriteDNGPreservesExifGPSAndXMPMetadata() throws {
        let width = 64
        let height = 48
        let tileSize = 64
        let planar = try PlanarImage(width: width, height: height)
        let tile = [Float](repeating: 0.5, count: 3 * tileSize * tileSize)
        let weights = [Float](repeating: 1.0, count: tileSize * tileSize)
        tile.withUnsafeBufferPointer { tilePtr in
            weights.withUnsafeBufferPointer { weightPtr in
                planar.add(
                    tile: tilePtr.baseAddress!,
                    weights: weightPtr.baseAddress!,
                    originX: 0,
                    originY: 0,
                    validWidth: width,
                    validHeight: height,
                    tileSize: tileSize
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
        let expectedPixelBytes = width * height * 3 * 2
        XCTAssertGreaterThanOrEqual(data.count, 8 + expectedPixelBytes)
        XCTAssertEqual(Array(data.prefix(4)), [0x49, 0x49, 42, 0])

        let reader = try TIFFReader(data: data)
        let ifd0 = try reader.readIFD(at: reader.ifd0Offset)

        XCTAssertEqual(ifd0.longs(for: 256), [UInt32(width)])
        XCTAssertEqual(ifd0.longs(for: 257), [UInt32(height)])
        XCTAssertEqual(ifd0.shorts(for: 258), [16, 16, 16])
        XCTAssertEqual(ifd0.shorts(for: 262), [34892])
        XCTAssertEqual(ifd0.ascii(for: 271), "Sony")
        XCTAssertEqual(ifd0.ascii(for: 272), "ILCE-1")
        XCTAssertEqual(ifd0.shorts(for: 277), [3])
        XCTAssertEqual(ifd0.shorts(for: 284), [1])
        XCTAssertEqual(ifd0.shorts(for: 339), [1, 1, 1])
        XCTAssertEqual(ifd0.bytes(for: 50706), [1, 4, 0, 0])
        XCTAssertEqual(ifd0.longs(for: 50717), [65_535, 65_535, 65_535])
        XCTAssertEqual(ifd0.longs(for: 50720), [UInt32(width), UInt32(height)])
        XCTAssertEqual(ifd0.longs(for: 50829), [0, 0, UInt32(height), UInt32(width)])

        let stripOffset = try XCTUnwrap(ifd0.longs(for: 273)?.first)
        let stripBytes = try XCTUnwrap(ifd0.longs(for: 279)?.first)
        XCTAssertEqual(Int(stripBytes), expectedPixelBytes)
        XCTAssertEqual(Int(stripOffset) + Int(stripBytes), data.count)

        let firstSample = reader.uint16(at: Int(stripOffset))
        XCTAssertEqual(firstSample, UInt16((0.5 * 65_535.0).rounded()))

        let xmpBytes = try XCTUnwrap(ifd0.bytes(for: 700))
        let decodedXMP = String(decoding: xmpBytes, as: UTF8.self)
        XCTAssertTrue(decodedXMP.contains("<xmp:Rating>5</xmp:Rating>"))

        let exifOffset = try XCTUnwrap(ifd0.longs(for: 34665)?.first)
        let exifIFD = try reader.readIFD(at: Int(exifOffset))
        XCTAssertEqual(exifIFD.bytes(for: 36864), [0x30, 0x32, 0x33, 0x32])
        XCTAssertEqual(exifIFD.rationals(for: 33434)?.first ?? 0, 0.001, accuracy: 0.0001)
        XCTAssertEqual(exifIFD.rationals(for: 33437)?.first ?? 0, 2.8, accuracy: 0.01)
        XCTAssertEqual(exifIFD.shorts(for: 34855), [800])
        XCTAssertEqual(exifIFD.srationals(for: 37380)?.first ?? 0, -0.3, accuracy: 0.01)
        XCTAssertEqual(exifIFD.rationals(for: 37386)?.first ?? 0, 200, accuracy: 0.01)
        XCTAssertEqual(exifIFD.shorts(for: 41989), [200])
        XCTAssertEqual(exifIFD.ascii(for: 42035), "Sony")
        XCTAssertEqual(exifIFD.ascii(for: 42036), "FE 70-200mm F2.8 GM OSS II")
        XCTAssertEqual(exifIFD.ascii(for: 36867)?.count, 19)
        XCTAssertEqual(exifIFD.ascii(for: 36868)?.count, 19)

        let gpsOffset = try XCTUnwrap(ifd0.longs(for: 34853)?.first)
        let gpsIFD = try reader.readIFD(at: Int(gpsOffset))
        XCTAssertEqual(gpsIFD.bytes(for: 0), [2, 3, 0, 0])
        XCTAssertEqual(gpsIFD.ascii(for: 1), "N")
        XCTAssertEqual(gpsIFD.dmsDegrees(for: 2) ?? 0, 50.4372, accuracy: 0.001)
        XCTAssertEqual(gpsIFD.ascii(for: 3), "E")
        XCTAssertEqual(gpsIFD.dmsDegrees(for: 4) ?? 0, 5.9714, accuracy: 0.001)
        XCTAssertEqual(gpsIFD.bytes(for: 5), [0])
        XCTAssertEqual(gpsIFD.rationals(for: 6)?.first ?? 0, 412.5, accuracy: 0.01)

        // Also validate via Apple ImageIO whenever the runtime's RAW/TIFF parser returns properties.
        if let props = loadImageIOProperties(url: outputURL, data: data) {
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
    }

    func testWriteMinimalDNGWithoutOptionalSubIFDs() throws {
        let width = 32
        let height = 32
        let tileSize = 32
        let planar = try PlanarImage(width: width, height: height)
        let tile = [Float](repeating: 0.25, count: 3 * tileSize * tileSize)
        let weights = [Float](repeating: 1.0, count: tileSize * tileSize)
        tile.withUnsafeBufferPointer { tilePtr in
            weights.withUnsafeBufferPointer { weightPtr in
                planar.add(
                    tile: tilePtr.baseAddress!,
                    weights: weightPtr.baseAddress!,
                    originX: 0,
                    originY: 0,
                    validWidth: width,
                    validHeight: height,
                    tileSize: tileSize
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

        let data = try Data(contentsOf: outputURL)
        let reader = try TIFFReader(data: data)
        let ifd0 = try reader.readIFD(at: reader.ifd0Offset)

        XCTAssertEqual(ifd0.ascii(for: 271), "Canon")
        XCTAssertEqual(ifd0.ascii(for: 272), "EOS R5")
        XCTAssertNil(ifd0.bytes(for: 700))
        XCTAssertNil(ifd0.longs(for: 34853))

        let exifOffset = try XCTUnwrap(ifd0.longs(for: 34665)?.first)
        let exifIFD = try reader.readIFD(at: Int(exifOffset))
        XCTAssertEqual(exifIFD.shorts(for: 34855), [400])

        let stripOffset = try XCTUnwrap(ifd0.longs(for: 273)?.first)
        let firstSample = reader.uint16(at: Int(stripOffset))
        XCTAssertEqual(firstSample, UInt16((0.25 * 65_535.0).rounded()))

        if let props = loadImageIOProperties(url: outputURL, data: data) {
            let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            XCTAssertEqual(tiff?[kCGImagePropertyTIFFMake] as? String, "Canon")
            XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        }
    }

    private func loadImageIOProperties(url: URL, data: Data) -> [CFString: Any]? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            return props
        }
        let tiffHint: [CFString: Any] = [kCGImageSourceTypeIdentifierHint: "public.tiff" as CFString]
        if let source = CGImageSourceCreateWithData(data as CFData, tiffHint as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            return props
        }
        return nil
    }
}

// MARK: - Strict little-endian TIFF / DNG binary test reader

private struct TIFFReader {
    enum ReaderError: Error {
        case invalidHeader
        case outOfBounds
        case unsortedIFD
    }

    struct IFD {
        struct RawEntry {
            let tag: UInt16
            let type: UInt16
            let count: UInt32
            let bytes: [UInt8]
        }

        let entries: [UInt16: RawEntry]

        func bytes(for tag: UInt16) -> [UInt8]? {
            entries[tag]?.bytes
        }

        func ascii(for tag: UInt16) -> String? {
            guard let raw = entries[tag]?.bytes else { return nil }
            let trimmed = raw.last == 0 ? Array(raw.dropLast()) : raw
            return String(decoding: trimmed, as: UTF8.self)
        }

        func shorts(for tag: UInt16) -> [UInt16]? {
            guard let entry = entries[tag], entry.type == 3 else { return nil }
            var values: [UInt16] = []
            values.reserveCapacity(Int(entry.count))
            for i in 0..<Int(entry.count) {
                let b0 = UInt16(entry.bytes[i * 2])
                let b1 = UInt16(entry.bytes[i * 2 + 1])
                values.append(b0 | (b1 << 8))
            }
            return values
        }

        func longs(for tag: UInt16) -> [UInt32]? {
            guard let entry = entries[tag], entry.type == 4 else { return nil }
            var values: [UInt32] = []
            values.reserveCapacity(Int(entry.count))
            for i in 0..<Int(entry.count) {
                let offset = i * 4
                let v = UInt32(entry.bytes[offset])
                    | (UInt32(entry.bytes[offset + 1]) << 8)
                    | (UInt32(entry.bytes[offset + 2]) << 16)
                    | (UInt32(entry.bytes[offset + 3]) << 24)
                values.append(v)
            }
            return values
        }

        func rationals(for tag: UInt16) -> [Double]? {
            guard let entry = entries[tag], entry.type == 5 else { return nil }
            var values: [Double] = []
            values.reserveCapacity(Int(entry.count))
            for i in 0..<Int(entry.count) {
                let offset = i * 8
                let num = readUInt32(entry.bytes, at: offset)
                let den = readUInt32(entry.bytes, at: offset + 4)
                values.append(den == 0 ? 0 : Double(num) / Double(den))
            }
            return values
        }

        func srationals(for tag: UInt16) -> [Double]? {
            guard let entry = entries[tag], entry.type == 10 else { return nil }
            var values: [Double] = []
            values.reserveCapacity(Int(entry.count))
            for i in 0..<Int(entry.count) {
                let offset = i * 8
                let num = Int32(bitPattern: readUInt32(entry.bytes, at: offset))
                let den = Int32(bitPattern: readUInt32(entry.bytes, at: offset + 4))
                values.append(den == 0 ? 0 : Double(num) / Double(den))
            }
            return values
        }

        func dmsDegrees(for tag: UInt16) -> Double? {
            guard let dms = rationals(for: tag), dms.count == 3 else { return nil }
            return dms[0] + dms[1] / 60.0 + dms[2] / 3600.0
        }

        private func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }
    }

    let bytes: [UInt8]
    let ifd0Offset: Int

    init(data: Data) throws {
        self.bytes = Array(data)
        guard bytes.count >= 8,
              bytes[0] == 0x49, bytes[1] == 0x49,
              bytes[2] == 42, bytes[3] == 0 else {
            throw ReaderError.invalidHeader
        }
        self.ifd0Offset = Int(
            UInt32(bytes[4])
            | (UInt32(bytes[5]) << 8)
            | (UInt32(bytes[6]) << 16)
            | (UInt32(bytes[7]) << 24)
        )
    }

    func uint16(at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    func readIFD(at offset: Int) throws -> IFD {
        guard offset >= 0, offset + 2 <= bytes.count else { throw ReaderError.outOfBounds }
        let count = Int(uint16(at: offset))
        guard offset + 2 + count * 12 + 4 <= bytes.count else { throw ReaderError.outOfBounds }

        var map: [UInt16: IFD.RawEntry] = [:]
        var previousTag: UInt16?
        for i in 0..<count {
            let entryOffset = offset + 2 + i * 12
            let tag = uint16(at: entryOffset)
            if let prev = previousTag, tag <= prev {
                throw ReaderError.unsortedIFD
            }
            previousTag = tag

            let type = uint16(at: entryOffset + 2)
            let valueCount = uint32(at: entryOffset + 4)
            let unitSize = Self.byteSize(forType: type)
            let totalBytes = Int(valueCount) * unitSize

            let valueBytes: [UInt8]
            if totalBytes <= 4 {
                valueBytes = Array(bytes[(entryOffset + 8)..<(entryOffset + 8 + totalBytes)])
            } else {
                let valueOffset = Int(uint32(at: entryOffset + 8))
                guard valueOffset >= 0, valueOffset + totalBytes <= bytes.count else {
                    throw ReaderError.outOfBounds
                }
                valueBytes = Array(bytes[valueOffset..<(valueOffset + totalBytes)])
            }

            map[tag] = IFD.RawEntry(tag: tag, type: type, count: valueCount, bytes: valueBytes)
        }
        return IFD(entries: map)
    }

    private static func byteSize(forType type: UInt16) -> Int {
        switch type {
        case 1, 2, 7: return 1
        case 3: return 2
        case 4: return 4
        case 5, 10: return 8
        default: return 1
        }
    }
}
