import Foundation

struct DNGMetadata {
    var width: Int
    var height: Int
    var make: String
    var model: String
    var iso: Double
    var orientation: UInt32
    var captureDate: Date?
    var software: String = "PhotoForge 1.0"
}

/// Writes an uncompressed 16-bit linear (LinearRaw) DNG.
///
/// The pixel data is linear Rec.2020, so ColorMatrix1 is XYZ(D65) to Rec.2020 and
/// ForwardMatrix1 is Rec.2020 to XYZ(D50) and the calibration illuminant is D65. This
/// mirrors the non-CFA export path in RawForge's ImageSaver.
enum DNGWriter {
    private enum TIFFType: UInt16 {
        case byte = 1
        case ascii = 2
        case short = 3
        case long = 4
        case rational = 5
        case srational = 10
    }

    private struct Entry {
        let tag: UInt16
        let type: TIFFType
        let count: UInt32
        let data: [UInt8]
    }

    private static let rec2020ToXYZ: [Double] = [
        0.6369580, 0.1446169, 0.1688810,
        0.2627002, 0.6779981, 0.0593017,
        0.0000000, 0.0280727, 1.0609851,
    ]

    // ColorMatrix1 maps XYZ (D65) -> camera (here: linear Rec.2020), i.e. the inverse.
    private static let xyzToRec2020: [Double] = [
        1.716651, -0.355671, -0.253366,
        -0.666684, 1.616481, 0.015769,
        0.017640, -0.042771, 0.942103,
    ]

    // ForwardMatrix1 maps camera -> XYZ with a D50 white point (DNG PCS).
    private static let rec2020ToXYZD50: [Double] = [
        0.673424, 0.165641, 0.125129,
        0.279018, 0.675340, 0.045638,
        -0.001930, 0.029978, 0.797333,
    ]

    static func write(image: PlanarImage, metadata: DNGMetadata, to url: URL) throws {
        let width = metadata.width
        let height = metadata.height
        let bytesPerRow = width * 3 * 2
        let byteCount = bytesPerRow * height

        var entries: [Entry] = [
            longTag(254, [0]),                                        // NewSubfileType
            longTag(256, [UInt32(width)]),                            // ImageWidth
            longTag(257, [UInt32(height)]),                           // ImageLength
            shortTag(258, [16, 16, 16]),                              // BitsPerSample
            shortTag(259, [1]),                                       // Compression: none
            shortTag(262, [34892]),                                   // LinearRaw
            ascii(271, metadata.make),
            ascii(272, metadata.model),
            longTag(273, [0]),                                        // StripOffsets, patched below
            shortTag(274, [UInt16(min(metadata.orientation, 8))]),
            shortTag(277, [3]),                                       // SamplesPerPixel
            longTag(278, [UInt32(height)]),                           // RowsPerStrip
            longTag(279, [UInt32(byteCount)]),                        // StripByteCounts
            rational(282, [(300, 1)]),
            rational(283, [(300, 1)]),
            shortTag(296, [2]),                                       // inches
            ascii(305, metadata.software),
            ascii(306, timestamp(metadata.captureDate ?? Date())),
            byteTag(50706, [1, 4, 0, 0]),                             // DNGVersion 1.4
            byteTag(50707, [1, 1, 0, 0]),                             // DNGBackwardVersion
            ascii(50708, String("\(metadata.make) \(metadata.model)".prefix(63))),
            rational(50714, [(0, 1), (0, 1), (0, 1)]),                // BlackLevel
            longTag(50717, [65_535]),                                 // WhiteLevel
            srational(50721, xyzToRec2020.map { (Int32(($0 * 1_000_000).rounded()), 1_000_000) }),
            rational(50728, [(1, 1), (1, 1), (1, 1)]),                // AsShotNeutral
            srational(50764, rec2020ToXYZD50.map { (Int32(($0 * 1_000_000).rounded()), 1_000_000) }),
            shortTag(50778, [21]),                                    // D65
            ascii(36867, timestamp(metadata.captureDate ?? Date())),   // DateTimeOriginal
        ]

        if metadata.iso > 0, metadata.iso < 65_535 {
            entries.append(shortTag(34855, [UInt16(metadata.iso)]))
        }

        entries.sort { $0.tag < $1.tag }

        let ifdOffset = 8
        let ifdSize = 2 + entries.count * 12 + 4
        let extraBase = ifdOffset + ifdSize

        // Lay out out-of-line values after the IFD.
        var extras = Data()
        var offsets: [Int: Int] = [:]
        for item in entries where item.data.count > 4 {
            while (extras.count % 2) != 0 { extras.append(0) }
            offsets[Int(item.tag)] = extraBase + extras.count
            extras.append(contentsOf: item.data)
        }
        var dataStart = extraBase + extras.count
        while dataStart % 4 != 0 {
            extras.append(0)
            dataStart += 1
        }

        // Patch the strip offset now that the layout is known.
        if let index = entries.firstIndex(where: { $0.tag == 273 }) {
            let replacement = Entry(tag: 273, type: .long, count: 1, data: littleEndian32([UInt32(dataStart)]))
            entries[index] = replacement
        }

        var header = Data()
        header.append(contentsOf: [0x49, 0x49])                 // little endian
        header.append(contentsOf: littleEndian16([42]))
        header.append(contentsOf: littleEndian32([UInt32(ifdOffset)]))
        header.append(contentsOf: littleEndian16([UInt16(entries.count)]))

        var directory = Data()
        for item in entries {
            directory.append(contentsOf: littleEndian16([item.tag]))
            directory.append(contentsOf: littleEndian16([item.type.rawValue]))
            directory.append(contentsOf: littleEndian32([item.count]))
            if item.data.count > 4 {
                directory.append(contentsOf: littleEndian32([UInt32(offsets[Int(item.tag)] ?? 0)]))
            } else {
                var inline = item.data
                while inline.count < 4 { inline.append(0) }
                directory.append(contentsOf: inline)
            }
        }
        directory.append(contentsOf: littleEndian32([0]))

        assert(header.count + directory.count == extraBase)

        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: header)
        try handle.write(contentsOf: directory)
        try handle.write(contentsOf: extras)

