import SwiftUI
import UIKit

@MainActor
extension BatteryChargeStatus {
    var color: Color {
        switch self {
        case .full: return Theme.success
        case .partial: return Theme.accent
        case .low: return .orange
        case .depleted: return Theme.danger
        }
    }
}

private enum PowerDashboardFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case needsCharge = "Needs Charge"
    case cameraBatteries = "Batteries"
    case powerBanks = "Power Banks"

    var id: String { rawValue }
}

private struct PowerTopUpTarget: Identifiable {
    let itemID: UUID
    let unitIndex: Int
    var id: String { "\(itemID.uuidString)-\(unitIndex)" }
}

private struct PowerMAhEditTarget: Identifiable {
    let itemID: UUID
    let unitIndex: Int
    let itemName: String
    let unitLabel: String
    let maxMAh: Int
    var id: String { "\(itemID.uuidString)-\(unitIndex)" }
}

private struct PowerUnitLabelEditTarget: Identifiable {
    let itemID: UUID
    let unitIndex: Int
    let itemName: String
    var id: String { "\(itemID.uuidString)-\(unitIndex)" }
}

struct PowerChargeDashboardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    @State private var filter: PowerDashboardFilter = .all
    @State private var topUpTarget: PowerTopUpTarget?
    @State private var mAhEditTarget: PowerMAhEditTarget?
    @State private var mAhInputText = ""
    @State private var labelEditTarget: PowerUnitLabelEditTarget?
    @State private var labelInputText = ""
    @State private var statusBanner: String?

    private var powerItems: [GearItem] {
        gearPlanner.trackablePowerItems
    }

    private var filteredItems: [GearItem] {
        powerItems.filter { item in
            switch filter {
            case .all:
                return true
            case .needsCharge:
                return item.lowChargeUnitCount > 0 || item.staleChargeUnitCount() > 0
            case .cameraBatteries:
                return !item.isPowerBank
            case .powerBanks:
                return item.isPowerBank
            }
        }
    }

    private var totalUnitsCount: Int {
        powerItems.reduce(0) { $0 + $1.resolvedBatteryUnits.count }
    }

    private var readyUnitsCount: Int {
        powerItems.reduce(0) { $0 + $1.readyUnitCount }
    }

    private var cameraTotalRemainingMAh: Int {
        gearPlanner.cameraBatteryItems.reduce(0) { $0 + $1.totalRemainingMAh }
    }

    private var cameraTotalRatedMAh: Int {
        gearPlanner.cameraBatteryItems.reduce(0) { $0 + $1.totalRatedMAh }
    }

    private var cameraTotalRemainingWh: Double {
        gearPlanner.cameraBatteryItems.reduce(0) { $0 + $1.totalRemainingWh }
    }

    private var bankTotalRemainingMAh: Int {
        gearPlanner.powerBankItems.reduce(0) { $0 + $1.totalRemainingMAh }
    }

    private var bankTotalRatedMAh: Int {
        gearPlanner.powerBankItems.reduce(0) { $0 + $1.totalRatedMAh }
    }

    private var bankTotalRemainingWh: Double {
        gearPlanner.powerBankItems.reduce(0) { $0 + $1.totalRemainingWh }
    }

    private var hasAvailablePowerBankCharge: Bool {
        gearPlanner.powerBankItems.contains { item in
            item.unitEnergyWh != nil && item.resolvedBatteryUnits.contains { $0.chargePercent > 0 }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let statusBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "bolt.fill")
                                .foregroundStyle(Theme.success)
                            Text(statusBanner)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Button {
                                self.statusBanner = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                    }

                    if powerItems.isEmpty {
                        emptyStateCard
                    } else {
                        readinessSummaryCard
                        filterBar

                        if filteredItems.isEmpty {
                            Card {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Nothing in this filter")
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text("Switch back to All to inspect all batteries and power banks in your Gear Locker.")
                                        .font(.system(size: 12, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        } else {
                            ForEach(filteredItems) { item in
                                powerItemCard(item)
                            }
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 30)
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Power & Charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $topUpTarget) { target in
                PowerTopUpSheet(targetItemID: target.itemID, targetUnitIndex: target.unitIndex) { outcomeMessage in
                    statusBanner = outcomeMessage
                }
            }
            .alert(
                "Set Remaining mAh",
                isPresented: Binding(
                    get: { mAhEditTarget != nil },
                    set: { if !$0 { mAhEditTarget = nil } }
                )
            ) {
                TextField("Remaining mAh", text: $mAhInputText)
                    .keyboardType(.numberPad)
                Button("Apply") {
                    if let target = mAhEditTarget,
                       let value = Int(mAhInputText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")) {
                        gearPlanner.updateBatteryUnitByRemainingMAh(
                            itemID: target.itemID,
                            unitIndex: target.unitIndex,
                            remainingMAh: value
                        )
                    }
                    mAhEditTarget = nil
                }
                Button("Cancel", role: .cancel) { mAhEditTarget = nil }
            } message: {
                if let target = mAhEditTarget {
                    Text("\(target.itemName) (\(target.unitLabel)) — rated max \(PowerChargeCalculator.formattedMAh(target.maxMAh)).")
                }
            }
            .alert(
                "Label Battery Unit",
                isPresented: Binding(
                    get: { labelEditTarget != nil },
                    set: { if !$0 { labelEditTarget = nil } }
                )
            ) {
                TextField("Sticker or slot label (e.g. A, In Body)", text: $labelInputText)
                Button("Save") {
                    if let target = labelEditTarget,
                       let item = gearPlanner.inventory.first(where: { $0.id == target.itemID }),
                       item.resolvedBatteryUnits.indices.contains(target.unitIndex) {
                        let currentPct = item.resolvedBatteryUnits[target.unitIndex].chargePercent
                        gearPlanner.updateBatteryUnit(
                            itemID: target.itemID,
                            unitIndex: target.unitIndex,
                            chargePercent: currentPct,
                            label: labelInputText,
                            markChargedNow: false
                        )
                    }
                    labelEditTarget = nil
                }
                Button("Cancel", role: .cancel) { labelEditTarget = nil }
            } message: {
                if let target = labelEditTarget {
                    Text("Set a short sticker or slot label for \(target.itemName) #\(target.unitIndex + 1).")
                }
            }
        }
    }

    private var emptyStateCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("No batteries or power banks in your Locker", systemImage: "battery.100.bolt")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("Add Sony NP-FZ100 / DJI Osmo Action batteries or USB-C power banks from the Gear Database into your Locker to track exact remaining mAh, Wh, recharge headroom, and low-charge packing warnings.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var readinessSummaryCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        SectionLabel(text: "Locker Power Reserve")
                        Text("\(readyUnitsCount) of \(totalUnitsCount) units ready (≥80%)")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Spacer()
                    if readyUnitsCount < totalUnitsCount {
                        Button {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            gearPlanner.chargeAllPowerGearToFull()
                            statusBanner = "Charged all \(totalUnitsCount) units to 100%."
                        } label: {
                            Label("Charge All 100%", systemImage: "bolt.fill")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.accentSoft, in: Capsule())
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Pill(text: "All Ready", tone: Theme.success)
                    }
                }

                HStack(spacing: 10) {
                    summaryMetricBox(
                        title: "Camera Batteries",
                        remainingMAh: cameraTotalRemainingMAh,
                        ratedMAh: cameraTotalRatedMAh,
                        remainingWh: cameraTotalRemainingWh,
                        countLabel: "\(gearPlanner.cameraBatteryItems.reduce(0) { $0 + $1.resolvedBatteryUnits.count }) cells"
                    )
                    summaryMetricBox(
                        title: "Power Banks",
                        remainingMAh: bankTotalRemainingMAh,
                        ratedMAh: bankTotalRatedMAh,
                        remainingWh: bankTotalRemainingWh,
                        countLabel: "\(gearPlanner.powerBankItems.reduce(0) { $0 + $1.resolvedBatteryUnits.count }) packs"
                    )
                }
            }
        }
    }

    private func summaryMetricBox(
        title: String,
        remainingMAh: Int,
        ratedMAh: Int,
        remainingWh: Double,
        countLabel: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(countLabel)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            if ratedMAh > 0 {
                Text("\(PowerChargeCalculator.formattedInteger(remainingMAh)) mAh")
                    .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                Text("of \(PowerChargeCalculator.formattedMAh(ratedMAh)) · \(GearSpecs.formatDecimal(remainingWh, maxFractionDigits: 1)) Wh")
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            } else {
                Text("None")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PowerDashboardFilter.allCases) { option in
                    let active = filter == option
                    Button {
                        filter = option
                    } label: {
                        Text(option.rawValue)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(active ? Theme.accentSoft : Theme.surfaceRaised)
                            )
                            .overlay(
                                Capsule().strokeBorder(active ? Theme.accent : Color.white.opacity(0.06), lineWidth: 1)
                            )
                            .foregroundStyle(active ? Theme.accent : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func powerItemCard(_ item: GearItem) -> some View {
        let units = item.resolvedBatteryUnits
        let unitCapMAh = item.unitCapacityMAh
        let unitWh = item.unitEnergyWh
        let lowestStatus = BatteryChargeStatus(chargePercent: item.lowestChargePercent)

        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: item.isPowerBank ? "battery.100.bolt" : "battery.100")
                                .font(.system(size: 13))
                                .foregroundStyle(lowestStatus.color)
                            Text(item.name)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                        }
                        HStack(spacing: 8) {
                            Pill(
                                text: item.isPowerBank ? "Power Bank" : "Camera Battery",
                                tone: item.isPowerBank ? Theme.accent : Theme.textSecondary
                            )
                            if item.totalRatedMAh > 0 {
                                Text("\(PowerChargeCalculator.formattedInteger(item.totalRemainingMAh)) / \(PowerChargeCalculator.formattedMAh(item.totalRatedMAh))")
                                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            if item.totalRatedWh > 0 {
                                Text("\(GearSpecs.formatDecimal(item.totalRemainingWh, maxFractionDigits: 1)) / \(GearSpecs.formatDecimal(item.totalRatedWh, maxFractionDigits: 1)) Wh")
                                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    if units.count > 1 && item.lowChargeUnitCount > 0 {
                        Button {
                            gearPlanner.chargeAllUnitsToFull(itemID: item.id)
                        } label: {
                            Pill(text: "All 100%", tone: Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if item.isPowerBank && item.totalRemainingWh > 0 {
                    rechargeEstimateSection(for: item)
                }

                Divider().background(Theme.divider)

                VStack(spacing: 12) {
                    ForEach(Array(units.enumerated()), id: \.element.id) { index, unit in
                        unitRow(
                            item: item,
                            unit: unit,
                            index: index,
                            totalUnits: units.count,
                            unitCapMAh: unitCapMAh,
                            unitWh: unitWh
                        )
                        if index < units.count - 1 {
                            Divider().background(Theme.divider.opacity(0.6))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rechargeEstimateSection(for bank: GearItem) -> some View {
        let targets: [(name: String, wh: Double)] = {
            var list: [(name: String, wh: Double)] = []
            for bat in gearPlanner.cameraBatteryItems {
                guard let wh = bat.unitEnergyWh, wh > 0 else { continue }
                let label = bat.specs.batteryType.isEmpty ? bat.name : bat.specs.batteryType
                if !list.contains(where: { $0.name.caseInsensitiveCompare(label) == .orderedSame }) {
                    list.append((label, wh))
                }
            }
            if list.isEmpty {
                list = [("NP-FZ100 (16.4 Wh)", 16.4), ("Osmo Action (6.8 Wh)", 6.8)]
            }
            return Array(list.prefix(4))
        }()

        VStack(alignment: .leading, spacing: 6) {
            Text("Estimated recharges (~80% efficiency)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(targets, id: \.name) { target in
                        let count = PowerChargeCalculator.estimatedFullRecharges(
                            powerBankRemainingWh: bank.totalRemainingWh,
                            targetBatteryWh: target.wh
                        )
                        Pill(
                            text: String(format: "~%.1f× %@", count, target.name),
                            tone: Theme.success
                        )
                    }
                }
            }
        }
    }

    private func unitRow(
        item: GearItem,
        unit: GearBatteryUnit,
        index: Int,
        totalUnits: Int,
        unitCapMAh: Int?,
        unitWh: Double?
    ) -> some View {
        let status = unit.status
        let remMAh = PowerChargeCalculator.remainingMAh(capacityMAh: unitCapMAh, percent: unit.chargePercent)
        let remWh = PowerChargeCalculator.remainingWh(energyWh: unitWh, percent: unit.chargePercent)
        let isStale = PowerChargeCalculator.isStaleCharge(
            lastChargedAt: unit.lastChargedAt,
            chargePercent: unit.chargePercent
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    labelEditTarget = PowerUnitLabelEditTarget(itemID: item.id, unitIndex: index, itemName: item.name)
                    labelInputText = unit.label
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: status.symbol)
                            .foregroundStyle(status.color)
                        Text(totalUnits > 1 ? unit.label : (unit.label == "#1" ? "Pack" : unit.label))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Image(systemName: "pencil")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .buttonStyle(.plain)

                if let remMAh, let unitCapMAh {
                    Text("\(PowerChargeCalculator.formattedInteger(remMAh)) / \(PowerChargeCalculator.formattedMAh(unitCapMAh))")
                        .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                }

                if let remWh {
                    Text("· \(GearSpecs.formatDecimal(remWh, maxFractionDigits: 1)) Wh")
                        .font(.system(size: 11, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer()

                Pill(text: "\(unit.chargePercent)%", tone: status.color)
            }

            GeometryReader { geo in
                let fraction = CGFloat(unit.chargePercent) / 100.0
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surfaceRaised)
                    Capsule()
                        .fill(status.color)
                        .frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 6)

            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { Double(unit.chargePercent) },
                        set: { newVal in
                            gearPlanner.updateBatteryUnit(
                                itemID: item.id,
                                unitIndex: index,
                                chargePercent: Int(newVal.rounded())
                            )
                        }
                    ),
                    in: 0...100,
                    step: 5
                )
                .tint(status.color)
            }

            HStack(spacing: 6) {
                ForEach([0, 25, 50, 75, 100], id: \.self) { preset in
                    let active = unit.chargePercent == preset
                    Button {
                        gearPlanner.updateBatteryUnit(
                            itemID: item.id,
                            unitIndex: index,
                            chargePercent: preset
                        )
                    } label: {
                        Text("\(preset)%")
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(active ? status.color.opacity(0.22) : Theme.surfaceRaised)
                            )
                            .foregroundStyle(active ? status.color : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if let unitCapMAh {
                    Button {
                        mAhEditTarget = PowerMAhEditTarget(
                            itemID: item.id,
                            unitIndex: index,
                            itemName: item.name,
                            unitLabel: unit.label,
                            maxMAh: unitCapMAh
                        )
                        mAhInputText = String(remMAh ?? unitCapMAh)
                    } label: {
                        Text("Set mAh")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Theme.surfaceRaised, in: Capsule())
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .buttonStyle(.plain)
                }

                if !item.isPowerBank && unit.chargePercent < 100 && hasAvailablePowerBankCharge {
                    Button {
                        topUpTarget = PowerTopUpTarget(itemID: item.id, unitIndex: index)
                    } label: {
                        Label("Top Up", systemImage: "bolt.fill")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Theme.accentSoft, in: Capsule())
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let lastChargedAt = unit.lastChargedAt {
                HStack(spacing: 4) {
                    if isStale {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                    }
                    Text("Charged \(lastChargedAt.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(isStale ? .orange : Theme.textSecondary)
                }
            }
        }
    }
}

private struct PowerTopUpSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let targetItemID: UUID
    let targetUnitIndex: Int
    let onComplete: (String) -> Void

    @State private var selectedSelectionID: String = ""
    @State private var efficiency: Double = PowerChargeCalculator.defaultPowerBankEfficiency

    private struct BankUnitChoice: Identifiable, Hashable {
        let itemID: UUID
        let unitIndex: Int
        let item: GearItem
        let unit: GearBatteryUnit
        var id: String { "\(itemID.uuidString)|\(unitIndex)" }
    }

    private var targetItem: GearItem? {
        gearPlanner.inventory.first { $0.id == targetItemID }
    }

    private var bankChoices: [BankUnitChoice] {
        var result: [BankUnitChoice] = []
        for bank in gearPlanner.powerBankItems {
            guard (bank.unitEnergyWh ?? 0) > 0 else { continue }
            for (index, unit) in bank.resolvedBatteryUnits.enumerated() where unit.chargePercent > 0 {
                result.append(BankUnitChoice(itemID: bank.id, unitIndex: index, item: bank, unit: unit))
            }
        }
        return result
    }

    private var activeBankChoice: BankUnitChoice? {
        bankChoices.first { $0.id == selectedSelectionID } ?? bankChoices.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let targetItem,
                       targetItem.resolvedBatteryUnits.indices.contains(targetUnitIndex),
                       let activeBank = activeBankChoice {
                        let targetUnit = targetItem.resolvedBatteryUnits[targetUnitIndex]

                        Card(padding: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                SectionLabel(text: "Target Battery")
                                Text("\(targetItem.name) (\(targetUnit.label))")
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                if let cap = targetItem.unitCapacityMAh,
                                   let rem = PowerChargeCalculator.remainingMAh(capacityMAh: cap, percent: targetUnit.chargePercent) {
                                    Text("Currently \(targetUnit.chargePercent)% · \(PowerChargeCalculator.formattedInteger(rem)) / \(PowerChargeCalculator.formattedMAh(cap))")
                                        .font(.system(size: 12, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }

                        Card(padding: 14) {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionLabel(text: "Source Power Bank")
                                ForEach(bankChoices) { choice in
                                    let isSelected = choice.id == activeBank.id
                                    Button {
                                        selectedSelectionID = choice.id
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(choice.item.resolvedBatteryUnits.count > 1 ? "\(choice.item.name) (\(choice.unit.label))" : choice.item.name)
                                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                                    .foregroundStyle(Theme.textPrimary)
                                                if let cap = choice.item.unitCapacityMAh,
                                                   let rem = PowerChargeCalculator.remainingMAh(capacityMAh: cap, percent: choice.unit.chargePercent) {
                                                    Text("\(PowerChargeCalculator.formattedInteger(rem)) / \(PowerChargeCalculator.formattedMAh(cap)) · \(choice.unit.chargePercent)%")
                                                        .font(.system(size: 11, design: .rounded).monospacedDigit())
                                                        .foregroundStyle(Theme.textSecondary)
                                                }
                                            }
                                            Spacer()
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
                                        }
                                        .padding(10)
                                        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("USB-C Conversion Efficiency")
                                            .font(.system(size: 11, design: .rounded))
                                            .foregroundStyle(Theme.textSecondary)
                                        Spacer()
                                        Text("\(Int((efficiency * 100).rounded()))%")
                                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(Theme.textPrimary)
                                    }
                                    Slider(value: $efficiency, in: 0.70...0.92, step: 0.02)
                                        .tint(Theme.accent)
                                }
                            }
                        }

                        if let preview = PowerChargeCalculator.topUpTransfer(
                            sourceSpecs: activeBank.item.specs,
                            sourceCurrentPercent: activeBank.unit.chargePercent,
                            targetSpecs: targetItem.specs,
                            targetCurrentPercent: targetUnit.chargePercent,
                            efficiency: efficiency
                        ) {
                            Card(padding: 14) {
                                VStack(alignment: .leading, spacing: 8) {
                                    SectionLabel(text: "Transfer Preview")
                                    HStack {
                                        Text("Camera Battery")
                                            .foregroundStyle(Theme.textSecondary)
                                        Spacer()
                                        Text("\(targetUnit.chargePercent)% → \(preview.newTargetPercent)% (+\(PowerChargeCalculator.formattedMAh(preview.targetMAhAdded)))")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Theme.success)
                                    }
                                    .font(.system(size: 12, design: .rounded).monospacedDigit())

                                    HStack {
                                        Text("Power Bank")
                                            .foregroundStyle(Theme.textSecondary)
                                        Spacer()
                                        Text("\(activeBank.unit.chargePercent)% → \(preview.newSourcePercent)% (-\(PowerChargeCalculator.formattedMAh(preview.sourceMAhDeducted)) · -\(GearSpecs.formatDecimal(preview.sourceEnergyConsumedWh, maxFractionDigits: 1)) Wh)")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Theme.accent)
                                    }
                                    .font(.system(size: 12, design: .rounded).monospacedDigit())
                                }
                            }

                            Button {
                                if let result = gearPlanner.topUpCameraBattery(
                                    targetItemID: targetItemID,
                                    targetUnitIndex: targetUnitIndex,
                                    fromPowerBankItemID: activeBank.itemID,
                                    sourceUnitIndex: activeBank.unitIndex,
                                    efficiency: efficiency
                                ) {
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                    onComplete("Topped up \(targetItem.name) to \(result.newTargetPercent)% (-\(PowerChargeCalculator.formattedMAh(result.sourceMAhDeducted)) from \(activeBank.item.name)).")
                                    dismiss()
                                }
                            } label: {
                                Label("Apply Top-Up", systemImage: "bolt.fill")
                            }
                            .buttonStyle(PrimaryButtonStyle())
                        }
                    } else {
                        ContentUnavailableView(
                            "No Charged Power Bank",
                            systemImage: "battery.0",
                            description: Text("Add a USB-C power bank with remaining charge to your Gear Locker first.")
                        )
                    }
                }
                .padding(16)
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Top Up from Power Bank")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if selectedSelectionID.isEmpty, let first = bankChoices.first {
                    selectedSelectionID = first.id
                }
            }
        }
    }
}
