import SwiftUI

private struct SelectedCatalogID: Identifiable {
    let id: UUID
}

private enum DatabaseSeriesFilter: Identifiable {
    case all

    // Camera sub-filters
    case fullFrame
    case apsc
    case cinemaVlog
    case actionCameras

    // Lens sub-filters
    case sonyLenses
    case tamronLenses
    case sigmaLenses
    case gMaster
    case gSeries
    case feStandard
    case zeiss
    case apscMount

    // Memory card sub-filters
    case sonyCards
    case lexarCards
    case sandiskCards
    case progradeCards
    case angelbirdCards
    case samsungCards
    case kingstonCards
    case cfexpressA
    case cfexpressB
    case sdUHSII
    case sdUHSI
    case microSD

    // Power sub-filters
    case powerBanks
    case cameraBatteries
    case chargers
    case ankerPower
    case ugreenPower
    case nitecorePower
    case shargePower
    case xiaomiPower
    case djiPower
    case sonyPower

    // Drive & Reader sub-filters
    case pgytechReaders
    case sonyReaders

    // Tablet sub-filters
    case ipadPro
    case ipadAir
    case ipadStandard
    case ipadMini

    // Accessories sub-filters
    case smallRigAccessories
    case cameraCages
    case actionCages
    case lensFilters
    case teleconverters

    // Support sub-filters
    case tripods
    case monopods
    case supportHeads

    // Audio sub-filters
    case wirelessMics
    case shotgunMics
    case sonyMIMics

    var id: String {
        switch self {
        case .all: return "all"
        case .fullFrame: return "fullFrame"
        case .apsc: return "apsc"
        case .cinemaVlog: return "cinemaVlog"
        case .actionCameras: return "actionCameras"
        case .sonyLenses: return "sonyLenses"
        case .tamronLenses: return "tamronLenses"
        case .sigmaLenses: return "sigmaLenses"
        case .gMaster: return "gMaster"
        case .gSeries: return "gSeries"
        case .feStandard: return "feStandard"
        case .zeiss: return "zeiss"
        case .apscMount: return "apscMount"
        case .sonyCards: return "sonyCards"
        case .lexarCards: return "lexarCards"
        case .sandiskCards: return "sandiskCards"
        case .progradeCards: return "progradeCards"
        case .angelbirdCards: return "angelbirdCards"
        case .samsungCards: return "samsungCards"
        case .kingstonCards: return "kingstonCards"
        case .cfexpressA: return "cfexpressA"
        case .cfexpressB: return "cfexpressB"
        case .sdUHSII: return "sdUHSII"
        case .sdUHSI: return "sdUHSI"
        case .microSD: return "microSD"
        case .powerBanks: return "powerBanks"
        case .cameraBatteries: return "cameraBatteries"
        case .chargers: return "chargers"
        case .ankerPower: return "ankerPower"
        case .ugreenPower: return "ugreenPower"
        case .nitecorePower: return "nitecorePower"
        case .shargePower: return "shargePower"
        case .xiaomiPower: return "xiaomiPower"
        case .djiPower: return "djiPower"
        case .sonyPower: return "sonyPower"
        case .pgytechReaders: return "pgytechReaders"
        case .sonyReaders: return "sonyReaders"
        case .ipadPro: return "ipadPro"
        case .ipadAir: return "ipadAir"
        case .ipadStandard: return "ipadStandard"
        case .ipadMini: return "ipadMini"
        case .smallRigAccessories: return "smallRigAccessories"
        case .cameraCages: return "cameraCages"
        case .actionCages: return "actionCages"
        case .lensFilters: return "lensFilters"
        case .teleconverters: return "teleconverters"
        case .tripods: return "tripods"
        case .monopods: return "monopods"
        case .supportHeads: return "supportHeads"
        case .wirelessMics: return "wirelessMics"
        case .shotgunMics: return "shotgunMics"
        case .sonyMIMics: return "sonyMIMics"
        }
    }

