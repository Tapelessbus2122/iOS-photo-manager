import Foundation

// MARK: - Typed Filter Enums

enum GearFocalLengthKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case prime = "Prime"
    case zoom = "Zoom"

    var id: String { rawValue }
}

enum GearCardTypeFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case cfexpressA = "CFexpress Type A"
    case cfexpressB = "CFexpress Type B"
    case sd = "SD / SDXC"
    case microSD = "microSD"

    var id: String { rawValue }

    func matches(cardType: String) -> Bool {
        let upper = cardType.uppercased()
        switch self {
        case .cfexpressA:
            return upper.contains("CFEXPRESS TYPE A") || upper.contains("CFEXPRESS A")
        case .cfexpressB:
            return upper.contains("CFEXPRESS TYPE B") || upper.contains("CFEXPRESS B")
        case .microSD:
            return upper.contains("MICROSD")
        case .sd:
            let stripped = upper
                .replacingOccurrences(of: "MICROSDXC", with: "")
                .replacingOccurrences(of: "MICROSDHC", with: "")
                .replacingOccurrences(of: "MICROSD", with: "")
            return stripped.contains("SDXC") || stripped.contains("SDHC") || stripped.contains("SD")
        }
    }
}

enum GearCardInterfaceFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case uhsI = "UHS-I"
    case uhsII = "UHS-II"
    case cfexpress2 = "CFexpress 2.0"
    case cfexpress4 = "CFexpress 4.0"

    var id: String { rawValue }

    func matches(cardType: String, speedClass: String) -> Bool {
        let combined = "\(cardType) \(speedClass)".uppercased()
        switch self {
        case .uhsII:
            return combined.contains("UHS-II") || combined.contains("UHS II")
        case .uhsI:
            let stripped = combined
                .replacingOccurrences(of: "UHS-II", with: "")
                .replacingOccurrences(of: "UHS II", with: "")
            return stripped.contains("UHS-I") || stripped.contains("UHS I")
        case .cfexpress4:
            return combined.contains("CFEXPRESS 4.0")
                || combined.contains("CFEXPRESS 4")
                || combined.contains("PCIE 4.0")
        case .cfexpress2:
            return combined.contains("CFEXPRESS 2.0")
                || combined.contains("CFEXPRESS 2")
                || combined.contains("PCIE 3.0")
        }
    }
}

enum GearCardSpeedClassFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case v30 = "V30"
    case v60 = "V60"
    case v90 = "V90"
    case vpg200 = "VPG200"
    case vpg400 = "VPG400"

    var id: String { rawValue }

    func matches(speedClass: String) -> Bool {
        speedClass.localizedCaseInsensitiveContains(rawValue)
    }
}

enum GearPortInterfaceFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case thunderboltUSB4 = "USB4 / Thunderbolt"
    case usbC10Gbps = "USB-C 10Gbps"
    case usbC5Gbps = "USB-C 5Gbps"
    case usbC = "USB-C"
    case lightning = "Lightning"

    var id: String { rawValue }

    func matches(interfaceType: String) -> Bool {
        let upper = interfaceType.uppercased()
        switch self {
        case .thunderboltUSB4:
            return upper.contains("THUNDERBOLT") || upper.contains("USB4") || upper.contains("USB 4")
        case .usbC10Gbps:
            return upper.contains("10GBPS") || upper.contains("GEN 2")
        case .usbC5Gbps:
            return upper.contains("5GBPS") || upper.contains("GEN 1")
        case .usbC:
            return upper.contains("USB-C") || upper.contains("USB4") || upper.contains("THUNDERBOLT")
        case .lightning:
            return upper.contains("LIGHTNING")
        }
    }
}

// MARK: - Active Filter Chip & Dynamic Option Discovery

