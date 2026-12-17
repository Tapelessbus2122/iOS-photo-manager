import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import simd

enum CubeLUTError: LocalizedError, Equatable {
    case emptyFile
    case invalidHeader(String)
    case unsupportedSize(Int)
    case malformedRow(Int)
    case rowCountMismatch(expected: Int, actual: Int)
    case invalidDomain
    case fileUnreadable

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "This .cube file does not contain any LUT data."
        case .invalidHeader(let detail):
            return "Invalid .cube header: \(detail)"
        case .unsupportedSize(let size):
            return "Unsupported LUT size (\(size))."
        case .malformedRow(let line):
            return "Could not parse .cube data on line \(line)."
        case .rowCountMismatch(let expected, let actual):
            return "Expected \(expected) color entries in .cube file, found \(actual)."
        case .invalidDomain:
            return "This .cube file has an invalid DOMAIN_MIN / DOMAIN_MAX range."
        case .fileUnreadable:
            return "Could not read this .cube file as text."
        }
    }
}

enum CubeLUTKind: String, Codable, Equatable, Hashable, Sendable {
    case lut3D
    case lut1D
}

struct ParsedCubeLUT: Sendable {
    let title: String?
    let kind: CubeLUTKind
    let size: Int
    let domainMin: SIMD3<Float>
    let domainMax: SIMD3<Float>
    let values: [SIMD3<Float>]

    var hasCustomDomain: Bool {
        let minDiff = simd_length(domainMin - SIMD3<Float>(0, 0, 0))
        let maxDiff = simd_length(domainMax - SIMD3<Float>(1, 1, 1))
        return minDiff > 0.0001 || maxDiff > 0.0001
    }
}

struct PreparedColorCube: @unchecked Sendable {
    let dimension: Int
    let data: Data
    let nsData: NSData

    init(dimension: Int, data: Data) {
        self.dimension = dimension
        self.data = data
        self.nsData = data as NSData
    }
}

enum CubeLUTParser {
    private static let pow10Table: [Double] = [
        1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7,
        1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
    ]

    static func parse(data: Data, fallbackTitle: String? = nil) throws -> ParsedCubeLUT {
        guard !data.isEmpty else {
            throw CubeLUTError.emptyFile
        }
        return try data.withUnsafeBytes { rawBuffer in
            let byteBuffer = rawBuffer.bindMemory(to: UInt8.self)
            return try parseUTF8Bytes(byteBuffer, fallbackTitle: fallbackTitle)
        }
    }

    static func parse(text: String, fallbackTitle: String? = nil) throws -> ParsedCubeLUT {
        guard !text.isEmpty else {
            throw CubeLUTError.emptyFile
        }
        var copy = text
        return try copy.withUTF8 { utf8Buffer in
            try parseUTF8Bytes(utf8Buffer, fallbackTitle: fallbackTitle)
        }
    }

