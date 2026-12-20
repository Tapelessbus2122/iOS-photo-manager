import CryptoKit
import Foundation
import PDFKit
import UIKit
import XCTest
@testable import PhotoForge

final class V119FeatureTests: XCTestCase {

    // MARK: - 1. Smarter Burst Culling & Pick Plans

    func testVisionBurstScoringProfilesSoftBadgeAndPickPlan() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("v119-burst-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sharpURL = tempDir.appendingPathComponent("IMG_0001.jpg")
        let softURL = tempDir.appendingPathComponent("IMG_0002.jpg")
        try makeCheckerboardImageData(sharp: true).write(to: sharpURL)
        try makeCheckerboardImageData(sharp: false).write(to: softURL)

        let baseTime = Date(timeIntervalSince1970: 1_760_000_000)
        let inputs = [
            MotorsportBurstInput(id: "soft", url: softURL, captureDate: baseTime),
            MotorsportBurstInput(id: "sharp", url: sharpURL, captureDate: baseTime.addingTimeInterval(0.1))
        ]

        for profile in BurstScoringProfile.allCases {
            let groups = await MotorsportBurstAnalyzer.analyze(
                inputs,
                groupingInterval: 1.0,
                profile: profile
            )
            XCTAssertEqual(groups.count, 1, "Expected 1 burst for profile \(profile)")
            let group = try XCTUnwrap(groups.first)
            XCTAssertEqual(group.suggestedPhoto?.id, "sharp", "Sharp frame must rank #1 for \(profile)")

            let softScore = try XCTUnwrap(group.photos.first(where: { $0.id == "soft" }))
            let sharpScore = try XCTUnwrap(group.photos.first(where: { $0.id == "sharp" }))
            XCTAssertTrue(softScore.isAdvisorySoft, "Flat/blurry frame should be flagged Soft")
            XCTAssertFalse(sharpScore.isAdvisorySoft, "Crisp checkerboard frame should not be Soft")
            XCTAssertNotNil(sharpScore.subjectTargetKind)

            let singlePlan = group.pickPlan(profile: profile, winnerStarRating: 5, rejectNonWinners: false)
            XCTAssertEqual(singlePlan.winnerIDs, ["sharp"])
            XCTAssertEqual(singlePlan.nonWinnerIDs, ["soft"])
            XCTAssertFalse(singlePlan.rejectNonWinners)

            let batchPlan = MotorsportBurstGroup.batchPickPlan(groups: groups, profile: profile)
            XCTAssertEqual(batchPlan.burstCount, 1)
            XCTAssertEqual(batchPlan.winnerStarRating, 5)
            XCTAssertFalse(batchPlan.rejectNonWinners)
        }
    }

    // MARK: - 2. ASC MHL & CSV Offload Manifests + Verification

