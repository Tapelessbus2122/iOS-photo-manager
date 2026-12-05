import Foundation
import XCTest
@testable import PhotoForge

final class GearPlannerTests: XCTestCase {
    @MainActor
    func testCreateListFromTemplateToggleWeightsAndDuplicate() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("gear-planner-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let store = GearPlannerStore(storageURL: storageURL)
        let eventID = UUID()
        let template = GearKitTemplate.builtInTemplates[0]

        let created = store.createList(
            title: "Spa 24H",
            shootDate: Date(timeIntervalSince1970: 1_780_000_000),
            location: "Circuit de Spa-Francorchamps",
            linkedMotorsportEventID: eventID,
            fromTemplate: template
        )

        XCTAssertEqual(created.entries.count, template.entries.count)
        XCTAssertEqual(created.packedCount, 0)
        XCTAssertGreaterThan(created.unpackedEssentialCount, 0)
        XCTAssertGreaterThan(created.totalWeightGrams, 0)
        XCTAssertEqual(store.list(linkedToMotorsportEventID: eventID)?.id, created.id)

        let firstEssential = try XCTUnwrap(created.entries.first(where: \.isEssential))
        let initialUnpackedEssentials = created.unpackedEssentialCount
        store.togglePacked(entryID: firstEssential.id, in: created.id)

        let updated = try XCTUnwrap(store.lists.first(where: { $0.id == created.id }))
        XCTAssertEqual(updated.packedCount, 1)
        XCTAssertEqual(updated.unpackedEssentialCount, initialUnpackedEssentials - 1)
        XCTAssertEqual(updated.packedWeightGrams, firstEssential.totalWeightGrams)

        // Duplicating resets all packed states
        let duplicate = try XCTUnwrap(store.duplicateList(created.id, newTitle: "Monza"))
        XCTAssertEqual(duplicate.title, "Monza")
        XCTAssertEqual(duplicate.packedCount, 0)
        XCTAssertEqual(duplicate.entries.count, updated.entries.count)

        // Reload from disk verifies persistence
        let reloaded = GearPlannerStore(storageURL: storageURL)
        XCTAssertEqual(reloaded.lists.count, 2)
        XCTAssertEqual(reloaded.list(linkedToMotorsportEventID: eventID)?.packedCount, 1)

        // Reset packing state
        reloaded.resetPackingState(listID: created.id)
        XCTAssertEqual(reloaded.list(linkedToMotorsportEventID: eventID)?.packedCount, 0)
    }

    @MainActor
    func testInventoryAndPortableExportImportRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gear-io-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceStore = GearPlannerStore(storageURL: dir.appendingPathComponent("source.json"))
        let body = GearItem(name: "Sony A1 II", category: .cameraBody, defaultQuantity: 1, weightGrams: 743, isEssential: true)
        let lens = GearItem(name: "FE 70-200mm f/2.8 GM II", category: .lens, defaultQuantity: 1, weightGrams: 1045, isEssential: true)
        sourceStore.upsertInventoryItem(body)
        sourceStore.upsertInventoryItem(lens)

        let list = sourceStore.createList(
            title: "Track Kit",
            includeAllInventory: true,
            essentialsOnly: true
        )
        sourceStore.saveListAsTemplate(listID: list.id, name: "My Custom Kit")

        let exportedURL = try sourceStore.exportJSONFile()
        defer { try? FileManager.default.removeItem(at: exportedURL) }

        let targetStore = GearPlannerStore(storageURL: dir.appendingPathComponent("target.json"))
        let localOnly = GearItem(name: "Local Monopod", category: .support, isEssential: false)
        targetStore.upsertInventoryItem(localOnly)

        let summary = try targetStore.importJSONFile(from: exportedURL)
        XCTAssertEqual(summary.addedInventory, 2)
        XCTAssertEqual(summary.addedTemplates, 1)
        XCTAssertEqual(summary.addedLists, 1)
        XCTAssertEqual(targetStore.inventory.count, 3)
        XCTAssertTrue(targetStore.inventory.contains(where: { $0.id == localOnly.id }))

