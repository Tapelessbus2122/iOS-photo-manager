import Foundation

struct EnergyPlannerAssumptions: Equatable, Sendable {
    var cameraWhPerShot: Double
    var cameraWhPerVideoMinute: Double
    var cameraStandbyWhPerHour: Double
    var applePreviewWhPerDeviceHour: Double
    var appleHeavyProcessingWhPerDeviceHour: Double
    var appleTransferWhPerGB: Double

    init(
        cameraWhPerShot: Double = 0.02,
        cameraWhPerVideoMinute: Double = 0.20,
        cameraStandbyWhPerHour: Double = 0.50,
        applePreviewWhPerDeviceHour: Double = 2.0,
        appleHeavyProcessingWhPerDeviceHour: Double = 8.0,
        appleTransferWhPerGB: Double = 0.20
    ) {
        self.cameraWhPerShot = cameraWhPerShot
        self.cameraWhPerVideoMinute = cameraWhPerVideoMinute
        self.cameraStandbyWhPerHour = cameraStandbyWhPerHour
        self.applePreviewWhPerDeviceHour = applePreviewWhPerDeviceHour
        self.appleHeavyProcessingWhPerDeviceHour = appleHeavyProcessingWhPerDeviceHour
        self.appleTransferWhPerGB = appleTransferWhPerGB
    }
}

struct EnergyPlannerWorksheet: Equatable, Sendable {
    var expectedShots: Int
    var videoMinutes: Double
    var shootHours: Double
    var heavyProcessingHours: Double
    var transferGB: Double
    var androidOffload: Bool
    var reservePercent: Double
    var powerBankEfficiency: Double
    var assumptions: EnergyPlannerAssumptions

    init(
        expectedShots: Int = 0,
        videoMinutes: Double = 0,
        shootHours: Double = 0,
        heavyProcessingHours: Double = 0,
        transferGB: Double = 0,
        androidOffload: Bool = false,
        reservePercent: Double = 25,
        powerBankEfficiency: Double = 0.8,
        assumptions: EnergyPlannerAssumptions = EnergyPlannerAssumptions()
    ) {
        self.expectedShots = expectedShots
        self.videoMinutes = videoMinutes
        self.shootHours = shootHours
        self.heavyProcessingHours = heavyProcessingHours
        self.transferGB = transferGB
        self.androidOffload = androidOffload
        self.reservePercent = reservePercent
        self.powerBankEfficiency = powerBankEfficiency
        self.assumptions = assumptions
    }
}

enum EnergySuggestionKind: String, Equatable, Sendable {
    case cameraBattery
    case powerBank
}

struct EnergySuggestion: Identifiable, Equatable, Sendable {
    let itemID: UUID
    let unitID: UUID
    let itemName: String
    let unitLabel: String
    /// Stable position within the item's resolved units, including generated legacy units.
    let unitIndex: Int
    let availableWh: Double
    let kind: EnergySuggestionKind

    var id: UUID { unitID }

    init(
        itemID: UUID,
        unitID: UUID,
        itemName: String,
        unitLabel: String,
        unitIndex: Int,
        availableWh: Double,
        kind: EnergySuggestionKind
    ) {
        self.itemID = itemID
        self.unitID = unitID
        self.itemName = itemName
        self.unitLabel = unitLabel
        self.unitIndex = unitIndex
        self.availableWh = availableWh
        self.kind = kind
    }
}

struct EnergyPlan: Equatable, Sendable {
    let cameraWh: Double
    let appleWh: Double
    let totalWh: Double
    let reserveWh: Double
    let requiredWh: Double
    let packedWh: Double
    let shortfallWh: Double
    let suggestions: [EnergySuggestion]
    /// Deficit still uncovered after every returned suggestion is applied.
    let uncoveredWh: Double

    var suggestedWh: Double {
        suggestions.reduce(0) { $0 + $1.availableWh }
    }
}

