import CoreGraphics
import ImageIO
import UIKit
import XCTest
@testable import PhotoForge

final class CubeLUTTests: XCTestCase {
    func testCubeLUTParserSupports3D1DDomainCommentsAndRejectsInvalidFiles() throws {
        // 1. Standard 3D LUT with BOM, quotes, inline comments, and CRLF line endings
        let cubeText = "\u{FEFF}TITLE \"Channel Swap Test\"\r\n"
            + "# Leading comment\r\n"
            + "DOMAIN_MIN 0.0 0.0 0.0\r\n"
            + "DOMAIN_MAX 1.0 1.0 1.0\r\n"
            + "LUT_3D_SIZE 2\r\n"
            + "0.0 0.0 0.0 # black\r\n"
            + "0.0 1.0 0.0\r\n"
            + "1.0 0.0 0.0\r\n"
            + "1.0 1.0 0.0\r\n"
            + "0.0 0.0 1.0\r\n"
            + "0.0 1.0 1.0\r\n"
            + "1.0 0.0 1.0\r\n"
            + "1.0 1.0 1.0\r\n"

        let parsed = try CubeLUTParser.parse(data: Data(cubeText.utf8))
        XCTAssertEqual(parsed.title, "Channel Swap Test")
        XCTAssertEqual(parsed.kind, .lut3D)
        XCTAssertEqual(parsed.size, 2)
        XCTAssertEqual(parsed.values.count, 8)
        XCTAssertEqual(parsed.values[1], SIMD3<Float>(0, 1, 0)) // R=1,G=0,B=0 -> mapped to Green!

        // 2. 1D LUT parsing + builder evaluation
        let oneDText = """
        TITLE "Invert 1D"
        LUT_1D_SIZE 3
        1.0 1.0 1.0
        0.5 0.5 0.5
        0.0 0.0 0.0
        """
        let parsed1D = try CubeLUTParser.parse(text: oneDText)
        XCTAssertEqual(parsed1D.kind, .lut1D)
        XCTAssertEqual(parsed1D.size, 3)
        let cubeFrom1D = try CubeLUTBuilder.prepare(parsed1D)
        XCTAssertEqual(cubeFrom1D.dimension, 33)

        // Verify corner values inside packed RGBA float buffer (0,0,0 -> 1,1,1 and 1,1,1 -> 0,0,0)
        let floats = cubeFrom1D.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        XCTAssertEqual(floats[0], 1.0, accuracy: 0.001)
        XCTAssertEqual(floats[1], 1.0, accuracy: 0.001)
        XCTAssertEqual(floats[2], 1.0, accuracy: 0.001)
        let lastOffset = (33 * 33 * 33 - 1) * 4
        XCTAssertEqual(floats[lastOffset], 0.0, accuracy: 0.001)
        XCTAssertEqual(floats[lastOffset + 1], 0.0, accuracy: 0.001)
        XCTAssertEqual(floats[lastOffset + 2], 0.0, accuracy: 0.001)

        // 3. Invalid inputs throw specific errors
        XCTAssertThrowsError(try CubeLUTParser.parse(text: "TITLE \"Empty\"\n")) { error in
            XCTAssertEqual(error as? CubeLUTError, .emptyFile)
        }
        XCTAssertThrowsError(try CubeLUTParser.parse(text: "LUT_3D_SIZE 2\n0 0 0\n1 1 1\n")) { error in
            XCTAssertEqual(error as? CubeLUTError, .rowCountMismatch(expected: 8, actual: 2))
        }
        XCTAssertThrowsError(try CubeLUTParser.parse(text: "LUT_3D_SIZE 2\n0 0\n")) { error in
            XCTAssertEqual(error as? CubeLUTError, .malformedRow(2))
        }
        XCTAssertThrowsError(try CubeLUTParser.parse(text: "DOMAIN_MIN 1 0 0\nDOMAIN_MAX 0 1 1\nLUT_1D_SIZE 2\n0 0 0\n1 1 1\n")) { error in
            XCTAssertEqual(error as? CubeLUTError, .invalidDomain)
        }
    }

