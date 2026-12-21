import SwiftUI
import UIKit
import CoreLocation

private enum GearSectionTab: String, CaseIterable, Identifiable {
    case lists = "Lists"
    case locker = "Locker"
    case database = "Database"
    case templates = "Templates"

    var id: String { rawValue }
}

private enum ChecklistFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unpacked = "Unpacked"
    case essentials = "Essentials"

    var id: String { rawValue }
}

private enum NewListSourceKind: String, CaseIterable, Identifiable {
    case template = "Kit Template"
    case allLocker = "All Locker Gear"
    case essentialLocker = "Locker Essentials"
    case blank = "Blank List"

    var id: String { rawValue }
}

struct GearPlannerView: View {
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    @EnvironmentObject private var motorsport: MotorsportLibrary
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var navigation: AppNavigationState

    @State private var section: GearSectionTab = .lists
    @State private var lockerSearch = ""
    @State private var lockerCategory: GearCategory? = nil
    @State private var lockerFilter = GearSearchFilter()
    @State private var showLockerFilters = false
    @State private var showNewListSheet = false
    @State private var preselectedTemplate: GearKitTemplate?
    @State private var editingLockerItem: GearItem?
    @State private var showAddLockerItem = false
    @State private var showAddDatabaseEntry = false
    @State private var showFieldCalculators = false
    @State private var showPowerChargeDashboard = false
    @State private var activeListID: UUID?
    @State private var showExporter = false
    @State private var exportURL: URL?
    @State private var showImporter = false
    @State private var statusAlertTitle = "Gear Planner"
    @State private var statusAlertMessage: String?