    @MainActor
    func testOffloadManifestASCMHLAndCSVCodecsAndVerifier() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("v119-manifest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let subFolder = tempRoot.appendingPathComponent("Day 1, Pit Lane", isDirectory: true)
        try FileManager.default.createDirectory(at: subFolder, withIntermediateDirectories: true)

        let fileAURL = subFolder.appendingPathComponent("A7R5_0001.ARW")
        let fileBURL = tempRoot.appendingPathComponent("B_TRACK.JPG")
        let payloadA = Data("Sony-RAW-Payload-A-12345".utf8)
        let payloadB = Data("JPEG-Payload-B-67890".utf8)
        try payloadA.write(to: fileAURL)
        try payloadB.write(to: fileBURL)

        let hashA = SHA256.hash(data: payloadA).map { String(format: "%02x", $0) }.joined()
        let hashB = SHA256.hash(data: payloadB).map { String(format: "%02x", $0) }.joined()
        let hashMissing = String(repeating: "a", count: 64)

        let now = Date(timeIntervalSince1970: 1_760_100_000)
        let manifest = OffloadManifest(
            createdAt: now,
            transferKind: .backup,
            sourceTitle: "CFexpress A",
            destinationTitle: "Field SSD",
            destinationRootPath: tempRoot.path,
            destinationLocationKind: "local",
            appVersion: "1.19.0",
            entries: [
                OffloadManifestEntry(
                    relativePath: "Day 1, Pit Lane/A7R5_0001.ARW",
                    sizeBytes: Int64(payloadA.count),
                    sha256: hashA,
                    fileModificationDate: now,
                    hashDate: now
                ),
                OffloadManifestEntry(
                    relativePath: "B_TRACK.JPG",
                    sizeBytes: Int64(payloadB.count),
                    sha256: hashB,
                    fileModificationDate: now,
                    hashDate: now
                )
            ]
        )

        // Clean verification on .local root
        let cleanReport = try await OffloadManifestVerifier.verify(
            entries: manifest.entries,
            againstRootLocation: .local,
            rootPath: tempRoot.path,
            manifestTitle: "Clean Offload"
        )
        XCTAssertTrue(cleanReport.isFullyVerified)
        XCTAssertEqual(cleanReport.matchedCount, 2)
        XCTAssertEqual(cleanReport.mismatchedCount, 0)
        XCTAssertEqual(cleanReport.missingCount, 0)

        // Round-trip ASC MHL v1.1 XML
        let mhlXML = OffloadManifestCodec.encodeASCMHL(manifest)
        XCTAssertTrue(mhlXML.contains("<hashlist version=\"1.1\">"))
        let parsedMHL = try OffloadManifestCodec.parse(data: Data(mhlXML.utf8), fileExtension: "mhl")
        XCTAssertEqual(parsedMHL.count, 2)
        XCTAssertEqual(parsedMHL[0].relativePath, "Day 1, Pit Lane/A7R5_0001.ARW")
        XCTAssertEqual(parsedMHL[0].sha256, hashA)
        XCTAssertEqual(parsedMHL[1].sizeBytes, Int64(payloadB.count))

        // Round-trip RFC-4180 CSV with comma in path
        let csvText = OffloadManifestCodec.encodeCSV(manifest)
        XCTAssertTrue(csvText.contains("\"Day 1, Pit Lane/A7R5_0001.ARW\""))
        let parsedCSV = try OffloadManifestCodec.parse(data: Data(csvText.utf8), fileExtension: "csv")
        XCTAssertEqual(parsedCSV.count, 2)
        XCTAssertEqual(parsedCSV[0].relativePath, "Day 1, Pit Lane/A7R5_0001.ARW")
        XCTAssertEqual(parsedCSV[0].sha256, hashA)

        // Corrupt file B and add a missing file entry
        try Data("CORRUPTED-B-00000000".utf8).write(to: fileBURL)
        let mixedEntries = manifest.entries + [
            OffloadManifestEntry(
                relativePath: "MISSING.ARW",
                sizeBytes: 100,
                sha256: hashMissing,
                fileModificationDate: nil,
                hashDate: now
            )
        ]
        let mixedReport = try await OffloadManifestVerifier.verify(
            entries: mixedEntries,
            againstRootLocation: .local,
            rootPath: tempRoot.path,
            manifestTitle: "Mixed Report"
        )
        XCTAssertFalse(mixedReport.isFullyVerified)
        XCTAssertEqual(mixedReport.matchedCount, 1)
        XCTAssertEqual(mixedReport.mismatchedCount, 1)
        XCTAssertEqual(mixedReport.missingCount, 1)
    }

    // MARK: - 3. Sony MakerNote Shutter Count & Locker Sync

