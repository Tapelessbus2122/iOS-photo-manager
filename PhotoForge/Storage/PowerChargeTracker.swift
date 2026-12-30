import Foundation

enum BatteryChargeStatus: String, CaseIterable, Hashable, Sendable {
    case full
    case partial
    case low
    case depleted

    var title: String {
        switch self {
        case .full: return "Ready"
        case .partial: return "Partial"
        case .low: return "Low"
        case .depleted: return "Depleted"
        }
    }

    var symbol: String {
        switch self {
        case .full: return "battery.100"
        case .partial: return "battery.50"
        case .low: return "battery.25"
        case .depleted: return "battery.0"
        }
    }

    init(chargePercent: Int) {
        let clamped = min(100, max(0, chargePercent))
        switch clamped {
        case 80...100: self = .full
        case 40..<80: self = .partial
        case 1..<40: self = .low
        default: self = .depleted
        }
    }
}

struct GearBatteryUnit: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var label: String
    var chargePercent: Int
    var lastChargedAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, label, chargePercent, lastChargedAt
    }

    init(
        id: UUID = UUID(),
        label: String = "#1",
        chargePercent: Int = 100,
        lastChargedAt: Date? = nil
    ) {
        self.id = id
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = trimmed.isEmpty ? "#1" : trimmed
        self.chargePercent = min(100, max(0, chargePercent))
        self.lastChargedAt = lastChargedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let decodedLabel = (try container.decodeIfPresent(String.self, forKey: .label) ?? "#1")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        label = decodedLabel.isEmpty ? "#1" : decodedLabel
        chargePercent = min(100, max(0, try container.decodeIfPresent(Int.self, forKey: .chargePercent) ?? 100))
        lastChargedAt = try container.decodeIfPresent(Date.self, forKey: .lastChargedAt)
    }

    var status: BatteryChargeStatus {
        BatteryChargeStatus(chargePercent: chargePercent)
    }
}

struct PowerTopUpOutcome: Equatable, Sendable {
    let newSourcePercent: Int
    let newTargetPercent: Int
    let sourceMAhDeducted: Int
    let targetMAhAdded: Int
    let energyTransferredWh: Double
    let sourceEnergyConsumedWh: Double
    let targetReachedFull: Bool
}

enum PowerChargeCalculator {
    static let defaultPowerBankEfficiency: Double = 0.80
    static let lowChargeWarningThreshold: Int = 80
    static let defaultStaleChargeDays: Int = 30

    static func nominalVoltage(for specs: GearSpecs) -> Double {
        if let voltage = specs.voltageV, voltage > 0 {
            return voltage
        }
        return specs.powerKind == .cameraBattery ? 7.2 : 3.6
    }

    static func effectiveCapacityMAh(for specs: GearSpecs) -> Int? {
        if let mAh = specs.capacityMAh, mAh > 0 {
            return mAh
        }
        if let wh = specs.energyCapacityWh, wh > 0 {
            let voltage = nominalVoltage(for: specs)
            return max(1, Int(((wh / voltage) * 1000.0).rounded()))
        }
        return nil
    }

    static func effectiveEnergyWh(for specs: GearSpecs) -> Double? {
        if let wh = specs.energyCapacityWh, wh > 0 {
            return wh
        }
        if let mAh = specs.capacityMAh, mAh > 0 {
            let voltage = nominalVoltage(for: specs)
            return (Double(mAh) * voltage) / 1000.0
        }
        return nil
    }

    static func remainingMAh(capacityMAh: Int?, percent: Int) -> Int? {
        guard let capacityMAh, capacityMAh > 0 else { return nil }
        let clamped = min(100, max(0, percent))
        return Int((Double(capacityMAh) * Double(clamped) / 100.0).rounded())
    }

    static func remainingWh(energyWh: Double?, percent: Int) -> Double? {
        guard let energyWh, energyWh > 0 else { return nil }
        let clamped = min(100, max(0, percent))
        return energyWh * Double(clamped) / 100.0
    }

    static func percent(forRemainingMAh remainingMAh: Int, capacityMAh: Int) -> Int {
        guard capacityMAh > 0 else { return 0 }
        let clamped = min(capacityMAh, max(0, remainingMAh))
        return min(100, max(0, Int((Double(clamped) / Double(capacityMAh) * 100.0).rounded())))
    }

    static func estimatedFullRecharges(
        powerBankRemainingWh: Double,
        targetBatteryWh: Double,
        efficiency: Double = defaultPowerBankEfficiency
    ) -> Double {
        guard powerBankRemainingWh > 0, targetBatteryWh > 0, efficiency > 0 else { return 0 }
        return (powerBankRemainingWh * efficiency) / targetBatteryWh
    }

