import Accelerate
import Combine
import CoreGraphics
import CoreImage
import CoreLocation
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import XCTest
@testable import PhotoForge

private final class PerfMockBackgroundTaskRunner: BackgroundTaskRunning, @unchecked Sendable {
    func runContinuedTask(
        jobID: UUID,
        title: String,
        subtitle: String,
        work: @escaping @Sendable (BackgroundTaskHandle) async -> Bool
    ) async -> (succeeded: Bool, expired: Bool) {
        let handle = BackgroundTaskHandle()
        let ok = await work(handle)
        return (ok, handle.isExpired)
    }
}

private actor ShootHealthCallCounter {
    private(set) var sleepCalls = 0
    private(set) var loaderCalls = 0

    func recordSleep() {
        sleepCalls += 1
    }

    func recordLoad() {
        loaderCalls += 1
    }
}

final class PerformanceOptimizationTests: XCTestCase {

    // MARK: - 1. PlanarImage sparse init, vectorized accumulation & quantized readRow

    func testPlanarImageSparseInitVectorizedAddAndQuantisedReadRow() throws {
        let image = try PlanarImage(width: 8, height: 4)

        // Row 0 should be zero-initialized (sparse APFS buffer) before any tile writes
        var row0 = [UInt16](repeating: 999, count: 8 * 3)
        row0.withUnsafeMutableBufferPointer { buf in
            image.readRow(0, into: buf.baseAddress!)
        }
        XCTAssertTrue(row0.allSatisfy { $0 == 0 }, "Fresh PlanarImage rows must start zeroed")

        let tileSize = 4
        let tilePlane = tileSize * tileSize
        var tile = [Float](repeating: 0, count: 3 * tilePlane)
        var weights = [Float](repeating: 0, count: tilePlane)

        func setPixel(x: Int, y: Int, rgb: (Float, Float, Float), weight: Float) {
            let idx = y * tileSize + x
            tile[0 * tilePlane + idx] = rgb.0
            tile[1 * tilePlane + idx] = rgb.1
            tile[2 * tilePlane + idx] = rgb.2
            weights[idx] = weight
        }

        // Row 0 of tile: exact boundaries, clamping, and NaN scrubbing
        setPixel(x: 0, y: 0, rgb: (0.0, 0.25, 0.5), weight: 1.0)
        setPixel(x: 1, y: 0, rgb: (1.0, -0.2, 1.5), weight: 2.0)
        setPixel(x: 2, y: 0, rgb: (.nan, 0.5, 0.25), weight: 1.0)
        setPixel(x: 3, y: 0, rgb: (0.8, 0.8, 0.8), weight: 0.0) // zero weight must remain 0

        // Row 1 of tile: first overlapping pass (weight 1.0)
        setPixel(x: 0, y: 1, rgb: (0.2, 0.4, 0.6), weight: 1.0)

        tile.withUnsafeBufferPointer { tilePtr in
            weights.withUnsafeBufferPointer { weightPtr in
                image.add(
                    tile: tilePtr.baseAddress!,
                    weights: weightPtr.baseAddress!,
                    originX: 0,
                    originY: 0,
                    validWidth: 4,
                    validHeight: 2,
                    tileSize: tileSize
                )
            }
        }

        // Second overlapping pass at (0, 1): weight 3.0 with (0.8, 0.4, 0.2) -> avg (0.65, 0.4, 0.3)
        var tile2 = [Float](repeating: 0, count: 3 * tilePlane)
        var weights2 = [Float](repeating: 0, count: tilePlane)
        tile2[0 * tilePlane + 0] = 0.8
        tile2[1 * tilePlane + 0] = 0.4
        tile2[2 * tilePlane + 0] = 0.2
        weights2[0] = 3.0

        tile2.withUnsafeBufferPointer { tilePtr in
            weights2.withUnsafeBufferPointer { weightPtr in
                image.add(
                    tile: tilePtr.baseAddress!,
                    weights: weightPtr.baseAddress!,
                    originX: 0,
                    originY: 1,
                    validWidth: 1,
                    validHeight: 1,
                    tileSize: tileSize
                )
            }
        }

        image.adviseSequentialRead()

        row0.withUnsafeMutableBufferPointer { buf in
            image.readRow(0, into: buf.baseAddress!)
        }
        XCTAssertEqual(row0[0], 0)
        XCTAssertEqual(row0[1], 16384)
        XCTAssertEqual(row0[2], 32768)
        XCTAssertEqual(row0[3], 65535)
        XCTAssertEqual(row0[4], 0)
        XCTAssertEqual(row0[5], 65535)
        XCTAssertEqual(row0[6], 0)
        XCTAssertEqual(row0[7], 32768)
        XCTAssertEqual(row0[8], 16384)
        XCTAssertEqual(row0[9], 0)
        XCTAssertEqual(row0[10], 0)
        XCTAssertEqual(row0[11], 0)

        var row1 = [UInt16](repeating: 0, count: 8 * 3)
        row1.withUnsafeMutableBufferPointer { buf in
            image.readRow(1, into: buf.baseAddress!)
        }
        XCTAssertEqual(Int(row1[0]), Int((0.65 * 65535.0 + 0.5).rounded(.down)), accuracy: 1)
        XCTAssertEqual(Int(row1[1]), Int((0.40 * 65535.0 + 0.5).rounded(.down)), accuracy: 1)
        XCTAssertEqual(Int(row1[2]), Int((0.30 * 65535.0 + 0.5).rounded(.down)), accuracy: 1)
    }

