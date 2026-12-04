import Foundation
import SwiftUI

enum GearCategory: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case cameraBody
    case lens
    case memoryCards
    case power
    case support
    case lighting
    case audio
    case weather
    case storage
    case accessories

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cameraBody: return "Camera Bodies"
        case .lens: return "Lenses"
        case .memoryCards: return "Memory Cards"
        case .power: return "Batteries & Power"
        case .support: return "Tripods & Support"
        case .lighting: return "Lighting"
        case .audio: return "Audio"
        case .weather: return "Weather & Protection"
        case .storage: return "Drives & Readers"
        case .accessories: return "Accessories & Tools"
        }
    }

    var symbol: String {
        switch self {
        case .cameraBody: return "camera.fill"
        case .lens: return "camera.aperture"
        case .memoryCards: return "memorychip"
        case .power: return "battery.100"
        case .support: return "scope"
        case .lighting: return "sun.max.fill"
        case .audio: return "mic.fill"
        case .weather: return "cloud.rain.fill"
        case .storage: return "externaldrive.fill"
        case .accessories: return "wrench.and.screwdriver.fill"
        }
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

    init(id: UUID = UUID(),
         name: String,
         category: GearCategory,
         defaultQuantity: Int = 1,
         weightGrams: Int? = nil,
         notes: String = "",
         isEssential: Bool = false) {
        self.id = id
        self.name = name
        self.category = category
        self.defaultQuantity = max(1, defaultQuantity)
        self.weightGrams = weightGrams.flatMap { $0 > 0 ? $0 : nil }
        self.notes = notes
        self.isEssential = isEssential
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

    init(id: UUID = UUID(),
         gearItemID: UUID? = nil,
         name: String,
         category: GearCategory,
         quantity: Int = 1,
         weightGrams: Int? = nil,
         notes: String = "",
         isEssential: Bool = false,
         isPacked: Bool = false) {
        self.id = id
        self.gearItemID = gearItemID
        self.name = name
        self.category = category
        self.quantity = max(1, quantity)
        self.weightGrams = weightGrams.flatMap { $0 > 0 ? $0 : nil }
        self.notes = notes
        self.isEssential = isEssential
        self.isPacked = isPacked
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
                GearChecklistEntry(name: "70-200mm f/2.8 Telephoto", category: .lens, quantity: 1, weightGrams: 1045, notes: "Pit lane & medium corners", isEssential: true),
                GearChecklistEntry(name: "100-400mm / 400mm Super-Tele", category: .lens, quantity: 1, weightGrams: 1395, notes: "Trackside panning & chicanes", isEssential: true),
                GearChecklistEntry(name: "24-70mm Wide/Standard Zoom", category: .lens, quantity: 1, weightGrams: 695, notes: "Grid walk & podium", isEssential: false),
                GearChecklistEntry(name: "Formatted High-Speed Cards", category: .memoryCards, quantity: 4, weightGrams: 15, notes: "CFexpress / UHS-II SD formatted in body", isEssential: true),
                GearChecklistEntry(name: "Camera Batteries (Charged)", category: .power, quantity: 4, weightGrams: 80, notes: "100% charged night before", isEssential: true),
                GearChecklistEntry(name: "USB-C Dual Battery Charger", category: .power, quantity: 1, weightGrams: 140, notes: "With 65W GaN brick", isEssential: false),
                GearChecklistEntry(name: "Carbon Monopod + Tilt Head", category: .support, quantity: 1, weightGrams: 680, isEssential: false),
                GearChecklistEntry(name: "Rain Covers (Body + Telephoto)", category: .weather, quantity: 2, weightGrams: 90, isEssential: true),
                GearChecklistEntry(name: "Portable NVMe SSD + USB-C Reader", category: .storage, quantity: 1, weightGrams: 120, notes: "For iPad/iPhone field backup", isEssential: true),
                GearChecklistEntry(name: "Earplugs & Microfiber Cloths", category: .accessories, quantity: 2, weightGrams: 30, notes: "Plus blower & Allen keys", isEssential: false),
            ],
            isBuiltIn: true
        ),
        GearKitTemplate(
            id: nightLowLightID,
            name: "Night & Low-Light Shoot",
            summary: "Fast primes, tripod support, headlamp, and spare power for night sessions or indoor pits.",
            entries: [
                GearChecklistEntry(name: "Full-Frame Camera Body", category: .cameraBody, quantity: 1, weightGrams: 720, isEssential: true),
                GearChecklistEntry(name: "35mm f/1.4 Prime", category: .lens, quantity: 1, weightGrams: 525, isEssential: true),
                GearChecklistEntry(name: "85mm f/1.4 Prime", category: .lens, quantity: 1, weightGrams: 640, isEssential: false),
                GearChecklistEntry(name: "24-70mm f/2.8 Zoom", category: .lens, quantity: 1, weightGrams: 695, isEssential: false),
                GearChecklistEntry(name: "High-Speed Memory Cards", category: .memoryCards, quantity: 3, weightGrams: 15, isEssential: true),
                GearChecklistEntry(name: "Charged Batteries", category: .power, quantity: 3, weightGrams: 80, isEssential: true),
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
                GearChecklistEntry(name: "Batteries + USB-C Power Bank", category: .power, quantity: 2, weightGrams: 260, isEssential: true),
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
        lines.append("Packed: \(packedCount)/\(totalCount)" + (totalWeightGrams > 0 ? " · Est. weight: \(Self.formattedWeight(totalWeightGrams))" : ""))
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
                let note = entry.notes.isEmpty ? "" : " — \(entry.notes)"
                lines.append("\(mark) \(entry.name)\(qty)\(essential)\(note)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

struct GearPlannerSnapshot: Codable {
    var version: Int = 1
    var inventory: [GearItem] = []
    var customTemplates: [GearKitTemplate] = []
    var lists: [GearPackingList] = []
}

struct GearImportSummary: Equatable {
    let addedInventory: Int
    let addedTemplates: Int
    let addedLists: Int
}

@MainActor
final class GearPlannerStore: ObservableObject {
    static let shared = GearPlannerStore()

    @Published private(set) var inventory: [GearItem] = []
    @Published private(set) var customTemplates: [GearKitTemplate] = []
    @Published private(set) var lists: [GearPackingList] = []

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

    // MARK: - Gear Locker Inventory

    func upsertInventoryItem(_ item: GearItem) {
        let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var normalized = item
        normalized.name = trimmed
        normalized.notes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = inventory.firstIndex(where: { $0.id == normalized.id }) {
            inventory[index] = normalized
        } else {
            inventory.append(normalized)
        }
        sortInventory()
        persist()
    }

    func deleteInventoryItem(id: UUID) {
        inventory.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Packing Lists

    @discardableResult
    func createList(title: String,
                    shootDate: Date? = nil,
                    location: String = "",
                    linkedMotorsportEventID: UUID? = nil,
                    fromTemplate template: GearKitTemplate? = nil,
                    includeAllInventory: Bool = false,
                    essentialsOnly: Bool = false) -> GearPackingList {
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
                    isPacked: false
                )
            }
        } else if includeAllInventory {
            let source = essentialsOnly ? inventory.filter(\.isEssential) : inventory
            entries = source.map { GearChecklistEntry(from: $0) }
        }

        let now = Date()
        let list = GearPackingList(
            title: resolvedTitle,
            shootDate: shootDate,
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            linkedMotorsportEventID: linkedMotorsportEventID,
            entries: entries,
            createdAt: now,
            updatedAt: now
        )
        lists.insert(list, at: 0)
        persist()
        return list
    }

    func updateListMeta(id: UUID,
                        title: String,
                        shootDate: Date?,
                        location: String,
                        linkedMotorsportEventID: UUID?,
                        notes: String) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        lists[index].title = trimmedTitle.isEmpty ? lists[index].title : trimmedTitle
        lists[index].shootDate = shootDate
        lists[index].location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        lists[index].linkedMotorsportEventID = linkedMotorsportEventID
        lists[index].notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        lists[index].updatedAt = Date()
        persist()
    }

    func deleteList(id: UUID) {
        lists.removeAll { $0.id == id }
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
                isPacked: false
            )
        }
        let copy = GearPackingList(
            title: title,
            shootDate: nil,
            location: existing.location,
            linkedMotorsportEventID: nil,
            notes: existing.notes,
            entries: copiedEntries,
            createdAt: now,
            updatedAt: now
        )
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
        persist()
    }

    func togglePacked(entryID: UUID, in listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }),
              let entryIndex = lists[listIndex].entries.firstIndex(where: { $0.id == entryID }) else { return }
        lists[listIndex].entries[entryIndex].isPacked.toggle()
        lists[listIndex].updatedAt = Date()
        persist()
    }

    func updateEntry(_ entry: GearChecklistEntry, in listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }),
              let entryIndex = lists[listIndex].entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var normalized = entry
        normalized.quantity = max(1, entry.quantity)
        normalized.name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.name.isEmpty else { return }
        lists[listIndex].entries[entryIndex] = normalized
        lists[listIndex].updatedAt = Date()
        persist()
    }

    func addEntry(_ entry: GearChecklistEntry, to listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }) else { return }
        let trimmed = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var normalized = entry
        normalized.name = trimmed
        normalized.quantity = max(1, entry.quantity)
        lists[listIndex].entries.append(normalized)
        lists[listIndex].updatedAt = Date()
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
            persist()
        }
    }

    func deleteEntry(_ entryID: UUID, from listID: UUID) {
        guard let listIndex = lists.firstIndex(where: { $0.id == listID }) else { return }
        lists[listIndex].entries.removeAll { $0.id == entryID }
        lists[listIndex].updatedAt = Date()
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
                isPacked: false
            )
        }
        let template = GearKitTemplate(
            name: resolvedName,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "\(templateEntries.count) items"
                : summary.trimmingCharacters(in: .whitespacesAndNewlines),
            entries: templateEntries,
            isBuiltIn: false
        )
        customTemplates.append(template)
        persist()
        return template
    }

    func deleteCustomTemplate(id: UUID) {
        customTemplates.removeAll { $0.id == id && !$0.isBuiltIn }
        persist()
    }

    func list(linkedToMotorsportEventID eventID: UUID) -> GearPackingList? {
        lists.first { $0.linkedMotorsportEventID == eventID }
    }

    // MARK: - Portable Export / Import

    func exportJSONFile() throws -> URL {
        let snapshot = GearPlannerSnapshot(
            version: 1,
            inventory: inventory,
            customTemplates: customTemplates,
            lists: lists
        )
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

        let existingInventoryIDs = Set(inventory.map(\.id))
        var addedInventory = 0
        for item in snapshot.inventory where !existingInventoryIDs.contains(item.id) {
            inventory.append(item)
            addedInventory += 1
        }
        sortInventory()

        let existingTemplateIDs = Set(allTemplates.map(\.id))
        var addedTemplates = 0
        for template in snapshot.customTemplates where !template.isBuiltIn && !existingTemplateIDs.contains(template.id) {
            customTemplates.append(template)
            addedTemplates += 1
        }

        let existingListIDs = Set(lists.map(\.id))
        var addedLists = 0
        for list in snapshot.lists where !existingListIDs.contains(list.id) {
            lists.append(list)
            addedLists += 1
        }
        lists.sort { $0.updatedAt > $1.updatedAt }

        persist()
        return GearImportSummary(
            addedInventory: addedInventory,
            addedTemplates: addedTemplates,
            addedLists: addedLists
        )
    }

    // MARK: - Persistence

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
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(GearPlannerSnapshot.self, from: data) {
            inventory = decoded.inventory
            customTemplates = decoded.customTemplates.filter { !$0.isBuiltIn }
            lists = decoded.lists
            return
        }
        // Fallback default date decoding if saved with default date strategy
        if let decoded = try? JSONDecoder().decode(GearPlannerSnapshot.self, from: data) {
            inventory = decoded.inventory
            customTemplates = decoded.customTemplates.filter { !$0.isBuiltIn }
            lists = decoded.lists
        }
    }

    private func persist() {
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let snapshot = GearPlannerSnapshot(
                version: 1,
                inventory: inventory,
                customTemplates: customTemplates,
                lists: lists
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            AppDiagnostics.recordError("gear_planner.persist_failed", error: error)
        }
    }
}
