import SwiftUI

struct EnergyPlannerSheet: View {
    let listID: UUID

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    @AppStorage("energyPlanner.expectedShots") private var expectedShots = 1_000
    @AppStorage("energyPlanner.videoMinutes") private var videoMinutes = 0.0
    @AppStorage("energyPlanner.shootHours") private var shootHours = 8.0
    @AppStorage("energyPlanner.heavyProcessingHours") private var heavyProcessingHours = 0.0
    @AppStorage("energyPlanner.transferGB") private var transferGB = 20.0
    @AppStorage("energyPlanner.androidOffload") private var androidOffload = true

    @AppStorage("energyPlanner.reservePercent") private var reservePercent = 25.0
    @AppStorage("energyPlanner.efficiencyPercent") private var efficiencyPercent = 80.0
    @AppStorage("energyPlanner.cameraWhPerShot") private var cameraWhPerShot = 0.02
    @AppStorage("energyPlanner.cameraWhPerVideoMinute") private var cameraWhPerVideoMinute = 0.20
    @AppStorage("energyPlanner.cameraStandbyWhPerHour") private var cameraStandbyWhPerHour = 0.50
    @AppStorage("energyPlanner.applePreviewWhPerDeviceHour") private var applePreviewWhPerDeviceHour = 2.0
    @AppStorage("energyPlanner.appleHeavyWhPerDeviceHour") private var appleHeavyWhPerDeviceHour = 8.0
    @AppStorage("energyPlanner.appleTransferWhPerGB") private var appleTransferWhPerGB = 0.20

    @State private var showAssumptions = false
    @State private var addedSuggestionIDs: Set<UUID> = []
    @State private var statusMessage: String?

    private var list: GearPackingList? {
        gearPlanner.lists.first { $0.id == listID }
    }

    private var worksheet: EnergyPlannerWorksheet {
        EnergyPlannerWorksheet(
            expectedShots: max(0, expectedShots),
            videoMinutes: max(0, videoMinutes),
            shootHours: max(0, shootHours),
            heavyProcessingHours: max(0, heavyProcessingHours),
            transferGB: max(0, transferGB),
            androidOffload: androidOffload,
            reservePercent: min(500, max(0, reservePercent)),
            powerBankEfficiency: min(1, max(0.1, efficiencyPercent / 100)),
            assumptions: EnergyPlannerAssumptions(
                cameraWhPerShot: max(0, cameraWhPerShot),
                cameraWhPerVideoMinute: max(0, cameraWhPerVideoMinute),
                cameraStandbyWhPerHour: max(0, cameraStandbyWhPerHour),
                applePreviewWhPerDeviceHour: max(0, applePreviewWhPerDeviceHour),
                appleHeavyProcessingWhPerDeviceHour: max(0, appleHeavyWhPerDeviceHour),
                appleTransferWhPerGB: max(0, appleTransferWhPerGB)
            )
        )
    }

