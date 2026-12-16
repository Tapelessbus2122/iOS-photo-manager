import Accelerate
import CoreImage
import CoreML
import Foundation
import UIKit

enum DenoiseError: LocalizedError {
    case modelMissing(String)
    case modelFailed(String)
    case cancelled
    case emptyImage

    var errorDescription: String? {
        switch self {
        case .modelMissing(let name): return "The \(name) model is not bundled with this build."
        case .modelFailed(let message): return "Could not load the model: \(message)"
        case .cancelled: return "Cancelled."
        case .emptyImage: return "The image has no pixels."
        }
    }
}

struct DenoiseSettings: Codable, Equatable, Hashable, Sendable {
    var strength: Double = 1.0
    var isoOverride: Double? = nil

    var clampedStrength: Double {
        min(max(strength, 0), 1)
    }

    var isDefault: Bool {
        clampedStrength >= 0.999 && isoOverride == nil
    }

    func effectiveISO(exifISO: Double) -> Double {
        min(max(isoOverride ?? exifISO, 50), 65_535)
    }

    static func blend(original: [Float], denoised: [Float], strength: Double) -> [Float] {
        let count = min(original.count, denoised.count)
        guard count > 0 else { return [] }
        let alpha = Float(min(max(strength, 0), 1))
        if alpha <= 0 {
            return Array(original.prefix(count))
        }
        if alpha >= 1 {
            return Array(denoised.prefix(count))
        }
        var alphaVar = alpha
        var invAlphaVar = 1 - alpha
        var output = [Float](repeating: 0, count: count)
        denoised.withUnsafeBufferPointer { denoisedPtr in
            original.withUnsafeBufferPointer { originalPtr in
                output.withUnsafeMutableBufferPointer { outPtr in
                    vDSP_vsmsma(
                        denoisedPtr.baseAddress!, 1, &alphaVar,
                        originalPtr.baseAddress!, 1, &invAlphaVar,
                        outPtr.baseAddress!, 1,
                        vDSP_Length(count)
                    )
                }
            }
        }
        return output
    }
}

struct DenoiseTilePreviewResult: Sendable {
    let original: UIImage
    let denoised: UIImage
    let exifISO: Double
    let effectiveISO: Double
}

struct DenoiseTilePreviewPlanes: Sendable {
    let tile: Int
    let originalPlane: [Float]
    let rawDenoisedPlane: [Float]
    let exifOrientation: UInt32
    let exifISO: Double
    let effectiveISO: Double
    let originalImage: UIImage
}

struct DenoiseConfiguration {
    var model: DenoiseModel = .treeNetLight
    var tileSize: Int = 256
    var overlap: Int = 64
    var computeUnits: MLComputeUnits = .cpuAndNeuralEngine
    var settings: DenoiseSettings = DenoiseSettings()
}

/// Runs a RawForge TreeNet model over an image using 256 px tiles with a
/// 64 px overlap, the same geometry the reference implementation uses.
final class TiledDenoiser {
    private let configuration: DenoiseConfiguration
    private let model: MLModel
    private var cpuModel: MLModel?

    init(configuration: DenoiseConfiguration) throws {
        self.configuration = configuration
        self.model = try Self.loadModel(configuration.model, computeUnits: configuration.computeUnits)
    }

    init(configuration: DenoiseConfiguration, model: MLModel) {
        self.configuration = configuration
        self.model = model
    }

    static func loadModel(_ denoiseModel: DenoiseModel, computeUnits: MLComputeUnits) throws -> MLModel {
        let bundle = Bundle.main
        let fallback = bundle.bundleURL.appendingPathComponent("\(denoiseModel.resourceName).mlmodelc")
        guard let url = bundle.url(forResource: denoiseModel.resourceName, withExtension: "mlmodelc")
            ?? (FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil) else {
            throw DenoiseError.modelMissing(denoiseModel.resourceName)
        }
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits
        do {
            return try MLModel(contentsOf: url, configuration: config)
        } catch {
            throw DenoiseError.modelFailed(error.localizedDescription)
        }
    }

