import Foundation
import ImageIO

enum SonyShutterCountReader {
    struct Reading: Equatable, Hashable, Sendable {
        let cameraMake: String?
        let cameraModel: String?
        let serialNumber: String?
        let shutterCount: Int?
        let sourceTag: String?
    }

    static let decipherLUT: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 256)
        for plain in 0..<249 {
            let encrypted = (plain * plain * plain) % 249
            table[encrypted] = UInt8(plain)
        }
        for byte in 249...255 {
            table[byte] = UInt8(byte)
        }
        return table
    }()

    static func decipher(_ bytes: Data) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: bytes.count)
        for (index, byte) in bytes.enumerated() {
            output[index] = decipherLUT[Int(byte)]
        }
        return output
    }

    static func offset9050(for model: String?) -> Int {
        let upper = (model ?? "")
            .uppercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Tag9050d (0x000a): latest Sony bodies (check specific variants before shorter prefixes)
        let tagDPatterns = [
            "ILCE-6700", "ILCE-7CM2", "ILCE-7CR", "ILCE-9M3",
            "ILCE-1M2", "ILCE-7M5", "ILCE-7RM6",
            "ZV-E10M2", "ILME-FX2", "ILX-LR1",
            "A6700", "A7C II", "A7CR", "A9 III", "A1 II"
        ]
        if tagDPatterns.contains(where: { upper.contains($0) }) {
            return 0x000a
        }
        // Distinguish ZV-E10 vs ZV-E1
        if upper.contains("ZV-E10") {
            return 0x003a
        }
        if upper.contains("ZV-E1") {
            return 0x000a
        }

        // Tag9050b / Tag9050c (0x003a): Gen 3/4/5 & Alpha 6100-6600
        let tagBCPatterns = [
            "ILCE-1", "ILCE-7M4", "ILCE-7RM5", "ILCE-7RM4A", "ILCE-7RM4",
            "ILCE-7RM3A", "ILCE-7RM3", "ILCE-7SM3", "ILCE-7M3", "ILCE-7C",
            "ILCE-9M2", "ILCE-9", "ILME-FX3", "ILME-FX30",
            "ILCE-6600", "ILCE-6500", "ILCE-6400", "ILCE-6300", "ILCE-6100"
        ]
        if tagBCPatterns.contains(where: { upper.contains($0) }) {
            return 0x003a
        }

        // Tag9050a (0x0032): earlier ILCE / NEX / SLT / RX
        let tagAPatterns = [
            "ILCE-7RM2", "ILCE-7SM2", "ILCE-7M2", "ILCE-7R", "ILCE-7S", "ILCE-7",
            "ILCE-6000", "ILCE-5100", "ILCE-5000",
            "NEX-", "SLT-", "DSC-RX1"
        ]
        if tagAPatterns.contains(where: { upper.contains($0) }) {
            return 0x0032
        }

        return 0x003a
    }

    static func defaultRatedShutterLife(for model: String?) -> Int? {
        let upper = (model ?? "").uppercased()
        guard !upper.isEmpty else { return nil }
        if upper.contains("ILCE-1")
            || upper.contains("ILCE-9M2")
            || (upper.contains("ILCE-9") && !upper.contains("ILCE-9M3"))
            || upper.contains("ILCE-7RM5")
            || upper.contains("ILCE-7RM4")
            || upper.contains("ILCE-7RM6") {
            return 500_000
        }
        if upper.contains("ILCE-7") || upper.contains("ILCE-6") || upper.contains("ILME-FX") {
            return 200_000
        }
        return nil
    }

    static func modelAliasesMatch(exifModel: String?, itemName: String, modelCode: String) -> Bool {
        let exifUpper = (exifModel ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exifUpper.isEmpty else { return false }

        let codeUpper = modelCode.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !codeUpper.isEmpty && codeUpper == exifUpper {
            return true
        }

        let haystack = "\(itemName) \(modelCode)".uppercased()
        if containsWholePhrase(exifUpper, in: haystack) {
            return true
        }

        let map: [(String, [String])] = [
            ("ILCE-1M2", ["α1 II", "A1 II", "ILCE-1M2"]),
            ("ILCE-1", ["α1", "A1", "ILCE-1"]),
            ("ILCE-9M3", ["α9 III", "A9 III", "ILCE-9M3"]),
            ("ILCE-9M2", ["α9 II", "A9 II", "ILCE-9M2"]),
            ("ILCE-9", ["α9", "A9", "ILCE-9"]),
            ("ILCE-7RM6", ["α7R VI", "A7R VI", "ILCE-7RM6"]),
            ("ILCE-7RM5", ["α7R V", "A7R V", "ILCE-7RM5"]),
            ("ILCE-7RM4A", ["α7R IVA", "A7R IVA", "ILCE-7RM4A"]),
            ("ILCE-7RM4", ["α7R IV", "A7R IV", "ILCE-7RM4"]),
            ("ILCE-7RM3A", ["α7R IIIA", "A7R IIIA", "ILCE-7RM3A"]),
            ("ILCE-7RM3", ["α7R III", "A7R III", "ILCE-7RM3"]),
            ("ILCE-7RM2", ["α7R II", "A7R II", "ILCE-7RM2"]),
            ("ILCE-7M5", ["α7 V", "A7 V", "ILCE-7M5"]),
            ("ILCE-7M4", ["α7 IV", "A7 IV", "ILCE-7M4"]),
            ("ILCE-7M3", ["α7 III", "A7 III", "ILCE-7M3"]),
            ("ILCE-7M2", ["α7 II", "A7 II", "ILCE-7M2"]),
            ("ILCE-7SM3", ["α7S III", "A7S III", "ILCE-7SM3"]),
            ("ILCE-7CM2", ["α7C II", "A7C II", "ILCE-7CM2"]),
            ("ILCE-7CR", ["α7CR", "A7CR", "ILCE-7CR"]),
            ("ILCE-7C", ["α7C", "A7C", "ILCE-7C"]),
            ("ILCE-6700", ["α6700", "A6700", "ILCE-6700"]),
            ("ILCE-6600", ["α6600", "A6600", "ILCE-6600"]),
            ("ILCE-6400", ["α6400", "A6400", "ILCE-6400"]),
            ("ILCE-6100", ["α6100", "A6100", "ILCE-6100"]),
            ("ILCE-6000", ["α6000", "A6000", "ILCE-6000"]),
            ("ILME-FX30", ["FX30", "ILME-FX30"]),
            ("ILME-FX3", ["FX3", "ILME-FX3"]),
            ("ILME-FX2", ["FX2", "ILME-FX2"]),
            ("ZV-E10M2", ["ZV-E10 II", "ZV-E10M2"]),
            ("ZV-E10", ["ZV-E10"]),
            ("ZV-E1", ["ZV-E1"])
        ]

        for (code, aliases) in map {
            if containsWholePhrase(code, in: exifUpper) {
                return aliases.contains { containsWholePhrase($0.uppercased(), in: haystack) }
            }
        }
        return false
    }

    private static func containsWholePhrase(_ phrase: String, in haystack: String) -> Bool {
        guard !phrase.isEmpty else { return false }
        let suffixModifiers: Set<String> = ["II", "III", "IV", "V", "VI", "M2", "M3", "A", "R", "S", "C", "MARK"]
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: phrase, range: searchStart..<haystack.endIndex) {
            let leadingOK: Bool
            if range.lowerBound == haystack.startIndex {
                leadingOK = true
            } else {
                let prev = haystack[haystack.index(before: range.lowerBound)]
                leadingOK = !prev.isLetter && !prev.isNumber
            }

            let trailingOK: Bool
            if range.upperBound == haystack.endIndex {
                trailingOK = true
            } else {
                let nextChar = haystack[range.upperBound]
                if nextChar.isLetter || nextChar.isNumber {
                    trailingOK = false
                } else {
                    let tail = haystack[range.upperBound...].drop(while: { $0.isWhitespace })
                    if let firstTailChar = tail.first,
                       firstTailChar.isLetter || firstTailChar.isNumber || firstTailChar == "-" {
                        let normalizedTail = firstTailChar == "-" ? tail.dropFirst() : tail
                        let nextToken = normalizedTail.prefix(while: { $0.isLetter || $0.isNumber })
                        trailingOK = !suffixModifiers.contains(String(nextToken))
                    } else {
                        trailingOK = true
                    }
                }
            }

            if leadingOK && trailingOK {
                return true
            }
            searchStart = range.upperBound
        }
        return false
    }

    static func read(from url: URL) -> Reading? {
        var make: String?
        var model: String?
        var imageIOSerial: String?
        var auxImageNumber: Int?

        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(url as CFURL, noCache),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any] {
            let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let aux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any]
            make = (tiff?[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            model = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let s = exif?[kCGImagePropertyExifBodySerialNumber] as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { imageIOSerial = trimmed }
            }
            if let num = aux?[kCGImagePropertyExifAuxImageNumber] as? NSNumber {
                let val = num.intValue
                if val > 0 && val < 10_000_000 {
                    auxImageNumber = val
                }
            }
        }

        let headerMaxBytes = 2 * 1024 * 1024
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            if let auxImageNumber {
                return Reading(
                    cameraMake: make,
                    cameraModel: model,
                    serialNumber: imageIOSerial,
                    shutterCount: auxImageNumber,
                    sourceTag: "Aux:ImageNumber"
                )
            }
            return nil
        }
        defer { try? handle.close() }
        let headerData = (try? handle.read(upToCount: headerMaxBytes)) ?? Data()
        guard !headerData.isEmpty else { return nil }

        let parsed = parseContainer(data: headerData, fallbackMake: make, fallbackModel: model)
        let resolvedMake = parsed?.make ?? make
        let resolvedModel = parsed?.model ?? model
        let resolvedSerial = parsed?.serial ?? imageIOSerial
        let resolvedCount = parsed?.shutterCount ?? auxImageNumber
        let resolvedTag = parsed?.sourceTag ?? (auxImageNumber != nil ? "Aux:ImageNumber" : nil)

        if resolvedMake == nil && resolvedModel == nil && resolvedSerial == nil && resolvedCount == nil {
            return nil
        }
        return Reading(
            cameraMake: resolvedMake,
            cameraModel: resolvedModel,
            serialNumber: resolvedSerial,
            shutterCount: resolvedCount,
            sourceTag: resolvedTag
        )
    }

    static func parseContainer(
        data: Data,
        fallbackMake: String? = nil,
        fallbackModel: String? = nil
    ) -> (make: String?, model: String?, serial: String?, shutterCount: Int?, sourceTag: String?)? {
        // 1. Direct TIFF / ARW
        if let result = parseTIFF(data: data, baseOffset: 0, fallbackMake: fallbackMake, fallbackModel: fallbackModel) {
            return result
        }

        // 2. JPEG APP1 Exif
        if data.count >= 4, data[0] == 0xFF, data[1] == 0xD8 {
            var pos = 2
            while pos + 4 <= data.count {
                guard data[pos] == 0xFF else { break }
                while pos < data.count && data[pos] == 0xFF { pos += 1 }
                guard pos < data.count else { break }
                let marker = data[pos]
                pos += 1
                if marker == 0xD9 || marker == 0xDA { break }
                if marker == 0x00 || (0xD0...0xD7).contains(marker) { continue }
                guard pos + 2 <= data.count else { break }
                let segLength = (Int(data[pos]) << 8) | Int(data[pos + 1])
                guard segLength >= 2, pos + segLength <= data.count else { break }
                let payloadStart = pos + 2
                let payloadEnd = pos + segLength
                if marker == 0xE1, payloadEnd - payloadStart >= 14 {
                    let exifHeader = data[payloadStart..<(payloadStart + 6)]
                    if exifHeader == Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]) {
                        let tiffStart = payloadStart + 6
                        if let res = parseTIFF(
                            data: data,
                            baseOffset: tiffStart,
                            fallbackMake: fallbackMake,
                            fallbackModel: fallbackModel
                        ) {
                            return res
                        }
                    }
                }
                pos = payloadEnd
            }
        }

        // 3. HEIF / HIF / embedded "Exif\0\0" followed by TIFF header
        let exifSignature = Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00])
        var searchStart = data.startIndex
        while let range = data.range(of: exifSignature, in: searchStart..<data.endIndex) {
            let tiffStart = range.upperBound
            if let res = parseTIFF(
                data: data,
                baseOffset: tiffStart,
                fallbackMake: fallbackMake,
                fallbackModel: fallbackModel
            ) {
                return res
            }
            searchStart = range.upperBound
        }

        return nil
    }

    private struct IFDEntry {
        let tag: UInt16
        let type: UInt16
        let count: Int
        let rawValueBytes: Data
        let valueOrOffset: UInt32
    }

    private static func parseTIFF(
        data: Data,
        baseOffset: Int,
        fallbackMake: String?,
        fallbackModel: String?
    ) -> (make: String?, model: String?, serial: String?, shutterCount: Int?, sourceTag: String?)? {
        guard baseOffset + 8 <= data.count else { return nil }
        let b0 = data[baseOffset]
        let b1 = data[baseOffset + 1]
        let b2 = data[baseOffset + 2]
        let b3 = data[baseOffset + 3]

        let littleEndian: Bool
        if b0 == 0x49 && b1 == 0x49 && b2 == 0x2A && b3 == 0x00 {
            littleEndian = true
        } else if b0 == 0x4D && b1 == 0x4D && b2 == 0x00 && b3 == 0x2A {
            littleEndian = false
        } else {
            return nil
        }

        guard let ifd0Relative = readUInt32(data, at: baseOffset + 4, littleEndian: littleEndian) else {
            return nil
        }
        let ifd0Offset = baseOffset + Int(ifd0Relative)
        let ifd0Entries = readIFD(data: data, at: ifd0Offset, littleEndian: littleEndian)

        var make = fallbackMake
        var model = fallbackModel
        var serial: String?
        var exifIFDOffset: Int?

        for entry in ifd0Entries {
            switch entry.tag {
            case 0x010F:
                if make == nil, let str = readASCIIString(data: data, baseOffset: baseOffset, entry: entry) {
                    make = str
                }
            case 0x0110:
                if model == nil, let str = readASCIIString(data: data, baseOffset: baseOffset, entry: entry) {
                    model = str
                }
            case 0x8769:
                exifIFDOffset = baseOffset + Int(entry.valueOrOffset)
            default:
                break
            }
        }

        guard let exifOffset = exifIFDOffset else { return nil }
        let exifEntries = readIFD(data: data, at: exifOffset, littleEndian: littleEndian)

        var makerNoteRange: Range<Int>?
        for entry in exifEntries {
            switch entry.tag {
            case 0xA431:
                if let str = readASCIIString(data: data, baseOffset: baseOffset, entry: entry) {
                    serial = str
                }
            case 0x927C:
                let len = entry.count
                let start = baseOffset + Int(entry.valueOrOffset)
                let clampedEnd = min(data.count, start + len)
                if len > 12, start >= baseOffset, start + 12 <= data.count {
                    makerNoteRange = start..<clampedEnd
                }
            default:
                break
            }
        }

        guard let makerRange = makerNoteRange else {
            if serial != nil || make != nil || model != nil {
                return (make, model, serial, nil, nil)
            }
            return nil
        }

        let isSony = (make?.localizedCaseInsensitiveContains("SONY") ?? false)
            || hasSonyMakerNoteHeader(data: data, at: makerRange.lowerBound)
        guard isSony else {
            return (make, model, serial, nil, nil)
        }

        let mnStart = makerRange.lowerBound
        let headerSkip = hasSonyMakerNoteHeader(data: data, at: mnStart) ? 12 : 0
        let mnIFDOffset = mnStart + headerSkip
        let makerEntries = readIFD(data: data, at: mnIFDOffset, littleEndian: littleEndian)

        var tag9050: Data?
        var tag940F: Data?
        for entry in makerEntries {
            guard entry.count > 4 else { continue }
            let primaryStart = baseOffset + Int(entry.valueOrOffset)
            let fallbackStart = mnStart + Int(entry.valueOrOffset)
            let payload: Data?
            if primaryStart >= baseOffset, primaryStart + entry.count <= data.count {
                payload = data.subdata(in: primaryStart..<(primaryStart + entry.count))
            } else if fallbackStart >= mnStart, fallbackStart + entry.count <= makerRange.upperBound {
                payload = data.subdata(in: fallbackStart..<(fallbackStart + entry.count))
            } else {
                payload = nil
            }
            guard let payload else { continue }
            if entry.tag == 0x9050 {
                tag9050 = payload
            } else if entry.tag == 0x940F {
                tag940F = payload
            }
        }

        if let tag9050 {
            let deciphered = decipher(tag9050)
            let offset = offset9050(for: model)
            if offset + 4 <= deciphered.count {
                let raw = UInt32(deciphered[offset])
                    | (UInt32(deciphered[offset + 1]) << 8)
                    | (UInt32(deciphered[offset + 2]) << 16)
                    | (UInt32(deciphered[offset + 3]) << 24)
                let count = Int(raw & 0x00FFFFFF)
                if raw != 0xFFFFFFFF && raw != 0x00FFFFFF && count > 0 && count < 10_000_000 {
                    return (make, model, serial, count, "0x9050")
                }
            }
        }

        if let tag940F {
            let deciphered = decipher(tag940F)
            if let count = extract940FCount(from: deciphered) {
                return (make, model, serial, count, "0x940F")
            }
        }

        return (make, model, serial, nil, nil)
    }

    private static func extract940FCount(from deciphered: [UInt8]) -> Int? {
        guard deciphered.count >= 8 else { return nil }
        var seen: [Int: Int] = [:]
        var index = 0
        while index + 4 <= deciphered.count {
            let value = Int(
                UInt32(deciphered[index])
                    | (UInt32(deciphered[index + 1]) << 8)
                    | (UInt32(deciphered[index + 2]) << 16)
                    | (UInt32(deciphered[index + 3]) << 24)
            )
            if value > 0 && value < 10_000_000 {
                let hits = (seen[value] ?? 0) + 1
                seen[value] = hits
                if hits >= 2 {
                    return value
                }
            }
            index += 4
        }
        return nil
    }

    private static func hasSonyMakerNoteHeader(data: Data, at offset: Int) -> Bool {
        guard offset + 12 <= data.count else { return false }
        let slice = data[offset..<(offset + 12)]
        let dsc = Data("SONY DSC \0\0\0".utf8)
        let cam = Data("SONY CAM \0\0\0".utf8)
        return slice == dsc || slice == cam
    }

    private static func readIFD(data: Data, at offset: Int, littleEndian: Bool) -> [IFDEntry] {
        guard offset >= 0, offset + 2 <= data.count,
              let count = readUInt16(data, at: offset, littleEndian: littleEndian) else {
            return []
        }
        let cappedCount = min(Int(count), 256)
        var entries: [IFDEntry] = []
        entries.reserveCapacity(cappedCount)
        var cursor = offset + 2
        for _ in 0..<cappedCount {
            guard cursor + 12 <= data.count else { break }
            guard let tag = readUInt16(data, at: cursor, littleEndian: littleEndian),
                  let type = readUInt16(data, at: cursor + 2, littleEndian: littleEndian),
                  let elemCount = readUInt32(data, at: cursor + 4, littleEndian: littleEndian),
                  let valueOrOffset = readUInt32(data, at: cursor + 8, littleEndian: littleEndian) else {
                break
            }
            let rawBytes = data.subdata(in: (cursor + 8)..<(cursor + 12))
            entries.append(
                IFDEntry(
                    tag: tag,
                    type: type,
                    count: Int(elemCount),
                    rawValueBytes: rawBytes,
                    valueOrOffset: valueOrOffset
                )
            )
            cursor += 12
        }
        return entries
    }

    private static func readASCIIString(data: Data, baseOffset: Int, entry: IFDEntry) -> String? {
        guard entry.count > 0 else { return nil }
        let raw: Data
        if entry.count <= 4 {
            raw = entry.rawValueBytes.prefix(entry.count)
        } else {
            let start = baseOffset + Int(entry.valueOrOffset)
            guard start >= baseOffset, start + entry.count <= data.count else { return nil }
            raw = data.subdata(in: start..<(start + entry.count))
        }
        let text = String(bytes: raw, encoding: .utf8)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\0 \r\n\t"))
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    private static func readUInt16(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        if littleEndian {
            return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        } else {
            return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
        }
    }

    private static func readUInt32(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        if littleEndian {
            return UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        } else {
            return (UInt32(data[offset]) << 24)
                | (UInt32(data[offset + 1]) << 16)
                | (UInt32(data[offset + 2]) << 8)
                | UInt32(data[offset + 3])
        }
    }
}