    var title: String {
        switch self {
        case .all: return "All"
        case .fullFrame: return "Full-Frame"
        case .apsc: return "APS-C"
        case .cinemaVlog: return "Cinema / Vlog"
        case .actionCameras: return "Action Cameras"
        case .sonyLenses: return "Sony"
        case .tamronLenses: return "Tamron"
        case .sigmaLenses: return "Sigma"
        case .gMaster: return "G Master"
        case .gSeries: return "G"
        case .feStandard: return "FE"
        case .zeiss: return "ZEISS"
        case .apscMount: return "APS-C"
        case .sonyCards: return "Sony"
        case .lexarCards: return "Lexar"
        case .sandiskCards: return "SanDisk"
        case .progradeCards: return "ProGrade"
        case .angelbirdCards: return "Angelbird"
        case .samsungCards: return "Samsung"
        case .kingstonCards: return "Kingston"
        case .cfexpressA: return "CFexpress A"
        case .cfexpressB: return "CFexpress B"
        case .sdUHSII: return "SD UHS-II"
        case .sdUHSI: return "SD UHS-I"
        case .microSD: return "microSD"
        case .powerBanks: return "Power Banks"
        case .cameraBatteries: return "Batteries"
        case .chargers: return "Chargers"
        case .ankerPower: return "Anker"
        case .ugreenPower: return "UGREEN"
        case .nitecorePower: return "Nitecore"
        case .shargePower: return "Sharge"
        case .xiaomiPower: return "Xiaomi"
        case .djiPower: return "DJI"
        case .sonyPower: return "Sony"
        case .pgytechReaders: return "PGYTECH"
        case .sonyReaders: return "Sony"
        case .ipadPro: return "iPad Pro"
        case .ipadAir: return "iPad Air"
        case .ipadStandard: return "iPad"
        case .ipadMini: return "iPad mini"
        case .smallRigAccessories: return "SmallRig"
        case .cameraCages: return "Camera Cages"
        case .actionCages: return "Action Cages"
        case .lensFilters: return "Lens Filters"
        case .teleconverters: return "Teleconverters"
        case .tripods: return "Tripods"
        case .monopods: return "Monopods"
        case .supportHeads: return "Heads & Gimbals"
        case .wirelessMics: return "Wireless Kits"
        case .shotgunMics: return "Shotgun Mics"
        case .sonyMIMics: return "Sony MI Shoe"
        }
    }

    static func options(for category: GearCategory?) -> [DatabaseSeriesFilter] {
        switch category {
        case .cameraBody:
            return [.all, .fullFrame, .apsc, .cinemaVlog, .actionCameras]
        case .lens:
            return [.all, .sonyLenses, .tamronLenses, .sigmaLenses, .gMaster, .gSeries, .feStandard, .zeiss, .apscMount]
        case .memoryCards:
            return [
                .all,
                .sonyCards, .lexarCards, .sandiskCards, .progradeCards, .angelbirdCards, .samsungCards, .kingstonCards,
                .cfexpressA, .cfexpressB, .sdUHSII, .sdUHSI, .microSD
            ]
        case .power:
            return [
                .all, .powerBanks, .cameraBatteries, .chargers,
                .ankerPower, .ugreenPower, .nitecorePower, .shargePower, .xiaomiPower, .djiPower, .sonyPower
            ]
        case .storage:
            return [.all, .pgytechReaders, .sonyReaders]
        case .tablets:
            return [.all, .ipadPro, .ipadAir, .ipadStandard, .ipadMini]
        case .support:
            return [.all, .tripods, .monopods, .supportHeads]
        case .audio:
            return [.all, .wirelessMics, .shotgunMics, .sonyMIMics]
        case .accessories:
            return [.all, .smallRigAccessories, .cameraCages, .actionCages, .lensFilters, .teleconverters]
        default:
            return []
        }
    }