struct GearActiveFilterChip: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case brand(String)
        case mountSystem(String)
        case sensorFormat(String)
        case maxWeightGrams
        case essentialsOnly

        case focalLengthKind
        case focalLengthRange
        case apertureRange
        case filterThreadMM
        case opticalStabilizationOnly

        case megapixelsRange
        case minBurstFPS

        case cardType(GearCardTypeFilter)
        case cardInterface(GearCardInterfaceFilter)
        case speedClass(GearCardSpeedClassFilter)
        case portInterface(GearPortInterfaceFilter)
        case storageCapacityRange
        case minReadSpeedMBs
        case minWriteSpeedMBs

        case batteryMAhRange
        case energyWhRange
        case batteryModel(String)

        case chipset(String)
    }

    let kind: Kind
    let label: String

    var id: String {
        switch kind {
        case .brand(let value): return "brand:\(value)"
        case .mountSystem(let value): return "mount:\(value)"
        case .sensorFormat(let value): return "sensor:\(value)"
        case .maxWeightGrams: return "maxWeightGrams"
        case .essentialsOnly: return "essentialsOnly"
        case .focalLengthKind: return "focalLengthKind"
        case .focalLengthRange: return "focalLengthRange"
        case .apertureRange: return "apertureRange"
        case .filterThreadMM: return "filterThreadMM"
        case .opticalStabilizationOnly: return "opticalStabilizationOnly"
        case .megapixelsRange: return "megapixelsRange"
        case .minBurstFPS: return "minBurstFPS"
        case .cardType(let value): return "cardType:\(value.id)"
        case .cardInterface(let value): return "cardInterface:\(value.id)"
        case .speedClass(let value): return "speedClass:\(value.id)"
        case .portInterface(let value): return "portInterface:\(value.id)"
        case .storageCapacityRange: return "storageCapacityRange"
        case .minReadSpeedMBs: return "minReadSpeedMBs"
        case .minWriteSpeedMBs: return "minWriteSpeedMBs"
        case .batteryMAhRange: return "batteryMAhRange"
        case .energyWhRange: return "energyWhRange"
        case .batteryModel(let value): return "batteryModel:\(value)"
        case .chipset(let value): return "chipset:\(value)"
        }
    }
}

struct GearFilterAvailableOptions: Equatable, Sendable {
    let brands: [String]
    let mountSystems: [String]
    let sensorFormats: [String]
    let batteryModels: [String]
    let chipsets: [String]
    let filterThreadsMM: [Double]

    static func from(catalogEntries: [GearCatalogEntry]) -> GearFilterAvailableOptions {
        build(from: catalogEntries.map { ($0.brand, $0.specs) })
    }

    static func from(inventoryItems: [GearItem]) -> GearFilterAvailableOptions {
        build(from: inventoryItems.map { ($0.brand, $0.specs) })
    }

    private static func build(from pairs: [(brand: String, specs: GearSpecs)]) -> GearFilterAvailableOptions {
        var brandsMap: [String: String] = [:]
        var mountsMap: [String: String] = [:]
        var sensorsMap: [String: String] = [:]
        var batteriesMap: [String: String] = [:]
        var chipsetsMap: [String: String] = [:]
        var threadsSet = Set<Double>()

        func insert(_ raw: String, into map: inout [String: String], normalizeSensor: Bool = false) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let canonical: String
            if normalizeSensor && trimmed.caseInsensitiveCompare("APS-C / Super35") == .orderedSame {
                canonical = "APS-C"
            } else {
                canonical = trimmed
            }
            let key = canonical.lowercased()
            if map[key] == nil {
                map[key] = canonical
            }
        }

        for pair in pairs {
            insert(pair.brand, into: &brandsMap)
            insert(pair.specs.mountSystem, into: &mountsMap)
            insert(pair.specs.sensorFormat, into: &sensorsMap, normalizeSensor: true)
            insert(pair.specs.batteryModel, into: &batteriesMap)
            insert(pair.specs.batteryType, into: &batteriesMap)
            insert(pair.specs.chipset, into: &chipsetsMap)
            if let thread = pair.specs.filterThreadMM, thread > 0 {
                let rounded = (thread * 10.0).rounded() / 10.0
                threadsSet.insert(rounded)
            }
        }