    /// Denoises `image` (a linear Rec.2020 CIImage) into a planar float image.
    func run(image: CIImage,
             width: Int,
             height: Int,
             iso: Double,
             progress: @escaping (Double) -> Void,
             isCancelled: @escaping () -> Bool,
             computeUnitsProvider: (() -> MLComputeUnits)? = nil,
             softwareRendererProvider: (() -> Bool)? = nil,
             pauseGate: (() -> Bool)? = nil) throws -> PlanarImage {
        guard width > 1, height > 1 else { throw DenoiseError.emptyImage }

        let gpuContext = RawDecoder.sharedGPUContext
        let cpuContext = RawDecoder.sharedCPUContext
        let tile = configuration.tileSize
        let overlap = min(configuration.overlap, tile / 2)
        let step = tile - overlap
        let cols = max(1, Int(ceil(Double(width) / Double(step))))
        let rows = max(1, Int(ceil(Double(height) / Double(step))))
        let total = cols * rows
        let tilePixels = tile * tile
        let planeFloatCount = 3 * tilePixels

        let output = try PlanarImage(width: width, height: height)
        let window = Self.raisedCosine(size: tile)
        let clampImage = image.clampedToExtent()

        let effectiveISO = configuration.settings.effectiveISO(exifISO: iso)
        var strength = Float(configuration.settings.clampedStrength)
        var invStrength = 1 - strength

        let input = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 3), NSNumber(value: tile), NSNumber(value: tile)], dataType: .float16)
        let conditioning = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 1)], dataType: .float16)
        conditioning[0] = NSNumber(value: Double(Float16(effectiveISO / 6_400)))
        let inputPointer = input.dataPointer.bindMemory(to: Float16.self, capacity: planeFloatCount)
        let featureProvider = try MLDictionaryFeatureProvider(dictionary: [
            "input": MLFeatureValue(multiArray: input),
            "cond": MLFeatureValue(multiArray: conditioning),
        ])

        var rgba = [UInt16](repeating: 0, count: tilePixels * 4)
        var tilePlane = [Float](repeating: 0, count: planeFloatCount)
        var inputFloatScratch = [Float](repeating: 0, count: planeFloatCount)
        var blendScratch = [Float](repeating: 0, count: planeFloatCount)
        var tileWeight = [Float](repeating: 0, count: tilePixels)
        for row in 0..<tile {
            for column in 0..<tile {
                tileWeight[row * tile + column] = window[row] * window[column]
            }
        }

        var completed = 0
        for rowIndex in 0..<rows {
            if isCancelled() { throw DenoiseError.cancelled }
            let top = rowIndex * step
            let ciY = height - top - tile
            for columnIndex in 0..<cols {
                while pauseGate?() == true {
                    if isCancelled() { throw DenoiseError.cancelled }
                    Thread.sleep(forTimeInterval: 0.25)
                }
                if isCancelled() { throw DenoiseError.cancelled }

                try autoreleasepool {
                    let left = columnIndex * step
                    let rect = CGRect(x: left, y: ciY, width: tile, height: tile)
                    let patch = clampImage.cropped(to: rect)

                    let requestedUnits = computeUnitsProvider?() ?? configuration.computeUnits
                    let useSoftwareCI = (softwareRendererProvider?() ?? false) || requestedUnits == .cpuOnly
                    let activeContext = useSoftwareCI ? cpuContext : gpuContext

                    rgba.withUnsafeMutableBytes { raw in
                        activeContext.render(patch,
                                             toBitmap: raw.baseAddress!,
                                             rowBytes: tile * 8,
                                             bounds: rect,
                                             format: .RGBAh,
                                             colorSpace: RawDecoder.linearSpace)
                    }

                    rgba.withUnsafeBufferPointer { source in
                        let srcPtr = source.baseAddress!
                        let gPlane = inputPointer + tilePixels
                        let bPlane = inputPointer + 2 * tilePixels
                        for index in 0..<tilePixels {
                            let base = index * 4
                            inputPointer[index] = Self.sanitise(Float16(bitPattern: srcPtr[base]))
                            gPlane[index] = Self.sanitise(Float16(bitPattern: srcPtr[base + 1]))
                            bPlane[index] = Self.sanitise(Float16(bitPattern: srcPtr[base + 2]))
                        }
                    }

                    // Predict; when backgrounded or if Neural Engine / GPU returns garbage
                    // or is revoked mid-transition, fall back cleanly to CPU-only Core ML.
                    var usable = false
                    if requestedUnits == .cpuOnly {
                        if cpuModel == nil {
                            cpuModel = try? ModelCache.shared.model(for: configuration.model, computeUnits: .cpuOnly)
                        }
                        if let cpuModel {
                            usable = (try? predict(cpuModel, provider: featureProvider,
                                                   tile: tile, inputPointer: inputPointer, into: &tilePlane)) ?? false
                        }
                    } else {
                        usable = (try? predict(model, provider: featureProvider,
                                               tile: tile, inputPointer: inputPointer, into: &tilePlane)) ?? false
                        if !usable {
                            if cpuModel == nil {
                                cpuModel = try? ModelCache.shared.model(for: configuration.model, computeUnits: .cpuOnly)
                            }
                            if let cpuModel {
                                usable = (try? predict(cpuModel, provider: featureProvider,
                                                       tile: tile, inputPointer: inputPointer, into: &tilePlane)) ?? false
                            }
                        }
                    }

                    if !usable {
                        Self.convertFloat16ToFloat(source: inputPointer, destination: &tilePlane, count: planeFloatCount)
                    } else if strength < 0.999 {
                        Self.convertFloat16ToFloat(source: inputPointer, destination: &inputFloatScratch, count: planeFloatCount)
                        tilePlane.withUnsafeBufferPointer { denoisedPtr in
                            inputFloatScratch.withUnsafeBufferPointer { origPtr in
                                blendScratch.withUnsafeMutableBufferPointer { outPtr in
                                    vDSP_vsmsma(
                                        denoisedPtr.baseAddress!, 1, &strength,
                                        origPtr.baseAddress!, 1, &invStrength,
                                        outPtr.baseAddress!, 1,
                                        vDSP_Length(planeFloatCount)
                                    )
                                }
                            }
                        }
                        swap(&tilePlane, &blendScratch)
                    }

                    let validWidth = min(tile, width - left)
                    let validHeight = min(tile, height - top)
                    if validWidth > 0, validHeight > 0 {
                        tilePlane.withUnsafeBufferPointer { plane in
                            tileWeight.withUnsafeBufferPointer { weight in
                                output.add(tile: plane.baseAddress!,
                                           weights: weight.baseAddress!,
                                           originX: left,
                                           originY: top,
                                           validWidth: validWidth,
                                           validHeight: validHeight,
                                           tileSize: tile)
                            }
                        }
                    }
                }

                completed += 1
                progress(Double(completed) / Double(total))
            }
        }
        return output
    }

    func previewTilePlanes(image: CIImage,
                           width: Int,
                           height: Int,
                           iso: Double,
                           exifOrientation: UInt32 = 1,
                           normalizedCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)) throws -> DenoiseTilePreviewPlanes {
        guard width > 1, height > 1 else { throw DenoiseError.emptyImage }

        let context = RawDecoder.sharedGPUContext
        let tile = configuration.tileSize
        let tilePixels = tile * tile
        let planeFloatCount = 3 * tilePixels
        let sensorCenter = Self.sensorNormalizedPoint(fromDisplay: normalizedCenter, exifOrientation: exifOrientation)
        let centerX = Int((sensorCenter.x * Double(width)).rounded())
        let centerY = Int((sensorCenter.y * Double(height)).rounded())
        let maxLeft = max(0, width - tile)
        let maxTop = max(0, height - tile)
        let left = min(max(0, centerX - tile / 2), maxLeft)
        let top = min(max(0, centerY - tile / 2), maxTop)
        let ciY = height - top - tile

        let rect = CGRect(x: left, y: ciY, width: tile, height: tile)
        let patch = image.clampedToExtent().cropped(to: rect)

        var rgba = [UInt16](repeating: 0, count: tilePixels * 4)
        rgba.withUnsafeMutableBytes { raw in
            context.render(patch,
                           toBitmap: raw.baseAddress!,
                           rowBytes: tile * 8,
                           bounds: rect,
                           format: .RGBAh,
                           colorSpace: RawDecoder.linearSpace)
        }

        let input = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 3), NSNumber(value: tile), NSNumber(value: tile)], dataType: .float16)
        let conditioning = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 1)], dataType: .float16)
        let effectiveISO = configuration.settings.effectiveISO(exifISO: iso)
        conditioning[0] = NSNumber(value: Double(Float16(effectiveISO / 6_400)))
        let inputPointer = input.dataPointer.bindMemory(to: Float16.self, capacity: planeFloatCount)
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "input": MLFeatureValue(multiArray: input),
            "cond": MLFeatureValue(multiArray: conditioning),
        ])

        rgba.withUnsafeBufferPointer { source in
            let srcPtr = source.baseAddress!
            let gPlane = inputPointer + tilePixels
            let bPlane = inputPointer + 2 * tilePixels
            for index in 0..<tilePixels {
                let base = index * 4
                inputPointer[index] = Self.sanitise(Float16(bitPattern: srcPtr[base]))
                gPlane[index] = Self.sanitise(Float16(bitPattern: srcPtr[base + 1]))
                bPlane[index] = Self.sanitise(Float16(bitPattern: srcPtr[base + 2]))
            }
        }

        var originalPlane = [Float](repeating: 0, count: planeFloatCount)
        Self.convertFloat16ToFloat(source: inputPointer, destination: &originalPlane, count: planeFloatCount)

        var denoisedPlane = [Float](repeating: 0, count: planeFloatCount)
        var usable = try predict(model, provider: provider,
                                 tile: tile, inputPointer: inputPointer, into: &denoisedPlane)
        if !usable {
            if cpuModel == nil {
                cpuModel = try? ModelCache.shared.model(for: configuration.model, computeUnits: .cpuOnly)
            }
            if let cpuModel {
                usable = try predict(cpuModel, provider: provider,
                                     tile: tile, inputPointer: inputPointer, into: &denoisedPlane)
            }
        }
        if !usable {
            denoisedPlane = originalPlane
        }

        let uiOrientation = Self.uiImageOrientation(from: exifOrientation)
        guard let originalImage = Self.renderLinearTileToUIImage(plane: originalPlane, tile: tile, orientation: uiOrientation) else {
            throw DenoiseError.modelFailed("Could not render tile preview.")
        }

        return DenoiseTilePreviewPlanes(
            tile: tile,
            originalPlane: originalPlane,
            rawDenoisedPlane: denoisedPlane,
            exifOrientation: exifOrientation,
            exifISO: iso,
            effectiveISO: effectiveISO,
            originalImage: originalImage
        )
    }

    static func renderBlendedPreview(planes: DenoiseTilePreviewPlanes,
                                     strength: Double) throws -> DenoiseTilePreviewResult {
        let clamped = min(max(strength, 0), 1)
        let blendedPlane: [Float]
        if clamped >= 0.999 {
            blendedPlane = planes.rawDenoisedPlane
        } else {
            blendedPlane = DenoiseSettings.blend(
                original: planes.originalPlane,
                denoised: planes.rawDenoisedPlane,
                strength: clamped
            )
        }
        let uiOrientation = uiImageOrientation(from: planes.exifOrientation)
        guard let denoisedImage = renderLinearTileToUIImage(plane: blendedPlane, tile: planes.tile, orientation: uiOrientation) else {
            throw DenoiseError.modelFailed("Could not render tile preview.")
        }
        return DenoiseTilePreviewResult(
            original: planes.originalImage,
            denoised: denoisedImage,
            exifISO: planes.exifISO,
            effectiveISO: planes.effectiveISO
        )
    }

    /// Runs a single tile near `normalizedCenter` (in display coordinates) for fast
    /// interactive previewing of model, strength, and ISO conditioning.
    func previewTile(image: CIImage,
                     width: Int,
                     height: Int,
                     iso: Double,
                     exifOrientation: UInt32 = 1,
                     normalizedCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)) throws -> DenoiseTilePreviewResult {
        let planes = try previewTilePlanes(
            image: image,
            width: width,
            height: height,
            iso: iso,
            exifOrientation: exifOrientation,
            normalizedCenter: normalizedCenter
        )
        return try Self.renderBlendedPreview(planes: planes, strength: configuration.settings.clampedStrength)
    }

    private static func convertFloat16ToFloat(source: UnsafePointer<Float16>,
                                              destination: inout [Float],
                                              count: Int) {
        destination.withUnsafeMutableBufferPointer { dstBuf in
            var srcBuffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(mutating: source),
                height: 1,
                width: vImagePixelCount(count),
                rowBytes: count * MemoryLayout<Float16>.stride
            )
            var dstBuffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(dstBuf.baseAddress!),
                height: 1,
                width: vImagePixelCount(count),
                rowBytes: count * MemoryLayout<Float>.stride
            )
            vImageConvert_Planar16FtoPlanarF(&srcBuffer, &dstBuffer, 0)
        }
    }

    private static func renderLinearTileToUIImage(plane: [Float],
                                                  tile: Int,
                                                  orientation: UIImage.Orientation) -> UIImage? {
        let count = tile * tile
        guard plane.count >= 3 * count else { return nil }
        var floatRGBA = [Float](repeating: 1, count: count * 4)
        plane.withUnsafeBufferPointer { srcBuf in
            floatRGBA.withUnsafeMutableBufferPointer { dstBuf in
                let src = srcBuf.baseAddress!
                let dst = dstBuf.baseAddress!
                for row in 0..<tile {
                    // CIImage(bitmapData:) expects bottom-up rows; flip row index.
                    let dstRowOffset = (tile - 1 - row) * tile * 4
                    let srcRowOffset = row * tile
                    for col in 0..<tile {
                        let srcIndex = srcRowOffset + col
                        let dstBase = dstRowOffset + col * 4
                        dst[dstBase] = src[srcIndex]
                        dst[dstBase + 1] = src[count + srcIndex]
                        dst[dstBase + 2] = src[2 * count + srcIndex]
                    }
                }
            }
        }
        let data = floatRGBA.withUnsafeBytes { Data($0) }
        let ciImage = CIImage(
            bitmapData: data,
            bytesPerRow: tile * 16,
            size: CGSize(width: tile, height: tile),
            format: .RGBAf,
            colorSpace: RawDecoder.linearSpace
        )
        guard let cgImage = RawDecoder.linearToSRGBDisplayContext.createCGImage(
            ciImage,
            from: ciImage.extent,
            format: .RGBA8,
            colorSpace: RawDecoder.srgbSpace
        ) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: orientation)
    }

    private static func sensorNormalizedPoint(fromDisplay point: CGPoint, exifOrientation: UInt32) -> CGPoint {
        let x = min(max(Double(point.x), 0), 1)
        let y = min(max(Double(point.y), 0), 1)
        switch exifOrientation {
        case 2: return CGPoint(x: 1 - x, y: y)
        case 3: return CGPoint(x: 1 - x, y: 1 - y)
        case 4: return CGPoint(x: x, y: 1 - y)
        case 5: return CGPoint(x: y, y: x)
        case 6: return CGPoint(x: y, y: 1 - x)
        case 7: return CGPoint(x: 1 - y, y: 1 - x)
        case 8: return CGPoint(x: 1 - y, y: x)
        default: return CGPoint(x: x, y: y)
        }
    }

    private static func uiImageOrientation(from exifOrientation: UInt32) -> UIImage.Orientation {
        switch exifOrientation {
        case 2: return .upMirrored
        case 3: return .down
        case 4: return .downMirrored
        case 5: return .leftMirrored
        case 6: return .right
        case 7: return .rightMirrored
        case 8: return .left
        default: return .up
        }
    }

    private static func sanitise(_ value: Float16) -> Float16 {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    /// Runs one tile. Returns false when the output is not trustworthy.
    private func predict(_ model: MLModel,
                         provider: MLFeatureProvider,
                         tile: Int,
                         inputPointer: UnsafeMutablePointer<Float16>,
                         into plane: inout [Float]) throws -> Bool {
        let result = try model.prediction(from: provider)
        guard let array = result.featureValue(for: "output")?.multiArrayValue else {
            throw DenoiseError.modelFailed("missing output tensor")
        }
        guard array.shape.count >= 3 else { return false }

        // Honour the output strides: accelerators may pad rows or planes.
        let rank = array.shape.count
        let strides = array.strides.map { $0.intValue }
        let channelStride = strides[rank - 3]
        let rowStride = strides[rank - 2]
        let columnStride = strides[rank - 1]
        let tilePixels = tile * tile
        let totalCount = 3 * tilePixels
        let dataType = array.dataType

        if columnStride == 1 && (dataType == .float16 || dataType == .float32) {
            let maxCapacity = max(1, 2 * channelStride + (tile - 1) * rowStride + tile)
            plane.withUnsafeMutableBufferPointer { dstBuf in
                let dstBase = dstBuf.baseAddress!
                if dataType == .float16 {
                    let f16Ptr = array.dataPointer.bindMemory(to: Float16.self, capacity: maxCapacity)
                    for channel in 0..<3 {
                        let channelSrc = f16Ptr + channel * channelStride
                        let channelDst = dstBase + channel * tilePixels
                        if rowStride == tile {
                            var srcV = vImage_Buffer(
                                data: UnsafeMutableRawPointer(mutating: channelSrc),
                                height: 1,
                                width: vImagePixelCount(tilePixels),
                                rowBytes: tilePixels * MemoryLayout<Float16>.stride
                            )
                            var dstV = vImage_Buffer(
                                data: UnsafeMutableRawPointer(channelDst),
                                height: 1,
                                width: vImagePixelCount(tilePixels),
                                rowBytes: tilePixels * MemoryLayout<Float>.stride
                            )
                            vImageConvert_Planar16FtoPlanarF(&srcV, &dstV, 0)
                        } else {
                            for row in 0..<tile {
                                var srcV = vImage_Buffer(
                                    data: UnsafeMutableRawPointer(mutating: channelSrc + row * rowStride),
                                    height: 1,
                                    width: vImagePixelCount(tile),
                                    rowBytes: tile * MemoryLayout<Float16>.stride
                                )
                                var dstV = vImage_Buffer(
                                    data: UnsafeMutableRawPointer(channelDst + row * tile),
                                    height: 1,
                                    width: vImagePixelCount(tile),
                                    rowBytes: tile * MemoryLayout<Float>.stride
                                )
                                vImageConvert_Planar16FtoPlanarF(&srcV, &dstV, 0)
                            }
                        }
                    }
                } else {
                    let f32Ptr = array.dataPointer.bindMemory(to: Float.self, capacity: maxCapacity)
                    for channel in 0..<3 {
                        let channelSrc = f32Ptr + channel * channelStride
                        let channelDst = dstBase + channel * tilePixels
                        if rowStride == tile {
                            memcpy(channelDst, channelSrc, tilePixels * MemoryLayout<Float>.stride)
                        } else {
                            for row in 0..<tile {
                                memcpy(channelDst + row * tile, channelSrc + row * rowStride, tile * MemoryLayout<Float>.stride)
                            }
                        }
                    }
                }
            }

            var sum: Float = 0
            var minVal: Float = 0
            var maxVal: Float = 0
            let length = vDSP_Length(totalCount)
            plane.withUnsafeBufferPointer { buf in
                let ptr = buf.baseAddress!
                vDSP_sve(ptr, 1, &sum, length)
                vDSP_minv(ptr, 1, &minVal, length)
                vDSP_maxv(ptr, 1, &maxVal, length)
            }
            guard sum.isFinite, minVal > -0.5, maxVal < 1.5 else {
                return false
            }

            var totalDifference: Double = 0
            var samples = 0
            plane.withUnsafeBufferPointer { buf in
                let ptr = buf.baseAddress!
                for channel in 0..<3 {
                    let channelBase = channel * tilePixels
                    for row in 0..<tile {
                        let rowBase = channelBase + row * tile
                        var column = (7 - (row % 7)) % 7
                        while column < tile {
                            let idx = rowBase + column
                            let difference = abs(ptr[idx] - Float(inputPointer[idx]))
                            totalDifference += Double(difference)
                            samples += 1
                            column += 7
                        }
                    }
                }
            }
            // Denoising changes pixels slightly; a large mean change means garbage.
            return samples == 0 || totalDifference / Double(samples) < 0.08
        }

        let maxCapacity = max(1, 2 * channelStride + (tile - 1) * rowStride + (tile - 1) * columnStride + 1)
        let f16Ptr = dataType == .float16 ? array.dataPointer.bindMemory(to: Float16.self, capacity: maxCapacity) : nil
        let f32Ptr = dataType == .float32 ? array.dataPointer.bindMemory(to: Float.self, capacity: maxCapacity) : nil

        var totalDifference: Double = 0
        var samples = 0
        for channel in 0..<3 {
            for row in 0..<tile {
                for column in 0..<tile {
                    let offset = channel * channelStride + row * rowStride + column * columnStride
                    let value: Float
                    if let f16Ptr {
                        value = Float(f16Ptr[offset])
                    } else if let f32Ptr {
                        value = f32Ptr[offset]
                    } else {
                        value = Float(truncating: array[offset])
                    }
                    guard value.isFinite, value > -0.5, value < 1.5 else { return false }
                    plane[channel * tilePixels + row * tile + column] = value
                    if (row + column) % 7 == 0 {
                        let reference = Float(inputPointer[channel * tilePixels + row * tile + column])
                        totalDifference += Double(abs(value - reference))
                        samples += 1
                    }
                }
            }
        }
        // Denoising changes pixels slightly; a large mean change means garbage.
        return samples == 0 || totalDifference / Double(samples) < 0.08
    }

    private static func raisedCosine(size: Int) -> [Float] {
        (0..<size).map { index in
            let t = (Float(index) + 0.5) / Float(size)
            return 0.5 - 0.5 * cos(2 * .pi * t)
        }
    }
}