    func matches(_ entry: GearCatalogEntry) -> Bool {
        switch self {
        case .all:
            return true
        case .fullFrame:
            return entry.series == "Full-Frame"
        case .apsc:
            return entry.series == "APS-C"
        case .cinemaVlog:
            return entry.series == "Cinema / Vlog"
        case .actionCameras:
            return entry.series == "Action Camera"
        case .sonyLenses:
            return entry.brand == "Sony"
        case .tamronLenses:
            return entry.brand == "Tamron"
        case .sigmaLenses:
            return entry.brand == "Sigma"
        case .gMaster:
            return entry.series == "G Master"
        case .gSeries:
            return entry.series == "G" || entry.series == "APS-C G"
        case .feStandard:
            return entry.series == "FE"
        case .zeiss:
            return entry.series == "ZEISS" || entry.series == "APS-C ZEISS"
        case .apscMount:
            return entry.series.hasPrefix("APS-C")
                || entry.specs.sensorFormat.localizedCaseInsensitiveContains("APS-C")
        case .sonyCards:
            return entry.brand == "Sony"
        case .lexarCards:
            return entry.brand == "Lexar"
        case .sandiskCards:
            return entry.brand == "SanDisk"
        case .progradeCards:
            return entry.brand == "ProGrade Digital"
        case .angelbirdCards:
            return entry.brand == "Angelbird"
        case .samsungCards:
            return entry.brand == "Samsung"
        case .kingstonCards:
            return entry.brand == "Kingston"
        case .cfexpressA:
            return entry.series == "CFexpress A"
        case .cfexpressB:
            return entry.series == "CFexpress B"
        case .sdUHSII:
            return entry.series == "SD UHS-II"
        case .sdUHSI:
            return entry.series == "SD UHS-I"
        case .microSD:
            return entry.series == "microSD"
        case .powerBanks:
            return entry.specs.powerKind == .powerBank
        case .cameraBatteries:
            return entry.specs.powerKind == .cameraBattery
        case .chargers:
            return entry.specs.powerKind == .charger
        case .ankerPower:
            return entry.brand == "Anker"
        case .ugreenPower:
            return entry.brand == "UGREEN"
        case .nitecorePower:
            return entry.brand == "Nitecore"
        case .shargePower:
            return entry.brand == "Sharge"
        case .xiaomiPower:
            return entry.brand == "Xiaomi"
        case .djiPower:
            return entry.brand == "DJI"
        case .sonyPower:
            return entry.brand == "Sony"
        case .pgytechReaders:
            return entry.brand == "PGYTECH"
        case .sonyReaders:
            return entry.brand == "Sony"
        case .ipadPro:
            return entry.series == "iPad Pro"
        case .ipadAir:
            return entry.series == "iPad Air"
        case .ipadStandard:
            return entry.series == "iPad"
        case .ipadMini:
            return entry.series == "iPad mini"
        case .smallRigAccessories:
            return entry.brand == "SmallRig"
        case .cameraCages:
            return entry.series == "Camera Cage"
        case .actionCages:
            return entry.series == "Action Camera Cage"
        case .lensFilters:
            return entry.series == "Lens Filter" || entry.series == "Filter Adapter"
        case .teleconverters:
            return entry.series == "Teleconverter"
        case .tripods:
            return entry.series == "Tripod"
        case .monopods:
            return entry.series == "Monopod"
        case .supportHeads:
            return entry.series == "Support Head"
        case .wirelessMics:
            return entry.series == "Wireless Mic"
        case .shotgunMics:
            return entry.series == "Shotgun Mic"
        case .sonyMIMics:
            return entry.brand == "Sony" && entry.category == .audio
        }
    }
}

struct GearDatabaseSectionView: View {
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    @State private var searchText = ""
    @State private var selectedCategory: GearCategory? = nil
    @State private var seriesFilter: DatabaseSeriesFilter = .all
    @State private var specFilter = GearSearchFilter()
    @State private var showFilterSheet = false
    @State private var selectedDetail: SelectedCatalogID?
    @State private var showAddEntry = false
    @State private var addedBanner: String?