    // MARK: - 2. DenoiseSettings vectorized blend

    func testDenoiseSettingsVectorizedBlend() {
        let count = 64
        let original = (0..<count).map { Float($0) / Float(count - 1) }
        let denoised = (0..<count).map { Float(count - 1 - $0) / Float(count - 1) }

        let zeroBlend = DenoiseSettings.blend(original: original, denoised: denoised, strength: 0.0)
        for i in 0..<count {
            XCTAssertEqual(zeroBlend[i], original[i], accuracy: 1e-6)
        }

        let fullBlend = DenoiseSettings.blend(original: original, denoised: denoised, strength: 1.0)
        for i in 0..<count {
            XCTAssertEqual(fullBlend[i], denoised[i], accuracy: 1e-6)
        }

        let strength = 0.35
        let midBlend = DenoiseSettings.blend(original: original, denoised: denoised, strength: strength)
        XCTAssertEqual(midBlend.count, count)
        let s = Float(strength)
        let inv = 1.0 - s
        for i in 0..<count {
            let expected = original[i] * inv + denoised[i] * s
            XCTAssertEqual(midBlend[i], expected, accuracy: 1e-5)
        }
    }

    // MARK: - 3. CubeLUT byte parser & PreparedColorCube NSData identity

    func testCubeLUTByteParserAndPreparedNSDataIdentity() throws {
        let validCube = [
            "# Header comment",
            "TITLE \"Test Vector LUT\"  ",
            "LUT_3D_SIZE 2",
            "DOMAIN_MIN 0.0 0.0 0.0",
            "DOMAIN_MAX 1.0e+0 1.0 1.0",
            "",
            "0.0 0.0 0.0   ",
            "1.0e+0 0.0 0.0",
            "0.0 1.0 0.0",
            "1.0 1.0 0.0",
            "0.0 0.0 1.0",
            "1.0 0.0 1.0",
            "0.0 1.0 1.0",
            "1.0 1.0 1.0",
        ].joined(separator: "\r\n") + "\r\n"

        let parsed = try CubeLUTParser.parse(data: XCTUnwrap(validCube.data(using: .utf8)))
        XCTAssertEqual(parsed.title, "Test Vector LUT")
        XCTAssertEqual(parsed.size, 2)
        XCTAssertEqual(parsed.domainMin, SIMD3<Float>(0, 0, 0))
        XCTAssertEqual(parsed.domainMax, SIMD3<Float>(1, 1, 1))
        XCTAssertEqual(parsed.values.count, 8)
        XCTAssertEqual(parsed.values[0], SIMD3<Float>(0, 0, 0))
        XCTAssertEqual(parsed.values[1], SIMD3<Float>(1, 0, 0))
        XCTAssertEqual(parsed.values[7], SIMD3<Float>(1, 1, 1))

        XCTAssertThrowsError(try CubeLUTParser.parse(data: Data())) { error in
            XCTAssertEqual(error as? CubeLUTError, .emptyFile)
        }

        let badRow = "LUT_3D_SIZE 2\n0.0 0.0 bad\n".data(using: .utf8)!
        XCTAssertThrowsError(try CubeLUTParser.parse(data: badRow)) { error in
            XCTAssertEqual(error as? CubeLUTError, .malformedRow(2))
        }

        let shortCube = "LUT_3D_SIZE 2\n0.0 0.0 0.0\n1.0 1.0 1.0\n".data(using: .utf8)!
        XCTAssertThrowsError(try CubeLUTParser.parse(data: shortCube)) { error in
            XCTAssertEqual(error as? CubeLUTError, .rowCountMismatch(expected: 8, actual: 2))
        }

        let prepared = try CubeLUTBuilder.prepare(parsed)
        XCTAssertEqual(prepared.nsData.length, prepared.data.count)
        let ref1 = prepared.nsData
        let ref2 = prepared.nsData
        XCTAssertTrue(ref1 === ref2, "PreparedColorCube must reuse a stable NSData instance")

        let input = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let output = CubeLUTBuilder.applyCube(prepared, intensity: 0.75, to: input, colorSpace: colorSpace)
        XCTAssertEqual(output.extent.size, input.extent.size)
    }

    // MARK: - 4. WatermarkRenderer caching & logo invalidation

