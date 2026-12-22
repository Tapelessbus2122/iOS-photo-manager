import SwiftUI

struct GearSpecsEditorSection: View {
    let category: GearCategory
    @Binding var specs: GearSpecs

    private static let mountSuggestions = ["Sony E", "Canon RF", "Nikon Z", "Leica L", "Fujifilm X", "Micro Four Thirds"]
    private static let sensorSuggestions = ["Full-Frame", "APS-C", "APS-C / Super35", "Medium Format", "Micro Four Thirds", "1-inch"]
    private static let batterySuggestions = ["NP-SA100", "NP-FZ100", "NP-FW50", "NP-BX1", "USB-C PD"]
    private static let cardTypeSuggestions = ["CFexpress Type A", "CFexpress Type B", "SDXC UHS-II", "SDXC UHS-I", "SDHC UHS-II", "microSDXC UHS-II", "microSDXC UHS-I"]
    private static let speedClassSuggestions = ["CFexpress 4.0 · VPG400", "CFexpress 4.0 · VPG200", "CFexpress 2.0 · VPG400", "CFexpress 2.0 · VPG200", "UHS-II V90", "UHS-II V60", "UHS-I V30"]
    private static let interfaceSuggestions = ["USB4 / USB-C 40Gbps", "USB 3.2 Gen 2 (10Gbps)", "USB 3.2 Gen 2x2 (20Gbps)", "Thunderbolt 4"]

    var body: some View {
        Group {
            switch category {
            case .cameraBody:
                cameraSpecsSection
            case .lens:
                lensSpecsSection
            case .memoryCards:
                memoryCardSpecsSection
            case .power:
                powerSpecsSection
            case .chargers:
                chargerSpecsSection
            case .storage:
                storageSpecsSection
            case .tablets:
                tabletSpecsSection
            case .support:
                supportSpecsSection
            case .lighting:
                lightingSpecsSection
            case .audio:
                audioSpecsSection
            case .weather, .accessories:
                generalOpticalSpecsSection
            }

            customDetailsSection
        }
    }

    // MARK: - Category Sections

    private var cameraSpecsSection: some View {
        Section("Camera Specifications") {
            OptionalDoubleSpecRow(
                title: "Megapixels (MP)",
                placeholder: "e.g. 66.8",
                value: $specs.megapixels,
                maxFractionDigits: 1
            )
            OptionalDoubleSpecRow(
                title: "Max Burst (fps)",
                placeholder: "e.g. 30",
                value: $specs.burstRateFPS,
                maxFractionDigits: 1
            )
            SpecTextRowWithChips(
                title: "Mount System",
                placeholder: "e.g. Sony E",
                text: $specs.mountSystem,
                suggestions: Self.mountSuggestions
            )
            SpecTextRowWithChips(
                title: "Sensor Format",
                placeholder: "e.g. Full-Frame",
                text: $specs.sensorFormat,
                suggestions: Self.sensorSuggestions
            )
            OptionalDoubleSpecRow(
                title: "IBIS (stops)",
                placeholder: "e.g. 8.5",
                value: $specs.stabilizationStops,
                maxFractionDigits: 1
            )
            LabeledContent("Card Slots") {
                TextField("e.g. 2× CFexpress A / SD UHS-II", text: $specs.cardSlots)
                    .multilineTextAlignment(.trailing)
            }
            SpecTextRowWithChips(
                title: "Battery Model",
                placeholder: "e.g. NP-FZ100",
                text: $specs.batteryModel,
                suggestions: Self.batterySuggestions
            )
            OptionalIntSpecRow(
                title: "Release Year",
                placeholder: "e.g. 2026",
                value: $specs.releaseYear
            )
        }
    }

