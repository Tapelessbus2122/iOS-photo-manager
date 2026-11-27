import Accelerate
import CoreImage
import CoreML
import Foundation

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

struct DenoiseConfiguration {
    var model: DenoiseModel = .treeNetLight
    var tileSize: Int = 256
    var overlap: Int = 64
    var computeUnits: MLComputeUnits = .cpuAndNeuralEngine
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
             isCancelled: @escaping () -> Bool) throws -> PlanarImage {
        guard width > 1, height > 1 else { throw DenoiseError.emptyImage }

        let context = RawDecoder.makeContext()
        let tile = configuration.tileSize
        let overlap = min(configuration.overlap, tile / 2)
        let step = tile - overlap
        let cols = max(1, Int(ceil(Double(width) / Double(step))))
        let rows = max(1, Int(ceil(Double(height) / Double(step))))
        let total = cols * rows

        let output = try PlanarImage(width: width, height: height)
        let window = Self.raisedCosine(size: tile)
        let clampImage = image.clampedToExtent()

        let input = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 3), NSNumber(value: tile), NSNumber(value: tile)], dataType: .float16)
        let conditioning = try MLMultiArray(shape: [NSNumber(value: 1), NSNumber(value: 1)], dataType: .float16)
        conditioning[0] = NSNumber(value: Double(Float16(min(max(iso, 0), 65_535) / 6_400)))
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
                if isCancelled() { throw DenoiseError.cancelled }
                let left = columnIndex * step
                let rect = CGRect(x: left, y: ciY, width: tile, height: tile)
                let patch = clampImage.cropped(to: rect)

                rgba.withUnsafeMutableBytes { raw in
                    context.render(patch,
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

                // Predict; if the Neural Engine / GPU returns garbage (NaN, Inf or
                // values far from the input, which shows up as a coloured grid),
                // redo the tile in full precision on the CPU, and as a last
                // resort keep the original pixels.
                var usable = try predict(model, input: input, conditioning: conditioning,
                                         tile: tile, inputPointer: inputPointer, into: &tilePlane)
                if !usable {
                    if cpuModel == nil {
                        cpuModel = try? Self.loadModel(configuration.model, computeUnits: .cpuOnly)
                    }
                    if let cpuModel {
                        usable = try predict(cpuModel, input: input, conditioning: conditioning,
                                             tile: tile, inputPointer: inputPointer, into: &tilePlane)
                    }
                }
                if !usable {
                    for index in 0..<(3 * tile * tile) {
                        tilePlane[index] = Float(inputPointer[index])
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