    private var availableCategories: [GearCategory] {
        let present = Set(gearPlanner.catalogEntries.map(\.category))
        return GearCategory.allCases.filter { present.contains($0) }
    }

    private var availableFilterOptions: GearFilterAvailableOptions {
        GearFilterAvailableOptions.from(catalogEntries: gearPlanner.catalogEntries)
    }

    private var seriesOptions: [DatabaseSeriesFilter] {
        DatabaseSeriesFilter.options(for: selectedCategory)
    }

    private var filteredEntries: [GearCatalogEntry] {
        gearPlanner.catalogEntries.filter { entry in
            if !seriesOptions.isEmpty && !seriesFilter.matches(entry) {
                return false
            }
            return specFilter.matches(
                catalogEntry: entry,
                selectedCategory: selectedCategory,
                query: searchText
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            searchBarRow
            categoryFilterRow

            if !seriesOptions.isEmpty {
                seriesFilterRow
            }

            GearActiveFilterChipsBar(filter: $specFilter)

            if !gearPlanner.deletedBuiltInCatalogIDs.isEmpty {
                Button {
                    gearPlanner.restoreAllBuiltInCatalogEntries()
                } label: {
                    Card(padding: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.uturn.backward.circle")
                                .foregroundStyle(Theme.accent)
                            Text("Restore \(gearPlanner.deletedBuiltInCatalogIDs.count) hidden built-in item(s)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                            Spacer()
                        }
                    }
                }
                .buttonStyle(.plain)
            }

            if let addedBanner {
                Pill(text: addedBanner, tone: Theme.success)
            }

            if filteredEntries.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No matching gear in database")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Try another search term, adjust filters, or tap + Add to create custom gear specs.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        if specFilter.isActive || selectedCategory != nil || !searchText.isEmpty {
                            Button("Clear Filters") {
                                searchText = ""
                                selectedCategory = nil
                                seriesFilter = .all
                                specFilter.reset()
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
            } else {
                Text("\(filteredEntries.count) item\(filteredEntries.count == 1 ? "" : "s") · Tap any item to inspect or edit specs")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)

                ForEach(GearCategory.allCases) { category in
                    let group = filteredEntries.filter { $0.category == category }
                    if !group.isEmpty {
                        categoryGroupSection(category: category, entries: group)
                    }
                }
            }
        }
        .sheet(item: $selectedDetail) { selection in
            GearCatalogEntryDetailSheet(entryID: selection.id)
        }
        .sheet(isPresented: $showAddEntry) {
            GearCatalogEntryEditorSheet(entry: nil)
        }
        .sheet(isPresented: $showFilterSheet) {
            GearFilterSheet(
                selectedCategory: $selectedCategory,
                filter: $specFilter,
                availableCategories: availableCategories,
                availableOptions: availableFilterOptions,
                showEssentialsToggle: false,
                matchingCount: { filteredEntries.count },
                onCategoryChanged: { seriesFilter = .all }
            )
        }
    }