    static func topUpTransfer(
        sourceSpecs: GearSpecs,
        sourceCurrentPercent: Int,
        targetSpecs: GearSpecs,
        targetCurrentPercent: Int,
        efficiency: Double = defaultPowerBankEfficiency
    ) -> PowerTopUpOutcome? {
        guard let sourceFullWh = effectiveEnergyWh(for: sourceSpecs), sourceFullWh > 0,
              let targetFullWh = effectiveEnergyWh(for: targetSpecs), targetFullWh > 0,
              efficiency > 0 else {
            return nil
        }

        let sourcePct = min(100, max(0, sourceCurrentPercent))
        let targetPct = min(100, max(0, targetCurrentPercent))

        let sourceRemainingWh = sourceFullWh * Double(sourcePct) / 100.0
        let targetRemainingWh = targetFullWh * Double(targetPct) / 100.0
        let targetNeededWh = max(0, targetFullWh - targetRemainingWh)

        guard sourceRemainingWh > 0, targetNeededWh > 0 else {
            return PowerTopUpOutcome(
                newSourcePercent: sourcePct,
                newTargetPercent: targetPct,
                sourceMAhDeducted: 0,
                targetMAhAdded: 0,
                energyTransferredWh: 0,
                sourceEnergyConsumedWh: 0,
                targetReachedFull: targetPct >= 100
            )
        }

        let clampedEfficiency = min(1.0, max(0.1, efficiency))
        let maxDeliverableWh = sourceRemainingWh * clampedEfficiency
        let deliveredWh = min(targetNeededWh, maxDeliverableWh)
        let consumedSourceWh = min(sourceRemainingWh, deliveredWh / clampedEfficiency)

        let nextSourceWh = max(0, sourceRemainingWh - consumedSourceWh)
        let nextTargetWh = min(targetFullWh, targetRemainingWh + deliveredWh)

        let newSourcePercent = min(100, max(0, Int(((nextSourceWh / sourceFullWh) * 100.0).rounded())))
        let newTargetPercent: Int
        if deliveredWh >= targetNeededWh - 0.01 {
            newTargetPercent = 100
        } else {
            newTargetPercent = min(100, max(targetPct, Int(((nextTargetWh / targetFullWh) * 100.0).rounded())))
        }

        let sourceCapMAh = effectiveCapacityMAh(for: sourceSpecs) ?? 0
        let targetCapMAh = effectiveCapacityMAh(for: targetSpecs) ?? 0
        let oldSourceMAh = remainingMAh(capacityMAh: sourceCapMAh, percent: sourcePct) ?? 0
        let newSourceMAh = remainingMAh(capacityMAh: sourceCapMAh, percent: newSourcePercent) ?? 0
        let oldTargetMAh = remainingMAh(capacityMAh: targetCapMAh, percent: targetPct) ?? 0
        let newTargetMAh = remainingMAh(capacityMAh: targetCapMAh, percent: newTargetPercent) ?? 0

        return PowerTopUpOutcome(
            newSourcePercent: newSourcePercent,
            newTargetPercent: newTargetPercent,
            sourceMAhDeducted: max(0, oldSourceMAh - newSourceMAh),
            targetMAhAdded: max(0, newTargetMAh - oldTargetMAh),
            energyTransferredWh: deliveredWh,
            sourceEnergyConsumedWh: consumedSourceWh,
            targetReachedFull: newTargetPercent >= 100
        )
    }

    static func isStaleCharge(
        lastChargedAt: Date?,
        chargePercent: Int,
        now: Date = Date(),
        staleDays: Int = defaultStaleChargeDays
    ) -> Bool {
        guard let lastChargedAt, chargePercent > 0 else { return false }
        return now.timeIntervalSince(lastChargedAt) > Double(max(1, staleDays)) * 86_400.0
    }

    static func formattedMAh(_ mAh: Int) -> String {
        "\(formattedInteger(mAh)) mAh"
    }