    private var lensSpecsSection: some View {
        Section("Lens Specifications") {
            OptionalDoubleSpecRow(
                title: "Focal Min (mm)",
                placeholder: "e.g. 70",
                value: $specs.focalLengthMinMM,
                maxFractionDigits: 1
            )
            OptionalDoubleSpecRow(
                title: "Focal Max (mm)",
                placeholder: "Same as min for prime",
                value: $specs.focalLengthMaxMM,
                maxFractionDigits: 1
            )
            OptionalDoubleSpecRow(
                title: "Aperture Wide (f/)",
                placeholder: "e.g. 2.8",
                value: $specs.maxApertureWide,
                maxFractionDigits: 1
            )
            OptionalDoubleSpecRow(
                title: "Aperture Tele (f/)",
                placeholder: "Optional if constant",
                value: $specs.maxApertureTele,
                maxFractionDigits: 1
            )
            SpecTextRowWithChips(
                title: "Mount System",
                placeholder: "e.g. Sony E",
                text: $specs.mountSystem,
                suggestions: Self.mountSuggestions
            )
            SpecTextRowWithChips(
                title: "Coverage",
                placeholder: "Full-Frame or APS-C",
                text: $specs.sensorFormat,
                suggestions: ["Full-Frame", "APS-C"]
            )
            OptionalDoubleSpecRow(
                title: "Filter Thread (mm)",
                placeholder: "e.g. 77",
                value: $specs.filterThreadMM,
                maxFractionDigits: 1
            )
            OptionalDoubleSpecRow(
                title: "Min Focus Dist (m)",
                placeholder: "e.g. 0.40",
                value: $specs.minFocusDistanceMeters,
                maxFractionDigits: 2
            )
            Toggle(
                "Optical Stabilization (OSS)",
                isOn: Binding(
                    get: { specs.opticalStabilization ?? false },
                    set: { specs.opticalStabilization = $0 }
                )
            )
        }
    }

    private var memoryCardSpecsSection: some View {
        Section("Memory Card Specifications") {
            SpecTextRowWithChips(
                title: "Card Type",
                placeholder: "e.g. CFexpress Type A",
                text: $specs.cardType,
                suggestions: Self.cardTypeSuggestions
            )
            OptionalIntSpecRow(
                title: "Capacity (GB)",
                placeholder: "e.g. 240",
                value: $specs.capacityGB
            )
            OptionalIntSpecRow(
                title: "Max Read (MB/s)",
                placeholder: "e.g. 1800",
                value: $specs.readSpeedMBs
            )
            OptionalIntSpecRow(
                title: "Max Write (MB/s)",
                placeholder: "e.g. 1700",
                value: $specs.writeSpeedMBs
            )
            SpecTextRowWithChips(
                title: "Speed Class / Bus",
                placeholder: "e.g. CFexpress 4.0 · VPG400",
                text: $specs.speedClass,
                suggestions: Self.speedClassSuggestions
            )
        }
    }

    private var powerSpecsSection: some View {
        Section {
            Picker(
                "Power Type",
                selection: Binding(
                    get: { specs.powerKind },
                    set: { specs.powerKind = $0 }
                )
            ) {
                Text("Unspecified").tag(Optional<GearPowerKind>.none)
                ForEach(GearPowerKind.allCases) { kind in
                    Text(kind.title).tag(Optional(kind))
                }
            }

            SpecTextRowWithChips(
                title: "Battery / Fit",
                placeholder: "e.g. NP-FZ100 or USB-C PD",
                text: $specs.batteryType,
                suggestions: Self.batterySuggestions
            )
            OptionalIntSpecRow(
                title: "Capacity (mAh)",
                placeholder: "e.g. 2280",
                value: $specs.capacityMAh
            )
            OptionalDoubleSpecRow(
                title: "Energy Capacity (Wh)",
                placeholder: "e.g. 16.4 or 99.9",
                value: $specs.energyCapacityWh,
                maxFractionDigits: 1
            )
            if specs.powerKind == .powerBank {
                OptionalDoubleSpecRow(
                    title: "Rated Output (Wh)",
                    placeholder: "Deliverable after conversion",
                    value: $specs.ratedOutputWh,
                    maxFractionDigits: 1
                )
            }
            OptionalDoubleSpecRow(
                title: "Voltage (V)",
                placeholder: "e.g. 7.2",
                value: $specs.voltageV,
                maxFractionDigits: 2
            )
            OptionalIntSpecRow(
                title: "Max Output (W)",
                placeholder: "e.g. 65",
                value: $specs.maxOutputWatts
            )
        } header: {
            Text("Battery & Power Specifications")
        } footer: {
            if specs.powerKind == .powerBank {
                Text("Energy Capacity is the internal cell energy. Rated Output is the guaranteed energy the power bank can deliver to a device after its internal voltage conversion; Energy & Battery Planner uses Rated Output when provided, otherwise it applies your conversion-efficiency setting.")
            }
            if let wh = specs.energyCapacityWh, wh > 0 {
                if wh > 100 {
                    Text("\(GearSpecs.formatDecimal(wh, maxFractionDigits: 1)) Wh exceeds the standard 100 Wh airline carry-on limit (check carrier rules).")
                } else {
                    Text("\(GearSpecs.formatDecimal(wh, maxFractionDigits: 1)) Wh is within standard 100 Wh airline carry-on limits.")
                }
            }
        }
    }

