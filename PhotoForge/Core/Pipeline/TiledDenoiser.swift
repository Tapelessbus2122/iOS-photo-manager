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
        let alpha = Float(min(max(strength, 0), 1))
        let invAlpha = 1 - alpha
        var output = [Float](repeating: 0, count: count)
        for index in 0..<count {
            output[index] = alpha * denoised[index] + invAlpha * original[index]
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

        var gpuContext: CIContext?
        var cpuContext: CIContext?
        let tile = configuration.tileSize
        let overlap = min(configuration.overlap, tile / 2)
        let step = tile - overlap
        let cols = max(1, Int(ceil(Double(width) / Double(step))))
        let rows = max(1, Int(ceil(Double(height) / Double(step))))
        let total = cols * rows

        let output = try PlanarImage(width: width, height: height)
        let window = Self.raisedCosine(size: tile)
        let clampImage = image.clampedToExtent()

        let effectiveISO = configuration.settings.effectiveISO(exifISO: iso)
        let strength = Float(configuration.settings.clampedStrength)
        let invStrength = 1 - strength

        let input = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 3), NSNumber(value: tile), NSNumber(value: tile)], dataType: .float16)
        let conditioning = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 1)], dataType: .float16)
        conditioning[0] = NSNumber(value: Double(Float16(effectiveISO / 6_400)))
        let inputPointer = input.dataPointer.bindMemory(to: Float16.self, capacity: 3 * tile * tile)

        var rgba = [UInt16](repeating: 0, count: tile * tile * 4)
        var tilePlane = [Float](repeating: 0, count: 3 * tile * tile)
        var tileWeight = [Float](repeating: 0, count: tile * tile)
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

                let left = columnIndex * step
                let rect = CGRect(x: left, y: ciY, width: tile, height: tile)
                let patch = clampImage.cropped(to: rect)

                let requestedUnits = computeUnitsProvider?() ?? configuration.computeUnits
                let useSoftwareCI = (softwareRendererProvider?() ?? false) || requestedUnits == .cpuOnly
                let activeContext: CIContext
                if useSoftwareCI {
                    if cpuContext == nil {
                        cpuContext = RawDecoder.makeContext(softwareRenderer: true)
                    }
                    activeContext = cpuContext!
                } else {
                    if gpuContext == nil {
                        gpuContext = RawDecoder.makeContext(softwareRenderer: false)
                    }
                    activeContext = gpuContext!
                }

                rgba.withUnsafeMutableBytes { raw in
                    activeContext.render(patch,
                                         toBitmap: raw.baseAddress!,
                                         rowBytes: tile * 8,
                                         bounds: rect,
                                         format: .RGBAh,
                                         colorSpace: RawDecoder.linearSpace)
                }

                rgba.withUnsafeBufferPointer { source in
                    for index in 0..<(tile * tile) {
                        let base = index * 4
                        inputPointer[index] = Self.sanitise(Float16(bitPattern: source[base]))
                        inputPointer[tile * tile + index] = Self.sanitise(Float16(bitPattern: source[base + 1]))
                        inputPointer[2 * tile * tile + index] = Self.sanitise(Float16(bitPattern: source[base + 2]))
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
                        usable = (try? predict(cpuModel, input: input, conditioning: conditioning,
                                               tile: tile, inputPointer: inputPointer, into: &tilePlane)) ?? false
                    }
                } else {
                    usable = (try? predict(model, input: input, conditioning: conditioning,
                                           tile: tile, inputPointer: inputPointer, into: &tilePlane)) ?? false
                    if !usable {
                        if cpuModel == nil {
                            cpuModel = try? ModelCache.shared.model(for: configuration.model, computeUnits: .cpuOnly)
                        }
                        if let cpuModel {
                            usable = (try? predict(cpuModel, input: input, conditioning: conditioning,
                                                   tile: tile, inputPointer: inputPointer, into: &tilePlane)) ?? false
                        }
                    }
                }
                if !usable {
                    for index in 0..<(3 * tile * tile) {
                        tilePlane[index] = Float(inputPointer[index])
                    }
                } else if strength < 0.999 {
                    for index in 0..<(3 * tile * tile) {
                        tilePlane[index] = strength * tilePlane[index] + invStrength * Float(inputPointer[index])
                    }
                }

                let validWidth = min(tile, width - left)
                let validHeight = min(tile, height - top)
                guard validWidth > 0, validHeight > 0 else { continue }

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

                completed += 1
                progress(Double(completed) / Double(total))
            }
        }
        return output
    }

    /// Runs a single tile near `normalizedCenter` (in display coordinates) for fast
    /// interactive previewing of model, strength, and ISO conditioning.
    func previewTile(image: CIImage,
                     width: Int,
                     height: Int,
                     iso: Double,
                     exifOrientation: UInt32 = 1,
                     normalizedCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)) throws -> DenoiseTilePreviewResult {
        guard width > 1, height > 1 else { throw DenoiseError.emptyImage }

        let context = RawDecoder.makeContext()
        let tile = configuration.tileSize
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

        var rgba = [UInt16](repeating: 0, count: tile * tile * 4)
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
        let inputPointer = input.dataPointer.bindMemory(to: Float16.self, capacity: 3 * tile * tile)

        var originalPlane = [Float](repeating: 0, count: 3 * tile * tile)
        rgba.withUnsafeBufferPointer { source in
            for index in 0..<(tile * tile) {
                let base = index * 4
                let r = Self.sanitise(Float16(bitPattern: source[base]))
                let g = Self.sanitise(Float16(bitPattern: source[base + 1]))
                let b = Self.sanitise(Float16(bitPattern: source[base + 2]))
                inputPointer[index] = r
                inputPointer[tile * tile + index] = g
                inputPointer[2 * tile * tile + index] = b
                originalPlane[index] = Float(r)
                originalPlane[tile * tile + index] = Float(g)
                originalPlane[2 * tile * tile + index] = Float(b)
            }
        }

        var denoisedPlane = [Float](repeating: 0, count: 3 * tile * tile)
        var usable = try predict(model, input: input, conditioning: conditioning,
                                 tile: tile, inputPointer: inputPointer, into: &denoisedPlane)
        if !usable {
            if cpuModel == nil {
                cpuModel = try? ModelCache.shared.model(for: configuration.model, computeUnits: .cpuOnly)
            }
            if let cpuModel {
                usable = try predict(cpuModel, input: input, conditioning: conditioning,
                                     tile: tile, inputPointer: inputPointer, into: &denoisedPlane)
            }
        }
        if !usable {
            denoisedPlane = originalPlane
        } else if configuration.settings.clampedStrength < 0.999 {
            denoisedPlane = DenoiseSettings.blend(
                original: originalPlane,
                denoised: denoisedPlane,
                strength: configuration.settings.clampedStrength
            )
        }

        let uiOrientation = Self.uiImageOrientation(from: exifOrientation)
        guard let originalImage = Self.renderLinearTileToUIImage(plane: originalPlane, tile: tile, orientation: uiOrientation),
              let denoisedImage = Self.renderLinearTileToUIImage(plane: denoisedPlane, tile: tile, orientation: uiOrientation) else {
            throw DenoiseError.modelFailed("Could not render tile preview.")
        }

        return DenoiseTilePreviewResult(
            original: originalImage,
            denoised: denoisedImage,
            exifISO: iso,
            effectiveISO: effectiveISO
        )
    }

    private static func renderLinearTileToUIImage(plane: [Float],
                                                  tile: Int,
                                                  orientation: UIImage.Orientation) -> UIImage? {
        let count = tile * tile
        guard plane.count >= 3 * count else { return nil }
        var floatRGBA = [Float](repeating: 1, count: count * 4)
        for row in 0..<tile {
            // CIImage(bitmapData:) expects bottom-up rows; flip row index.
            let dstRow = tile - 1 - row
            for col in 0..<tile {
                let srcIndex = row * tile + col
                let dstBase = (dstRow * tile + col) * 4
                floatRGBA[dstBase] = plane[srcIndex]
                floatRGBA[dstBase + 1] = plane[count + srcIndex]
                floatRGBA[dstBase + 2] = plane[2 * count + srcIndex]
                floatRGBA[dstBase + 3] = 1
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
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let displayContext = CIContext(options: [.workingColorSpace: RawDecoder.linearSpace, .outputColorSpace: srgb])
        guard let cgImage = displayContext.createCGImage(ciImage, from: ciImage.extent, format: .RGBA8, colorSpace: srgb) else {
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
                         input: MLMultiArray,
                         conditioning: MLMultiArray,
                         tile: Int,
                         inputPointer: UnsafeMutablePointer<Float16>,
                         into plane: inout [Float]) throws -> Bool {
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "input": MLFeatureValue(multiArray: input),
            "cond": MLFeatureValue(multiArray: conditioning),
        ])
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

        var totalDifference: Double = 0
        var samples = 0
        for channel in 0..<3 {
            for row in 0..<tile {
                for column in 0..<tile {
                    let offset = channel * channelStride + row * rowStride + column * columnStride
                    let value: Float
                    switch array.dataType {
                    case .float16: value = Float(array.dataPointer.bindMemory(to: Float16.self, capacity: offset + 1)[offset])
                    case .float32: value = array.dataPointer.bindMemory(to: Float.self, capacity: offset + 1)[offset]
                    default: value = Float(truncating: array[offset])
                    }
                    guard value.isFinite, value > -0.5, value < 1.5 else { return false }
                    plane[channel * tile * tile + row * tile + column] = value
                    if (row + column) % 7 == 0 {
                        let reference = Float(inputPointer[channel * tile * tile + row * tile + column])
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