    func testWatermarkRendererCachingAndLogoInvalidation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-watermark-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32))
        let pngData = renderer.pngData { ctx in
            UIColor.systemRed.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let sourceURL = tempDir.appendingPathComponent("logo-src.png")
        try pngData.write(to: sourceURL)

        let importedName = try WatermarkAssetStore.importLogo(
            from: sourceURL,
            preferredName: "perf-test-\(UUID().uuidString).png"
        )
        defer { WatermarkAssetStore.deleteLogo(named: importedName) }

        let firstCached = try XCTUnwrap(WatermarkAssetStore.cachedLogo(named: importedName))
        let secondCached = try XCTUnwrap(WatermarkAssetStore.cachedLogo(named: importedName))
        XCTAssertTrue(firstCached === secondCached, "Logo NSCache must return same UIImage instance on cache hit")

        let base = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 120))
        let config = WorkflowWatermarkConfig(text: "TEST", logoAssetName: importedName)
        let out1 = WatermarkRenderer.apply(config, to: base)
        let out2 = WatermarkRenderer.apply(config, to: base)
        XCTAssertEqual(out1.extent.size, base.extent.size)
        XCTAssertEqual(out2.extent.size, base.extent.size)

        WatermarkAssetStore.deleteLogo(named: importedName)
        XCTAssertNil(WatermarkAssetStore.cachedLogo(named: importedName))
    }

    // MARK: - 5. PhotoAdjustmentRenderer 16-bit TIFF streaming, downscale & single-decode multi-variants

    func testPhotoAdjustmentRendererTIFF16StreamDownscaleAndExportVariants() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-export-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("source.jpg")
        try writeSyntheticJPEG(width: 160, height: 120, to: sourceURL)

        let adjustments = PhotoAdjustments()

        // Single export as 16-bit TIFF downscaled to 80px long edge
        let singleTIFF = tempDir.appendingPathComponent("single.tiff")
        try PhotoAdjustmentRenderer.exportAdjustedImage(
            from: sourceURL,
            adjustments: adjustments,
            options: PhotoExportOptions(format: .tiff16, quality: 1.0, resize: .original, preserveMetadata: true),
            overrideMaxLongEdge: 80,
            useCPU: true,
            to: singleTIFF
        )
        let tiffInfo = try inspectImage(at: singleTIFF)
        XCTAssertEqual(tiffInfo.width, 80)
        XCTAssertEqual(tiffInfo.height, 60)
        XCTAssertEqual(tiffInfo.depth, 16)

        // Multi-variant single-decode export
        let variantJPEG = tempDir.appendingPathComponent("variant.jpg")
        let variantPNG = tempDir.appendingPathComponent("variant.png")
        let variantTIFF = tempDir.appendingPathComponent("variant.tiff")

        let requests = [
            PhotoExportVariantRequest(
                options: PhotoExportOptions(format: .jpeg, quality: 0.9, resize: .original, preserveMetadata: false),
                overrideMaxLongEdge: 100,
                stripLocation: true,
                imageTransform: nil,
                destinationURL: variantJPEG
            ),
            PhotoExportVariantRequest(
                options: PhotoExportOptions(format: .png, quality: 1.0, resize: .original, preserveMetadata: false),
                overrideMaxLongEdge: 60,
                stripLocation: false,
                imageTransform: nil,
                destinationURL: variantPNG
            ),
            PhotoExportVariantRequest(
                options: PhotoExportOptions(format: .tiff16, quality: 1.0, resize: .original, preserveMetadata: false),
                overrideMaxLongEdge: 80,
                stripLocation: false,
                imageTransform: nil,
                destinationURL: variantTIFF
            ),
        ]

        let results = try PhotoAdjustmentRenderer.exportVariants(
            from: sourceURL,
            adjustments: adjustments,
            useCPU: true,
            variants: requests
        )
        XCTAssertEqual(results.count, 3)
        for result in results {
            XCTAssertNoThrow(try result.get())
        }

        let jpegInfo = try inspectImage(at: variantJPEG)
        XCTAssertEqual(max(jpegInfo.width, jpegInfo.height), 100)

        let pngInfo = try inspectImage(at: variantPNG)
        XCTAssertEqual(max(pngInfo.width, pngInfo.height), 60)

        let tiffVariantInfo = try inspectImage(at: variantTIFF)
        XCTAssertEqual(max(tiffVariantInfo.width, tiffVariantInfo.height), 80)
        XCTAssertEqual(tiffVariantInfo.depth, 16)
    }

    // MARK: - 6. ProgressThrottle endpoints and intervals

    func testProgressThrottleEndpointsAndIntervals() {
        let throttle = ProgressThrottle(minInterval: 0.5, minDelta: 0.1)

        XCTAssertTrue(throttle.shouldEmit(0.0))
        XCTAssertFalse(throttle.shouldEmit(0.0))
        XCTAssertFalse(throttle.shouldEmit(0.02))
        XCTAssertTrue(throttle.shouldEmit(0.12))
        XCTAssertTrue(throttle.shouldEmit(1.0))
        XCTAssertFalse(throttle.shouldEmit(1.0))

        throttle.reset()
        XCTAssertTrue(throttle.shouldEmit(0.0))
    }

    // MARK: - 7. ConditionMonitor deduplication & JobManager batched progress

    @MainActor
    func testConditionMonitorDeduplicationAndJobManagerBatchedProgress() async throws {
        let monitor = ConditionMonitor(startMonitoring: false)
        monitor.refreshDeviceState()

        var monitorEmissions = 0
        let monitorCancellable = monitor.objectWillChange.sink { _ in
            monitorEmissions += 1
        }
        defer { monitorCancellable.cancel() }

        for _ in 0..<5 {
            monitor.refreshDeviceState()
        }
        XCTAssertEqual(monitorEmissions, 0, "Redundant refreshDeviceState() calls with identical values must not publish")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-job-throttle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("jobs.json")
        let suiteName = "photoforge.perf.jobs.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prevBGFlag = FeatureFlags.shared.backgroundJobsEnabled
        FeatureFlags.shared.backgroundJobsEnabled = true
        defer { FeatureFlags.shared.backgroundJobsEnabled = prevBGFlag }

        let manager = JobManager(
            store: BackgroundJobStore(storageURL: storeURL),
            defaults: defaults,
            taskRunner: PerfMockBackgroundTaskRunner(),
            conditionMonitor: ConditionMonitor(startMonitoring: false),
            notifyOnCompletion: false
        )

        let jobID = manager.enqueue(
            kind: .cubeBatch,
            title: "Throttle Test",
            payload: .cubeBatch(lutID: nil, intensity: 1.0, itemPaths: ["/tmp/a.jpg"])
        ) { _ in
            try? await Task.sleep(nanoseconds: 350_000_000)
            return .finished(subtitle: "Done")
        }

        for _ in 0..<100 {
            if manager.record(for: jobID)?.state == .running {
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(manager.record(for: jobID)?.state, .running)

        var progressPublications = 0
        let jobCancellable = manager.objectWillChange.sink { _ in
            progressPublications += 1
        }
        defer { jobCancellable.cancel() }

        manager.updateProgress(jobID: jobID, fraction: 0.100)
        let afterInitial = progressPublications
        for step in 1...10 {
            manager.updateProgress(jobID: jobID, fraction: 0.100 + Double(step) * 0.001)
        }
        let rapidIncrements = progressPublications - afterInitial
        XCTAssertLessThan(rapidIncrements, 10, "Sub-threshold rapid progress updates must be coalesced")

        manager.updateProgress(jobID: jobID, fraction: 1.0)
        XCTAssertEqual(manager.record(for: jobID)?.progress, 1.0)

        for _ in 0..<100 {
            if manager.record(for: jobID)?.state == .finished {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - 8. ShootHealthMonitor skips polling with 0 servers

    @MainActor
    func testShootHealthMonitorZeroServersIdle() async throws {
        let suite = "photoforge-shoot-idle-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = ShootHealthPreferenceStore(defaults: defaults)
        let previewPreferences = AndroidPreviewPreferences(defaults: defaults)
        previewPreferences.isEnabled = true

        let counter = ShootHealthCallCounter()
        let refresher = AndroidPreviewAutoRefreshController(
            preferences: previewPreferences,
            automaticInterval: 0.01,
            retryDelay: 0.01,
            profilesProvider: { [] },
            loader: { _ in
                await counter.recordLoad()
                return AndroidPreviewCatalog(revision: "1", updatedAtMilliseconds: 0, entries: [])
            }
        )

        let tempStoreURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shoot-idle-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempStoreURL) }

        let manager = JobManager(
            store: BackgroundJobStore(storageURL: tempStoreURL),
            defaults: defaults,
            taskRunner: PerfMockBackgroundTaskRunner(),
            conditionMonitor: ConditionMonitor(startMonitoring: false),
            notifyOnCompletion: false
        )
        let coordinator = AndroidBridgeJobCoordinator(jobManager: manager)

        let monitor = ShootHealthMonitor(
            preferences: preferences,
            previewPreferences: previewPreferences,
            refresher: refresher,
            coordinator: coordinator,
            profilesProvider: { [] },
            sleep: { _ in
                await counter.recordSleep()
                try await Task.sleep(nanoseconds: 5_000_000)
            }
        )

        monitor.setApplicationActive(true)
        try await Task.sleep(nanoseconds: 60_000_000)
        monitor.setApplicationActive(false)

        let sleeps = await counter.sleepCalls
        let loads = await counter.loaderCalls
        XCTAssertEqual(sleeps, 0, "Zero configured servers must not start background sleep loop")
        XCTAssertEqual(loads, 0, "Zero configured servers must not attempt network loads")
    }

    // MARK: - 9. VideoCompanionMatcher batch overload parity

    func testVideoCompanionMatcherBatchOverloadMatchesSingleURL() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-video-companion-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let subDir = tempDir.appendingPathComponent("SUB", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let video1 = tempDir.appendingPathComponent("C0001.MP4")
        let xmlM01 = tempDir.appendingPathComponent("C0001M01.XML")
        let xmp1 = tempDir.appendingPathComponent("C0001.XMP")
        let video2 = tempDir.appendingPathComponent("C0002.MP4")
        let otherXML = tempDir.appendingPathComponent("C0002M01.XML")
        let proxy1 = subDir.appendingPathComponent("C0001S03.MP4")

        for url in [video1, xmlM01, xmp1, video2, otherXML, proxy1] {
            FileManager.default.createFile(atPath: url.path, contents: Data([0x01]))
        }

        let singlePaths = VideoCompanionMatcher.companionFiles(for: video1)
            .map { $0.standardizedFileURL.path }
            .sorted()

        let rootContents = try FileManager.default.contentsOfDirectory(
            at: tempDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let subContents = try FileManager.default.contentsOfDirectory(
            at: subDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let batchPaths = VideoCompanionMatcher.companionFiles(
            for: video1,
            inDirectoryContents: rootContents,
            subDirectoryContents: subContents
        )
        .map { $0.standardizedFileURL.path }
        .sorted()

        let expected = [
            xmlM01.standardizedFileURL.path,
            xmp1.standardizedFileURL.path,
            proxy1.standardizedFileURL.path,
        ].sorted()

        XCTAssertEqual(singlePaths, expected)
        XCTAssertEqual(batchPaths, singlePaths)
        XCTAssertFalse(batchPaths.contains(otherXML.standardizedFileURL.path))
    }

    // MARK: - Wave 2 Tests

    func testPhotoFileFormatFastStringSlicingParity() {
        let cases: [(input: String, expectedExt: String, expectedStem: String)] = [
            ("IMG_1234.CR3", "CR3", "IMG_1234"),
            ("/DCIM/100EOS5D/shot.arw", "ARW", "shot"),
            ("/dir/folder/photo.jpeg///", "JPEG", "photo"),
            (".DS_Store", "", ".DS_Store"),
            (".hidden.jpg", "JPG", ".hidden"),
            ("image.", "", "image."),
            ("car.24h.spa.dng", "DNG", "car.24h.spa"),
            ("README", "", "README"),
            ("", "", ""),
            ("/", "", ""),
            ("///folder///file.nef/", "NEF", "file")
        ]

        for entry in cases {
            XCTAssertEqual(
                PhotoFileFormat.extensionUpper(of: entry.input),
                entry.expectedExt,
                "Extension mismatch for \(entry.input)"
            )
            XCTAssertEqual(
                PhotoFileFormat.stem(of: entry.input),
                entry.expectedStem,
                "Stem mismatch for \(entry.input)"
            )
        }

        XCTAssertTrue(PhotoFileFormat.isRAW("/tmp/burst/CAR_0001.CR3///"))
        XCTAssertTrue(PhotoFileFormat.isCompanion("/tmp/burst/CAR_0001.jpeg"))
        XCTAssertTrue(PhotoFileFormat.isPhoto("/tmp/burst/.hidden.tif"))
        XCTAssertTrue(PhotoFileFormat.isSidecar("frame.xmp"))
        XCTAssertFalse(PhotoFileFormat.isRAW(".DS_Store"))
    }

    func testMotorsportBurstAnalyzerSinglePassAndConcurrency() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BurstWave2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        var inputs: [MotorsportBurstInput] = []
        let patternedIndices = Set([1, 4])

        for idx in 0..<6 {
            let fileURL = tempDir.appendingPathComponent("burst_\(idx).jpg")
            if patternedIndices.contains(idx) {
                try writeHighContrastJPEG(width: 160, height: 120, to: fileURL)
            } else {
                try writeSyntheticJPEG(width: 160, height: 120, to: fileURL)
            }
            let timestamp = idx < 4
                ? baseDate.addingTimeInterval(Double(idx) * 0.2)
                : baseDate.addingTimeInterval(15.0 + Double(idx - 4) * 0.2)
            inputs.append(MotorsportBurstInput(id: "b\(idx)", url: fileURL, captureDate: timestamp))
        }

        let groups = await MotorsportBurstAnalyzer.analyze(inputs, groupingInterval: 1.0)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(Set(groups[0].photos.map(\.id)), Set(["b0", "b1", "b2", "b3"]))
        XCTAssertEqual(Set(groups[1].photos.map(\.id)), Set(["b4", "b5"]))
        XCTAssertEqual(groups[0].suggestedPhoto?.id, "b1")
        XCTAssertEqual(groups[0].photos.first?.id, "b1")
        XCTAssertEqual(groups[1].suggestedPhoto?.id, "b4")
        XCTAssertEqual(groups[1].photos.first?.id, "b4")

        for group in groups {
            XCTAssertEqual(group.unscoredCount, 0)
            XCTAssertEqual(group.suggestedPhoto?.rank, 1)
            for photo in group.photos {
                XCTAssertNotNil(photo.sharpness)
                XCTAssertNotNil(photo.exposureQuality)
                XCTAssertNotNil(photo.recommendationScore)
                if photo.id == "b1" || photo.id == "b4" {
                    XCTAssertNotNil(photo.panningSignal)
                }
            }
        }

        let sharpCenter = try XCTUnwrap(groups[0].photos.first { $0.id == "b1" }?.sharpness)
        let flatNeighbor = try XCTUnwrap(groups[0].photos.first { $0.id == "b0" }?.sharpness)
        XCTAssertGreaterThan(sharpCenter, flatNeighbor)
    }

    func testPhotoImageAnalyzerSelectiveOverlays() async throws {
        let image = try makeContrastAndClippingTestImage(width: 120, height: 90)

        let histogramOnlyResult = await PhotoImageAnalyzer.analyze(
            image,
            maxDimension: 120,
            includeClipping: false,
            includeFocusPeaking: false
        )
        let histogramOnly = try XCTUnwrap(histogramOnlyResult)
        XCTAssertFalse(histogramOnly.histogram.luminance.isEmpty)
        XCTAssertGreaterThan(histogramOnly.histogram.highlightClipPercent, 0)
        XCTAssertGreaterThan(histogramOnly.histogram.shadowClipPercent, 0)
        XCTAssertNil(histogramOnly.clippingOverlay)
        XCTAssertNil(histogramOnly.focusPeakingOverlay)

        let clippingOnlyResult = await PhotoImageAnalyzer.analyze(
            image,
            maxDimension: 120,
            includeClipping: true,
            includeFocusPeaking: false
        )
        let clippingOnly = try XCTUnwrap(clippingOnlyResult)
        XCTAssertNotNil(clippingOnly.clippingOverlay)
        XCTAssertNil(clippingOnly.focusPeakingOverlay)

        let peakingOnlyResult = await PhotoImageAnalyzer.analyze(
            image,
            maxDimension: 120,
            includeClipping: false,
            includeFocusPeaking: true
        )
        let peakingOnly = try XCTUnwrap(peakingOnlyResult)
        XCTAssertNil(peakingOnly.clippingOverlay)
        XCTAssertNotNil(peakingOnly.focusPeakingOverlay)

        let bothResult = await PhotoImageAnalyzer.analyze(image, maxDimension: 120)
        let both = try XCTUnwrap(bothResult)
        XCTAssertNotNil(both.clippingOverlay)
        XCTAssertNotNil(both.focusPeakingOverlay)
    }

    func testPhotoFocusSharpnessAnalyzerAndFastUprightCropLoupe() async throws {
        let width = 360
        let height = 240
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // Left half dark neutral gray, right half bright white with dark crisp grid lines
        ctx.setFillColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        ctx.setFillColor(red: 0.94, green: 0.94, blue: 0.94, alpha: 1.0)
        ctx.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1.0)
        for x in stride(from: width / 2, to: width, by: 8) {
            ctx.fill(CGRect(x: x, y: 0, width: 2, height: height))
        }

        let cgImage = try XCTUnwrap(ctx.makeImage())
        let upright = UIImage(cgImage: cgImage, scale: 1, orientation: .up)

        let focusResult = await PhotoFocusSharpnessAnalyzer.analyze(upright)
        let result = try XCTUnwrap(focusResult)
        XCTAssertGreaterThan(result.rawVariance, 0)
        XCTAssertGreaterThan(result.sharpnessScore, 0)

        let leftPatch = try XCTUnwrap(
            PhotoFocusSharpnessAnalyzer.cropLoupePatch(
                from: upright,
                normalizedCenter: CGPoint(x: 0.15, y: 0.5),
                outputPixelSize: 180,
                magnification: 1.5
            )
        )
        let rightPatch = try XCTUnwrap(
            PhotoFocusSharpnessAnalyzer.cropLoupePatch(
                from: upright,
                normalizedCenter: CGPoint(x: 0.85, y: 0.5),
                outputPixelSize: 180,
                magnification: 1.5
            )
        )
        XCTAssertEqual(leftPatch.cgImage?.width, 180)
        XCTAssertEqual(leftPatch.cgImage?.height, 180)
        XCTAssertGreaterThan(try meanLuminance(of: rightPatch), try meanLuminance(of: leftPatch) + 40)

        // Non-upright orientation fallback should also produce a valid 180x180 patch.
        let rotated = UIImage(cgImage: cgImage, scale: 1, orientation: .right)
        let rotatedPatch = try XCTUnwrap(
            PhotoFocusSharpnessAnalyzer.cropLoupePatch(
                from: rotated,
                normalizedCenter: CGPoint(x: 0.5, y: 0.5),
                outputPixelSize: 180,
                magnification: 1.0
            )
        )
        XCTAssertEqual(rotatedPatch.cgImage?.width, 180)
        XCTAssertEqual(rotatedPatch.cgImage?.height, 180)
    }

    func testGearSearchWordBoundaryAndFormatDecimal() {
        XCTAssertEqual(GearSpecs.formatDecimal(0.0), "0")
        XCTAssertEqual(GearSpecs.formatDecimal(-0.0), "0")
        XCTAssertEqual(GearSpecs.formatDecimal(-0.0001, maxFractionDigits: 2), "0")
        XCTAssertEqual(GearSpecs.formatDecimal(2.0), "2")
        XCTAssertEqual(GearSpecs.formatDecimal(1.50), "1.5")
        XCTAssertEqual(GearSpecs.formatDecimal(1.234, maxFractionDigits: 2), "1.23")
        XCTAssertEqual(GearSpecs.formatDecimal(100.0), "100")

        let filter = GearSearchFilter(brands: ["RED"])
        let redBody = GearCatalogEntry(brand: "", name: "RED V-Raptor 8K", category: .cameraBody)
        let infrared = GearCatalogEntry(brand: "", name: "Infrared Filter 77mm", category: .accessories)
        let punctuated = GearCatalogEntry(brand: "", name: "Cinema Rig (RED) V2", category: .accessories)
        let exactLower = GearCatalogEntry(brand: "", name: "red", category: .cameraBody)
        let underscoreSuffix = GearCatalogEntry(brand: "", name: "red_v1", category: .cameraBody)

        XCTAssertTrue(filter.matches(catalogEntry: redBody))
        XCTAssertFalse(filter.matches(catalogEntry: infrared))
        XCTAssertTrue(filter.matches(catalogEntry: punctuated))
        XCTAssertTrue(filter.matches(catalogEntry: exactLower))
        XCTAssertFalse(filter.matches(catalogEntry: underscoreSuffix))
    }

    func testDenoiseTilePreviewStrengthReblend() throws {
        let tile = 32
        let pixelCount = tile * tile
        let originalPlane = [Float](repeating: 0.08, count: 3 * pixelCount)
        let denoisedPlane = [Float](repeating: 0.72, count: 3 * pixelCount)
        let basePreview = try makeSolidUIImage(width: tile, height: tile, white: 0.1)

        let planes = DenoiseTilePreviewPlanes(
            tile: tile,
            originalPlane: originalPlane,
            rawDenoisedPlane: denoisedPlane,
            exifOrientation: 1,
            exifISO: 3200,
            effectiveISO: 3200,
            originalImage: basePreview
        )

        let zeroBlend = try TiledDenoiser.renderBlendedPreview(planes: planes, strength: 0.0)
        let halfBlend = try TiledDenoiser.renderBlendedPreview(planes: planes, strength: 0.5)
        let fullBlend = try TiledDenoiser.renderBlendedPreview(planes: planes, strength: 1.0)

        XCTAssertTrue(zeroBlend.original === basePreview)
        let l0 = try meanLuminance(of: zeroBlend.denoised)
        let l50 = try meanLuminance(of: halfBlend.denoised)
        let l100 = try meanLuminance(of: fullBlend.denoised)

        XCTAssertLessThan(l0, l50)
        XCTAssertLessThan(l50, l100)
    }

    @MainActor
    func testThemeDateShortStringAndPhotoAnnotationCoalescedFlush() throws {
        let sampleDate = Date(timeIntervalSince1970: 1_700_000_000)
        let formatted1 = sampleDate.shortString
        let formatted2 = sampleDate.shortString
        XCTAssertFalse(formatted1.isEmpty)
        XCTAssertEqual(formatted1, formatted2)

        let uniqueID = UUID().uuidString
        let uniqueTag = "Wave2Flush-\(uniqueID)"
        let item = RemoteItem(
            name: "wave2-\(uniqueID).jpg",
            path: "wave2-test-\(uniqueID)/wave2-\(uniqueID).jpg",
            isDirectory: false,
            size: 128,
            modified: nil
        )
        defer {
            try? PhotoAnnotationStore.removeAnnotations(for: [item], in: .local)
            PhotoAnnotationStore.flushPendingPersistence()
        }

        let annotation = PhotoAnnotation(rating: 5, driver: uniqueTag)
        try PhotoAnnotationStore.save(annotation, for: item, in: .local)
        XCTAssertEqual(PhotoAnnotationStore.annotation(for: item, in: .local).driver, uniqueTag)

        PhotoAnnotationStore.flushPendingPersistence()
        let catalogURL = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("photo-catalog.json")
        let data = try Data(contentsOf: catalogURL)
        let persistedText = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(persistedText.contains(uniqueTag))
    }

    // MARK: - Helpers

    private func writeSyntheticJPEG(width: Int, height: Int, to url: URL) throws {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0.25, green: 0.55, blue: 0.85, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func writeHighContrastJPEG(width: Int, height: Int, to url: URL) throws {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1.0)
        for y in stride(from: 0, to: height, by: 8) {
            for x in stride(from: (y / 8).isMultiple(of: 2) ? 0 : 4, to: width, by: 8) {
                ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func makeContrastAndClippingTestImage(width: Int, height: Int) throws -> UIImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let third = width / 3
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: third, height: height))
        ctx.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        ctx.fill(CGRect(x: third, y: 0, width: third, height: height))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: third * 2, y: 0, width: width - third * 2, height: height))
        for x in stride(from: third, to: third * 2, by: 4) {
            ctx.setFillColor(red: 0.05, green: 0.9, blue: 0.05, alpha: 1)
            ctx.fill(CGRect(x: x, y: 0, width: 2, height: height))
        }
        let cgImage = try XCTUnwrap(ctx.makeImage())
        return UIImage(cgImage: cgImage)
    }

    private func makeSolidUIImage(width: Int, height: Int, white: CGFloat) throws -> UIImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: white, green: white, blue: white, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return UIImage(cgImage: try XCTUnwrap(ctx.makeImage()))
    }

    private func meanLuminance(of image: UIImage) throws -> Double {
        let cgImage = try XCTUnwrap(image.cgImage)
        let w = cgImage.width
        let h = cgImage.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(
                data: buf.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(ok)
        var sum = 0.0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            sum += (Double(bytes[i]) + Double(bytes[i + 1]) + Double(bytes[i + 2])) / 3.0
        }
        return sum / Double(w * h)
    }

    private func inspectImage(at url: URL) throws -> (width: Int, height: Int, depth: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int)
        let height = try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int)
        let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let depth = (props[kCGImagePropertyDepth] as? Int) ?? cgImage.bitsPerComponent
        return (width, height, depth)
    }

    // MARK: - Optimization Audit Verification Tests

    func testPlanarImageSeparableWeightsMatchLegacy2D() throws {
        let width = 12
        let height = 10
        let tile = 8
        let overlap = 4
        let step = tile - overlap
        let cols = max(1, Int(ceil(Double(width) / Double(step))))
        let rows = max(1, Int(ceil(Double(height) / Double(step))))
        let window: [Float] = (0..<tile).map { idx in
            let t = (Float(idx) + 0.5) / Float(tile)
            return 0.5 - 0.5 * cos(2 * .pi * t)
        }
        var tileWeight = [Float](repeating: 0, count: tile * tile)
        for r in 0..<tile {
            for c in 0..<tile {
                tileWeight[r * tile + c] = window[r] * window[c]
            }
        }
        let tileData = [Float](repeating: 0.42, count: 3 * tile * tile)

        let separable = try PlanarImage(width: width, height: height)
        separable.setSeparableGridWeights(window: window, step: step, rows: rows, cols: cols)
        let legacy = try PlanarImage(width: width, height: height)

        for rIdx in 0..<rows {
            let top = rIdx * step
            for cIdx in 0..<cols {
                let left = cIdx * step
                let validW = min(tile, width - left)
                let validH = min(tile, height - top)
                tileData.withUnsafeBufferPointer { tp in
                    tileWeight.withUnsafeBufferPointer { wp in
                        separable.add(tile: tp.baseAddress!, weights: wp.baseAddress!, originX: left, originY: top, validWidth: validW, validHeight: validH, tileSize: tile)
                        legacy.add(tile: tp.baseAddress!, weights: wp.baseAddress!, originX: left, originY: top, validWidth: validW, validHeight: validH, tileSize: tile)
                    }
                }
            }
        }

        var sepRow = [UInt16](repeating: 0, count: width * 3)
        var legRow = [UInt16](repeating: 0, count: width * 3)
        for y in 0..<height {
            separable.readRow(y, into: &sepRow)
            legacy.readRow(y, into: &legRow)
            XCTAssertEqual(sepRow, legRow, "Row \(y) mismatch between separable 1D weights and legacy 2D weights")
        }
    }

    func testSolarLunarCalculatorPureTimeIntervalMatchesUTC() {
        let equinoxNoon = Date(timeIntervalSince1970: 1_742_472_000) // 2025-03-20T12:00:00Z
        let pos = SolarLunarCalculator.solarPosition(at: equinoxNoon, coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0))
        XCTAssertTrue(pos.elevationDegrees.isFinite)
        XCTAssertTrue(pos.azimuthDegrees.isFinite)
        XCTAssertGreaterThan(pos.elevationDegrees, 80.0, "Equinox solar noon at equator should be near zenith")
        XCTAssertLessThanOrEqual(pos.elevationDegrees, 90.0)
    }

    func testPhotoBridgeReceiptStoreJSONLJournalAndCount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoForge-PBJournal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeURL = dir.appendingPathComponent("receipts.json")
        let serverID = UUID()
        let item1 = RemoteItem(name: "IMG_0001.JPG", path: "/DCIM/IMG_0001.JPG", isDirectory: false, size: 1234, modified: Date(timeIntervalSince1970: 1_700_000_000))
        let item2 = RemoteItem(name: "IMG_0002.JPG", path: "/DCIM/IMG_0002.JPG", isDirectory: false, size: 5678, modified: Date(timeIntervalSince1970: 1_700_000_010))

        let store = try PhotoBridgeReceiptStore(storageURL: storeURL)
        XCTAssertEqual(store.count(serverID: serverID, root: "/"), 0)
        try store.recordSuccess(item1, serverID: serverID, root: "/")
        try store.recordSuccess(item2, serverID: serverID, root: "/")
        XCTAssertEqual(store.count(serverID: serverID, root: "/"), 2)

        let reloaded = try PhotoBridgeReceiptStore(storageURL: storeURL)
        XCTAssertEqual(reloaded.count(serverID: serverID, root: "/"), 2)
        XCTAssertFalse(reloaded.needsImport(item1, serverID: serverID, root: "/"))
        try reloaded.compact()

        let afterCompact = try PhotoBridgeReceiptStore(storageURL: storeURL)
        XCTAssertEqual(afterCompact.count(serverID: serverID, root: "/"), 2)
        XCTAssertFalse(afterCompact.needsImport(item2, serverID: serverID, root: "/"))
    }

    func testOpenClawStripThinkingCombinedRegex() {
        let input = "<think>internal notes</think>\n\n<ANALYSIS>more reasoning</ANALYSIS>\nFinal answer.<reasoning>unclosed tail"
        XCTAssertEqual(OpenClawMessageFormatter.stripThinking(input), "Final answer.")
        XCTAssertEqual(OpenClawMessageFormatter.stripThinking("Plain text reply"), "Plain text reply")
    }

    func testJobWidgetSnapshotStoreDeduplicatesUnchangedPayload() {
        let s1 = JobWidgetSnapshot(
            updatedAt: Date(timeIntervalSince1970: 100),
            activeJobTitle: "Denoise",
            activeJobSubtitle: "2/5",
            activeJobProgress: 0.400,
            runningCount: 1,
            queuedCount: 2,
            interruptedCount: 0,
            lastBackupSummary: nil,
            lastBackupAt: nil,
            lastSyncAt: nil
        )
        var s2 = s1
        s2.updatedAt = Date(timeIntervalSince1970: 999)
        s2.activeJobProgress = 0.402
        XCTAssertTrue(JobWidgetSnapshotStore.contentMatches(s1, s2))

        var s3 = s1
        s3.activeJobProgress = 0.45
        XCTAssertFalse(JobWidgetSnapshotStore.contentMatches(s1, s3))
    }

    @MainActor
    func testAppAppearanceBackgroundDoesNotExpandContainerWithWidePhoto() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let wideImage = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 600), format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
        }
        let tallImage = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 1200), format: format).image { ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 1200))
        }

        let wideSettings = AppearanceSettings(ephemeralBackgroundImage: wideImage, blur: 0)
        let portraitHost = UIHostingController(rootView: ZStack {
            AppAppearanceBackground(appearance: wideSettings)
            Color.clear
        })
        let portraitSize = portraitHost.sizeThatFits(in: CGSize(width: 393, height: 852))
        XCTAssertLessThanOrEqual(portraitSize.width, 393.5, "Wide background photo must not expand container width")
        XCTAssertLessThanOrEqual(portraitSize.height, 852.5, "Wide background photo must not expand container height")

        let tallSettings = AppearanceSettings(ephemeralBackgroundImage: tallImage, blur: 0)
        let landscapeHost = UIHostingController(rootView: ZStack {
            AppAppearanceBackground(appearance: tallSettings)
            Color.clear
        })
        let landscapeSize = landscapeHost.sizeThatFits(in: CGSize(width: 852, height: 393))
        XCTAssertLessThanOrEqual(landscapeSize.width, 852.5, "Tall background photo must not expand container width")
        XCTAssertLessThanOrEqual(landscapeSize.height, 393.5, "Tall background photo must not expand container height")
    }
}
