import Accelerate
import Darwin
import Foundation

/// A file backed float buffer. Large photo planes are memory mapped so a 24 MP
/// or 48 MP export does not have to sit entirely in resident memory.
final class MappedFloatBuffer {
    let count: Int
    let pointer: UnsafeMutablePointer<Float>
    private let byteCount: Int

    init(count: Int) throws {
        self.count = count
        self.byteCount = max(count * MemoryLayout<Float>.stride, 4096)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-\(UUID().uuidString).mmap")
        let path = url.path

        let fd = path.withCString { cPath in
            Darwin.open(cPath, O_RDWR | O_CREAT | O_EXCL, 0o600)
        }
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        // Unlink immediately so crashes or Jetsam never orphan multi-hundred-MB mmap files.
        _ = path.withCString { Darwin.unlink($0) }
        defer { Darwin.close(fd) }

        _ = Darwin.fcntl(fd, F_NOCACHE, 1)
        guard Darwin.ftruncate(fd, off_t(byteCount)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard let raw = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
              raw != MAP_FAILED else {
            throw POSIXError(.ENOMEM)
        }
        pointer = raw.bindMemory(to: Float.self, capacity: count)
    }

    func adviseSequentialRead() {
        _ = Darwin.madvise(UnsafeMutableRawPointer(pointer), byteCount, MADV_SEQUENTIAL)
    }

    deinit {
        munmap(UnsafeMutableRawPointer(pointer), byteCount)
    }
}

/// Three planar float channels plus weights, used to stitch overlapping
/// tiles with a raised cosine window. Uses separable 1D weights (<50 KB)
/// for regular grids and lazily falls back to a 2D weight plane only for
/// arbitrary non-separable callers.
final class PlanarImage {
    let width: Int
    let height: Int
    private let values: MappedFloatBuffer
    private var legacyWeights: MappedFloatBuffer?
    private var weightX: [Float] = []
    private var weightY: [Float] = []
    private var usingSeparableWeights = false

    var planeSize: Int { width * height }

    init(width: Int, height: Int) throws {
        self.width = width
        self.height = height
        self.values = try MappedFloatBuffer(count: width * height * 3)
    }

    /// Configures separable 1D raised-cosine weights for a full Cartesian tile grid,
    /// avoiding a full-resolution 2D weight mmap allocation (~192 MB on 48 MP).
    func setSeparableGridWeights(window: [Float], step: Int, rows: Int, cols: Int) {
        let tile = window.count
        var wx = [Float](repeating: 0, count: width)
        var wy = [Float](repeating: 0, count: height)
        for colIndex in 0..<cols {
            let left = colIndex * step
            let validW = min(tile, width - left)
            if validW > 0 {
                for localX in 0..<validW {
                    wx[left + localX] += window[localX]
                }
            }
        }
        for rowIndex in 0..<rows {
            let top = rowIndex * step
            let validH = min(tile, height - top)
            if validH > 0 {
                for localY in 0..<validH {
                    wy[top + localY] += window[localY]
                }
            }
        }
        weightX = wx
        weightY = wy
        usingSeparableWeights = true
        legacyWeights = nil
    }

    func adviseSequentialRead() {
        values.adviseSequentialRead()
        legacyWeights?.adviseSequentialRead()
    }

    func add(tile: UnsafePointer<Float>, weights tileWeights: UnsafePointer<Float>,
             originX: Int, originY: Int, validWidth: Int, validHeight: Int, tileSize: Int) {
        guard validWidth > 0, validHeight > 0 else { return }
        let plane = planeSize
        let valuesPointer = values.pointer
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

        if !usingSeparableWeights {
            if legacyWeights == nil {
                legacyWeights = try? MappedFloatBuffer(count: width * height)
            }
            if let weightsPointer = legacyWeights?.pointer {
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
        let valuesPointer = values.pointer
        let count = vDSP_Length(width)

        if usingSeparableWeights {
            var rowWeight = y < weightY.count ? weightY[y] : 0
            if rowWeight > 1e-6 {
                weightX.withUnsafeBufferPointer { wxPtr in
                    invWeights.withUnsafeMutableBufferPointer { invBuf in
                        vDSP_vsmul(wxPtr.baseAddress!, 1, &rowWeight, invBuf.baseAddress!, 1, count)
                        let invBase = invBuf.baseAddress!
                        for x in 0..<width {
                            let w = invBase[x]
                            invBase[x] = w > 1e-6 ? 1.0 / w : 0.0
                        }
                    }
                }
            } else {
                var zeroFill: Float = 0
                vDSP_vfill(&zeroFill, &invWeights, 1, count)
            }
        } else if let weightsPointer = legacyWeights?.pointer {
            let weightRow = weightsPointer + rowOffset
            invWeights.withUnsafeMutableBufferPointer { invBuf in
                let invBase = invBuf.baseAddress!
                for x in 0..<width {
                    let weight = weightRow[x]
                    invBase[x] = weight > 1e-6 ? 1.0 / weight : 0.0
                }
            }
        } else {
            var zeroFill: Float = 0
            vDSP_vfill(&zeroFill, &invWeights, 1, count)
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
