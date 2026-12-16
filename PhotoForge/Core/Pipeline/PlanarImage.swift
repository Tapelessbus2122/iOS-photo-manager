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
    }

    func adviseSequentialRead() {
        _ = Darwin.madvise(UnsafeMutableRawPointer(pointer), byteCount, MADV_SEQUENTIAL)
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

    func adviseSequentialRead() {
        values.adviseSequentialRead()
        weights.adviseSequentialRead()
    }

    func add(tile: UnsafePointer<Float>, weights tileWeights: UnsafePointer<Float>,
             originX: Int, originY: Int, validWidth: Int, validHeight: Int, tileSize: Int) {
        guard validWidth > 0, validHeight > 0 else { return }
        let plane = planeSize
        let valuesPointer = values.pointer
        let weightsPointer = weights.pointer
        let length = vDSP_Length(validWidth)
        let tilePlane = tileSize * tileSize

        for channel in 0..<3 {
            let channelDestBase = channel * plane
            let channelSrcBase = channel * tilePlane
            for row in 0..<validHeight {
                let destination = channelDestBase + (originY + row) * width + originX
                let source = channelSrcBase + row * tileSize
                let weightOffset = row * tileSize
                vDSP_vma(
                    tile + source, 1,
                    tileWeights + weightOffset, 1,
                    valuesPointer + destination, 1,
                    valuesPointer + destination, 1,
                    length
                )
            }
        }
        for row in 0..<validHeight {
            let destination = (originY + row) * width + originX
            let weightOffset = row * tileSize
            vDSP_vadd(
                weightsPointer + destination, 1,
                tileWeights + weightOffset, 1,
                weightsPointer + destination, 1,
                length
            )
        }
    }

    /// Normalised, clipped 16-bit row in interleaved RGB.
    func readRow(_ y: Int, into buffer: UnsafeMutablePointer<UInt16>) {
        var invWeights = [Float](repeating: 0, count: width)
        var channelScratch = [Float](repeating: 0, count: width)
        readRow(y, into: buffer, invWeights: &invWeights, channelScratch: &channelScratch)
    }

    func readRow(_ y: Int,
                 into buffer: UnsafeMutablePointer<UInt16>,
                 invWeights: inout [Float],
                 channelScratch: inout [Float]) {
        guard width > 0 else { return }
        if invWeights.count < width {
            invWeights = [Float](repeating: 0, count: width)
        }
        if channelScratch.count < width {
            channelScratch = [Float](repeating: 0, count: width)
        }

        let plane = planeSize
        let rowOffset = y * width
        let weightRow = weights.pointer + rowOffset
        let valuesPointer = values.pointer
        let count = vDSP_Length(width)

        for x in 0..<width {
            let weight = weightRow[x]
            invWeights[x] = weight > 1e-6 ? 1.0 / weight : 0.0
        }

        var zero: Float = 0
        var one: Float = 1
        var scale: Float = 65_535.0
        var half: Float = 0.5

        invWeights.withUnsafeBufferPointer { invPtr in
            channelScratch.withUnsafeMutableBufferPointer { scratchBuf in
                let invBase = invPtr.baseAddress!
                let scratchPtr = scratchBuf.baseAddress!
                for channel in 0..<3 {
                    let channelRow = valuesPointer + channel * plane + rowOffset
                    vDSP_vmul(channelRow, 1, invBase, 1, scratchPtr, 1, count)
                    var sum: Float = 0
                    vDSP_sve(scratchPtr, 1, &sum, count)
                    if !sum.isFinite {
                        for x in 0..<width where !scratchPtr[x].isFinite {
                            scratchPtr[x] = 0
                        }
                    }
                    vDSP_vclip(scratchPtr, 1, &zero, &one, scratchPtr, 1, count)
                    vDSP_vsmsa(scratchPtr, 1, &scale, &half, scratchPtr, 1, count)
                    vDSP_vfixu16(scratchPtr, 1, buffer + channel, 3, count)
                }
            }
        }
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
