import Darwin
import Foundation

struct DNGMetadata {
    var width: Int
    var height: Int
    var make: String
    var model: String
    var iso: Double
    var orientation: UInt32
    var captureDate: Date?
    var exposureTime: Double? = nil
    var fNumber: Double? = nil
    var focalLength: Double? = nil
    var focalLengthIn35mm: UInt16? = nil
    var exposureBias: Double? = nil
    var lensMake: String? = nil
    var lensModel: String? = nil
    var gpsLatitude: Double? = nil
    var gpsLongitude: Double? = nil
    var gpsAltitude: Double? = nil
    var xmpData: Data? = nil
    var software: String = "PhotoForge"
}

/// Writes an uncompressed 16-bit linear (LinearRaw) DNG.
///
/// The pixel data is linear Rec.2020, so ColorMatrix1 is XYZ(D65) to Rec.2020 and
/// ForwardMatrix1 is Rec.2020 to XYZ(D50) and the calibration illuminant is D65. This
/// mirrors the non-CFA export path in RawForge's ImageSaver.
enum DNGWriter {
    private static let timestampLock = NSLock()
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    private enum TIFFType: UInt16 {
        case byte = 1
        case ascii = 2
        case short = 3
        case long = 4
        case rational = 5
        case undefined = 7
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
        image.adviseSequentialRead()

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
            shortTag(274, [UInt16(max(1, min(metadata.orientation, 8)))]),
            shortTag(277, [3]),                                       // SamplesPerPixel
            longTag(278, [UInt32(height)]),                           // RowsPerStrip
            longTag(279, [UInt32(byteCount)]),                        // StripByteCounts
            rational(282, [(300, 1)]),
            rational(283, [(300, 1)]),
            shortTag(284, [1]),                                       // PlanarConfiguration: chunky RGB
            shortTag(296, [2]),                                       // inches
            ascii(305, metadata.software),
            ascii(306, timestamp(metadata.captureDate ?? Date())),
            shortTag(339, [1, 1, 1]),                                 // SampleFormat: unsigned int
            byteTag(50706, [1, 4, 0, 0]),                             // DNGVersion 1.4
            byteTag(50707, [1, 1, 0, 0]),                             // DNGBackwardVersion
            ascii(50708, String("\(metadata.make) \(metadata.model)".prefix(63))),
            rational(50714, [(0, 1), (0, 1), (0, 1)]),                // BlackLevel
            longTag(50717, [65_535, 65_535, 65_535]),                 // WhiteLevel (per sample)
            rational(50718, [(1, 1), (1, 1)]),                        // DefaultScale
            longTag(50719, [0, 0]),                                   // DefaultCropOrigin
            longTag(50720, [UInt32(width), UInt32(height)]),          // DefaultCropSize
            srational(50721, xyzToRec2020.map { (Int32(($0 * 1_000_000).rounded()), 1_000_000) }),
            rational(50728, [(1, 1), (1, 1), (1, 1)]),                // AsShotNeutral
            srational(50764, rec2020ToXYZD50.map { (Int32(($0 * 1_000_000).rounded()), 1_000_000) }),
            shortTag(50778, [21]),                                    // D65
            longTag(50829, [0, 0, UInt32(height), UInt32(width)]),    // ActiveArea (top, left, bottom, right)
        ]

        if let xmpData = metadata.xmpData, !xmpData.isEmpty {
            entries.append(byteTag(700, Array(xmpData)))
        }

        let exifEntries = buildExifEntries(from: metadata)
        if !exifEntries.isEmpty {
            entries.append(longTag(34665, [0]))                       // ExifIFDPointer, patched below
        }

        let gpsEntries = buildGPSEntries(from: metadata)
        if !gpsEntries.isEmpty {
            entries.append(longTag(34853, [0]))                       // GPSInfoIFDPointer, patched below
        }

        let ifd0Offset = 8
        let initialIFD0 = serializeIFD(entries: entries, baseOffset: ifd0Offset)

        let exifOffset = ifd0Offset + initialIFD0.count
        let exifBlock = exifEntries.isEmpty ? Data() : serializeIFD(entries: exifEntries, baseOffset: exifOffset)

        let gpsOffset = exifOffset + exifBlock.count
        let gpsBlock = gpsEntries.isEmpty ? Data() : serializeIFD(entries: gpsEntries, baseOffset: gpsOffset)

        let dataStart = gpsOffset + gpsBlock.count

