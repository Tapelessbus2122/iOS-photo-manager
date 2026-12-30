import CoreLocation
import Foundation
import SwiftUI

enum GearCategory: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case cameraBody
    case lens
    case memoryCards
    case power
    case chargers
    case support
    case lighting
    case audio
    case weather
    case storage
    case tablets
    case accessories

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cameraBody: return "Camera Bodies"
        case .lens: return "Lenses"
        case .memoryCards: return "Memory Cards"
        case .power: return "Batteries & Power"
        case .chargers: return "Chargers & Adapters"
        case .support: return "Tripods & Support"
        case .lighting: return "Lighting"
        case .audio: return "Audio"
        case .weather: return "Weather & Protection"
        case .storage: return "Drives & Readers"
        case .tablets: return "Tablets & iPads"
        case .accessories: return "Accessories & Tools"
        }
    }

    var shortTitle: String {
        switch self {
        case .cameraBody: return "Cameras"
        case .lens: return "Lenses"
        case .memoryCards: return "Cards"
        case .power: return "Power"
        case .chargers: return "Chargers"
        case .support: return "Support"
        case .lighting: return "Lighting"
        case .audio: return "Audio"
        case .weather: return "Weather"
        case .storage: return "Drives"
        case .tablets: return "Tablets"
        case .accessories: return "Accessories"
        }
    }

    var symbol: String {
        switch self {
        case .cameraBody: return "camera.fill"
        case .lens: return "camera.aperture"
        case .memoryCards: return "memorychip"
        case .power: return "battery.100"
        case .chargers: return "powerplug.fill"
        case .support: return "scope"
        case .lighting: return "sun.max.fill"
        case .audio: return "mic.fill"
        case .weather: return "cloud.rain.fill"
        case .storage: return "externaldrive.fill"
        case .tablets: return "ipad.landscape"
        case .accessories: return "wrench.and.screwdriver.fill"
        }
    }
}

enum GearPowerKind: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case cameraBattery
    case powerBank
    case charger
    case acAdapter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cameraBattery: return "Camera Battery"
        case .powerBank: return "Power Bank"
        case .charger: return "Battery Charger"
        case .acAdapter: return "USB-C / AC Adapter"
        }
    }
}

struct GearCustomSpec: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var label: String
    var value: String

    init(id: UUID = UUID(), label: String = "", value: String = "") {
        self.id = id
        self.label = label
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        value = try container.decodeIfPresent(String.self, forKey: .value) ?? ""
    }
}

struct GearSpecs: Codable, Hashable, Sendable {
    // Camera body
    var megapixels: Double?
    var burstRateFPS: Double?
    var mountSystem: String
    var sensorFormat: String
    var cardSlots: String
    var batteryModel: String
    var stabilizationStops: Double?
    var releaseYear: Int?

    // Lens
    var focalLengthMinMM: Double?
    var focalLengthMaxMM: Double?
    var maxApertureWide: Double?
    var maxApertureTele: Double?
    var filterThreadMM: Double?
    var opticalStabilization: Bool?
    var minFocusDistanceMeters: Double?

    // Memory card & storage
    var cardType: String
    var capacityGB: Int?
    var readSpeedMBs: Int?
    var writeSpeedMBs: Int?
    var speedClass: String
    var interfaceType: String

    // Power / Battery / Power bank
    var powerKind: GearPowerKind?
    var batteryType: String
    var capacityMAh: Int?
    var energyCapacityWh: Double?
    /// Guaranteed deliverable output after the power bank's internal voltage conversion.
    /// Unlike energyCapacityWh, this is not the nominal energy stored in the cells.
    var ratedOutputWh: Double?
    var voltageV: Double?
    var maxOutputWatts: Int?

    // Support
    var maxLoadKg: Double?
    var maxHeightCm: Double?
    var foldedLengthCm: Double?
    var material: String

    // Lighting & Audio
    var colorTempRange: String
    var polarPattern: String

    // Tablets / Display devices
    var chipset: String
    var displaySize: String

    // User-defined custom key/value details
    var customSpecs: [GearCustomSpec]

    init(
        megapixels: Double? = nil,
        burstRateFPS: Double? = nil,
        mountSystem: String = "",
        sensorFormat: String = "",
        cardSlots: String = "",
        batteryModel: String = "",
        stabilizationStops: Double? = nil,
        releaseYear: Int? = nil,
        focalLengthMinMM: Double? = nil,
        focalLengthMaxMM: Double? = nil,
        maxApertureWide: Double? = nil,
        maxApertureTele: Double? = nil,
        filterThreadMM: Double? = nil,
        opticalStabilization: Bool? = nil,
        minFocusDistanceMeters: Double? = nil,
        cardType: String = "",
        capacityGB: Int? = nil,
        readSpeedMBs: Int? = nil,
        writeSpeedMBs: Int? = nil,
        speedClass: String = "",
        interfaceType: String = "",
        powerKind: GearPowerKind? = nil,
        batteryType: String = "",
        capacityMAh: Int? = nil,
        energyCapacityWh: Double? = nil,
        ratedOutputWh: Double? = nil,
        voltageV: Double? = nil,
        maxOutputWatts: Int? = nil,
        maxLoadKg: Double? = nil,
        maxHeightCm: Double? = nil,
        foldedLengthCm: Double? = nil,
        material: String = "",
        colorTempRange: String = "",
        polarPattern: String = "",
        chipset: String = "",
        displaySize: String = "",
        customSpecs: [GearCustomSpec] = []
    ) {
        self.megapixels = megapixels
        self.burstRateFPS = burstRateFPS
        self.mountSystem = mountSystem
        self.sensorFormat = sensorFormat
        self.cardSlots = cardSlots
        self.batteryModel = batteryModel
        self.stabilizationStops = stabilizationStops
        self.releaseYear = releaseYear
        self.focalLengthMinMM = focalLengthMinMM
        self.focalLengthMaxMM = focalLengthMaxMM
        self.maxApertureWide = maxApertureWide
        self.maxApertureTele = maxApertureTele
        self.filterThreadMM = filterThreadMM
        self.opticalStabilization = opticalStabilization
        self.minFocusDistanceMeters = minFocusDistanceMeters
        self.cardType = cardType
        self.capacityGB = capacityGB
        self.readSpeedMBs = readSpeedMBs
        self.writeSpeedMBs = writeSpeedMBs
        self.speedClass = speedClass
        self.interfaceType = interfaceType
        self.powerKind = powerKind
        self.batteryType = batteryType
        self.capacityMAh = capacityMAh
        self.energyCapacityWh = energyCapacityWh
        self.ratedOutputWh = ratedOutputWh
        self.voltageV = voltageV
        self.maxOutputWatts = maxOutputWatts
        self.maxLoadKg = maxLoadKg
        self.maxHeightCm = maxHeightCm
        self.foldedLengthCm = foldedLengthCm
        self.material = material
        self.colorTempRange = colorTempRange
        self.polarPattern = polarPattern
        self.chipset = chipset
        self.displaySize = displaySize
        self.customSpecs = customSpecs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        megapixels = try c.decodeIfPresent(Double.self, forKey: .megapixels)
        burstRateFPS = try c.decodeIfPresent(Double.self, forKey: .burstRateFPS)
        mountSystem = try c.decodeIfPresent(String.self, forKey: .mountSystem) ?? ""
        sensorFormat = try c.decodeIfPresent(String.self, forKey: .sensorFormat) ?? ""
        cardSlots = try c.decodeIfPresent(String.self, forKey: .cardSlots) ?? ""
        batteryModel = try c.decodeIfPresent(String.self, forKey: .batteryModel) ?? ""
        stabilizationStops = try c.decodeIfPresent(Double.self, forKey: .stabilizationStops)
        releaseYear = try c.decodeIfPresent(Int.self, forKey: .releaseYear)
        focalLengthMinMM = try c.decodeIfPresent(Double.self, forKey: .focalLengthMinMM)
        focalLengthMaxMM = try c.decodeIfPresent(Double.self, forKey: .focalLengthMaxMM)
        maxApertureWide = try c.decodeIfPresent(Double.self, forKey: .maxApertureWide)
        maxApertureTele = try c.decodeIfPresent(Double.self, forKey: .maxApertureTele)
        filterThreadMM = try c.decodeIfPresent(Double.self, forKey: .filterThreadMM)
        opticalStabilization = try c.decodeIfPresent(Bool.self, forKey: .opticalStabilization)
        minFocusDistanceMeters = try c.decodeIfPresent(Double.self, forKey: .minFocusDistanceMeters)
        cardType = try c.decodeIfPresent(String.self, forKey: .cardType) ?? ""
        capacityGB = try c.decodeIfPresent(Int.self, forKey: .capacityGB)
        readSpeedMBs = try c.decodeIfPresent(Int.self, forKey: .readSpeedMBs)
        writeSpeedMBs = try c.decodeIfPresent(Int.self, forKey: .writeSpeedMBs)
        speedClass = try c.decodeIfPresent(String.self, forKey: .speedClass) ?? ""
        interfaceType = try c.decodeIfPresent(String.self, forKey: .interfaceType) ?? ""
        powerKind = try c.decodeIfPresent(GearPowerKind.self, forKey: .powerKind)
        batteryType = try c.decodeIfPresent(String.self, forKey: .batteryType) ?? ""
        capacityMAh = try c.decodeIfPresent(Int.self, forKey: .capacityMAh)
        energyCapacityWh = try c.decodeIfPresent(Double.self, forKey: .energyCapacityWh)
        ratedOutputWh = try c.decodeIfPresent(Double.self, forKey: .ratedOutputWh)
        voltageV = try c.decodeIfPresent(Double.self, forKey: .voltageV)
        maxOutputWatts = try c.decodeIfPresent(Int.self, forKey: .maxOutputWatts)
        maxLoadKg = try c.decodeIfPresent(Double.self, forKey: .maxLoadKg)
        maxHeightCm = try c.decodeIfPresent(Double.self, forKey: .maxHeightCm)
        foldedLengthCm = try c.decodeIfPresent(Double.self, forKey: .foldedLengthCm)
        material = try c.decodeIfPresent(String.self, forKey: .material) ?? ""
        colorTempRange = try c.decodeIfPresent(String.self, forKey: .colorTempRange) ?? ""
        polarPattern = try c.decodeIfPresent(String.self, forKey: .polarPattern) ?? ""
        chipset = try c.decodeIfPresent(String.self, forKey: .chipset) ?? ""
        displaySize = try c.decodeIfPresent(String.self, forKey: .displaySize) ?? ""
        customSpecs = try c.decodeIfPresent([GearCustomSpec].self, forKey: .customSpecs) ?? []
    }

