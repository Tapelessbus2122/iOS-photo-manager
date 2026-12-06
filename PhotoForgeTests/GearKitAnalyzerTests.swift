import Foundation
import XCTest
@testable import PhotoForge

final class GearKitAnalyzerTests: XCTestCase {
    func testCompatibilityChecksAndShotCapacityAndWeightLimit() {
        let a9iii = GearChecklistEntry(
            name: "Sony Alpha 9 III",
            category: .cameraBody,
            quantity: 1,
            weightGrams: 702,
            isEssential: true,
            brand: "Sony",
            specs: GearSpecs(
                megapixels: 24.6,
                burstRateFPS: 120,
                mountSystem: "Sony E",
                sensorFormat: "Full-Frame",
                cardSlots: "Dual CFexpress Type A / SD UHS-II",
                batteryModel: "NP-FZ100"
            )
        )

        let wrongBattery = GearChecklistEntry(
            name: "NP-FW50 Battery",
            category: .power,
            quantity: 2,
            weightGrams: 57,
            brand: "Sony",
            specs: GearSpecs(powerKind: .cameraBattery, batteryType: "NP-FW50", capacityMAh: 1020, energyCapacityWh: 7.3)
        )

        let mismatchedMountLens = GearChecklistEntry(
            name: "Canon RF 70-200mm f/2.8",
            category: .lens,
            quantity: 1,
            weightGrams: 1070,
            brand: "Canon",
            specs: GearSpecs(mountSystem: "Canon RF", sensorFormat: "Full-Frame", focalLengthMinMM: 70, focalLengthMaxMM: 200)
        )

        let apscSonyLens = GearChecklistEntry(
            name: "Sigma 18-50mm f/2.8 DC DN",
            category: .lens,
            quantity: 1,
            weightGrams: 290,
            brand: "Sigma",
            specs: GearSpecs(mountSystem: "Sony E", sensorFormat: "APS-C", focalLengthMinMM: 18, focalLengthMaxMM: 50)
        )

        let cfBCard = GearChecklistEntry(
            name: "Lexar 1TB CFexpress Type B",
            category: .memoryCards,
            quantity: 1,
            weightGrams: 8,
            brand: "Lexar",
            specs: GearSpecs(cardType: "CFexpress Type B", capacityGB: 1000, readSpeedMBs: 3500, writeSpeedMBs: 3000)
        )

        let slowSDCard = GearChecklistEntry(
            name: "Slow UHS-I 128GB SDXC",
            category: .memoryCards,
            quantity: 1,
            weightGrams: 2,
            brand: "SanDisk",
            specs: GearSpecs(cardType: "SDXC UHS-I", capacityGB: 128, readSpeedMBs: 170, writeSpeedMBs: 80, speedClass: "UHS-I · V30")
        )

        let sdReaderOnly = GearChecklistEntry(
            name: "PGYTECH CreateMate SD",
            category: .storage,
            quantity: 1,
            weightGrams: 133,
            brand: "PGYTECH",
            specs: GearSpecs(cardType: "SD UHS-II / microSD UHS-II", interfaceType: "USB-C 3.2 Gen 2")
        )

        let over160WhBank = GearChecklistEntry(
            name: "Studio 200Wh Power Station",
            category: .power,
            quantity: 1,
            weightGrams: 1200,
            brand: "Anker",
            specs: GearSpecs(powerKind: .powerBank, energyCapacityWh: 200, maxOutputWatts: 140)
        )

        let between100And160WhBank = GearChecklistEntry(
            name: "Anker 120Wh Pack",
            category: .power,
            quantity: 1,
            weightGrams: 700,
            brand: "Anker",
            specs: GearSpecs(powerKind: .powerBank, energyCapacityWh: 120, maxOutputWatts: 100)
        )

        let list = GearPackingList(
            title: "Stress Test Kit",
            entries: [
                a9iii,
                wrongBattery,
                mismatchedMountLens,
                apscSonyLens,
                cfBCard,
                slowSDCard,
                sdReaderOnly,
                over160WhBank,
                between100And160WhBank
            ],
            maxBagWeightGrams: 2500
        )

        let report = GearKitAnalyzer.analyze(list: list)
        let titles = report.issues.map(\.title)

        XCTAssertTrue(report.criticalCount >= 3)
        XCTAssertTrue(titles.contains { $0.contains("Battery mismatch") })
        XCTAssertTrue(titles.contains { $0.contains("Mount mismatch: Canon RF 70-200mm f/2.8") })
        XCTAssertTrue(titles.contains { $0.contains("APS-C lens on Full-Frame body") })
        XCTAssertTrue(titles.contains { $0.contains("Card doesn't fit packed bodies") })
        XCTAssertTrue(titles.contains { $0.contains("Card speed bottleneck") })
        XCTAssertTrue(titles.contains { $0.contains("Over 160 Wh airline limit") })
        XCTAssertTrue(titles.contains { $0.contains("Over 100 Wh airline approval needed") })
        XCTAssertTrue(titles.contains { $0.contains("High combined battery energy") })
        XCTAssertTrue(titles.contains { $0.contains("Over bag weight limit") })

        // Shot capacity estimator checks monotonic progression
        let estimate = report.capacityEstimates.first
        XCTAssertNotNil(estimate)
        if let estimate {
            XCTAssertGreaterThan(estimate.losslessCompressedRAWShots, estimate.uncompressedRAWShots)
            XCTAssertGreaterThan(estimate.fineJPEGShots, estimate.losslessCompressedRAWShots)
            XCTAssertGreaterThan(estimate.heifShots, estimate.fineJPEGShots)
        }
    }