        // Patch inline 4-byte offset tags now that the layout is known.
        if let index = entries.firstIndex(where: { $0.tag == 273 }) {
            entries[index] = longTag(273, [UInt32(dataStart)])
        }
        if !exifEntries.isEmpty, let index = entries.firstIndex(where: { $0.tag == 34665 }) {
            entries[index] = longTag(34665, [UInt32(exifOffset)])
        }
        if !gpsEntries.isEmpty, let index = entries.firstIndex(where: { $0.tag == 34853 }) {
            entries[index] = longTag(34853, [UInt32(gpsOffset)])
        }

        let ifd0Block = serializeIFD(entries: entries, baseOffset: ifd0Offset)
        assert(ifd0Offset + ifd0Block.count + exifBlock.count + gpsBlock.count == dataStart)

        var preamble = Data()
        preamble.reserveCapacity(8 + ifd0Block.count + exifBlock.count + gpsBlock.count)
        preamble.append(contentsOf: [0x49, 0x49])                       // little endian
        preamble.append(contentsOf: littleEndian16([42]))
        preamble.append(contentsOf: littleEndian32([UInt32(ifd0Offset)]))
        preamble.append(ifd0Block)
        if !exifBlock.isEmpty { preamble.append(exifBlock) }
        if !gpsBlock.isEmpty { preamble.append(gpsBlock) }

        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        let fd = handle.fileDescriptor
        _ = Darwin.fcntl(fd, F_NOCACHE, 1)

