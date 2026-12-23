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

    @MainActor
    func testSyncedSnapshotMergesGearChecklistEditsAndDeletions() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("gear-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = GearPlannerStore(storageURL: directory.appendingPathComponent("source.json"))
        let target = GearPlannerStore(storageURL: directory.appendingPathComponent("target.json"))
        let item = GearItem(name: "Sony A1", category: .cameraBody, isEssential: true)
        source.upsertInventoryItem(item)
        let list = source.createList(title: "Race Weekend", includeAllInventory: true)
        _ = source.saveListAsTemplate(listID: list.id, name: "Race Kit")

        let initial = target.mergeSyncedSnapshot(source.currentSnapshot(), changes: [])
        XCTAssertEqual(initial.addedInventory, 1)
        XCTAssertEqual(initial.addedLists, 1)
        XCTAssertEqual(initial.addedTemplates, 1)

        var editedItem = try XCTUnwrap(source.inventory.first)
        editedItem.name = "Sony A1 II"
        editedItem.serialNumber = "SN-123"
        source.upsertInventoryItem(editedItem)
        let firstEntry = try XCTUnwrap(source.lists.first?.entries.first)
        source.togglePacked(entryID: firstEntry.id, in: list.id)
        let editedSnapshot = source.currentSnapshot()

        _ = target.mergeSyncedSnapshot(editedSnapshot, changes: [])
        XCTAssertEqual(target.inventory.first?.name, "Sony A1 II")
        XCTAssertEqual(target.inventory.first?.serialNumber, "SN-123")
        XCTAssertEqual(target.lists.first?.packedCount, 1)

        source.deleteInventoryItem(id: item.id)
        source.deleteList(id: list.id)
        source.deleteCustomTemplate(id: try XCTUnwrap(source.customTemplates.first).id)

        let deletedAt = Date().addingTimeInterval(60)
        func deletion(_ prefix: String, _ id: UUID) -> SyncChangeRecord {
            SyncChangeRecord(
                clock: HybridLogicalClock(
                    physicalMillis: Int64((deletedAt.timeIntervalSince1970 * 1000).rounded()),
                    logicalCounter: 0,
                    deviceID: "source-device"
                ),
                entityKind: .gearPlanner,
                entityKey: "\(prefix)/\(id.uuidString)",
                isDelete: true
            )
        }
        let templateID = try XCTUnwrap(editedSnapshot.customTemplates.first).id
        let deletions = [
            deletion("inventory", item.id),
            deletion("list", list.id),
            deletion("template", templateID)
        ]

        _ = target.mergeSyncedSnapshot(editedSnapshot, changes: deletions)
        XCTAssertTrue(target.inventory.isEmpty)
        XCTAssertTrue(target.lists.isEmpty)
        XCTAssertTrue(target.customTemplates.isEmpty, "Stale snapshots must not resurrect deleted gear or checklists")

        let recreatedClock = HybridLogicalClock(
            physicalMillis: Int64((deletedAt.addingTimeInterval(60).timeIntervalSince1970 * 1000).rounded()),
            logicalCounter: 0,
            deviceID: "source-device"
        )
        var recreatedItem = editedItem
        recreatedItem.updatedAt = deletedAt.addingTimeInterval(60)
        recreatedItem.syncClock = recreatedClock
        var recreatedList = try XCTUnwrap(editedSnapshot.lists.first)
        recreatedList.updatedAt = deletedAt.addingTimeInterval(60)
        recreatedList.syncClock = recreatedClock
        let recreatedSnapshot = GearPlannerSnapshot(
            inventory: [recreatedItem],
            lists: [recreatedList]
        )
        _ = target.mergeSyncedSnapshot(recreatedSnapshot, changes: deletions)
        XCTAssertEqual(target.inventory.first?.name, "Sony A1 II")
        XCTAssertEqual(target.lists.first?.packedCount, 1)
    }

    @MainActor
    func testBuiltInCatalogEditResetDeleteAndRestoreSync() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("gear-catalog-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = GearPlannerStore(storageURL: directory.appendingPathComponent("source.json"))
        let target = GearPlannerStore(storageURL: directory.appendingPathComponent("target.json"))
        let base = try XCTUnwrap(BuiltInGearDatabase.allEntries.first)
        var edited = base
        edited.name = "Edited Built-In"
        edited.updatedAt = Date()
        source.upsertCatalogEntry(edited)
        let editedSnapshot = source.currentSnapshot()

        _ = target.mergeSyncedSnapshot(editedSnapshot, changes: [])
        XCTAssertEqual(target.catalogOverrides[base.id]?.name, "Edited Built-In")

        source.resetBuiltInCatalogEntry(id: base.id)
        _ = target.mergeSyncedSnapshot(source.currentSnapshot(), changes: [])
        XCTAssertNil(target.catalogOverrides[base.id], "Reset must beat an older edited override")
        XCTAssertTrue(target.catalogEntries.contains(where: { $0.id == base.id }))

        source.deleteCatalogEntry(id: base.id)
        _ = target.mergeSyncedSnapshot(source.currentSnapshot(), changes: [])
        XCTAssertTrue(target.deletedBuiltInCatalogIDs.contains(base.id))
        XCTAssertFalse(target.catalogEntries.contains(where: { $0.id == base.id }))

        source.restoreAllBuiltInCatalogEntries()
        _ = target.mergeSyncedSnapshot(source.currentSnapshot(), changes: [])
        XCTAssertFalse(target.deletedBuiltInCatalogIDs.contains(base.id))
        XCTAssertTrue(target.catalogEntries.contains(where: { $0.id == base.id }))

        _ = target.mergeSyncedSnapshot(editedSnapshot, changes: [])
        XCTAssertNil(target.catalogOverrides[base.id], "A stale snapshot must not undo the later restore")
    }

    @MainActor
    func testManualGearImportSurvivesOlderDeletionTombstone() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("gear-manual-restore-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let itemID = UUID()
        let staleDate = Date(timeIntervalSince1970: 1_000)
        let staleItem = GearItem(
            id: itemID,
            name: "Restored Camera",
            category: .cameraBody,
            updatedAt: staleDate,
            syncClock: HybridLogicalClock(
                physicalMillis: 1_000_000,
                logicalCounter: 0,
                deviceID: "old-device"
            )
        )
        let exported = GearPlannerSnapshot(inventory: [staleItem])
        let oldDeletion = SyncChangeRecord(
            clock: HybridLogicalClock(
                physicalMillis: 2_000_000,
                logicalCounter: 0,
                deviceID: "old-device"
            ),
            entityKind: .gearPlanner,
            entityKey: "inventory/\(itemID.uuidString)",
            isDelete: true
        )

        let store = GearPlannerStore(storageURL: storageURL)
        XCTAssertEqual(store.importSnapshot(exported).addedInventory, 1)
        let restored = try XCTUnwrap(store.inventory.first)
        XCTAssertNotEqual(restored.syncClock, staleItem.syncClock)
        XCTAssertGreaterThan(restored.updatedAt, staleDate)

        _ = store.mergeSyncedSnapshot(exported, changes: [oldDeletion])
        XCTAssertEqual(store.inventory.map(\.id), [itemID], "Manual restoration must not be deleted again by an older tombstone")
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

        let builtInEntries = BuiltInGearDatabase.allEntries
        XCTAssertEqual(BuiltInGearDatabase.byID.count, builtInEntries.count)
        XCTAssertGreaterThan(builtInEntries.count, entries.count)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = GearPlannerStore(storageURL: tempDir.appendingPathComponent("gear-planner.json"))
        XCTAssertEqual(store.catalogEntries.count, builtInEntries.count)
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
        XCTAssertEqual(store.catalogEntries.count, BuiltInGearDatabase.allEntries.count)
    }

    @MainActor
    func testThirdPartyReadersLensesAndIPadsDatabase() throws {
        let entries = BuiltInGearDatabase.allEntries
        XCTAssertEqual(
            entries.count,
            SonyGearDatabase.allEntries.count
                + ThirdPartyGearDatabase.allEntries.count
                + ExtendedGearDatabase.allEntries.count
                + FieldAndStudioGearDatabase.allEntries.count
                + ProFieldGearDatabase.allEntries.count
                + ExtraFieldGearDatabase.allEntries.count
        )
        XCTAssertEqual(ExtendedGearDatabase.allEntries.count, 154)
        XCTAssertEqual(FieldAndStudioGearDatabase.allEntries.count, 154)
        XCTAssertEqual(ProFieldGearDatabase.allEntries.count, 119)
        XCTAssertEqual(ExtraFieldGearDatabase.allEntries.count, 44)
        XCTAssertEqual(ExtraFieldGearDatabase.wirelessAudio.filter { $0.category == .audio }.count, 12)
        XCTAssertTrue(ExtraFieldGearDatabase.extraPowerBanks.allSatisfy { $0.category == .power && ($0.specs.energyCapacityWh ?? 0) <= 160 })
        XCTAssertEqual(entries.count, 817)
        XCTAssertEqual(BuiltInGearDatabase.byID.count, entries.count)
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)

        let modelCodes = entries.map(\.modelCode).filter { !$0.isEmpty }
        XCTAssertEqual(Set(modelCodes).count, modelCodes.count)
        let byModelCode = Dictionary(uniqueKeysWithValues: entries.compactMap { entry -> (String, GearCatalogEntry)? in
            guard !entry.modelCode.isEmpty else { return nil }
            return (entry.modelCode, entry)
        })

        // 1. PGYTECH CreateMate card readers
        let readers = ThirdPartyGearDatabase.pgytechReaders
        XCTAssertEqual(readers.count, 4)
        for reader in readers {
            XCTAssertEqual(reader.category, .storage)
            XCTAssertEqual(reader.brand, "PGYTECH")
            XCTAssertFalse(reader.specs.cardType.isEmpty)
            XCTAssertFalse(reader.specs.interfaceType.isEmpty)
        }
        for code in ["P-GM-163", "P-GM-393", "P-GM-164", "P-GM-167"] {
            XCTAssertEqual(byModelCode[code]?.category, .storage, "Missing PGYTECH CreateMate \(code)")
        }

        // 2. Tamron Sony E-mount lenses
        let tamronLenses = ThirdPartyGearDatabase.tamronEMountLenses
        XCTAssertEqual(tamronLenses.count, 26)
        for lens in tamronLenses {
            XCTAssertEqual(lens.category, .lens)
            XCTAssertEqual(lens.brand, "Tamron")
            XCTAssertEqual(lens.specs.mountSystem, "Sony E")
        }
        for code in ["A058", "A063", "A064", "A065", "A075", "A078", "A084", "B070", "B091"] {
            XCTAssertEqual(byModelCode[code]?.brand, "Tamron", "Missing Tamron E-mount lens \(code)")
        }

        // 3. Sigma Sony E-mount lenses
        let sigmaLenses = ThirdPartyGearDatabase.sigmaEMountLenses
        XCTAssertEqual(sigmaLenses.count, 51)
        for lens in sigmaLenses {
            XCTAssertEqual(lens.category, .lens)
            XCTAssertEqual(lens.brand, "Sigma")
            XCTAssertEqual(lens.specs.mountSystem, "Sony E")
        }
        for code in ["SIG-2470A2", "SIG-35F14A2", "SIG-85F12A", "SIG-135F14A", "SIG-200F2S", "SIG-300600S", "SIG-1740DCA", "SIG-1850DC", "SIG-50120DC"] {
            XCTAssertEqual(byModelCode[code]?.brand, "Sigma", "Missing Sigma E-mount lens \(code)")
        }

        // 4. Apple iPads (2019–2026) under .tablets
        let ipads = ThirdPartyGearDatabase.appleIPads
        XCTAssertEqual(ipads.count, 28)
        for ipad in ipads {
            XCTAssertEqual(ipad.category, .tablets)
            XCTAssertEqual(ipad.brand, "Apple")
            XCTAssertGreaterThanOrEqual(ipad.specs.releaseYear ?? 0, 2019)
            XCTAssertFalse(ipad.specs.displaySize.isEmpty)
            XCTAssertFalse(ipad.specs.chipset.isEmpty)
            XCTAssertGreaterThan(ipad.specs.energyCapacityWh ?? 0, 0)
        }
        for code in ["IPAD-PRO-13-M5", "IPAD-PRO-11-M4", "IPAD-AIR-13-M4", "IPAD-AIR-3", "IPAD-11-A16", "IPAD-7", "IPAD-MINI-8", "IPAD-MINI-5"] {
            XCTAssertEqual(byModelCode[code]?.category, .tablets, "Missing Apple iPad \(code)")
        }

        // 5. Lexar memory cards
        let lexarCards = ThirdPartyGearDatabase.lexarMemoryCards
        XCTAssertEqual(lexarCards.count, 82)
        for card in lexarCards {
            XCTAssertEqual(card.category, .memoryCards)
            XCTAssertEqual(card.brand, "Lexar")
            XCTAssertGreaterThan(card.specs.capacityGB ?? 0, 0)
            XCTAssertGreaterThan(card.specs.readSpeedMBs ?? 0, 0)
            XCTAssertGreaterThan(card.specs.writeSpeedMBs ?? 0, 0)
            XCTAssertFalse(card.specs.cardType.isEmpty)
            XCTAssertFalse(card.specs.speedClass.isEmpty)
        }
        for code in [
            "LEX-CFEA4G-2T", "LEX-CFEA4S-1T", "LEX-CFEA2G-320",
            "LEX-CFEB4D-1T", "LEX-CFEB4G-4T",
            "LEX-ARMG-1T", "LEX-ARMS-512",
            "LEX-2000X-256", "LEX-1800X-1T", "LEX-SDPRO-512", "LEX-1667X-256",
            "LEX-SDPLS-512", "LEX-1066X-1T",
            "LEX-MSDG-256", "LEX-MSDPLS-1T", "LEX-MSD1066-512"
        ] {
            XCTAssertEqual(byModelCode[code]?.category, .memoryCards, "Missing Lexar card \(code)")
            XCTAssertEqual(byModelCode[code]?.brand, "Lexar", "Unexpected brand for \(code)")
        }
        XCTAssertEqual(byModelCode["LEX-CFEA4G-2T"]?.specs.capacityDisplay, "2 TB")
        XCTAssertEqual(byModelCode["LEX-CFEB4G-4T"]?.specs.capacityDisplay, "4 TB")

        // 6. Extended Gear Database: Power banks, DJI Osmo Action 1–6, memory cards, and SmallRig cages
        XCTAssertEqual(ExtendedGearDatabase.powerBanks.count, 34)
        for bank in ExtendedGearDatabase.powerBanks {
            XCTAssertEqual(bank.category, .power)
            XCTAssertEqual(bank.specs.powerKind, .powerBank)
            XCTAssertGreaterThan(bank.specs.energyCapacityWh ?? 0, 0)
            XCTAssertGreaterThan(bank.specs.maxOutputWatts ?? 0, 0)
        }
        XCTAssertEqual(
            Set(ExtendedGearDatabase.powerBanks.map(\.brand)),
            Set(["Anker", "UGREEN", "Nitecore", "Sharge", "Baseus", "INIU", "Xiaomi"])
        )

        let xiaomiBanks = ExtendedGearDatabase.powerBanks.filter { $0.brand == "Xiaomi" }
        XCTAssertEqual(xiaomiBanks.count, 11)
        for bank in xiaomiBanks {
            XCTAssertGreaterThan(bank.weightGrams ?? 0, 0)
            XCTAssertGreaterThan(bank.specs.capacityMAh ?? 0, 0)
            XCTAssertGreaterThan(bank.specs.energyCapacityWh ?? 0, 0)
            XCTAssertGreaterThan(bank.specs.maxOutputWatts ?? 0, 0)
            XCTAssertGreaterThanOrEqual(bank.specs.releaseYear ?? 0, 2020)
        }
        for modelCode in [
            "XIA-P03MI", "XIA-PB2165", "XIA-PB1165MI", "XIA-PB200SZM",
            "XIA-PB2030MI", "XIA-PB1030ZM", "XIA-P16ZM", "XIA-PB3018ZM",
            "XIA-PB0520MI", "XIA-BHR0913GL", "XIA-WPB1007Z"
        ] {
            XCTAssertEqual(byModelCode[modelCode]?.brand, "Xiaomi", "Missing Xiaomi power bank \(modelCode)")
            XCTAssertEqual(byModelCode[modelCode]?.specs.powerKind, .powerBank)
        }
        XCTAssertEqual(byModelCode["XIA-PB3018ZM"]?.specs.energyCapacityWh, 111.0)

        XCTAssertEqual(ExtendedGearDatabase.djiOsmoActionGear.count, 10)
        for modelCode in ["DJI-OA1", "DJI-OA2", "DJI-OA3", "DJI-OA4", "DJI-OA5P", "DJI-OA6", "DJI-OA-CASE2"] {
            XCTAssertNotNil(byModelCode[modelCode], "Missing DJI Osmo Action gear \(modelCode)")
        }

        XCTAssertEqual(ExtendedGearDatabase.additionalMemoryCards.count, 44)
        for brand in ["SanDisk", "ProGrade Digital", "Angelbird", "Samsung", "Kingston"] {
            XCTAssertTrue(ExtendedGearDatabase.additionalMemoryCards.contains { $0.brand == brand }, "Missing memory card brand \(brand)")
        }

        let cages = ExtendedGearDatabase.smallRigCages
        XCTAssertEqual(cages.count, 22)
        for cage in cages {
            XCTAssertEqual(cage.brand, "SmallRig")
            XCTAssertEqual(cage.category, .accessories)
            XCTAssertTrue(["Camera Cage", "Action Camera Cage"].contains(cage.series))
            XCTAssertGreaterThan(cage.weightGrams ?? 0, 0)
            XCTAssertFalse(cage.specs.material.isEmpty)
            XCTAssertFalse(cage.specs.interfaceType.isEmpty)
            XCTAssertTrue(cage.specs.mountSystem.isEmpty)
            XCTAssertTrue(cage.specs.customSpecs.contains { $0.label == "Fits" && !$0.value.isEmpty })
        }
        for modelCode in [
            "SR-3667C", "SR-4481", "SR-4308", "SR-3639", "SR-5187",
            "SR-4533", "SR-2918", "SR-4422", "SR-3081B", "SR-4770",
            "SR-4183B", "SR-5587", "SR-4256", "SR-4336", "SR-CCS2493",
            "SR-2310C", "SR-4867", "SR-3538B", "SR-5888", "SR-6640",
            "SR-4119C", "SR-3711"
        ] {
            XCTAssertEqual(byModelCode[modelCode]?.category, .accessories, "Missing SmallRig cage \(modelCode)")
            XCTAssertEqual(byModelCode[modelCode]?.brand, "SmallRig")
        }
        let a7vCage = try XCTUnwrap(byModelCode["SR-3667C"])
        XCTAssertTrue(a7vCage.specs.summaryChips(for: .accessories).contains("Fits: Sony α7 V / α7R V / α7 IV / α7S III / α1 / α7R IV"))
        let cageRowLabels = a7vCage.specs.detailedRows(for: .accessories).map(\.label)
        XCTAssertTrue(cageRowLabels.contains("Interface"))
        XCTAssertTrue(cageRowLabels.contains("Material"))
        XCTAssertTrue(cageRowLabels.contains("Fits"))
        XCTAssertTrue(a7vCage.specs.searchableText.contains("α7R V"))
        XCTAssertTrue(a7vCage.specs.searchableText.contains("Aluminum Alloy"))
        XCTAssertEqual(a7vCage.specs.customSpecs.first?.id, SonyGearDatabase.deterministicUUID(seed: "ext.cage.smallrig-3667c.fits"))

        let supports = ExtendedGearDatabase.tripodsAndSupport
        XCTAssertEqual(supports.count, 14)
        for support in supports {
            XCTAssertEqual(support.category, .support)
            XCTAssertGreaterThan(support.weightGrams ?? 0, 0)
            XCTAssertGreaterThan(support.specs.maxLoadKg ?? 0, 0)
        }
        for code in ["PD-TT-CB-5", "GM4542", "LF-PG-1"] {
            XCTAssertEqual(byModelCode[code]?.category, .support, "Missing support item \(code)")
        }

        let filters = ExtendedGearDatabase.lensFilters
        XCTAssertEqual(filters.count, 17)
        for filter in filters {
            XCTAssertEqual(filter.category, .accessories)
            XCTAssertGreaterThan(filter.weightGrams ?? 0, 0)
        }
        for code in ["PP-PMVND2-82", "FW-V2-VNDCPL-82", "NISI-JM82-VNDKIT", "KF-STEP-18PC"] {
            XCTAssertEqual(byModelCode[code]?.category, .accessories, "Missing filter item \(code)")
        }

        let mics = ExtendedGearDatabase.audioMicrophones
        XCTAssertEqual(mics.count, 13)
        for mic in mics {
            XCTAssertEqual(mic.category, .audio)
            XCTAssertGreaterThan(mic.weightGrams ?? 0, 0)
            XCTAssertFalse(mic.specs.polarPattern.isEmpty)
        }
        for code in ["RODE-WLPRO", "ECM-M1", "DJI-MIC2-KIT", "DJI-MICMINI2-KIT"] {
            XCTAssertEqual(byModelCode[code]?.category, .audio, "Missing audio item \(code)")
        }

        let m5Pro = try XCTUnwrap(byModelCode["IPAD-PRO-13-M5"])
        let tabletChips = m5Pro.specs.summaryChips(for: .tablets)
        XCTAssertTrue(tabletChips.contains("13-inch Ultra Retina XDR OLED"))
        XCTAssertTrue(tabletChips.contains("Apple M5"))
        XCTAssertTrue(tabletChips.contains("Thunderbolt / USB 4 (40Gbps)"))
        XCTAssertTrue(m5Pro.specs.searchableText.contains("Apple M5"))

        let tabletRowLabels = m5Pro.specs.detailedRows(for: .tablets).map(\.label)
        XCTAssertTrue(tabletRowLabels.contains("Display"))
        XCTAssertTrue(tabletRowLabels.contains("Chip"))
        XCTAssertTrue(tabletRowLabels.contains("Port / Interface"))
        XCTAssertTrue(tabletRowLabels.contains("Battery Energy"))
        XCTAssertTrue(tabletRowLabels.contains("Release Year"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gear-ipad-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = GearPlannerStore(storageURL: tempDir.appendingPathComponent("gear-planner.json"))
        let ipadItem = GearItem(
            name: m5Pro.name,
            category: m5Pro.category,
            defaultQuantity: m5Pro.defaultQuantity,
            weightGrams: m5Pro.weightGrams,
            notes: m5Pro.notes,
            isEssential: false,
            specs: m5Pro.specs
        )
        store.upsertInventoryItem(ipadItem)
        let list = store.createList(
            title: "Location Culling Kit",
            includeAllInventory: true,
            essentialsOnly: false
        )
        XCTAssertEqual(list.entries.count, 1)
        XCTAssertEqual(list.totalEnergyWh, m5Pro.specs.energyCapacityWh ?? 0, accuracy: 0.01)

        let cfea1TB = try XCTUnwrap(byModelCode["LEX-CFEA4G-1T"])
        let cardItem = GearItem(
            name: cfea1TB.name,
            category: cfea1TB.category,
            defaultQuantity: 2,
            weightGrams: cfea1TB.weightGrams,
            notes: cfea1TB.notes,
            isEssential: true,
            specs: cfea1TB.specs
        )
        store.upsertInventoryItem(cardItem)
        let combinedList = store.createList(
            title: "Track & Culling Kit",
            includeAllInventory: true,
            essentialsOnly: false
        )
        XCTAssertEqual(combinedList.entries.count, 2)
        XCTAssertEqual(combinedList.totalCardCapacityGB, 2000)
        XCTAssertEqual(combinedList.totalEnergyWh, m5Pro.specs.energyCapacityWh ?? 0, accuracy: 0.01)
    }

    @MainActor
    func testGearSearchFilterAcrossDatabaseAndLocker() throws {
        let allEntries = BuiltInGearDatabase.allEntries
        func matchingCodes(_ filter: GearSearchFilter, category: GearCategory? = nil, query: String = "") -> Set<String> {
            Set(
                allEntries
                    .filter { filter.matches(catalogEntry: $0, selectedCategory: category, query: query) }
                    .map(\.modelCode)
            )
        }

        // 1. Dynamic filter options discovery
        let options = GearFilterAvailableOptions.from(catalogEntries: allEntries)
        for expectedBrand in ["Sony", "Tamron", "Sigma", "Lexar", "Apple", "PGYTECH"] {
            XCTAssertTrue(options.brands.contains(expectedBrand), "Missing brand option \(expectedBrand)")
        }
        XCTAssertTrue(options.mountSystems.contains("Sony E"))
        XCTAssertTrue(options.batteryModels.contains("NP-FZ100"))
        XCTAssertTrue(options.chipsets.contains("Apple M5"))

        // 2. Brand & Lens Mount
        var brandMountFilter = GearSearchFilter()
        brandMountFilter.brands = ["Tamron", "Sigma"]
        brandMountFilter.mountSystems = ["Sony E"]
        let thirdPartyLensCount = allEntries.filter {
            brandMountFilter.matches(catalogEntry: $0)
        }.count
        XCTAssertEqual(thirdPartyLensCount, 26 + 51)

        // 3. Focal length overlap, reach >= 400mm, wide <= 20mm, prime vs zoom
        var focal85Filter = GearSearchFilter()
        focal85Filter.focalLengthMinMM = 85
        focal85Filter.focalLengthMaxMM = 85
        let codes85 = matchingCodes(focal85Filter, category: .lens)
        XCTAssertTrue(codes85.contains("SEL85F14GM2"))
        XCTAssertTrue(codes85.contains("SIG-85F12A"))
        XCTAssertTrue(codes85.contains("SEL70200GM2"))
        XCTAssertTrue(codes85.contains("A058"))
        XCTAssertFalse(codes85.contains("SEL2470GM2"))
        XCTAssertFalse(codes85.contains("SEL100400GM"))

        var tele400Filter = GearSearchFilter()
        tele400Filter.focalLengthMinMM = 400
        let codes400 = matchingCodes(tele400Filter, category: .lens)
        XCTAssertTrue(codes400.contains("SEL100400GM"))
        XCTAssertTrue(codes400.contains("SEL200600G"))
        XCTAssertTrue(codes400.contains("SIG-300600S"))
        XCTAssertFalse(codes400.contains("SEL70200GM2"))

        var wide20Filter = GearSearchFilter()
        wide20Filter.focalLengthMaxMM = 20
        let codes20 = matchingCodes(wide20Filter, category: .lens)
        XCTAssertTrue(codes20.contains("SEL14F18GM"))
        XCTAssertTrue(codes20.contains("A084"))
        XCTAssertFalse(codes20.contains("SEL2470GM2"))

        var primeFilter = GearSearchFilter()
        primeFilter.focalLengthKind = .prime
        let primeCodes = matchingCodes(primeFilter, category: .lens)
        XCTAssertTrue(primeCodes.contains("SEL85F14GM2"))
        XCTAssertFalse(primeCodes.contains("SEL2470GM2"))

        var zoomFilter = GearSearchFilter()
        zoomFilter.focalLengthKind = .zoom
        let zoomCodes = matchingCodes(zoomFilter, category: .lens)
        XCTAssertTrue(zoomCodes.contains("SEL2470GM2"))
        XCTAssertFalse(zoomCodes.contains("SEL85F14GM2"))

        // 4. Aperture, Filter Thread & OSS
        var fastGlassFilter = GearSearchFilter()
        fastGlassFilter.maxApertureFStop = 1.4
        let fastCodes = matchingCodes(fastGlassFilter, category: .lens)
        XCTAssertTrue(fastCodes.contains("SEL50F12GM"))
        XCTAssertTrue(fastCodes.contains("SEL35F14GM"))
        XCTAssertTrue(fastCodes.contains("SIG-85F12A"))
        XCTAssertTrue(fastCodes.contains("SIG-35F14A2"))
        XCTAssertFalse(fastCodes.contains("SEL85F18"))
        XCTAssertFalse(fastCodes.contains("SEL2470GM2"))

        var thread67Filter = GearSearchFilter()
        thread67Filter.brands = ["Tamron"]
        thread67Filter.filterThreadMM = 67
        let codes67 = matchingCodes(thread67Filter, category: .lens)
        XCTAssertTrue(codes67.contains("A063"))
        XCTAssertTrue(codes67.contains("A075"))
        XCTAssertFalse(codes67.contains("A058"))
        XCTAssertFalse(codes67.contains("B091"))

        var ossFilter = GearSearchFilter()
        ossFilter.opticalStabilizationOnly = true
        let ossCodes = matchingCodes(ossFilter, category: .lens)
        XCTAssertTrue(ossCodes.contains("SEL70200GM2"))
        XCTAssertTrue(ossCodes.contains("A065"))
        XCTAssertTrue(ossCodes.contains("SIG-70200S"))
        XCTAssertFalse(ossCodes.contains("SEL85F14GM2"))
        XCTAssertFalse(ossCodes.contains("SEL2470GM2"))

        // 5. Camera Megapixels & Burst FPS
        var highMPFilter = GearSearchFilter()
        highMPFilter.minMegapixels = 50
        let highMPCodes = matchingCodes(highMPFilter, category: .cameraBody)
        XCTAssertTrue(highMPCodes.contains("ILCE-1M2"))
        XCTAssertTrue(highMPCodes.contains("ILCE-7RM6"))
        XCTAssertTrue(highMPCodes.contains("ILCE-7RM5"))
        XCTAssertFalse(highMPCodes.contains("ILCE-7M4"))
        XCTAssertFalse(highMPCodes.contains("ILCE-9M3"))

        var burstFilter = GearSearchFilter()
        burstFilter.minBurstFPS = 30
        let burstCodes = matchingCodes(burstFilter, category: .cameraBody)
        XCTAssertTrue(burstCodes.contains("ILCE-1M2"))
        XCTAssertTrue(burstCodes.contains("ILCE-7RM6"))
        XCTAssertTrue(burstCodes.contains("ILCE-9M3"))
        XCTAssertFalse(burstCodes.contains("ILCE-7RM5"))

        // 6. Card Type, Card Interface (UHS-I vs UHS-II, CFexpress 2.0 vs 4.0), Speed Class & Capacity/Speed
        var sdTypeFilter = GearSearchFilter()
        sdTypeFilter.cardTypes = [.sd]
        let sdCodes = matchingCodes(sdTypeFilter)
        XCTAssertTrue(sdCodes.contains("SF-G128T"))
        XCTAssertTrue(sdCodes.contains("LEX-ARMG-1T"))
        XCTAssertTrue(sdCodes.contains("P-GM-163"))
        XCTAssertFalse(sdCodes.contains("LEX-MSDPLS-1T"))
        XCTAssertFalse(sdCodes.contains("CEA-G1920T"))

        var microSDFilter = GearSearchFilter()
        microSDFilter.cardTypes = [.microSD]
        let microSDCodes = matchingCodes(microSDFilter)
        XCTAssertTrue(microSDCodes.contains("LEX-MSDG-256"))
        XCTAssertTrue(microSDCodes.contains("P-GM-163"))
        XCTAssertFalse(microSDCodes.contains("SF-G128T"))

        var uhsIFilter = GearSearchFilter()
        uhsIFilter.cardInterfaces = [.uhsI]
        let uhsICodes = matchingCodes(uhsIFilter)
        XCTAssertTrue(uhsICodes.contains("LEX-SDPLS-512"))
        XCTAssertTrue(uhsICodes.contains("LEX-1066X-1T"))
        XCTAssertFalse(uhsICodes.contains("SF-G128T"))
        XCTAssertFalse(uhsICodes.contains("LEX-2000X-256"))
        XCTAssertFalse(uhsICodes.contains("LEX-ARMG-1T"))

        var uhsIIFilter = GearSearchFilter()
        uhsIIFilter.cardInterfaces = [.uhsII]
        let uhsIICodes = matchingCodes(uhsIIFilter)
        XCTAssertTrue(uhsIICodes.contains("SF-G128T"))
        XCTAssertTrue(uhsIICodes.contains("LEX-ARMG-1T"))
        XCTAssertTrue(uhsIICodes.contains("P-GM-163"))
        XCTAssertFalse(uhsIICodes.contains("LEX-SDPLS-512"))

        var cfe4Filter = GearSearchFilter()
        cfe4Filter.cardInterfaces = [.cfexpress4]
        let cfe4Codes = matchingCodes(cfe4Filter)
        XCTAssertTrue(cfe4Codes.contains("CEA-G1920T"))
        XCTAssertTrue(cfe4Codes.contains("LEX-CFEA4G-2T"))
        XCTAssertTrue(cfe4Codes.contains("LEX-CFEB4D-1T"))
        XCTAssertFalse(cfe4Codes.contains("CEA-G640T"))

        var v90Filter = GearSearchFilter()
        v90Filter.speedClasses = [.v90]
        let v90Codes = matchingCodes(v90Filter)
        XCTAssertTrue(v90Codes.contains("SF-G128T"))
        XCTAssertTrue(v90Codes.contains("LEX-2000X-256"))
        XCTAssertFalse(v90Codes.contains("SF-M256T"))
        XCTAssertFalse(v90Codes.contains("LEX-SDPLS-512"))

        var proMediaFilter = GearSearchFilter()
        proMediaFilter.minCapacityGB = 1000
        proMediaFilter.minReadSpeedMBs = 1750
        proMediaFilter.minWriteSpeedMBs = 1650
        let proMediaCodes = matchingCodes(proMediaFilter, category: .memoryCards)
        XCTAssertTrue(proMediaCodes.contains("LEX-CFEA4G-1T"))
        XCTAssertTrue(proMediaCodes.contains("LEX-CFEA4G-2T"))
        XCTAssertTrue(proMediaCodes.contains("CEA-G1920T"))
        XCTAssertTrue(proMediaCodes.contains("LEX-CFEB4D-1T"))
        XCTAssertFalse(proMediaCodes.contains("CEA-G640T"))
        XCTAssertFalse(proMediaCodes.contains("LEX-ARMG-1T"))

        // 7. Battery mAh, Wh & Battery Model Ecosystem
        var mahFilter = GearSearchFilter()
        mahFilter.minCapacityMAh = 2000
        let mahCodes = matchingCodes(mahFilter, category: .power)
        XCTAssertTrue(mahCodes.contains("NP-FZ100"))
        XCTAssertTrue(mahCodes.contains("NP-SA100"))
        XCTAssertFalse(mahCodes.contains("NP-FW50"))

        var whFilter = GearSearchFilter()
        whFilter.minEnergyWh = 30
        whFilter.maxEnergyWh = 100
        let whCodes = matchingCodes(whFilter)
        XCTAssertTrue(whCodes.contains("IPAD-PRO-13-M5"))
        XCTAssertFalse(whCodes.contains("NP-FZ100"))

        var fz100Filter = GearSearchFilter()
        fz100Filter.batteryModels = ["NP-FZ100"]
        let fz100Codes = matchingCodes(fz100Filter)
        XCTAssertTrue(fz100Codes.contains("ILCE-1M2"))
        XCTAssertTrue(fz100Codes.contains("NP-FZ100"))
        XCTAssertTrue(fz100Codes.contains("BC-ZD1"))
        XCTAssertFalse(fz100Codes.contains("ILCE-7RM6"))
        XCTAssertFalse(fz100Codes.contains("NP-FW50"))

        // 8. Tablets Chipset & Port Interface
        var m5Filter = GearSearchFilter()
        m5Filter.chipsets = ["Apple M5"]
        m5Filter.portInterfaces = [.thunderboltUSB4]
        let m5Codes = matchingCodes(m5Filter, category: .tablets)
        XCTAssertEqual(m5Codes, Set(["IPAD-PRO-13-M5", "IPAD-PRO-11-M5"]))

        // 9. Gear Locker Item Filtering, Legacy Brand Fallback, Chips & Reset
        let legacySonyBody = GearItem(
            name: "Sony A1 II",
            category: .cameraBody,
            weightGrams: 743,
            notes: "Main body",
            isEssential: true,
            brand: "",
            specs: GearSpecs(megapixels: 50.1, burstRateFPS: 30, mountSystem: "Sony E", batteryModel: "NP-FZ100")
        )
        let airlineBank = GearItem(
            name: "Anker Prime 20K",
            category: .power,
            weightGrams: 540,
            isEssential: true,
            brand: "Anker",
            specs: GearSpecs(powerKind: .powerBank, capacityMAh: 20000, energyCapacityWh: 74.0)
        )
        let oversizedBank = GearItem(
            name: "Studio 120Wh Pack",
            category: .power,
            weightGrams: 820,
            isEssential: false,
            brand: "Anker",
            specs: GearSpecs(powerKind: .powerBank, energyCapacityWh: 120.0)
        )
        let lockerLens = GearItem(
            name: "Tamron 35-150mm f/2-2.8",
            category: .lens,
            weightGrams: 1165,
            isEssential: false,
            brand: "Tamron",
            specs: GearSpecs(mountSystem: "Sony E", focalLengthMinMM: 35, focalLengthMaxMM: 150, maxApertureWide: 2.0)
        )
        let lockerCard = GearItem(
            name: "Lexar 1TB CFexpress A",
            category: .memoryCards,
            weightGrams: 3,
            isEssential: true,
            brand: "Lexar",
            specs: GearSpecs(cardType: "CFexpress Type A", capacityGB: 1000, readSpeedMBs: 1800, writeSpeedMBs: 1650, speedClass: "CFexpress 4.0 · VPG400")
        )
        let lockerItems = [legacySonyBody, airlineBank, oversizedBank, lockerLens, lockerCard]

        // Legacy item with empty brand falls back to word-boundary check in name
        var legacyBrandFilter = GearSearchFilter()
        legacyBrandFilter.brands = ["Sony"]
        XCTAssertEqual(lockerItems.filter { legacyBrandFilter.matches(inventoryItem: $0) }.map(\.id), [legacySonyBody.id])

        // Essentials + Energy Wh airline range + Weight limit + Query
        var lockerCombo = GearSearchFilter()
        lockerCombo.essentialsOnly = true
        lockerCombo.minEnergyWh = 30
        lockerCombo.maxEnergyWh = 100
        lockerCombo.maxWeightGrams = 600
        let comboMatches = lockerItems.filter { lockerCombo.matches(inventoryItem: $0, query: "Anker 74") }
        XCTAssertEqual(comboMatches.map(\.id), [airlineBank.id])
        XCTAssertFalse(whFilter.matches(inventoryItem: oversizedBank))

        // Chip removal and reset
        XCTAssertEqual(lockerCombo.activeFilterCount, 3)
        if let firstChip = lockerCombo.activeChips.first {
            lockerCombo.removeChip(firstChip.kind)
        }
        XCTAssertEqual(lockerCombo.activeFilterCount, 2)
        lockerCombo.reset()
        XCTAssertFalse(lockerCombo.isActive)
        XCTAssertEqual(lockerCombo.activeFilterCount, 0)
    }

    func testGearItemHealthCodableBackwardCompatibility() throws {
        let legacyID = UUID()
        let legacyJSON = """
        {
          "id": "\(legacyID.uuidString)",
          "name": "Legacy Sony Body",
          "category": "cameraBody",
          "defaultQuantity": 1,
          "weightGrams": 650,
          "serialNumber": "LEGACY-001"
        }
        """
        let decoder = JSONDecoder()
        let decodedLegacy = try decoder.decode(GearItem.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.id, legacyID)
        XCTAssertEqual(decodedLegacy.name, "Legacy Sony Body")
        XCTAssertEqual(decodedLegacy.serialNumber, "LEGACY-001")
        XCTAssertEqual(decodedLegacy.firmwareVersion, "")
        XCTAssertNil(decodedLegacy.shutterCount)
        XCTAssertNil(decodedLegacy.shutterCountUpdatedAt)
        XCTAssertNil(decodedLegacy.ratedShutterLife)
        XCTAssertTrue(decodedLegacy.maintenanceLog.isEmpty)

        let now = Date(timeIntervalSince1970: 1_760_300_000)
        let due = now.addingTimeInterval(30 * 86_400)
        let modern = GearItem(
            id: UUID(),
            name: "Sony α1 II",
            category: .cameraBody,
            brand: "Sony",
            serialNumber: "SN-9000",
            firmwareVersion: "v2.00",
            shutterCount: 12_345,
            shutterCountUpdatedAt: now,
            ratedShutterLife: 500_000,
            maintenanceLog: [
                GearMaintenanceRecord(
                    date: now,
                    kind: .sensorClean,
                    summary: "Wet clean before race",
                    nextServiceDueDate: due,
                    shutterCountAtService: 12_345
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(modern)
        let roundTripped = try decoder.decode(GearItem.self, from: data)
        XCTAssertEqual(roundTripped.firmwareVersion, "v2.00")
        XCTAssertEqual(roundTripped.shutterCount, 12_345)
        XCTAssertEqual(roundTripped.ratedShutterLife, 500_000)
        XCTAssertEqual(roundTripped.maintenanceLog.count, 1)
        XCTAssertEqual(roundTripped.maintenanceLog.first?.kind, .sensorClean)
        XCTAssertEqual(roundTripped.maintenanceLog.first?.shutterCountAtService, 12_345)
    }

    @MainActor
    func testFieldAndStudioGearDatabaseAndCompatibility() throws {
        let allEntries = BuiltInGearDatabase.allEntries
        let byModelCode = Dictionary(uniqueKeysWithValues: allEntries.compactMap { entry -> (String, GearCatalogEntry)? in
            guard !entry.modelCode.isEmpty else { return nil }
            return (entry.modelCode, entry)
        })

        // Every category is now populated (12 total including dedicated Chargers).
        XCTAssertEqual(GearCategory.allCases.count, 12)
        let presentCategories = Set(allEntries.map(\.category))
        XCTAssertEqual(presentCategories, Set(GearCategory.allCases))
        XCTAssertEqual(allEntries.count, 817)
        XCTAssertEqual(allEntries.filter { $0.category == .chargers }.count, 34)
        XCTAssertEqual(allEntries.filter { $0.category == .power }.count, 58)

        // 1. Portable SSDs & Pro Card Readers (24)
        let storageItems = FieldAndStudioGearDatabase.portableSSDsAndReaders
        XCTAssertEqual(storageItems.count, 24)
        let ssds = storageItems.filter { $0.series == "Portable SSD" }
        let readers = storageItems.filter { $0.series == "Card Reader" }
        XCTAssertEqual(ssds.count, 17)
        XCTAssertEqual(readers.count, 7)
        for ssd in ssds {
            XCTAssertEqual(ssd.category, .storage)
            XCTAssertTrue(ssd.specs.cardType.isEmpty, "Portable SSD \(ssd.modelCode) must keep cardType empty")
            XCTAssertGreaterThan(ssd.specs.capacityGB ?? 0, 0)
            XCTAssertGreaterThan(ssd.specs.readSpeedMBs ?? 0, 0)
            XCTAssertGreaterThan(ssd.weightGrams ?? 0, 0)
        }
        for reader in readers {
            XCTAssertEqual(reader.category, .storage)
            XCTAssertFalse(reader.specs.cardType.isEmpty)
            XCTAssertFalse(reader.specs.interfaceType.isEmpty)
        }
        for code in ["SAM-MU-PE2T0S", "OWC-EXP1M280G-4T", "PG-PG09.7", "AB-PKT-CFEA"] {
            XCTAssertEqual(byModelCode[code]?.category, .storage, "Missing storage item \(code)")
        }

        // 2. Weather Protection, Camera Bags & Cases (18)
        let weatherItems = FieldAndStudioGearDatabase.weatherBagsAndCases
        XCTAssertEqual(weatherItems.count, 18)
        for item in weatherItems {
            XCTAssertEqual(item.category, .weather)
            XCTAssertGreaterThan(item.weightGrams ?? 0, 0)
            XCTAssertFalse(item.specs.material.isEmpty)
            XCTAssertNil(item.specs.filterThreadMM)
            XCTAssertTrue(item.specs.mountSystem.isEmpty)
        }
        for code in ["TT-HYD-70200", "PD-BEDB-30", "PEL-1535AIR", "SHM-520-121"] {
            XCTAssertEqual(byModelCode[code]?.category, .weather, "Missing weather item \(code)")
        }

        // 3. Lighting (19)
        let lightingItems = FieldAndStudioGearDatabase.lightingGear
        XCTAssertEqual(lightingItems.count, 19)
        for item in lightingItems {
            XCTAssertEqual(item.category, .lighting)
            XCTAssertGreaterThan(item.weightGrams ?? 0, 0)
            XCTAssertFalse(item.specs.interfaceType.isEmpty)
        }
        for code in ["HVL-F60RM2", "GDX-V1PRO-S", "GDX-AD200PRO2", "GDX-X3-S", "APU-MCPRO", "ZHY-MOLUS-X100"] {
            XCTAssertEqual(byModelCode[code]?.category, .lighting, "Missing lighting item \(code)")
        }
        let x100 = try XCTUnwrap(byModelCode["ZHY-MOLUS-X100"])
        XCTAssertTrue(x100.specs.summaryChips(for: .lighting).contains("ZY Mount · Bluetooth App"))
        XCTAssertTrue(x100.specs.detailedRows(for: .lighting).contains { $0.label == "Mount / Interface" })

        // 4. Battery Chargers, GaN Adapters, V-Mount & Camera Batteries (27)
        let powerItems = FieldAndStudioGearDatabase.batteryChargersAndFieldPower
        XCTAssertEqual(powerItems.count, 27)
        let cameraChargers = powerItems.filter { $0.specs.powerKind == .charger }
        let ganAdapters = powerItems.filter { $0.specs.powerKind == .acAdapter }
        let vMounts = powerItems.filter { $0.series == "V-Mount Battery" }
        let fieldBatteries = powerItems.filter { $0.specs.powerKind == .cameraBattery }
        XCTAssertEqual(cameraChargers.count, 9)
        XCTAssertEqual(ganAdapters.count, 12)
        XCTAssertEqual(vMounts.count, 2)
        XCTAssertEqual(fieldBatteries.count, 4)
        for charger in cameraChargers {
            XCTAssertEqual(charger.category, .chargers)
            XCTAssertFalse(charger.specs.batteryType.isEmpty)
            XCTAssertNil(charger.specs.energyCapacityWh)
        }
        for adapter in ganAdapters {
            XCTAssertEqual(adapter.category, .chargers)
            XCTAssertTrue(adapter.specs.batteryType.isEmpty, "GaN adapter \(adapter.modelCode) must not pollute batteryModels")
            XCTAssertGreaterThan(adapter.specs.maxOutputWatts ?? 0, 0)
            XCTAssertNil(adapter.specs.energyCapacityWh)
        }
        for pack in vMounts {
            XCTAssertEqual(pack.category, .power)
            XCTAssertEqual(pack.specs.powerKind, .powerBank)
            XCTAssertLessThanOrEqual(pack.specs.energyCapacityWh ?? 999, 100.0)
        }
        for battery in fieldBatteries {
            XCTAssertEqual(battery.category, .power)
            XCTAssertGreaterThan(battery.specs.capacityMAh ?? 0, 0)
        }
        for code in [
            "BC-ZD1", "BC-SAD1", "DJI-OA-CASE2",
            "SR-4839", "TLT-TBC-FZ100", "NTC-USN4PRO",
            "ANK-A2688", "UGR-X763", "APL-MW2M3", "XIA-MDY-14-EE"
        ] {
            XCTAssertEqual(byModelCode[code]?.category, .chargers, "Expected charger item \(code) in .chargers")
        }
        for code in ["SR-4292", "SR-4265", "GP-AEBAT-001", "I360-X5-BAT"] {
            XCTAssertEqual(byModelCode[code]?.category, .power, "Expected power item \(code) in .power")
        }
        let anker100 = try XCTUnwrap(byModelCode["ANK-A2688"])
        XCTAssertTrue(anker100.specs.summaryChips(for: .chargers).contains(anker100.specs.interfaceType))
        XCTAssertTrue(anker100.specs.detailedRows(for: .chargers).contains { $0.label == "Ports / Input" })
        XCTAssertTrue(
            GearKitTemplate.builtInTemplates[0].entries.contains {
                $0.name == "USB-C Dual Battery Charger" && $0.category == .chargers
            }
        )

        // 5. Gimbals & Compact / 360 / Action Cameras (15)
        let gimbalAndCamItems = FieldAndStudioGearDatabase.gimbalsAndCompactCameras
        XCTAssertEqual(gimbalAndCamItems.count, 15)
        let gimbals = gimbalAndCamItems.filter { $0.category == .support }
        let compactCams = gimbalAndCamItems.filter { $0.category == .cameraBody }
        XCTAssertEqual(gimbals.count, 9)
        XCTAssertEqual(compactCams.count, 6)
        for gimbal in gimbals {
            XCTAssertGreaterThan(gimbal.specs.maxLoadKg ?? 0, 0)
            XCTAssertGreaterThan(gimbal.weightGrams ?? 0, 0)
        }
        for cam in compactCams {
            XCTAssertTrue(cam.specs.mountSystem.localizedCaseInsensitiveContains("fixed"))
            XCTAssertGreaterThan(cam.weightGrams ?? 0, 0)
        }
        for code in ["DJI-RS4PRO", "DJI-RS5PRO", "ZHY-CRANE4", "DJI-OP3", "I360-X5", "GP-HERO13"] {
            XCTAssertNotNil(byModelCode[code], "Missing gimbal/camera \(code)")
        }

        // 6. Additional Sony E-Mount Lenses (24)
        let extraLenses = FieldAndStudioGearDatabase.additionalEMountLenses
        XCTAssertEqual(extraLenses.count, 24)
        for lens in extraLenses {
            XCTAssertEqual(lens.category, .lens)
            XCTAssertEqual(lens.specs.mountSystem, "Sony E")
            XCTAssertGreaterThan(lens.weightGrams ?? 0, 0)
        }
        for code in ["VLT-135F18LAB", "SAMY-35150F2FE", "ZSS-BATIS-85", "LAO-10F28AF-E"] {
            XCTAssertEqual(byModelCode[code]?.category, .lens, "Missing E-mount lens \(code)")
        }

        // 7. Straps, Rigging, Cleaning & Monitors / Wireless Video (27)
        let utilityItems = FieldAndStudioGearDatabase.strapsRiggingAndCleaning
        let videoItems = FieldAndStudioGearDatabase.monitorsAndWirelessVideo
        XCTAssertEqual(utilityItems.count, 16)
        XCTAssertEqual(videoItems.count, 11)
        for item in utilityItems + videoItems {
            XCTAssertEqual(item.category, .accessories)
            XCTAssertNil(item.specs.filterThreadMM)
            XCTAssertTrue(item.specs.mountSystem.isEmpty)
            XCTAssertGreaterThan(item.weightGrams ?? 0, 0)
        }
        for code in ["PD-SL-BK-3", "PD-CP-BK-3", "SR-3765", "GIO-AA1900", "ATM-SHINOBI2", "SHD-INDIE5", "HLY-PYRO-7U"] {
            XCTAssertEqual(byModelCode[code]?.category, .accessories, "Missing accessory \(code)")
        }
        let shinobi = try XCTUnwrap(byModelCode["ATM-SHINOBI2"])
        XCTAssertTrue(shinobi.specs.summaryChips(for: .accessories).contains("5.2\" 1500-nit HDR"))
        XCTAssertTrue(shinobi.specs.detailedRows(for: .accessories).contains { $0.label == "Display" })

        // 8. GearSearchFilter checks for NP-FZ100 chargers & batteries across categories
        var fz100Filter = GearSearchFilter()
        fz100Filter.batteryModels = ["NP-FZ100"]
        let fz100Codes = Set(allEntries.filter { fz100Filter.matches(catalogEntry: $0) }.map(\.modelCode))
        for code in ["SR-4839", "TLT-TBC-FZ100", "NTC-USN4PRO", "SR-4265", "ILCE-1M2"] {
            XCTAssertTrue(fz100Codes.contains(code), "Expected NP-FZ100 filter to match \(code)")
        }
        XCTAssertFalse(fz100Codes.contains("ANK-A2688"))

        // 9. GearKitAnalyzer compatibility checks
        let a1II = try XCTUnwrap(byModelCode["ILCE-1M2"])
        let cfeCard = try XCTUnwrap(byModelCode["CEA-G1920T"])
        let t7Shield = try XCTUnwrap(byModelCode["SAM-MU-PE2T0S"])
        let ssdList = GearPackingList(
            title: "SSD Offload Check",
            entries: [
                GearChecklistEntry(from: a1II),
                GearChecklistEntry(from: cfeCard),
                GearChecklistEntry(from: t7Shield)
            ]
        )
        let ssdReport = GearKitAnalyzer.analyze(list: ssdList)
        XCTAssertFalse(ssdReport.issues.contains { $0.title.localizedCaseInsensitiveContains("No reader for") })

        let teleLens = try XCTUnwrap(byModelCode["SEL200600G"])
        let rs4Mini = try XCTUnwrap(byModelCode["DJI-RS4MINI"])
        let overloadList = GearPackingList(
            title: "Gimbal Payload Check",
            entries: [
                GearChecklistEntry(from: a1II),
                GearChecklistEntry(from: teleLens),
                GearChecklistEntry(from: rs4Mini)
            ]
        )
        let overloadReport = GearKitAnalyzer.analyze(list: overloadList)
        XCTAssertTrue(overloadReport.issues.contains { $0.title.localizedCaseInsensitiveContains("Support load exceeded") })

        let x5 = try XCTUnwrap(byModelCode["I360-X5"])
        let x5Battery = try XCTUnwrap(byModelCode["I360-X5-BAT"])
        let standardLens = try XCTUnwrap(byModelCode["SEL2470GM2"])
        let smallRigFZ100 = try XCTUnwrap(byModelCode["SR-4265"])
        let mixedCamList = GearPackingList(
            title: "360 + Sony Hybrid",
            entries: [
                GearChecklistEntry(from: a1II),
                GearChecklistEntry(from: smallRigFZ100),
                GearChecklistEntry(from: standardLens),
                GearChecklistEntry(from: x5),
                GearChecklistEntry(from: x5Battery)
            ]
        )
        let mixedReport = GearKitAnalyzer.analyze(list: mixedCamList)
        XCTAssertFalse(mixedReport.issues.contains { $0.title.localizedCaseInsensitiveContains("Mount mismatch") })
        XCTAssertFalse(mixedReport.issues.contains { $0.title.localizedCaseInsensitiveContains("Battery mismatch") })

        // 10. PowerChargeTracker trackability checks
        let chargerEntry = try XCTUnwrap(byModelCode["SR-4839"])
        let vb99 = try XCTUnwrap(byModelCode["SR-4292"])
        let chargerItem = GearItem(name: chargerEntry.name, category: chargerEntry.category, specs: chargerEntry.specs)
        let adapterItem = GearItem(name: anker100.name, category: anker100.category, specs: anker100.specs)
        let vMountItem = GearItem(name: vb99.name, category: vb99.category, specs: vb99.specs)
        let batteryItem = GearItem(name: smallRigFZ100.name, category: smallRigFZ100.category, specs: smallRigFZ100.specs)
        XCTAssertFalse(chargerItem.isTrackablePowerItem)
        XCTAssertFalse(adapterItem.isTrackablePowerItem)
        XCTAssertTrue(vMountItem.isTrackablePowerItem)
        XCTAssertTrue(batteryItem.isTrackablePowerItem)
    }

    @MainActor
    func testLegacyPowerChargersMigrateToChargersCategory() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GearChargersMigration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("gear.json")
        let legacyChargerItem = GearItem(
            name: "Legacy Dual Charger",
            category: .power,
            specs: GearSpecs(interfaceType: "USB-C PD", powerKind: .charger, batteryType: "NP-FZ100", maxOutputWatts: 30)
        )
        let legacyAdapterItem = GearItem(
            name: "Legacy 100W GaN",
            category: .power,
            specs: GearSpecs(interfaceType: "USB-C PD", powerKind: .acAdapter, maxOutputWatts: 100)
        )
        let legacyBatteryItem = GearItem(
            name: "Legacy NP-FZ100",
            category: .power,
            specs: GearSpecs(powerKind: .cameraBattery, batteryType: "NP-FZ100", capacityMAh: 2280, energyCapacityWh: 16.4)
        )
        let legacyBankItem = GearItem(
            name: "Legacy Power Bank",
            category: .power,
            specs: GearSpecs(powerKind: .powerBank, energyCapacityWh: 99.0, maxOutputWatts: 100)
        )
        let legacyList = GearPackingList(
            title: "Legacy Race Kit",
            entries: [
                GearChecklistEntry(name: "Legacy Dual Charger", category: .power, specs: legacyChargerItem.specs),
                GearChecklistEntry(name: "Legacy 100W GaN", category: .power, specs: legacyAdapterItem.specs),
                GearChecklistEntry(name: "Legacy NP-FZ100", category: .power, specs: legacyBatteryItem.specs),
                GearChecklistEntry(name: "Legacy Power Bank", category: .power, specs: legacyBankItem.specs)
            ]
        )
        let legacyTemplate = GearKitTemplate(
            name: "Legacy Template",
            summary: "Legacy charger migration test",
            entries: [
                GearChecklistEntry(name: "Template Charger", category: .power, specs: GearSpecs(powerKind: .charger))
            ],
            isBuiltIn: false
        )
        let legacyCustomEntry = GearCatalogEntry(
            brand: "Test",
            name: "Custom GaN",
            category: .power,
            specs: GearSpecs(powerKind: .acAdapter, maxOutputWatts: 65),
            isBuiltIn: false
        )
        let snapshot = GearPlannerSnapshot(
            version: 2,
            inventory: [legacyChargerItem, legacyAdapterItem, legacyBatteryItem, legacyBankItem],
            customTemplates: [legacyTemplate],
            lists: [legacyList],
            customCatalogEntries: [legacyCustomEntry]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(snapshot).write(to: url)

        let store = GearPlannerStore(storageURL: url)
        XCTAssertEqual(store.inventory.first { $0.id == legacyChargerItem.id }?.category, .chargers)
        XCTAssertEqual(store.inventory.first { $0.id == legacyAdapterItem.id }?.category, .chargers)
        XCTAssertEqual(store.inventory.first { $0.id == legacyBatteryItem.id }?.category, .power)
        XCTAssertEqual(store.inventory.first { $0.id == legacyBankItem.id }?.category, .power)

        let loadedList = try XCTUnwrap(store.lists.first { $0.id == legacyList.id })
        XCTAssertEqual(loadedList.entries.first { $0.name == "Legacy Dual Charger" }?.category, .chargers)
        XCTAssertEqual(loadedList.entries.first { $0.name == "Legacy 100W GaN" }?.category, .chargers)
        XCTAssertEqual(loadedList.entries.first { $0.name == "Legacy NP-FZ100" }?.category, .power)
        XCTAssertEqual(loadedList.entries.first { $0.name == "Legacy Power Bank" }?.category, .power)

        XCTAssertEqual(store.customTemplates.first?.entries.first?.category, .chargers)
        XCTAssertEqual(store.customCatalogEntries.first?.category, .chargers)

        // Also confirm importSnapshot normalizes legacy chargers
        let importURL = dir.appendingPathComponent("empty.json")
        let importStore = GearPlannerStore(storageURL: importURL)
        importStore.importSnapshot(snapshot)
        XCTAssertEqual(importStore.inventory.first { $0.id == legacyChargerItem.id }?.category, .chargers)
        XCTAssertEqual(importStore.inventory.first { $0.id == legacyAdapterItem.id }?.category, .chargers)
        XCTAssertEqual(importStore.inventory.first { $0.id == legacyBatteryItem.id }?.category, .power)
        XCTAssertEqual(importStore.inventory.first { $0.id == legacyBankItem.id }?.category, .power)
    }

    @MainActor
    func testProFieldGearDatabaseAndAirlineChecks() throws {
        let proEntries = ProFieldGearDatabase.allEntries
        XCTAssertEqual(proEntries.count, 119)
        let byModelCode = Dictionary(uniqueKeysWithValues: proEntries.compactMap { entry -> (String, GearCatalogEntry)? in
            guard !entry.modelCode.isEmpty else { return nil }
            return (entry.modelCode, entry)
        })

        // 1. Nextorage, Delkin & OWC Memory Cards (19)
        let cards = ProFieldGearDatabase.nextorageDelkinOWCCards
        XCTAssertEqual(cards.count, 19)
        for card in cards {
            XCTAssertEqual(card.category, .memoryCards)
            XCTAssertFalse(card.specs.cardType.isEmpty)
            XCTAssertGreaterThan(card.specs.capacityGB ?? 0, 0)
            XCTAssertGreaterThan(card.specs.readSpeedMBs ?? 0, 0)
            XCTAssertGreaterThan(card.specs.writeSpeedMBs ?? 0, 0)
        }
        for code in ["NX-A2PRO640G", "NX-B2PRO660G", "DDCA-P480", "OWC-ATLP-CFEA-960"] {
            XCTAssertEqual(byModelCode[code]?.category, .memoryCards)
        }

        // 2. Pro Audio Recorders, Lavaliers, Timecode & Headphones (18)
        let audio = ProFieldGearDatabase.proAudioAndMonitoring
        XCTAssertEqual(audio.count, 18)
        for item in audio {
            XCTAssertEqual(item.category, .audio)
            XCTAssertFalse(item.specs.interfaceType.isEmpty)
            XCTAssertGreaterThan(item.weightGrams ?? 0, 0)
        }
        XCTAssertEqual(byModelCode["ZOM-F3"]?.series, "Field Recorder")
        XCTAssertEqual(byModelCode["DPA-4060C"]?.series, "Lavalier Mic")
        XCTAssertEqual(byModelCode["TS-E2"]?.series, "Timecode Sync")
        XCTAssertEqual(byModelCode["MDR-7506"]?.series, "Headphones")

        // 3. Light Modifiers & Stands (14)
        let mods = ProFieldGearDatabase.lightModifiersAndStands
        XCTAssertEqual(mods.count, 14)
        for item in mods {
            XCTAssertEqual(item.category, .lighting)
            XCTAssertFalse(item.specs.interfaceType.isEmpty)
            XCTAssertGreaterThan(item.weightGrams ?? 0, 0)
        }
        XCTAssertEqual(byModelCode["APU-LD3"]?.series, "Light Modifier")
        XCTAssertEqual(byModelCode["MAN-5001B"]?.series, "Light Stand")

        // 4. Cables, Docks, Travel Routers & Trackside Essentials (32)
        let cables = ProFieldGearDatabase.cablesDocksAndRouters
        let trackside = ProFieldGearDatabase.tracksideEssentials
        XCTAssertEqual(cables.count, 18)
        XCTAssertEqual(trackside.count, 14)
        for item in cables + trackside {
            XCTAssertEqual(item.category, .accessories)
            XCTAssertNil(item.specs.filterThreadMM)
            XCTAssertTrue(item.specs.mountSystem.isEmpty)
            XCTAssertGreaterThan(item.weightGrams ?? 0, 0)
        }
        XCTAssertEqual(byModelCode["GL-MT3000"]?.series, "Cables & Tether")
        XCTAssertEqual(byModelCode["RMT-P1BT"]?.series, "Trackside / Utility")

        // 5. Support Heads, Monopods & Tripods (14)
        let support = ProFieldGearDatabase.proSupportAndHeads
        XCTAssertEqual(support.count, 14)
        for item in support {
            XCTAssertEqual(item.category, .support)
            XCTAssertGreaterThan(item.specs.maxLoadKg ?? 0, 0)
            XCTAssertFalse(item.specs.material.isEmpty)
            XCTAssertGreaterThan(item.weightGrams ?? 0, 0)
        }
        XCTAssertEqual(byModelCode["WMB-WH200-2"]?.specs.maxLoadKg, 25.0)

        // 6. LensCoat & Bags (12)
        let covers = ProFieldGearDatabase.telephotoCoversAndBags
        XCTAssertEqual(covers.count, 12)
        for item in covers {
            XCTAssertEqual(item.category, .weather)
            XCTAssertFalse(item.specs.material.isEmpty)
            XCTAssertNil(item.specs.filterThreadMM)
            XCTAssertTrue(item.specs.mountSystem.isEmpty)
        }
        XCTAssertEqual(byModelCode["LC-S200600"]?.brand, "LensCoat")

        // 7. Chargers, V-Mount & Portable Power Stations (10)
        let power = ProFieldGearDatabase.proPowerAndChargers
        XCTAssertEqual(power.count, 10)
        for entry in power where entry.category == .chargers {
            XCTAssertNil(entry.specs.energyCapacityWh)
            if entry.specs.powerKind == .acAdapter {
                XCTAssertTrue(entry.specs.batteryType.isEmpty)
            } else {
                XCTAssertFalse(entry.specs.batteryType.isEmpty)
            }
        }
        let vb155 = try XCTUnwrap(byModelCode["SR-3581"])
        let river3Plus = try XCTUnwrap(byModelCode["EF-RIVER3P"])
        XCTAssertEqual(vb155.category, .power)
        XCTAssertEqual(river3Plus.category, .power)
        XCTAssertEqual(river3Plus.series, "Power Station")

        let airlineList = GearPackingList(
            title: "Trackside High-Wh Check",
            entries: [
                GearChecklistEntry(from: vb155),
                GearChecklistEntry(from: river3Plus)
            ]
        )
        let report = GearKitAnalyzer.analyze(list: airlineList)
        XCTAssertGreaterThan(report.criticalCount, 0, "EcoFlow RIVER 3 Plus (286Wh) should flag airline limit")
        XCTAssertGreaterThan(report.warningCount, 0, "SmallRig VB155 (155Wh) should flag 100-160Wh approval")
    }
}