        let sortAlpha: ([String: String]) -> [String] = { map in
            map.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }

        return GearFilterAvailableOptions(
            brands: sortAlpha(brandsMap),
            mountSystems: sortAlpha(mountsMap),
            sensorFormats: sortAlpha(sensorsMap),
            batteryModels: sortAlpha(batteriesMap),
            chipsets: sortAlpha(chipsetsMap),
            filterThreadsMM: threadsSet.sorted()
        )
    }
}

// MARK: - Comprehensive Gear Spec Filter

struct GearSearchFilter: Equatable, Hashable, Sendable {
    // General
    var brands: Set<String> = []
    var mountSystems: Set<String> = []
    var sensorFormats: Set<String> = []
    var maxWeightGrams: Int? = nil
    var essentialsOnly: Bool = false

    // Lens
    var focalLengthKind: GearFocalLengthKind? = nil
    var focalLengthMinMM: Double? = nil
    var focalLengthMaxMM: Double? = nil
    var minApertureFStop: Double? = nil
    var maxApertureFStop: Double? = nil
    var filterThreadMM: Double? = nil
    var opticalStabilizationOnly: Bool = false

    // Camera
    var minMegapixels: Double? = nil
    var maxMegapixels: Double? = nil
    var minBurstFPS: Double? = nil

    // Memory Cards & Storage
    var cardTypes: Set<GearCardTypeFilter> = []
    var cardInterfaces: Set<GearCardInterfaceFilter> = []
    var speedClasses: Set<GearCardSpeedClassFilter> = []
    var portInterfaces: Set<GearPortInterfaceFilter> = []
    var minCapacityGB: Int? = nil
    var maxCapacityGB: Int? = nil
    var minReadSpeedMBs: Int? = nil
    var minWriteSpeedMBs: Int? = nil

    // Battery & Power
    var minCapacityMAh: Int? = nil
    var maxCapacityMAh: Int? = nil
    var minEnergyWh: Double? = nil
    var maxEnergyWh: Double? = nil
    var batteryModels: Set<String> = []

    // Tablets
    var chipsets: Set<String> = []