        try preamble.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            try writeAll(fd: fd, pointer: base, byteCount: raw.count)
        }

        let batchRows = min(64, max(1, height))
        let samplesPerRow = width * 3
        var chunkBuffer = [UInt16](repeating: 0, count: samplesPerRow * batchRows)
        var invWeights = [Float](repeating: 0, count: width)
        var channelScratch = [Float](repeating: 0, count: width)

        var y = 0
        while y < height {
            if Task.isCancelled {
                throw CancellationError()
            }
            let rowsInChunk = min(batchRows, height - y)
            try autoreleasepool {
                chunkBuffer.withUnsafeMutableBufferPointer { buffer in
                    let basePtr = buffer.baseAddress!
                    for localRow in 0..<rowsInChunk {
                        image.readRow(
                            y + localRow,
                            into: basePtr + localRow * samplesPerRow,
                            invWeights: &invWeights,
                            channelScratch: &channelScratch
                        )
                    }
                }
                let chunkByteCount = rowsInChunk * bytesPerRow
                try chunkBuffer.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    try writeAll(fd: fd, pointer: base, byteCount: chunkByteCount)
                }
            }
            y += rowsInChunk
        }
        try handle.close()
    }

    private static func writeAll(fd: Int32, pointer: UnsafeRawPointer, byteCount: Int) throws {
        var offset = 0
        while offset < byteCount {
            let written = Darwin.write(fd, pointer.advanced(by: offset), byteCount - offset)
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else {
                let code = POSIXErrorCode(rawValue: errno) ?? .EIO
                throw POSIXError(code)
            }
        }
    }

    // MARK: - Sub-IFDs and metadata builders

    private static func buildExifEntries(from metadata: DNGMetadata) -> [Entry] {
        var entries: [Entry] = [
            undefinedTag(36864, [0x30, 0x32, 0x33, 0x32]),            // ExifVersion "0232"
            ascii(36867, timestamp(metadata.captureDate ?? Date())),  // DateTimeOriginal
            ascii(36868, timestamp(metadata.captureDate ?? Date())),  // DateTimeDigitized
        ]
        if let exposureTime = metadata.exposureTime, exposureTime > 0, exposureTime.isFinite {
            entries.append(rational(33434, [exposureRational(for: exposureTime)]))
        }
        if let fNumber = metadata.fNumber, fNumber > 0, fNumber.isFinite {
            let scaled = max(1, min(Int64(Int32.max), Int64((fNumber * 1000).rounded())))
            entries.append(rational(33437, [(scaled, 1000)]))
        }
        if metadata.iso > 0, metadata.iso < 65_535 {
            entries.append(shortTag(34855, [UInt16(metadata.iso.rounded())]))
        }
        if let bias = metadata.exposureBias, bias.isFinite {
            let scaled = max(Int64(Int32.min), min(Int64(Int32.max), Int64((bias * 1000).rounded())))
            entries.append(srational(37380, [(Int32(scaled), 1000)]))
        }
        if let focalLength = metadata.focalLength, focalLength > 0, focalLength.isFinite {
            let scaled = max(1, min(Int64(Int32.max), Int64((focalLength * 1000).rounded())))
            entries.append(rational(37386, [(scaled, 1000)]))
        }
        if let focalLengthIn35mm = metadata.focalLengthIn35mm, focalLengthIn35mm > 0 {
            entries.append(shortTag(41989, [focalLengthIn35mm]))
        }
        if let lensMake = metadata.lensMake, !lensMake.isEmpty {
            entries.append(ascii(42035, lensMake))
        }
        if let lensModel = metadata.lensModel, !lensModel.isEmpty {
            entries.append(ascii(42036, lensModel))
        }
        return entries
    }

    private static func buildGPSEntries(from metadata: DNGMetadata) -> [Entry] {
        guard let latitude = metadata.gpsLatitude, latitude.isFinite,
              let longitude = metadata.gpsLongitude, longitude.isFinite else {
            return []
        }
        var entries: [Entry] = [
            byteTag(0, [2, 3, 0, 0]),                                 // GPSVersionID
            ascii(1, latitude >= 0 ? "N" : "S"),
            rational(2, dmsRational(abs(latitude))),
            ascii(3, longitude >= 0 ? "E" : "W"),
            rational(4, dmsRational(abs(longitude))),
        ]
        if let altitude = metadata.gpsAltitude, altitude.isFinite {
            entries.append(byteTag(5, [altitude < 0 ? 1 : 0]))
            let scaled = max(0, min(Int64(Int32.max), Int64((abs(altitude) * 1000).rounded())))
            entries.append(rational(6, [(scaled, 1000)]))
        }
        return entries
    }

    private static func serializeIFD(entries: [Entry], baseOffset: Int) -> Data {
        let sorted = entries.sorted { $0.tag < $1.tag }
        let dirSize = 2 + sorted.count * 12 + 4
        let extraBase = baseOffset + dirSize

        var extras = Data()
        var offsets: [UInt16: Int] = [:]
        for item in sorted where item.data.count > 4 {
            if extras.count % 2 != 0 { extras.append(0) }
            offsets[item.tag] = extraBase + extras.count
            extras.append(contentsOf: item.data)
        }
        while (baseOffset + dirSize + extras.count) % 4 != 0 {
            extras.append(0)
        }

        var directory = Data()
        directory.append(contentsOf: littleEndian16([UInt16(sorted.count)]))
        for item in sorted {
            directory.append(contentsOf: littleEndian16([item.tag]))
            directory.append(contentsOf: littleEndian16([item.type.rawValue]))
            directory.append(contentsOf: littleEndian32([item.count]))
            if item.data.count > 4 {
                directory.append(contentsOf: littleEndian32([UInt32(offsets[item.tag] ?? 0)]))
            } else {
                var inline = item.data
                while inline.count < 4 { inline.append(0) }
                directory.append(contentsOf: inline)
            }
        }
        directory.append(contentsOf: littleEndian32([0]))

        var block = Data()
        block.reserveCapacity(directory.count + extras.count)
        block.append(directory)
        block.append(extras)
        return block
    }

    private static func exposureRational(for seconds: Double) -> (Int64, Int64) {
        if seconds > 0 && seconds < 1 {
            let denom = max(1, min(Int64(Int32.max), Int64((1.0 / seconds).rounded())))
            if abs(1.0 / Double(denom) - seconds) / seconds < 0.01 {
                return (1, denom)
            }
        }
        let numerator = max(1, min(Int64(Int32.max), Int64((seconds * 1_000_000).rounded())))
        return (numerator, 1_000_000)
    }

    private static func dmsRational(_ degrees: Double) -> [(Int64, Int64)] {
        let totalSeconds = max(0, degrees * 3600.0)
        var wholeDegrees = Int64(totalSeconds / 3600.0)
        let remainderAfterDegrees = totalSeconds - Double(wholeDegrees) * 3600.0
        var wholeMinutes = Int64(remainderAfterDegrees / 60.0)
        let remainingSeconds = max(0, remainderAfterDegrees - Double(wholeMinutes) * 60.0)
        var scaledSeconds = Int64((remainingSeconds * 10_000.0).rounded())
        if scaledSeconds >= 600_000 {
            scaledSeconds -= 600_000
            wholeMinutes += 1
        }
        if wholeMinutes >= 60 {
            wholeMinutes -= 60
            wholeDegrees += 1
        }
        return [(wholeDegrees, 1), (wholeMinutes, 1), (scaledSeconds, 10_000)]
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

    private static func undefinedTag(_ tag: UInt16, _ bytes: [UInt8]) -> Entry {
        Entry(tag: tag, type: .undefined, count: UInt32(bytes.count), data: bytes)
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
        timestampLock.lock()
        defer { timestampLock.unlock() }
        return timestampFormatter.string(from: date)
    }
}
