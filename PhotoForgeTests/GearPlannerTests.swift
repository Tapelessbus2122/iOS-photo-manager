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
}
