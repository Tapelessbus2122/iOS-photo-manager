import SwiftUI

private enum CoverageFilterTab: String, CaseIterable, Identifiable {
    case all = "All"
    case missing = "Missing"
    case needsKeeper = "Needs 4★+"
    case covered = "Covered"
    case withdrawn = "DNS"

    var id: String { rawValue }
}

struct MotorsportGridCoverageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary

    let onSelectCarNumber: (String) -> Void

    @State private var allSessionsInEvent = true
    @State private var statusFilter: CoverageFilterTab = .all
    @State private var selectedClass = "All Classes"
    @State private var searchText = ""
    @State private var cachedSummary = EventCoverageSummary(entries: [], unrosteredCarNumbers: [])

    private var summary: EventCoverageSummary {
        cachedSummary
    }

    private var coverageRefreshKey: String {
        let eventID = library.selectedEventID?.uuidString ?? ""
        let sessionID = library.selectedSessionID?.uuidString ?? ""
        return "\(eventID)|\(sessionID)|\(allSessionsInEvent)|\(library.photos.count)|\(library.currentRoster.count)"
    }

    private var filteredEntries: [EntryCarCoverage] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return summary.entries.filter { item in
            if selectedClass != "All Classes" && item.entry.carClass != selectedClass {
                return false
            }
            switch statusFilter {
            case .all:
                break
            case .missing:
                guard item.status == .missing else { return false }
            case .needsKeeper:
                guard item.status == .needsKeeper else { return false }
            case .covered:
                guard item.status == .covered else { return false }
            case .withdrawn:
                guard item.status == .withdrawn else { return false }
            }
            guard query.isEmpty else {
                return item.entry.carNumber.localizedCaseInsensitiveContains(query)
                    || item.entry.driver.localizedCaseInsensitiveContains(query)
                    || item.entry.carClass.localizedCaseInsensitiveContains(query)
                    || item.entry.team.localizedCaseInsensitiveContains(query)
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let event = library.selectedEvent {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            if !event.sessions.isEmpty {
                                Picker("Scope", selection: $allSessionsInEvent) {
                                    Text("All Event Sessions").tag(true)
                                    Text("Current Session").tag(false)
                                }
                                .pickerStyle(.segmented)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Grid Shot Coverage")
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    Text("\(summary.photographedActiveCount)/\(summary.activeEntries.count) active cars")
                                        .font(.system(size: 12, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Theme.accent)
                                }
                                ProgressView(value: summary.coverageFraction)
                                    .tint(Theme.accent)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Keeper Coverage (4★+)")
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    Text("\(summary.coveredCount)/\(summary.activeEntries.count) active cars")
                                        .font(.system(size: 12, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Theme.success)
                                }
                                ProgressView(value: summary.keeperCoverageFraction)
                                    .tint(Theme.success)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    Pill(text: "\(summary.missingCount) Missing", tone: summary.missingCount > 0 ? Theme.danger : Theme.textSecondary)
                                    Pill(text: "\(summary.needsKeeperCount) Needs 4★+", tone: Theme.accent)
                                    Pill(text: "\(summary.coveredCount) Covered", tone: Theme.success)
                                    if summary.withdrawnCount > 0 {
                                        Pill(text: "\(summary.withdrawnCount) DNS")
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    } header: {
                        SectionLabel(text: event.name)
                    }
                }

                if library.currentRoster.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No Entry List Loaded",
                            systemImage: "list.bullet.rectangle",
                            description: Text("Import or add entries in Entry List to track per-car coverage across sessions.")
                        )
                    }
                } else {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(CoverageFilterTab.allCases) { tab in
                                    Button {
                                        statusFilter = tab
                                    } label: {
                                        Text(tab.rawValue)
                                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(statusFilter == tab ? Theme.accentSoft : Theme.surfaceRaised))
                                            .foregroundStyle(statusFilter == tab ? Theme.accent : Theme.textSecondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if !summary.classes.isEmpty {
                            Picker("Class", selection: $selectedClass) {
                                Text("All Classes").tag("All Classes")
                                ForEach(summary.classes, id: \.self) { carClass in
                                    Text(carClass).tag(carClass)
                                }
                            }
                        }
                    }

                    Section {
                        if filteredEntries.isEmpty {
                            Text("No cars match the selected coverage filter.")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        } else {
                            ForEach(filteredEntries) { item in
                                coverageRow(item)
                            }
                        }
                    } header: {
                        SectionLabel(text: "Cars (\(filteredEntries.count))")
                    } footer: {
                        Text("Tap a covered car to filter the session by its car number. Swipe a car to mark DNS / Withdrawn.")
                    }
                }

                if !summary.unrosteredCarNumbers.isEmpty {
                    Section {
                        ForEach(summary.unrosteredCarNumbers, id: \.self) { carNumber in
                            HStack {
                                Text("#\(carNumber)")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Button {
                                    try? library.upsertRosterEntry(MotorsportRosterEntry(carNumber: carNumber))
                                } label: {
                                    Label("Add to Roster", systemImage: "plus.circle")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                }
                                .buttonStyle(.bordered)
                                .tint(Theme.accent)
                            }
                        }
                    } header: {
                        SectionLabel(text: "Unrostered Cars Tagged (\(summary.unrosteredCarNumbers.count))")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .searchable(text: $searchText, prompt: "Filter car #, driver, class, team")
            .navigationTitle("Grid Coverage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: coverageRefreshKey) {
                cachedSummary = library.entryCoverage(allSessionsInEvent: allSessionsInEvent)
            }
        }
    }

    @ViewBuilder
    private func coverageRow(_ item: EntryCarCoverage) -> some View {
        let canJump = item.photoCount > 0
        Button {
            if canJump {
                onSelectCarNumber(item.entry.carNumber)
                dismiss()
            }
        } label: {
            HStack(spacing: 12) {
                Text("#\(item.entry.carNumber)")
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.black.opacity(0.86))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(badgeColor(for: item.status)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.entry.driver.isEmpty ? "Car #\(item.entry.carNumber)" : item.entry.driver)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(item.entry.isWithdrawn ? Theme.textSecondary : Theme.textPrimary)
                            .strikethrough(item.entry.isWithdrawn, color: Theme.textSecondary)
                            .lineLimit(1)
                    }
                    if !item.entry.displaySummary.isEmpty {
                        Text(item.entry.displaySummary)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    switch item.status {
                    case .withdrawn:
                        Pill(text: "DNS", tone: Theme.textSecondary)
                    case .missing:
                        Pill(text: "0 shots", tone: Theme.danger)
                    case .needsKeeper:
                        Pill(text: "\(item.photoCount) shot\(item.photoCount == 1 ? "" : "s") · best \(item.bestRating)★", tone: Theme.accent)
                    case .covered:
                        Pill(text: "\(item.photoCount) · \(item.keeperCount)★+", tone: Theme.success)
                    }
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button {
                try? library.setRosterEntryWithdrawn(!item.entry.isWithdrawn, id: item.entry.id)
            } label: {
                Label(item.entry.isWithdrawn ? "Restore" : "DNS",
                      systemImage: item.entry.isWithdrawn ? "checkmark.circle" : "nosign")
            }
            .tint(item.entry.isWithdrawn ? Theme.success : .orange)
        }
    }

    private func badgeColor(for status: EntryCoverageStatus) -> Color {
        switch status {
        case .covered: return Theme.success
        case .needsKeeper: return Theme.accent
        case .missing: return Theme.danger
        case .withdrawn: return Theme.textSecondary
        }
    }
}

