import Foundation

enum GearKitIssueSeverity: String, Codable, Hashable, Comparable, Sendable {
    case info
    case warning
    case critical

    private var sortOrder: Int {
        switch self {
        case .critical: return 2
        case .warning: return 1
        case .info: return 0
        }
    }

    static func < (lhs: GearKitIssueSeverity, rhs: GearKitIssueSeverity) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    var title: String {
        switch self {
        case .critical: return "Issue"
        case .warning: return "Warning"
        case .info: return "Advisory"
        }
    }

    var symbol: String {
        switch self {
        case .critical: return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

struct GearKitIssue: Identifiable, Hashable, Sendable {
    let id: String
    let severity: GearKitIssueSeverity
    let title: String
    let detail: String
}

struct GearKitCapacityEstimate: Identifiable, Hashable, Sendable {
    let id: UUID
    let cameraName: String
    let megapixels: Double
    let totalCardCapacityGB: Int
    let losslessCompressedRAWShots: Int
    let uncompressedRAWShots: Int
    let fineJPEGShots: Int
    let heifShots: Int
}

struct GearKitAnalysisReport: Hashable, Sendable {
    let issues: [GearKitIssue]
    let capacityEstimates: [GearKitCapacityEstimate]

    var criticalCount: Int {
        issues.filter { $0.severity == .critical }.count
    }

    var warningCount: Int {
        issues.filter { $0.severity == .warning }.count
    }

    var highestSeverity: GearKitIssueSeverity? {
        issues.map(\.severity).max()
    }

    var isReadyWithoutAlerts: Bool {
        issues.isEmpty
    }
}

struct GearKitLightContext: Hashable, Sendable {
    let overlapsTwilightOrNight: Bool
    let overlapsGoldenHour: Bool
    let minElevationDegrees: Double?
    let summaryLabel: String?

    init(
        overlapsTwilightOrNight: Bool,
        overlapsGoldenHour: Bool = false,
        minElevationDegrees: Double? = nil,
        summaryLabel: String? = nil
    ) {
        self.overlapsTwilightOrNight = overlapsTwilightOrNight
        self.overlapsGoldenHour = overlapsGoldenHour
        self.minElevationDegrees = minElevationDegrees
        self.summaryLabel = summaryLabel
    }
}

enum GearMediaSlotFormat: String, CaseIterable, Hashable, Sendable {
    case cfexpressA = "CFexpress Type A"
    case cfexpressB = "CFexpress Type B"
    case sd = "SD / UHS"
    case microSD = "microSD"
}

enum GearKitAnalyzer {
    static func analyze(
        list: GearPackingList,
        inventory: [GearItem] = [],
        lightContext: GearKitLightContext? = nil,
        now: Date = Date()
    ) -> GearKitAnalysisReport {
        var issues: [GearKitIssue] = []

        let bodies = list.entries.filter { $0.category == .cameraBody }
        let lenses = list.entries.filter { $0.category == .lens }
        let cards = list.entries.filter { $0.category == .memoryCards }
        let powerEntries = list.entries.filter { $0.category == .power }
        let readers = list.entries.filter {
            $0.category == .storage
                && !$0.specs.cardType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        analyzeBatteries(bodies: bodies, powerEntries: powerEntries, issues: &issues)
        analyzeBatteryChargeReadiness(list: list, inventory: inventory, now: now, issues: &issues)
        analyzeLensMounts(bodies: bodies, lenses: lenses, issues: &issues)
        analyzeFilters(lenses: lenses, accessories: list.entries.filter { $0.category == .accessories }, issues: &issues)
        analyzeMediaAndReaders(bodies: bodies, cards: cards, readers: readers, issues: &issues)
        analyzeBurstSpeed(bodies: bodies, cards: cards, issues: &issues)
        analyzeSupportLoadCapacity(list: list, issues: &issues)
        analyzeMaintenanceAndShutterHealth(list: list, inventory: inventory, now: now, issues: &issues)
        analyzeAirlinePower(list: list, issues: &issues)
        analyzeCarryOnWeight(list: list, issues: &issues)
        if let lightContext {
            analyzeLightContext(lightContext, list: list, issues: &issues)
        }

        let sortedIssues = issues.sorted { lhs, rhs in
            if lhs.severity != rhs.severity {
                return lhs.severity > rhs.severity
            }
            return lhs.title < rhs.title
        }

        var estimates: [GearKitCapacityEstimate] = []
        let totalCardGB = list.totalCardCapacityGB
        if totalCardGB > 0 {
            let usableMB = Double(totalCardGB) * 930.0
            for body in bodies {
                guard let mp = body.specs.megapixels, mp > 0 else { continue }
                estimates.append(GearKitCapacityEstimate(
                    id: body.id,
                    cameraName: body.name,
                    megapixels: mp,
                    totalCardCapacityGB: totalCardGB,
                    losslessCompressedRAWShots: max(0, Int((usableMB / (mp * 1.05)).rounded(.down))),
                    uncompressedRAWShots: max(0, Int((usableMB / (mp * 2.05)).rounded(.down))),
                    fineJPEGShots: max(0, Int((usableMB / (mp * 0.35)).rounded(.down))),
                    heifShots: max(0, Int((usableMB / (mp * 0.22)).rounded(.down)))
                ))
            }
        }

        return GearKitAnalysisReport(issues: sortedIssues, capacityEstimates: estimates)
    }

    private static func analyzeLightContext(_ context: GearKitLightContext,
                                            list: GearPackingList,
                                            issues: inout [GearKitIssue]) {
        guard context.overlapsTwilightOrNight else { return }
        let lensesWithAperture = list.entries.filter { $0.category == .lens && $0.specs.maxApertureWide != nil }
        if !lensesWithAperture.isEmpty
            && !lensesWithAperture.contains(where: { ($0.specs.maxApertureWide ?? 99) <= 2.8 }) {
            issues.append(GearKitIssue(
                id: "light-fast-glass",
                severity: .info,
                title: "Twilight / night light: consider fast glass (≤ f/2.8)",
                detail: "Scheduled light drops into twilight/night and none of your packed lenses list f/2.8 or faster. High-ISO shots can be denoised afterward in RawForge."
            ))
        }
        if !list.entries.contains(where: { $0.category == .support }) {
            issues.append(GearKitIssue(
                id: "light-support",
                severity: .info,
                title: "Twilight / night light: consider a monopod or tripod",
                detail: "Slower panning speeds and dusk/night exposures benefit from support hardware."
            ))
        }
        if !list.entries.contains(where: { $0.category == .power }) {
            issues.append(GearKitIssue(
                id: "light-power",
                severity: .info,
                title: "Twilight / night light: verify spare battery / power bank",
                detail: "Cooler evening sessions and heavy EVF/LCD review draw down camera batteries faster."
            ))
        }
    }

    // MARK: - Rule Checks

    private static func analyzeBatteries(bodies: [GearChecklistEntry],
                                         powerEntries: [GearChecklistEntry],
                                         issues: inout [GearKitIssue]) {
        let cameraBatteries = powerEntries.filter { entry in
            if entry.specs.powerKind == .cameraBattery { return true }
            if entry.specs.powerKind == nil {
                return !entry.specs.batteryType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return false
        }

        for body in bodies {
            let requiredModel = body.specs.batteryModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !requiredModel.isEmpty else { continue }
            let lowerModel = requiredModel.lowercased()
            if lowerModel.contains("built-in") || lowerModel.contains("builtin") { continue }

            let hasMatchingBattery = cameraBatteries.contains { battery in
                batteriesMatch(requiredModel: requiredModel, packedBattery: battery)
            }

            if !hasMatchingBattery {
                if cameraBatteries.isEmpty {
                    issues.append(GearKitIssue(
                        id: "battery-none-\(body.id.uuidString)",
                        severity: .warning,
                        title: "No \(requiredModel) battery packed",
                        detail: "\(body.name) uses \(requiredModel), but no camera battery is in this checklist."
                    ))
                } else {
                    let packedNames = cameraBatteries
                        .map { $0.specs.batteryType.isEmpty ? $0.name : $0.specs.batteryType }
                        .joined(separator: ", ")
                    issues.append(GearKitIssue(
                        id: "battery-mismatch-\(body.id.uuidString)",
                        severity: .critical,
                        title: "Battery mismatch for \(body.name)",
                        detail: "\(body.name) requires \(requiredModel), which does not fit packed batteries (\(packedNames))."
                    ))
                }
            }
        }
    }

    private static func analyzeBatteryChargeReadiness(
        list: GearPackingList,
        inventory: [GearItem],
        now: Date,
        issues: inout [GearKitIssue]
    ) {
        let trackableInventory = inventory.filter(\.isTrackablePowerItem)
        guard !trackableInventory.isEmpty else { return }

        let powerEntries = list.entries.filter { $0.category == .power }
        for entry in powerEntries {
            let matchedItem: GearItem?
            if let gearItemID = entry.gearItemID {
                matchedItem = trackableInventory.first { $0.id == gearItemID }
            } else {
                let targetName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                matchedItem = trackableInventory.first {
                    $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        .localizedCaseInsensitiveCompare(targetName) == .orderedSame
                }
            }
            guard let item = matchedItem else { continue }

            let units = item.resolvedBatteryUnits
            guard !units.isEmpty else { continue }

            let packedNeeded = min(max(1, entry.quantity), units.count)
            let packedUnits = Array(units.sorted { $0.chargePercent > $1.chargePercent }.prefix(packedNeeded))
            let readyCount = packedUnits.filter {
                $0.chargePercent >= PowerChargeCalculator.lowChargeWarningThreshold
            }.count

            if readyCount < packedNeeded {
                let unitCap = item.unitCapacityMAh
                let remMAh = unitCap.map { cap in
                    packedUnits.reduce(0) {
                        $0 + (PowerChargeCalculator.remainingMAh(capacityMAh: cap, percent: $1.chargePercent) ?? 0)
                    }
                }
                let ratedMAh = unitCap.map { $0 * packedNeeded }

                let detail: String
                if packedNeeded == 1, let single = packedUnits.first {
                    if let rem = remMAh, let rated = ratedMAh, rated > 0 {
                        detail = "Currently at \(single.chargePercent)% (\(PowerChargeCalculator.formattedInteger(rem)) / \(PowerChargeCalculator.formattedMAh(rated)) remaining). Top up before shoot."
                    } else {
                        detail = "Currently at \(single.chargePercent)% (below 80% ready threshold)."
                    }
                } else {
                    if let rem = remMAh, let rated = ratedMAh, rated > 0 {
                        detail = "Only \(readyCount) of \(packedNeeded) packed units ≥80% · \(PowerChargeCalculator.formattedInteger(rem)) / \(PowerChargeCalculator.formattedMAh(rated)) remaining."
                    } else {
                        detail = "Only \(readyCount) of \(packedNeeded) packed units are at ≥80%."
                    }
                }

                issues.append(GearKitIssue(
                    id: "power-low-\(entry.id.uuidString)",
                    severity: .warning,
                    title: "\(entry.name): low charge",
                    detail: detail
                ))
            }

            let staleUnits = packedUnits.filter {
                PowerChargeCalculator.isStaleCharge(
                    lastChargedAt: $0.lastChargedAt,
                    chargePercent: $0.chargePercent,
                    now: now
                )
            }
            if !staleUnits.isEmpty {
                let noun = staleUnits.count == 1 ? "unit was" : "\(staleUnits.count) units were"
                issues.append(GearKitIssue(
                    id: "power-stale-\(entry.id.uuidString)",
                    severity: .info,
                    title: "\(entry.name): check self-discharge",
                    detail: "\(noun) last charged over \(PowerChargeCalculator.defaultStaleChargeDays) days ago — verify charge before packing."
                ))
            }
        }
    }

    private static func batteriesMatch(requiredModel: String, packedBattery: GearChecklistEntry) -> Bool {
        let req = requiredModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let packedType = packedBattery.specs.batteryType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let packedName = packedBattery.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Osmo Action Extreme Battery (1770mAh) & Extreme Battery Plus (1950mAh) are interchangeable.
        if req.contains("osmo action extreme battery")
            && (packedType.contains("osmo action extreme battery") || packedName.contains("osmo action extreme battery")) {
            return true
        }

        if !packedType.isEmpty {
            if packedType == req || packedType.contains(req) || req.contains(packedType) {
                return true
            }
        }
        return packedName.contains(req)
    }

    private static func analyzeLensMounts(bodies: [GearChecklistEntry],
                                          lenses: [GearChecklistEntry],
                                          issues: inout [GearKitIssue]) {
        let interchangeableBodies = bodies.filter { body in
            let mount = body.specs.mountSystem.trimmingCharacters(in: .whitespacesAndNewlines)
            return !mount.isEmpty && !mount.localizedCaseInsensitiveContains("fixed")
        }
        guard !interchangeableBodies.isEmpty else { return }

        let bodyMountTokens = Set(interchangeableBodies.map { normalizeMount($0.specs.mountSystem) })
        let bodySensors = interchangeableBodies.map { $0.specs.sensorFormat.lowercased() }.filter { !$0.isEmpty }
        let allBodiesFullFrame = !bodySensors.isEmpty
            && bodySensors.allSatisfy { $0.contains("full-frame") || $0.contains("full frame") }
            && !bodySensors.contains { $0.contains("aps-c") || $0.contains("super35") }

        for lens in lenses {
            let lensMount = lens.specs.mountSystem.trimmingCharacters(in: .whitespacesAndNewlines)
            if !lensMount.isEmpty {
                let normalizedLensMount = normalizeMount(lensMount)
                if !bodyMountTokens.contains(normalizedLensMount) {
                    let bodyMounts = Array(Set(interchangeableBodies.map(\.specs.mountSystem))).sorted().joined(separator: ", ")
                    issues.append(GearKitIssue(
                        id: "mount-mismatch-\(lens.id.uuidString)",
                        severity: .critical,
                        title: "Mount mismatch: \(lens.name)",
                        detail: "\(lens.name) is \(lensMount), while packed interchangeable bodies are \(bodyMounts)."
                    ))
                    continue
                }
            }

            let lensSensor = lens.specs.sensorFormat.lowercased()
            if allBodiesFullFrame && (lensSensor.contains("aps-c") || lensSensor.contains("super 35") || lensSensor.contains("super35")) {
                issues.append(GearKitIssue(
                    id: "apsc-crop-\(lens.id.uuidString)",
                    severity: .info,
                    title: "APS-C lens on Full-Frame body",
                    detail: "\(lens.name) is APS-C format — full-frame bodies will crop resolution when mounted."
                ))
            }
        }
    }

    private static func analyzeMediaAndReaders(bodies: [GearChecklistEntry],
                                               cards: [GearChecklistEntry],
                                               readers: [GearChecklistEntry],
                                               issues: inout [GearKitIssue]) {
        var allBodySlots = Set<GearMediaSlotFormat>()
        var bodiesWithSlots: [(body: GearChecklistEntry, slots: Set<GearMediaSlotFormat>)] = []

        for body in bodies {
            let slots = slotFormats(in: body.specs.cardSlots)
            if !slots.isEmpty {
                bodiesWithSlots.append((body, slots))
                allBodySlots.formUnion(slots)
            }
        }

        if !bodiesWithSlots.isEmpty {
            for card in cards {
                let cardFormats = slotFormats(in: card.specs.cardType)
                guard !cardFormats.isEmpty else { continue }
                if cardFormats.isDisjoint(with: allBodySlots) {
                    issues.append(GearKitIssue(
                        id: "card-incompatible-\(card.id.uuidString)",
                        severity: .critical,
                        title: "Card doesn't fit packed bodies",
                        detail: "\(card.name) (\(card.specs.cardType)) is incompatible with packed camera card slots."
                    ))
                }
            }

            for item in bodiesWithSlots {
                let hasCompatibleCard = cards.contains { card in
                    let cardFormats = slotFormats(in: card.specs.cardType)
                    return cardFormats.isEmpty || !cardFormats.isDisjoint(with: item.slots)
                }
                if !hasCompatibleCard {
                    let expected = item.slots.map(\.rawValue).sorted().joined(separator: " / ")
                    issues.append(GearKitIssue(
                        id: "body-no-card-\(item.body.id.uuidString)",
                        severity: .warning,
                        title: "No compatible card for \(item.body.name)",
                        detail: "\(item.body.name) takes \(expected), but none of those cards are in this checklist."
                    ))
                }
            }
        }

        if !readers.isEmpty && !cards.isEmpty {
            let allReaderFormats = readers.reduce(into: Set<GearMediaSlotFormat>()) { result, reader in
                result.formUnion(slotFormats(in: reader.specs.cardType))
            }
            if !allReaderFormats.isEmpty {
                for card in cards {
                    let cardFormats = slotFormats(in: card.specs.cardType)
                    guard !cardFormats.isEmpty else { continue }
                    if cardFormats.isDisjoint(with: allReaderFormats) {
                        issues.append(GearKitIssue(
                            id: "reader-mismatch-\(card.id.uuidString)",
                            severity: .warning,
                            title: "No reader for \(card.name)",
                            detail: "Packed card reader(s) do not support \(card.specs.cardType) cards."
                        ))
                    }
                }
            }
        }
    }

    private static func analyzeBurstSpeed(bodies: [GearChecklistEntry],
                                          cards: [GearChecklistEntry],
                                          issues: inout [GearKitIssue]) {
        guard !cards.isEmpty else { return }
        for body in bodies {
            guard let fps = body.specs.burstRateFPS, fps >= 20 else { continue }
            let bodySlots = slotFormats(in: body.specs.cardSlots)
            let compatibleCards = cards.filter { card in
                let formats = slotFormats(in: card.specs.cardType)
                return bodySlots.isEmpty || formats.isEmpty || !formats.isDisjoint(with: bodySlots)
            }
            guard !compatibleCards.isEmpty else { continue }

            let allSlow = compatibleCards.allSatisfy { isSlowForHighBurst($0) }
            if allSlow {
                issues.append(GearKitIssue(
                    id: "burst-bottleneck-\(body.id.uuidString)",
                    severity: .warning,
                    title: "Card speed bottleneck for \(body.name)",
                    detail: "\(body.name) shoots \(GearSpecs.formatDecimal(fps, maxFractionDigits: 0)) fps, but only UHS-I / <100 MB/s write cards are packed."
                ))
            }
        }
    }

    private static func analyzeAirlinePower(list: GearPackingList, issues: inout [GearKitIssue]) {
        var totalLithiumWh: Double = 0
        for entry in list.entries where entry.category == .power || entry.category == .chargers || entry.category == .tablets {
            guard let wh = entry.specs.energyCapacityWh, wh > 0 else { continue }
            let qty = Double(max(1, entry.quantity))
            totalLithiumWh += wh * qty

            if wh > 160 {
                issues.append(GearKitIssue(
                    id: "airline-over-160-\(entry.id.uuidString)",
                    severity: .critical,
                    title: "Over 160 Wh airline limit: \(entry.name)",
                    detail: "\(GearSpecs.formatDecimal(wh, maxFractionDigits: 1)) Wh exceeds FAA/IATA 160 Wh passenger cabin limit."
                ))
            } else if wh > 100 {
                issues.append(GearKitIssue(
                    id: "airline-over-100-\(entry.id.uuidString)",
                    severity: .warning,
                    title: "Over 100 Wh airline approval needed",
                    detail: "\(entry.name) is \(GearSpecs.formatDecimal(wh, maxFractionDigits: 1)) Wh (>100 Wh requires airline approval; carry-on only)."
                ))
            }
        }

        if totalLithiumWh > 300 {
            issues.append(GearKitIssue(
                id: "airline-total-wh",
                severity: .info,
                title: "High combined battery energy (\(GearSpecs.formatDecimal(totalLithiumWh, maxFractionDigits: 1)) Wh)",
                detail: "Keep all lithium batteries and power banks in carry-on luggage; spare packs must be individually protected."
            ))
        }
    }

    private static func analyzeCarryOnWeight(list: GearPackingList, issues: inout [GearKitIssue]) {
        guard let maxGrams = list.maxBagWeightGrams, maxGrams > 0 else { return }
        let total = list.totalWeightGrams
        guard total > maxGrams else { return }
        let over = total - maxGrams
        issues.append(GearKitIssue(
            id: "weight-limit-exceeded",
            severity: .warning,
            title: "Over bag weight limit by \(GearPackingList.formattedWeight(over))",
            detail: "Estimated kit weight is \(GearPackingList.formattedWeight(total)) vs \(GearPackingList.formattedWeight(maxGrams)) limit."
        ))
    }

    private static func analyzeFilters(
        lenses: [GearChecklistEntry],
        accessories: [GearChecklistEntry],
        issues: inout [GearKitIssue]
    ) {
        let lensThreads = Set(lenses.compactMap { entry -> Int? in
            guard let mm = entry.specs.filterThreadMM, mm > 0 else { return nil }
            return Int(mm.rounded())
        })
        guard !lensThreads.isEmpty else { return }

        let adapterEntries = accessories.filter { entry in
            entry.name.localizedCaseInsensitiveContains("step-up")
                || entry.name.localizedCaseInsensitiveContains("step up")
                || entry.name.localizedCaseInsensitiveContains("adapter ring")
                || entry.specs.interfaceType.localizedCaseInsensitiveContains("step-up")
                || entry.specs.interfaceType.localizedCaseInsensitiveContains("->")
        }

        let hasUniversalStepUpUpTo82 = adapterEntries.contains { entry in
            let combined = "\(entry.name) \(entry.specs.interfaceType) \(entry.notes)".lowercased()
            return combined.contains("step-up") || combined.contains("step up")
        }

        let adapterSourceThreads = Set(adapterEntries.compactMap { entry -> Int? in
            guard let mm = entry.specs.filterThreadMM, mm > 0 else { return nil }
            return Int(mm.rounded())
        })

        let filters = accessories.filter { entry in
            guard let mm = entry.specs.filterThreadMM, mm > 0 else { return false }
            let isPureAdapter = entry.name.localizedCaseInsensitiveContains("adapter ring")
                || entry.name.localizedCaseInsensitiveContains("base ring")
            return !isPureAdapter
        }

        for filter in filters {
            guard let rawFilterMM = filter.specs.filterThreadMM else { continue }
            let filterMM = Int(rawFilterMM.rounded())
            if lensThreads.contains(filterMM) { continue }

            let smallerLenses = lensThreads.filter { $0 < filterMM }
            let bridgedByStepUp = !smallerLenses.isEmpty && (
                hasUniversalStepUpUpTo82
                    || smallerLenses.contains(where: { adapterSourceThreads.contains($0) })
            )
            if bridgedByStepUp { continue }

            let threadList = lensThreads.sorted().map { "\($0)mm" }.joined(separator: ", ")
            issues.append(GearKitIssue(
                id: "filter-fit-\(filter.id.uuidString)",
                severity: .warning,
                title: "Filter size mismatch: \(filter.name) (\(filterMM)mm)",
                detail: "Packed lenses use \(threadList) filter threads with no matching lens or step-up adapter ring."
            ))
        }
    }

    private static func analyzeSupportLoadCapacity(
        list: GearPackingList,
        issues: inout [GearKitIssue]
    ) {
        let supports = list.entries.filter {
            $0.category == .support && ($0.specs.maxLoadKg ?? 0) > 0
        }
        guard !supports.isEmpty else { return }

        let maxBodyGrams = list.entries
            .filter { $0.category == .cameraBody }
            .compactMap(\.weightGrams)
            .max() ?? 0
        let maxLensGrams = list.entries
            .filter { $0.category == .lens }
            .compactMap(\.weightGrams)
            .max() ?? 0
        let rigKg = Double(maxBodyGrams + maxLensGrams) / 1000.0
        guard rigKg > 0 else { return }

        for support in supports {
            guard let maxLoadKg = support.specs.maxLoadKg, maxLoadKg > 0 else { continue }
            if rigKg > maxLoadKg {
                issues.append(GearKitIssue(
                    id: "support-overload-\(support.id.uuidString)",
                    severity: .warning,
                    title: "Support load exceeded: \(support.name)",
                    detail: "Heaviest body + lens rig is \(String(format: "%.2f", rigKg)) kg vs \(GearSpecs.formatDecimal(maxLoadKg, maxFractionDigits: 1)) kg rated payload."
                ))
            } else if rigKg >= maxLoadKg * 0.75 {
                issues.append(GearKitIssue(
                    id: "support-near-limit-\(support.id.uuidString)",
                    severity: .info,
                    title: "Support near payload limit: \(support.name)",
                    detail: "Mounted rig (\(String(format: "%.2f", rigKg)) kg) uses \(Int(((rigKg / maxLoadKg) * 100).rounded()))% of \(GearSpecs.formatDecimal(maxLoadKg, maxFractionDigits: 1)) kg rated load."
                ))
            }
        }
    }

    private static func analyzeMaintenanceAndShutterHealth(
        list: GearPackingList,
        inventory: [GearItem],
        now: Date,
        issues: inout [GearKitIssue]
    ) {
        guard !inventory.isEmpty else { return }

        var matchedByID: [UUID: GearItem] = [:]
        for entry in list.entries {
            if let gearID = entry.gearItemID,
               let match = inventory.first(where: { $0.id == gearID }) {
                matchedByID[match.id] = match
                continue
            }
            let targetName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !targetName.isEmpty else { continue }
            if let match = inventory.first(where: {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    .localizedCaseInsensitiveCompare(targetName) == .orderedSame
            }) {
                matchedByID[match.id] = match
            }
        }

        let upcomingCutoff = Calendar.current.date(byAdding: .day, value: 14, to: now) ?? now.addingTimeInterval(14 * 86400)
        for item in matchedByID.values {
            // Check latest record per maintenance kind so newer services clear older due dates.
            let latestByKind = Dictionary(grouping: item.maintenanceLog, by: \.kind)
                .compactMapValues { records in
                    records.max(by: { $0.date < $1.date })
                }

            for (kind, record) in latestByKind {
                guard let dueDate = record.nextServiceDueDate else { continue }
                if dueDate < now {
                    let days = max(1, Calendar.current.dateComponents([.day], from: dueDate, to: now).day ?? 1)
                    issues.append(GearKitIssue(
                        id: "maintenance-overdue-\(item.id.uuidString)-\(kind.rawValue)",
                        severity: .warning,
                        title: "Maintenance overdue on \(item.name)",
                        detail: "\(kind.title) was due \(days) day\(days == 1 ? "" : "s") ago."
                    ))
                } else if dueDate <= upcomingCutoff {
                    let days = max(0, Calendar.current.dateComponents([.day], from: now, to: dueDate).day ?? 0)
                    issues.append(GearKitIssue(
                        id: "maintenance-soon-\(item.id.uuidString)-\(kind.rawValue)",
                        severity: .info,
                        title: "Upcoming maintenance for \(item.name)",
                        detail: "\(kind.title) due in \(days) day\(days == 1 ? "" : "s")."
                    ))
                }
            }

            if item.category == .cameraBody,
               let count = item.shutterCount,
               let rated = item.ratedShutterLife,
               rated > 0 {
                let ratio = Double(count) / Double(rated)
                if ratio >= 1.0 {
                    issues.append(GearKitIssue(
                        id: "shutter-past-rated-\(item.id.uuidString)",
                        severity: .warning,
                        title: "Shutter past rated life on \(item.name)",
                        detail: "\(count.formatted()) / \(rated.formatted()) actuations (\(Int((ratio * 100).rounded()))%). Consider packing a backup body."
                    ))
                } else if ratio >= 0.80 {
                    issues.append(GearKitIssue(
                        id: "shutter-high-\(item.id.uuidString)",
                        severity: .info,
                        title: "High shutter count on \(item.name) (\(Int((ratio * 100).rounded()))%)",
                        detail: "\(count.formatted()) of \(rated.formatted()) rated shutter actuations logged."
                    ))
                }
            }
        }
    }

    // MARK: - Normalization Helpers

    static func slotFormats(in rawText: String) -> Set<GearMediaSlotFormat> {
        let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return [] }
        var formats = Set<GearMediaSlotFormat>()

        if lower.contains("cfexpress type a") || lower.contains("cfexpress a") {
            formats.insert(.cfexpressA)
        }
        if lower.contains("cfexpress type b")
            || lower.contains("cfexpress b")
            || (lower.contains("cfexpress") && lower.contains("type b")) {
            formats.insert(.cfexpressB)
        }
        if lower.contains("microsd") || lower.contains("micro sd") {
            formats.insert(.microSD)
        }
        let strippedMicro = lower
            .replacingOccurrences(of: "microsdxc", with: "")
            .replacingOccurrences(of: "microsdhc", with: "")
            .replacingOccurrences(of: "microsd", with: "")
            .replacingOccurrences(of: "micro sd", with: "")
        if Self.matchesSDFormat(strippedMicro) {
            formats.insert(.sd)
        }
        return formats
    }

    private static let sdFormatRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b(sdxc|sdhc|sd)\b"#,
        options: [.caseInsensitive]
    )

    private static func matchesSDFormat(_ text: String) -> Bool {
        guard let regex = sdFormatRegex else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func normalizeMount(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "sony e" || lower == "e-mount" || lower == "sony e-mount" || lower == "fe" || lower == "sony fe" {
            return "sony-e"
        }
        if lower == "sony a" || lower == "a-mount" || lower == "sony a-mount" {
            return "sony-a"
        }
        return lower.replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func isSlowForHighBurst(_ card: GearChecklistEntry) -> Bool {
        let combined = "\(card.specs.cardType) \(card.specs.speedClass)".uppercased()
        let isUHSIIOrCF = combined.contains("UHS-II") || combined.contains("CFEXPRESS")
        if let write = card.specs.writeSpeedMBs, write > 0 {
            if write < 100 { return true }
            if !isUHSIIOrCF && combined.contains("UHS-I") { return true }
            return false
        }
        let stripped = combined.replacingOccurrences(of: "UHS-II", with: "")
        return stripped.contains("UHS-I") || combined.contains("V30")
    }
}