    private var chargerSpecsSection: some View {
        Section {
            Picker(
                "Charger Type",
                selection: Binding(
                    get: { specs.powerKind },
                    set: { specs.powerKind = $0 }
                )
            ) {
                Text("Unspecified").tag(Optional<GearPowerKind>.none)
                Text(GearPowerKind.charger.title).tag(Optional(GearPowerKind.charger))
                Text(GearPowerKind.acAdapter.title).tag(Optional(GearPowerKind.acAdapter))
            }

            SpecTextRowWithChips(
                title: "Battery Fit",
                placeholder: "e.g. NP-FZ100 (blank for GaN / wall)",
                text: $specs.batteryType,
                suggestions: ["NP-FZ100", "NP-SA100", "NP-FW50", "NP-BX1"]
            )
            OptionalIntSpecRow(
                title: "Max Output (W)",
                placeholder: "e.g. 100",
                value: $specs.maxOutputWatts
            )
            SpecTextRowWithChips(
                title: "Ports / Input",
                placeholder: "e.g. USB-C PD 3.1",
                text: $specs.interfaceType,
                suggestions: ["USB-C PD 3.1", "USB-C PD 60W · 4-Bay", "USB-C PD · 2-Bay", "AC Mains"]
            )
            OptionalIntSpecRow(
                title: "Release Year",
                placeholder: "e.g. 2025",
                value: $specs.releaseYear
            )
            OptionalDoubleSpecRow(
                title: "Energy Capacity (Wh)",
                placeholder: "Optional (charging cases only)",
                value: $specs.energyCapacityWh,
                maxFractionDigits: 1
            )
        } header: {
            Text("Charger & Adapter Specifications")
        } footer: {
            if let wh = specs.energyCapacityWh, wh > 0 {
                if wh > 100 {
                    Text("\(GearSpecs.formatDecimal(wh, maxFractionDigits: 1)) Wh exceeds the standard 100 Wh airline carry-on limit (check carrier rules).")
                } else {
                    Text("\(GearSpecs.formatDecimal(wh, maxFractionDigits: 1)) Wh is within standard 100 Wh airline carry-on limits.")
                }
            }
        }
    }

    private var storageSpecsSection: some View {
        Section("Drive & Reader Specifications") {
            SpecTextRowWithChips(
                title: "Supported Cards",
                placeholder: "e.g. CFexpress Type A + SDXC UHS-II",
                text: $specs.cardType,
                suggestions: [
                    "SDXC UHS-II + microSDXC UHS-II",
                    "CFexpress Type A + SDXC UHS-II",
                    "CFexpress Type B + SDXC UHS-II"
                ]
            )
            OptionalIntSpecRow(
                title: "Capacity (GB)",
                placeholder: "e.g. 2000 (blank for reader)",
                value: $specs.capacityGB
            )
            SpecTextRowWithChips(
                title: "Interface",
                placeholder: "e.g. USB4 / USB-C 40Gbps",
                text: $specs.interfaceType,
                suggestions: Self.interfaceSuggestions
            )
            OptionalIntSpecRow(
                title: "Max Read (MB/s)",
                placeholder: "e.g. 1000",
                value: $specs.readSpeedMBs
            )
            OptionalIntSpecRow(
                title: "Max Write (MB/s)",
                placeholder: "e.g. 900",
                value: $specs.writeSpeedMBs
            )
        }
    }