enum EnergyPlannerCalculator {
    static func plan(
        worksheet: EnergyPlannerWorksheet,
        checklist: GearPackingList,
        inventory: [GearItem]
    ) -> EnergyPlan {
        let cameraCount = checklist.entries
            .filter { $0.category == .cameraBody }
            .reduce(0) { $0 + max(1, $1.quantity) }
        let appleDeviceCount = checklist.entries
            .filter { $0.category == .tablets }
            .reduce(0) { $0 + max(1, $1.quantity) }

        let assumptions = worksheet.assumptions
        let shots = Double(max(0, worksheet.expectedShots))
        let videoMinutes = nonNegative(worksheet.videoMinutes)
        let shootHours = nonNegative(worksheet.shootHours)
        let heavyHours = nonNegative(worksheet.heavyProcessingHours)
        let transferGB = nonNegative(worksheet.transferGB)

        let cameraPerBody = shots * nonNegative(assumptions.cameraWhPerShot)
            + videoMinutes * nonNegative(assumptions.cameraWhPerVideoMinute)
            + shootHours * nonNegative(assumptions.cameraStandbyWhPerHour)
        let cameraWh = Double(cameraCount) * cameraPerBody

        // Android offload reduces Apple preview and transfer demand to 40%.
        // Heavy processing remains entirely on the selected Apple devices.
        let offloadFactor = worksheet.androidOffload ? 0.4 : 1.0
        let previewWh = shootHours * nonNegative(assumptions.applePreviewWhPerDeviceHour) * offloadFactor
        let transferWh = transferGB * nonNegative(assumptions.appleTransferWhPerGB) * offloadFactor
        let heavyWh = heavyHours * nonNegative(assumptions.appleHeavyProcessingWhPerDeviceHour)
        let appleWh = Double(appleDeviceCount) * (previewWh + transferWh + heavyWh)

        let totalWh = cameraWh + appleWh
        let reservePercent = nonNegative(worksheet.reservePercent)
        let reserveWh = totalWh * reservePercent / 100
        let requiredWh = totalWh + reserveWh
        let efficiency = normalizedEfficiency(worksheet.powerBankEfficiency)

        // Resolve once so legacy items with generated unit IDs still deduplicate correctly.
        let unitsByItemID = Dictionary(uniqueKeysWithValues: inventory.map {
            ($0.id, $0.resolvedBatteryUnits)
        })
        var allocatedUnitIDs = Set<UUID>()
        let packedWh = packedEnergy(
            checklist: checklist,
            inventory: inventory,
            unitsByItemID: unitsByItemID,
            efficiency: efficiency,
            allocatedUnitIDs: &allocatedUnitIDs
        )
        let shortfallWh = max(0, requiredWh - packedWh)
        let suggestions = recommendations(
            deficitWh: shortfallWh,
            checklist: checklist,
            inventory: inventory,
            unitsByItemID: unitsByItemID,
            allocatedUnitIDs: allocatedUnitIDs,
            efficiency: efficiency
        )
        let suggestedWh = suggestions.reduce(0) { $0 + $1.availableWh }
        let uncoveredWh = max(0, shortfallWh - suggestedWh)

        return EnergyPlan(
            cameraWh: cameraWh,
            appleWh: appleWh,
            totalWh: totalWh,
            reserveWh: reserveWh,
            requiredWh: requiredWh,
            packedWh: packedWh,
            shortfallWh: shortfallWh,
            suggestions: suggestions,
            uncoveredWh: uncoveredWh
        )
    }

    /// Explicitly applies suggestions through the store's normal checklist semantics.
    /// Planning itself never mutates inventory, checklists, charge levels, or packing state.
    @MainActor
    @discardableResult
    static func applySuggestions(
        _ suggestions: [EnergySuggestion],
        to listID: UUID,
        store: GearPlannerStore
    ) -> Int {
        guard let initialList = store.lists.first(where: { $0.id == listID }) else { return 0 }
        let unitsByItemID = Dictionary(uniqueKeysWithValues: store.inventory.map {
            ($0.id, $0.resolvedBatteryUnits)
        })
        var allocated = Set<UUID>()
        _ = packedEnergy(
            checklist: initialList,
            inventory: store.inventory,
            unitsByItemID: unitsByItemID,
            efficiency: 1,
            allocatedUnitIDs: &allocated
        )

        var appliedCount = 0
        for suggestion in suggestions {
            guard suggestion.availableWh > 0,
                  let item = store.inventory.first(where: { $0.id == suggestion.itemID }),
                  let units = unitsByItemID[suggestion.itemID],
                  units.indices.contains(suggestion.unitIndex) else { continue }
            let unit = units[suggestion.unitIndex]
            // Explicit units have stable IDs. Legacy/generated units use array position.
            guard unit.chargePercent > 0,
                  !item.batteryUnits.indices.contains(suggestion.unitIndex)
                    || unit.id == suggestion.unitID,
                  !allocated.contains(unit.id) else { continue }

            if var entry = store.lists.first(where: { $0.id == listID })?.entries.first(where: {
                $0.category == .power && $0.gearItemID == item.id
            }) {
                entry.quantity = max(1, entry.quantity) + 1
                store.updateEntry(entry, in: listID)
            } else {
                var entry = GearChecklistEntry(from: item)
                entry.quantity = 1
                entry.isPacked = false
                store.addEntry(entry, to: listID)
            }
            allocated.insert(unit.id)
            appliedCount += 1
        }
        return appliedCount
    }

