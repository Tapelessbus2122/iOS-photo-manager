import Foundation
import XCTest
@testable import PhotoForge

final class EnergyPlannerTests: XCTestCase {
    func testWorkloadReserveAndOffloadAreItemizedCorrectly() {
        let worksheet = EnergyPlannerWorksheet(
            expectedShots: 1_000,
            videoMinutes: 60,
            shootHours: 8,
            heavyProcessingHours: 1,
            transferGB: 10,
            androidOffload: true
        )
        let list = GearPackingList(title: "Shoot", entries: [cameraBody(), tablet()])
        let plan = EnergyPlannerCalculator.plan(worksheet: worksheet, checklist: list, inventory: [])

        XCTAssertEqual(plan.cameraWh, 36, accuracy: 0.0001)
        XCTAssertEqual(plan.appleWh, 15.2, accuracy: 0.0001)
        XCTAssertEqual(plan.totalWh, 51.2, accuracy: 0.0001)
        XCTAssertEqual(plan.reserveWh, 12.8, accuracy: 0.0001)
        XCTAssertEqual(plan.requiredWh, 64, accuracy: 0.0001)
        XCTAssertEqual(plan.packedWh, 40, accuracy: 0.0001)
        XCTAssertEqual(plan.shortfallWh, 24, accuracy: 0.0001)
        XCTAssertEqual(plan.uncoveredWh, 24, accuracy: 0.0001)
    }

    func testOffloadDoesNotReduceHeavyProcessing() {
        let entries = [tablet()]
        let base = EnergyPlannerWorksheet(
            shootHours: 8,
            heavyProcessingHours: 2,
            transferGB: 10,
            androidOffload: false
        )
        let offloaded = EnergyPlannerWorksheet(
            shootHours: 8,
            heavyProcessingHours: 2,
            transferGB: 10,
            androidOffload: true
        )
        let normalPlan = EnergyPlannerCalculator.plan(worksheet: base, checklist: list(entries), inventory: [])
        let offloadPlan = EnergyPlannerCalculator.plan(worksheet: offloaded, checklist: list(entries), inventory: [])

        XCTAssertEqual(normalPlan.appleWh, 34, accuracy: 0.0001)
        XCTAssertEqual(offloadPlan.appleWh, 23.2, accuracy: 0.0001)
        XCTAssertEqual(normalPlan.appleWh - offloadPlan.appleWh, 10.8, accuracy: 0.0001)
    }

    func testRatedOutputUsesDeliverableWhInsteadOfCellCapacity() {
        let bank = powerItem(
            kind: .powerBank,
            cellWh: 100,
            ratedOutputWh: 80,
            chargePercent: 80
        )
        let required = worksheet(shootHours: 8)
        let packedBank = GearChecklistEntry(
            gearItemID: bank.id,
            name: bank.name,
            category: .power,
            specs: bank.specs
        )
        let plan = EnergyPlannerCalculator.plan(
            worksheet: required,
            checklist: list([cameraBody(), packedBank]),
            inventory: [bank]
        )

        XCTAssertEqual(plan.packedWh, 64, accuracy: 0.0001, "100 Wh rated output × 80% charge = 64 Wh; 100 Wh cell energy must not be used")
        XCTAssertEqual(plan.shortfallWh, 0)
    }

    func testFallbackUsesEfficiencyAndChargeWithoutDoubleDeratingRatedOutput() {
        let bank = powerItem(kind: .powerBank, cellWh: 100, chargePercent: 80)
        let packedBank = GearChecklistEntry(
            gearItemID: bank.id,
            name: bank.name,
            category: .power,
            specs: bank.specs
        )
        let plan = EnergyPlannerCalculator.plan(
            worksheet: worksheet(shootHours: 8),
            checklist: list([cameraBody(), packedBank]),
            inventory: [bank]
        )
        XCTAssertEqual(plan.packedWh, 64, accuracy: 0.0001)
    }

    func testChecklistAllocationDoesNotDoubleCountAndReducesDeficit() {
        let battery = powerItem(kind: .cameraBattery, cellWh: 16.4)
        let linked = GearChecklistEntry(
            gearItemID: battery.id,
            name: battery.name,
            category: .power,
            quantity: 2,
            specs: battery.specs
        )
        let bank = powerItem(kind: .powerBank, cellWh: 100, ratedOutputWh: 80)
        let plan = EnergyPlannerCalculator.plan(
            worksheet: worksheet(videoMinutes: 60, shootHours: 8),
            checklist: list([cameraBody(), linked]),
            inventory: [battery, bank]
        )

        XCTAssertEqual(plan.requiredWh, 20, accuracy: 0.0001)
        XCTAssertEqual(plan.packedWh, 16.4, accuracy: 0.0001, "One charged unit counts once even if the checklist requests two")
        XCTAssertEqual(plan.shortfallWh, 3.6, accuracy: 0.0001)
        XCTAssertEqual(plan.suggestions.map(\.itemID), [bank.id])
        XCTAssertEqual(plan.uncoveredWh, 0, accuracy: 0.0001)
    }