    var activeChips: [GearActiveFilterChip] {
        var chips: [GearActiveFilterChip] = []

        if essentialsOnly {
            chips.append(.init(kind: .essentialsOnly, label: "Essentials"))
        }
        for brand in brands.sorted() {
            chips.append(.init(kind: .brand(brand), label: brand))
        }
        for mount in mountSystems.sorted() {
            chips.append(.init(kind: .mountSystem(mount), label: mount))
        }
        for sensor in sensorFormats.sorted() {
            chips.append(.init(kind: .sensorFormat(sensor), label: sensor))
        }
        if let focalLengthKind {
            chips.append(.init(kind: .focalLengthKind, label: focalLengthKind.rawValue))
        }
        if let focalLabel = Self.doubleRangeLabel(
            min: focalLengthMinMM,
            max: focalLengthMaxMM,
            unit: "mm",
            maxFractionDigits: 0
        ) {
            chips.append(.init(kind: .focalLengthRange, label: focalLabel))
        }
        if let apertureLabel = Self.apertureRangeLabel(min: minApertureFStop, max: maxApertureFStop) {
            chips.append(.init(kind: .apertureRange, label: apertureLabel))
        }
        if let thread = filterThreadMM, thread > 0 {
            chips.append(.init(kind: .filterThreadMM, label: "ø\(GearSpecs.formatDecimal(thread, maxFractionDigits: 1))mm"))
        }
        if opticalStabilizationOnly {
            chips.append(.init(kind: .opticalStabilizationOnly, label: "Stabilized (OSS/OS/VC)"))
        }
        if let mpLabel = Self.doubleRangeLabel(
            min: minMegapixels,
            max: maxMegapixels,
            unit: " MP",
            maxFractionDigits: 1
        ) {
            chips.append(.init(kind: .megapixelsRange, label: mpLabel))
        }
        if let minBurstFPS, minBurstFPS > 0 {
            chips.append(.init(kind: .minBurstFPS, label: "≥ \(GearSpecs.formatDecimal(minBurstFPS, maxFractionDigits: 1)) fps"))
        }
        for cardType in GearCardTypeFilter.allCases where cardTypes.contains(cardType) {
            chips.append(.init(kind: .cardType(cardType), label: cardType.rawValue))
        }
        for iface in GearCardInterfaceFilter.allCases where cardInterfaces.contains(iface) {
            chips.append(.init(kind: .cardInterface(iface), label: iface.rawValue))
        }
        for speedClass in GearCardSpeedClassFilter.allCases where speedClasses.contains(speedClass) {
            chips.append(.init(kind: .speedClass(speedClass), label: speedClass.rawValue))
        }
        if let capLabel = Self.capacityRangeLabel(minGB: minCapacityGB, maxGB: maxCapacityGB) {
            chips.append(.init(kind: .storageCapacityRange, label: capLabel))
        }
        if let minReadSpeedMBs, minReadSpeedMBs > 0 {
            chips.append(.init(kind: .minReadSpeedMBs, label: "Read ≥ \(minReadSpeedMBs) MB/s"))
        }
        if let minWriteSpeedMBs, minWriteSpeedMBs > 0 {
            chips.append(.init(kind: .minWriteSpeedMBs, label: "Write ≥ \(minWriteSpeedMBs) MB/s"))
        }
        for port in GearPortInterfaceFilter.allCases where portInterfaces.contains(port) {
            chips.append(.init(kind: .portInterface(port), label: port.rawValue))
        }
        if let mahLabel = Self.intRangeLabel(min: minCapacityMAh, max: maxCapacityMAh, unit: " mAh") {
            chips.append(.init(kind: .batteryMAhRange, label: mahLabel))
        }
        if let whLabel = Self.doubleRangeLabel(min: minEnergyWh, max: maxEnergyWh, unit: " Wh", maxFractionDigits: 1) {
            chips.append(.init(kind: .energyWhRange, label: whLabel))
        }
        for model in batteryModels.sorted() {
            chips.append(.init(kind: .batteryModel(model), label: model))
        }
        for chip in chipsets.sorted() {
            chips.append(.init(kind: .chipset(chip), label: chip))
        }
        if let maxWeightGrams, maxWeightGrams > 0 {
            chips.append(.init(kind: .maxWeightGrams, label: "≤ \(GearPackingList.formattedWeight(maxWeightGrams))"))
        }

        return chips
    }

    var activeFilterCount: Int { activeChips.count }

    var isActive: Bool { !activeChips.isEmpty }

    mutating func removeChip(_ kind: GearActiveFilterChip.Kind) {
        switch kind {
        case .brand(let value):
            brands.remove(value)
        case .mountSystem(let value):
            mountSystems.remove(value)
        case .sensorFormat(let value):
            sensorFormats.remove(value)
        case .maxWeightGrams:
            maxWeightGrams = nil
        case .essentialsOnly:
            essentialsOnly = false
        case .focalLengthKind:
            focalLengthKind = nil
        case .focalLengthRange:
            focalLengthMinMM = nil
            focalLengthMaxMM = nil
        case .apertureRange:
            minApertureFStop = nil
            maxApertureFStop = nil
        case .filterThreadMM:
            filterThreadMM = nil
        case .opticalStabilizationOnly:
            opticalStabilizationOnly = false
        case .megapixelsRange:
            minMegapixels = nil
            maxMegapixels = nil
        case .minBurstFPS:
            minBurstFPS = nil
        case .cardType(let value):
            cardTypes.remove(value)
        case .cardInterface(let value):
            cardInterfaces.remove(value)
        case .speedClass(let value):
            speedClasses.remove(value)
        case .portInterface(let value):
            portInterfaces.remove(value)
        case .storageCapacityRange:
            minCapacityGB = nil
            maxCapacityGB = nil
        case .minReadSpeedMBs:
            minReadSpeedMBs = nil
        case .minWriteSpeedMBs:
            minWriteSpeedMBs = nil
        case .batteryMAhRange:
            minCapacityMAh = nil
            maxCapacityMAh = nil
        case .energyWhRange:
            minEnergyWh = nil
            maxEnergyWh = nil
        case .batteryModel(let value):
            batteryModels.remove(value)
        case .chipset(let value):
            chipsets.remove(value)
        }
    }