    @MainActor
    func testSonyShutterCountDecipherContainersAndLockerHighWaterMark() throws {
        // Bijectivity of (p^3) mod 249 cipher
        for b in 0..<249 {
            let enc = UInt8((b * b * b) % 249)
            XCTAssertEqual(SonyShutterCountReader.decipherLUT[Int(enc)], UInt8(b))
        }
        for b in 249...255 {
            XCTAssertEqual(SonyShutterCountReader.decipherLUT[b], UInt8(b))
        }

        // Prefix boundary matching checks
        XCTAssertTrue(SonyShutterCountReader.modelAliasesMatch(exifModel: "ILCE-1", itemName: "Sony α1", modelCode: "ILCE-1"))
        XCTAssertFalse(SonyShutterCountReader.modelAliasesMatch(exifModel: "ILCE-1", itemName: "Sony α1 II", modelCode: "ILCE-1M2"))
        XCTAssertTrue(SonyShutterCountReader.modelAliasesMatch(exifModel: "ILCE-1M2", itemName: "Sony α1 II", modelCode: "ILCE-1M2"))
        XCTAssertFalse(SonyShutterCountReader.modelAliasesMatch(exifModel: "ZV-E1", itemName: "Sony ZV-E10", modelCode: "ZV-E10"))
        XCTAssertFalse(SonyShutterCountReader.modelAliasesMatch(exifModel: "ILCE-7", itemName: "Sony α7 IV", modelCode: "ILCE-7M4"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("v119-sony-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // TIFF / ARW container -> ILCE-7M4 @ 0x003a
        let arwURL = tempDir.appendingPathComponent("TEST_A7IV.ARW")
        try makeSyntheticSonyTIFF(model: "ILCE-7M4", serial: "SN-A7IV-01", tagID: 0x9050, shutterOffset: 0x003a, shutterCount: 14_250)
            .write(to: arwURL)
        let arwReading = try XCTUnwrap(SonyShutterCountReader.read(from: arwURL))
        XCTAssertEqual(arwReading.cameraModel, "ILCE-7M4")
        XCTAssertEqual(arwReading.serialNumber, "SN-A7IV-01")
        XCTAssertEqual(arwReading.shutterCount, 14_250)
        XCTAssertEqual(arwReading.sourceTag, "0x9050")

        // JPEG APP1 container -> ILCE-1M2 @ 0x000a
        let jpgURL = tempDir.appendingPathComponent("TEST_A1II.JPG")
        let jpgTiff = makeSyntheticSonyTIFF(model: "ILCE-1M2", serial: "SN-A1II-99", tagID: 0x9050, shutterOffset: 0x000a, shutterCount: 98_765)
        try wrapInJPEGAPP1(tiffData: jpgTiff).write(to: jpgURL)
        let jpgReading = try XCTUnwrap(SonyShutterCountReader.read(from: jpgURL))
        XCTAssertEqual(jpgReading.cameraModel, "ILCE-1M2")
        XCTAssertEqual(jpgReading.serialNumber, "SN-A1II-99")
        XCTAssertEqual(jpgReading.shutterCount, 98_765)

        // HEIF/HIF container -> ILCE-7M2 @ 0x0032
        let hifURL = tempDir.appendingPathComponent("TEST_A7M2.HIF")
        let hifTiff = makeSyntheticSonyTIFF(model: "ILCE-7M2", serial: "SN-7M2-42", tagID: 0x9050, shutterOffset: 0x0032, shutterCount: 3_104)
        try wrapInSyntheticHEIF(tiffData: hifTiff).write(to: hifURL)
        let hifReading = try XCTUnwrap(SonyShutterCountReader.read(from: hifURL))
        XCTAssertEqual(hifReading.cameraModel, "ILCE-7M2")
        XCTAssertEqual(hifReading.shutterCount, 3_104)

        // ILCE-6000 0x940F repeating cluster fallback
        let a6000URL = tempDir.appendingPathComponent("TEST_A6000.ARW")
        try makeSyntheticSonyTIFF(model: "ILCE-6000", serial: nil, tagID: 0x940F, shutterOffset: 0x0018, shutterCount: 5_520)
            .write(to: a6000URL)
        let a6000Reading = try XCTUnwrap(SonyShutterCountReader.read(from: a6000URL))
        XCTAssertEqual(a6000Reading.shutterCount, 5_520)
        XCTAssertEqual(a6000Reading.sourceTag, "0x940F")

        // GearPlannerStore high-water mark & dual-body ambiguity
        let store = GearPlannerStore(storageURL: tempDir.appendingPathComponent("gear.json"))
        let bodyA = GearItem(
            id: UUID(),
            name: "Sony α7 IV (A Cam)",
            category: .cameraBody,
            brand: "Sony",
            serialNumber: "SN-A7IV-01",
            shutterCount: 14_000
        )
        let bodyB = GearItem(
            id: UUID(),
            name: "Sony α7 IV (B Cam)",
            category: .cameraBody,
            brand: "Sony",
            serialNumber: "SN-A7IV-02",
            shutterCount: 4_000
        )
        store.upsertInventoryItem(bodyA)
        store.upsertInventoryItem(bodyB)

        // Lower count should NOT overwrite 14,000
        let staleUpdate = store.recordShutterCountReading(
            cameraModel: "ILCE-7M4",
            serialNumber: "SN-A7IV-01",
            shutterCount: 10_000
        )
        XCTAssertEqual(staleUpdate?.shutterCount, 14_000)

        // Higher count with matching serial updates ONLY bodyA
        let updatedA = store.recordShutterCountReading(
            cameraModel: "ILCE-7M4",
            serialNumber: "SN-A7IV-01",
            shutterCount: 14_250
        )
        XCTAssertEqual(updatedA?.id, bodyA.id)
        XCTAssertEqual(updatedA?.shutterCount, 14_250)
        XCTAssertEqual(store.inventory.first(where: { $0.id == bodyB.id })?.shutterCount, 4_000)

        // Missing serial with 2 bodies of same model returns nil instead of guessing
        let ambiguous = store.recordShutterCountReading(
            cameraModel: "ILCE-7M4",
            serialNumber: nil,
            shutterCount: 25_000
        )
        XCTAssertNil(ambiguous)
    }

    // MARK: - 4. Printable Carnet PDF & New GearKitAnalyzer Intelligence

    func testGearCarnetPDFExporterAndAnalyzerNewChecks() throws {
        let now = Date(timeIntervalSince1970: 1_760_200_000)
        let overdueDate = now.addingTimeInterval(-10 * 86_400)
        let upcomingDate = now.addingTimeInterval(5 * 86_400)

        let bodyID = UUID()
        let supportID = UUID()
        let items: [GearItem] = [
            GearItem(
                id: bodyID,
                name: "Sony α1",
                category: .cameraBody,
                defaultQuantity: 1,
                weightGrams: 737,
                brand: "Sony",
                specs: GearSpecs(mountSystem: "Sony E", cardSlots: "2× CFexpress A / SD UHS-II"),
                serialNumber: "CAM-A1-9988",
                purchaseDate: now.addingTimeInterval(-365 * 86_400),
                purchasePrice: 6499.00,
                currencyCode: "USD",
                firmwareVersion: "v3.00",
                shutterCount: 410_000,
                ratedShutterLife: 500_000,
                maintenanceLog: [
                    GearMaintenanceRecord(
                        date: now.addingTimeInterval(-180 * 86_400),
                        kind: .sensorClean,
                        summary: "Pre-season clean",
                        nextServiceDueDate: overdueDate
                    )
                ]
            ),
            GearItem(
                id: UUID(),
                name: "FE 70-200mm f/2.8 GM II",
                category: .lens,
                defaultQuantity: 1,
                weightGrams: 1045,
                brand: "Sony",
                specs: GearSpecs(mountSystem: "Sony E", filterThreadMM: 77),
                serialNumber: "LENS-70200-01",
                maintenanceLog: [
                    GearMaintenanceRecord(
                        date: now.addingTimeInterval(-90 * 86_400),
                        kind: .calibration,
                        summary: "Focus check",
                        nextServiceDueDate: upcomingDate
                    )
                ]
            ),
            GearItem(
                id: supportID,
                name: "Leofoto Ultralight Head",
                category: .support,
                defaultQuantity: 1,
                weightGrams: 400,
                brand: "Leofoto",
                specs: GearSpecs(maxLoadKg: 1.5)
            )
        ]

        // Carnet PDF generation & PDFKit text verification
        let pdfURL = try GearCarnetPDFExporter.export(items: items, generatedAt: now)
        defer { try? FileManager.default.removeItem(at: pdfURL) }
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        XCTAssertGreaterThanOrEqual(pdfDoc.pageCount, 1)
        let fullText = (0..<pdfDoc.pageCount)
            .compactMap { pdfDoc.page(at: $0)?.string }
            .joined(separator: "\n")
        XCTAssertTrue(fullText.contains("Carnet"))
        XCTAssertTrue(fullText.contains("CAM-A1-9988"))
        XCTAssertTrue(fullText.contains("FW: v3.00"))
        XCTAssertTrue(fullText.contains("Shots: 410000"))

        // Analyzer checks: Filter mismatch (82mm filter on 77mm lens without step-up),
        // Support overload (0.737 + 1.045 = 1.782 kg > 1.5 kg),
        // Overdue maintenance (sensor clean), Upcoming maintenance (calibration), High shutter (82%)
        let entriesWithMismatch: [GearChecklistEntry] = items.map { GearChecklistEntry(from: $0) } + [
            GearChecklistEntry(
                name: "PolarPro PMVND II 82mm",
                category: .accessories,
                weightGrams: 55,
                specs: GearSpecs(filterThreadMM: 82)
            )
        ]
        let listMismatch = GearPackingList(title: "Race Kit", entries: entriesWithMismatch)
        let report1 = GearKitAnalyzer.analyze(list: listMismatch, inventory: items, now: now)

        XCTAssertTrue(report1.issues.contains { $0.severity == .warning && $0.title.contains("Filter size mismatch") })
        XCTAssertTrue(report1.issues.contains { $0.severity == .warning && $0.title.contains("Support load exceeded") })
        XCTAssertTrue(report1.issues.contains { $0.severity == .warning && $0.title.contains("Maintenance overdue") })
        XCTAssertTrue(report1.issues.contains { $0.severity == .info && $0.title.contains("Upcoming maintenance") })
        XCTAssertTrue(report1.issues.contains { $0.severity == .info && $0.title.contains("High shutter count") })

        // Adding step-up ring resolves filter mismatch warning; past rated life triggers warning
        let stepUp = GearChecklistEntry(
            name: "K&F Concept 18-Piece Filter Step-Up Ring Kit",
            category: .accessories,
            weightGrams: 141,
            specs: GearSpecs(interfaceType: "Step-Up 37->82mm")
        )
        let resolvedList = GearPackingList(title: "Race Kit + Step-Up", entries: entriesWithMismatch + [stepUp])
        var tiredBody = items[0]
        tiredBody.shutterCount = 520_000
        let report2 = GearKitAnalyzer.analyze(list: resolvedList, inventory: [tiredBody, items[1], items[2]], now: now)

        XCTAssertFalse(report2.issues.contains { $0.title.contains("Filter size mismatch") })
        XCTAssertTrue(report2.issues.contains { $0.severity == .warning && $0.title.contains("Shutter past rated life") })
    }

    // MARK: - Synthetic Test Asset Helpers

    private func makeCheckerboardImageData(sharp: Bool) -> Data {
        let width = 320
        let height = 240
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor(white: 0.45, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

            if sharp {
                let tile = 8
                for y in stride(from: 64, to: 176, by: tile) {
                    for x in stride(from: 96, to: 224, by: tile) {
                        let even = ((x / tile) + (y / tile)).isMultiple(of: 2)
                        (even ? UIColor(white: 0.85, alpha: 1) : UIColor(white: 0.15, alpha: 1)).setFill()
                        ctx.fill(CGRect(x: x, y: y, width: tile, height: tile))
                    }
                }
            }
        }
        return image.jpegData(compressionQuality: 0.92) ?? Data()
    }

    private func makeSyntheticSonyTIFF(
        model: String,
        serial: String?,
        tagID: UInt16,
        shutterOffset: Int,
        shutterCount: UInt32
    ) -> Data {
        var bytes = Data()
        func appendUInt16(_ v: UInt16) {
            bytes.append(UInt8(v & 0xFF))
            bytes.append(UInt8((v >> 8) & 0xFF))
        }
        func appendUInt32(_ v: UInt32) {
            bytes.append(UInt8(v & 0xFF))
            bytes.append(UInt8((v >> 8) & 0xFF))
            bytes.append(UInt8((v >> 16) & 0xFF))
            bytes.append(UInt8((v >> 24) & 0xFF))
        }
        func padTo(_ offset: Int) {
            while bytes.count < offset { bytes.append(0) }
        }

        // TIFF Header ("II*\0", IFD0 at 8)
        bytes.append(contentsOf: [0x49, 0x49, 0x2A, 0x00])
        appendUInt32(8)

        let makeOffset = 100
        let modelOffset = 120
        let exifIFDOffset = 160
        let serialOffset = 220
        let mnStart = 260
        let mnPayloadOffset = 320

        let makeData = Data("SONY\0".utf8)
        let modelData = Data((model + "\0").utf8)
        let serialData = serial.map { Data(($0 + "\0").utf8) }

        // IFD0: 3 entries (0x010F Make, 0x0110 Model, 0x8769 ExifIFD)
        appendUInt16(3)
        // Make
        appendUInt16(0x010F); appendUInt16(2); appendUInt32(UInt32(makeData.count)); appendUInt32(UInt32(makeOffset))
        // Model
        appendUInt16(0x0110); appendUInt16(2); appendUInt32(UInt32(modelData.count)); appendUInt32(UInt32(modelOffset))
        // Exif IFD Pointer
        appendUInt16(0x8769); appendUInt16(4); appendUInt32(1); appendUInt32(UInt32(exifIFDOffset))
        appendUInt32(0)

        padTo(makeOffset); bytes.append(makeData)
        padTo(modelOffset); bytes.append(modelData)

        // Exif IFD: MakerNote (0x927C) + optional BodySerialNumber (0xA431)
        var mnPlain = [UInt8](repeating: 0, count: 128)
        let b0 = UInt8(shutterCount & 0xFF)
        let b1 = UInt8((shutterCount >> 8) & 0xFF)
        let b2 = UInt8((shutterCount >> 16) & 0xFF)
        let b3 = UInt8((shutterCount >> 24) & 0xFF)
        mnPlain[shutterOffset] = b0
        mnPlain[shutterOffset + 1] = b1
        mnPlain[shutterOffset + 2] = b2
        mnPlain[shutterOffset + 3] = b3
        if tagID == 0x940F {
            mnPlain[shutterOffset + 16] = b0
            mnPlain[shutterOffset + 17] = b1
            mnPlain[shutterOffset + 18] = b2
            mnPlain[shutterOffset + 19] = b3
        }
        let mnEncrypted = mnPlain.map { plain -> UInt8 in
            let p = Int(plain)
            return p < 249 ? UInt8((p * p * p) % 249) : plain
        }
        let totalMNLength = (mnPayloadOffset - mnStart) + mnEncrypted.count

        padTo(exifIFDOffset)
        let exifCount: UInt16 = serialData == nil ? 1 : 2
        appendUInt16(exifCount)
        appendUInt16(0x927C); appendUInt16(7); appendUInt32(UInt32(totalMNLength)); appendUInt32(UInt32(mnStart))
        if let serialData {
            appendUInt16(0xA431); appendUInt16(2); appendUInt32(UInt32(serialData.count)); appendUInt32(UInt32(serialOffset))
        }
        appendUInt32(0)

        if let serialData {
            padTo(serialOffset); bytes.append(serialData)
        }

        // MakerNote: "SONY DSC \0\0\0" + 1 IFD entry
        padTo(mnStart)
        bytes.append(contentsOf: "SONY DSC \0\0\0".utf8)
        appendUInt16(1)
        appendUInt16(tagID); appendUInt16(7); appendUInt32(UInt32(mnEncrypted.count)); appendUInt32(UInt32(mnPayloadOffset))
        appendUInt32(0)

        padTo(mnPayloadOffset)
        bytes.append(contentsOf: mnEncrypted)
        return bytes
    }

    private func wrapInJPEGAPP1(tiffData: Data) -> Data {
        var jpeg = Data([0xFF, 0xD8, 0xFF, 0xE1])
        let segmentPayload = Data("Exif\0\0".utf8) + tiffData
        let segLen = UInt16(segmentPayload.count + 2)
        jpeg.append(UInt8((segLen >> 8) & 0xFF))
        jpeg.append(UInt8(segLen & 0xFF))
        jpeg.append(segmentPayload)
        jpeg.append(contentsOf: [0xFF, 0xD9])
        return jpeg
    }

    private func wrapInSyntheticHEIF(tiffData: Data) -> Data {
        var data = Data([0x00, 0x00, 0x00, 0x18])
        data.append(contentsOf: "ftypheic\0\0\0\0mif1heic".utf8)
        data.append(contentsOf: "Exif\0\0".utf8)
        data.append(tiffData)
        return data
    }
}