    func testOsmoActionBatteryAndCompatibleCleanKitHasZeroWarnings() throws {
        let osmo = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "DJI-OA4" })
        let extremeBattery = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "DJI-OA-EXTBATT" })
        let microSD = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "SAM-MSDULT-256" })
        let bank99 = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "ANK-737-24K" })

        let list = GearPackingList(
            title: "Clean Action Kit",
            entries: [
                GearChecklistEntry(from: osmo),
                GearChecklistEntry(from: extremeBattery, quantity: 2),
                GearChecklistEntry(from: microSD, quantity: 2),
                GearChecklistEntry(from: bank99),
            ],
            maxBagWeightGrams: 5000
        )

        let report = GearKitAnalyzer.analyze(list: list)
        XCTAssertTrue(report.isReadyWithoutAlerts, "Unexpected alerts: \(report.issues.map(\.title))")
    }

    @MainActor
    func testInsuranceCurrencyTotalsCSVExportAndLegacyDecode() throws {
        let legacyItemJSON = """
        {
          "id": "44444444-4444-4444-4444-444444444444",
          "name": "Legacy Body",
          "category": "cameraBody"
        }
        """
        let decodedItem = try JSONDecoder().decode(GearItem.self, from: Data(legacyItemJSON.utf8))
        XCTAssertEqual(decodedItem.serialNumber, "")
        XCTAssertEqual(decodedItem.currencyCode, "USD")
        XCTAssertEqual(decodedItem.totalInsuredValue, 0)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gear-insurance-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = GearPlannerStore(storageURL: url)
        store.upsertInventoryItem(GearItem(
            name: "Sony, \"A1 II\" Body",
            category: .cameraBody,
            defaultQuantity: 2,
            weightGrams: 743,
            notes: "Line1\nLine2",
            brand: "Sony",
            serialNumber: "SN-A1II-001",
            purchaseDate: Date(timeIntervalSince1970: 1_780_000_000),
            purchasePrice: 6500,
            currencyCode: "USD"
        ))
        store.upsertInventoryItem(GearItem(
            name: "FE 50mm f/1.2 GM",
            category: .lens,
            defaultQuantity: 1,
            weightGrams: 778,
            brand: "Sony",
            serialNumber: "SN-50GM-002",
            purchasePrice: 2100,
            currencyCode: "EUR"
        ))

        let totals = store.totalInsuredValueByCurrency
        XCTAssertEqual(totals.count, 2)
        XCTAssertEqual(totals.first?.currency, "USD")
        XCTAssertEqual(totals.first?.total ?? 0, 13000, accuracy: 0.01)

        let csvURL = try store.exportInsuranceCSV()
        defer { try? FileManager.default.removeItem(at: csvURL) }
        let csv = try String(contentsOf: csvURL, encoding: .utf8)
        XCTAssertTrue(csv.contains("Brand,Name,Category,Quantity,Serial Number,Purchase Date,Unit Price,Total Value,Currency,Weight (g),Specs,Notes"))
        XCTAssertTrue(csv.contains("\"Sony, \"\"A1 II\"\" Body\""))
        XCTAssertTrue(csv.contains("SN-A1II-001"))
        XCTAssertTrue(csv.contains("13000.00"))
    }
}