    func test65CubeResamplesTo64WithTrilinearAccuracyAndDomainRemap() throws {
        // 65x65x65 identity cube with custom DOMAIN_MIN/DOMAIN_MAX should resample down to 64^3 cleanly
        let size = 65
        var lines = [
            "TITLE \"Resample 65\"",
            "DOMAIN_MIN 0.0 0.0 0.0",
            "DOMAIN_MAX 1.0 1.0 1.0",
            "LUT_3D_SIZE \(size)"
        ]
        lines.reserveCapacity(size * size * size + 4)
        for b in 0..<size {
            let bf = Float(b) / Float(size - 1)
            for g in 0..<size {
                let gf = Float(g) / Float(size - 1)
                for r in 0..<size {
                    let rf = Float(r) / Float(size - 1)
                    lines.append("\(rf) \(gf) \(bf)")
                }
            }
        }
        let parsed = try CubeLUTParser.parse(text: lines.joined(separator: "\n"))
        let prepared = try CubeLUTBuilder.prepare(parsed)
        XCTAssertEqual(prepared.dimension, 64)
        XCTAssertEqual(prepared.data.count, 64 * 64 * 64 * 4 * MemoryLayout<Float>.size)

        // Check midpoint sample (r=32, g=16, b=48) matches expected normalized coordinates within 0.01
        let floats = prepared.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let idx = (32 + 16 * 64 + 48 * 64 * 64) * 4
        XCTAssertEqual(floats[idx], 32.0 / 63.0, accuracy: 0.01)
        XCTAssertEqual(floats[idx + 1], 16.0 / 63.0, accuracy: 0.01)
        XCTAssertEqual(floats[idx + 2], 48.0 / 63.0, accuracy: 0.01)
    }

    func testBuiltInLUTsAndRendererPipelineIntensity() throws {
        XCTAssertEqual(BuiltInCubeLUTs.definitions.count, 6)
        for def in BuiltInCubeLUTs.definitions {
            let cube = try XCTUnwrap(BuiltInCubeLUTs.makeCube(id: def.id))
            XCTAssertEqual(cube.dimension, BuiltInCubeLUTs.cubeDimension)
            XCTAssertEqual(cube.data.count, 17 * 17 * 17 * 4 * MemoryLayout<Float>.size)
        }

        // Solid vivid red test image
        let size = CGSize(width: 60, height: 60)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let redImage = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(red: 0.90, green: 0.15, blue: 0.10, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }

        // High-Contrast B&W starter look must produce neutral monochrome (R ≈ G ≈ B)
        var bwAdj = PhotoAdjustments()
        bwAdj.lutID = "builtin.high-contrast-bw"
        bwAdj.lutIntensity = 1.0
        XCTAssertTrue(bwAdj.hasActiveLUT)
        XCTAssertFalse(bwAdj.isIdentity)
        let bwRendered = try XCTUnwrap(PhotoAdjustmentRenderer.renderPreview(bwAdj, baseImage: redImage))
        let bwRGB = averageRGB(bwRendered)
        XCTAssertEqual(bwRGB.r, bwRGB.g, accuracy: 8)
        XCTAssertEqual(bwRGB.g, bwRGB.b, accuracy: 8)

        // Custom R<->G swap cube tests intensity 0%, 50%, 100%
        let swapText = """
        TITLE "Red Green Swap"
        LUT_3D_SIZE 2
        0.0 0.0 0.0
        0.0 1.0 0.0
        1.0 0.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        0.0 1.0 1.0
        1.0 0.0 1.0
        1.0 1.0 1.0
        """
        let swapCube = try CubeLUTBuilder.prepare(CubeLUTParser.parse(text: swapText))

        var zeroAdj = PhotoAdjustments(lutID: "swap", lutIntensity: 0.0)
        XCTAssertFalse(zeroAdj.hasActiveLUT)
        XCTAssertTrue(zeroAdj.isIdentity)
        let baseRGB = averageRGB(redImage)

        zeroAdj.lutIntensity = 1.0
        let fullSwap = try XCTUnwrap(PhotoAdjustmentRenderer.renderPreview(zeroAdj, baseImage: redImage, lutCube: swapCube))
        let fullSwapRGB = averageRGB(fullSwap)
        // Red swapped to Green -> G > R clearly
        XCTAssertGreaterThan(fullSwapRGB.g, fullSwapRGB.r + 80)

        zeroAdj.lutIntensity = 0.5
        let halfSwap = try XCTUnwrap(PhotoAdjustmentRenderer.renderPreview(zeroAdj, baseImage: redImage, lutCube: swapCube))
        let halfRGB = averageRGB(halfSwap)
        XCTAssertGreaterThan(halfRGB.g, baseRGB.g + 30)
        XCTAssertLessThan(halfRGB.g, fullSwapRGB.g - 30)
    }