    private var searchBarRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.textSecondary)
                TextField("Search Sony, SmallRig, Xiaomi, DJI, Anker, Sigma, Lexar…", text: $searchText)
                    .font(.system(size: 13, design: .rounded))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            GearFilterButton(activeCount: specFilter.activeFilterCount) {
                showFilterSheet = true
            }

            Button {
                showAddEntry = true
            } label: {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var categoryFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(title: "All (\(gearPlanner.catalogEntries.count))", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                    seriesFilter = .all
                }

                ForEach(availableCategories) { category in
                    let count = gearPlanner.catalogEntries.filter { $0.category == category }.count
                    filterPill(title: "\(category.shortTitle) (\(count))", isSelected: selectedCategory == category) {
                        selectedCategory = category
                        seriesFilter = .all
                    }
                }
            }
        }
    }

    private var seriesFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(seriesOptions) { option in
                    filterPill(title: option.title, isSelected: seriesFilter == option) {
                        seriesFilter = option
                    }
                }
            }
        }
    }

    private func filterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isSelected ? Theme.accentSoft : Theme.surface)
                )
                .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
        }
        .buttonStyle(.plain)
    }

    private func categoryGroupSection(category: GearCategory, entries: [GearCatalogEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: category.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accent)
                SectionLabel(text: category.title)
                Spacer()
                Text("\(entries.count)")
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }

            Card(padding: 8) {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        databaseRow(entry)
                        if index < entries.count - 1 {
                            Divider().background(Theme.divider)
                        }
                    }
                }
            }
        }
    }

    private func databaseRow(_ entry: GearCatalogEntry) -> some View {
        let isEdited = gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)
        let inLocker = gearPlanner.inventoryContains(catalogID: entry.id)
        let specSummary = entry.specs.inlineSummary(for: entry.category)

        return HStack(spacing: 10) {
            Button {
                selectedDetail = SelectedCatalogID(id: entry.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entry.name)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.leading)

                        if !entry.modelCode.isEmpty {
                            Text(entry.modelCode)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.surfaceRaised, in: Capsule())
                        }

                        if isEdited {
                            Text("Edited")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.accentSoft, in: Capsule())
                        }

                        if inLocker {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.success)
                        }
                    }

                    HStack(spacing: 6) {
                        if !specSummary.isEmpty {
                            Text(specSummary)
                                .lineLimit(1)
                        }
                        if let weight = entry.weightGrams {
                            Text("· \(GearPackingList.formattedWeight(weight))")
                        }
                    }
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                _ = gearPlanner.addCatalogEntryToInventory(entry)
                addedBanner = "Added \(entry.name) to Gear Locker"
            } label: {
                Label(inLocker ? "+1" : "Locker", systemImage: "plus")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.surfaceRaised))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
    }
}

// MARK: - Detail Sheet

struct GearCatalogEntryDetailSheet: View {
    let entryID: UUID

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    @State private var showEditor = false
    @State private var statusBanner: String?