    private var tabletSpecsSection: some View {
        Section("Tablet & iPad Specifications") {
            SpecTextRowWithChips(
                title: "Chip / Processor",
                placeholder: "e.g. Apple M5",
                text: $specs.chipset,
                suggestions: ["Apple M5", "Apple M4", "Apple M3", "Apple M2", "Apple M1", "Apple A20 Pro", "Apple A17 Pro", "Apple A16"]
            )
            SpecTextRowWithChips(
                title: "Display",
                placeholder: "e.g. 13-inch Ultra Retina XDR OLED",
                text: $specs.displaySize,
                suggestions: ["13-inch OLED", "11-inch OLED", "13-inch Liquid Retina", "11-inch Liquid Retina", "8.5-inch OLED", "8.3-inch Liquid Retina"]
            )
            OptionalIntSpecRow(
                title: "Storage (GB)",
                placeholder: "e.g. 512",
                value: $specs.capacityGB
            )
            SpecTextRowWithChips(
                title: "Port / Interface",
                placeholder: "e.g. Thunderbolt / USB 4",
                text: $specs.interfaceType,
                suggestions: ["Thunderbolt / USB 4", "USB-C (10Gbps)", "USB-C (5Gbps)", "USB-C (USB 2.0)", "Lightning"]
            )
            OptionalDoubleSpecRow(
                title: "Battery Energy (Wh)",
                placeholder: "e.g. 38.99",
                value: $specs.energyCapacityWh,
                maxFractionDigits: 2
            )
            OptionalIntSpecRow(
                title: "Release Year",
                placeholder: "e.g. 2025",
                value: $specs.releaseYear
            )
        }
    }

    private var supportSpecsSection: some View {
        Section("Support Specifications") {
            SpecTextRowWithChips(
                title: "Material",
                placeholder: "e.g. Carbon Fiber",
                text: $specs.material,
                suggestions: ["Carbon Fiber", "Aluminum", "Magnesium"]
            )
            OptionalDoubleSpecRow(
                title: "Max Load (kg)",
                placeholder: "e.g. 15",
                value: $specs.maxLoadKg,
                maxFractionDigits: 1
            )
            OptionalDoubleSpecRow(
                title: "Max Height (cm)",
                placeholder: "e.g. 165",
                value: $specs.maxHeightCm,
                maxFractionDigits: 1
            )
            OptionalDoubleSpecRow(
                title: "Folded Length (cm)",
                placeholder: "e.g. 52",
                value: $specs.foldedLengthCm,
                maxFractionDigits: 1
            )
        }
    }

    private var lightingSpecsSection: some View {
        Section("Lighting Specifications") {
            OptionalIntSpecRow(
                title: "Output Power (W)",
                placeholder: "e.g. 60",
                value: $specs.maxOutputWatts
            )
            LabeledContent("Color Temp") {
                TextField("e.g. 2700–6500K", text: $specs.colorTempRange)
                    .multilineTextAlignment(.trailing)
            }
            SpecTextRowWithChips(
                title: "Battery / Power",
                placeholder: "e.g. NP-F970 or USB-C",
                text: $specs.batteryType,
                suggestions: ["USB-C PD", "NP-F970", "AA", "Built-in Li-Ion"]
            )
        }
    }