    func testBackwardCompatiblePhotoAdjustmentsAndMultiFormatExport() throws {
        // Legacy PhotoAdjustments JSON without lutID / lutIntensity decodes cleanly
        let legacyJSON = """
        {
          "exposureEV": 0.75,
          "contrast": 0.1
        }
        """
        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.exposureEV, 0.75, accuracy: 0.001)
        XCTAssertNil(decoded.lutID)
        XCTAssertEqual(decoded.lutIntensity, 1.0, accuracy: 0.001)
        XCTAssertFalse(decoded.hasActiveLUT)

        // LUT-only adjustments keep XMP crs attributes empty (Adobe Camera Raw doesn't embed .cube binaries in crs)
        let lutOnly = PhotoAdjustments(lutID: "builtin.classic-film", lutIntensity: 0.8)
        XCTAssertEqual(lutOnly.xmpCameraRawAttributes(), "")

        // Export all four formats + resize check
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lut-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let size = CGSize(width: 240, height: 160)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let sample = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.systemYellow.setFill()
            ctx.fill(CGRect(x: 40, y: 40, width: 120, height: 80))
        }
        let sourceURL = tmpDir.appendingPathComponent("DSC01234.jpg")
        try XCTUnwrap(sample.jpegData(compressionQuality: 0.95)).write(to: sourceURL)

        let cube = try XCTUnwrap(BuiltInCubeLUTs.makeCube(id: "builtin.motorsport-punch"))
        let adj = PhotoAdjustments(exposureEV: 0.25, lutID: "builtin.motorsport-punch", lutIntensity: 0.9)

        for format in PhotoExportFormat.allCases {
            let filename = PhotoAdjustmentRenderer.suggestedExportFilename(
                sourceName: "DSC01234.ARW",
                adjustments: adj,
                lutName: "Motorsport Punch",
                format: format
            )
            XCTAssertTrue(filename.hasPrefix("DSC01234_Motorsport_Punch"))
            XCTAssertEqual(URL(fileURLWithPath: filename).pathExtension, format.fileExtension)

            let outURL = tmpDir.appendingPathComponent(filename)
            try PhotoAdjustmentRenderer.exportAdjustedImage(
                from: sourceURL,
                adjustments: adj,
                options: PhotoExportOptions(format: format, quality: 0.88, resize: .original, preserveMetadata: true),
                lutCube: cube,
                to: outURL
            )
            let attrs = try FileManager.default.attributesOfItem(atPath: outURL.path)
            XCTAssertGreaterThan((attrs[.size] as? Int64) ?? 0, 100)
            let readSource = try XCTUnwrap(CGImageSourceCreateWithURL(outURL as CFURL, nil))
            let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(readSource, 0, nil))
            XCTAssertEqual(cg.width, 240)
            XCTAssertEqual(cg.height, 160)
            if format == .tiff16 {
                XCTAssertEqual(cg.bitsPerComponent, 16)
            }
        }

        // Verify custom long-edge downscale
        let scaledURL = tmpDir.appendingPathComponent("scaled.png")
        try PhotoAdjustmentRenderer.exportAdjustedImage(
            from: sourceURL,
            adjustments: adj,
            options: PhotoExportOptions(format: .png, quality: 1.0, resize: .original, preserveMetadata: false),
            lutCube: cube,
            overrideMaxLongEdge: 120,
            to: scaledURL
        )
        let scaledSource = try XCTUnwrap(CGImageSourceCreateWithURL(scaledURL as CFURL, nil))
        let scaledCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(scaledSource, 0, nil))
        XCTAssertEqual(scaledCG.width, 120)
        XCTAssertEqual(scaledCG.height, 80)
    }

    @MainActor
    func testCubeLUTLibraryImportOrganizeAndAppSnapshotRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lut-lib-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let suiteA = "photoforge.lutlib.a.\(UUID().uuidString)"
        let defaultsA = try XCTUnwrap(UserDefaults(suiteName: suiteA))
        defer { defaultsA.removePersistentDomain(forName: suiteA) }

        let suiteB = "photoforge.lutlib.b.\(UUID().uuidString)"
        let defaultsB = try XCTUnwrap(UserDefaults(suiteName: suiteB))
        defer { defaultsB.removePersistentDomain(forName: suiteB) }

        let libDirA = tmpDir.appendingPathComponent("LibA", isDirectory: true)
        let libDirB = tmpDir.appendingPathComponent("LibB", isDirectory: true)

        let cubeA = """
        TITLE "Track Side Gold"
        LUT_3D_SIZE 2
        0.0 0.0 0.0
        1.0 0.1 0.0
        0.1 1.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        1.0 0.1 1.0
        0.1 1.0 1.0
        1.0 1.0 1.0
        """
        let libraryA = CubeLUTLibrary(directoryURL: libDirA, defaults: defaultsA, registerWithGlobalResolver: false)
        let imported = try libraryA.importCube(data: Data(cubeA.utf8), filename: "TrackSideGold.cube", packName: "Motorsport Packs")
        XCTAssertEqual(imported.name, "Track Side Gold")
        XCTAssertEqual(imported.packName, "Motorsport Packs")
        XCTAssertEqual(imported.specBadge, "2³ 3D")

        // Importing identical content again deduplicates cleanly
        let duplicate = try libraryA.importCube(data: Data(cubeA.utf8), filename: "DuplicateName.cube")
        XCTAssertEqual(duplicate.id, imported.id)
        XCTAssertEqual(libraryA.importedPresets.count, 1)

        // Favorites, rename, pack update, and persistence reload
        libraryA.toggleFavorite(id: imported.id)
        libraryA.toggleFavorite(id: "builtin.motorsport-punch")
        libraryA.rename(id: imported.id, to: "Gold Sprint LUT")
        libraryA.setPack(id: imported.id, packName: "Endurance")
        libraryA.defaultExportOptions = PhotoExportOptions(format: .heif, quality: 0.9, resize: .px4096, preserveMetadata: true)

        let reloadedA = CubeLUTLibrary(directoryURL: libDirA, defaults: defaultsA, registerWithGlobalResolver: false)
        XCTAssertEqual(reloadedA.importedPresets.first?.name, "Gold Sprint LUT")
        XCTAssertEqual(reloadedA.importedPresets.first?.packName, "Endurance")
        XCTAssertTrue(reloadedA.importedPresets.first?.isFavorite == true)
        XCTAssertTrue(reloadedA.favoriteBuiltInIDs.contains("builtin.motorsport-punch"))
        XCTAssertNotNil(reloadedA.preparedCube(for: imported.id))

        // AppBackupSnapshot round-trip WITH embedded .cube files restores full usable presets into LibB
        let postLUT = DenoisePostLUTSettings(
            isEnabled: true,
            lutID: imported.id,
            intensity: 0.75,
            exportOptions: reloadedA.defaultExportOptions,
            alsoSaveToPhotos: true
        )
        let embeddedSnapshot = reloadedA.makeSnapshot(includeEmbeddedFiles: true, denoisePostLUTSettings: postLUT)
        XCTAssertEqual(embeddedSnapshot.embeddedCubeFiles.count, 1)

        let snapEncoded = try JSONEncoder().encode(embeddedSnapshot)
        let snapDecoded = try JSONDecoder().decode(CubeLUTLibrarySnapshot.self, from: snapEncoded)

        let libraryB = CubeLUTLibrary(directoryURL: libDirB, defaults: defaultsB, registerWithGlobalResolver: false)
        let importResult = try libraryB.importSnapshot(snapDecoded)
        XCTAssertEqual(importResult.addedPresets, 1)
        XCTAssertEqual(importResult.restoredFiles, 1)
        XCTAssertEqual(importResult.updatedFavorites, 1)
        XCTAssertEqual(libraryB.defaultExportOptions.format, .heif)
        XCTAssertEqual(libraryB.defaultExportOptions.resize, .px4096)
        XCTAssertNotNil(libraryB.preparedCube(for: imported.id))

        // Lightweight snapshot WITHOUT embedded files omits blobs while preserving preferences
        let lightSnapshot = reloadedA.makeSnapshot(includeEmbeddedFiles: false, denoisePostLUTSettings: postLUT)
        XCTAssertTrue(lightSnapshot.embeddedCubeFiles.isEmpty)
        XCTAssertEqual(lightSnapshot.denoisePostLUTSettings?.lutID, imported.id)

        // Delete removes preset and underlying .cube file
        libraryA.delete(id: imported.id)
        XCTAssertTrue(libraryA.importedPresets.isEmpty)
        XCTAssertNil(libraryA.preparedCube(for: imported.id))
    }

    private func averageRGB(_ image: UIImage) -> (r: Double, g: Double, b: Double) {
        guard let cg = image.cgImage else { return (0, 0, 0) }
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(bytes[0]), Double(bytes[1]), Double(bytes[2]))
    }
}