    private var plan: EnergyPlan? {
        guard let list else { return nil }
        return EnergyPlannerCalculator.plan(
            worksheet: worksheet,
            checklist: list,
            inventory: gearPlanner.inventory
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if let list, let plan {
                    Section {
                        Text(list.title)
                            .font(.headline)
                        Text("Estimate shoot-day energy, compare it with this checklist’s packed capacity, and add only the extra charged units you need. Camera bodies and iPhone/iPad-class devices come from the checklist.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Section("Shoot Workload") {
                        TextField("Expected photos", value: $expectedShots, format: .number)
                            .keyboardType(.numberPad)
                        TextField("Video minutes", value: $videoMinutes, format: .number)
                            .keyboardType(.decimalPad)
                        TextField("Shoot-day hours", value: $shootHours, format: .number)
                            .keyboardType(.decimalPad)
                        TextField("Heavy editing / denoise hours per Apple device", value: $heavyProcessingHours, format: .number)
                            .keyboardType(.decimalPad)
                        TextField("Originals transferred (GB)", value: $transferGB, format: .number)
                            .keyboardType(.decimalPad)
                        Toggle("Use Android companion offload", isOn: $androidOffload)
                        if androidOffload {
                            Text("Reduces estimated preview and transfer energy by 60%. Heavy processing still runs on the Apple device.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section {
                        DisclosureGroup("Power Assumptions & Reserve", isExpanded: $showAssumptions) {
                            TextField("Reserve margin (%)", value: $reservePercent, format: .number)
                                .keyboardType(.decimalPad)
                            TextField("Power-bank efficiency (%)", value: $efficiencyPercent, format: .number)
                                .keyboardType(.numberPad)
                            TextField("Camera Wh per photo", value: $cameraWhPerShot, format: .number)
                                .keyboardType(.decimalPad)
                            TextField("Camera Wh per video minute", value: $cameraWhPerVideoMinute, format: .number)
                                .keyboardType(.decimalPad)
                            TextField("Camera standby Wh per hour", value: $cameraStandbyWhPerHour, format: .number)
                                .keyboardType(.decimalPad)
                            TextField("Apple preview Wh per device-hour", value: $applePreviewWhPerDeviceHour, format: .number)
                                .keyboardType(.decimalPad)
                            TextField("Apple heavy processing Wh per device-hour", value: $appleHeavyWhPerDeviceHour, format: .number)
                                .keyboardType(.decimalPad)
                            TextField("Apple transfer Wh per GB", value: $appleTransferWhPerGB, format: .number)
                                .keyboardType(.decimalPad)
                        }
                    } footer: {
                        Text("These are editable planning assumptions, not manufacturer claims. Reserve defaults to 25%. Power-bank efficiency applies only when Rated Output Wh is not supplied.")
                    }

                    Section("Energy Budget") {
                        energyRow("Camera bodies", value: plan.cameraWh)
                        energyRow("iPhone / iPad devices", value: plan.appleWh)
                        energyRow("Subtotal", value: plan.totalWh)
                        energyRow("Reserve", value: plan.reserveWh)
                        energyRow("Required with reserve", value: plan.requiredWh, emphasized: true)
                        energyRow("Already packed", value: plan.packedWh)
                        energyRow(
                            plan.shortfallWh > 0 ? "Additional energy needed" : "Spare energy",
                            value: plan.shortfallWh > 0 ? plan.shortfallWh : max(0, plan.packedWh - plan.requiredWh),
                            emphasized: true
                        )
                    }

                    Section {
                        if plan.shortfallWh <= 0.000_001 {
                            Label("This checklist already covers the estimated requirement.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else if plan.suggestions.isEmpty {
                            Label("No additional compatible charged units were found in the Gear Locker.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        } else {
                            ForEach(plan.suggestions, id: \.unitID) { suggestion in
                                if let item = gearPlanner.inventory.first(where: { $0.id == suggestion.itemID }) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.name)
                                            Text("\(suggestion.kind == .cameraBattery ? "Camera battery" : "Power bank") · \(formatWh(suggestion.availableWh)) available")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if addedSuggestionIDs.contains(suggestion.unitID) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.green)
                                        }
                                    }
                                }
                            }
                            if plan.uncoveredWh > 0.000_001 {
                                Text("Even after all compatible suggestions, \(formatWh(plan.uncoveredWh)) remains uncovered. Charge or add another suitable battery or power bank.")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                            Button("Add Suggestions to Checklist") {
                                addSuggestions(plan.suggestions)
                            }
                            .disabled(plan.suggestions.allSatisfy { addedSuggestionIDs.contains($0.unitID) })
                        }
                    } header: {
                        Text("Additional Locker Items")
                    } footer: {
                        Text("Nothing is added automatically. Recommendations use rated device-deliverable Wh and actual recorded charge, excluding units already allocated to this checklist.")
                    }

                    Section("Rated Capacity") {
                        Text("Power-bank Rated Output Wh is used first when supplied. Otherwise, the estimate uses internal cell Wh × your conversion-efficiency setting × recorded charge. Camera batteries use nominal battery Wh × recorded charge. This avoids treating total internal cell capacity as guaranteed device output.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let statusMessage {
                        Section {
                            Text(statusMessage)
                                .font(.callout)
                                .foregroundStyle(.green)
                        }
                    }
                } else {
                    ContentUnavailableView("Checklist unavailable", systemImage: "checklist")
                }
            }
            .navigationTitle("Energy & Battery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func energyRow(_ title: String, value: Double, emphasized: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(formatWh(value))
                .fontWeight(emphasized ? .semibold : .regular)
                .monospacedDigit()
        }
    }

    private func formatWh(_ value: Double) -> String {
        "\(GearSpecs.formatDecimal(value, maxFractionDigits: 1)) Wh"
    }

    private func addSuggestions(_ suggestions: [EnergySuggestion]) {
        let addedUnitIDs = Set(suggestions.map(\.unitID))
        let count = EnergyPlannerCalculator.applySuggestions(
            suggestions,
            to: listID,
            store: gearPlanner
        )
        guard count > 0 else {
            statusMessage = "Those units are already allocated or no longer available. Refresh the recommendation before packing."
            return
        }
        addedSuggestionIDs.formUnion(addedUnitIDs)
        statusMessage = "Added \(count) charged unit\(count == 1 ? "" : "s") to the checklist. Review the updated energy budget before packing."
    }
}