        var row = [UInt16](repeating: 0, count: width * 3)
        for y in 0..<height {
            row.withUnsafeMutableBufferPointer { buffer in
                image.readRow(y, into: buffer.baseAddress!)
            }
            let chunk = row.withUnsafeBytes { Data($0) }
            try handle.write(contentsOf: chunk)
        }
        try handle.close()
    }

    // MARK: - Tag helpers

    private static func shortTag(_ tag: UInt16, _ shorts: [UInt16]) -> Entry {
        Entry(tag: tag, type: .short, count: UInt32(shorts.count), data: littleEndian16(shorts))
    }

    private static func longTag(_ tag: UInt16, _ longs: [UInt32]) -> Entry {
        Entry(tag: tag, type: .long, count: UInt32(longs.count), data: littleEndian32(longs))
    }

    private static func byteTag(_ tag: UInt16, _ bytes: [UInt8]) -> Entry {
        Entry(tag: tag, type: .byte, count: UInt32(bytes.count), data: bytes)
    }

    private static func ascii(_ tag: UInt16, _ value: String) -> Entry {
        var bytes = Array(value.utf8)
        bytes.append(0)
        return Entry(tag: tag, type: .ascii, count: UInt32(bytes.count), data: bytes)
    }

    private static func rationale(_ values: [(Int64, Int64)]) -> [UInt8] {
        var bytes: [UInt8] = []
        for (numerator, denominator) in values {
            bytes.append(contentsOf: littleEndian32([UInt32(bitPattern: Int32(numerator))]))
            bytes.append(contentsOf: littleEndian32([UInt32(bitPattern: Int32(denominator))]))
        }
        return bytes
    }

    private static func rational(_ tag: UInt16, _ values: [(Int64, Int64)]) -> Entry {
        Entry(tag: tag, type: .rational, count: UInt32(values.count), data: rationale(values))
    }

    private static func srational(_ tag: UInt16, _ values: [(Int32, Int32)]) -> Entry {
        let pairs = values.map { (Int64($0.0), Int64($0.1)) }
        return Entry(tag: tag, type: .srational, count: UInt32(values.count), data: rationale(pairs))
    }

    private static func littleEndian16(_ values: [UInt16]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 2)
        for value in values {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
        }
        return bytes
    }

    private static func littleEndian32(_ values: [UInt32]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 4)
        for value in values {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
            bytes.append(UInt8((value >> 16) & 0xFF))
            bytes.append(UInt8((value >> 24) & 0xFF))
        }
        return bytes
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.string(from: date)
    }
}
