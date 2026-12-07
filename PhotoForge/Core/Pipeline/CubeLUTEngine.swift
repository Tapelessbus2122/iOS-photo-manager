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

struct PreparedColorCube: Sendable {
    let dimension: Int
    let data: Data
}

enum CubeLUTParser {
    static func parse(data: Data, fallbackTitle: String? = nil) throws -> ParsedCubeLUT {
        guard !data.isEmpty else {
            throw CubeLUTError.emptyFile
        }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? String(data: data, encoding: .macOSRoman)
        guard let text else {
            throw CubeLUTError.fileUnreadable
        }
        return try parse(text: text, fallbackTitle: fallbackTitle)
    }

    static func parse(text: String, fallbackTitle: String? = nil) throws -> ParsedCubeLUT {
        var cleanedText = text
        if cleanedText.hasPrefix("\u{FEFF}") {
            cleanedText.removeFirst()
        }

        var title = normalizeTitle(fallbackTitle)
        var detectedKind: CubeLUTKind?
        var lutSize: Int?
        var domainMin = SIMD3<Float>(0, 0, 0)
        var domainMax = SIMD3<Float>(1, 1, 1)
        var values: [SIMD3<Float>] = []

        let lines = cleanedText.components(separatedBy: .newlines)
        for (zeroBasedIndex, rawLine) in lines.enumerated() {
            let lineNumber = zeroBasedIndex + 1
            let noComment: Substring
            if let hashIndex = rawLine.firstIndex(of: "#") {
                noComment = rawLine[..<hashIndex]
            } else {
                noComment = rawLine[...]
            }

            let trimmed = noComment.trimmingCharacters(in: .whitespacesAndNewlines)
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
                guard tokens.count == 3, let rgb = parseFloat3(tokens[0], tokens[1], tokens[2]) else {
                    throw CubeLUTError.malformedRow(lineNumber)
                }
                values.append(rgb)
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
        filter.cubeData = cube.data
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
        var floatBuffer = [Float](repeating: 0, count: values.count * 4)
        for (index, entry) in values.enumerated() {
            let offset = index * 4
            floatBuffer[offset] = clamp01(entry.x)
            floatBuffer[offset + 1] = clamp01(entry.y)
            floatBuffer[offset + 2] = clamp01(entry.z)
            floatBuffer[offset + 3] = 1.0
        }
        let data = floatBuffer.withUnsafeBufferPointer { Data(buffer: $0) }
        return PreparedColorCube(dimension: dimension, data: data)
    }

    private static func resample3D(parsed: ParsedCubeLUT, targetDimension: Int) -> PreparedColorCube {
        let srcSize = parsed.size
        let srcValues = parsed.values
        let domainMin = parsed.domainMin
        let domainSpan = parsed.domainMax - parsed.domainMin
        let maxIndex = Float(srcSize - 1)
        let denom = Float(targetDimension - 1)

        var floatBuffer = [Float](repeating: 0, count: targetDimension * targetDimension * targetDimension * 4)
        var outIndex = 0

        @inline(__always)
        func sampleSrc(_ r: Int, _ g: Int, _ b: Int) -> SIMD3<Float> {
            srcValues[r + g * srcSize + b * srcSize * srcSize]
        }

        for bIdx in 0..<targetDimension {
            let bCoord = Float(bIdx) / denom
            let nb = clamp01((bCoord - domainMin.z) / domainSpan.z) * maxIndex
            let z0 = Int(floor(nb))
            let z1 = min(z0 + 1, srcSize - 1)
            let fz = nb - Float(z0)

            for gIdx in 0..<targetDimension {
                let gCoord = Float(gIdx) / denom
                let ng = clamp01((gCoord - domainMin.y) / domainSpan.y) * maxIndex
                let y0 = Int(floor(ng))
                let y1 = min(y0 + 1, srcSize - 1)
                let fy = ng - Float(y0)

                for rIdx in 0..<targetDimension {
                    let rCoord = Float(rIdx) / denom
                    let nr = clamp01((rCoord - domainMin.x) / domainSpan.x) * maxIndex
                    let x0 = Int(floor(nr))
                    let x1 = min(x0 + 1, srcSize - 1)
                    let fx = nr - Float(x0)

                    let c000 = sampleSrc(x0, y0, z0)
                    let c100 = sampleSrc(x1, y0, z0)
                    let c010 = sampleSrc(x0, y1, z0)
                    let c110 = sampleSrc(x1, y1, z0)
                    let c001 = sampleSrc(x0, y0, z1)
                    let c101 = sampleSrc(x1, y0, z1)
                    let c011 = sampleSrc(x0, y1, z1)
                    let c111 = sampleSrc(x1, y1, z1)

                    let c00 = c000 + (c100 - c000) * fx
                    let c10 = c010 + (c110 - c010) * fx
                    let c01 = c001 + (c101 - c001) * fx
                    let c11 = c011 + (c111 - c011) * fx

                    let c0 = c00 + (c10 - c00) * fy
                    let c1 = c01 + (c11 - c01) * fy
                    let finalColor = c0 + (c1 - c0) * fz

                    floatBuffer[outIndex] = clamp01(finalColor.x)
                    floatBuffer[outIndex + 1] = clamp01(finalColor.y)
                    floatBuffer[outIndex + 2] = clamp01(finalColor.z)
                    floatBuffer[outIndex + 3] = 1.0
                    outIndex += 4
                }
            }
        }

        let data = floatBuffer.withUnsafeBufferPointer { Data(buffer: $0) }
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

        var floatBuffer = [Float](repeating: 0, count: targetDimension * targetDimension * targetDimension * 4)
        var outIndex = 0
        for bIdx in 0..<targetDimension {
            let bVal = bTable[bIdx]
            for gIdx in 0..<targetDimension {
                let gVal = gTable[gIdx]
                for rIdx in 0..<targetDimension {
                    floatBuffer[outIndex] = rTable[rIdx]
                    floatBuffer[outIndex + 1] = gVal
                    floatBuffer[outIndex + 2] = bVal
                    floatBuffer[outIndex + 3] = 1.0
                    outIndex += 4
                }
            }
        }

        let data = floatBuffer.withUnsafeBufferPointer { Data(buffer: $0) }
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
        guard let def = definition(for: id) else { return nil }
        let dim = cubeDimension
        let denom = Float(dim - 1)
        var floatBuffer = [Float](repeating: 0, count: dim * dim * dim * 4)
        var outIndex = 0

        for bIdx in 0..<dim {
            let b = Float(bIdx) / denom
            for gIdx in 0..<dim {
                let g = Float(gIdx) / denom
                for rIdx in 0..<dim {
                    let r = Float(rIdx) / denom
                    let out = transform(SIMD3<Float>(r, g, b), id: def.id)
                    floatBuffer[outIndex] = min(max(out.x, 0), 1)
                    floatBuffer[outIndex + 1] = min(max(out.y, 0), 1)
                    floatBuffer[outIndex + 2] = min(max(out.z, 0), 1)
                    floatBuffer[outIndex + 3] = 1.0
                    outIndex += 4
                }
            }
        }

        let data = floatBuffer.withUnsafeBufferPointer { Data(buffer: $0) }
        return PreparedColorCube(dimension: dim, data: data)
    }

    private static func transform(_ rgb: SIMD3<Float>, id: String) -> SIMD3<Float> {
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

        switch id {
        case "builtin.classic-film":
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

        case "builtin.fuji-crisp":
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

        case "builtin.matte-cinema":
            var out = SIMD3<Float>(
                sCurve(rgb.x, strength: 0.22),
                sCurve(rgb.y, strength: 0.22),
                sCurve(rgb.z, strength: 0.22)
            )
            let shadowWeight = pow(max(0, 1 - luma), 2.0)
            let highlightWeight = pow(max(0, luma), 1.6)
            out += SIMD3<Float>(-0.022, 0.012, 0.035) * shadowWeight
            out += SIMD3<Float>(0.030, 0.012, -0.024) * highlightWeight
            out = adjustSaturation(out, factor: 0.90)
            // Lifted matte black point + soft highlight ceiling
            return out * 0.90 + SIMD3<Float>(repeating: 0.052)

        case "builtin.motorsport-punch":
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

        case "builtin.golden-hour":
            var out = SIMD3<Float>(
                sCurve(rgb.x, strength: 0.18),
                sCurve(rgb.y, strength: 0.18),
                sCurve(rgb.z, strength: 0.18)
            )
            let glowWeight = 0.35 + 0.65 * luma
            out += SIMD3<Float>(0.055, 0.024, -0.052) * glowWeight
            out = adjustSaturation(out, factor: 1.09)
            return out * 0.95 + SIMD3<Float>(0.020, 0.014, 0.006)

        case "builtin.high-contrast-bw":
            // Red-filter-weighted panchromatic luminance for dramatic skies and crisp contrast
            let panchromatic = min(max(0.34 * rgb.x + 0.54 * rgb.y + 0.12 * rgb.z, 0), 1)
            let contrasted = sCurve(panchromatic, strength: 0.52)
            let clipped = min(max((contrasted - 0.02) / 0.96, 0), 1)
            return SIMD3<Float>(repeating: clipped)

        default:
            return rgb
        }
    }
}