    mutating func reset() {
        self = GearSearchFilter()
    }

    // MARK: - Matching

    static func tokenizeQuery(_ query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func matches(
        catalogEntry entry: GearCatalogEntry,
        selectedCategory: GearCategory? = nil,
        query: String = ""
    ) -> Bool {
        matches(
            catalogEntry: entry,
            selectedCategory: selectedCategory,
            queryTokens: Self.tokenizeQuery(query)
        )
    }

    func matches(
        catalogEntry entry: GearCatalogEntry,
        selectedCategory: GearCategory? = nil,
        queryTokens: [String]
    ) -> Bool {
        matches(
            name: entry.name,
            brand: entry.brand,
            category: entry.category,
            weightGrams: entry.weightGrams,
            isEssential: false,
            specs: entry.specs,
            searchableText: entry.searchableText,
            selectedCategory: selectedCategory,
            queryTokens: queryTokens
        )
    }

    func matches(
        inventoryItem item: GearItem,
        selectedCategory: GearCategory? = nil,
        query: String = ""
    ) -> Bool {
        matches(
            inventoryItem: item,
            selectedCategory: selectedCategory,
            queryTokens: Self.tokenizeQuery(query)
        )
    }

    func matches(
        inventoryItem item: GearItem,
        selectedCategory: GearCategory? = nil,
        queryTokens: [String]
    ) -> Bool {
        matches(
            name: item.name,
            brand: item.brand,
            category: item.category,
            weightGrams: item.weightGrams,
            isEssential: item.isEssential,
            specs: item.specs,
            searchableText: item.searchableText,
            selectedCategory: selectedCategory,
            queryTokens: queryTokens
        )
    }

    private func matches(
        name: String,
        brand: String,
        category: GearCategory,
        weightGrams: Int?,
        isEssential: Bool,
        specs: GearSpecs,
        searchableText: String,
        selectedCategory: GearCategory?,
        queryTokens: [String]
    ) -> Bool {
        // 1. Category check
        if let selectedCategory, category != selectedCategory {
            return false
        }

        // 2. Multi-token text query check
        if !queryTokens.isEmpty {
            if !queryTokens.allSatisfy({ searchableText.localizedCaseInsensitiveContains($0) }) {
                return false
            }
        }

        // 3. Essentials only (Gear Locker)
        if essentialsOnly && !isEssential {
            return false
        }

        // 4. Brands (with word-boundary fallback for legacy locker items without brand populated)
        if !brands.isEmpty {
            let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchedBrand = brands.contains { selected in
                if !trimmedBrand.isEmpty {
                    return trimmedBrand.caseInsensitiveCompare(selected) == .orderedSame
                }
                return Self.containsWholeWord(selected, in: name)
            }
            if !matchedBrand {
                return false
            }
        }

        // 5. Lens Mount
        if !mountSystems.isEmpty {
            let mount = specs.mountSystem.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mount.isEmpty else { return false }
            let matchedMount = mountSystems.contains { selected in
                mount.caseInsensitiveCompare(selected) == .orderedSame
                    || mount.localizedCaseInsensitiveContains(selected)
            }
            if !matchedMount {
                return false
            }
        }

        // 6. Sensor Format
        if !sensorFormats.isEmpty {
            let sensor = specs.sensorFormat.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sensor.isEmpty else { return false }
            let matchedSensor = sensorFormats.contains { selected in
                sensor.caseInsensitiveCompare(selected) == .orderedSame
                    || sensor.localizedCaseInsensitiveContains(selected)
            }
            if !matchedSensor {
                return false
            }
        }

        // 7. Max Weight
        if let maxWeight = maxWeightGrams, maxWeight > 0 {
            guard let itemWeight = weightGrams, itemWeight > 0, itemWeight <= maxWeight else {
                return false
            }
        }

        // 8. Focal Length (Prime/Zoom & Range Overlap)
        let activeFocalMin = focalLengthMinMM.flatMap { $0 > 0 ? $0 : nil }
        let activeFocalMax = focalLengthMaxMM.flatMap { $0 > 0 ? $0 : nil }
        if focalLengthKind != nil || activeFocalMin != nil || activeFocalMax != nil {
            guard let rawMin = specs.focalLengthMinMM ?? specs.focalLengthMaxMM, rawMin > 0 else {
                return false
            }
            let rawMax = max(rawMin, specs.focalLengthMaxMM ?? rawMin)

            if let focalLengthKind {
                switch focalLengthKind {
                case .prime:
                    if abs(rawMax - rawMin) >= 0.01 { return false }
                case .zoom:
                    if rawMax <= rawMin + 0.01 { return false }
                }
            }

            let (low, high) = Self.normalizedDoubleBounds(min: activeFocalMin, max: activeFocalMax)
            if let low, rawMax < low - 0.01 { return false }
            if let high, rawMin > high + 0.01 { return false }
        }

        // 9. Aperture (Wide f-stop range)
        let activeApMin = minApertureFStop.flatMap { $0 > 0 ? $0 : nil }
        let activeApMax = maxApertureFStop.flatMap { $0 > 0 ? $0 : nil }
        if activeApMin != nil || activeApMax != nil {
            guard let wide = specs.maxApertureWide, wide > 0 else { return false }
            let (low, high) = Self.normalizedDoubleBounds(min: activeApMin, max: activeApMax)
            if let low, wide < low - 0.01 { return false }
            if let high, wide > high + 0.01 { return false }
        }

        // 10. Filter Thread
        if let targetThread = filterThreadMM, targetThread > 0 {
            guard let thread = specs.filterThreadMM, abs(thread - targetThread) < 0.1 else {
                return false
            }
        }

        // 11. Optical Stabilization
        if opticalStabilizationOnly && specs.opticalStabilization != true {
            return false
        }

        // 12. Megapixels
        let activeMPMin = minMegapixels.flatMap { $0 > 0 ? $0 : nil }
        let activeMPMax = maxMegapixels.flatMap { $0 > 0 ? $0 : nil }
        if activeMPMin != nil || activeMPMax != nil {
            guard let mp = specs.megapixels, mp > 0 else { return false }
            let (low, high) = Self.normalizedDoubleBounds(min: activeMPMin, max: activeMPMax)
            if let low, mp < low - 0.05 { return false }
            if let high, mp > high + 0.05 { return false }
        }

        // 13. Burst Rate
        if let minFPS = minBurstFPS, minFPS > 0 {
            guard let fps = specs.burstRateFPS, fps >= minFPS - 0.05 else {
                return false
            }
        }

        // 14. Card Type
        if !cardTypes.isEmpty {
            let trimmedCard = specs.cardType.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCard.isEmpty,
                  cardTypes.contains(where: { $0.matches(cardType: trimmedCard) }) else {
                return false
            }
        }

        // 15. Card Interface
        if !cardInterfaces.isEmpty {
            guard cardInterfaces.contains(where: {
                $0.matches(cardType: specs.cardType, speedClass: specs.speedClass)
            }) else {
                return false
            }
        }

        // 16. Card Speed Class
        if !speedClasses.isEmpty {
            let trimmedClass = specs.speedClass.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedClass.isEmpty,
                  speedClasses.contains(where: { $0.matches(speedClass: trimmedClass) }) else {
                return false
            }
        }

        // 17. Port Interface
        if !portInterfaces.isEmpty {
            let trimmedPort = specs.interfaceType.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPort.isEmpty,
                  portInterfaces.contains(where: { $0.matches(interfaceType: trimmedPort) }) else {
                return false
            }
        }

        // 18. Storage Capacity (GB / TB)
        let activeCapMin = minCapacityGB.flatMap { $0 > 0 ? $0 : nil }
        let activeCapMax = maxCapacityGB.flatMap { $0 > 0 ? $0 : nil }
        if activeCapMin != nil || activeCapMax != nil {
            guard let gb = specs.capacityGB, gb > 0 else { return false }
            let (low, high) = Self.normalizedIntBounds(min: activeCapMin, max: activeCapMax)
            if let low, gb < low { return false }
            if let high, gb > high { return false }
        }

        // 19. Read / Write Speeds
        if let minRead = minReadSpeedMBs, minRead > 0 {
            guard let read = specs.readSpeedMBs, read >= minRead else {
                return false
            }
        }
        if let minWrite = minWriteSpeedMBs, minWrite > 0 {
            guard let write = specs.writeSpeedMBs, write >= minWrite else {
                return false
            }
        }

        // 20. Battery Capacity (mAh)
        let activeMAhMin = minCapacityMAh.flatMap { $0 > 0 ? $0 : nil }
        let activeMAhMax = maxCapacityMAh.flatMap { $0 > 0 ? $0 : nil }
        if activeMAhMin != nil || activeMAhMax != nil {
            guard let mAh = specs.capacityMAh, mAh > 0 else { return false }
            let (low, high) = Self.normalizedIntBounds(min: activeMAhMin, max: activeMAhMax)
            if let low, mAh < low { return false }
            if let high, mAh > high { return false }
        }

        // 21. Energy Capacity (Wh)
        let activeWhMin = minEnergyWh.flatMap { $0 > 0 ? $0 : nil }
        let activeWhMax = maxEnergyWh.flatMap { $0 > 0 ? $0 : nil }
        if activeWhMin != nil || activeWhMax != nil {
            guard let wh = specs.energyCapacityWh, wh > 0 else { return false }
            let (low, high) = Self.normalizedDoubleBounds(min: activeWhMin, max: activeWhMax)
            if let low, wh < low - 0.05 { return false }
            if let high, wh > high + 0.05 { return false }
        }

        // 22. Battery Model
        if !batteryModels.isEmpty {
            let model = specs.batteryModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let fit = specs.batteryType.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty || !fit.isEmpty else { return false }
            let matchedBattery = batteryModels.contains { selected in
                (!model.isEmpty && (model.caseInsensitiveCompare(selected) == .orderedSame || model.localizedCaseInsensitiveContains(selected)))
                    || (!fit.isEmpty && (fit.caseInsensitiveCompare(selected) == .orderedSame || fit.localizedCaseInsensitiveContains(selected)))
            }
            if !matchedBattery {
                return false
            }
        }

        // 23. Chipset
        if !chipsets.isEmpty {
            let chip = specs.chipset.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !chip.isEmpty else { return false }
            let matchedChip = chipsets.contains { selected in
                chip.caseInsensitiveCompare(selected) == .orderedSame
                    || chip.localizedCaseInsensitiveContains(selected)
            }
            if !matchedChip {
                return false
            }
        }

        return true
    }

    // MARK: - Bound & Chip Helpers

    private static func normalizedDoubleBounds(min low: Double?, max high: Double?) -> (Double?, Double?) {
        if let low, let high, low > high {
            return (high, low)
        }
        return (low, high)
    }

    private static func normalizedIntBounds(min low: Int?, max high: Int?) -> (Int?, Int?) {
        if let low, let high, low > high {
            return (high, low)
        }
        return (low, high)
    }

    private static func doubleRangeLabel(
        min rawMin: Double?,
        max rawMax: Double?,
        unit: String,
        maxFractionDigits: Int
    ) -> String? {
        let minVal = rawMin.flatMap { $0 > 0 ? $0 : nil }
        let maxVal = rawMax.flatMap { $0 > 0 ? $0 : nil }
        guard minVal != nil || maxVal != nil else { return nil }
        let (low, high) = normalizedDoubleBounds(min: minVal, max: maxVal)
        let fmt: (Double) -> String = { GearSpecs.formatDecimal($0, maxFractionDigits: maxFractionDigits) }
        if let low, let high {
            if abs(low - high) < 0.01 {
                return "\(fmt(low))\(unit)"
            }
            return "\(fmt(low))–\(fmt(high))\(unit)"
        }
        if let low {
            return "≥ \(fmt(low))\(unit)"
        }
        if let high {
            return "≤ \(fmt(high))\(unit)"
        }
        return nil
    }

    private static func apertureRangeLabel(min rawMin: Double?, max rawMax: Double?) -> String? {
        let minVal = rawMin.flatMap { $0 > 0 ? $0 : nil }
        let maxVal = rawMax.flatMap { $0 > 0 ? $0 : nil }
        guard minVal != nil || maxVal != nil else { return nil }
        let (low, high) = normalizedDoubleBounds(min: minVal, max: maxVal)
        let fmt: (Double) -> String = { GearSpecs.formatDecimal($0, maxFractionDigits: 1) }
        if let low, let high {
            if abs(low - high) < 0.01 {
                return "f/\(fmt(low))"
            }
            return "f/\(fmt(low))–f/\(fmt(high))"
        }
        if let low {
            return "≥ f/\(fmt(low))"
        }
        if let high {
            return "≤ f/\(fmt(high))"
        }
        return nil
    }

    private static func capacityRangeLabel(minGB rawMin: Int?, maxGB rawMax: Int?) -> String? {
        let minVal = rawMin.flatMap { $0 > 0 ? $0 : nil }
        let maxVal = rawMax.flatMap { $0 > 0 ? $0 : nil }
        guard minVal != nil || maxVal != nil else { return nil }
        let (low, high) = normalizedIntBounds(min: minVal, max: maxVal)
        if let low, let high {
            if low == high {
                return GearSpecs.formatCapacityGB(low)
            }
            return "\(GearSpecs.formatCapacityGB(low))–\(GearSpecs.formatCapacityGB(high))"
        }
        if let low {
            return "≥ \(GearSpecs.formatCapacityGB(low))"
        }
        if let high {
            return "≤ \(GearSpecs.formatCapacityGB(high))"
        }
        return nil
    }

    private static func intRangeLabel(min rawMin: Int?, max rawMax: Int?, unit: String) -> String? {
        let minVal = rawMin.flatMap { $0 > 0 ? $0 : nil }
        let maxVal = rawMax.flatMap { $0 > 0 ? $0 : nil }
        guard minVal != nil || maxVal != nil else { return nil }
        let (low, high) = normalizedIntBounds(min: minVal, max: maxVal)
        if let low, let high {
            if low == high {
                return "\(low)\(unit)"
            }
            return "\(low)–\(high)\(unit)"
        }
        if let low {
            return "≥ \(low)\(unit)"
        }
        if let high {
            return "≤ \(high)\(unit)"
        }
        return nil
    }

    private static func containsWholeWord(_ needle: String, in haystack: String) -> Bool {
        let trimmed = needle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !haystack.isEmpty else { return false }

        @inline(__always)
        func isWordChar(_ ch: Character) -> Bool {
            ch.isLetter || ch.isNumber || ch == "_"
        }

        var searchStart = haystack.startIndex
        while searchStart < haystack.endIndex,
              let range = haystack.range(of: trimmed, options: [.caseInsensitive], range: searchStart..<haystack.endIndex) {
            let startOK: Bool
            if range.lowerBound == haystack.startIndex {
                startOK = true
            } else {
                let prev = haystack.index(before: range.lowerBound)
                startOK = !isWordChar(haystack[prev])
            }

            let endOK: Bool
            if range.upperBound == haystack.endIndex {
                endOK = true
            } else {
                endOK = !isWordChar(haystack[range.upperBound])
            }

            if startOK && endOK {
                return true
            }
            searchStart = haystack.index(after: range.lowerBound)
        }
        return false
    }
}