        // Importing the same snapshot again is idempotent
        let duplicateSummary = try targetStore.importJSONFile(from: exportedURL)
        XCTAssertEqual(duplicateSummary.addedInventory, 0)
        XCTAssertEqual(duplicateSummary.addedTemplates, 0)
        XCTAssertEqual(duplicateSummary.addedLists, 0)
    }

    func testGearSpecsFormattingAndSearchableText() {
        var cameraSpecs = GearSpecs()
        cameraSpecs.megapixels = 66.8
        cameraSpecs.burstRateFPS = 30
        cameraSpecs.mountSystem = "Sony E"
        cameraSpecs.sensorFormat = "Full-Frame"
        cameraSpecs.cardSlots = "Dual CFexpress Type A / SD UHS-II"
        cameraSpecs.batteryModel = "NP-SA100"
        cameraSpecs.stabilizationStops = 8.5
        cameraSpecs.releaseYear = 2026
        cameraSpecs.customSpecs = [
            GearCustomSpec(label: "Shutter", value: "Blackout-free electronic")
        ]

        XCTAssertFalse(cameraSpecs.isEmpty)
        let cameraChips = cameraSpecs.summaryChips(for: .cameraBody)
        XCTAssertTrue(cameraChips.contains("66.8 MP"))
        XCTAssertTrue(cameraChips.contains("30 fps"))
        XCTAssertTrue(cameraChips.contains("Sony E"))
        XCTAssertTrue(cameraChips.contains("Full-Frame"))
        let cameraRows = cameraSpecs.detailedRows(for: .cameraBody)
        XCTAssertTrue(cameraRows.contains(where: { $0.value == "NP-SA100" }))
        XCTAssertTrue(cameraRows.contains(where: { $0.label == "Shutter" && $0.value == "Blackout-free electronic" }))
        XCTAssertTrue(cameraSpecs.searchableText.localizedCaseInsensitiveContains("NP-SA100"))
        XCTAssertTrue(cameraSpecs.searchableText.localizedCaseInsensitiveContains("Blackout-free"))

        var primeSpecs = GearSpecs()
        primeSpecs.focalLengthMinMM = 50
        primeSpecs.maxApertureWide = 1.4
        primeSpecs.filterThreadMM = 67
        primeSpecs.opticalStabilization = false
        primeSpecs.minFocusDistanceMeters = 0.41
        XCTAssertEqual(primeSpecs.focalLengthDisplay, "50mm")
        XCTAssertEqual(primeSpecs.apertureDisplay, "f/1.4")

        var zoomSpecs = GearSpecs()
        zoomSpecs.focalLengthMinMM = 70
        zoomSpecs.focalLengthMaxMM = 200
        zoomSpecs.maxApertureWide = 4.5
        zoomSpecs.maxApertureTele = 5.6
        zoomSpecs.filterThreadMM = 77
        zoomSpecs.opticalStabilization = true
        XCTAssertEqual(zoomSpecs.focalLengthDisplay, "70–200mm")
        XCTAssertEqual(zoomSpecs.apertureDisplay, "f/4.5–5.6")
        let zoomChips = zoomSpecs.summaryChips(for: .lens)
        XCTAssertTrue(zoomChips.contains("70–200mm"))
        XCTAssertTrue(zoomChips.contains("f/4.5–5.6"))
        XCTAssertTrue(zoomChips.contains("OSS"))

        var cardSpecs = GearSpecs()
        cardSpecs.cardType = "CFexpress Type A"
        cardSpecs.capacityGB = 240
        cardSpecs.readSpeedMBs = 1800
        cardSpecs.writeSpeedMBs = 1700
        cardSpecs.speedClass = "CFexpress 4.0 · VPG400"
        cardSpecs.interfaceType = "PCIe 4.0"
        XCTAssertEqual(cardSpecs.capacityDisplay, "240 GB")
        let cardChips = cardSpecs.summaryChips(for: .memoryCards)
        XCTAssertTrue(cardChips.contains("CFexpress Type A"))
        XCTAssertTrue(cardChips.contains("240 GB"))
        XCTAssertTrue(cardChips.contains("1800/1700 MB/s"))
        XCTAssertTrue(cardSpecs.detailedRows(for: .memoryCards).contains(where: { $0.value == "CFexpress 4.0 · VPG400" }))

        var powerBankSpecs = GearSpecs()
        powerBankSpecs.powerKind = .powerBank
        powerBankSpecs.batteryType = "USB-C PD"
        powerBankSpecs.capacityMAh = 25000
        powerBankSpecs.energyCapacityWh = 92.5
        powerBankSpecs.voltageV = 20.0
        powerBankSpecs.maxOutputWatts = 100
        let powerChips = powerBankSpecs.summaryChips(for: .power)
        XCTAssertTrue(powerChips.contains("Power Bank"))
        XCTAssertTrue(powerChips.contains("25000 mAh"))
        XCTAssertTrue(powerChips.contains("92.5 Wh"))
        XCTAssertTrue(powerChips.contains("100 W"))
        XCTAssertTrue(powerBankSpecs.searchableText.localizedCaseInsensitiveContains("92.5"))
    }

    @MainActor
    func testDefaultSonyGearDatabaseCoverageAndUniqueness() {
        let entries = SonyGearDatabase.allEntries
        XCTAssertFalse(entries.isEmpty)
        XCTAssertEqual(SonyGearDatabase.byID.count, entries.count)
        XCTAssertEqual(
            SonyGearDatabase.deterministicUUID(seed: "ILCE-7"),
            SonyGearDatabase.deterministicUUID(seed: "ILCE-7")
        )
        XCTAssertNotEqual(
            SonyGearDatabase.deterministicUUID(seed: "ILCE-7"),
            SonyGearDatabase.deterministicUUID(seed: "ILCE-7RM6")
        )

        let modelCodes = Set(entries.map(\.modelCode))
        let expectedCameras = ["ILCE-7", "ILCE-7M5", "ILCE-7RM6", "ILCE-1M2", "ILME-FX5", "ILCE-6700", "ZV-E10M2"]
        for code in expectedCameras {
            XCTAssertTrue(modelCodes.contains(code), "Missing Sony camera \(code)")
        }

        let expectedLenses = ["SEL70200GM2", "SEL50150GM", "SEL400800G", "SEL100400MC", "SEL11F18"]
        for code in expectedLenses {
            XCTAssertTrue(modelCodes.contains(code), "Missing Sony lens \(code)")
        }

        let expectedBatteries = ["NP-FZ100", "NP-SA100", "NP-FW50"]
        for code in expectedBatteries {
            XCTAssertTrue(modelCodes.contains(code), "Missing Sony battery \(code)")
        }

        let expectedCards = ["CEA-G240T", "SF-G128T"]
        for code in expectedCards {
            XCTAssertTrue(modelCodes.contains(code), "Missing Sony memory card \(code)")
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = GearPlannerStore(storageURL: tempDir.appendingPathComponent("gear-planner.json"))
        XCTAssertEqual(store.catalogEntries.count, entries.count)
    }

    @MainActor
    func testEditableDatabaseOverridesResetCustomEntriesAndLockerTransfer() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storageURL = tempDir.appendingPathComponent("gear-planner.json")
        let store = GearPlannerStore(storageURL: storageURL)

        let a7r6 = try XCTUnwrap(store.catalogEntries.first(where: { $0.modelCode == "ILCE-7RM6" }))
        XCTAssertTrue(store.isBuiltInCatalogEntry(a7r6.id))
        XCTAssertFalse(store.isModifiedBuiltInCatalogEntry(a7r6.id))
        let originalMP = a7r6.specs.megapixels

        var editedA7R6 = a7r6
        editedA7R6.specs.megapixels = 68.0
        editedA7R6.notes = "Custom studio setup"
        store.upsertCatalogEntry(editedA7R6)
        XCTAssertTrue(store.isModifiedBuiltInCatalogEntry(a7r6.id))

        let reloaded = GearPlannerStore(storageURL: storageURL)
        let reloadedA7R6 = try XCTUnwrap(reloaded.catalogEntries.first(where: { $0.id == a7r6.id }))
        XCTAssertEqual(reloadedA7R6.specs.megapixels, 68.0)
        XCTAssertEqual(reloadedA7R6.notes, "Custom studio setup")

        reloaded.resetBuiltInCatalogEntry(id: a7r6.id)
        XCTAssertFalse(reloaded.isModifiedBuiltInCatalogEntry(a7r6.id))
        XCTAssertEqual(reloaded.catalogEntries.first(where: { $0.id == a7r6.id })?.specs.megapixels, originalMP)

        reloaded.deleteCatalogEntry(id: a7r6.id)
        XCTAssertFalse(reloaded.catalogEntries.contains(where: { $0.id == a7r6.id }))

        reloaded.restoreAllBuiltInCatalogEntries()
        XCTAssertTrue(reloaded.catalogEntries.contains(where: { $0.id == a7r6.id }))

        var bankSpecs = GearSpecs()
        bankSpecs.powerKind = .powerBank
        bankSpecs.batteryType = "USB-C PD"
        bankSpecs.capacityMAh = 27650
        bankSpecs.energyCapacityWh = 99.9
        bankSpecs.maxOutputWatts = 140
        let customBank = GearCatalogEntry(
            brand: "Anker",
            name: "Anker Prime 27,650mAh",
            modelCode: "A1340",
            series: "Custom Power",
            category: .power,
            weightGrams: 667,
            notes: "Airline-safe 99.9 Wh pack",
            specs: bankSpecs
        )
        reloaded.upsertCatalogEntry(customBank)
        XCTAssertFalse(reloaded.isBuiltInCatalogEntry(customBank.id))

        let exportedURL = try reloaded.exportJSONFile()
        defer { try? FileManager.default.removeItem(at: exportedURL) }
        let targetStore = GearPlannerStore(storageURL: tempDir.appendingPathComponent("target.json"))
        let importSummary = try targetStore.importJSONFile(from: exportedURL)
        XCTAssertEqual(importSummary.addedCatalogEntries, 1)
        XCTAssertTrue(targetStore.catalogEntries.contains(where: { $0.id == customBank.id }))

        let restorableA7R6 = try XCTUnwrap(reloaded.catalogEntries.first(where: { $0.modelCode == "ILCE-7RM6" }))
        let cardEntry = try XCTUnwrap(reloaded.catalogEntries.first(where: { $0.modelCode == "CEA-G240T" }))
        let lockerA7R6 = reloaded.addCatalogEntryToInventory(restorableA7R6, quantity: 1, isEssential: true)
        _ = reloaded.addCatalogEntryToInventory(customBank, quantity: 1, isEssential: false)
        XCTAssertTrue(reloaded.inventoryContains(catalogID: restorableA7R6.id))
        XCTAssertEqual(lockerA7R6.specs.megapixels, originalMP)

        let list = reloaded.createList(title: "Trackside Kit", includeAllInventory: true)
        reloaded.addCatalogEntry(cardEntry, to: list.id, quantity: 2, isEssential: true)

        let updatedList = try XCTUnwrap(reloaded.lists.first(where: { $0.id == list.id }))
        XCTAssertEqual(updatedList.totalEnergyWh, 99.9, accuracy: 0.01)
        XCTAssertEqual(updatedList.totalCardCapacityGB, 480)
    }

    @MainActor
    func testBackwardCompatibleV1SnapshotDecoding() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let legacyItemID = UUID()
        let legacyEntryID = UUID()
        let legacyListID = UUID()
        let legacyJSON = """
        {
          "inventory": [
            {
              "id": "\(legacyItemID.uuidString)",
              "name": "Legacy Body",
              "category": "cameraBody",
              "defaultQuantity": 1,
              "weightGrams": 650,
              "notes": "Old snapshot item",
              "isEssential": true
            }
          ],
          "customTemplates": [],
          "lists": [
            {
              "id": "\(legacyListID.uuidString)",
              "title": "Legacy List",
              "shootDate": "2025-05-01T08:00:00Z",
              "location": "",
              "notes": "",
              "entries": [
                {
                  "id": "\(legacyEntryID.uuidString)",
                  "gearItemID": "\(legacyItemID.uuidString)",
                  "name": "Legacy Body",
                  "category": "cameraBody",
                  "quantity": 1,
                  "weightGrams": 650,
                  "notes": "",
                  "isEssential": true,
                  "isPacked": false
                }
              ],
              "createdAt": "2025-05-01T08:00:00Z",
              "updatedAt": "2025-05-01T08:00:00Z"
            }
          ]
        }
        """
        let v1URL = tempDir.appendingPathComponent("v1-gear-planner.json")
        try XCTUnwrap(legacyJSON.data(using: .utf8)).write(to: v1URL)

        let store = GearPlannerStore(storageURL: v1URL)
        XCTAssertEqual(store.inventory.count, 1)
        XCTAssertEqual(store.inventory.first?.name, "Legacy Body")
        XCTAssertTrue(store.inventory.first?.specs.isEmpty == true)
        XCTAssertEqual(store.lists.count, 1)
        XCTAssertEqual(store.lists.first?.entries.count, 1)
        XCTAssertTrue(store.lists.first?.entries.first?.specs.isEmpty == true)
        XCTAssertEqual(store.catalogEntries.count, SonyGearDatabase.allEntries.count)
    }
}
