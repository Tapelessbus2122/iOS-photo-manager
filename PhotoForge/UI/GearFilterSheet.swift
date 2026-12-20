import SwiftUI

// MARK: - Filter Button & Active Chips Strip

struct GearFilterButton: View {
    let activeCount: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: activeCount > 0
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
                    .font(.system(size: 14, weight: .semibold))
                Text("Filters")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                if activeCount > 0 {
                    Text("\(activeCount)")
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.accent))
                        .foregroundStyle(Color.black.opacity(0.86))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(activeCount > 0 ? Theme.accentSoft : Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(activeCount > 0 ? Theme.accent.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1)
            )
            .foregroundStyle(activeCount > 0 ? Theme.accent : Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }
}

struct GearActiveFilterChipsBar: View {
    @Binding var filter: GearSearchFilter

    var body: some View {
        if filter.isActive {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        filter.reset()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10, weight: .bold))
                            Text("Clear all")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.danger.opacity(0.16)))
                        .foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.plain)

                    ForEach(filter.activeChips) { chip in
                        Button {
                            filter.removeChip(chip.kind)
                        } label: {
                            HStack(spacing: 5) {
                                Text(chip.label)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Theme.accentSoft))
                            .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

// MARK: - Full Multi-Attribute Filter Sheet

struct GearFilterSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var selectedCategory: GearCategory?
    @Binding var filter: GearSearchFilter
    let availableCategories: [GearCategory]
    let availableOptions: GearFilterAvailableOptions
    let showEssentialsToggle: Bool
    let matchingCount: () -> Int
    var onCategoryChanged: (() -> Void)? = nil

    private var hasActiveLensFilters: Bool {
        filter.focalLengthKind != nil
            || filter.focalLengthMinMM != nil
            || filter.focalLengthMaxMM != nil
            || filter.minApertureFStop != nil
            || filter.maxApertureFStop != nil
            || filter.filterThreadMM != nil
            || filter.opticalStabilizationOnly
    }

    private var hasActiveCameraFilters: Bool {
        filter.minMegapixels != nil
            || filter.maxMegapixels != nil
            || filter.minBurstFPS != nil
    }

    private var hasActiveCardOrStorageFilters: Bool {
        !filter.cardTypes.isEmpty
            || !filter.cardInterfaces.isEmpty
            || !filter.speedClasses.isEmpty
            || !filter.portInterfaces.isEmpty
            || filter.minCapacityGB != nil
            || filter.maxCapacityGB != nil
            || filter.minReadSpeedMBs != nil
            || filter.minWriteSpeedMBs != nil
    }

    private var hasActivePowerFilters: Bool {
        filter.minCapacityMAh != nil
            || filter.maxCapacityMAh != nil
            || filter.minEnergyWh != nil
            || filter.maxEnergyWh != nil
            || !filter.batteryModels.isEmpty
    }

    private var hasActiveTabletFilters: Bool {
        !filter.chipsets.isEmpty || !filter.portInterfaces.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                generalSection

                if selectedCategory == nil || selectedCategory == .lens || hasActiveLensFilters {
                    lensSection
                }

                if selectedCategory == nil || selectedCategory == .cameraBody || hasActiveCameraFilters {
                    cameraSection
                }

                if selectedCategory == nil || selectedCategory == .memoryCards || selectedCategory == .storage || hasActiveCardOrStorageFilters {
                    memoryAndStorageSection
                }

                if selectedCategory == nil || selectedCategory == .power || selectedCategory == .chargers || selectedCategory == .tablets || hasActivePowerFilters {
                    powerSection
                }

                if selectedCategory == nil || selectedCategory == .tablets || hasActiveTabletFilters {
                    tabletSection
                }
            }
            .navigationTitle("Filter Gear")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        filter.reset()
                        selectedCategory = nil
                        onCategoryChanged?()
                    }
                    .disabled(!filter.isActive && selectedCategory == nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                let count = matchingCount()
                Button {
                    dismiss()
                } label: {
                    Text("Show \(count) Item\(count == 1 ? "" : "s")")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
    }

    // MARK: - Sections

    private var generalSection: some View {
        Section("Category & General") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(title: "All Categories", isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                        onCategoryChanged?()
                    }
                    ForEach(availableCategories) { category in
                        filterChip(title: category.shortTitle, isSelected: selectedCategory == category) {
                            selectedCategory = category
                            onCategoryChanged?()
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            if !availableOptions.brands.isEmpty {
                MultiSelectFilterChipRow(
                    title: "Brand",
                    options: availableOptions.brands,
                    selection: $filter.brands
                )
            }

            if (selectedCategory == nil || selectedCategory == .cameraBody || selectedCategory == .lens || !filter.mountSystems.isEmpty),
               !availableOptions.mountSystems.isEmpty {
                MultiSelectFilterChipRow(
                    title: "Lens Mount",
                    options: availableOptions.mountSystems,
                    selection: $filter.mountSystems
                )
            }

            if (selectedCategory == nil || selectedCategory == .cameraBody || selectedCategory == .lens || !filter.sensorFormats.isEmpty),
               !availableOptions.sensorFormats.isEmpty {
                MultiSelectFilterChipRow(
                    title: "Sensor / Coverage",
                    options: availableOptions.sensorFormats,
                    selection: $filter.sensorFormats
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                FilterOptionalIntRow(
                    title: "Max Weight (g)",
                    placeholder: "Any",
                    value: $filter.maxWeightGrams
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        weightPresetChip(title: "≤ 300g", grams: 300)
                        weightPresetChip(title: "≤ 500g", grams: 500)
                        weightPresetChip(title: "≤ 1 kg", grams: 1000)
                        weightPresetChip(title: "≤ 1.5 kg", grams: 1500)
                    }
                }
            }

            if showEssentialsToggle {
                Toggle("Essentials Only", isOn: $filter.essentialsOnly)
            }
        }
    }

    private var lensSection: some View {
        Section("Lens Specifications") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Type")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 6) {
                    ForEach(GearFocalLengthKind.allCases) { kind in
                        let selected = filter.focalLengthKind == kind
                        filterChip(title: kind.rawValue, isSelected: selected) {
                            filter.focalLengthKind = selected ? nil : kind
                        }
                    }
                }
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Focal Length (mm)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        focalPresetChip("Wide ≤ 35mm", min: nil, max: 35)
                        focalPresetChip("24–70mm", min: 24, max: 70)
                        focalPresetChip("50mm", min: 50, max: 50)
                        focalPresetChip("85mm", min: 85, max: 85)
                        focalPresetChip("70–200mm", min: 70, max: 200)
                        focalPresetChip("200mm+", min: 200, max: nil)
                        focalPresetChip("400mm+", min: 400, max: nil)
                    }
                }
                FilterOptionalDoubleRow(
                    title: "Min Focal (mm)",
                    placeholder: "e.g. 24",
                    value: $filter.focalLengthMinMM,
                    maxFractionDigits: 0
                )
                FilterOptionalDoubleRow(
                    title: "Max Focal (mm)",
                    placeholder: "e.g. 200",
                    value: $filter.focalLengthMaxMM,
                    maxFractionDigits: 0
                )
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Aperture (f/)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        aperturePresetChip("≤ f/1.2", maxFStop: 1.2)
                        aperturePresetChip("≤ f/1.4", maxFStop: 1.4)
                        aperturePresetChip("≤ f/1.8", maxFStop: 1.8)
                        aperturePresetChip("≤ f/2", maxFStop: 2.0)
                        aperturePresetChip("≤ f/2.8", maxFStop: 2.8)
                        aperturePresetChip("≤ f/4", maxFStop: 4.0)
                    }
                }
                FilterOptionalDoubleRow(
                    title: "Fastest f/ (≤)",
                    placeholder: "e.g. 2.8",
                    value: $filter.maxApertureFStop,
                    maxFractionDigits: 1
                )
                FilterOptionalDoubleRow(
                    title: "Min f/ (≥)",
                    placeholder: "Optional",
                    value: $filter.minApertureFStop,
                    maxFractionDigits: 1
                )
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                FilterOptionalDoubleRow(
                    title: "Filter Thread (mm)",
                    placeholder: "Any",
                    value: $filter.filterThreadMM,
                    maxFractionDigits: 1
                )
                if !availableOptions.filterThreadsMM.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(availableOptions.filterThreadsMM, id: \.self) { size in
                                let selected = filter.filterThreadMM.map { abs($0 - size) < 0.1 } ?? false
                                let label = "ø\(GearSpecs.formatDecimal(size, maxFractionDigits: 1))mm"
                                filterChip(title: label, isSelected: selected) {
                                    filter.filterThreadMM = selected ? nil : size
                                }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 2)

            Toggle("Optical Stabilization (OSS / VC / OS)", isOn: $filter.opticalStabilizationOnly)
        }
    }

    private var cameraSection: some View {
        Section("Camera Specifications") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Megapixels (MP)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        mpPresetChip("24+ MP", minMP: 24)
                        mpPresetChip("33+ MP", minMP: 33)
                        mpPresetChip("50+ MP", minMP: 50)
                        mpPresetChip("60+ MP", minMP: 60)
                    }
                }
                FilterOptionalDoubleRow(
                    title: "Min MP",
                    placeholder: "e.g. 24",
                    value: $filter.minMegapixels,
                    maxFractionDigits: 1
                )
                FilterOptionalDoubleRow(
                    title: "Max MP",
                    placeholder: "Optional",
                    value: $filter.maxMegapixels,
                    maxFractionDigits: 1
                )
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Burst Rate (fps)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        burstPresetChip("10+ fps", fps: 10)
                        burstPresetChip("20+ fps", fps: 20)
                        burstPresetChip("30+ fps", fps: 30)
                        burstPresetChip("120 fps", fps: 120)
                    }
                }
                FilterOptionalDoubleRow(
                    title: "Min Burst (fps)",
                    placeholder: "e.g. 10",
                    value: $filter.minBurstFPS,
                    maxFractionDigits: 1
                )
            }
            .padding(.vertical, 2)

            if !availableOptions.batteryModels.isEmpty {
                MultiSelectFilterChipRow(
                    title: "Battery Model",
                    options: availableOptions.batteryModels,
                    selection: $filter.batteryModels
                )
            }
        }
    }

    private var memoryAndStorageSection: some View {
        Section("Memory Cards & Storage") {
            EnumFilterChipRow(
                title: "Card Type",
                options: GearCardTypeFilter.allCases,
                selection: $filter.cardTypes
            )
            EnumFilterChipRow(
                title: "Card Interface",
                options: GearCardInterfaceFilter.allCases,
                selection: $filter.cardInterfaces
            )
            EnumFilterChipRow(
                title: "Speed Class",
                options: GearCardSpeedClassFilter.allCases,
                selection: $filter.speedClasses
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Storage Size (GB / TB)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        capacityPresetChip("64 GB+", minGB: 64)
                        capacityPresetChip("128 GB+", minGB: 128)
                        capacityPresetChip("256 GB+", minGB: 256)
                        capacityPresetChip("512 GB+", minGB: 512)
                        capacityPresetChip("1 TB+", minGB: 1000)
                        capacityPresetChip("2 TB+", minGB: 2000)
                        capacityPresetChip("4 TB+", minGB: 4000)
                    }
                }
                FilterOptionalIntRow(
                    title: "Min Size (GB)",
                    placeholder: "e.g. 256",
                    value: $filter.minCapacityGB
                )
                FilterOptionalIntRow(
                    title: "Max Size (GB)",
                    placeholder: "Optional",
                    value: $filter.maxCapacityGB
                )
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Card / Reader Speed (MB/s)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        readSpeedPresetChip("Read 250+", minMBs: 250)
                        readSpeedPresetChip("Read 800+", minMBs: 800)
                        readSpeedPresetChip("Read 1700+", minMBs: 1700)
                        readSpeedPresetChip("Read 3000+", minMBs: 3000)
                    }
                }
                FilterOptionalIntRow(
                    title: "Min Read (MB/s)",
                    placeholder: "e.g. 280",
                    value: $filter.minReadSpeedMBs
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        writeSpeedPresetChip("Write 120+", minMBs: 120)
                        writeSpeedPresetChip("Write 250+", minMBs: 250)
                        writeSpeedPresetChip("Write 700+", minMBs: 700)
                        writeSpeedPresetChip("Write 1500+", minMBs: 1500)
                        writeSpeedPresetChip("Write 3000+", minMBs: 3000)
                    }
                }
                FilterOptionalIntRow(
                    title: "Min Write (MB/s)",
                    placeholder: "e.g. 200",
                    value: $filter.minWriteSpeedMBs
                )
            }
            .padding(.vertical, 2)

            EnumFilterChipRow(
                title: "Port Interface",
                options: GearPortInterfaceFilter.allCases,
                selection: $filter.portInterfaces
            )
        }
    }

    private var powerSection: some View {
        Section("Battery & Power") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Battery Capacity (mAh)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        mahPresetChip("1000+ mAh", minMAh: 1000)
                        mahPresetChip("2000+ mAh", minMAh: 2000)
                        mahPresetChip("10000+ mAh", minMAh: 10000)
                        mahPresetChip("20000+ mAh", minMAh: 20000)
                    }
                }
                FilterOptionalIntRow(
                    title: "Min mAh",
                    placeholder: "e.g. 2000",
                    value: $filter.minCapacityMAh
                )
                FilterOptionalIntRow(
                    title: "Max mAh",
                    placeholder: "Optional",
                    value: $filter.maxCapacityMAh
                )
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Energy Capacity (Wh)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        whMinPresetChip("15+ Wh", minWh: 15)
                        whMinPresetChip("30+ Wh", minWh: 30)
                        whMinPresetChip("50+ Wh", minWh: 50)
                        let airlineSelected = filter.maxEnergyWh.map { abs($0 - 100) < 0.05 } ?? false
                        filterChip(title: "≤ 100 Wh (Airline)", isSelected: airlineSelected) {
                            filter.maxEnergyWh = airlineSelected ? nil : 100
                        }
                    }
                }
                FilterOptionalDoubleRow(
                    title: "Min Wh",
                    placeholder: "e.g. 16",
                    value: $filter.minEnergyWh,
                    maxFractionDigits: 1
                )
                FilterOptionalDoubleRow(
                    title: "Max Wh",
                    placeholder: "e.g. 100",
                    value: $filter.maxEnergyWh,
                    maxFractionDigits: 1
                )
            }
            .padding(.vertical, 2)

            if !availableOptions.batteryModels.isEmpty {
                MultiSelectFilterChipRow(
                    title: "Battery Model / Fit",
                    options: availableOptions.batteryModels,
                    selection: $filter.batteryModels
                )
            }

            if selectedCategory == .chargers {
                EnumFilterChipRow(
                    title: "Port Interface",
                    options: GearPortInterfaceFilter.allCases,
                    selection: $filter.portInterfaces
                )
            }
        }
    }

    private var tabletSection: some View {
        Section("Tablets & iPads") {
            if !availableOptions.chipsets.isEmpty {
                MultiSelectFilterChipRow(
                    title: "Chipset",
                    options: availableOptions.chipsets,
                    selection: $filter.chipsets
                )
            }
            EnumFilterChipRow(
                title: "Port Interface",
                options: GearPortInterfaceFilter.allCases,
                selection: $filter.portInterfaces
            )
        }
    }

    // MARK: - Preset Chips

    private func weightPresetChip(title: String, grams: Int) -> some View {
        let selected = filter.maxWeightGrams == grams
        return filterChip(title: title, isSelected: selected) {
            filter.maxWeightGrams = selected ? nil : grams
        }
    }

    private func focalPresetChip(_ title: String, min: Double?, max: Double?) -> some View {
        let minMatches = (filter.focalLengthMinMM == nil && min == nil)
            || (filter.focalLengthMinMM != nil && min != nil && abs((filter.focalLengthMinMM ?? 0) - (min ?? 0)) < 0.01)
        let maxMatches = (filter.focalLengthMaxMM == nil && max == nil)
            || (filter.focalLengthMaxMM != nil && max != nil && abs((filter.focalLengthMaxMM ?? 0) - (max ?? 0)) < 0.01)
        let selected = minMatches && maxMatches
        return filterChip(title: title, isSelected: selected) {
            if selected {
                filter.focalLengthMinMM = nil
                filter.focalLengthMaxMM = nil
            } else {
                filter.focalLengthMinMM = min
                filter.focalLengthMaxMM = max
            }
        }
    }

    private func aperturePresetChip(_ title: String, maxFStop: Double) -> some View {
        let selected = filter.maxApertureFStop.map { abs($0 - maxFStop) < 0.01 } ?? false
            && filter.minApertureFStop == nil
        return filterChip(title: title, isSelected: selected) {
            if selected {
                filter.maxApertureFStop = nil
            } else {
                filter.minApertureFStop = nil
                filter.maxApertureFStop = maxFStop
            }
        }
    }

    private func mpPresetChip(_ title: String, minMP: Double) -> some View {
        let selected = filter.minMegapixels.map { abs($0 - minMP) < 0.05 } ?? false
        return filterChip(title: title, isSelected: selected) {
            filter.minMegapixels = selected ? nil : minMP
        }
    }

    private func burstPresetChip(_ title: String, fps: Double) -> some View {
        let selected = filter.minBurstFPS.map { abs($0 - fps) < 0.05 } ?? false
        return filterChip(title: title, isSelected: selected) {
            filter.minBurstFPS = selected ? nil : fps
        }
    }

    private func capacityPresetChip(_ title: String, minGB: Int) -> some View {
        let selected = filter.minCapacityGB == minGB
        return filterChip(title: title, isSelected: selected) {
            filter.minCapacityGB = selected ? nil : minGB
        }
    }

    private func readSpeedPresetChip(_ title: String, minMBs: Int) -> some View {
        let selected = filter.minReadSpeedMBs == minMBs
        return filterChip(title: title, isSelected: selected) {
            filter.minReadSpeedMBs = selected ? nil : minMBs
        }
    }

    private func writeSpeedPresetChip(_ title: String, minMBs: Int) -> some View {
        let selected = filter.minWriteSpeedMBs == minMBs
        return filterChip(title: title, isSelected: selected) {
            filter.minWriteSpeedMBs = selected ? nil : minMBs
        }
    }

    private func mahPresetChip(_ title: String, minMAh: Int) -> some View {
        let selected = filter.minCapacityMAh == minMAh
        return filterChip(title: title, isSelected: selected) {
            filter.minCapacityMAh = selected ? nil : minMAh
        }
    }

    private func whMinPresetChip(_ title: String, minWh: Double) -> some View {
        let selected = filter.minEnergyWh.map { abs($0 - minWh) < 0.05 } ?? false
        return filterChip(title: title, isSelected: selected) {
            filter.minEnergyWh = selected ? nil : minWh
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isSelected ? Theme.accentSoft : Theme.surfaceRaised)
                )
                .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Multi-Select Chip Rows & Synced Numeric Rows