    var isEmpty: Bool {
        let validCustom = customSpecs.contains {
            !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return megapixels == nil
            && burstRateFPS == nil
            && mountSystem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && sensorFormat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && cardSlots.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && batteryModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && stabilizationStops == nil
            && releaseYear == nil
            && focalLengthMinMM == nil
            && focalLengthMaxMM == nil
            && maxApertureWide == nil
            && maxApertureTele == nil
            && filterThreadMM == nil
            && opticalStabilization == nil
            && minFocusDistanceMeters == nil
            && cardType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && capacityGB == nil
            && readSpeedMBs == nil
            && writeSpeedMBs == nil
            && speedClass.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && interfaceType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && powerKind == nil
            && batteryType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && capacityMAh == nil
            && energyCapacityWh == nil
            && ratedOutputWh == nil
            && voltageV == nil
            && maxOutputWatts == nil
            && maxLoadKg == nil
            && maxHeightCm == nil
            && foldedLengthCm == nil
            && material.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && colorTempRange.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && polarPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && chipset.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && displaySize.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !validCustom
    }

    static func formatDecimal(_ value: Double, maxFractionDigits: Int = 2) -> String {
        let factor = pow(10.0, Double(max(0, maxFractionDigits)))
        let rounded = (value * factor).rounded() / factor
        if abs(rounded) < 1e-9 {
            return "0"
        }
        if abs(rounded - rounded.rounded()) < 0.0001 {
            return String(Int(rounded.rounded()))
        }
        guard maxFractionDigits > 0 else {
            return String(Int(rounded.rounded()))
        }
        var text = String(format: "%.\(maxFractionDigits)f", rounded)
        if text.contains(".") {
            while text.last == "0" {
                text.removeLast()
            }
            if text.last == "." {
                text.removeLast()
            }
        }
        return text
    }

    static func formatCapacityGB(_ gb: Int) -> String {
        if gb >= 1000 && gb % 1000 == 0 {
            return "\(gb / 1000) TB"
        }
        return "\(gb) GB"
    }

    var focalLengthDisplay: String? {
        if let min = focalLengthMinMM, min > 0 {
            if let max = focalLengthMaxMM, max > min + 0.01 {
                return "\(Self.formatDecimal(min))–\(Self.formatDecimal(max))mm"
            }
            return "\(Self.formatDecimal(min))mm"
        }
        if let max = focalLengthMaxMM, max > 0 {
            return "\(Self.formatDecimal(max))mm"
        }
        return nil
    }

    var apertureDisplay: String? {
        guard let wide = maxApertureWide, wide > 0 else { return nil }
        if let tele = maxApertureTele, tele > wide + 0.01 {
            return "f/\(Self.formatDecimal(wide, maxFractionDigits: 1))–\(Self.formatDecimal(tele, maxFractionDigits: 1))"
        }
        return "f/\(Self.formatDecimal(wide, maxFractionDigits: 1))"
    }

    var capacityDisplay: String? {
        guard let capacityGB, capacityGB > 0 else { return nil }
        return Self.formatCapacityGB(capacityGB)
    }

    func summaryChips(for category: GearCategory) -> [String] {
        var chips: [String] = []
        switch category {
        case .cameraBody:
            if let megapixels, megapixels > 0 {
                chips.append("\(Self.formatDecimal(megapixels, maxFractionDigits: 1)) MP")
            }
            if let burstRateFPS, burstRateFPS > 0 {
                chips.append("\(Self.formatDecimal(burstRateFPS, maxFractionDigits: 1)) fps")
            }
            if !sensorFormat.isEmpty {
                chips.append(sensorFormat)
            }
            if !mountSystem.isEmpty {
                chips.append(mountSystem)
            }
            if !batteryModel.isEmpty {
                chips.append(batteryModel)
            }
            if let stops = stabilizationStops, stops > 0 {
                chips.append("\(Self.formatDecimal(stops, maxFractionDigits: 1))-stop IBIS")
            }

        case .lens:
            if let focalLengthDisplay {
                chips.append(focalLengthDisplay)
            }
            if let apertureDisplay {
                chips.append(apertureDisplay)
            }
            if !mountSystem.isEmpty {
                chips.append(mountSystem)
            }
            if let filterThreadMM, filterThreadMM > 0 {
                chips.append("ø\(Self.formatDecimal(filterThreadMM, maxFractionDigits: 1))mm")
            }
            if opticalStabilization == true {
                chips.append("OSS")
            }

        case .memoryCards:
            if !cardType.isEmpty {
                chips.append(cardType)
            }
            if let capacityDisplay {
                chips.append(capacityDisplay)
            }
            if let readSpeedMBs, readSpeedMBs > 0 {
                if let writeSpeedMBs, writeSpeedMBs > 0 {
                    chips.append("\(readSpeedMBs)/\(writeSpeedMBs) MB/s")
                } else {
                    chips.append("\(readSpeedMBs) MB/s")
                }
            }
            if !speedClass.isEmpty {
                chips.append(speedClass)
            }

        case .power:
            if let powerKind {
                chips.append(powerKind.title)
            }
            if !batteryType.isEmpty {
                chips.append(batteryType)
            }
            if let capacityMAh, capacityMAh > 0 {
                chips.append("\(capacityMAh) mAh")
            }
            if let energyCapacityWh, energyCapacityWh > 0 {
                chips.append("\(Self.formatDecimal(energyCapacityWh, maxFractionDigits: 1)) Wh")
            }
            if let ratedOutputWh, ratedOutputWh > 0 {
                chips.append("\(Self.formatDecimal(ratedOutputWh, maxFractionDigits: 1)) Wh rated output")
            }
            if let maxOutputWatts, maxOutputWatts > 0 {
                chips.append("\(maxOutputWatts) W")
            }
            if (powerKind == .charger || powerKind == .acAdapter) && !interfaceType.isEmpty {
                chips.append(interfaceType)
            }

        case .chargers:
            if let powerKind {
                chips.append(powerKind.title)
            }
            if !batteryType.isEmpty {
                chips.append(batteryType)
            }
            if let maxOutputWatts, maxOutputWatts > 0 {
                chips.append("\(maxOutputWatts) W")
            }
            if !interfaceType.isEmpty {
                chips.append(interfaceType)
            }
            if let energyCapacityWh, energyCapacityWh > 0 {
                chips.append("\(Self.formatDecimal(energyCapacityWh, maxFractionDigits: 1)) Wh")
            }

        case .storage:
            if !cardType.isEmpty {
                chips.append(cardType)
            }
            if let capacityDisplay {
                chips.append(capacityDisplay)
            }
            if !interfaceType.isEmpty {
                chips.append(interfaceType)
            }
            if let readSpeedMBs, readSpeedMBs > 0 {
                chips.append("\(readSpeedMBs) MB/s")
            }

        case .tablets:
            if !displaySize.isEmpty {
                chips.append(displaySize)
            }
            if !chipset.isEmpty {
                chips.append(chipset)
            }
            if !interfaceType.isEmpty {
                chips.append(interfaceType)
            }
            if let capacityDisplay {
                chips.append(capacityDisplay)
            }
            if let energyCapacityWh, energyCapacityWh > 0 {
                chips.append("\(Self.formatDecimal(energyCapacityWh, maxFractionDigits: 1)) Wh")
            }

        case .support:
            if !material.isEmpty {
                chips.append(material)
            }
            if let maxLoadKg, maxLoadKg > 0 {
                chips.append("Max \(Self.formatDecimal(maxLoadKg, maxFractionDigits: 1)) kg")
            }
            if let maxHeightCm, maxHeightCm > 0 {
                chips.append("\(Self.formatDecimal(maxHeightCm, maxFractionDigits: 0)) cm")
            }

        case .lighting:
            if let maxOutputWatts, maxOutputWatts > 0 {
                chips.append("\(maxOutputWatts) W")
            }
            if !colorTempRange.isEmpty {
                chips.append(colorTempRange)
            }
            if !batteryType.isEmpty {
                chips.append(batteryType)
            }
            if !interfaceType.isEmpty {
                chips.append(interfaceType)
            }

        case .audio:
            if !polarPattern.isEmpty {
                chips.append(polarPattern)
            }
            if !interfaceType.isEmpty {
                chips.append(interfaceType)
            }

        case .weather, .accessories:
            if !displaySize.isEmpty {
                chips.append(displaySize)
            }
            if !mountSystem.isEmpty {
                chips.append(mountSystem)
            }
            if let filterThreadMM, filterThreadMM > 0 {
                chips.append("ø\(Self.formatDecimal(filterThreadMM, maxFractionDigits: 1))mm")
            }
            if !interfaceType.isEmpty {
                chips.append(interfaceType)
            }
        }

        for custom in customSpecs {
            let label = custom.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = custom.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty && !value.isEmpty {
                chips.append("\(label): \(value)")
            } else if !value.isEmpty {
                chips.append(value)
            } else if !label.isEmpty {
                chips.append(label)
            }
        }

        return chips
    }

    func inlineSummary(for category: GearCategory, maxItems: Int = 4) -> String {
        let chips = summaryChips(for: category)
        guard !chips.isEmpty else { return "" }
        return chips.prefix(max(1, maxItems)).joined(separator: " · ")
    }

    func detailedRows(for category: GearCategory) -> [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        var usedKeys = Set<String>()

        func append(_ label: String, _ value: String?, key: String) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty,
                  !usedKeys.contains(key) else { return }
            usedKeys.insert(key)
            rows.append((label, value))
        }

        switch category {
        case .cameraBody:
            append("Resolution", megapixels.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) MP" }, key: "megapixels")
            append("Burst Rate", burstRateFPS.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) fps" }, key: "burst")
            append("Mount System", mountSystem, key: "mount")
            append("Sensor Format", sensorFormat, key: "sensor")
            append("Stabilization (IBIS)", stabilizationStops.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) stops" }, key: "ibis")
            append("Card Slots", cardSlots, key: "slots")
            append("Battery", batteryModel, key: "batteryModel")
            append("Release Year", releaseYear.map(String.init), key: "year")

        case .lens:
            append("Focal Length", focalLengthDisplay, key: "focal")
            append("Max Aperture", apertureDisplay, key: "aperture")
            append("Mount System", mountSystem, key: "mount")
            append("Coverage", sensorFormat, key: "sensor")
            append("Filter Thread", filterThreadMM.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) mm" }, key: "filter")
            if let opticalStabilization {
                append("Optical Stabilization", opticalStabilization ? "Yes (OSS)" : "No", key: "oss")
            }
            append("Min Focus Distance", minFocusDistanceMeters.map { "\(Self.formatDecimal($0, maxFractionDigits: 2)) m" }, key: "mfd")
            append("Release Year", releaseYear.map(String.init), key: "year")

        case .memoryCards:
            append("Card Type", cardType, key: "cardType")
            append("Capacity", capacityDisplay, key: "capacity")
            append("Max Read Speed", readSpeedMBs.map { "\($0) MB/s" }, key: "read")
            append("Max Write Speed", writeSpeedMBs.map { "\($0) MB/s" }, key: "write")
            append("Speed Class / Bus", speedClass, key: "speedClass")

        case .power:
            append("Power Type", powerKind?.title, key: "powerKind")
            append("Battery Model / Fit", batteryType, key: "batteryType")
            append("Capacity", capacityMAh.map { "\($0) mAh" }, key: "mah")
            append("Energy Capacity", energyCapacityWh.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) Wh" }, key: "wh")
            append("Rated Output", ratedOutputWh.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) Wh" }, key: "ratedOutputWh")
            append("Voltage", voltageV.map { "\(Self.formatDecimal($0, maxFractionDigits: 2)) V" }, key: "voltage")
            append("Max Output", maxOutputWatts.map { "\($0) W" }, key: "watts")
            append("Ports / Input", interfaceType, key: "interface")
            append("Release Year", releaseYear.map(String.init), key: "year")

        case .chargers:
            append("Charger Type", powerKind?.title, key: "powerKind")
            append("Battery Fit", batteryType, key: "batteryType")
            append("Max Output", maxOutputWatts.map { "\($0) W" }, key: "watts")
            append("Ports / Input", interfaceType, key: "interface")
            append("Energy Capacity", energyCapacityWh.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) Wh" }, key: "wh")
            append("Release Year", releaseYear.map(String.init), key: "year")

        case .storage:
            append("Supported Cards", cardType, key: "cardType")
            append("Capacity", capacityDisplay, key: "capacity")
            append("Interface", interfaceType, key: "interface")
            append("Max Read Speed", readSpeedMBs.map { "\($0) MB/s" }, key: "read")
            append("Max Write Speed", writeSpeedMBs.map { "\($0) MB/s" }, key: "write")
            append("Material", material, key: "material")
            append("Release Year", releaseYear.map(String.init), key: "year")

        case .tablets:
            append("Chip", chipset, key: "chipset")
            append("Display", displaySize, key: "displaySize")
            append("Port / Interface", interfaceType, key: "interface")
            append("Storage Capacity", capacityDisplay, key: "capacity")
            append("Battery Energy", energyCapacityWh.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) Wh" }, key: "wh")
            append("Release Year", releaseYear.map(String.init), key: "year")

        case .support:
            append("Material", material, key: "material")
            append("Max Load", maxLoadKg.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) kg" }, key: "load")
            append("Max Height", maxHeightCm.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) cm" }, key: "height")
            append("Folded Length", foldedLengthCm.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) cm" }, key: "folded")

        case .lighting:
            append("Max Output", maxOutputWatts.map { "\($0) W" }, key: "watts")
            append("Color Temperature", colorTempRange, key: "colorTemp")
            append("Power / Battery", batteryType, key: "batteryType")
            append("Mount / Interface", interfaceType, key: "interface")
            append("Release Year", releaseYear.map(String.init), key: "year")

        case .audio:
            append("Polar Pattern", polarPattern, key: "polar")
            append("Interface / Connector", interfaceType, key: "interface")
            append("Power / Battery", batteryType, key: "batteryType")

        case .weather, .accessories:
            append("Display", displaySize, key: "displaySize")
            append("Mount System", mountSystem, key: "mount")
            append("Filter Thread", filterThreadMM.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) mm" }, key: "filter")
            append("Interface", interfaceType, key: "interface")
            append("Power / Battery", batteryType, key: "batteryType")
            append("Material", material, key: "material")
            append("Release Year", releaseYear.map(String.init), key: "year")
        }

        // Fallback for any populated fields from another category (e.g. if category changed after creation)
        append("Resolution", megapixels.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) MP" }, key: "megapixels")
        append("Burst Rate", burstRateFPS.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) fps" }, key: "burst")
        append("Focal Length", focalLengthDisplay, key: "focal")
        append("Max Aperture", apertureDisplay, key: "aperture")
        append("Card Type", cardType, key: "cardType")
        append("Capacity", capacityDisplay, key: "capacity")
        append("Max Read Speed", readSpeedMBs.map { "\($0) MB/s" }, key: "read")
        append("Max Write Speed", writeSpeedMBs.map { "\($0) MB/s" }, key: "write")
        append("Battery Type", batteryType, key: "batteryType")
        append("Capacity (mAh)", capacityMAh.map { "\($0) mAh" }, key: "mah")
        append("Energy Capacity", energyCapacityWh.map { "\(Self.formatDecimal($0, maxFractionDigits: 1)) Wh" }, key: "wh")
        append("Max Output", maxOutputWatts.map { "\($0) W" }, key: "watts")
        append("Chip", chipset, key: "chipset")
        append("Display", displaySize, key: "displaySize")

        for custom in customSpecs {
            let label = custom.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = custom.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty || !value.isEmpty {
                rows.append((label.isEmpty ? "Detail" : label, value))
            }
        }

        return rows
    }