    func testIncompatibleBatteryIsNeverSuggestedAndDeficitRemainsVisible() {
        let wrongBattery = powerItem(
            kind: .cameraBattery,
            cellWh: 16.4,
            batteryType: "NP-FW50"
        )
        let bank = powerItem(kind: .powerBank, cellWh: 20, ratedOutputWh: 10)
        let plan = EnergyPlannerCalculator.plan(
            worksheet: worksheet(videoMinutes: 60, shootHours: 8),
            checklist: list([cameraBody()]),
            inventory: [wrongBattery, bank]
        )

        XCTAssertEqual(plan.suggestions.map(\.itemID), [bank.id])
        XCTAssertEqual(plan.suggestions.first?.kind, .powerBank)
        XCTAssertEqual(plan.uncoveredWh, 10, accuracy: 0.0001)
    }

    @MainActor
    func testApplyingSuggestionsIsExplicitAndCannotAllocateSameUnitTwice() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("energy-planner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GearPlannerStore(storageURL: directory.appendingPathComponent("gear.json"))
        let bank = powerItem(kind: .powerBank, cellWh: 100, ratedOutputWh: 80)
        store.upsertInventoryItem(bank)
        let list = store.createList(title: "Shoot")
        store.addEntry(cameraBody(), to: list.id)
        let checklist = try XCTUnwrap(store.lists.first)
        let plan = EnergyPlannerCalculator.plan(
            worksheet: worksheet(videoMinutes: 60, shootHours: 8),
            checklist: checklist,
            inventory: store.inventory
        )
        XCTAssertEqual(plan.suggestions.count, 1)

        XCTAssertEqual(EnergyPlannerCalculator.applySuggestions(plan.suggestions, to: list.id, store: store), 1)
        XCTAssertEqual(store.lists.first?.entries.filter { $0.category == .power }.count, 1)
        XCTAssertEqual(EnergyPlannerCalculator.applySuggestions(plan.suggestions, to: list.id, store: store), 0)
        XCTAssertEqual(store.lists.first?.entries.filter { $0.category == .power }.count, 1)
    }

    @MainActor
    func testLegacyGeneratedUnitsApplyByResolvedIndex() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("energy-legacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GearPlannerStore(storageURL: directory.appendingPathComponent("gear.json"))
        var battery = powerItem(kind: .cameraBattery, cellWh: 16.4, quantity: 2)
        battery.batteryUnits = []
        _ = store.importSnapshot(GearPlannerSnapshot(inventory: [battery]))
        let list = store.createList(title: "Legacy")
        store.addEntry(cameraBody(), to: list.id)
        let plan = EnergyPlannerCalculator.plan(
            worksheet: worksheet(expectedShots: 2_000, videoMinutes: 120, shootHours: 16),
            checklist: try XCTUnwrap(store.lists.first),
            inventory: store.inventory
        )
        XCTAssertEqual(plan.suggestions.count, 2)
        XCTAssertEqual(Set(plan.suggestions.map(\.unitIndex)), [0, 1])

        XCTAssertEqual(EnergyPlannerCalculator.applySuggestions(plan.suggestions, to: list.id, store: store), 2)
        let entry = try XCTUnwrap(store.lists.first?.entries.first { $0.category == .power })
        XCTAssertEqual(entry.quantity, 2)
    }

    private func worksheet(
        expectedShots: Int = 0,
        videoMinutes: Double = 0,
        shootHours: Double = 0
    ) -> EnergyPlannerWorksheet {
        EnergyPlannerWorksheet(
            expectedShots: expectedShots,
            videoMinutes: videoMinutes,
            shootHours: shootHours,
            heavyProcessingHours: 0,
            transferGB: 0,
            androidOffload: false,
            reservePercent: 25,
            powerBankEfficiency: 0.8
        )
    }

    private func list(_ entries: [GearChecklistEntry]) -> GearPackingList {
        GearPackingList(title: "Test Shoot", entries: entries)
    }

    private func cameraBody() -> GearChecklistEntry {
        GearChecklistEntry(
            name: "Sony A1",
            category: .cameraBody,
            specs: GearSpecs(batteryModel: "NP-FZ100")
        )
    }

    private func tablet() -> GearChecklistEntry {
        GearChecklistEntry(
            name: "iPad Pro",
            category: .tablets,
            specs: GearSpecs(energyCapacityWh: 40)
        )
    }

    private func powerItem(
        kind: GearPowerKind,
        cellWh: Double,
        ratedOutputWh: Double? = nil,
        chargePercent: Int = 100,
        quantity: Int = 1,
        batteryType: String = "NP-FZ100"
    ) -> GearItem {
        let specs = GearSpecs(
            powerKind: kind,
            batteryType: batteryType,
            energyCapacityWh: cellWh,
            ratedOutputWh: ratedOutputWh
        )
        let units = (0..<max(1, quantity)).map { index in
            GearBatteryUnit(label: "#\(index + 1)", chargePercent: chargePercent)
        }
        return GearItem(
            name: kind == .powerBank ? "USB-C Power Bank" : "NP-FZ100 Battery",
            category: .power,
            defaultQuantity: quantity,
            specs: specs,
            batteryUnits: units
        )
    }
}