private struct MultiSelectFilterChipRow: View {
    let title: String
    let options: [String]
    @Binding var selection: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.self) { option in
                        let selected = selection.contains(option)
                        Button {
                            if selected {
                                selection.remove(option)
                            } else {
                                selection.insert(option)
                            }
                        } label: {
                            Text(option)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(selected ? Theme.accentSoft : Theme.surfaceRaised)
                                )
                                .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct EnumFilterChipRow<Option: RawRepresentable & Identifiable & Hashable>: View where Option.RawValue == String {
    let title: String
    let options: [Option]
    @Binding var selection: Set<Option>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options) { option in
                        let selected = selection.contains(option)
                        Button {
                            if selected {
                                selection.remove(option)
                            } else {
                                selection.insert(option)
                            }
                        } label: {
                            Text(option.rawValue)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(selected ? Theme.accentSoft : Theme.surfaceRaised)
                                )
                                .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct FilterOptionalDoubleRow: View {
    let title: String
    let placeholder: String
    @Binding var value: Double?
    let maxFractionDigits: Int

    @State private var text: String

    init(title: String, placeholder: String, value: Binding<Double?>, maxFractionDigits: Int = 2) {
        self.title = title
        self.placeholder = placeholder
        _value = value
        self.maxFractionDigits = maxFractionDigits
        _text = State(initialValue: value.wrappedValue.map {
            GearSpecs.formatDecimal($0, maxFractionDigits: maxFractionDigits)
        } ?? "")
    }

    var body: some View {
        LabeledContent(title) {
            TextField(placeholder, text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .onChange(of: text) { _, newText in
                    let normalized = newText
                        .replacingOccurrences(of: ",", with: ".")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if normalized.isEmpty {
                        if value != nil { value = nil }
                    } else if let parsed = Double(normalized), parsed > 0 {
                        if value == nil || abs((value ?? 0) - parsed) > 0.0001 {
                            value = parsed
                        }
                    }
                }
                .onChange(of: value) { _, newValue in
                    let normalized = text
                        .replacingOccurrences(of: ",", with: ".")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let newValue, newValue > 0 {
                        let parsed = Double(normalized)
                        if parsed == nil || abs((parsed ?? 0) - newValue) > 0.0001 {
                            text = GearSpecs.formatDecimal(newValue, maxFractionDigits: maxFractionDigits)
                        }
                    } else if !normalized.isEmpty {
                        text = ""
                    }
                }
        }
    }
}

private struct FilterOptionalIntRow: View {
    let title: String
    let placeholder: String
    @Binding var value: Int?

    @State private var text: String

    init(title: String, placeholder: String, value: Binding<Int?>) {
        self.title = title
        self.placeholder = placeholder
        _value = value
        _text = State(initialValue: value.wrappedValue.map(String.init) ?? "")
    }

    var body: some View {
        LabeledContent(title) {
            TextField(placeholder, text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .onChange(of: text) { _, newText in
                    let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        if value != nil { value = nil }
                    } else if let parsed = Int(trimmed), parsed > 0 {
                        if value != parsed { value = parsed }
                    }
                }
                .onChange(of: value) { _, newValue in
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let newValue, newValue > 0 {
                        if Int(trimmed) != newValue {
                            text = String(newValue)
                        }
                    } else if !trimmed.isEmpty {
                        text = ""
                    }
                }
        }
    }
}