    private var audioSpecsSection: some View {
        Section("Audio Specifications") {
            SpecTextRowWithChips(
                title: "Polar Pattern",
                placeholder: "e.g. Supercardioid",
                text: $specs.polarPattern,
                suggestions: ["Supercardioid", "Cardioid", "Omnidirectional", "Stereo"]
            )
            SpecTextRowWithChips(
                title: "Interface",
                placeholder: "e.g. MI Shoe Digital",
                text: $specs.interfaceType,
                suggestions: ["MI Shoe Digital", "3.5mm TRS", "XLR", "USB-C"]
            )
            LabeledContent("Power / Battery") {
                TextField("e.g. Plug-in / USB-C", text: $specs.batteryType)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var generalOpticalSpecsSection: some View {
        Section("Technical Specifications (Optional)") {
            SpecTextRowWithChips(
                title: "Mount / Compatibility",
                placeholder: "e.g. Sony E",
                text: $specs.mountSystem,
                suggestions: Self.mountSuggestions
            )
            OptionalDoubleSpecRow(
                title: "Filter / Size (mm)",
                placeholder: "e.g. 77",
                value: $specs.filterThreadMM,
                maxFractionDigits: 1
            )
            LabeledContent("Interface / Connector") {
                TextField("e.g. USB-C / Arca-Swiss", text: $specs.interfaceType)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var customDetailsSection: some View {
        Section {
            ForEach($specs.customSpecs) { $spec in
                let specID = spec.id
                HStack(spacing: 8) {
                    TextField("Detail (e.g. Weather Seal)", text: $spec.label)
                        .frame(maxWidth: 140, alignment: .leading)
                    Divider()
                    TextField("Value (e.g. IP57)", text: $spec.value)
                    Button {
                        specs.customSpecs.removeAll { $0.id == specID }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                specs.customSpecs.append(GearCustomSpec())
            } label: {
                Label("Add Custom Detail", systemImage: "plus.circle")
                    .foregroundStyle(Theme.accent)
            }
        } header: {
            Text("Additional Details")
        } footer: {
            Text("Add any extra specifications such as magnification, ND stop rating, cable length, or serial reference.")
        }
    }
}

// MARK: - Stable Numeric & Chip Input Rows

private struct OptionalDoubleSpecRow: View {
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
                .onChange(of: text) { _, newValue in
                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        if value != nil { value = nil }
                    } else if let parsed = Self.parseDouble(trimmed) {
                        value = parsed
                    }
                }
                .onChange(of: value) { _, newValue in
                    let currentParsed = Self.parseDouble(text)
                    if currentParsed != newValue {
                        text = newValue.map {
                            GearSpecs.formatDecimal($0, maxFractionDigits: maxFractionDigits)
                        } ?? ""
                    }
                }
        }
    }

    private static func parseDouble(_ raw: String) -> Double? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty else { return nil }
        return Double(normalized)
    }
}

private struct OptionalIntSpecRow: View {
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
                .onChange(of: text) { _, newValue in
                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        if value != nil { value = nil }
                    } else if let parsed = Int(trimmed) {
                        value = parsed
                    }
                }
                .onChange(of: value) { _, newValue in
                    let currentParsed = Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
                    if currentParsed != newValue {
                        text = newValue.map(String.init) ?? ""
                    }
                }
        }
    }
}

private struct SpecTextRowWithChips: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let suggestions: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(title) {
                TextField(placeholder, text: $text)
                    .multilineTextAlignment(.trailing)
            }
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestions, id: \.self) { option in
                            let selected = text.caseInsensitiveCompare(option) == .orderedSame
                            Button(option) {
                                text = option
                            }
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(selected ? Theme.accentSoft : Theme.surfaceRaised)
                            )
                            .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Read-Only Specification Rows

struct GearSpecRowsView: View {
    let category: GearCategory
    let specs: GearSpecs

    var body: some View {
        let rows = specs.detailedRows(for: category)
        if !rows.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.label)
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text(row.value)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, 8)
                    if index < rows.count - 1 {
                        Divider().background(Theme.divider)
                    }
                }
            }
        }
    }
}