    private var entry: GearCatalogEntry? {
        gearPlanner.catalogEntries.first { $0.id == entryID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let entry {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            headerCard(entry)

                            let rows = entry.specs.detailedRows(for: entry.category)
                            if !rows.isEmpty {
                                Card(padding: 14) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        SectionLabel(text: "Specifications")
                                        GearSpecRowsView(category: entry.category, specs: entry.specs)
                                    }
                                }
                            }

                            if !entry.notes.isEmpty {
                                Card(padding: 14) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        SectionLabel(text: "Notes")
                                        Text(entry.notes)
                                            .font(.system(size: 13, design: .rounded))
                                            .foregroundStyle(Theme.textPrimary)
                                    }
                                }
                            }

                            if let statusBanner {
                                Pill(text: statusBanner, tone: Theme.success)
                            }

                            actionsSection(entry)
                        }
                        .padding(16)
                        .padding(.bottom, 30)
                    }
                    .background { AppAppearanceBackground(appearance: .shared) }
                    .navigationTitle(entry.modelCode.isEmpty ? entry.name : entry.modelCode)
                    .navigationBarTitleDisplayMode(.inline)
                    .sheet(isPresented: $showEditor) {
                        GearCatalogEntryEditorSheet(entry: entry)
                    }
                } else {
                    ContentUnavailableView("Entry removed", systemImage: "tray")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if entry != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Edit") { showEditor = true }
                    }
                }
            }
        }
    }

    private func headerCard(_ entry: GearCatalogEntry) -> some View {
        let inLocker = gearPlanner.inventoryContains(catalogID: entry.id)
        let isModified = gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)

        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !entry.brand.isEmpty {
                            Text(entry.brand.uppercased())
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                        }
                        Text(entry.name)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Spacer()
                    Image(systemName: entry.category.symbol)
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.accent)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Pill(text: entry.category.title, tone: Theme.accent)
                        if !entry.series.isEmpty {
                            Pill(text: entry.series)
                        }
                        if let weight = entry.weightGrams {
                            Pill(text: GearPackingList.formattedWeight(weight))
                        }
                        if isModified {
                            Pill(text: "Edited", tone: Theme.accent)
                        }
                        if inLocker {
                            Pill(text: "In Locker", tone: Theme.success)
                        }
                    }
                }
            }
        }
    }

    private func actionsSection(_ entry: GearCatalogEntry) -> some View {
        let inLocker = gearPlanner.inventoryContains(catalogID: entry.id)
        let isModified = gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)

        return VStack(spacing: 10) {
            Button {
                _ = gearPlanner.addCatalogEntryToInventory(entry)
                statusBanner = "Added \(entry.name) to Gear Locker"
            } label: {
                Label(
                    inLocker ? "In Locker — Add Another Copy" : "Add to Gear Locker",
                    systemImage: "plus.circle.fill"
                )
            }
            .buttonStyle(PrimaryButtonStyle())

            if !gearPlanner.lists.isEmpty {
                Menu {
                    ForEach(gearPlanner.lists) { list in
                        Button {
                            gearPlanner.addCatalogEntry(entry, to: list.id)
                            statusBanner = "Added to \(list.title)"
                        } label: {
                            Label(list.title, systemImage: "checklist")
                        }
                    }
                } label: {
                    HStack {
                        Label("Add to Packing List…", systemImage: "checklist")
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            Button {
                showEditor = true
            } label: {
                Label("Edit Specs & Details", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())

            if isModified {
                Button(role: .destructive) {
                    gearPlanner.resetBuiltInCatalogEntry(id: entry.id)
                    statusBanner = "Restored built-in default specs"
                } label: {
                    Text("Reset to Built-In Defaults")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.danger)
                        .padding(.top, 4)
                }
            }
        }
    }
}

// MARK: - Database Entry Editor Sheet

struct GearCatalogEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let entry: GearCatalogEntry?

    @State private var brand: String
    @State private var name: String
    @State private var modelCode: String
    @State private var series: String
    @State private var category: GearCategory
    @State private var defaultQuantity: Int
    @State private var weightText: String
    @State private var notes: String
    @State private var specs: GearSpecs

    init(entry: GearCatalogEntry?) {
        self.entry = entry
        _brand = State(initialValue: entry?.brand ?? "")
        _name = State(initialValue: entry?.name ?? "")
        _modelCode = State(initialValue: entry?.modelCode ?? "")
        _series = State(initialValue: entry?.series ?? "")
        _category = State(initialValue: entry?.category ?? .cameraBody)
        _defaultQuantity = State(initialValue: entry?.defaultQuantity ?? 1)
        _weightText = State(initialValue: entry?.weightGrams.map(String.init) ?? "")
        _notes = State(initialValue: entry?.notes ?? "")
        _specs = State(initialValue: entry?.specs ?? GearSpecs())
    }

    private var isBuiltIn: Bool {
        guard let entry else { return false }
        return gearPlanner.isBuiltInCatalogEntry(entry.id)
    }

    private var isModifiedBuiltIn: Bool {
        guard let entry else { return false }
        return gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Gear Identity") {
                    TextField("Brand (e.g. Sony, Tamron, Sigma, Lexar, Apple, PGYTECH)", text: $brand)
                    TextField("Model name", text: $name)
                    TextField("Model code (optional, e.g. ILCE-7RM6)", text: $modelCode)
                    TextField("Series / line (optional, e.g. G Master)", text: $series)
                    Picker("Category", selection: $category) {
                        ForEach(GearCategory.allCases) { cat in
                            Label(cat.title, systemImage: cat.symbol).tag(cat)
                        }
                    }
                    Stepper("Default quantity: \(defaultQuantity)", value: $defaultQuantity, in: 1...20)
                    TextField("Weight in grams (optional)", text: $weightText)
                        .keyboardType(.numberPad)
                }

                GearSpecsEditorSection(category: category, specs: $specs)

                Section("Notes") {
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }

                if let entry {
                    Section {
                        if isModifiedBuiltIn {
                            Button("Reset to Built-In Defaults") {
                                gearPlanner.resetBuiltInCatalogEntry(id: entry.id)
                                dismiss()
                            }
                        }
                        Button(isBuiltIn ? "Hide from Database" : "Delete from Database", role: .destructive) {
                            gearPlanner.deleteCatalogEntry(id: entry.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(entry == nil ? "Add to Database" : "Edit Database Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let weight = Int(weightText.trimmingCharacters(in: .whitespacesAndNewlines))
                        let updated = GearCatalogEntry(
                            id: entry?.id ?? UUID(),
                            brand: brand,
                            name: name,
                            modelCode: modelCode,
                            series: series,
                            category: category,
                            defaultQuantity: defaultQuantity,
                            weightGrams: weight,
                            notes: notes,
                            specs: specs,
                            isBuiltIn: isBuiltIn
                        )
                        gearPlanner.upsertCatalogEntry(updated)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Database Picker Sheet (Fill into Locker / Checklist Item)

struct GearDatabasePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let onSelect: (GearCatalogEntry) -> Void

    @State private var searchText = ""
    @State private var selectedCategory: GearCategory?
    @State private var specFilter = GearSearchFilter()
    @State private var showFilterSheet = false

    init(initialCategory: GearCategory? = nil, onSelect: @escaping (GearCatalogEntry) -> Void) {
        self.onSelect = onSelect
        _selectedCategory = State(initialValue: initialCategory)
    }

    private var availableCategories: [GearCategory] {
        let present = Set(gearPlanner.catalogEntries.map(\.category))
        return GearCategory.allCases.filter { present.contains($0) }
    }

    private var availableFilterOptions: GearFilterAvailableOptions {
        GearFilterAvailableOptions.from(catalogEntries: gearPlanner.catalogEntries)
    }

    private var filtered: [GearCatalogEntry] {
        gearPlanner.catalogEntries.filter { entry in
            specFilter.matches(
                catalogEntry: entry,
                selectedCategory: selectedCategory,
                query: searchText
            )
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                pickerFilterChip(title: "All", selected: selectedCategory == nil) {
                                    selectedCategory = nil
                                }
                                ForEach(availableCategories) { category in
                                    pickerFilterChip(title: category.shortTitle, selected: selectedCategory == category) {
                                        selectedCategory = category
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        if specFilter.isActive {
                            GearActiveFilterChipsBar(filter: $specFilter)
                        }
                    }
                }

                ForEach(filtered) { entry in
                    Button {
                        onSelect(entry)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                if !entry.modelCode.isEmpty {
                                    Text(entry.modelCode)
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            let summary = entry.specs.inlineSummary(for: entry.category)
                            HStack(spacing: 6) {
                                Text(entry.category.shortTitle)
                                if !summary.isEmpty {
                                    Text("· \(summary)")
                                        .lineLimit(1)
                                }
                                if let weight = entry.weightGrams {
                                    Text("· \(GearPackingList.formattedWeight(weight))")
                                }
                            }
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search cameras, lenses, readers, iPads, cards…")
            .navigationTitle("Fill from Database")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFilterSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: specFilter.isActive
                                  ? "line.3.horizontal.decrease.circle.fill"
                                  : "line.3.horizontal.decrease.circle")
                            Text(specFilter.isActive ? "Filters (\(specFilter.activeFilterCount))" : "Filters")
                        }
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                }
            }
            .sheet(isPresented: $showFilterSheet) {
                GearFilterSheet(
                    selectedCategory: $selectedCategory,
                    filter: $specFilter,
                    availableCategories: availableCategories,
                    availableOptions: availableFilterOptions,
                    showEssentialsToggle: false,
                    matchingCount: { filtered.count }
                )
            }
        }
    }

    private func pickerFilterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(selected ? Theme.accentSoft : Theme.surfaceRaised))
            .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
            .buttonStyle(.plain)
    }
}