    private static func parseUTF8Bytes(_ bytes: UnsafeBufferPointer<UInt8>,
                                       fallbackTitle: String?) throws -> ParsedCubeLUT {
        let count = bytes.count
        guard count > 0, let base = bytes.baseAddress else {
            throw CubeLUTError.emptyFile
        }

        var cursor = 0
        if count >= 3 && base[0] == 0xEF && base[1] == 0xBB && base[2] == 0xBF {
            cursor = 3
        }

        var title = normalizeTitle(fallbackTitle)
        var detectedKind: CubeLUTKind?
        var lutSize: Int?
        var domainMin = SIMD3<Float>(0, 0, 0)
        var domainMax = SIMD3<Float>(1, 1, 1)
        var values: [SIMD3<Float>] = []
        var lineNumber = 0

        while cursor < count {
            lineNumber += 1
            let lineStart = cursor
            while cursor < count {
                let byte = base[cursor]
                if byte == 0x0A || byte == 0x0D {
                    break
                }
                cursor += 1
            }
            let lineEnd = cursor
            if cursor < count {
                if base[cursor] == 0x0D && cursor + 1 < count && base[cursor + 1] == 0x0A {
                    cursor += 2
                } else {
                    cursor += 1
                }
            }

            var contentEnd = lineStart
            while contentEnd < lineEnd && base[contentEnd] != 0x23 {
                contentEnd += 1
            }

            var contentStart = lineStart
            while contentStart < contentEnd && base[contentStart] <= 0x20 {
                contentStart += 1
            }
            while contentEnd > contentStart && base[contentEnd - 1] <= 0x20 {
                contentEnd -= 1
            }
            guard contentStart < contentEnd else { continue }

            let firstByte = base[contentStart]
            let looksNumeric = (firstByte >= 0x30 && firstByte <= 0x39)
                || firstByte == 0x2E
                || firstByte == 0x2D
                || firstByte == 0x2B

            if looksNumeric {
                guard let rgb = parseThreeFloatsASCII(base: base, start: contentStart, end: contentEnd) else {
                    throw CubeLUTError.malformedRow(lineNumber)
                }
                values.append(rgb)
                continue
            }

            let slice = UnsafeBufferPointer(start: base + contentStart, count: contentEnd - contentStart)
            let lineString = String(bytes: slice, encoding: .utf8)
                ?? String(bytes: slice, encoding: .isoLatin1)
                ?? String(bytes: slice, encoding: .macOSRoman)
            guard let lineString else {
                throw CubeLUTError.fileUnreadable
            }

            let trimmed = lineString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let tokens = trimmed.split(whereSeparator: \.isWhitespace)
            guard let firstToken = tokens.first else { continue }
            let keyword = firstToken.uppercased()

            switch keyword {
            case "TITLE":
                let remainder = trimmed.dropFirst(firstToken.count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsedTitle = normalizeTitle(remainder) {
                    title = parsedTitle
                }

            case "LUT_3D_SIZE":
                guard detectedKind == nil || detectedKind == .lut3D else {
                    throw CubeLUTError.invalidHeader("Both LUT_3D_SIZE and LUT_1D_SIZE specified.")
                }
                guard tokens.count == 2, let parsedSize = Int(tokens[1]) else {
                    throw CubeLUTError.invalidHeader("Expected integer size after LUT_3D_SIZE.")
                }
                guard (2...256).contains(parsedSize) else {
                    throw CubeLUTError.unsupportedSize(parsedSize)
                }
                detectedKind = .lut3D
                lutSize = parsedSize
                values.reserveCapacity(parsedSize * parsedSize * parsedSize)

            case "LUT_1D_SIZE":
                guard detectedKind == nil || detectedKind == .lut1D else {
                    throw CubeLUTError.invalidHeader("Both LUT_3D_SIZE and LUT_1D_SIZE specified.")
                }
                guard tokens.count == 2, let parsedSize = Int(tokens[1]) else {
                    throw CubeLUTError.invalidHeader("Expected integer size after LUT_1D_SIZE.")
                }
                guard (2...65_536).contains(parsedSize) else {
                    throw CubeLUTError.unsupportedSize(parsedSize)
                }
                detectedKind = .lut1D
                lutSize = parsedSize
                values.reserveCapacity(parsedSize)

            case "DOMAIN_MIN":
                guard tokens.count == 4, let vec = parseFloat3(tokens[1], tokens[2], tokens[3]) else {
                    throw CubeLUTError.invalidDomain
                }
                domainMin = vec

            case "DOMAIN_MAX":
                guard tokens.count == 4, let vec = parseFloat3(tokens[1], tokens[2], tokens[3]) else {
                    throw CubeLUTError.invalidDomain
                }
                domainMax = vec

            case "LUT_1D_INPUT_RANGE", "LUT_3D_INPUT_RANGE":
                guard tokens.count == 3,
                      let lo = Float(tokens[1]),
                      let hi = Float(tokens[2]),
                      lo.isFinite,
                      hi.isFinite else {
                    throw CubeLUTError.invalidDomain
                }
                domainMin = SIMD3<Float>(repeating: lo)
                domainMax = SIMD3<Float>(repeating: hi)

            default:
                throw CubeLUTError.malformedRow(lineNumber)
            }
        }

        guard let kind = detectedKind, let size = lutSize else {
            if values.isEmpty {
                throw CubeLUTError.emptyFile
            }
            throw CubeLUTError.invalidHeader("Missing LUT_3D_SIZE or LUT_1D_SIZE.")
        }

        guard domainMax.x > domainMin.x,
              domainMax.y > domainMin.y,
              domainMax.z > domainMin.z else {
            throw CubeLUTError.invalidDomain
        }

        let expectedCount = kind == .lut3D ? (size * size * size) : size
        guard values.count == expectedCount else {
            throw CubeLUTError.rowCountMismatch(expected: expectedCount, actual: values.count)
        }

        return ParsedCubeLUT(
            title: title,
            kind: kind,
            size: size,
            domainMin: domainMin,
            domainMax: domainMax,
            values: values
        )
    }

    @inline(__always)
    private static func parseThreeFloatsASCII(base: UnsafePointer<UInt8>,
                                              start: Int,
                                              end: Int) -> SIMD3<Float>? {
        var idx = start
        guard let x = parseASCIIFloat(base: base, index: &idx, end: end) else { return nil }
        while idx < end && base[idx] <= 0x20 { idx += 1 }
        guard let y = parseASCIIFloat(base: base, index: &idx, end: end) else { return nil }
        while idx < end && base[idx] <= 0x20 { idx += 1 }
        guard let z = parseASCIIFloat(base: base, index: &idx, end: end) else { return nil }
        while idx < end && base[idx] <= 0x20 { idx += 1 }
        guard idx == end else { return nil }
        return SIMD3<Float>(x, y, z)
    }

    @inline(__always)
    private static func parseASCIIFloat(base: UnsafePointer<UInt8>,
                                        index: inout Int,
                                        end: Int) -> Float? {
        let tokenStart = index
        guard tokenStart < end else { return nil }

        var negative = false
        let signByte = base[index]
        if signByte == 0x2D {
            negative = true
            index += 1
        } else if signByte == 0x2B {
            index += 1
        }

        var mantissa: UInt64 = 0
        var sigDigits = 0
        var fracExponent = 0
        var hasDigits = false

        while index < end {
            let ch = base[index]
            if ch >= 0x30 && ch <= 0x39 {
                hasDigits = true
                if sigDigits < 15 {
                    if mantissa != 0 || ch != 0x30 {
                        sigDigits += 1
                    }
                    mantissa = mantissa &* 10 &+ UInt64(ch - 0x30)
                } else {
                    fracExponent += 1
                }
                index += 1
            } else {
                break
            }
        }

        if index < end && base[index] == 0x2E {
            index += 1
            while index < end {
                let ch = base[index]
                if ch >= 0x30 && ch <= 0x39 {
                    hasDigits = true
                    if sigDigits < 15 {
                        if mantissa != 0 || ch != 0x30 {
                            sigDigits += 1
                        }
                        mantissa = mantissa &* 10 &+ UInt64(ch - 0x30)
                        fracExponent -= 1
                    }
                    index += 1
                } else {
                    break
                }
            }
        }

        guard hasDigits else { return nil }

        var explicitExp = 0
        if index < end && (base[index] == 0x65 || base[index] == 0x45) {
            index += 1
            var expNegative = false
            if index < end {
                if base[index] == 0x2D {
                    expNegative = true
                    index += 1
                } else if base[index] == 0x2B {
                    index += 1
                }
            }
            var hasExpDigits = false
            while index < end {
                let ch = base[index]
                if ch >= 0x30 && ch <= 0x39 {
                    hasExpDigits = true
                    if explicitExp < 10_000 {
                        explicitExp = explicitExp * 10 + Int(ch - 0x30)
                    }
                    index += 1
                } else {
                    break
                }
            }
            guard hasExpDigits else { return nil }
            if expNegative { explicitExp = -explicitExp }
        }

        if index < end && base[index] > 0x20 {
            return nil
        }

        if mantissa == 0 {
            return negative ? -0.0 : 0.0
        }

        let totalExp = explicitExp + fracExponent
        if sigDigits <= 15 && totalExp >= -15 && totalExp <= 15 {
            var result = Double(mantissa)
            if totalExp > 0 {
                result *= pow10Table[totalExp]
            } else if totalExp < 0 {
                result /= pow10Table[-totalExp]
            }
            let floatVal = Float(negative ? -result : result)
            return floatVal.isFinite ? floatVal : nil
        }

        let slice = UnsafeBufferPointer(start: base + tokenStart, count: index - tokenStart)
        guard let str = String(bytes: slice, encoding: .utf8),
              let floatVal = Float(str),
              floatVal.isFinite else {
            return nil
        }
        return floatVal
    }

    private static func parseFloat3(_ a: Substring, _ b: Substring, _ c: Substring) -> SIMD3<Float>? {
        guard let x = Float(a),
              let y = Float(b),
              let z = Float(c),
              x.isFinite,
              y.isFinite,
              z.isFinite else {
            return nil
        }
        return SIMD3<Float>(x, y, z)
    }

    private static func normalizeTitle(_ raw: String?) -> String? {
        guard var trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum CubeLUTBuilder {
    static let maxCoreImageDimension = 64

    static func prepare(_ parsed: ParsedCubeLUT, maxDimension: Int = maxCoreImageDimension) throws -> PreparedColorCube {
        let cappedMax = min(max(maxDimension, 2), maxCoreImageDimension)
        guard parsed.domainMax.x > parsed.domainMin.x,
              parsed.domainMax.y > parsed.domainMin.y,
              parsed.domainMax.z > parsed.domainMin.z else {
            throw CubeLUTError.invalidDomain
        }

        switch parsed.kind {
        case .lut3D:
            let expected = parsed.size * parsed.size * parsed.size
            guard parsed.values.count == expected else {
                throw CubeLUTError.rowCountMismatch(expected: expected, actual: parsed.values.count)
            }
            let targetDim = min(parsed.size, cappedMax)
            if targetDim == parsed.size && !parsed.hasCustomDomain {
                return packCubeData(dimension: targetDim, values: parsed.values)
            }
            return resample3D(parsed: parsed, targetDimension: targetDim)

        case .lut1D:
            guard parsed.values.count == parsed.size else {
                throw CubeLUTError.rowCountMismatch(expected: parsed.size, actual: parsed.values.count)
            }
            let targetDim = min(33, cappedMax)
            return buildCubeFrom1D(parsed: parsed, targetDimension: targetDim)
        }
    }

    static func applyCube(
        _ cube: PreparedColorCube,
        intensity: Double,
        to image: CIImage,
        colorSpace: CGColorSpace
    ) -> CIImage {
        let clampedIntensity = min(max(intensity, 0), 1)
        guard clampedIntensity >= 0.001 else { return image }

        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(cube.dimension)
        (filter as CIFilter).setValue(cube.nsData, forKey: "inputCubeData")
        filter.colorSpace = colorSpace

        guard let graded = filter.outputImage?.cropped(to: image.extent) else {
            return image
        }

        if clampedIntensity >= 0.999 {
            return graded
        }

        let blend = CIFilter.dissolveTransition()
        blend.inputImage = image
        blend.targetImage = graded
        blend.time = Float(clampedIntensity)
        return (blend.outputImage ?? graded).cropped(to: image.extent)
    }

    private static func packCubeData(dimension: Int, values: [SIMD3<Float>]) -> PreparedColorCube {
        var data = Data(count: values.count * 4 * MemoryLayout<Float>.stride)
        data.withUnsafeMutableBytes { rawBuffer in
            let outPtr = rawBuffer.bindMemory(to: Float.self).baseAddress!
            values.withUnsafeBufferPointer { srcBuf in
                let srcPtr = srcBuf.baseAddress!
                for index in 0..<values.count {
                    let entry = srcPtr[index]
                    let offset = index * 4
                    outPtr[offset] = clamp01(entry.x)
                    outPtr[offset + 1] = clamp01(entry.y)
                    outPtr[offset + 2] = clamp01(entry.z)
                    outPtr[offset + 3] = 1.0
                }
            }
        }
        return PreparedColorCube(dimension: dimension, data: data)
    }

    private static func resample3D(parsed: ParsedCubeLUT, targetDimension: Int) -> PreparedColorCube {
        let srcSize = parsed.size
        let srcPlane = srcSize * srcSize
        let srcValues = parsed.values
        let domainMin = parsed.domainMin
        let domainSpan = parsed.domainMax - parsed.domainMin
        let maxIndex = Float(srcSize - 1)
        let denom = Float(targetDimension - 1)

        struct GridSample {
            let i0: Int
            let i1: Int
            let frac: Float
        }

        func makeAxisTable(minVal: Float, span: Float) -> [GridSample] {
            var table: [GridSample] = []
            table.reserveCapacity(targetDimension)
            for idx in 0..<targetDimension {
                let coord = Float(idx) / denom
                let norm = clamp01((coord - minVal) / span) * maxIndex
                let i0 = Int(floor(norm))
                let i1 = min(i0 + 1, srcSize - 1)
                table.append(GridSample(i0: i0, i1: i1, frac: norm - Float(i0)))
            }
            return table
        }

        let rTable = makeAxisTable(minVal: domainMin.x, span: domainSpan.x)
        let gTable = makeAxisTable(minVal: domainMin.y, span: domainSpan.y)
        let bTable = makeAxisTable(minVal: domainMin.z, span: domainSpan.z)

        let totalEntries = targetDimension * targetDimension * targetDimension
        var data = Data(count: totalEntries * 4 * MemoryLayout<Float>.stride)

        data.withUnsafeMutableBytes { rawBuffer in
            let outPtr = rawBuffer.bindMemory(to: Float.self).baseAddress!
            srcValues.withUnsafeBufferPointer { srcBuf in
                let src = srcBuf.baseAddress!
                var outIndex = 0

                for bSample in bTable {
                    let z0Offset = bSample.i0 * srcPlane
                    let z1Offset = bSample.i1 * srcPlane
                    let fz = bSample.frac

                    for gSample in gTable {
                        let y0z0 = gSample.i0 * srcSize + z0Offset
                        let y1z0 = gSample.i1 * srcSize + z0Offset
                        let y0z1 = gSample.i0 * srcSize + z1Offset
                        let y1z1 = gSample.i1 * srcSize + z1Offset
                        let fy = gSample.frac

                        for rSample in rTable {
                            let x0 = rSample.i0
                            let x1 = rSample.i1
                            let fx = rSample.frac

                            let c000 = src[x0 + y0z0]
                            let c100 = src[x1 + y0z0]
                            let c010 = src[x0 + y1z0]
                            let c110 = src[x1 + y1z0]
                            let c001 = src[x0 + y0z1]
                            let c101 = src[x1 + y0z1]
                            let c011 = src[x0 + y1z1]
                            let c111 = src[x1 + y1z1]

                            let c00 = c000 + (c100 - c000) * fx
                            let c10 = c010 + (c110 - c010) * fx
                            let c01 = c001 + (c101 - c001) * fx
                            let c11 = c011 + (c111 - c011) * fx

                            let c0 = c00 + (c10 - c00) * fy
                            let c1 = c01 + (c11 - c01) * fy
                            let finalColor = c0 + (c1 - c0) * fz

                            outPtr[outIndex] = clamp01(finalColor.x)
                            outPtr[outIndex + 1] = clamp01(finalColor.y)
                            outPtr[outIndex + 2] = clamp01(finalColor.z)
                            outPtr[outIndex + 3] = 1.0
                            outIndex += 4
                        }
                    }
                }
            }
        }

        return PreparedColorCube(dimension: targetDimension, data: data)
    }

    private static func buildCubeFrom1D(parsed: ParsedCubeLUT, targetDimension: Int) -> PreparedColorCube {
        let srcSize = parsed.size
        let srcValues = parsed.values
        let domainMin = parsed.domainMin
        let domainSpan = parsed.domainMax - parsed.domainMin
        let maxIndex = Float(srcSize - 1)
        let denom = Float(targetDimension - 1)

        @inline(__always)
        func sampleChannel(_ value: Float, channel: Int) -> Float {
            let norm = clamp01((value - domainMin[channel]) / domainSpan[channel]) * maxIndex
            let i0 = Int(floor(norm))
            let i1 = min(i0 + 1, srcSize - 1)
            let t = norm - Float(i0)
            let v0 = srcValues[i0][channel]
            let v1 = srcValues[i1][channel]
            return clamp01(v0 + (v1 - v0) * t)
        }

        let rTable = (0..<targetDimension).map { sampleChannel(Float($0) / denom, channel: 0) }
        let gTable = (0..<targetDimension).map { sampleChannel(Float($0) / denom, channel: 1) }
        let bTable = (0..<targetDimension).map { sampleChannel(Float($0) / denom, channel: 2) }

        let totalEntries = targetDimension * targetDimension * targetDimension
        var data = Data(count: totalEntries * 4 * MemoryLayout<Float>.stride)
        data.withUnsafeMutableBytes { rawBuffer in
            let outPtr = rawBuffer.bindMemory(to: Float.self).baseAddress!
            var outIndex = 0
            for bVal in bTable {
                for gVal in gTable {
                    for rVal in rTable {
                        outPtr[outIndex] = rVal
                        outPtr[outIndex + 1] = gVal
                        outPtr[outIndex + 2] = bVal
                        outPtr[outIndex + 3] = 1.0
                        outIndex += 4
                    }
                }
            }
        }

        return PreparedColorCube(dimension: targetDimension, data: data)
    }

    @inline(__always)
    private static func clamp01(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

enum BuiltInCubeLUTs {
    struct Definition: Sendable {
        let id: String
        let name: String
        let packName: String
        let summary: String
    }

    private enum PresetKind {
        case classicFilm
        case fujiCrisp
        case matteCinema
        case motorsportPunch
        case goldenHour
        case highContrastBW

        init?(id: String) {
            switch id {
            case "builtin.classic-film": self = .classicFilm
            case "builtin.fuji-crisp": self = .fujiCrisp
            case "builtin.matte-cinema": self = .matteCinema
            case "builtin.motorsport-punch": self = .motorsportPunch
            case "builtin.golden-hour": self = .goldenHour
            case "builtin.high-contrast-bw": self = .highContrastBW
            default: return nil
            }
        }
    }

    static let cubeDimension = 17

    static let definitions: [Definition] = [
        Definition(
            id: "builtin.classic-film",
            name: "Classic Film",
            packName: "Built-In",
            summary: "Gentle S-curve, clean blacks, warm Kodak-inspired highlights"
        ),
        Definition(
            id: "builtin.fuji-crisp",
            name: "Fuji Crisp",
            packName: "Built-In",
            summary: "Crisp daylight contrast with rich foliage greens and deep skies"
        ),
        Definition(
            id: "builtin.matte-cinema",
            name: "Matte Cinema",
            packName: "Built-In",
            summary: "Lifted filmic toe, cool shadows, and smooth highlight roll-off"
        ),
        Definition(
            id: "builtin.motorsport-punch",
            name: "Motorsport Punch",
            packName: "Built-In",
            summary: "Punchy contrast & vibrant livery color without tinting neutral tarmac"
        ),
        Definition(
            id: "builtin.golden-hour",
            name: "Golden Hour Glow",
            packName: "Built-In",
            summary: "Warm amber sunlight glow with soft highlight compression"
        ),
        Definition(
            id: "builtin.high-contrast-bw",
            name: "High-Contrast B&W",
            packName: "Built-In",
            summary: "Panchromatic monochrome with deep blacks and crisp midtone snap"
        ),
    ]

    static func definition(for id: String) -> Definition? {
        definitions.first { $0.id == id }
    }

    static func makeCube(id: String) -> PreparedColorCube? {
        guard let def = definition(for: id),
              let kind = PresetKind(id: def.id) else {
            return nil
        }
        let dim = cubeDimension
        let denom = Float(dim - 1)
        var data = Data(count: dim * dim * dim * 4 * MemoryLayout<Float>.stride)

        data.withUnsafeMutableBytes { rawBuffer in
            let outPtr = rawBuffer.bindMemory(to: Float.self).baseAddress!
            var outIndex = 0
            for bIdx in 0..<dim {
                let b = Float(bIdx) / denom
                for gIdx in 0..<dim {
                    let g = Float(gIdx) / denom
                    for rIdx in 0..<dim {
                        let r = Float(rIdx) / denom
                        let out = transform(SIMD3<Float>(r, g, b), kind: kind)
                        outPtr[outIndex] = min(max(out.x, 0), 1)
                        outPtr[outIndex + 1] = min(max(out.y, 0), 1)
                        outPtr[outIndex + 2] = min(max(out.z, 0), 1)
                        outPtr[outIndex + 3] = 1.0
                        outIndex += 4
                    }
                }
            }
        }

        return PreparedColorCube(dimension: dim, data: data)
    }

    @inline(__always)
    private static func transform(_ rgb: SIMD3<Float>, kind: PresetKind) -> SIMD3<Float> {
        let luma = 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z

        @inline(__always)
        func sCurve(_ x: Float, strength: Float) -> Float {
            let s = x * x * (3 - 2 * x)
            return x + (s - x) * strength
        }

        @inline(__always)
        func adjustSaturation(_ v: SIMD3<Float>, factor: Float) -> SIMD3<Float> {
            let lum = 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z
            return SIMD3<Float>(repeating: lum) + (v - SIMD3<Float>(repeating: lum)) * factor
        }

        switch kind {
        case .classicFilm:
            var out = SIMD3<Float>(
                sCurve(rgb.x, strength: 0.26),
                sCurve(rgb.y, strength: 0.26),
                sCurve(rgb.z, strength: 0.26)
            )
            // Subtle teal shadow bias + warm highlight shoulder
            let shadowWeight = max(0, 1 - luma * 2.2)
            let highlightWeight = max(0, (luma - 0.35) / 0.65)
            out += SIMD3<Float>(-0.015, 0.008, 0.022) * shadowWeight
            out += SIMD3<Float>(0.032, 0.014, -0.028) * highlightWeight
            out = adjustSaturation(out, factor: 1.08)
            return out * 0.96 + SIMD3<Float>(repeating: 0.018)

        case .fujiCrisp:
            var out = SIMD3<Float>(
                sCurve(rgb.x, strength: 0.34),
                sCurve(rgb.y, strength: 0.34),
                sCurve(rgb.z, strength: 0.34)
            )
            // Crisp cyan/emerald mids + cool highlights
            let midWeight = 4 * luma * (1 - luma)
            out += SIMD3<Float>(-0.018, 0.020, 0.014) * midWeight
            out = adjustSaturation(out, factor: 1.10)
            return out

        case .matteCinema:
            var out = SIMD3<Float>(
                sCurve(rgb.x, strength: 0.22),
                sCurve(rgb.y, strength: 0.22),
                sCurve(rgb.z, strength: 0.22)
            )
            let s = max(0, 1 - luma)
            let shadowWeight = s * s
            let highlightWeight = pow(max(0, luma), 1.6)
            out += SIMD3<Float>(-0.022, 0.012, 0.035) * shadowWeight
            out += SIMD3<Float>(0.030, 0.012, -0.024) * highlightWeight
            out = adjustSaturation(out, factor: 0.90)
            // Lifted matte black point + soft highlight ceiling
            return out * 0.90 + SIMD3<Float>(repeating: 0.052)

        case .motorsportPunch:
            var out = SIMD3<Float>(
                sCurve(rgb.x, strength: 0.42),
                sCurve(rgb.y, strength: 0.42),
                sCurve(rgb.z, strength: 0.42)
            )
            let maxC = max(rgb.x, max(rgb.y, rgb.z))
            let minC = min(rgb.x, min(rgb.y, rgb.z))
            let chroma = maxC - minC
            // Vibrance boost strong on saturated livery colors, gentler on neutral tarmac
            let vibrance = 1.04 + 0.18 * min(1, chroma * 1.4)
            out = adjustSaturation(out, factor: vibrance)
            return out

        case .goldenHour:
            var out = SIMD3<Float>(
                sCurve(rgb.x, strength: 0.18),
                sCurve(rgb.y, strength: 0.18),
                sCurve(rgb.z, strength: 0.18)
            )
            let glowWeight = 0.35 + 0.65 * luma
            out += SIMD3<Float>(0.055, 0.024, -0.052) * glowWeight
            out = adjustSaturation(out, factor: 1.09)
            return out * 0.95 + SIMD3<Float>(0.020, 0.014, 0.006)

        case .highContrastBW:
            // Red-filter-weighted panchromatic luminance for dramatic skies and crisp contrast
            let panchromatic = min(max(0.34 * rgb.x + 0.54 * rgb.y + 0.12 * rgb.z, 0), 1)
            let contrasted = sCurve(panchromatic, strength: 0.52)
            let clipped = min(max((contrasted - 0.02) / 0.96, 0), 1)
            return SIMD3<Float>(repeating: clipped)
        }
    }
}