    private static func packedEnergy(
        checklist: GearPackingList,
        inventory: [GearItem],
        unitsByItemID: [UUID: [GearBatteryUnit]],
        efficiency: Double,
        allocatedUnitIDs: inout Set<UUID>
    ) -> Double {
        var packedWh = 0.0
        for entry in checklist.entries {
            if entry.category == .tablets {
                if let energy = positive(entry.specs.energyCapacityWh) {
                    packedWh += energy * Double(max(1, entry.quantity))
                }
                continue
            }
            guard entry.category == .power,
                  entry.specs.powerKind == .cameraBattery
                    || entry.specs.powerKind == .powerBank
                    || entry.specs.powerKind == nil else { continue }

            if let item = linkedItem(for: entry, inventory: inventory), item.isTrackablePowerItem {
                var unitsToAllocate = max(1, entry.quantity)
                for unit in unitsByItemID[item.id] ?? []
                where unitsToAllocate > 0 && !allocatedUnitIDs.contains(unit.id) {
                    allocatedUnitIDs.insert(unit.id)
                    unitsToAllocate -= 1
                    guard let fullWh = fullDeliverableWh(specs: item.specs, efficiency: efficiency) else {
                        continue
                    }
                    packedWh += fullWh * Double(min(100, max(0, unit.chargePercent))) / 100
                }
            } else if let fullWh = fullDeliverableWh(specs: entry.specs, efficiency: efficiency) {
                // Unlinked entries have no unit charge records, so their specs represent full units.
                packedWh += fullWh * Double(max(1, entry.quantity))
            }
        }
        return packedWh
    }

    private static func recommendations(
        deficitWh: Double,
        checklist: GearPackingList,
        inventory: [GearItem],
        unitsByItemID: [UUID: [GearBatteryUnit]],
        allocatedUnitIDs: Set<UUID>,
        efficiency: Double
    ) -> [EnergySuggestion] {
        guard deficitWh > 0 else { return [] }
        let batteryModels = Set(
            checklist.entries
                .filter { $0.category == .cameraBody }
                .map { normalizedModel($0.specs.batteryModel) }
                .filter { !$0.isEmpty }
        )

        var candidates: [EnergySuggestion] = []
        for item in inventory where item.isTrackablePowerItem {
            let kind: EnergySuggestionKind = item.isPowerBank ? .powerBank : .cameraBattery
            if kind == .cameraBattery {
                guard !batteryModels.isEmpty else { continue }
                let candidateModels = Set(
                    [item.specs.batteryType, item.specs.batteryModel]
                        .map(normalizedModel)
                        .filter { !$0.isEmpty }
                )
                guard !batteryModels.isDisjoint(with: candidateModels) else { continue }
            }
            guard let fullWh = fullDeliverableWh(specs: item.specs, efficiency: efficiency) else {
                continue
            }
            for (unitIndex, unit) in (unitsByItemID[item.id] ?? []).enumerated()
            where !allocatedUnitIDs.contains(unit.id) && unit.chargePercent > 0 {
                let availableWh = fullWh * Double(min(100, unit.chargePercent)) / 100
                guard availableWh > 0 else { continue }
                candidates.append(
                    EnergySuggestion(
                        itemID: item.id,
                        unitID: unit.id,
                        itemName: item.name,
                        unitLabel: unit.label,
                        unitIndex: unitIndex,
                        availableWh: availableWh,
                        kind: kind
                    )
                )
            }
        }

        candidates.sort {
            if abs($0.availableWh - $1.availableWh) > 0.000_000_1 {
                return $0.availableWh > $1.availableWh
            }
            let nameOrder = $0.itemName.localizedStandardCompare($1.itemName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return $0.unitID.uuidString < $1.unitID.uuidString
        }

        var remaining = deficitWh
        var result: [EnergySuggestion] = []
        for candidate in candidates where remaining > 0.000_000_1 {
            result.append(candidate)
            remaining -= candidate.availableWh
        }
        return result
    }

    private static func linkedItem(
        for entry: GearChecklistEntry,
        inventory: [GearItem]
    ) -> GearItem? {
        if let gearItemID = entry.gearItemID,
           let item = inventory.first(where: { $0.id == gearItemID }) {
            return item
        }
        let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return inventory.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }

    private static func fullDeliverableWh(specs: GearSpecs, efficiency: Double) -> Double? {
        if specs.powerKind == .powerBank {
            // Rated output already includes internal conversion and must not be derated again.
            if let rated = positive(specs.ratedOutputWh) { return rated }
            guard let cellWh = positive(PowerChargeCalculator.effectiveEnergyWh(for: specs)) else {
                return nil
            }
            return cellWh * efficiency
        }
        guard specs.powerKind == .cameraBattery || specs.powerKind == nil else { return nil }
        return positive(PowerChargeCalculator.effectiveEnergyWh(for: specs))
    }

    private static func normalizedModel(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
            .lowercased()
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func nonNegative(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }

    private static func normalizedEfficiency(_ value: Double) -> Double {
        guard value.isFinite else { return 0.8 }
        return min(1, max(0, value))
    }
}