    var searchableText: String {
        var tokens: [String] = []
        if let megapixels, megapixels > 0 { tokens.append("\(Self.formatDecimal(megapixels, maxFractionDigits: 1)) mp") }
        if let burstRateFPS, burstRateFPS > 0 { tokens.append("\(Self.formatDecimal(burstRateFPS, maxFractionDigits: 1)) fps") }
        if let focalLengthDisplay { tokens.append(focalLengthDisplay) }
        if let apertureDisplay { tokens.append(apertureDisplay) }
        if let capacityDisplay { tokens.append(capacityDisplay) }
        if let readSpeedMBs, readSpeedMBs > 0 { tokens.append("\(readSpeedMBs) mb/s") }
        if let writeSpeedMBs, writeSpeedMBs > 0 { tokens.append("\(writeSpeedMBs) mb/s") }
        if let capacityMAh, capacityMAh > 0 { tokens.append("\(capacityMAh) mah") }
        if let energyCapacityWh, energyCapacityWh > 0 { tokens.append("\(Self.formatDecimal(energyCapacityWh, maxFractionDigits: 1)) wh") }
        if let maxOutputWatts, maxOutputWatts > 0 { tokens.append("\(maxOutputWatts) w") }
        if let powerKind { tokens.append(powerKind.title) }
        if let releaseYear { tokens.append("\(releaseYear)") }
        tokens.append(contentsOf: [
            mountSystem, sensorFormat, cardSlots, batteryModel,
            cardType, speedClass, interfaceType, batteryType,
            material, colorTempRange, polarPattern, chipset, displaySize
        ])
        for custom in customSpecs {
            tokens.append(custom.label)
            tokens.append(custom.value)
        }
        return tokens
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

struct GearCatalogEntry: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var brand: String
    var name: String
    var modelCode: String
    var series: String
    var category: GearCategory
    var defaultQuantity: Int
    var weightGrams: Int?
    var notes: String
    var specs: GearSpecs
    var isBuiltIn: Bool
    var updatedAt: Date
    var syncClock: HybridLogicalClock?

    init(
        id: UUID = UUID(),
        brand: String = "Sony",
        name: String,
        modelCode: String = "",
        series: String = "",
        category: GearCategory,
        defaultQuantity: Int = 1,
        weightGrams: Int? = nil,
        notes: String = "",
        specs: GearSpecs = GearSpecs(),
        isBuiltIn: Bool = false,
        updatedAt: Date = .distantPast,
        syncClock: HybridLogicalClock? = nil
    ) {
        self.id = id
        self.brand = brand
        self.name = name
        self.modelCode = modelCode
        self.series = series
        self.category = category
        self.defaultQuantity = max(1, defaultQuantity)
        self.weightGrams = weightGrams.flatMap { $0 > 0 ? $0 : nil }
        self.notes = notes
        self.specs = specs
        self.isBuiltIn = isBuiltIn
        self.updatedAt = updatedAt
        self.syncClock = syncClock
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        brand = try c.decodeIfPresent(String.self, forKey: .brand) ?? ""
        name = try c.decode(String.self, forKey: .name)
        modelCode = try c.decodeIfPresent(String.self, forKey: .modelCode) ?? ""
        series = try c.decodeIfPresent(String.self, forKey: .series) ?? ""
        category = try c.decode(GearCategory.self, forKey: .category)
        defaultQuantity = max(1, try c.decodeIfPresent(Int.self, forKey: .defaultQuantity) ?? 1)
        weightGrams = try c.decodeIfPresent(Int.self, forKey: .weightGrams).flatMap { $0 > 0 ? $0 : nil }
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        specs = try c.decodeIfPresent(GearSpecs.self, forKey: .specs) ?? GearSpecs()
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        syncClock = try c.decodeIfPresent(HybridLogicalClock.self, forKey: .syncClock)
    }

    var searchableText: String {
        [brand, name, modelCode, series, category.title, notes, specs.searchableText]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " ")
    }
}

enum GearMaintenanceKind: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case sensorClean = "sensor_clean"
    case shutterService = "shutter_service"
    case calibration
    case firmwareUpdate = "firmware_update"
    case repair
    case inspection

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sensorClean: return "Sensor Cleaning"
        case .shutterService: return "Shutter Service"
        case .calibration: return "Calibration / AF Tune"
        case .firmwareUpdate: return "Firmware Update"
        case .repair: return "Repair"
        case .inspection: return "Inspection"
        }
    }
}

struct GearMaintenanceRecord: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var date: Date
    var kind: GearMaintenanceKind
    var summary: String
    var nextServiceDueDate: Date? = nil
    var shutterCountAtService: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, date, kind, summary, nextServiceDueDate, shutterCountAtService
    }

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: GearMaintenanceKind,
        summary: String,
        nextServiceDueDate: Date? = nil,
        shutterCountAtService: Int? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.summary = summary
        self.nextServiceDueDate = nextServiceDueDate
        self.shutterCountAtService = shutterCountAtService
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        kind = try c.decodeIfPresent(GearMaintenanceKind.self, forKey: .kind) ?? .inspection
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        nextServiceDueDate = try c.decodeIfPresent(Date.self, forKey: .nextServiceDueDate)
        shutterCountAtService = try c.decodeIfPresent(Int.self, forKey: .shutterCountAtService)
    }
}

struct GearItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var category: GearCategory
    var defaultQuantity: Int = 1
    var weightGrams: Int? = nil
    var notes: String = ""
    var isEssential: Bool = false
    var brand: String = ""
    var catalogID: UUID? = nil
    var specs: GearSpecs = GearSpecs()
    var serialNumber: String = ""
    var purchaseDate: Date? = nil
    var purchasePrice: Double? = nil
    var currencyCode: String = "USD"
    var batteryUnits: [GearBatteryUnit] = []
    var firmwareVersion: String = ""
    var shutterCount: Int? = nil
    var shutterCountUpdatedAt: Date? = nil
    var ratedShutterLife: Int? = nil
    var maintenanceLog: [GearMaintenanceRecord] = []
    var updatedAt: Date = Date()
    var syncClock: HybridLogicalClock? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, category, defaultQuantity, weightGrams, notes, isEssential
        case brand, catalogID, specs, serialNumber, purchaseDate, purchasePrice
        case currencyCode, batteryUnits, firmwareVersion, shutterCount
        case shutterCountUpdatedAt, ratedShutterLife, maintenanceLog
        case updatedAt, syncClock
    }

    init(id: UUID = UUID(),
         name: String,
         category: GearCategory,
         defaultQuantity: Int = 1,
         weightGrams: Int? = nil,
         notes: String = "",
         isEssential: Bool = false,
         brand: String = "",
         catalogID: UUID? = nil,
         specs: GearSpecs = GearSpecs(),
         serialNumber: String = "",
         purchaseDate: Date? = nil,
         purchasePrice: Double? = nil,
         currencyCode: String = "USD",
         batteryUnits: [GearBatteryUnit] = [],
         firmwareVersion: String = "",
         shutterCount: Int? = nil,
         shutterCountUpdatedAt: Date? = nil,
         ratedShutterLife: Int? = nil,
         maintenanceLog: [GearMaintenanceRecord] = [],
         updatedAt: Date = Date(),
         syncClock: HybridLogicalClock? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.defaultQuantity = max(1, defaultQuantity)
        self.weightGrams = weightGrams.flatMap { $0 > 0 ? $0 : nil }
        self.notes = notes
        self.isEssential = isEssential
        self.brand = brand
        self.catalogID = catalogID
        self.specs = specs
        self.serialNumber = serialNumber
        self.purchaseDate = purchaseDate
        self.purchasePrice = purchasePrice.flatMap { $0 >= 0 ? $0 : nil }
        let trimmedCurrency = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.currencyCode = trimmedCurrency.isEmpty ? "USD" : trimmedCurrency
        self.batteryUnits = batteryUnits
        self.firmwareVersion = firmwareVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        self.shutterCount = shutterCount.flatMap { $0 > 0 ? $0 : nil }
        self.shutterCountUpdatedAt = shutterCountUpdatedAt
        self.ratedShutterLife = ratedShutterLife.flatMap { $0 > 0 ? $0 : nil }
        self.maintenanceLog = maintenanceLog.sorted { $0.date > $1.date }
        self.updatedAt = updatedAt
        self.syncClock = syncClock
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        category = try c.decode(GearCategory.self, forKey: .category)
        defaultQuantity = max(1, try c.decodeIfPresent(Int.self, forKey: .defaultQuantity) ?? 1)
        weightGrams = try c.decodeIfPresent(Int.self, forKey: .weightGrams).flatMap { $0 > 0 ? $0 : nil }
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        isEssential = try c.decodeIfPresent(Bool.self, forKey: .isEssential) ?? false
        brand = try c.decodeIfPresent(String.self, forKey: .brand) ?? ""
        catalogID = try c.decodeIfPresent(UUID.self, forKey: .catalogID)
        specs = try c.decodeIfPresent(GearSpecs.self, forKey: .specs) ?? GearSpecs()
        serialNumber = try c.decodeIfPresent(String.self, forKey: .serialNumber) ?? ""
        purchaseDate = try c.decodeIfPresent(Date.self, forKey: .purchaseDate)
        purchasePrice = try c.decodeIfPresent(Double.self, forKey: .purchasePrice).flatMap { $0 >= 0 ? $0 : nil }
        let decodedCurrency = (try c.decodeIfPresent(String.self, forKey: .currencyCode) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        currencyCode = decodedCurrency.isEmpty ? "USD" : decodedCurrency
        batteryUnits = try c.decodeIfPresent([GearBatteryUnit].self, forKey: .batteryUnits) ?? []
        firmwareVersion = (try c.decodeIfPresent(String.self, forKey: .firmwareVersion) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        shutterCount = try c.decodeIfPresent(Int.self, forKey: .shutterCount).flatMap { $0 > 0 ? $0 : nil }
        shutterCountUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .shutterCountUpdatedAt)
        ratedShutterLife = try c.decodeIfPresent(Int.self, forKey: .ratedShutterLife).flatMap { $0 > 0 ? $0 : nil }
        maintenanceLog = (try c.decodeIfPresent([GearMaintenanceRecord].self, forKey: .maintenanceLog) ?? [])
            .sorted { $0.date > $1.date }
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        syncClock = try c.decodeIfPresent(HybridLogicalClock.self, forKey: .syncClock)
    }

    var totalInsuredValue: Double {
        guard let purchasePrice, purchasePrice > 0 else { return 0 }
        return purchasePrice * Double(max(1, defaultQuantity))
    }

    var latestMaintenanceDueDate: Date? {
        maintenanceLog.compactMap(\.nextServiceDueDate).min()
    }

    var shutterLifeRatio: Double? {
        guard let shutterCount, let ratedShutterLife, ratedShutterLife > 0 else { return nil }
        return Double(shutterCount) / Double(ratedShutterLife)
    }

    var searchableText: String {
        [brand, name, category.title, notes, serialNumber, firmwareVersion, specs.searchableText]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " ")
    }
}