    private static let intFormatterLock = NSLock()
    private static let intFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    static func formattedInteger(_ value: Int) -> String {
        intFormatterLock.lock()
        defer { intFormatterLock.unlock() }
        return intFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func synchronizedUnits(_ existing: [GearBatteryUnit], quantity: Int) -> [GearBatteryUnit] {
        let targetCount = max(1, quantity)
        if existing.count == targetCount {
            return existing.enumerated().map { idx, unit in
                var copy = unit
                if copy.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    copy.label = "#\(idx + 1)"
                }
                copy.chargePercent = min(100, max(0, copy.chargePercent))
                return copy
            }
        }
        if existing.count > targetCount {
            return Array(existing.prefix(targetCount))
        }
        var result = existing
        for idx in existing.count..<targetCount {
            result.append(GearBatteryUnit(label: "#\(idx + 1)", chargePercent: 100, lastChargedAt: nil))
        }
        return result
    }
}

extension GearItem {
    var isTrackablePowerItem: Bool {
        guard category == .power else { return false }
        if specs.powerKind == .cameraBattery || specs.powerKind == .powerBank {
            return true
        }
        if specs.powerKind == nil {
            return (PowerChargeCalculator.effectiveCapacityMAh(for: specs) ?? 0) > 0
                || !specs.batteryType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return false
    }

    var isPowerBank: Bool {
        category == .power && specs.powerKind == .powerBank
    }

    var resolvedBatteryUnits: [GearBatteryUnit] {
        guard isTrackablePowerItem else { return [] }
        return PowerChargeCalculator.synchronizedUnits(batteryUnits, quantity: defaultQuantity)
    }

    var unitCapacityMAh: Int? {
        PowerChargeCalculator.effectiveCapacityMAh(for: specs)
    }

    var unitEnergyWh: Double? {
        PowerChargeCalculator.effectiveEnergyWh(for: specs)
    }

    var totalRatedMAh: Int {
        guard let unitCapacityMAh, unitCapacityMAh > 0 else { return 0 }
        return unitCapacityMAh * max(1, defaultQuantity)
    }

    var totalRemainingMAh: Int {
        guard let unitCapacityMAh, unitCapacityMAh > 0 else { return 0 }
        return resolvedBatteryUnits.reduce(0) { sum, unit in
            sum + (PowerChargeCalculator.remainingMAh(capacityMAh: unitCapacityMAh, percent: unit.chargePercent) ?? 0)
        }
    }

    var totalRatedWh: Double {
        guard let unitEnergyWh, unitEnergyWh > 0 else { return 0 }
        return unitEnergyWh * Double(max(1, defaultQuantity))
    }

    var totalRemainingWh: Double {
        guard let unitEnergyWh, unitEnergyWh > 0 else { return 0 }
        return resolvedBatteryUnits.reduce(0) { sum, unit in
            sum + (PowerChargeCalculator.remainingWh(energyWh: unitEnergyWh, percent: unit.chargePercent) ?? 0)
        }
    }

    var averageChargePercent: Int {
        let units = resolvedBatteryUnits
        guard !units.isEmpty else { return 100 }
        let total = units.reduce(0) { $0 + $1.chargePercent }
        return Int((Double(total) / Double(units.count)).rounded())
    }

    var lowestChargePercent: Int {
        resolvedBatteryUnits.map(\.chargePercent).min() ?? 100
    }

    var readyUnitCount: Int {
        resolvedBatteryUnits.filter { $0.chargePercent >= PowerChargeCalculator.lowChargeWarningThreshold }.count
    }

    var lowChargeUnitCount: Int {
        resolvedBatteryUnits.filter { $0.chargePercent < PowerChargeCalculator.lowChargeWarningThreshold }.count
    }

    func staleChargeUnitCount(now: Date = Date()) -> Int {
        resolvedBatteryUnits.filter {
            PowerChargeCalculator.isStaleCharge(lastChargedAt: $0.lastChargedAt, chargePercent: $0.chargePercent, now: now)
        }.count
    }

    var chargeSummaryText: String {
        let units = resolvedBatteryUnits
        guard !units.isEmpty else { return "" }
        if units.count == 1, let unit = units.first {
            if let unitCap = unitCapacityMAh,
               let rem = PowerChargeCalculator.remainingMAh(capacityMAh: unitCap, percent: unit.chargePercent) {
                return "\(PowerChargeCalculator.formattedInteger(rem)) / \(PowerChargeCalculator.formattedMAh(unitCap)) · \(unit.chargePercent)%"
            }
            return "\(unit.chargePercent)%"
        } else {
            let ready = readyUnitCount
            if totalRatedMAh > 0 {
                return "\(ready)/\(units.count) ≥80% · \(PowerChargeCalculator.formattedInteger(totalRemainingMAh)) / \(PowerChargeCalculator.formattedMAh(totalRatedMAh))"
            }
            return "\(ready)/\(units.count) ≥80% · avg \(averageChargePercent)%"
        }
    }
}
