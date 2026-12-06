import SwiftUI

struct MotorsportEntryListView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary

    @State private var searchText = ""
    @State private var showFileImporter = false
    @State private var pendingImport: MotorsportEntryListImportResult?
    @State private var showMergeOrReplace = false
    @State private var editingEntry: MotorsportRosterEntry?
    @State private var showAddEntry = false
    @State private var confirmClear = false
    @State private var alertMessage: String?

    private var filteredEntries: [MotorsportRosterEntry] {
        let roster = library.currentRoster
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return roster }
        return roster.filter { entry in
            entry.carNumber.localizedCaseInsensitiveContains(query)
                || entry.driver.localizedCaseInsensitiveContains(query)
                || entry.carClass.localizedCaseInsensitiveContains(query)
                || entry.team.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Import CSV or JSON Entry List", systemImage: "doc.badge.plus")
                    }

                    Button {
                        showAddEntry = true
                    } label: {
                        Label("Add Car Manually", systemImage: "plus.circle")
                    }
                } header: {
                    SectionLabel(text: library.selectedEvent?.name ?? "Entry List")
                } footer: {
                    Text("Accepts CSV (car_number, driver, class, team) or JSON arrays with carNumber, driver, class, and team fields.")
                        .font(.system(size: 11, design: .rounded))
                }

                if library.currentRoster.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No entry list loaded",
                            systemImage: "list.bullet.rectangle",
                            description: Text("Import a race weekend entry list to auto-fill driver and class from car numbers during tagging and OCR suggestions.")
                        )
                    }
                } else if filteredEntries.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No matching cars",
                            systemImage: "magnifyingglass",
                            description: Text("Try searching by car number, driver, class, or team.")
                        )
                    }
                } else {
                    Section {
                        ForEach(filteredEntries) { entry in
                            Button {
                                editingEntry = entry
                            } label: {
                                HStack(spacing: 12) {
                                    Text("#\(entry.carNumber)")
                                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Color.black.opacity(0.86))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(entry.isWithdrawn ? Theme.textSecondary : Theme.accent))

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(entry.driver.isEmpty ? "Driver not set" : entry.driver)
                                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                                .foregroundStyle(entry.isWithdrawn || entry.driver.isEmpty ? Theme.textSecondary : Theme.textPrimary)
                                                .strikethrough(entry.isWithdrawn, color: Theme.textSecondary)
                                                .lineLimit(1)
                                            if entry.isWithdrawn {
                                                Pill(text: "DNS", tone: Theme.danger)
                                            }
                                        }

                                        let subtitle = [entry.carClass, entry.team]
                                            .filter { !$0.isEmpty }
                                            .joined(separator: " · ")
                                        if !subtitle.isEmpty {
                                            Text(subtitle)
                                                .font(.system(size: 11, design: .rounded))
                                                .foregroundStyle(Theme.textSecondary)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer()

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    deleteEntry(entry)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                Button {
                                    toggleWithdrawn(entry)
                                } label: {
                                    Label(entry.isWithdrawn ? "Restore" : "DNS",
                                          systemImage: entry.isWithdrawn ? "checkmark.circle" : "nosign")
                                }
                                .tint(entry.isWithdrawn ? Theme.success : .orange)
                            }
                        }
                    } header: {
                        SectionLabel(text: "Cars (\(filteredEntries.count))")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .searchable(text: $searchText, prompt: "Search car #, driver, class, team")
            .navigationTitle("Entry List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if !library.currentRoster.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Clear Entry List")
                    }
                }
            }
            .sheet(isPresented: $showFileImporter) {
                DocumentPicker(multiple: false, onPick: { urls in
                    showFileImporter = false
                    guard let url = urls.first else { return }
                    handlePickedFile(url)
                }, onCancel: {
                    showFileImporter = false
                })
            }
            .sheet(isPresented: $showAddEntry) {
                RosterEntryEditorSheet(entry: nil) { newEntry in
                    saveEntry(newEntry)
                }
            }
            .sheet(item: $editingEntry) { entry in
                RosterEntryEditorSheet(entry: entry) { updatedEntry in
                    saveEntry(updatedEntry)
                }
            }
            .confirmationDialog(
                "Import \(pendingImport?.entries.count ?? 0) cars?",
                isPresented: $showMergeOrReplace,
                titleVisibility: .visible
            ) {
                Button("Merge with Existing") {
                    applyPendingImport(replaceExisting: false)
                }
                Button("Replace Entry List", role: .destructive) {
                    applyPendingImport(replaceExisting: true)
                }
                Button("Cancel", role: .cancel) {
                    pendingImport = nil
                }
            } message: {
                Text("Merge updates matching car numbers and keeps existing entries, or replace clears the current entry list first.")
            }
            .confirmationDialog(
                "Clear entry list?",
                isPresented: $confirmClear,
                titleVisibility: .visible
            ) {
                Button("Clear All Entries", role: .destructive) {
                    do {
                        try library.clearRoster()
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes all \(library.currentRoster.count) cars from this event's entry list. Existing photo tags are kept.")
            }
            .alert("Entry List", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private func handlePickedFile(_ url: URL) {
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let parsed = try MotorsportEntryListParser.parse(url: url)
            if library.currentRoster.isEmpty {
                try library.applyImportedEntryList(parsed, replaceExisting: true)
            } else {
                pendingImport = parsed
                showMergeOrReplace = true
            }
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func applyPendingImport(replaceExisting: Bool) {
        guard let pendingImport else { return }
        self.pendingImport = nil
        do {
            try library.applyImportedEntryList(pendingImport, replaceExisting: replaceExisting)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func saveEntry(_ entry: MotorsportRosterEntry) {
        do {
            try library.upsertRosterEntry(entry)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func toggleWithdrawn(_ entry: MotorsportRosterEntry) {
        do {
            try library.setRosterEntryWithdrawn(!entry.isWithdrawn, id: entry.id)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func deleteEntry(_ entry: MotorsportRosterEntry) {
        do {
            try library.deleteRosterEntry(id: entry.id)
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}

private struct RosterEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var carNumber: String
    @State private var driver: String
    @State private var carClass: String
    @State private var team: String
    @State private var isWithdrawn: Bool

    private let existingID: UUID?
    let onSave: (MotorsportRosterEntry) -> Void

    init(entry: MotorsportRosterEntry?, onSave: @escaping (MotorsportRosterEntry) -> Void) {
        existingID = entry?.id
        _carNumber = State(initialValue: entry?.carNumber ?? "")
        _driver = State(initialValue: entry?.driver ?? "")
        _carClass = State(initialValue: entry?.carClass ?? "")
        _team = State(initialValue: entry?.team ?? "")
        _isWithdrawn = State(initialValue: entry?.isWithdrawn ?? false)
        self.onSave = onSave
    }

    private var cleanedNumber: String {
        MotorsportRosterEntry.cleanDisplayCarNumber(carNumber)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Car") {
                    TextField("Car number (e.g. 42)", text: $carNumber)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    TextField("Driver(s)", text: $driver)
                        .textInputAutocapitalization(.words)
                    TextField("Class (e.g. GT3)", text: $carClass)
                        .textInputAutocapitalization(.characters)
                    TextField("Team / Entrant", text: $team)
                        .textInputAutocapitalization(.words)
                    Toggle("DNS / Withdrawn", isOn: $isWithdrawn)
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(existingID == nil ? "Add Car" : "Edit Car")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let entry = MotorsportRosterEntry(
                            id: existingID ?? UUID(),
                            carNumber: cleanedNumber,
                            driver: driver,
                            team: team,
                            carClass: carClass,
                            isWithdrawn: isWithdrawn
                        )
                        onSave(entry)
                        dismiss()
                    }
                    .disabled(cleanedNumber.isEmpty)
                }
            }
        }
    }
}