struct GearChecklistEntry: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var gearItemID: UUID? = nil
    var name: String
    var category: GearCategory
    var quantity: Int = 1
    var weightGrams: Int? = nil
    var notes: String = ""
    var isEssential: Bool = false
    var isPacked: Bool = false
    var brand: String = ""
    var specs: GearSpecs = GearSpecs()

    init(id: UUID = UUID(),
         gearItemID: UUID? = nil,
         name: String,
         category: GearCategory,
         quantity: Int = 1,
         weightGrams: Int? = nil,
         notes: String = "",
         isEssential: Bool = false,
         isPacked: Bool = false,
         brand: String = "",
         specs: GearSpecs = GearSpecs()) {
        self.id = id
        self.gearItemID = gearItemID
        self.name = name
        self.category = category
        self.quantity = max(1, quantity)
        self.weightGrams = weightGrams.flatMap { $0 > 0 ? $0 : nil }
        self.notes = notes
        self.isEssential = isEssential
        self.isPacked = isPacked
        self.brand = brand
        self.specs = specs
    }

    init(from item: GearItem) {
        self.id = UUID()
        self.gearItemID = item.id
        self.name = item.name
        self.category = item.category
        self.quantity = max(1, item.defaultQuantity)
        self.weightGrams = item.weightGrams
        self.notes = item.notes
        self.isEssential = item.isEssential
        self.isPacked = false
        self.brand = item.brand
        self.specs = item.specs
    }

    init(from catalogEntry: GearCatalogEntry, quantity: Int? = nil, isEssential: Bool = false) {
        self.id = UUID()
        self.gearItemID = nil
        self.name = catalogEntry.name
        self.category = catalogEntry.category
        self.quantity = max(1, quantity ?? catalogEntry.defaultQuantity)
        self.weightGrams = catalogEntry.weightGrams
        self.notes = catalogEntry.notes
        self.isEssential = isEssential
        self.isPacked = false
        self.brand = catalogEntry.brand
        self.specs = catalogEntry.specs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        gearItemID = try c.decodeIfPresent(UUID.self, forKey: .gearItemID)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decode(GearCategory.self, forKey: .category)
        quantity = max(1, try c.decodeIfPresent(Int.self, forKey: .quantity) ?? 1)
        weightGrams = try c.decodeIfPresent(Int.self, forKey: .weightGrams).flatMap { $0 > 0 ? $0 : nil }
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        isEssential = try c.decodeIfPresent(Bool.self, forKey: .isEssential) ?? false
        isPacked = try c.decodeIfPresent(Bool.self, forKey: .isPacked) ?? false
        brand = try c.decodeIfPresent(String.self, forKey: .brand) ?? ""
        specs = try c.decodeIfPresent(GearSpecs.self, forKey: .specs) ?? GearSpecs()
    }

    var totalWeightGrams: Int {
        (weightGrams ?? 0) * max(1, quantity)
    }
}

struct GearKitTemplate: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var summary: String
    var entries: [GearChecklistEntry]
    var isBuiltIn: Bool = false
    /// Optional for backward-compatible decoding of snapshots created before sync timestamps existed.
    var updatedAt: Date? = Date()
    var syncClock: HybridLogicalClock? = nil

    static let motorsportTracksideID = UUID(uuidString: "A1000001-0001-4000-8000-000000000001")!
    static let nightLowLightID = UUID(uuidString: "A1000001-0001-4000-8000-000000000002")!
    static let travelLightID = UUID(uuidString: "A1000001-0001-4000-8000-000000000003")!

    static let builtInTemplates: [GearKitTemplate] = [
        GearKitTemplate(
            id: motorsportTracksideID,
            name: "Motorsport Trackside",
            summary: "Dual-body race weekend kit with telephoto glass, monopod, rain covers, and field backup.",
            entries: [
                GearChecklistEntry(name: "Primary Camera Body", category: .cameraBody, quantity: 1, weightGrams: 740, notes: "Check sensor & firmware", isEssential: true),
                GearChecklistEntry(name: "Backup Camera Body", category: .cameraBody, quantity: 1, weightGrams: 650, notes: "Pre-sync clock to GPS", isEssential: false),
                GearChecklistEntry(name: "70-200mm f/2.8 Telephoto", category: .lens, quantity: 1, weightGrams: 1045, notes: "Pit lane & medium corners", isEssential: true, specs: GearSpecs(focalLengthMinMM: 70, focalLengthMaxMM: 200, maxApertureWide: 2.8)),
                GearChecklistEntry(name: "100-400mm / 400mm Super-Tele", category: .lens, quantity: 1, weightGrams: 1395, notes: "Trackside panning & chicanes", isEssential: true, specs: GearSpecs(focalLengthMinMM: 100, focalLengthMaxMM: 400)),
                GearChecklistEntry(name: "24-70mm Wide/Standard Zoom", category: .lens, quantity: 1, weightGrams: 695, notes: "Grid walk & podium", isEssential: false, specs: GearSpecs(focalLengthMinMM: 24, focalLengthMaxMM: 70, maxApertureWide: 2.8)),
                GearChecklistEntry(name: "Formatted High-Speed Cards", category: .memoryCards, quantity: 4, weightGrams: 15, notes: "CFexpress / UHS-II SD formatted in body", isEssential: true),
                GearChecklistEntry(name: "Camera Batteries (Charged)", category: .power, quantity: 4, weightGrams: 80, notes: "100% charged night before", isEssential: true, specs: GearSpecs(powerKind: .cameraBattery)),
                GearChecklistEntry(name: "USB-C Dual Battery Charger", category: .chargers, quantity: 1, weightGrams: 140, notes: "With 65W GaN brick", isEssential: false, specs: GearSpecs(powerKind: .charger)),
                GearChecklistEntry(name: "Carbon Monopod + Tilt Head", category: .support, quantity: 1, weightGrams: 680, isEssential: false, specs: GearSpecs(material: "Carbon Fiber")),
                GearChecklistEntry(name: "Rain Covers (Body + Telephoto)", category: .weather, quantity: 2, weightGrams: 90, isEssential: true),
                GearChecklistEntry(name: "Portable NVMe SSD + USB-C Reader", category: .storage, quantity: 1, weightGrams: 120, notes: "For iPad/iPhone field backup", isEssential: true, specs: GearSpecs(interfaceType: "USB-C")),
                GearChecklistEntry(name: "Earplugs & Microfiber Cloths", category: .accessories, quantity: 2, weightGrams: 30, notes: "Plus blower & Allen keys", isEssential: false),
            ],
            isBuiltIn: true
        ),
        GearKitTemplate(
            id: nightLowLightID,
            name: "Night & Low-Light Shoot",
            summary: "Fast primes, tripod support, headlamp, and spare power for night sessions or indoor pits.",
            entries: [
                GearChecklistEntry(name: "Full-Frame Camera Body", category: .cameraBody, quantity: 1, weightGrams: 720, isEssential: true, specs: GearSpecs(sensorFormat: "Full-Frame")),
                GearChecklistEntry(name: "35mm f/1.4 Prime", category: .lens, quantity: 1, weightGrams: 525, isEssential: true, specs: GearSpecs(focalLengthMinMM: 35, maxApertureWide: 1.4)),
                GearChecklistEntry(name: "85mm f/1.4 Prime", category: .lens, quantity: 1, weightGrams: 640, isEssential: false, specs: GearSpecs(focalLengthMinMM: 85, maxApertureWide: 1.4)),
                GearChecklistEntry(name: "24-70mm f/2.8 Zoom", category: .lens, quantity: 1, weightGrams: 695, isEssential: false, specs: GearSpecs(focalLengthMinMM: 24, focalLengthMaxMM: 70, maxApertureWide: 2.8)),
                GearChecklistEntry(name: "High-Speed Memory Cards", category: .memoryCards, quantity: 3, weightGrams: 15, isEssential: true),
                GearChecklistEntry(name: "Charged Batteries", category: .power, quantity: 3, weightGrams: 80, isEssential: true, specs: GearSpecs(powerKind: .cameraBattery)),
                GearChecklistEntry(name: "Travel Tripod + Arca Plate", category: .support, quantity: 1, weightGrams: 1350, isEssential: true),
                GearChecklistEntry(name: "Headlamp / Pocket LED Light", category: .lighting, quantity: 1, weightGrams: 110, notes: "Red-light mode for dark paddocks", isEssential: false),
                GearChecklistEntry(name: "Card Reader + Backup SSD", category: .storage, quantity: 1, weightGrams: 120, isEssential: true),
                GearChecklistEntry(name: "Lens Cloths & Warmers", category: .accessories, quantity: 2, weightGrams: 40, isEssential: false),
            ],
            isBuiltIn: true
        ),
        GearKitTemplate(
            id: travelLightID,
            name: "Travel Light",
            summary: "Single-bag mirrorless setup with compact zoom, USB-C charging, and SSD offload.",
            entries: [
                GearChecklistEntry(name: "Compact Mirrorless Body", category: .cameraBody, quantity: 1, weightGrams: 520, isEssential: true),
                GearChecklistEntry(name: "Everyday Zoom Lens", category: .lens, quantity: 1, weightGrams: 490, isEssential: true),
                GearChecklistEntry(name: "Compact Fast Prime", category: .lens, quantity: 1, weightGrams: 240, isEssential: false),
                GearChecklistEntry(name: "Memory Cards", category: .memoryCards, quantity: 2, weightGrams: 10, isEssential: true),
                GearChecklistEntry(name: "Batteries + USB-C Power Bank", category: .power, quantity: 2, weightGrams: 260, isEssential: true, specs: GearSpecs(powerKind: .powerBank)),
                GearChecklistEntry(name: "Portable SSD + USB-C Cable", category: .storage, quantity: 1, weightGrams: 95, isEssential: true),
                GearChecklistEntry(name: "Camera Strap & Air Blower", category: .accessories, quantity: 1, weightGrams: 110, isEssential: false),
            ],
            isBuiltIn: true
        ),
    ]
}

