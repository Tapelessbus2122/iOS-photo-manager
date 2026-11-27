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
                        inputPointer[index] = Float16(bitPattern: source[base])
                        inputPointer[tile * tile + index] = Float16(bitPattern: source[base + 1])
                        inputPointer[2 * tile * tile + index] = Float16(bitPattern: source[base + 2])
                    }
                }

                let provider = try MLDictionaryFeatureProvider(dictionary: [
                    "input": MLFeatureValue(multiArray: input),
                    "cond": MLFeatureValue(multiArray: conditioning),
                ])
                let result = try model.prediction(from: provider)
                guard let outputArray = result.featureValue(for: "output")?.multiArrayValue else {
                    throw DenoiseError.modelFailed("missing output tensor")
                }
                let outputPointer = outputArray.dataPointer.bindMemory(to: Float16.self,
                                                                      capacity: 3 * tile * tile)
                for index in 0..<(3 * tile * tile) {
                    tilePlane[index] = Float(outputPointer[index])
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

    private static func raisedCosine(size: Int) -> [Float] {
        (0..<size).map { index in
            let t = (Float(index) + 0.5) / Float(size)
            return 0.5 - 0.5 * cos(2 * .pi * t)
        }
    }
}
