import Foundation
import XCTest
@testable import PhotoForge

final class PowerChargeTrackerTests: XCTestCase {
    func testRemainingMAhWhConversionAndClamping() throws {
        let fz100 = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "NP-FZ100" })
        let anker737 = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "ANK-A1289" })
        let osmoExt = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "DJI-OA-BAT-EXT" })

        XCTAssertEqual(PowerChargeCalculator.effectiveCapacityMAh(for: fz100.specs), 2280)
        XCTAssertEqual(PowerChargeCalculator.effectiveEnergyWh(for: fz100.specs) ?? 0, 16.4, accuracy: 0.2)
        XCTAssertEqual(PowerChargeCalculator.effectiveCapacityMAh(for: anker737.specs), 24000)
        XCTAssertEqual(PowerChargeCalculator.effectiveCapacityMAh(for: osmoExt.specs), 1770)

        XCTAssertEqual(PowerChargeCalculator.remainingMAh(capacityMAh: 24000, percent: 65), 15600)
        XCTAssertEqual(PowerChargeCalculator.remainingMAh(capacityMAh: 2280, percent: 50), 1140)
        XCTAssertEqual(PowerChargeCalculator.remainingMAh(capacityMAh: 2280, percent: 150), 2280)
        XCTAssertEqual(PowerChargeCalculator.remainingMAh(capacityMAh: 2280, percent: -10), 0)

        XCTAssertEqual(PowerChargeCalculator.percent(forRemainingMAh: 15600, capacityMAh: 24000), 65)
        XCTAssertEqual(PowerChargeCalculator.percent(forRemainingMAh: 99999, capacityMAh: 24000), 100)
        XCTAssertEqual(PowerChargeCalculator.percent(forRemainingMAh: -50, capacityMAh: 24000), 0)

        // Fallback capacity derivation from Wh + nominal voltage when mAh is omitted
        let whOnlySpecs = GearSpecs(powerKind: .powerBank, energyCapacityWh: 72.0, voltageV: 3.6)
        XCTAssertEqual(PowerChargeCalculator.effectiveCapacityMAh(for: whOnlySpecs), 20000)
    }

    func testPowerBankRechargeEstimatorAndTopUpTransferMath() throws {
        let fz100 = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "NP-FZ100" })
        let anker737 = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "ANK-A1289" })
        let bankWh = try XCTUnwrap(PowerChargeCalculator.effectiveEnergyWh(for: anker737.specs))
        let fzWh = try XCTUnwrap(PowerChargeCalculator.effectiveEnergyWh(for: fz100.specs))

        let recharges = PowerChargeCalculator.estimatedFullRecharges(
            powerBankRemainingWh: bankWh,
            targetBatteryWh: fzWh,
            efficiency: 0.80
        )
        // Anker 737 (24K ~86.4 Wh) * 0.80 / 16.4 Wh ≈ 4.21x
        XCTAssertGreaterThan(recharges, 3.8)
        XCTAssertLessThan(recharges, 4.7)

        // Full top-up of NP-FZ100 from 20% -> 100% from 100% Anker 737
        let fullOutcome = try XCTUnwrap(PowerChargeCalculator.topUpTransfer(
            sourceSpecs: anker737.specs,
            sourceCurrentPercent: 100,
            targetSpecs: fz100.specs,
            targetCurrentPercent: 20,
            efficiency: 0.80
        ))
        XCTAssertEqual(fullOutcome.newTargetPercent, 100)
        XCTAssertTrue(fullOutcome.targetReachedFull)
        XCTAssertLessThan(fullOutcome.newSourcePercent, 100)
        XCTAssertGreaterThan(fullOutcome.sourceMAhDeducted, 3000)

        // Partial top-up when power bank is almost depleted (5%) and battery is empty (0%)
        let partialOutcome = try XCTUnwrap(PowerChargeCalculator.topUpTransfer(
            sourceSpecs: anker737.specs,
            sourceCurrentPercent: 5,
            targetSpecs: fz100.specs,
            targetCurrentPercent: 0,
            efficiency: 0.80
        ))
        XCTAssertEqual(partialOutcome.newSourcePercent, 0)
        XCTAssertLessThan(partialOutcome.newTargetPercent, 45)
        XCTAssertGreaterThan(partialOutcome.newTargetPercent, 10)
        XCTAssertFalse(partialOutcome.targetReachedFull)
    }

    @MainActor
    func testLockerPerUnitSyncChargeTopUpAndKitIntelligenceWarnings() throws {
        let fz100 = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "NP-FZ100" })
        let anker737 = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "ANK-A1289" })
        let bodyEntry = try XCTUnwrap(BuiltInGearDatabase.allEntries.first { $0.modelCode == "ILCE-1M2" })

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("power-tracker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = GearPlannerStore(storageURL: tmpDir.appendingPathComponent("gear.json"))
        let fzItem = GearItem(
            name: fz100.name,
            category: .power,
            defaultQuantity: 3,
            weightGrams: fz100.weightGrams,
            brand: fz100.brand,
            catalogID: fz100.id,
            specs: fz100.specs
        )
        var bankItem = GearItem(
            name: anker737.name,
            category: .power,
            defaultQuantity: 1,
            weightGrams: anker737.weightGrams,
            brand: anker737.brand,
            catalogID: anker737.id,
            specs: anker737.specs
        )
        bankItem.batteryUnits = [GearBatteryUnit(label: "Main Bank", chargePercent: 90, lastChargedAt: Date())]

        store.upsertInventoryItem(fzItem)
        store.upsertInventoryItem(bankItem)

        let storedFZ = try XCTUnwrap(store.inventory.first { $0.id == fzItem.id })
        XCTAssertEqual(storedFZ.resolvedBatteryUnits.count, 3)
        XCTAssertEqual(storedFZ.totalRatedMAh, 6840)

        // Drain two of three FZ100 cells and mark #1 stale (45 days old)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let oldDate = now.addingTimeInterval(-45 * 86_400)
        var agedFZ = storedFZ
        agedFZ.batteryUnits = [
            GearBatteryUnit(label: "A", chargePercent: 100, lastChargedAt: oldDate),
            GearBatteryUnit(label: "B", chargePercent: 35, lastChargedAt: now),
            GearBatteryUnit(label: "C", chargePercent: 15, lastChargedAt: now),
        ]
        store.upsertInventoryItem(agedFZ)

        // Check Kit Intelligence when packing 2 vs 3 FZ100 batteries
        let checklistEntry = GearChecklistEntry(from: agedFZ)
        var list = GearPackingList(
            title: "Track Weekend",
            entries: [
                GearChecklistEntry(from: bodyEntry),
                checklistEntry,
                GearChecklistEntry(from: bankItem),
            ]
        )

        let reportLow = GearKitAnalyzer.analyze(list: list, inventory: store.inventory, now: now)
        XCTAssertTrue(reportLow.issues.contains { $0.id == "power-low-\(checklistEntry.id.uuidString)" && $0.severity == .warning })
        XCTAssertTrue(reportLow.issues.contains { $0.id == "power-stale-\(checklistEntry.id.uuidString)" && $0.severity == .info })

        // Top up cell C from Anker 737
        let outcome = store.topUpCameraBattery(
            targetItemID: fzItem.id,
            targetUnitIndex: 2,
            fromPowerBankItemID: bankItem.id,
            sourceUnitIndex: 0
        )
        XCTAssertEqual(outcome?.newTargetPercent, 100)
        let afterTopUpFZ = try XCTUnwrap(store.inventory.first { $0.id == fzItem.id })
        let afterTopUpBank = try XCTUnwrap(store.inventory.first { $0.id == bankItem.id })
        XCTAssertEqual(afterTopUpFZ.resolvedBatteryUnits[2].chargePercent, 100)
        XCTAssertLessThan(afterTopUpBank.resolvedBatteryUnits[0].chargePercent, 90)

        // Direct mAh entry + quantity resize + charge all
        store.updateBatteryUnitByRemainingMAh(itemID: fzItem.id, unitIndex: 1, remainingMAh: 1140)
        XCTAssertEqual(store.inventory.first(where: { $0.id == fzItem.id })?.resolvedBatteryUnits[1].chargePercent, 50)

        store.chargeAllUnitsToFull(itemID: fzItem.id)
        list.entries[1].quantity = 2
        let partialCleanReport = GearKitAnalyzer.analyze(list: list, inventory: store.inventory, now: Date())
        XCTAssertFalse(partialCleanReport.issues.contains { $0.id == "power-low-\(checklistEntry.id.uuidString)" })
        XCTAssertFalse(partialCleanReport.issues.contains { $0.id.hasPrefix("power-stale-") })
        XCTAssertTrue(partialCleanReport.issues.contains { $0.id == "power-low-\(list.entries[2].id.uuidString)" })

        // Quantity grow/shrink synchronization preserves existing unit labels
        var resized = try XCTUnwrap(store.inventory.first { $0.id == fzItem.id })
        resized.defaultQuantity = 4
        store.upsertInventoryItem(resized)
        let grown = try XCTUnwrap(store.inventory.first { $0.id == fzItem.id })
        XCTAssertEqual(grown.resolvedBatteryUnits.count, 4)
        XCTAssertEqual(grown.resolvedBatteryUnits[0].label, "A")
        XCTAssertEqual(grown.resolvedBatteryUnits[3].label, "#4")

        // Verify persistence reload & AppBackupSnapshot round-trip
        let reloadedStore = GearPlannerStore(storageURL: tmpDir.appendingPathComponent("gear.json"))
        XCTAssertEqual(reloadedStore.inventory.first(where: { $0.id == bankItem.id })?.resolvedBatteryUnits[0].chargePercent,
                       afterTopUpBank.resolvedBatteryUnits[0].chargePercent)

        let snapshot = PhotoForgeAppSnapshot(
            appVersion: "1.13.0",
            gearPlanner: reloadedStore.currentSnapshot(),
            autoAdvanceAfterCull: true
        )
        let encoded = try AppBackupSnapshotManager.encodeSnapshot(snapshot)
        let snapURL = tmpDir.appendingPathComponent("snap.json")
        try encoded.write(to: snapURL)
        let loaded = try AppBackupSnapshotManager.loadSnapshot(from: snapURL)
        XCTAssertEqual(loaded.autoAdvanceAfterCull, true)
        let snapBank = try XCTUnwrap(loaded.gearPlanner?.inventory.first { $0.id == bankItem.id })
        XCTAssertEqual(snapBank.resolvedBatteryUnits[0].chargePercent, afterTopUpBank.resolvedBatteryUnits[0].chargePercent)

        // Charging all power gear clears the depleted power bank warning too
        store.chargeAllPowerGearToFull()
        let fullCleanReport = GearKitAnalyzer.analyze(list: list, inventory: store.inventory, now: Date())
        XCTAssertFalse(fullCleanReport.issues.contains { $0.id.hasPrefix("power-low-") })
        XCTAssertFalse(fullCleanReport.issues.contains { $0.id.hasPrefix("power-stale-") })

        // Legacy GearItem JSON without batteryUnits decodes cleanly
        let legacyJSON = """
        {
          "id": "55555555-5555-5555-5555-555555555555",
          "name": "Sony NP-FZ100 Z-Series Battery",
          "category": "power",
          "defaultQuantity": 2,
          "specs": {
            "powerKind": "cameraBattery",
            "capacityMAh": 2280
          }
        }
        """
        let legacyItem = try JSONDecoder().decode(GearItem.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(legacyItem.batteryUnits.isEmpty)
        XCTAssertEqual(legacyItem.resolvedBatteryUnits.count, 2)
        XCTAssertEqual(legacyItem.resolvedBatteryUnits[0].chargePercent, 100)
    }
}