struct GearPackingList: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var title: String
    var shootDate: Date? = nil
    var location: String = ""
    var linkedMotorsportEventID: UUID? = nil
    var notes: String = ""
    var entries: [GearChecklistEntry] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var maxBagWeightGrams: Int? = nil
    var locationLatitude: Double? = nil
    var locationLongitude: Double? = nil
    var timeZoneIdentifier: String? = nil
    var defaultAimBearingDegrees: Double? = nil
    var syncClock: HybridLogicalClock? = nil

    init(id: UUID = UUID(),
         title: String,
         shootDate: Date? = nil,
         location: String = "",
         linkedMotorsportEventID: UUID? = nil,
         notes: String = "",
         entries: [GearChecklistEntry] = [],
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         maxBagWeightGrams: Int? = nil,
         locationLatitude: Double? = nil,
         locationLongitude: Double? = nil,
         timeZoneIdentifier: String? = nil,
         defaultAimBearingDegrees: Double? = nil,
         syncClock: HybridLogicalClock? = nil) {
        self.id = id
        self.title = title
        self.shootDate = shootDate
        self.location = location
        self.linkedMotorsportEventID = linkedMotorsportEventID
        self.notes = notes
        self.entries = entries
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.maxBagWeightGrams = maxBagWeightGrams.flatMap { $0 > 0 ? $0 : nil }
        self.locationLatitude = locationLatitude
        self.locationLongitude = locationLongitude
        self.timeZoneIdentifier = timeZoneIdentifier
        self.defaultAimBearingDegrees = defaultAimBearingDegrees.map { SolarLunarCalculator.normalizedDegrees($0) }
        self.syncClock = syncClock
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        shootDate = try c.decodeIfPresent(Date.self, forKey: .shootDate)
        location = try c.decodeIfPresent(String.self, forKey: .location) ?? ""
        linkedMotorsportEventID = try c.decodeIfPresent(UUID.self, forKey: .linkedMotorsportEventID)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        entries = try c.decodeIfPresent([GearChecklistEntry].self, forKey: .entries) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        maxBagWeightGrams = try c.decodeIfPresent(Int.self, forKey: .maxBagWeightGrams).flatMap { $0 > 0 ? $0 : nil }
        locationLatitude = try c.decodeIfPresent(Double.self, forKey: .locationLatitude)
        locationLongitude = try c.decodeIfPresent(Double.self, forKey: .locationLongitude)
        timeZoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        defaultAimBearingDegrees = try c.decodeIfPresent(Double.self, forKey: .defaultAimBearingDegrees)
        syncClock = try c.decodeIfPresent(HybridLogicalClock.self, forKey: .syncClock)
    }

    var locationCoordinate: CLLocationCoordinate2D? {
        guard let locationLatitude, let locationLongitude,
              (-90...90).contains(locationLatitude),
              (-180...180).contains(locationLongitude) else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: locationLatitude, longitude: locationLongitude)
    }

    var totalCount: Int { entries.count }
    var packedCount: Int { entries.filter(\.isPacked).count }

    var progressFraction: Double {
        guard totalCount > 0 else { return 0 }
        return Double(packedCount) / Double(totalCount)
    }

    var unpackedEssentialCount: Int {
        entries.filter { $0.isEssential && !$0.isPacked }.count
    }

    var totalWeightGrams: Int {
        entries.reduce(0) { $0 + $1.totalWeightGrams }
    }

    var packedWeightGrams: Int {
        entries.filter(\.isPacked).reduce(0) { $0 + $1.totalWeightGrams }
    }

    var totalEnergyWh: Double {
        entries.reduce(0) { sum, entry in
            sum + (entry.specs.energyCapacityWh ?? 0) * Double(max(1, entry.quantity))
        }
    }

    var totalCardCapacityGB: Int {
        entries
            .filter { $0.category == .memoryCards }
            .reduce(0) { sum, entry in
                sum + (entry.specs.capacityGB ?? 0) * max(1, entry.quantity)
            }
    }

    static func formattedWeight(_ grams: Int) -> String {
        guard grams > 0 else { return "0 g" }
        if grams >= 1000 {
            let kg = Double(grams) / 1000.0
            return String(format: "%.2f kg", kg)
        }
        return "\(grams) g"
    }

    func formattedPlainTextSummary() -> String {
        var lines: [String] = []
        lines.append(title)
        if !location.isEmpty {
            lines.append("Location: \(location)")
        }
        if let shootDate {
            lines.append("Date: \(shootDate.formatted(date: .abbreviated, time: .omitted))")
        }
        var statParts = ["Packed: \(packedCount)/\(totalCount)"]
        if totalWeightGrams > 0 {
            statParts.append("Est. weight: \(Self.formattedWeight(totalWeightGrams))")
        }
        if totalCardCapacityGB > 0 {
            statParts.append("Media: \(GearSpecs.formatCapacityGB(totalCardCapacityGB))")
        }
        if totalEnergyWh > 0 {
            statParts.append("Energy: \(GearSpecs.formatDecimal(totalEnergyWh, maxFractionDigits: 1)) Wh")
        }
        lines.append(statParts.joined(separator: " · "))
        if !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Notes: \(notes)")
        }
        lines.append("")

        for category in GearCategory.allCases {
            let group = entries.filter { $0.category == category }
            guard !group.isEmpty else { continue }
            lines.append("[\(category.title)]")
            for entry in group {
                let mark = entry.isPacked ? "[x]" : "[ ]"
                let qty = entry.quantity > 1 ? " x\(entry.quantity)" : ""
                let essential = entry.isEssential ? " *" : ""
                let specText = entry.specs.inlineSummary(for: entry.category)
                let specsSuffix = specText.isEmpty ? "" : " (\(specText))"
                let note = entry.notes.isEmpty ? "" : " — \(entry.notes)"
                lines.append("\(mark) \(entry.name)\(qty)\(essential)\(specsSuffix)\(note)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

struct GearPlannerSnapshot: Codable {
    var version: Int = 2
    var inventory: [GearItem] = []
    var customTemplates: [GearKitTemplate] = []
    var lists: [GearPackingList] = []
    var catalogOverrides: [GearCatalogEntry] = []
    var customCatalogEntries: [GearCatalogEntry] = []
    var deletedBuiltInCatalogIDs: [UUID] = []
    /// Causal versions for edited, deleted, reset, and restored built-in entries.
    var builtInCatalogClocks: [String: HybridLogicalClock] = [:]

    init(
        version: Int = 2,
        inventory: [GearItem] = [],
        customTemplates: [GearKitTemplate] = [],
        lists: [GearPackingList] = [],
        catalogOverrides: [GearCatalogEntry] = [],
        customCatalogEntries: [GearCatalogEntry] = [],
        deletedBuiltInCatalogIDs: [UUID] = [],
        builtInCatalogClocks: [String: HybridLogicalClock] = [:]
    ) {
        self.version = version
        self.inventory = inventory
        self.customTemplates = customTemplates
        self.lists = lists
        self.catalogOverrides = catalogOverrides
        self.customCatalogEntries = customCatalogEntries
        self.deletedBuiltInCatalogIDs = deletedBuiltInCatalogIDs
        self.builtInCatalogClocks = builtInCatalogClocks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        inventory = try c.decodeIfPresent([GearItem].self, forKey: .inventory) ?? []
        customTemplates = try c.decodeIfPresent([GearKitTemplate].self, forKey: .customTemplates) ?? []
        lists = try c.decodeIfPresent([GearPackingList].self, forKey: .lists) ?? []
        catalogOverrides = try c.decodeIfPresent([GearCatalogEntry].self, forKey: .catalogOverrides) ?? []
        customCatalogEntries = try c.decodeIfPresent([GearCatalogEntry].self, forKey: .customCatalogEntries) ?? []
        deletedBuiltInCatalogIDs = try c.decodeIfPresent([UUID].self, forKey: .deletedBuiltInCatalogIDs) ?? []
        builtInCatalogClocks = try c.decodeIfPresent(
            [String: HybridLogicalClock].self,
            forKey: .builtInCatalogClocks
        ) ?? [:]
    }
}

struct GearImportSummary: Equatable {
    let addedInventory: Int
    let addedTemplates: Int
    let addedLists: Int
    let addedCatalogEntries: Int

    init(
        addedInventory: Int,
        addedTemplates: Int,
        addedLists: Int,
        addedCatalogEntries: Int = 0
    ) {
        self.addedInventory = addedInventory
        self.addedTemplates = addedTemplates
        self.addedLists = addedLists
        self.addedCatalogEntries = addedCatalogEntries
    }
}

@MainActor
final class GearPlannerStore: ObservableObject {
    static let shared = GearPlannerStore()

    @Published private(set) var inventory: [GearItem] = []
    @Published private(set) var customTemplates: [GearKitTemplate] = []
    @Published private(set) var lists: [GearPackingList] = []
    @Published private(set) var catalogOverrides: [UUID: GearCatalogEntry] = [:]
    @Published private(set) var customCatalogEntries: [GearCatalogEntry] = []
    @Published private(set) var deletedBuiltInCatalogIDs: Set<UUID> = []

    private var builtInCatalogClocks: [String: HybridLogicalClock] = [:]
    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("gear-planner.json")
        }
        load()
    }

    var allTemplates: [GearKitTemplate] {
        GearKitTemplate.builtInTemplates + customTemplates
    }

    var catalogEntries: [GearCatalogEntry] {
        let builtIn = BuiltInGearDatabase.allEntries.compactMap { base -> GearCatalogEntry? in
            if deletedBuiltInCatalogIDs.contains(base.id) {
                return nil
            }
            return catalogOverrides[base.id] ?? base
        }
        return builtIn + customCatalogEntries
    }

    private func recordSyncChange(_ entityKey: String) -> HybridLogicalClock? {
        CatalogSyncEngine.shared.recordLocalChange(
            entityKind: .gearPlanner,
            entityKey: entityKey
        )
    }

    private func stampInventoryForSync(at index: Int) {
        let item = inventory[index]
        inventory[index].syncClock = recordSyncChange("inventory/\(item.id.uuidString)") ?? item.syncClock
    }

    private func stampListForSync(at index: Int) {
        let list = lists[index]
        lists[index].syncClock = recordSyncChange("list/\(list.id.uuidString)") ?? list.syncClock
    }

    // MARK: - Editable Gear Database

    func builtInCatalogEntry(id: UUID) -> GearCatalogEntry? {
        BuiltInGearDatabase.byID[id]
    }

    func isBuiltInCatalogEntry(_ id: UUID) -> Bool {
        BuiltInGearDatabase.byID[id] != nil
    }

    func isModifiedBuiltInCatalogEntry(_ id: UUID) -> Bool {
        catalogOverrides[id] != nil
    }

    func upsertCatalogEntry(_ entry: GearCatalogEntry) {
        let trimmedName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        var normalized = entry
        normalized.name = trimmedName
        normalized.brand = entry.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.modelCode = entry.modelCode.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.series = entry.series.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.notes = entry.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.defaultQuantity = max(1, entry.defaultQuantity)
        normalized.weightGrams = entry.weightGrams.flatMap { $0 > 0 ? $0 : nil }
        normalized.updatedAt = Date()
        normalized.syncClock = recordSyncChange("catalog/\(normalized.id.uuidString)") ?? normalized.syncClock

        if let base = BuiltInGearDatabase.byID[normalized.id] {
            normalized.isBuiltIn = true
            if let syncClock = normalized.syncClock {
                builtInCatalogClocks[normalized.id.uuidString] = syncClock
            }
            deletedBuiltInCatalogIDs.remove(normalized.id)
            var comparison = normalized
            comparison.updatedAt = base.updatedAt
            comparison.syncClock = base.syncClock
            if comparison == base {
                catalogOverrides.removeValue(forKey: normalized.id)
            } else {
                catalogOverrides[normalized.id] = normalized
            }
        } else {
            normalized.isBuiltIn = false
            if let index = customCatalogEntries.firstIndex(where: { $0.id == normalized.id }) {
                customCatalogEntries[index] = normalized
            } else {
                customCatalogEntries.insert(normalized, at: 0)
            }
        }
        persist()
    }

    func resetBuiltInCatalogEntry(id: UUID) {
        guard isBuiltInCatalogEntry(id) else { return }
        if let clock = recordSyncChange("catalog/\(id.uuidString)") {
            builtInCatalogClocks[id.uuidString] = clock
        }
        catalogOverrides.removeValue(forKey: id)
        deletedBuiltInCatalogIDs.remove(id)
        persist()
    }

    func deleteCatalogEntry(id: UUID) {
        if isBuiltInCatalogEntry(id) {
            let clock = CatalogSyncEngine.shared.recordLocalChange(
                entityKind: .gearPlanner,
                entityKey: "catalog/\(id.uuidString)",
                isDelete: true
            )
            if let clock {
                builtInCatalogClocks[id.uuidString] = clock
            }
            catalogOverrides.removeValue(forKey: id)
            deletedBuiltInCatalogIDs.insert(id)
        } else {
            customCatalogEntries.removeAll { $0.id == id }
            CatalogSyncEngine.shared.recordLocalChange(
                entityKind: .gearPlanner,
                entityKey: "catalog/\(id.uuidString)",
                isDelete: true
            )
        }
        persist()
    }

    func restoreAllBuiltInCatalogEntries() {
        guard !deletedBuiltInCatalogIDs.isEmpty else { return }
        for id in deletedBuiltInCatalogIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            if let clock = recordSyncChange("catalog/\(id.uuidString)") {
                builtInCatalogClocks[id.uuidString] = clock
            }
        }
        deletedBuiltInCatalogIDs.removeAll()
        persist()
    }

    func inventoryContains(catalogID: UUID) -> Bool {
        inventory.contains { $0.catalogID == catalogID }
    }

    @discardableResult
    func addCatalogEntryToInventory(_ entry: GearCatalogEntry,
                                    quantity: Int? = nil,
                                    isEssential: Bool = false) -> GearItem {
        let item = GearItem(
            name: entry.name,
            category: entry.category,
            defaultQuantity: quantity ?? entry.defaultQuantity,
            weightGrams: entry.weightGrams,
            notes: entry.notes,
            isEssential: isEssential,
            brand: entry.brand,
            catalogID: entry.id,
            specs: entry.specs
        )
        upsertInventoryItem(item)
        return item
    }

    func addCatalogEntry(_ entry: GearCatalogEntry,
                         to listID: UUID,
                         quantity: Int? = nil,
                         isEssential: Bool = false) {
        let checklistEntry = GearChecklistEntry(
            from: entry,
            quantity: quantity,
            isEssential: isEssential
        )
        addEntry(checklistEntry, to: listID)
    }

    // MARK: - Gear Locker Inventory

    func upsertInventoryItem(_ item: GearItem) {
        let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let existingIndex = inventory.firstIndex(where: { $0.id == item.id })
        var normalized = item
        normalized.name = trimmed
        normalized.brand = item.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.notes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.defaultQuantity = max(1, item.defaultQuantity)
        normalized.weightGrams = item.weightGrams.flatMap { $0 > 0 ? $0 : nil }
        normalized.serialNumber = item.serialNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.purchasePrice = item.purchasePrice.flatMap { $0 >= 0 ? $0 : nil }
        let trimmedCurrency = item.currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        normalized.currencyCode = trimmedCurrency.isEmpty ? "USD" : trimmedCurrency
        normalized.firmwareVersion = item.firmwareVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.shutterCount = item.shutterCount.flatMap { $0 > 0 ? $0 : nil }
        normalized.ratedShutterLife = item.ratedShutterLife.flatMap { $0 > 0 ? $0 : nil }
        normalized.maintenanceLog = item.maintenanceLog.sorted { $0.date > $1.date }
        if normalized.shutterCount != nil && normalized.shutterCountUpdatedAt == nil {
            normalized.shutterCountUpdatedAt = existingIndex.flatMap { inventory[$0].shutterCountUpdatedAt } ?? Date()
        }
        if normalized.isTrackablePowerItem {
            let sourceUnits = normalized.batteryUnits.isEmpty
                ? (existingIndex.map { inventory[$0].batteryUnits } ?? [])
                : normalized.batteryUnits
            normalized.batteryUnits = PowerChargeCalculator.synchronizedUnits(
                sourceUnits,
                quantity: normalized.defaultQuantity
            )
        } else {
            normalized.batteryUnits = []
        }
        normalized.updatedAt = Date()
        normalized.syncClock = recordSyncChange("inventory/\(normalized.id.uuidString)") ?? normalized.syncClock
        if let index = existingIndex {
            inventory[index] = normalized
        } else {
            inventory.append(normalized)
        }
        sortInventory()
        persist()
    }

    /// Updates a matching camera body in Gear Locker using high-water-mark rules.
    /// Matches by non-empty serial number first, or by unique model match if only one body of that model exists.
    @discardableResult
    func recordShutterCountReading(
        cameraModel: String?,
        serialNumber: String?,
        shutterCount: Int,
        recordedAt: Date = Date()
    ) -> GearItem? {
        guard shutterCount > 0 else { return nil }
        let bodies = inventory.enumerated().filter { $0.element.category == .cameraBody }
        guard !bodies.isEmpty else { return nil }

        let trimmedSerial = (serialNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedIndex: Int?
        if !trimmedSerial.isEmpty,
           let bySerial = bodies.first(where: {
               $0.element.serialNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                   .caseInsensitiveCompare(trimmedSerial) == .orderedSame
           }) {
            matchedIndex = bySerial.offset
        } else if let model = cameraModel, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let modelMatches = bodies.filter { _, body in
                let catalogCode = body.catalogID.flatMap { BuiltInGearDatabase.byID[$0]?.modelCode } ?? ""
                return SonyShutterCountReader.modelAliasesMatch(
                    exifModel: model,
                    itemName: body.name,
                    modelCode: catalogCode
                )
            }
            if modelMatches.count == 1 {
                matchedIndex = modelMatches[0].offset
            } else {
                matchedIndex = nil
            }
        } else {
            matchedIndex = nil
        }

        guard let targetIndex = matchedIndex else { return nil }
        var body = inventory[targetIndex]
        if let existingCount = body.shutterCount, shutterCount <= existingCount {
            return body
        }

        body.shutterCount = shutterCount
        body.shutterCountUpdatedAt = recordedAt
        if body.ratedShutterLife == nil {
            body.ratedShutterLife = SonyShutterCountReader.defaultRatedShutterLife(for: cameraModel)
        }
        body.updatedAt = recordedAt
        body.syncClock = recordSyncChange("inventory/\(body.id.uuidString)") ?? body.syncClock
        inventory[targetIndex] = body
        sortInventory()
        persist()
        return body
    }

    // MARK: - Power & Battery Charge Tracking

    var trackablePowerItems: [GearItem] {
        inventory.filter(\.isTrackablePowerItem)
    }

    var cameraBatteryItems: [GearItem] {
        trackablePowerItems.filter { !$0.isPowerBank }
    }

    var powerBankItems: [GearItem] {
        trackablePowerItems.filter(\.isPowerBank)
    }

    func linkedLockerItem(for entry: GearChecklistEntry) -> GearItem? {
        if let gearItemID = entry.gearItemID,
           let byID = inventory.first(where: { $0.id == gearItemID }) {
            return byID
        }
        let targetName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetName.isEmpty else { return nil }
        return inventory.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(targetName) == .orderedSame
        }
    }

    func updateBatteryUnit(
        itemID: UUID,
        unitIndex: Int,
        chargePercent: Int,
        label: String? = nil,
        markChargedNow: Bool? = nil
    ) {
        guard let itemIndex = inventory.firstIndex(where: { $0.id == itemID }),
              inventory[itemIndex].isTrackablePowerItem else { return }
        var units = PowerChargeCalculator.synchronizedUnits(
            inventory[itemIndex].batteryUnits,
            quantity: inventory[itemIndex].defaultQuantity
        )
        guard units.indices.contains(unitIndex) else { return }

        let oldPercent = units[unitIndex].chargePercent
        let clampedPercent = min(100, max(0, chargePercent))
        units[unitIndex].chargePercent = clampedPercent

        if let label {
            let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedLabel.isEmpty {
                units[unitIndex].label = trimmedLabel
            }
        }

        let shouldMarkNow = markChargedNow ?? (clampedPercent > oldPercent || clampedPercent == 100)
        if shouldMarkNow {
            units[unitIndex].lastChargedAt = Date()
        }

        inventory[itemIndex].batteryUnits = units
        inventory[itemIndex].updatedAt = Date()
        stampInventoryForSync(at: itemIndex)
        persist()
    }

    func updateBatteryUnitByRemainingMAh(
        itemID: UUID,
        unitIndex: Int,
        remainingMAh: Int
    ) {
        guard let item = inventory.first(where: { $0.id == itemID }),
              let capacityMAh = item.unitCapacityMAh, capacityMAh > 0 else { return }
        let percent = PowerChargeCalculator.percent(forRemainingMAh: remainingMAh, capacityMAh: capacityMAh)
        updateBatteryUnit(itemID: itemID, unitIndex: unitIndex, chargePercent: percent)
    }

    func chargeAllUnitsToFull(itemID: UUID) {
        guard let itemIndex = inventory.firstIndex(where: { $0.id == itemID }),
              inventory[itemIndex].isTrackablePowerItem else { return }
        let now = Date()
        var units = PowerChargeCalculator.synchronizedUnits(
            inventory[itemIndex].batteryUnits,
            quantity: inventory[itemIndex].defaultQuantity
        )
        for index in units.indices {
            units[index].chargePercent = 100
            units[index].lastChargedAt = now
        }
        inventory[itemIndex].batteryUnits = units
        inventory[itemIndex].updatedAt = now
        stampInventoryForSync(at: itemIndex)
        persist()
    }

    func chargeAllPowerGearToFull() {
        let now = Date()
        var changed = false
        for itemIndex in inventory.indices where inventory[itemIndex].isTrackablePowerItem {
            var units = PowerChargeCalculator.synchronizedUnits(
                inventory[itemIndex].batteryUnits,
                quantity: inventory[itemIndex].defaultQuantity
            )
            for unitIndex in units.indices {
                units[unitIndex].chargePercent = 100
                units[unitIndex].lastChargedAt = now
            }
            inventory[itemIndex].batteryUnits = units
            inventory[itemIndex].updatedAt = now
            stampInventoryForSync(at: itemIndex)
            changed = true
        }
        if changed {
            persist()
        }
    }

    @discardableResult
    func topUpCameraBattery(
        targetItemID: UUID,
        targetUnitIndex: Int,
        fromPowerBankItemID: UUID,
        sourceUnitIndex: Int,
        efficiency: Double = PowerChargeCalculator.defaultPowerBankEfficiency
    ) -> PowerTopUpOutcome? {
        guard targetItemID != fromPowerBankItemID || targetUnitIndex != sourceUnitIndex,
              let sourceIndex = inventory.firstIndex(where: { $0.id == fromPowerBankItemID }),
              let targetIndex = inventory.firstIndex(where: { $0.id == targetItemID }) else {
            return nil
        }

        var sourceUnits = inventory[sourceIndex].resolvedBatteryUnits
        var targetUnits = inventory[targetIndex].resolvedBatteryUnits
        guard sourceUnits.indices.contains(sourceUnitIndex),
              targetUnits.indices.contains(targetUnitIndex) else {
            return nil
        }

        guard let outcome = PowerChargeCalculator.topUpTransfer(
            sourceSpecs: inventory[sourceIndex].specs,
            sourceCurrentPercent: sourceUnits[sourceUnitIndex].chargePercent,
            targetSpecs: inventory[targetIndex].specs,
            targetCurrentPercent: targetUnits[targetUnitIndex].chargePercent,
            efficiency: efficiency
        ) else {
            return nil
        }

        sourceUnits[sourceUnitIndex].chargePercent = outcome.newSourcePercent
        targetUnits[targetUnitIndex].chargePercent = outcome.newTargetPercent
        if outcome.newTargetPercent > 0 && outcome.targetMAhAdded >= 0 {
            targetUnits[targetUnitIndex].lastChargedAt = Date()
        }
        inventory[sourceIndex].batteryUnits = sourceUnits
        inventory[targetIndex].batteryUnits = targetUnits
        inventory[sourceIndex].updatedAt = Date()
        inventory[targetIndex].updatedAt = inventory[sourceIndex].updatedAt
        stampInventoryForSync(at: sourceIndex)
        if targetIndex != sourceIndex {
            stampInventoryForSync(at: targetIndex)
        }
        persist()
        return outcome
    }

    func deleteInventoryItem(id: UUID) {
        inventory.removeAll { $0.id == id }
        CatalogSyncEngine.shared.recordLocalChange(
            entityKind: .gearPlanner,
            entityKey: "inventory/\(id.uuidString)",
            isDelete: true
        )
        persist()
    }

    var totalInsuredValueByCurrency: [(currency: String, total: Double)] {
        var totals: [String: Double] = [:]
        for item in inventory {
            let value = item.totalInsuredValue
            guard value > 0 else { continue }
            let code = item.currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let key = code.isEmpty ? "USD" : code
            totals[key, default: 0] += value
        }
        return totals
            .map { (currency: $0.key, total: $0.value) }
            .sorted { lhs, rhs in
                if lhs.total != rhs.total { return lhs.total > rhs.total }
                return lhs.currency < rhs.currency
            }
    }

    private static let insuranceDateFormatterLock = NSLock()
    private static let insuranceDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    func exportInsuranceCSV() throws -> URL {
        var rows: [String] = [
            "Brand,Name,Category,Quantity,Serial Number,Purchase Date,Unit Price,Total Value,Currency,Weight (g),Specs,Notes"
        ]

        for item in inventory {
            let unitPrice = item.purchasePrice.map { String(format: "%.2f", $0) } ?? ""
            let totalValue = item.totalInsuredValue > 0 ? String(format: "%.2f", item.totalInsuredValue) : ""
            let purchaseDate: String
            if let date = item.purchaseDate {
                Self.insuranceDateFormatterLock.lock()
                purchaseDate = Self.insuranceDateFormatter.string(from: date)
                Self.insuranceDateFormatterLock.unlock()
            } else {
                purchaseDate = ""
            }
            let weight = item.weightGrams.map(String.init) ?? ""
            let specsText = item.specs.inlineSummary(for: item.category, maxItems: 8)
            let columns: [String] = [
                item.brand,
                item.name,
                item.category.title,
                String(max(1, item.defaultQuantity)),
                item.serialNumber,
                purchaseDate,
                unitPrice,
                totalValue,
                item.currencyCode,
                weight,
                specsText,
                item.notes
            ]
            rows.append(columns.map(Self.escapeCSVField).joined(separator: ","))
        }

        let csv = rows.joined(separator: "\n") + "\n"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-GearInsurance.csv")
        try Data(csv.utf8).write(to: url, options: .atomic)
        return url
    }

    private static func escapeCSVField(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            let doubled = field.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(doubled)\""
        }
        return field
    }

    // MARK: - Packing Lists

    @discardableResult
    func createList(title: String,
                    shootDate: Date? = nil,
                    location: String = "",
                    linkedMotorsportEventID: UUID? = nil,
                    fromTemplate template: GearKitTemplate? = nil,
                    includeAllInventory: Bool = false,
                    essentialsOnly: Bool = false,
                    maxBagWeightGrams: Int? = nil,
                    locationLatitude: Double? = nil,
                    locationLongitude: Double? = nil,
                    timeZoneIdentifier: String? = nil,
                    defaultAimBearingDegrees: Double? = nil) -> GearPackingList {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? "Shoot Checklist" : trimmedTitle

        var entries: [GearChecklistEntry] = []
        if let template {
            entries = template.entries.map {
                GearChecklistEntry(
                    gearItemID: $0.gearItemID,
                    name: $0.name,
                    category: $0.category,
                    quantity: $0.quantity,
                    weightGrams: $0.weightGrams,
                    notes: $0.notes,
                    isEssential: $0.isEssential,
                    isPacked: false,
                    brand: $0.brand,
                    specs: $0.specs
                )
            }
        } else if includeAllInventory {
            let source = essentialsOnly ? inventory.filter(\.isEssential) : inventory
            entries = source.map { GearChecklistEntry(from: $0) }
        }

        let now = Date()
        var list = GearPackingList(
            title: resolvedTitle,
            shootDate: shootDate,
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            linkedMotorsportEventID: linkedMotorsportEventID,
            entries: entries,
            createdAt: now,
            updatedAt: now,
            maxBagWeightGrams: maxBagWeightGrams,
            locationLatitude: locationLatitude,
            locationLongitude: locationLongitude,
            timeZoneIdentifier: timeZoneIdentifier,
            defaultAimBearingDegrees: defaultAimBearingDegrees
        )
        list.syncClock = recordSyncChange("list/\(list.id.uuidString)")
        lists.insert(list, at: 0)
        persist()
        return list
    }

    func updateListMeta(id: UUID,
                        title: String,
                        shootDate: Date?,
                        location: String,
                        linkedMotorsportEventID: UUID?,
                        notes: String,
                        maxBagWeightGrams: Int? = nil,
                        locationLatitude: Double? = nil,
                        locationLongitude: Double? = nil,
                        timeZoneIdentifier: String? = nil) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        lists[index].title = trimmedTitle.isEmpty ? lists[index].title : trimmedTitle
        lists[index].shootDate = shootDate
        lists[index].location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        lists[index].linkedMotorsportEventID = linkedMotorsportEventID
        lists[index].notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        lists[index].maxBagWeightGrams = maxBagWeightGrams.flatMap { $0 > 0 ? $0 : nil }
        if let locationLatitude, let locationLongitude {
            lists[index].locationLatitude = locationLatitude
            lists[index].locationLongitude = locationLongitude
            lists[index].timeZoneIdentifier = timeZoneIdentifier
        }
        lists[index].updatedAt = Date()
        stampListForSync(at: index)
        persist()
    }

    func updateListLightSettings(id: UUID,
                                 location: String? = nil,
                                 latitude: Double?,
                                 longitude: Double?,
                                 timeZoneIdentifier: String?,
                                 aimBearingDegrees: Double?) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        if let location {
            let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lists[index].location = trimmed
            }
        }
        lists[index].locationLatitude = latitude
        lists[index].locationLongitude = longitude
        lists[index].timeZoneIdentifier = timeZoneIdentifier
        lists[index].defaultAimBearingDegrees = aimBearingDegrees.map { SolarLunarCalculator.normalizedDegrees($0) }
        lists[index].updatedAt = Date()
        stampListForSync(at: index)
        persist()
    }

    func deleteList(id: UUID) {
        lists.removeAll { $0.id == id }
        CatalogSyncEngine.shared.recordLocalChange(
            entityKind: .gearPlanner,
            entityKey: "list/\(id.uuidString)",
            isDelete: true
        )
        persist()
    }

    @discardableResult
    func duplicateList(_ id: UUID, newTitle: String? = nil) -> GearPackingList? {
        guard let existing = lists.first(where: { $0.id == id }) else { return nil }
        let now = Date()
        let resolvedTitle = newTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (resolvedTitle?.isEmpty == false) ? resolvedTitle! : "\(existing.title) (Copy)"
        let copiedEntries = existing.entries.map {
            GearChecklistEntry(
                gearItemID: $0.gearItemID,
                name: $0.name,
                category: $0.category,
                quantity: $0.quantity,
                weightGrams: $0.weightGrams,
                notes: $0.notes,
                isEssential: $0.isEssential,
                isPacked: false,
                brand: $0.brand,
                specs: $0.specs
            )
        }
        var copy = GearPackingList(
            title: title,
            shootDate: nil,
            location: existing.location,
            linkedMotorsportEventID: nil,
            notes: existing.notes,
            entries: copiedEntries,
            createdAt: now,
            updatedAt: now,
            maxBagWeightGrams: existing.maxBagWeightGrams,
            locationLatitude: existing.locationLatitude,
            locationLongitude: existing.locationLongitude,
            timeZoneIdentifier: existing.timeZoneIdentifier,
            defaultAimBearingDegrees: existing.defaultAimBearingDegrees
        )
        copy.syncClock = recordSyncChange("list/\(copy.id.uuidString)")
        lists.insert(copy, at: 0)
        persist()
        return copy
    }

    func resetPackingState(listID: UUID) {
        guard let index = lists.firstIndex(where: { $0.id == listID }) else { return }
        for entryIndex in lists[index].entries.indices {
            lists[index].entries[entryIndex].isPacked = false
        }
        lists[index].updatedAt = Date()
        stampListForSync(at: index)
        persist()
    }

    func togglePacked(entryID: UUID, in listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }),
              let entryIndex = lists[listIndex].entries.firstIndex(where: { $0.id == entryID }) else { return }
        lists[listIndex].entries[entryIndex].isPacked.toggle()
        lists[listIndex].updatedAt = Date()
        stampListForSync(at: listIndex)
        persist()
    }

    func updateEntry(_ entry: GearChecklistEntry, in listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }),
              let entryIndex = lists[listIndex].entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var normalized = entry
        normalized.quantity = max(1, entry.quantity)
        normalized.name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.brand = entry.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.weightGrams = entry.weightGrams.flatMap { $0 > 0 ? $0 : nil }
        guard !normalized.name.isEmpty else { return }
        lists[listIndex].entries[entryIndex] = normalized
        lists[listIndex].updatedAt = Date()
        stampListForSync(at: listIndex)
        persist()
    }

    func addEntry(_ entry: GearChecklistEntry, to listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }) else { return }
        let trimmed = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var normalized = entry
        normalized.name = trimmed
        normalized.brand = entry.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.quantity = max(1, entry.quantity)
        normalized.weightGrams = entry.weightGrams.flatMap { $0 > 0 ? $0 : nil }
        lists[listIndex].entries.append(normalized)
        lists[listIndex].updatedAt = Date()
        stampListForSync(at: listIndex)
        persist()
    }

    func addInventoryItems(_ itemIDs: Set<UUID>, to listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }) else { return }
        let existingGearIDs = Set(lists[listIndex].entries.compactMap(\.gearItemID))
        var changed = false
        for item in inventory where itemIDs.contains(item.id) && !existingGearIDs.contains(item.id) {
            lists[listIndex].entries.append(GearChecklistEntry(from: item))
            changed = true
        }
        if changed {
            lists[listIndex].updatedAt = Date()
            stampListForSync(at: listIndex)
            persist()
        }
    }

    func deleteEntry(_ entryID: UUID, from listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }) else { return }
        lists[listIndex].entries.removeAll { $0.id == entryID }
        lists[listIndex].updatedAt = Date()
        stampListForSync(at: listIndex)
        persist()
    }

    // MARK: - Templates

    @discardableResult
    func saveListAsTemplate(listID: UUID, name: String, summary: String = "") -> GearKitTemplate? {
        guard let list = lists.first(where: { $0.id == listID }) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? "\(list.title) Kit" : trimmed
        let templateEntries = list.entries.map {
            GearChecklistEntry(
                gearItemID: $0.gearItemID,
                name: $0.name,
                category: $0.category,
                quantity: $0.quantity,
                weightGrams: $0.weightGrams,
                notes: $0.notes,
                isEssential: $0.isEssential,
                isPacked: false,
                brand: $0.brand,
                specs: $0.specs
            )
        }
        var template = GearKitTemplate(
            name: resolvedName,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "\(templateEntries.count) items"
                : summary.trimmingCharacters(in: .whitespacesAndNewlines),
            entries: templateEntries,
            isBuiltIn: false
        )
        template.syncClock = recordSyncChange("template/\(template.id.uuidString)")
        customTemplates.append(template)
        persist()
        return template
    }

    func deleteCustomTemplate(id: UUID) {
        customTemplates.removeAll { $0.id == id && !$0.isBuiltIn }
        CatalogSyncEngine.shared.recordLocalChange(
            entityKind: .gearPlanner,
            entityKey: "template/\(id.uuidString)",
            isDelete: true
        )
        persist()
    }

    func list(linkedToMotorsportEventID eventID: UUID) -> GearPackingList? {
        lists.first { $0.linkedMotorsportEventID == eventID }
    }

    // MARK: - Portable Export / Import

    func exportJSONFile() throws -> URL {
        let snapshot = currentSnapshot()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-GearPlanner.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    func importJSONFile(from url: URL) throws -> GearImportSummary {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(GearPlannerSnapshot.self, from: data)
        return importSnapshot(snapshot)
    }

    private static func normalizedCategory(_ category: GearCategory, specs: GearSpecs) -> GearCategory {
        if category == .power && (specs.powerKind == .charger || specs.powerKind == .acAdapter) {
            return .chargers
        }
        return category
    }

    private static func normalizedItem(_ item: GearItem) -> GearItem {
        var copy = item
        copy.category = normalizedCategory(copy.category, specs: copy.specs)
        return copy
    }

    private static func normalizedEntry(_ entry: GearChecklistEntry) -> GearChecklistEntry {
        var copy = entry
        copy.category = normalizedCategory(copy.category, specs: copy.specs)
        return copy
    }

    private static func normalizedList(_ list: GearPackingList) -> GearPackingList {
        var copy = list
        copy.entries = copy.entries.map(normalizedEntry)
        return copy
    }

    private static func normalizedTemplate(_ template: GearKitTemplate) -> GearKitTemplate {
        var copy = template
        copy.entries = copy.entries.map(normalizedEntry)
        return copy
    }

    private static func normalizedCatalogEntry(_ entry: GearCatalogEntry, isBuiltIn: Bool? = nil) -> GearCatalogEntry {
        var copy = entry
        copy.category = normalizedCategory(copy.category, specs: copy.specs)
        if let isBuiltIn {
            copy.isBuiltIn = isBuiltIn
        }
        return copy
    }

    @discardableResult
    func importSnapshot(_ snapshot: GearPlannerSnapshot) -> GearImportSummary {
        let existingInventoryIDs = Set(inventory.map(\.id))
        var addedInventory = 0
        for rawItem in snapshot.inventory where !existingInventoryIDs.contains(rawItem.id) {
            var item = Self.normalizedItem(rawItem)
            // A manual import is an intentional local addition. Give it a fresh
            // causal version so an older deletion cannot remove it on next sync.
            item.updatedAt = Date()
            item.syncClock = recordSyncChange("inventory/\(item.id.uuidString)") ?? item.syncClock
            inventory.append(item)
            addedInventory += 1
        }
        sortInventory()

        let existingTemplateIDs = Set(allTemplates.map(\.id))
        var addedTemplates = 0
        for rawTemplate in snapshot.customTemplates where !rawTemplate.isBuiltIn && !existingTemplateIDs.contains(rawTemplate.id) {
            var template = Self.normalizedTemplate(rawTemplate)
            template.updatedAt = Date()
            template.syncClock = recordSyncChange("template/\(template.id.uuidString)") ?? template.syncClock
            customTemplates.append(template)
            addedTemplates += 1
        }

        let existingListIDs = Set(lists.map(\.id))
        var addedLists = 0
        for rawList in snapshot.lists where !existingListIDs.contains(rawList.id) {
            var list = Self.normalizedList(rawList)
            list.updatedAt = Date()
            list.syncClock = recordSyncChange("list/\(list.id.uuidString)") ?? list.syncClock
            lists.append(list)
            addedLists += 1
        }
        lists.sort { $0.updatedAt > $1.updatedAt }

        let existingCustomCatalogIDs = Set(customCatalogEntries.map(\.id))
        var addedCatalogEntries = 0
        for entry in snapshot.customCatalogEntries
        where !isBuiltInCatalogEntry(entry.id) && !existingCustomCatalogIDs.contains(entry.id) {
            var normalized = Self.normalizedCatalogEntry(entry, isBuiltIn: false)
            normalized.updatedAt = Date()
            normalized.syncClock = recordSyncChange("catalog/\(normalized.id.uuidString)") ?? normalized.syncClock
            customCatalogEntries.append(normalized)
            addedCatalogEntries += 1
        }
        for overrideEntry in snapshot.catalogOverrides
        where isBuiltInCatalogEntry(overrideEntry.id)
            && catalogOverrides[overrideEntry.id] == nil
            && !deletedBuiltInCatalogIDs.contains(overrideEntry.id) {
            var normalized = Self.normalizedCatalogEntry(overrideEntry, isBuiltIn: true)
            normalized.updatedAt = Date()
            normalized.syncClock = recordSyncChange("catalog/\(normalized.id.uuidString)") ?? normalized.syncClock
            if let syncClock = normalized.syncClock {
                builtInCatalogClocks[normalized.id.uuidString] = syncClock
            }
            catalogOverrides[overrideEntry.id] = normalized
            addedCatalogEntries += 1
        }

        persist()
        return GearImportSummary(
            addedInventory: addedInventory,
            addedTemplates: addedTemplates,
            addedLists: addedLists,
            addedCatalogEntries: addedCatalogEntries
        )
    }

    /// Merges another device's complete gear snapshot using per-item causal clocks.
    /// Deletion tombstones prevent an older full snapshot from resurrecting gear,
    /// checklists, templates, or catalog entries removed on another device.
    @discardableResult
    func mergeSyncedSnapshot(
        _ snapshot: GearPlannerSnapshot,
        changes: [SyncChangeRecord]
    ) -> GearImportSummary {
        let tombstones = SyncEntityTombstones.latest(kind: .gearPlanner, changes: changes)

        func isSuppressed(
            _ prefix: String,
            _ id: UUID,
            _ updatedAt: Date,
            _ updateClock: HybridLogicalClock?
        ) -> Bool {
            SyncEntityTombstones.suppressesUpdate(
                updatedAt: updatedAt,
                updateClock: updateClock,
                tombstone: tombstones["\(prefix)/\(id.uuidString)"]
            )
        }

        var addedInventory = 0
        var addedTemplates = 0
        var addedLists = 0
        var addedCatalogEntries = 0

        for index in inventory.indices.reversed()
        where isSuppressed(
            "inventory",
            inventory[index].id,
            inventory[index].updatedAt,
            inventory[index].syncClock
        ) {
            inventory.remove(at: index)
            addedInventory += 1
        }
        for rawItem in snapshot.inventory {
            let item = Self.normalizedItem(rawItem)
            guard !isSuppressed("inventory", item.id, item.updatedAt, item.syncClock) else { continue }
            if let index = inventory.firstIndex(where: { $0.id == item.id }) {
                if SyncEntityTombstones.shouldTakeRemote(
                    localUpdatedAt: inventory[index].updatedAt,
                    localClock: inventory[index].syncClock,
                    remoteUpdatedAt: item.updatedAt,
                    remoteClock: item.syncClock
                ) {
                    inventory[index] = item
                    addedInventory += 1
                }
            } else {
                inventory.append(item)
                addedInventory += 1
            }
        }
        sortInventory()

        for index in customTemplates.indices.reversed()
        where isSuppressed(
            "template",
            customTemplates[index].id,
            customTemplates[index].updatedAt ?? .distantPast,
            customTemplates[index].syncClock
        ) {
            customTemplates.remove(at: index)
            addedTemplates += 1
        }
        for rawTemplate in snapshot.customTemplates where !rawTemplate.isBuiltIn {
            let template = Self.normalizedTemplate(rawTemplate)
            let incomingDate = template.updatedAt ?? .distantPast
            guard !isSuppressed("template", template.id, incomingDate, template.syncClock),
                  !GearKitTemplate.builtInTemplates.contains(where: { $0.id == template.id }) else {
                continue
            }
            if let index = customTemplates.firstIndex(where: { $0.id == template.id }) {
                if SyncEntityTombstones.shouldTakeRemote(
                    localUpdatedAt: customTemplates[index].updatedAt ?? .distantPast,
                    localClock: customTemplates[index].syncClock,
                    remoteUpdatedAt: incomingDate,
                    remoteClock: template.syncClock
                ) {
                    customTemplates[index] = template
                    addedTemplates += 1
                }
            } else {
                customTemplates.append(template)
                addedTemplates += 1
            }
        }

        for index in lists.indices.reversed()
        where isSuppressed("list", lists[index].id, lists[index].updatedAt, lists[index].syncClock) {
            lists.remove(at: index)
            addedLists += 1
        }
        for rawList in snapshot.lists {
            let list = Self.normalizedList(rawList)
            guard !isSuppressed("list", list.id, list.updatedAt, list.syncClock) else { continue }
            if let index = lists.firstIndex(where: { $0.id == list.id }) {
                if SyncEntityTombstones.shouldTakeRemote(
                    localUpdatedAt: lists[index].updatedAt,
                    localClock: lists[index].syncClock,
                    remoteUpdatedAt: list.updatedAt,
                    remoteClock: list.syncClock
                ) {
                    lists[index] = list
                    addedLists += 1
                }
            } else {
                lists.append(list)
                addedLists += 1
            }
        }
        lists.sort { $0.updatedAt > $1.updatedAt }

        for index in customCatalogEntries.indices.reversed()
        where isSuppressed(
            "catalog",
            customCatalogEntries[index].id,
            customCatalogEntries[index].updatedAt,
            customCatalogEntries[index].syncClock
        ) {
            customCatalogEntries.remove(at: index)
            addedCatalogEntries += 1
        }
        for entry in snapshot.customCatalogEntries where !isBuiltInCatalogEntry(entry.id) {
            guard !isSuppressed("catalog", entry.id, entry.updatedAt, entry.syncClock) else { continue }
            let normalized = Self.normalizedCatalogEntry(entry, isBuiltIn: false)
            if let index = customCatalogEntries.firstIndex(where: { $0.id == entry.id }) {
                if SyncEntityTombstones.shouldTakeRemote(
                    localUpdatedAt: customCatalogEntries[index].updatedAt,
                    localClock: customCatalogEntries[index].syncClock,
                    remoteUpdatedAt: entry.updatedAt,
                    remoteClock: entry.syncClock
                ) {
                    customCatalogEntries[index] = normalized
                    addedCatalogEntries += 1
                }
            } else {
                customCatalogEntries.append(normalized)
                addedCatalogEntries += 1
            }
        }

        let incomingDeleted = Set(snapshot.deletedBuiltInCatalogIDs.filter { isBuiltInCatalogEntry($0) })
        let incomingOverrides = Dictionary(
            snapshot.catalogOverrides
                .filter { isBuiltInCatalogEntry($0.id) }
                .map { ($0.id, Self.normalizedCatalogEntry($0, isBuiltIn: true)) },
            uniquingKeysWith: { _, latest in latest }
        )
        var catalogIDs = Set(incomingDeleted)
        catalogIDs.formUnion(incomingOverrides.keys)
        catalogIDs.formUnion(deletedBuiltInCatalogIDs)
        catalogIDs.formUnion(catalogOverrides.keys)
        for key in snapshot.builtInCatalogClocks.keys {
            if let id = UUID(uuidString: key), isBuiltInCatalogEntry(id) {
                catalogIDs.insert(id)
            }
        }
        for key in builtInCatalogClocks.keys {
            if let id = UUID(uuidString: key), isBuiltInCatalogEntry(id) {
                catalogIDs.insert(id)
            }
        }

        for id in catalogIDs {
            let key = id.uuidString
            let localOverride = catalogOverrides[id]
            let localDeleted = deletedBuiltInCatalogIDs.contains(id)
            let localClock = builtInCatalogClocks[key]
                ?? localOverride?.syncClock
                ?? (localDeleted ? tombstones["catalog/\(key)"] : nil)
            let localHasState = localDeleted || localOverride != nil || builtInCatalogClocks[key] != nil
            let localDate = localOverride?.updatedAt ?? localClock.map {
                Date(timeIntervalSince1970: Double($0.physicalMillis) / 1000)
            } ?? .distantPast

            let remoteDeleted = incomingDeleted.contains(id)
            let remoteOverride = remoteDeleted ? nil : incomingOverrides[id]
            let remoteClock = snapshot.builtInCatalogClocks[key]
                ?? (remoteDeleted ? tombstones["catalog/\(key)"] : remoteOverride?.syncClock)
            let remoteHasState = remoteDeleted || remoteOverride != nil || snapshot.builtInCatalogClocks[key] != nil
            let remoteDate = remoteOverride?.updatedAt ?? remoteClock.map {
                Date(timeIntervalSince1970: Double($0.physicalMillis) / 1000)
            } ?? .distantPast
            guard remoteHasState else { continue }

            let takeRemote: Bool
            if !localHasState {
                takeRemote = true
            } else if remoteClock != nil {
                takeRemote = SyncEntityTombstones.shouldTakeRemote(
                    localUpdatedAt: localDate,
                    localClock: localClock,
                    remoteUpdatedAt: remoteDate,
                    remoteClock: remoteClock
                )
            } else {
                // Legacy snapshots have no causal clock. They may supply a missing
                // deletion/override, but cannot overwrite a versioned local state.
                takeRemote = localClock == nil && (
                    remoteDeleted && !localDeleted
                        || remoteOverride != nil && remoteDate > localDate
                )
            }
            guard takeRemote else { continue }

            let stateChanged = localDeleted != remoteDeleted || localOverride != remoteOverride
            let clockChanged = builtInCatalogClocks[key] != remoteClock
            if remoteDeleted {
                catalogOverrides.removeValue(forKey: id)
                deletedBuiltInCatalogIDs.insert(id)
            } else {
                deletedBuiltInCatalogIDs.remove(id)
                if let override = remoteOverride {
                    catalogOverrides[id] = Self.normalizedCatalogEntry(override, isBuiltIn: true)
                } else {
                    // An explicit base state represents Reset or Restore, not missing data.
                    catalogOverrides.removeValue(forKey: id)
                }
            }
            if let remoteClock {
                builtInCatalogClocks[key] = remoteClock
            } else {
                builtInCatalogClocks.removeValue(forKey: key)
            }
            if stateChanged || clockChanged {
                addedCatalogEntries += 1
            }
        }

        let applied = addedInventory + addedTemplates + addedLists + addedCatalogEntries
        if applied > 0 {
            persist()
        }
        return GearImportSummary(
            addedInventory: addedInventory,
            addedTemplates: addedTemplates,
            addedLists: addedLists,
            addedCatalogEntries: addedCatalogEntries
        )
    }

    // MARK: - Persistence

    func currentSnapshot() -> GearPlannerSnapshot {
        GearPlannerSnapshot(
            version: 2,
            inventory: inventory,
            customTemplates: customTemplates,
            lists: lists,
            catalogOverrides: Array(catalogOverrides.values).sorted { $0.id.uuidString < $1.id.uuidString },
            customCatalogEntries: customCatalogEntries,
            deletedBuiltInCatalogIDs: Array(deletedBuiltInCatalogIDs).sorted { $0.uuidString < $1.uuidString },
            builtInCatalogClocks: builtInCatalogClocks
        )
    }

    private func sortInventory() {
        inventory.sort {
            if $0.category != $1.category {
                let left = GearCategory.allCases.firstIndex(of: $0.category) ?? 0
                let right = GearCategory.allCases.firstIndex(of: $1.category) ?? 0
                return left < right
            }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func load() {
        Self.persistQueue.sync {}
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(GearPlannerSnapshot.self, from: data) {
            applyLoadedSnapshot(decoded)
            return
        }
        // Fallback default date decoding if saved with default date strategy
        if let decoded = try? JSONDecoder().decode(GearPlannerSnapshot.self, from: data) {
            applyLoadedSnapshot(decoded)
        }
    }

    private func applyLoadedSnapshot(_ decoded: GearPlannerSnapshot) {
        inventory = decoded.inventory.map(Self.normalizedItem)
        customTemplates = decoded.customTemplates.filter { !$0.isBuiltIn }.map(Self.normalizedTemplate)
        lists = decoded.lists.map(Self.normalizedList)
        var overrides: [UUID: GearCatalogEntry] = [:]
        for entry in decoded.catalogOverrides where isBuiltInCatalogEntry(entry.id) {
            overrides[entry.id] = Self.normalizedCatalogEntry(entry, isBuiltIn: true)
        }
        catalogOverrides = overrides
        customCatalogEntries = decoded.customCatalogEntries
            .filter { !isBuiltInCatalogEntry($0.id) }
            .map { Self.normalizedCatalogEntry($0, isBuiltIn: false) }
        deletedBuiltInCatalogIDs = Set(decoded.deletedBuiltInCatalogIDs.filter { isBuiltInCatalogEntry($0) })
        builtInCatalogClocks = decoded.builtInCatalogClocks.filter {
            guard let id = UUID(uuidString: $0.key) else { return false }
            return isBuiltInCatalogEntry(id)
        }
    }

    private static let persistQueue = DispatchQueue(label: "com.tapelessbus.photoforge.gear-planner-persist", qos: .utility)
    private static let persistEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private func persist() {
        let snapshot = currentSnapshot()
        let targetURL = storageURL
        Self.persistQueue.async {
            do {
                let fm = FileManager.default
                let directory = targetURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: directory.path) {
                    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                }
                let data = try Self.persistEncoder.encode(snapshot)
                try data.write(to: targetURL, options: .atomic)
            } catch {
                AppDiagnostics.recordError("gear_planner.persist_failed", error: error)
            }
        }
        CatalogSyncEngine.shared.recordLocalChange(entityKind: .gearPlanner, entityKey: "gear")
    }
}