struct MotorsportGearStatsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    @State private var scope: MotorsportAnalyticsScope = .currentSession
    @State private var analytics: MotorsportGearAnalytics?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Scope", selection: $scope) {
                        ForEach(MotorsportAnalyticsScope.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().tint(Theme.accent)
                            Text("Reading EXIF gear telemetry…")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                } else if let analytics {
                    if analytics.totalPhotos == 0 {
                        Section {
                            ContentUnavailableView(
                                "No Photos in Scope",
                                systemImage: "camera.metering.none",
                                description: Text("Import photos into this scope to view EXIF body, lens, and focal length statistics.")
                            )
                        }
                    } else {
                        Section {
                            HStack {
                                Text("Photos analyzed")
                                    .font(.system(size: 13, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Text("\(analytics.totalPhotos)")
                                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.accent)
                            }
                        }

                        if !analytics.cameras.isEmpty {
                            usageSection(title: "Camera Bodies", buckets: analytics.cameras, total: analytics.totalPhotos)
                        }
                        if !analytics.lenses.isEmpty {
                            usageSection(title: "Lenses", buckets: analytics.lenses, total: analytics.totalPhotos)
                        }
                        if !analytics.focalLengthRanges.isEmpty {
                            usageSection(title: "Focal Length Distribution", buckets: analytics.focalLengthRanges, total: analytics.totalPhotos)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Gear Usage Stats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: scope) {
                isLoading = true
                analytics = await library.gearAnalytics(scope: scope, lockerItems: gearPlanner.inventory)
                isLoading = false
            }
        }
    }

    private func usageSection(title: String, buckets: [GearUsageBucket], total: Int) -> some View {
        Section {
            ForEach(buckets) { bucket in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(bucket.label)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(2)
                        Spacer()
                        if bucket.matchedLockerItemName != nil {
                            Pill(text: "In Locker", tone: Theme.success)
                        }
                    }

                    ProgressView(value: Double(bucket.totalShots), total: Double(max(1, total)))
                        .tint(Theme.accent)

                    HStack(spacing: 8) {
                        Text("\(bucket.totalShots) shot\(bucket.totalShots == 1 ? "" : "s")")
                        if bucket.keeperShots > 0 {
                            Text("· \(bucket.keeperShots) 4★+ (\(Int((bucket.keeperRate * 100).rounded()))%)")
                                .foregroundStyle(Theme.success)
                        }
                    }
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 3)
            }
        } header: {
            SectionLabel(text: title)
        }
    }
}