    private var hasLowPowerGear: Bool {
        gearPlanner.trackablePowerItems.contains { $0.lowChargeUnitCount > 0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Section", selection: $section) {
                    ForEach(GearSectionTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                switch section {
                case .lists:
                    listsSection
                case .locker:
                    lockerSection
                case .database:
                    GearDatabaseSectionView()
                case .templates:
                    templatesSection
                }
            }
            .padding(16)
            .padding(.bottom, 40)
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle("Gear")
        .tint(appearance.accentColor)
        .toolbar {
            AppSettingsToolbar()
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showPowerChargeDashboard = true
                } label: {
                    Image(systemName: hasLowPowerGear ? "battery.25" : "battery.100.bolt")
                        .foregroundStyle(hasLowPowerGear ? Color.orange : Theme.accent)
                }
                .accessibilityLabel("Power and Battery Charge")

                Button {
                    showFieldCalculators = true
                } label: {
                    Image(systemName: "function")
                }
                .accessibilityLabel("Field Calculators")

                Menu {
                    Button {
                        preselectedTemplate = nil
                        showNewListSheet = true
                    } label: {
                        Label("New Packing List", systemImage: "checklist")
                    }
                    Button {
                        showAddLockerItem = true
                    } label: {
                        Label("Add Gear to Locker", systemImage: "camera.badge.ellipsis")
                    }
                    Button {
                        showAddDatabaseEntry = true
                    } label: {
                        Label("Add to Gear Database", systemImage: "tray.full")
                    }
                    Button {
                        showPowerChargeDashboard = true
                    } label: {
                        Label("Power & Battery Charge", systemImage: "battery.100.bolt")
                    }
                    Button {
                        showFieldCalculators = true
                    } label: {
                        Label("Field Calculators", systemImage: "camera.aperture")
                    }
                    Button {
                        let lowPower = gearPlanner.inventory
                            .filter(\.isTrackablePowerItem)
                            .flatMap { item in
                                item.resolvedBatteryUnits.filter { $0.chargePercent < 50 }.map { "\(item.name) (\($0.label): \($0.chargePercent)%)" }
                            }
                        let activeList = gearPlanner.lists.first
                        let listSummary: String
                        if let list = activeList {
                            let report = GearKitAnalyzer.analyze(list: list, inventory: gearPlanner.inventory)
                            listSummary = "List “\(list.title)”: \(list.entries.count) items, \(report.criticalCount) critical, \(report.warningCount) warnings."
                        } else {
                            listSummary = "\(gearPlanner.inventory.count) inventory item(s), no packing lists yet."
                        }
                        let batterySummary = lowPower.isEmpty ? "All tracked batteries >=50%." : "Low: \(lowPower.joined(separator: ", "))."
                        OpenClawManager.shared.presentChat(
                            prompt: "Audit my gear kit, flag missing essentials or charger/power gaps, and review battery readiness.",
                            context: OpenClawContextDraft(
                                title: activeList?.title ?? "Gear Locker Audit",
                                summary: "\(listSummary) \(batterySummary)",
                                page: "Gear Planner",
                                detail: [
                                    "inventoryCount": "\(gearPlanner.inventory.count)",
                                    "listsCount": "\(gearPlanner.lists.count)",
                                    "lowPowerCount": "\(lowPower.count)"
                                ]
                            )
                        )
                    } label: {
                        Label("Ask OpenClaw to Audit Kit", systemImage: "sparkles")
                    }
                    Divider()
                    Button {
                        exportPlanner()
                    } label: {
                        Label("Export Gear & Lists", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        exportInsuranceCSV()
                    } label: {
                        Label("Export Insurance CSV", systemImage: "tablecells")
                    }
                    .disabled(gearPlanner.inventory.isEmpty)
                    Button {
                        exportCarnetPDF()
                    } label: {
                        Label("Export Carnet / Insurance PDF", systemImage: "doc.richtext")
                    }
                    .disabled(gearPlanner.inventory.isEmpty)
                    Button {
                        showImporter = true
                    } label: {
                        Label("Import Gear & Lists", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus.circle")
                }
                .accessibilityLabel("Gear actions")
            }
        }
        .navigationDestination(
            isPresented: Binding(
                get: { activeListID != nil },
                set: { if !$0 { activeListID = nil } }
            )
        ) {
            if let activeListID {
                GearPackingChecklistDetailView(listID: activeListID)
            }
        }
        .onAppear {
            consumePendingGearNavigation()
        }
        .onChange(of: navigation.selectedGearListID) { _, _ in
            consumePendingGearNavigation()
        }
        .sheet(isPresented: $showNewListSheet) {
            NewPackingListSheet(initialTemplate: preselectedTemplate) { created in
                activeListID = created.id
            }
        }
        .sheet(isPresented: $showPowerChargeDashboard) {
            PowerChargeDashboardSheet()
        }
        .sheet(isPresented: $showFieldCalculators) {
            FieldCalculatorsSheet()
        }
        .sheet(isPresented: $showAddLockerItem) {
            GearLockerItemEditorSheet(item: nil)
        }
        .sheet(item: $editingLockerItem) { item in
            GearLockerItemEditorSheet(item: item)
        }
        .sheet(isPresented: $showAddDatabaseEntry) {
            GearCatalogEntryEditorSheet(entry: nil)
        }
        .sheet(isPresented: $showLockerFilters) {
            GearFilterSheet(
                selectedCategory: $lockerCategory,
                filter: $lockerFilter,
                availableCategories: lockerAvailableCategories,
                availableOptions: lockerFilterOptions,
                showEssentialsToggle: true,
                matchingCount: { filteredInventory.count }
            )
        }
        .sheet(isPresented: $showExporter, onDismiss: {
            if let exportURL {
                try? FileManager.default.removeItem(at: exportURL)
            }
            exportURL = nil
        }) {
            if let exportURL {
                DocumentExporter(documentURL: exportURL) {
                    showExporter = false
                }
            }
        }
        .sheet(isPresented: $showImporter) {
            DocumentPicker(multiple: false, onPick: { urls in
                showImporter = false
                guard let url = urls.first else { return }
                defer { try? FileManager.default.removeItem(at: url) }
                do {
                    let summary = try gearPlanner.importJSONFile(from: url)
                    statusAlertTitle = "Gear Planner Imported"
                    let dbSuffix = summary.addedCatalogEntries > 0
                        ? ", and \(summary.addedCatalogEntries) database item(s)"
                        : ""
                    statusAlertMessage = "Added \(summary.addedLists) packing list(s), \(summary.addedInventory) locker item(s), and \(summary.addedTemplates) template(s)\(dbSuffix)."
                } catch {
                    statusAlertTitle = "Import Failed"
                    statusAlertMessage = error.localizedDescription
                }
            }, onCancel: { showImporter = false })
        }
        .alert(statusAlertTitle,
               isPresented: Binding(get: { statusAlertMessage != nil },
                                    set: { if !$0 { statusAlertMessage = nil } })) {
            Button("OK", role: .cancel) { statusAlertMessage = nil }
        } message: {
            Text(statusAlertMessage ?? "")
        }
    }

    private func consumePendingGearNavigation() {
        if let pending = navigation.selectedGearListID {
            section = .lists
            activeListID = pending
            navigation.selectedGearListID = nil
        }
    }

    // MARK: - Packing Lists

    @ViewBuilder
    private var listsSection: some View {
        Button {
            preselectedTemplate = nil
            showNewListSheet = true
        } label: {
            Label("Create Shoot Packing List", systemImage: "plus")
        }
        .buttonStyle(PrimaryButtonStyle())

        if gearPlanner.lists.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No packing checklists yet")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Start from a kit template or your Gear Locker, optionally link a Motorsport event, and check off bodies, lenses, cards, and batteries before heading out.")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Your shoot checklists")
                ForEach(gearPlanner.lists) { list in
                    Button {
                        activeListID = list.id
                    } label: {
                        packingListCard(list)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            if let copy = gearPlanner.duplicateList(list.id) {
                                activeListID = copy.id
                            }
                        } label: {
                            Label("Duplicate for Next Shoot", systemImage: "doc.on.doc")
                        }
                        Button {
                            gearPlanner.resetPackingState(listID: list.id)
                        } label: {
                            Label("Unpack All", systemImage: "arrow.counterclockwise")
                        }
                        Button(role: .destructive) {
                            gearPlanner.deleteList(id: list.id)
                        } label: {
                            Label("Delete Checklist", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private func packingListCard(_ list: GearPackingList) -> some View {
        let linkedEvent = list.linkedMotorsportEventID.flatMap { id in
            motorsport.events.first { $0.id == id }
        }
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(list.title)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        HStack(spacing: 8) {
                            if let date = list.shootDate {
                                Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                            }
                            if !list.location.isEmpty {
                                Label(list.location, systemImage: "location")
                            }
                        }
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }

                ProgressView(value: list.progressFraction)
                    .tint(list.packedCount == list.totalCount && list.totalCount > 0 ? Theme.success : Theme.accent)

                HStack(spacing: 8) {
                    Pill(
                        text: "\(list.packedCount)/\(list.totalCount) packed",
                        tone: list.packedCount == list.totalCount && list.totalCount > 0 ? Theme.success : Theme.accent
                    )
                    if list.unpackedEssentialCount > 0 {
                        Pill(
                            text: "\(list.unpackedEssentialCount) essential left",
                            tone: Theme.danger
                        )
                    }
                    if list.totalWeightGrams > 0 {
                        Pill(text: GearPackingList.formattedWeight(list.totalWeightGrams))
                    }
                    if let linkedEvent {
                        Pill(text: linkedEvent.name, tone: Theme.accent)
                    }
                }
            }
        }
    }

    // MARK: - Gear Locker

    private var lockerAvailableCategories: [GearCategory] {
        let present = Set(gearPlanner.inventory.map(\.category))
        return GearCategory.allCases.filter { present.contains($0) }
    }

    private var lockerFilterOptions: GearFilterAvailableOptions {
        GearFilterAvailableOptions.from(inventoryItems: gearPlanner.inventory)
    }

    private var filteredInventory: [GearItem] {
        gearPlanner.inventory.filter {
            lockerFilter.matches(
                inventoryItem: $0,
                selectedCategory: lockerCategory,
                query: lockerSearch
            )
        }
    }

    private var isLockerFiltering: Bool {
        lockerFilter.isActive
            || lockerCategory != nil
            || !lockerSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var lockerSection: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.textSecondary)
                TextField("Search locker & specs", text: $lockerSearch)
                    .font(.system(size: 14, design: .rounded))
                if !lockerSearch.isEmpty {
                    Button {
                        lockerSearch = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            GearFilterButton(activeCount: lockerFilter.activeFilterCount) {
                showLockerFilters = true
            }

            Button {
                showAddLockerItem = true
            } label: {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle())
        }

        if !gearPlanner.inventory.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    lockerCategoryPill(
                        title: "All (\(gearPlanner.inventory.count))",
                        isSelected: lockerCategory == nil
                    ) {
                        lockerCategory = nil
                    }

                    ForEach(lockerAvailableCategories) { category in
                        let count = gearPlanner.inventory.filter { $0.category == category }.count
                        lockerCategoryPill(
                            title: "\(category.shortTitle) (\(count))",
                            isSelected: lockerCategory == category
                        ) {
                            lockerCategory = category
                        }
                    }
                }
            }

            GearActiveFilterChipsBar(filter: $lockerFilter)

            if !gearPlanner.totalInsuredValueByCurrency.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(gearPlanner.totalInsuredValueByCurrency, id: \.currency) { entry in
                            Pill(
                                text: "Insured Value: \(Self.formattedCurrency(entry.total, code: entry.currency))",
                                tone: Theme.success
                            )
                        }
                    }
                }
            }
        }

        if isLockerFiltering && !filteredInventory.isEmpty {
            Text("\(filteredInventory.count) of \(gearPlanner.inventory.count) item(s) matching")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }

        if filteredInventory.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(gearPlanner.inventory.isEmpty ? "Your Gear Locker is empty" : "No matching gear")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text(gearPlanner.inventory.isEmpty
                         ? "Save custom gear here or add Sony/Tamron/Sigma lenses, cameras, CreateMate readers, iPads, batteries, and cards from the Database tab."
                         : "Try a different search term or adjust your filters.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    if !gearPlanner.inventory.isEmpty && isLockerFiltering {
                        Button("Clear Filters") {
                            lockerSearch = ""
                            lockerCategory = nil
                            lockerFilter.reset()
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        } else {
            ForEach(GearCategory.allCases) { category in
                let items = filteredInventory.filter { $0.category == category }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: category.symbol)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.accent)
                            SectionLabel(text: category.title)
                        }
                        Card(padding: 8) {
                            VStack(spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                    let specSummary = item.specs.inlineSummary(for: item.category)
                                    Button {
                                        editingLockerItem = item
                                    } label: {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                HStack(spacing: 6) {
                                                    Text(item.name)
                                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                                        .foregroundStyle(Theme.textPrimary)
                                                    if item.isEssential {
                                                        Image(systemName: "star.fill")
                                                            .font(.system(size: 10))
                                                            .foregroundStyle(Theme.accent)
                                                    }
                                                }
                                                if !specSummary.isEmpty {
                                                    Text(specSummary)
                                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                                        .foregroundStyle(Theme.accent.opacity(0.9))
                                                        .lineLimit(1)
                                                }
                                                HStack(spacing: 8) {
                                                    if item.defaultQuantity > 1 {
                                                        Text("Default qty: \(item.defaultQuantity)")
                                                    }
                                                    if let weight = item.weightGrams {
                                                        Text(GearPackingList.formattedWeight(weight))
                                                    }
                                                    if !item.serialNumber.isEmpty {
                                                        Text("S/N \(item.serialNumber)")
                                                    }
                                                    if item.totalInsuredValue > 0 {
                                                        Text(Self.formattedCurrency(item.totalInsuredValue, code: item.currencyCode))
                                                    }
                                                    if !item.notes.isEmpty {
                                                        Text(item.notes)
                                                            .lineLimit(1)
                                                    }
                                                }
                                                .font(.system(size: 11, design: .rounded))
                                                .foregroundStyle(Theme.textSecondary)

                                                if item.isTrackablePowerItem
                                                    || !item.firmwareVersion.isEmpty
                                                    || item.shutterCount != nil
                                                    || Self.maintenancePillInfo(for: item) != nil {
                                                    ScrollView(.horizontal, showsIndicators: false) {
                                                        HStack(spacing: 6) {
                                                            if item.isTrackablePowerItem {
                                                                let status = BatteryChargeStatus(chargePercent: item.lowestChargePercent)
                                                                Pill(text: item.chargeSummaryText, tone: status.color)
                                                            }
                                                            if !item.firmwareVersion.isEmpty {
                                                                Pill(text: "FW \(item.firmwareVersion)", tone: Theme.textSecondary)
                                                            }
                                                            if let shots = item.shutterCount {
                                                                let ratio = item.shutterLifeRatio ?? 0
                                                                let tone: Color = ratio >= 1.0 ? Theme.danger : (ratio >= 0.8 ? .orange : Theme.accent)
                                                                let pct = item.shutterLifeRatio.map { " (\(Int(($0 * 100).rounded()))%)" } ?? ""
                                                                Pill(text: "\(shots.formatted()) shots\(pct)", tone: tone)
                                                            }
                                                            if let svc = Self.maintenancePillInfo(for: item) {
                                                                Pill(text: svc.text, tone: svc.tone)
                                                            }
                                                        }
                                                    }
                                                    .padding(.top, 2)
                                                }
                                            }
                                            Spacer()
                                            if item.isTrackablePowerItem {
                                                Button {
                                                    showPowerChargeDashboard = true
                                                } label: {
                                                    Image(systemName: BatteryChargeStatus(chargePercent: item.lowestChargePercent).symbol)
                                                        .font(.system(size: 15))
                                                        .foregroundStyle(BatteryChargeStatus(chargePercent: item.lowestChargePercent).color)
                                                        .padding(6)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                            Image(systemName: "pencil")
                                                .font(.system(size: 12))
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                        .padding(10)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Edit") { editingLockerItem = item }
                                        Button("Delete", role: .destructive) {
                                            gearPlanner.deleteInventoryItem(id: item.id)
                                        }
                                    }
                                    if index < items.count - 1 {
                                        Divider().background(Theme.divider)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func lockerCategoryPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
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

    // MARK: - Templates

    @ViewBuilder
    private var templatesSection: some View {
        SectionLabel(text: "Kit templates")
        ForEach(gearPlanner.allTemplates) { template in
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(template.name)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Pill(
                            text: template.isBuiltIn ? "Built-in" : "Custom",
                            tone: template.isBuiltIn ? Theme.textSecondary : Theme.accent
                        )
                    }
                    Text(template.summary)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)

                    let totalWeight = template.entries.reduce(0) { $0 + $1.totalWeightGrams }
                    HStack(spacing: 8) {
                        Pill(text: "\(template.entries.count) items", tone: Theme.accent)
                        if totalWeight > 0 {
                            Pill(text: GearPackingList.formattedWeight(totalWeight))
                        }
                        Spacer()
                        if !template.isBuiltIn {
                            Button(role: .destructive) {
                                gearPlanner.deleteCustomTemplate(id: template.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.danger)
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            preselectedTemplate = template
                            showNewListSheet = true
                        } label: {
                            Label("Use Template", systemImage: "checklist")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        }
    }

    private func exportPlanner() {
        do {
            exportURL = try gearPlanner.exportJSONFile()
            showExporter = true
        } catch {
            statusAlertTitle = "Export Failed"
            statusAlertMessage = error.localizedDescription
        }
    }

    private func exportInsuranceCSV() {
        do {
            exportURL = try gearPlanner.exportInsuranceCSV()
            showExporter = true
        } catch {
            statusAlertTitle = "CSV Export Failed"
            statusAlertMessage = error.localizedDescription
        }
    }

    private func exportCarnetPDF() {
        do {
            exportURL = try GearCarnetPDFExporter.export(items: gearPlanner.inventory)
            showExporter = true
        } catch {
            statusAlertTitle = "PDF Export Failed"
            statusAlertMessage = error.localizedDescription
        }
    }

    private static func maintenancePillInfo(for item: GearItem) -> (text: String, tone: Color)? {
        guard let dueDate = item.latestMaintenanceDueDate else { return nil }
        let now = Date()
        if dueDate < now {
            return ("Service Overdue", Theme.danger)
        }
        let thirtyDaysAhead = Calendar.current.date(byAdding: .day, value: 30, to: now) ?? now.addingTimeInterval(30 * 86400)
        if dueDate <= thirtyDaysAhead {
            return ("Service Due", .orange)
        }
        return nil
    }

    private static let currencyFormatterLock = NSLock()
    private static var currencyFormatters: [String: NumberFormatter] = [:]

    private static func formattedCurrency(_ amount: Double, code: String) -> String {
        currencyFormatterLock.lock()
        let formatter: NumberFormatter
        if let cached = currencyFormatters[code] {
            formatter = cached
        } else {
            let created = NumberFormatter()
            created.numberStyle = .currency
            created.currencyCode = code
            currencyFormatters[code] = created
            formatter = created
        }
        let result = formatter.string(from: NSNumber(value: amount))
        currencyFormatterLock.unlock()
        return result ?? "\(code) \(String(format: "%.2f", amount))"
    }
}

// MARK: - Checklist Detail View

struct GearPackingChecklistDetailView: View {
    let listID: UUID

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    @EnvironmentObject private var motorsport: MotorsportLibrary

    @State private var filter: ChecklistFilter = .all
    @State private var showAddFromLocker = false
    @State private var showAddOneOff = false
    @State private var showEditDetails = false
    @State private var showSaveTemplate = false
    @State private var templateName = ""
    @State private var showShare = false
    @State private var editingEntry: GearChecklistEntry?
    @State private var confirmDeleteList = false
    @State private var showKitIntelligence = true
    @State private var showSunLightPlanner = false
    @State private var showFieldCalculators = false
    @State private var showPowerChargeDashboard = false
    @State private var showEnergyPlanner = false

    private var list: GearPackingList? {
        gearPlanner.lists.first { $0.id == listID }
    }

    var body: some View {
        Group {
            if let list {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        summaryCard(list)
                        Button {
                            showEnergyPlanner = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.batteryblock")
                                    .foregroundStyle(Theme.accent)
                                Text("Energy & Battery Planner")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        sunAndLightCard(list)
                        HStack(spacing: 10) {
                            Button {
                                showPowerChargeDashboard = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "battery.100.bolt")
                                        .foregroundStyle(Theme.accent)
                                    Text("Power & Charge")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)

                            Button {
                                showFieldCalculators = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "camera.aperture")
                                        .foregroundStyle(Theme.accent)
                                    Text("Calculators")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                        kitIntelligenceCard(list)

                        Picker("Filter", selection: $filter) {
                            ForEach(ChecklistFilter.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 10) {
                            Button {
                                showAddOneOff = true
                            } label: {
                                Label("Add Item", systemImage: "plus")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .frame(maxWidth: .infinity)

                            Button {
                                showAddFromLocker = true
                            } label: {
                                Label("From Locker", systemImage: "tray.and.arrow.down")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .frame(maxWidth: .infinity)
                            .disabled(gearPlanner.inventory.isEmpty)
                        }

                        let filtered = filteredEntries(for: list)
                        if filtered.isEmpty {
                            Card {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(list.entries.isEmpty ? "No items in this checklist" : "All matching items are packed")
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(list.entries.isEmpty
                                         ? "Add items directly or pull gear from your Gear Locker."
                                         : "Switch filter to All to review packed items.")
                                        .font(.system(size: 12, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        } else {
                            ForEach(GearCategory.allCases) { category in
                                let categoryEntries = filtered.filter { $0.category == category }
                                if !categoryEntries.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack(spacing: 6) {
                                            Image(systemName: category.symbol)
                                                .font(.system(size: 12))
                                                .foregroundStyle(Theme.accent)
                                            SectionLabel(text: category.title)
                                            Spacer()
                                            let packedInCategory = categoryEntries.filter(\.isPacked).count
                                            Text("\(packedInCategory)/\(categoryEntries.count)")
                                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                        Card(padding: 6) {
                                            VStack(spacing: 0) {
                                                ForEach(Array(categoryEntries.enumerated()), id: \.element.id) { idx, entry in
                                                    checklistRow(entry, in: list.id)
                                                    if idx < categoryEntries.count - 1 {
                                                        Divider().background(Theme.divider)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 40)
                }
                .background { AppAppearanceBackground(appearance: .shared) }
                .navigationTitle(list.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                showEditDetails = true
                            } label: {
                                Label("Edit Shoot Details", systemImage: "pencil")
                            }
                            Button {
                                showSunLightPlanner = true
                            } label: {
                                Label("Sun & Light Planner", systemImage: "sun.horizon")
                            }
                            Button {
                                showEnergyPlanner = true
                            } label: {
                                Label("Energy & Battery Planner", systemImage: "bolt.batteryblock")
                            }
                            Button {
                                showPowerChargeDashboard = true
                            } label: {
                                Label("Power & Battery Charge", systemImage: "battery.100.bolt")
                            }
                            Button {
                                showFieldCalculators = true
                            } label: {
                                Label("Field Calculators", systemImage: "camera.aperture")
                            }
                            Button {
                                let report = GearKitAnalyzer.analyze(list: list, inventory: gearPlanner.inventory)
                                let packedCount = list.entries.filter(\.isPacked).count
                                let issuePreview = report.issues.prefix(5).map { "\($0.severity.rawValue.uppercased()): \($0.title)" }.joined(separator: "; ")
                                let lowPower = gearPlanner.inventory
                                    .filter(\.isTrackablePowerItem)
                                    .flatMap { item in
                                        item.resolvedBatteryUnits.filter { $0.chargePercent < 50 }.map { "\(item.name) (\($0.label): \($0.chargePercent)%)" }
                                    }
                                var summary = "\(packedCount)/\(list.entries.count) packed · \(report.criticalCount) critical, \(report.warningCount) warnings."
                                if !issuePreview.isEmpty { summary += " Issues: \(issuePreview)." }
                                if !lowPower.isEmpty { summary += " Low batteries: \(lowPower.joined(separator: ", "))." }
                                OpenClawManager.shared.presentChat(
                                    prompt: "Audit my packing list “\(list.title)” for missing items, charger/power adequacy, and weight/compatibility issues.",
                                    context: OpenClawContextDraft(
                                        title: list.title,
                                        summary: summary,
                                        page: "Packing List",
                                        detail: [
                                            "listId": list.id.uuidString,
                                            "packed": "\(packedCount)/\(list.entries.count)",
                                            "critical": "\(report.criticalCount)",
                                            "warnings": "\(report.warningCount)"
                                        ]
                                    )
                                )
                            } label: {
                                Label("Ask OpenClaw to Audit Kit", systemImage: "sparkles")
                            }
                            Button {
                                showShare = true
                            } label: {
                                Label("Share Checklist", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                gearPlanner.resetPackingState(listID: list.id)
                            } label: {
                                Label("Unpack All", systemImage: "arrow.counterclockwise")
                            }
                            Button {
                                _ = gearPlanner.duplicateList(list.id)
                            } label: {
                                Label("Duplicate for Next Shoot", systemImage: "doc.on.doc")
                            }
                            Button {
                                templateName = "\(list.title) Kit"
                                showSaveTemplate = true
                            } label: {
                                Label("Save as Template", systemImage: "square.stack.3d.up")
                            }
                            Divider()
                            Button(role: .destructive) {
                                confirmDeleteList = true
                            } label: {
                                Label("Delete Checklist", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                .sheet(isPresented: $showAddOneOff) {
                    GearChecklistEntryEditorSheet(listID: list.id, existing: nil)
                }
                .sheet(item: $editingEntry) { entry in
                    GearChecklistEntryEditorSheet(listID: list.id, existing: entry)
                }
                .sheet(isPresented: $showAddFromLocker) {
                    AddFromLockerSheet(list: list)
                }
                .sheet(isPresented: $showEditDetails) {
                    EditPackingListDetailsSheet(list: list)
                }
                .sheet(isPresented: $showSunLightPlanner) {
                    let meta = resolvedLightMetadata(for: list)
                    SunLightPlannerSheet(
                        title: list.title,
                        initialLocationName: meta.locationName,
                        initialCoordinate: meta.coordinate,
                        initialTimeZoneID: meta.timeZoneID,
                        initialDate: meta.date,
                        initialAimBearing: list.defaultAimBearingDegrees
                    ) { selection, aimBearing in
                        gearPlanner.updateListLightSettings(
                            id: list.id,
                            location: selection.name,
                            latitude: selection.latitude,
                            longitude: selection.longitude,
                            timeZoneIdentifier: selection.timeZoneIdentifier,
                            aimBearingDegrees: aimBearing
                        )
                    }
                }
                .sheet(isPresented: $showPowerChargeDashboard) {
                    PowerChargeDashboardSheet()
                }
                .sheet(isPresented: $showEnergyPlanner) {
                    EnergyPlannerSheet(listID: list.id)
                }
                .sheet(isPresented: $showFieldCalculators) {
                    FieldCalculatorsSheet(
                        checklist: list,
                        contextTitle: list.title
                    )
                }
                .sheet(isPresented: $showShare) {
                    ShareSheet(items: [list.formattedPlainTextSummary()])
                }
                .alert("Save as Kit Template", isPresented: $showSaveTemplate) {
                    TextField("Template name", text: $templateName)
                    Button("Save") {
                        _ = gearPlanner.saveListAsTemplate(listID: list.id, name: templateName)
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .alert("Delete Checklist?", isPresented: $confirmDeleteList) {
                    Button("Delete", role: .destructive) {
                        gearPlanner.deleteList(id: list.id)
                        dismiss()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This removes “\(list.title)” from your packing lists. Items in your Gear Locker are kept.")
                }
            } else {
                ContentUnavailableView("Checklist removed", systemImage: "checklist")
            }
        }
    }

    private struct ResolvedLightMetadata {
        let linkedEvent: MotorsportEvent?
        let locationName: String
        let coordinate: CLLocationCoordinate2D?
        let timeZoneID: String?
        let timeZone: TimeZone
        let date: Date
        let sourceNote: String?
    }

    private func resolvedLightMetadata(for list: GearPackingList) -> ResolvedLightMetadata {
        let linkedEvent = list.linkedMotorsportEventID.flatMap { id in
            motorsport.events.first { $0.id == id }
        }
        let trimmedListLocation = list.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let eventTrack = linkedEvent?.track.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName = !trimmedListLocation.isEmpty ? trimmedListLocation : eventTrack
        let matchedPreset = resolvedName.isEmpty ? nil : RaceCircuitDatabase.match(trackName: resolvedName)
        let coordinate = list.locationCoordinate ?? linkedEvent?.coordinate ?? matchedPreset?.coordinate
        let timeZoneID = list.timeZoneIdentifier ?? linkedEvent?.timeZoneIdentifier ?? matchedPreset?.timeZoneIdentifier
        let timeZone: TimeZone = if let coordinate {
            SolarLunarCalculator.resolvedTimeZone(identifier: timeZoneID, longitude: coordinate.longitude)
        } else if let timeZoneID, let explicitTZ = TimeZone(identifier: timeZoneID) {
            explicitTZ
        } else {
            .current
        }
        let date = list.shootDate ?? linkedEvent?.date ?? Date()
        let sourceNote: String?
        if list.locationCoordinate != nil {
            sourceNote = nil
        } else if linkedEvent?.coordinate != nil {
            sourceNote = "Inherited from linked event"
        } else if let matchedPreset {
            sourceNote = "Matched \(matchedPreset.shortName)"
        } else {
            sourceNote = nil
        }
        return ResolvedLightMetadata(
            linkedEvent: linkedEvent,
            locationName: resolvedName,
            coordinate: coordinate,
            timeZoneID: timeZoneID,
            timeZone: timeZone,
            date: date,
            sourceNote: sourceNote
        )
    }

    private func lightContext(for list: GearPackingList) -> GearKitLightContext? {
        let meta = resolvedLightMetadata(for: list)
        guard let coordinate = meta.coordinate else { return nil }

        if let linkedEvent = meta.linkedEvent {
            let scheduledSessions = linkedEvent.sessions.filter { $0.scheduledStart != nil }
            if !scheduledSessions.isEmpty {
                var overlapsNight = false
                var overlapsGolden = false
                var minElevation: Double?
                var flaggedSessionName: String?

                for session in scheduledSessions {
                    guard let start = session.scheduledStart else { continue }
                    let end = max(start, session.scheduledEnd ?? start.addingTimeInterval(3600))
                    let summary = SolarLunarCalculator.assessSessionWindow(
                        start: start,
                        end: end,
                        coordinate: coordinate,
                        aimBearingDegrees: list.defaultAimBearingDegrees
                    )
                    if summary.overlapsTwilightOrNight {
                        overlapsNight = true
                        if flaggedSessionName == nil {
                            flaggedSessionName = session.name
                        }
                    }
                    if summary.overlapsGoldenHour {
                        overlapsGolden = true
                    }
                    if let currentMin = minElevation {
                        minElevation = min(currentMin, summary.minElevationDegrees)
                    } else {
                        minElevation = summary.minElevationDegrees
                    }
                }

                let label = flaggedSessionName.map { "\($0) overlaps twilight/night" }
                return GearKitLightContext(
                    overlapsTwilightOrNight: overlapsNight,
                    overlapsGoldenHour: overlapsGolden,
                    minElevationDegrees: minElevation,
                    summaryLabel: label
                )
            }
        }

        if let shootDate = list.shootDate {
            let minutes = SolarLunarCalculator.minutesFromMidnight(for: shootDate, in: meta.timeZone)
            if minutes != 0 {
                let sun = SolarLunarCalculator.solarPosition(at: shootDate, coordinate: coordinate)
                return GearKitLightContext(
                    overlapsTwilightOrNight: sun.elevationDegrees < -0.833,
                    overlapsGoldenHour: sun.phase == .goldenHour || sun.phase == .blueHour,
                    minElevationDegrees: sun.elevationDegrees,
                    summaryLabel: sun.elevationDegrees < -0.833 ? "Scheduled shoot time is in \(sun.phase.title.lowercased())" : nil
                )
            }
        }

        return GearKitLightContext(
            overlapsTwilightOrNight: false,
            overlapsGoldenHour: false,
            minElevationDegrees: nil,
            summaryLabel: nil
        )
    }

    private func sunAndLightCard(_ list: GearPackingList) -> some View {
        let meta = resolvedLightMetadata(for: list)
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "sun.horizon.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.accent)
                    SectionLabel(text: "Sun & Light Plan")
                    Spacer()
                    Button(meta.coordinate == nil ? "Set Location" : "Open Planner") {
                        showSunLightPlanner = true
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                }

                if let coordinate = meta.coordinate {
                    let schedule = SolarLunarCalculator.dailySolarSchedule(
                        for: meta.date,
                        coordinate: coordinate,
                        timeZone: meta.timeZone
                    )
                    let lunar = SolarLunarCalculator.lunarSnapshot(
                        at: meta.date,
                        coordinate: coordinate,
                        timeZone: meta.timeZone
                    )
                    let lightCtx = lightContext(for: list)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(meta.locationName.isEmpty ? "Pinned Shoot Coordinate" : meta.locationName)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            if let tzAbbrev = meta.timeZone.abbreviation(for: meta.date) {
                                Text("· \(tzAbbrev)")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text(meta.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }

                        if let sourceNote = meta.sourceNote {
                            Text(sourceNote)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }

                        HStack(spacing: 8) {
                            lightMetricTile(title: "Sunrise", value: formatSolarTime(schedule.sunrise, in: meta.timeZone))
                            lightMetricTile(title: "Golden PM", value: formatSolarTime(schedule.afternoonGoldenHourStart, in: meta.timeZone))
                            lightMetricTile(title: "Sunset", value: formatSolarTime(schedule.sunset, in: meta.timeZone))
                            lightMetricTile(title: "Moon", value: "\(lunar.illuminationPercent)%")
                        }

                        HStack(spacing: 8) {
                            Label(lunar.phaseName, systemImage: lunar.phaseSymbol)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            if let aim = list.defaultAimBearingDegrees {
                                Spacer()
                                Label(
                                    "Aim \(Int(aim.rounded()))° \(SolarLunarCalculator.cardinalDirection(for: aim))",
                                    systemImage: "safari"
                                )
                                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                            }
                        }

                        if let lightCtx, lightCtx.overlapsTwilightOrNight {
                            HStack(spacing: 6) {
                                Image(systemName: "moon.stars.fill")
                                    .font(.system(size: 11))
                                Text(lightCtx.summaryLabel ?? "Includes twilight or night hours — check low-light gear tips below.")
                                    .font(.system(size: 11, design: .rounded))
                            }
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }

                    Button {
                        showSunLightPlanner = true
                    } label: {
                        Label("Interactive Sun & Light Planner", systemImage: "map")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                } else {
                    Text("Choose a circuit preset or pick a shoot location to view sunrise, golden hour, sunset, solar azimuth rays, and moon phase.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        showSunLightPlanner = true
                    } label: {
                        Label("Pick Shoot Location & Light Planner", systemImage: "mappin.and.ellipse")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    private func lightMetricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
    }

    private static let solarTimeFormatterLock = NSLock()
    private static let solarTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private func formatSolarTime(_ date: Date?, in timeZone: TimeZone) -> String {
        guard let date else { return "—" }
        Self.solarTimeFormatterLock.lock()
        defer { Self.solarTimeFormatterLock.unlock() }
        Self.solarTimeFormatter.timeZone = timeZone
        return Self.solarTimeFormatter.string(from: date)
    }

    private func summaryCard(_ list: GearPackingList) -> some View {
        let linkedEvent = list.linkedMotorsportEventID.flatMap { id in
            motorsport.events.first { $0.id == id }
        }
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(list.packedCount) of \(list.totalCount) packed")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(list.packedCount == list.totalCount && list.totalCount > 0 ? Theme.success : Theme.textPrimary)
                        HStack(spacing: 8) {
                            if let date = list.shootDate {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                            }
                            if !list.location.isEmpty {
                                Text(list.location)
                            }
                        }
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    if list.totalWeightGrams > 0 {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(GearPackingList.formattedWeight(list.packedWeightGrams))
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Text("of \(GearPackingList.formattedWeight(list.totalWeightGrams))")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }

                ProgressView(value: list.progressFraction)
                    .tint(list.packedCount == list.totalCount && list.totalCount > 0 ? Theme.success : Theme.accent)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if list.unpackedEssentialCount > 0 {
                            Pill(text: "\(list.unpackedEssentialCount) essential unpacked", tone: Theme.danger)
                        } else if list.totalCount > 0 && list.packedCount == list.totalCount {
                            Pill(text: "Ready to shoot", tone: Theme.success)
                        }
                        if list.totalCardCapacityGB > 0 {
                            Pill(text: "Media: \(GearSpecs.formatCapacityGB(list.totalCardCapacityGB))")
                        }
                        if list.totalEnergyWh > 0 {
                            Pill(text: "Power: \(GearSpecs.formatDecimal(list.totalEnergyWh, maxFractionDigits: 1)) Wh")
                        }
                        if let maxWeight = list.maxBagWeightGrams, maxWeight > 0 {
                            let over = list.totalWeightGrams > maxWeight
                            Pill(
                                text: "Limit: \(GearPackingList.formattedWeight(maxWeight))",
                                tone: over ? Theme.danger : Theme.textSecondary
                            )
                        }
                        if let linkedEvent {
                            Pill(text: "Event: \(linkedEvent.name)", tone: Theme.accent)
                        }
                    }
                }
                if !list.notes.isEmpty {
                    Text(list.notes)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private func kitIntelligenceCard(_ list: GearPackingList) -> some View {
        let report = GearKitAnalyzer.analyze(
            list: list,
            inventory: gearPlanner.inventory,
            lightContext: lightContext(for: list)
        )
        if !list.entries.isEmpty && (!report.issues.isEmpty || !report.capacityEstimates.isEmpty) {
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showKitIntelligence.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: report.criticalCount > 0
                                  ? "exclamationmark.octagon.fill"
                                  : (report.warningCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.shield.fill"))
                                .foregroundStyle(report.criticalCount > 0
                                                 ? Theme.danger
                                                 : (report.warningCount > 0 ? Theme.accent : Theme.success))
                            Text("Kit Intelligence")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if report.criticalCount > 0 {
                                Pill(text: "\(report.criticalCount) critical", tone: Theme.danger)
                            } else if report.warningCount > 0 {
                                Pill(text: "\(report.warningCount) warning\(report.warningCount == 1 ? "" : "s")", tone: Theme.accent)
                            } else if !report.issues.isEmpty {
                                Pill(text: "\(report.issues.count) note\(report.issues.count == 1 ? "" : "s")", tone: Theme.textSecondary)
                            } else {
                                Pill(text: "Compatible", tone: Theme.success)
                            }
                            Image(systemName: showKitIntelligence ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showKitIntelligence {
                        if !report.issues.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(report.issues) { issue in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: issue.severity.symbol)
                                            .font(.system(size: 12))
                                            .foregroundStyle(color(for: issue.severity))
                                            .padding(.top, 2)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(issue.title)
                                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                                .foregroundStyle(Theme.textPrimary)
                                            Text(issue.detail)
                                                .font(.system(size: 11, design: .rounded))
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                }
                            }
                        }

                        if !report.capacityEstimates.isEmpty {
                            if !report.issues.isEmpty {
                                Divider().background(Theme.divider)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                SectionLabel(text: "Estimated Media Capacity")
                                ForEach(report.capacityEstimates) { estimate in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(estimate.cameraName) · \(GearSpecs.formatDecimal(estimate.megapixels, maxFractionDigits: 1)) MP (\(GearSpecs.formatCapacityGB(estimate.totalCardCapacityGB)))")
                                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                                            .foregroundStyle(Theme.textPrimary)
                                        Text("Lossless RAW ~\(estimate.losslessCompressedRAWShots) · Uncompressed ~\(estimate.uncompressedRAWShots) · HEIF ~\(estimate.heifShots) · JPEG ~\(estimate.fineJPEGShots)")
                                            .font(.system(size: 11, design: .rounded).monospacedDigit())
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func color(for severity: GearKitIssueSeverity) -> Color {
        switch severity {
        case .critical: return Theme.danger
        case .warning: return Theme.accent
        case .info: return Theme.textSecondary
        }
    }

    private func filteredEntries(for list: GearPackingList) -> [GearChecklistEntry] {
        switch filter {
        case .all:
            return list.entries
        case .unpacked:
            return list.entries.filter { !$0.isPacked }
        case .essentials:
            return list.entries.filter(\.isEssential)
        }
    }

    private func checklistRow(_ entry: GearChecklistEntry, in listID: UUID) -> some View {
        let specSummary = entry.specs.inlineSummary(for: entry.category)
        return HStack(spacing: 12) {
            Button {
                gearPlanner.togglePacked(entryID: entry.id, in: listID)
            } label: {
                Image(systemName: entry.isPacked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(entry.isPacked ? Theme.success : (entry.isEssential ? Theme.accent : Theme.textSecondary))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(entry.isPacked ? Theme.textSecondary : Theme.textPrimary)
                        .strikethrough(entry.isPacked, color: Theme.textSecondary)
                    if entry.isEssential {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.accent)
                    }
                }
                if !specSummary.isEmpty {
                    Text(specSummary)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(entry.isPacked ? Theme.textSecondary : Theme.accent.opacity(0.9))
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    if entry.totalWeightGrams > 0 {
                        Text(GearPackingList.formattedWeight(entry.totalWeightGrams))
                    }
                    if !entry.notes.isEmpty {
                        Text(entry.notes)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.textSecondary)

                if let linked = gearPlanner.linkedLockerItem(for: entry), linked.isTrackablePowerItem {
                    let status = BatteryChargeStatus(chargePercent: linked.lowestChargePercent)
                    Button {
                        showPowerChargeDashboard = true
                    } label: {
                        Pill(text: linked.chargeSummaryText, tone: status.color)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                gearPlanner.togglePacked(entryID: entry.id, in: listID)
            }

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                Button {
                    var updated = entry
                    updated.quantity = max(1, entry.quantity - 1)
                    gearPlanner.updateEntry(updated, in: listID)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(entry.quantity <= 1)

                Text("\(entry.quantity)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .frame(minWidth: 20)

                Button {
                    var updated = entry
                    updated.quantity = entry.quantity + 1
                    gearPlanner.updateEntry(updated, in: listID)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .contextMenu {
            Button(entry.isPacked ? "Mark Unpacked" : "Mark Packed") {
                gearPlanner.togglePacked(entryID: entry.id, in: listID)
            }
            Button("Edit Item") {
                editingEntry = entry
            }
            Button("Remove", role: .destructive) {
                gearPlanner.deleteEntry(entry.id, from: listID)
            }
        }
    }
}

// MARK: - Sheets

private struct NewPackingListSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    @EnvironmentObject private var motorsport: MotorsportLibrary

    let onCreate: (GearPackingList) -> Void

    @State private var title: String = ""
    @State private var location: String = ""
    @State private var locationLatitude: Double?
    @State private var locationLongitude: Double?
    @State private var timeZoneIdentifier: String?
    @State private var showLocationPicker: Bool = false
    @State private var hasShootDate: Bool = true
    @State private var shootDate: Date = Date()
    @State private var linkedEventID: UUID?
    @State private var sourceKind: NewListSourceKind
    @State private var selectedTemplateID: UUID
    @State private var maxWeightKgText: String = ""

    init(initialTemplate: GearKitTemplate?, onCreate: @escaping (GearPackingList) -> Void) {
        self.onCreate = onCreate
        let defaultTemplate = initialTemplate ?? GearKitTemplate.builtInTemplates[0]
        _selectedTemplateID = State(initialValue: defaultTemplate.id)
        _sourceKind = State(initialValue: .template)
        if let initialTemplate {
            _title = State(initialValue: initialTemplate.name)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Shoot Details") {
                    TextField("Checklist title", text: $title)
                    TextField("Location / track (optional)", text: $location)
                    Button {
                        showLocationPicker = true
                    } label: {
                        HStack {
                            Label(locationLatitude == nil ? "Pick Circuit Preset / Map Spot" : "Change Map Coordinates", systemImage: "mappin.and.ellipse")
                            Spacer()
                            if let lat = locationLatitude, let lon = locationLongitude {
                                Text(String(format: "%.3f, %.3f", lat, lon))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if locationLatitude != nil {
                        Button("Clear Map Coordinates", role: .destructive) {
                            locationLatitude = nil
                            locationLongitude = nil
                            timeZoneIdentifier = nil
                        }
                    }
                    Toggle("Include shoot date", isOn: $hasShootDate)
                    if hasShootDate {
                        DatePicker("Shoot date", selection: $shootDate, displayedComponents: .date)
                    }
                    TextField("Carry-on weight limit in kg (optional)", text: $maxWeightKgText)
                        .keyboardType(.decimalPad)
                }

                if !motorsport.events.isEmpty {
                    Section("Motorsport Event Link") {
                        Picker("Link event", selection: $linkedEventID) {
                            Text("None").tag(Optional<UUID>.none)
                            ForEach(motorsport.events) { event in
                                Text("\(event.name) · \(event.dateSummary)").tag(Optional(event.id))
                            }
                        }
                        .onChange(of: linkedEventID) { _, eventID in
                            guard let eventID,
                                  let event = motorsport.events.first(where: { $0.id == eventID }) else { return }
                            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                title = event.name
                            }
                            if location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                location = event.track
                            }
                            if locationLatitude == nil {
                                if let coord = event.coordinate {
                                    locationLatitude = coord.latitude
                                    locationLongitude = coord.longitude
                                    timeZoneIdentifier = event.timeZoneIdentifier
                                } else if let preset = RaceCircuitDatabase.match(trackName: event.track) {
                                    locationLatitude = preset.latitude
                                    locationLongitude = preset.longitude
                                    timeZoneIdentifier = preset.timeZoneIdentifier
                                }
                            }
                            shootDate = event.date
                            hasShootDate = true
                        }
                    }
                }

                Section("Starting Gear") {
                    Picker("Start from", selection: $sourceKind) {
                        ForEach(NewListSourceKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    if sourceKind == .template {
                        Picker("Template", selection: $selectedTemplateID) {
                            ForEach(gearPlanner.allTemplates) { template in
                                Text("\(template.name) (\(template.entries.count))").tag(template.id)
                            }
                        }
                    }
                }
            }
            .navigationTitle("New Packing List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let template = sourceKind == .template
                            ? gearPlanner.allTemplates.first(where: { $0.id == selectedTemplateID })
                            : nil
                        let maxGrams = Double(maxWeightKgText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines))
                            .flatMap { $0 > 0 ? Int(($0 * 1000).rounded()) : nil }
                        let list = gearPlanner.createList(
                            title: title,
                            shootDate: hasShootDate ? shootDate : nil,
                            location: location,
                            linkedMotorsportEventID: linkedEventID,
                            fromTemplate: template,
                            includeAllInventory: sourceKind == .allLocker || sourceKind == .essentialLocker,
                            essentialsOnly: sourceKind == .essentialLocker,
                            maxBagWeightGrams: maxGrams,
                            locationLatitude: locationLatitude,
                            locationLongitude: locationLongitude,
                            timeZoneIdentifier: timeZoneIdentifier
                        )
                        dismiss()
                        onCreate(list)
                    }
                }
            }
            .sheet(isPresented: $showLocationPicker) {
                ShootLocationPickerSheet(
                    title: "Choose Shoot Location",
                    initialName: location,
                    initialCoordinate: (locationLatitude != nil && locationLongitude != nil)
                        ? CLLocationCoordinate2D(latitude: locationLatitude!, longitude: locationLongitude!)
                        : nil
                ) { selection in
                    location = selection.name
                    locationLatitude = selection.latitude
                    locationLongitude = selection.longitude
                    timeZoneIdentifier = selection.timeZoneIdentifier
                }
            }
        }
    }
}

private struct EditPackingListDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    @EnvironmentObject private var motorsport: MotorsportLibrary

    let list: GearPackingList

    @State private var title: String
    @State private var location: String
    @State private var locationLatitude: Double?
    @State private var locationLongitude: Double?
    @State private var timeZoneIdentifier: String?
    @State private var showLocationPicker: Bool = false
    @State private var hasShootDate: Bool
    @State private var shootDate: Date
    @State private var linkedEventID: UUID?
    @State private var notes: String
    @State private var maxWeightKgText: String

    init(list: GearPackingList) {
        self.list = list
        _title = State(initialValue: list.title)
        _location = State(initialValue: list.location)
        _locationLatitude = State(initialValue: list.locationLatitude)
        _locationLongitude = State(initialValue: list.locationLongitude)
        _timeZoneIdentifier = State(initialValue: list.timeZoneIdentifier)
        _hasShootDate = State(initialValue: list.shootDate != nil)
        _shootDate = State(initialValue: list.shootDate ?? Date())
        _linkedEventID = State(initialValue: list.linkedMotorsportEventID)
        _notes = State(initialValue: list.notes)
        if let maxGrams = list.maxBagWeightGrams, maxGrams > 0 {
            _maxWeightKgText = State(initialValue: GearSpecs.formatDecimal(Double(maxGrams) / 1000.0, maxFractionDigits: 2))
        } else {
            _maxWeightKgText = State(initialValue: "")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Shoot Details") {
                    TextField("Title", text: $title)
                    TextField("Location", text: $location)
                    Button {
                        showLocationPicker = true
                    } label: {
                        HStack {
                            Label(locationLatitude == nil ? "Pick Circuit Preset / Map Spot" : "Change Map Coordinates", systemImage: "mappin.and.ellipse")
                            Spacer()
                            if let lat = locationLatitude, let lon = locationLongitude {
                                Text(String(format: "%.3f, %.3f", lat, lon))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if locationLatitude != nil {
                        Button("Clear Map Coordinates", role: .destructive) {
                            locationLatitude = nil
                            locationLongitude = nil
                            timeZoneIdentifier = nil
                        }
                    }
                    Toggle("Shoot date", isOn: $hasShootDate)
                    if hasShootDate {
                        DatePicker("Date", selection: $shootDate, displayedComponents: .date)
                    }
                    TextField("Carry-on weight limit in kg (optional)", text: $maxWeightKgText)
                        .keyboardType(.decimalPad)
                }
                if !motorsport.events.isEmpty {
                    Section("Motorsport Event") {
                        Picker("Linked event", selection: $linkedEventID) {
                            Text("None").tag(Optional<UUID>.none)
                            ForEach(motorsport.events) { event in
                                Text(event.name).tag(Optional(event.id))
                            }
                        }
                        .onChange(of: linkedEventID) { _, eventID in
                            guard let eventID,
                                  let event = motorsport.events.first(where: { $0.id == eventID }) else { return }
                            if location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                location = event.track
                            }
                            if locationLatitude == nil {
                                if let coord = event.coordinate {
                                    locationLatitude = coord.latitude
                                    locationLongitude = coord.longitude
                                    timeZoneIdentifier = event.timeZoneIdentifier
                                } else if let preset = RaceCircuitDatabase.match(trackName: event.track) {
                                    locationLatitude = preset.latitude
                                    locationLongitude = preset.longitude
                                    timeZoneIdentifier = preset.timeZoneIdentifier
                                }
                            }
                        }
                    }
                }
                Section("Notes") {
                    TextField("Reminders, accreditation, media vest pickup…", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("Edit Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let maxGrams = Double(maxWeightKgText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines))
                            .flatMap { $0 > 0 ? Int(($0 * 1000).rounded()) : nil }
                        gearPlanner.updateListMeta(
                            id: list.id,
                            title: title,
                            shootDate: hasShootDate ? shootDate : nil,
                            location: location,
                            linkedMotorsportEventID: linkedEventID,
                            notes: notes,
                            maxBagWeightGrams: maxGrams,
                            locationLatitude: locationLatitude,
                            locationLongitude: locationLongitude,
                            timeZoneIdentifier: timeZoneIdentifier
                        )
                        if list.locationCoordinate != nil && locationLatitude == nil {
                            gearPlanner.updateListLightSettings(
                                id: list.id,
                                location: nil,
                                latitude: nil,
                                longitude: nil,
                                timeZoneIdentifier: nil,
                                aimBearingDegrees: list.defaultAimBearingDegrees
                            )
                        }
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showLocationPicker) {
                ShootLocationPickerSheet(
                    title: "Choose Shoot Location",
                    initialName: location,
                    initialCoordinate: (locationLatitude != nil && locationLongitude != nil)
                        ? CLLocationCoordinate2D(latitude: locationLatitude!, longitude: locationLongitude!)
                        : nil
                ) { selection in
                    location = selection.name
                    locationLatitude = selection.latitude
                    locationLongitude = selection.longitude
                    timeZoneIdentifier = selection.timeZoneIdentifier
                }
            }
        }
    }
}

private struct GearLockerItemEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let item: GearItem?

    private static let supportedCurrencies = ["USD", "EUR", "GBP", "CAD", "AUD", "JPY"]

    @State private var brand: String
    @State private var name: String
    @State private var category: GearCategory
    @State private var defaultQuantity: Int
    @State private var weightText: String
    @State private var notes: String
    @State private var isEssential: Bool
    @State private var catalogID: UUID?
    @State private var specs: GearSpecs
    @State private var serialNumber: String
    @State private var priceText: String
    @State private var currencyCode: String
    @State private var hasPurchaseDate: Bool
    @State private var purchaseDate: Date
    @State private var firmwareVersion: String
    @State private var shutterCountText: String
    @State private var shutterCountUpdatedAt: Date?
    @State private var ratedShutterLifeText: String
    @State private var maintenanceLog: [GearMaintenanceRecord]
    @State private var showDatabasePicker = false
    @State private var showShutterImagePicker = false
    @State private var shutterImportMessage: String?
    @State private var showAddMaintenanceSheet = false

    init(item: GearItem?) {
        self.item = item
        _brand = State(initialValue: item?.brand ?? "")
        _name = State(initialValue: item?.name ?? "")
        _category = State(initialValue: item?.category ?? .cameraBody)
        _defaultQuantity = State(initialValue: item?.defaultQuantity ?? 1)
        _weightText = State(initialValue: item?.weightGrams.map(String.init) ?? "")
        _notes = State(initialValue: item?.notes ?? "")
        _isEssential = State(initialValue: item?.isEssential ?? false)
        _catalogID = State(initialValue: item?.catalogID)
        _specs = State(initialValue: item?.specs ?? GearSpecs())
        _serialNumber = State(initialValue: item?.serialNumber ?? "")
        _priceText = State(initialValue: item?.purchasePrice.map { String(format: "%.2f", $0) } ?? "")
        _currencyCode = State(initialValue: item?.currencyCode ?? "USD")
        _hasPurchaseDate = State(initialValue: item?.purchaseDate != nil)
        _purchaseDate = State(initialValue: item?.purchaseDate ?? Date())
        _firmwareVersion = State(initialValue: item?.firmwareVersion ?? "")
        _shutterCountText = State(initialValue: item?.shutterCount.map(String.init) ?? "")
        _shutterCountUpdatedAt = State(initialValue: item?.shutterCountUpdatedAt)
        _ratedShutterLifeText = State(initialValue: item?.ratedShutterLife.map(String.init) ?? "")
        _maintenanceLog = State(initialValue: item?.maintenanceLog ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showDatabasePicker = true
                    } label: {
                        Label("Fill from Gear Database", systemImage: "tray.full")
                            .foregroundStyle(Theme.accent)
                    }
                }

                Section("Gear Item") {
                    TextField("Brand (e.g. Sony, Anker)", text: $brand)
                    TextField("Name (e.g. Sony α1 II, 70-200 GM II)", text: $name)
                    Picker("Category", selection: $category) {
                        ForEach(GearCategory.allCases) { cat in
                            Label(cat.title, systemImage: cat.symbol).tag(cat)
                        }
                    }
                    Stepper("Default quantity: \(defaultQuantity)", value: $defaultQuantity, in: 1...20)
                    TextField("Weight per unit in grams (optional)", text: $weightText)
                        .keyboardType(.numberPad)
                    Toggle("Mark as essential", isOn: $isEssential)
                }

                GearSpecsEditorSection(category: category, specs: $specs)

                Section("Ownership & Insurance (Optional)") {
                    TextField("Serial number", text: $serialNumber)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    HStack {
                        TextField("Unit value / price", text: $priceText)
                            .keyboardType(.decimalPad)
                        Picker("Currency", selection: $currencyCode) {
                            ForEach(Self.supportedCurrencies, id: \.self) { code in
                                Text(code).tag(code)
                            }
                        }
                        .labelsHidden()
                    }
                    Toggle("Record purchase date", isOn: $hasPurchaseDate)
                    if hasPurchaseDate {
                        DatePicker("Purchase date", selection: $purchaseDate, displayedComponents: .date)
                    }
                }

                Section("Firmware & Shutter Health") {
                    TextField("Firmware version (e.g. v3.01)", text: $firmwareVersion)
                        .autocorrectionDisabled()
                    if category == .cameraBody || !shutterCountText.isEmpty || !ratedShutterLifeText.isEmpty {
                        TextField("Shutter count (optional)", text: $shutterCountText)
                            .keyboardType(.numberPad)
                        TextField("Rated shutter life (e.g. 500000)", text: $ratedShutterLifeText)
                            .keyboardType(.numberPad)
                        Button {
                            showShutterImagePicker = true
                        } label: {
                            Label("Read Shutter Count from RAW / JPG", systemImage: "camera.metering.spot")
                                .foregroundStyle(Theme.accent)
                        }
                        if let shutterImportMessage {
                            Text(shutterImportMessage)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }

                Section {
                    if maintenanceLog.isEmpty {
                        Text("No service records logged.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(maintenanceLog) { record in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(record.kind.title)
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    Spacer()
                                    Text(record.date.formatted(date: .abbreviated, time: .omitted))
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                if !record.summary.isEmpty {
                                    Text(record.summary)
                                        .font(.system(size: 12, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                if let due = record.nextServiceDueDate {
                                    Text("Next due: \(due.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .foregroundStyle(due < Date() ? Theme.danger : Theme.accent)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .onDelete { offsets in
                            maintenanceLog.remove(atOffsets: offsets)
                        }
                    }
                    Button {
                        showAddMaintenanceSheet = true
                    } label: {
                        Label("Log Maintenance / Service", systemImage: "wrench.and.screwdriver")
                            .foregroundStyle(Theme.accent)
                    }
                } header: {
                    Text("Maintenance & Service Log")
                }

                Section("Notes") {
                    TextField("Battery slot, rain hood, mount note…", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
                if let item {
                    Section {
                        Button("Delete from Gear Locker", role: .destructive) {
                            gearPlanner.deleteInventoryItem(id: item.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(item == nil ? "Add Gear" : "Edit Gear")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let weight = Int(weightText.trimmingCharacters(in: .whitespacesAndNewlines))
                        let price = Double(priceText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines))
                        let parsedShutter = Int(shutterCountText.trimmingCharacters(in: .whitespacesAndNewlines))
                        let parsedRated = Int(ratedShutterLifeText.trimmingCharacters(in: .whitespacesAndNewlines))
                        let resolvedUpdatedAt: Date?
                        if let parsedShutter, parsedShutter > 0 {
                            resolvedUpdatedAt = parsedShutter == item?.shutterCount
                                ? (item?.shutterCountUpdatedAt ?? shutterCountUpdatedAt ?? Date())
                                : (shutterCountUpdatedAt ?? Date())
                        } else {
                            resolvedUpdatedAt = nil
                        }
                        let updated = GearItem(
                            id: item?.id ?? UUID(),
                            name: name,
                            category: category,
                            defaultQuantity: defaultQuantity,
                            weightGrams: weight,
                            notes: notes,
                            isEssential: isEssential,
                            brand: brand,
                            catalogID: catalogID,
                            specs: specs,
                            serialNumber: serialNumber,
                            purchaseDate: hasPurchaseDate ? purchaseDate : nil,
                            purchasePrice: price,
                            currencyCode: currencyCode,
                            batteryUnits: item?.batteryUnits ?? [],
                            firmwareVersion: firmwareVersion,
                            shutterCount: parsedShutter,
                            shutterCountUpdatedAt: resolvedUpdatedAt,
                            ratedShutterLife: parsedRated,
                            maintenanceLog: maintenanceLog
                        )
                        gearPlanner.upsertInventoryItem(updated)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showDatabasePicker) {
                GearDatabasePickerSheet(initialCategory: category) { picked in
                    brand = picked.brand
                    name = picked.name
                    category = picked.category
                    defaultQuantity = picked.defaultQuantity
                    weightText = picked.weightGrams.map(String.init) ?? ""
                    notes = picked.notes
                    catalogID = picked.id
                    specs = picked.specs
                    if ratedShutterLifeText.isEmpty,
                       let suggestedLife = SonyShutterCountReader.defaultRatedShutterLife(for: picked.modelCode) {
                        ratedShutterLifeText = String(suggestedLife)
                    }
                }
            }
            .sheet(isPresented: $showShutterImagePicker) {
                DocumentPicker(
                    multiple: false,
                    onPick: { urls in
                        showShutterImagePicker = false
                        if let first = urls.first {
                            readShutterFromPickedFile(first)
                        }
                    },
                    onCancel: {
                        showShutterImagePicker = false
                    }
                )
            }
            .sheet(isPresented: $showAddMaintenanceSheet) {
                GearMaintenanceRecordSheet(
                    currentShutterCount: Int(shutterCountText.trimmingCharacters(in: .whitespacesAndNewlines))
                ) { newRecord in
                    maintenanceLog.insert(newRecord, at: 0)
                    maintenanceLog.sort { $0.date > $1.date }
                }
            }
        }
    }

    private func readShutterFromPickedFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let reading = SonyShutterCountReader.read(from: url) else {
            shutterImportMessage = "No EXIF or MakerNote shutter count found in \(url.lastPathComponent)."
            return
        }
        if serialNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let serial = reading.serialNumber, !serial.isEmpty {
            serialNumber = serial
        }
        if ratedShutterLifeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let rated = SonyShutterCountReader.defaultRatedShutterLife(for: reading.cameraModel) {
            ratedShutterLifeText = String(rated)
        }
        if let count = reading.shutterCount {
            shutterCountText = String(count)
            shutterCountUpdatedAt = Date()
            let modelLabel = reading.cameraModel ?? "Camera"
            let tagLabel = reading.sourceTag.map { " (\($0))" } ?? ""
            shutterImportMessage = "Read \(count.formatted()) actuations from \(modelLabel)\(tagLabel)."
        } else {
            shutterImportMessage = "Read camera info (\(reading.cameraModel ?? "Unknown")), but no mechanical shutter tag was present (electronic-only or unsupported format)."
        }
    }
}

private struct GearMaintenanceRecordSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currentShutterCount: Int?
    let onSave: (GearMaintenanceRecord) -> Void

    @State private var kind: GearMaintenanceKind = .sensorClean
    @State private var date = Date()
    @State private var summary = ""
    @State private var hasNextDueDate = false
    @State private var nextDueDate = Calendar.current.date(byAdding: .month, value: 6, to: Date()) ?? Date()

    var body: some View {
        NavigationStack {
            Form {
                Section("Service Details") {
                    Picker("Service Type", selection: $kind) {
                        ForEach(GearMaintenanceKind.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    DatePicker("Service Date", selection: $date, displayedComponents: .date)
                    TextField("Notes (e.g. Sony Pro Support wet clean)", text: $summary, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("Next Service Reminder") {
                    Toggle("Set next due date", isOn: $hasNextDueDate)
                    if hasNextDueDate {
                        DatePicker("Next Due", selection: $nextDueDate, displayedComponents: .date)
                    }
                }
            }
            .navigationTitle("Log Maintenance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let record = GearMaintenanceRecord(
                            date: date,
                            kind: kind,
                            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
                            nextServiceDueDate: hasNextDueDate ? nextDueDate : nil,
                            shutterCountAtService: currentShutterCount
                        )
                        onSave(record)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct GearChecklistEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let listID: UUID
    let existing: GearChecklistEntry?

    @State private var brand: String
    @State private var name: String
    @State private var category: GearCategory
    @State private var quantity: Int
    @State private var weightText: String
    @State private var notes: String
    @State private var isEssential: Bool
    @State private var specs: GearSpecs
    @State private var alsoSaveToLocker = false
    @State private var selectedCatalogID: UUID?
    @State private var showDatabasePicker = false

    init(listID: UUID, existing: GearChecklistEntry?) {
        self.listID = listID
        self.existing = existing
        _brand = State(initialValue: existing?.brand ?? "")
        _name = State(initialValue: existing?.name ?? "")
        _category = State(initialValue: existing?.category ?? .accessories)
        _quantity = State(initialValue: existing?.quantity ?? 1)
        _weightText = State(initialValue: existing?.weightGrams.map(String.init) ?? "")
        _notes = State(initialValue: existing?.notes ?? "")
        _isEssential = State(initialValue: existing?.isEssential ?? false)
        _specs = State(initialValue: existing?.specs ?? GearSpecs())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showDatabasePicker = true
                    } label: {
                        Label("Fill from Gear Database", systemImage: "tray.full")
                            .foregroundStyle(Theme.accent)
                    }
                }

                Section("Checklist Item") {
                    TextField("Brand (optional)", text: $brand)
                    TextField("Item name", text: $name)
                    Picker("Category", selection: $category) {
                        ForEach(GearCategory.allCases) { cat in
                            Label(cat.title, systemImage: cat.symbol).tag(cat)
                        }
                    }
                    Stepper("Quantity: \(quantity)", value: $quantity, in: 1...20)
                    TextField("Weight per unit in grams (optional)", text: $weightText)
                        .keyboardType(.numberPad)
                    Toggle("Essential item", isOn: $isEssential)
                }

                GearSpecsEditorSection(category: category, specs: $specs)

                Section("Notes") {
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
                if existing == nil {
                    Section {
                        Toggle("Also save to Gear Locker", isOn: $alsoSaveToLocker)
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add Checklist Item" : "Edit Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let weight = Int(weightText.trimmingCharacters(in: .whitespacesAndNewlines))
                        if var existing {
                            existing.brand = brand
                            existing.name = name
                            existing.category = category
                            existing.quantity = quantity
                            existing.weightGrams = weight
                            existing.notes = notes
                            existing.isEssential = isEssential
                            existing.specs = specs
                            gearPlanner.updateEntry(existing, in: listID)
                        } else {
                            var gearItemID: UUID?
                            if alsoSaveToLocker {
                                let lockerItem = GearItem(
                                    name: name,
                                    category: category,
                                    defaultQuantity: quantity,
                                    weightGrams: weight,
                                    notes: notes,
                                    isEssential: isEssential,
                                    brand: brand,
                                    catalogID: selectedCatalogID,
                                    specs: specs
                                )
                                gearPlanner.upsertInventoryItem(lockerItem)
                                gearItemID = lockerItem.id
                            }
                            let entry = GearChecklistEntry(
                                gearItemID: gearItemID,
                                name: name,
                                category: category,
                                quantity: quantity,
                                weightGrams: weight,
                                notes: notes,
                                isEssential: isEssential,
                                isPacked: false,
                                brand: brand,
                                specs: specs
                            )
                            gearPlanner.addEntry(entry, to: listID)
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showDatabasePicker) {
                GearDatabasePickerSheet(initialCategory: category) { picked in
                    brand = picked.brand
                    name = picked.name
                    category = picked.category
                    quantity = picked.defaultQuantity
                    weightText = picked.weightGrams.map(String.init) ?? ""
                    notes = picked.notes
                    specs = picked.specs
                    selectedCatalogID = picked.id
                }
            }
        }
    }
}

private struct AddFromLockerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let list: GearPackingList
    @State private var selectedIDs: Set<UUID> = []

    private var alreadyInList: Set<UUID> {
        Set(list.entries.compactMap(\.gearItemID))
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(GearCategory.allCases) { category in
                    let items = gearPlanner.inventory.filter { $0.category == category }
                    if !items.isEmpty {
                        Section(category.title) {
                            ForEach(items) { item in
                                let existing = alreadyInList.contains(item.id)
                                let checked = existing || selectedIDs.contains(item.id)
                                let specSummary = item.specs.inlineSummary(for: item.category)
                                Button {
                                    guard !existing else { return }
                                    if selectedIDs.contains(item.id) {
                                        selectedIDs.remove(item.id)
                                    } else {
                                        selectedIDs.insert(item.id)
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(existing ? Theme.textSecondary : (checked ? Theme.accent : Theme.textSecondary))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .foregroundStyle(existing ? Theme.textSecondary : Theme.textPrimary)
                                            if existing {
                                                Text("Already in checklist")
                                                    .font(.system(size: 11, design: .rounded))
                                                    .foregroundStyle(Theme.textSecondary)
                                            } else if !specSummary.isEmpty {
                                                Text(specSummary)
                                                    .font(.system(size: 11, design: .rounded))
                                                    .foregroundStyle(Theme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        if item.defaultQuantity > 1 {
                                            Text("×\(item.defaultQuantity)")
                                                .font(.system(size: 12, design: .rounded))
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                }
                                .disabled(existing)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add from Gear Locker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add (\(selectedIDs.count))") {
                        gearPlanner.addInventoryItems(selectedIDs, to: list.id)
                        dismiss()
                    }
                    .disabled(selectedIDs.isEmpty)
                }
            }
        }
    }
}
