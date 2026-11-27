import Accelerate
import Darwin
import Foundation

/// A file backed float buffer. Large photo planes are memory mapped so a 24 MP
/// or 48 MP export does not have to sit entirely in resident memory.
final class MappedFloatBuffer {
    let count: Int
    let pointer: UnsafeMutablePointer<Float>
    private let byteCount: Int
    private let url: URL

    init(count: Int) throws {
        self.count = count
        self.byteCount = max(count * MemoryLayout<Float>.stride, 4096)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-\(UUID().uuidString).mmap")
        self.url = url
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw POSIXError(.EIO)
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(byteCount))
        try handle.close()

        let fd = open(url.path, O_RDWR)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        guard let raw = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
              raw != MAP_FAILED else {
            close(fd)
            throw POSIXError(.ENOMEM)
        }
        close(fd)
        pointer = raw.bindMemory(to: Float.self, capacity: count)
        memset(pointer, 0, byteCount)
    }

    deinit {
        munmap(UnsafeMutableRawPointer(pointer), byteCount)
        try? FileManager.default.removeItem(at: url)
    }
}

/// Three planar float channels plus a weight plane, used to stitch overlapping
/// tiles with a raised cosine window.
final class PlanarImage {
    let width: Int
    let height: Int
    private let values: MappedFloatBuffer
    private let weights: MappedFloatBuffer

    var planeSize: Int { width * height }

    init(width: Int, height: Int) throws {
        self.width = width
        self.height = height
        self.values = try MappedFloatBuffer(count: width * height * 3)
        self.weights = try MappedFloatBuffer(count: width * height)
    }

    func add(tile: UnsafePointer<Float>, weights tileWeights: UnsafePointer<Float>,
             originX: Int, originY: Int, validWidth: Int, validHeight: Int, tileSize: Int) {
        let plane = planeSize
        for channel in 0..<3 {
            for row in 0..<validHeight {
                let destination = channel * plane + (originY + row) * width + originX
                let source = channel * tileSize * tileSize + row * tileSize
                vDSP_vsma(tile + source, 1,
                          tileWeights + row * tileSize, 1,
                          values.pointer + destination, 1,
                          values.pointer + destination, 1,
                          vDSP_Length(validWidth))
            }
        }
        for row in 0..<validHeight {
            let destination = (originY + row) * width + originX
            vDSP_vadd(weights.pointer + destination, 1,
                      tileWeights + row * tileSize, 1,
                      weights.pointer + destination, 1,
                      vDSP_Length(validWidth))
        }
    }

    /// Normalised, clipped 16-bit row in interleaved RGB.
    func readRow(_ y: Int, into buffer: UnsafeMutablePointer<UInt16>) {
        let plane = planeSize
        let weightRow = weights.pointer + y * width
        let red = values.pointer + y * width
        let green = values.pointer + plane + y * width
        let blue = values.pointer + 2 * plane + y * width

        for x in 0..<width {
            let weight = weightRow[x]
            let scale: Float = weight > 1e-6 ? 1 / weight : 0
            buffer[x * 3 + 0] = quantise(red[x] * scale)
            buffer[x * 3 + 1] = quantise(green[x] * scale)
            buffer[x * 3 + 2] = quantise(blue[x] * scale)
        }
    }

    private func quantise(_ value: Float) -> UInt16 {
        let clipped = min(max(value, 0), 1)
        return UInt16((clipped * 65_535).rounded())
    }

    /// Average luminance, used to keep the preview honest.
    func meanLuminance() -> Float {
        let plane = planeSize
        var sum: Float = 0
        let stride = max(1, plane / 20_000)
        var index = 0
        while index < plane {
            sum += values.pointer[index] + values.pointer[plane + index] + values.pointer[2 * plane + index]
            index += stride
        }
        return sum / (3 * Float((plane + stride - 1) / stride))
    }
}
