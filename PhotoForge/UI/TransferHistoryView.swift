import SwiftUI

private enum TransferHistoryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case verified = "Verified"
    case withErrors = "With Errors"

    var id: String { rawValue }
}

struct TransferHistoryView: View {
    @ObservedObject private var history = TransferHistoryStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var filter: TransferHistoryFilter = .all
    @State private var exportURL: URL?
    @State private var showExporter = false
    @State private var showClearConfirmation = false
    @State private var errorMessage: String?

    private var filteredEntries: [TransferHistoryEntry] {
        switch filter {
        case .all:
            return history.entries
        case .verified:
            return history.entries.filter { $0.sha256Verified && $0.filesFailed == 0 && !$0.cancelled }
        case .withErrors:
            return history.entries.filter { $0.filesFailed > 0 || $0.errorSummary != nil }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Filter", selection: $filter) {
                        ForEach(TransferHistoryFilter.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Theme.surface)
                }

                if filteredEntries.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("No Transfer Records", systemImage: "clock.arrow.circlepath")
                        } description: {
                            Text(filter == .all
                                 ? "Completed backups, moves, and Motorsport dual-backups will appear here."
                                 : "No transfer records match this filter.")
                        }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Theme.surface)
                    }
                } else {
                    Section {
                        ForEach(filteredEntries) { entry in
                            TransferHistoryRow(entry: entry)
                                .listRowBackground(Theme.surface)
                        }
                    } header: {
                        SectionLabel(text: "Recent Transfers (\(filteredEntries.count))")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Transfer History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            exportCSV()
                        } label: {
                            Label("Export CSV", systemImage: "tablecells")
                        }
                        .disabled(history.entries.isEmpty)

                        Button {
                            exportJSON()
                        } label: {
                            Label("Export JSON", systemImage: "curlybraces")
                        }
                        .disabled(history.entries.isEmpty)

                        Divider()

                        Button(role: .destructive) {
                            showClearConfirmation = true
                        } label: {
                            Label("Clear History", systemImage: "trash")
                        }
                        .disabled(history.entries.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("Clear transfer history?",
                                isPresented: $showClearConfirmation,
                                titleVisibility: .visible) {
                Button("Clear All Records", role: .destructive) {
                    history.clear()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This clears the local audit log of past transfers. Backed-up files are not affected.")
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
            .alert("Export Error",
                   isPresented: Binding(get: { errorMessage != nil },
                                        set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func exportCSV() {
        do {
            let csv = history.exportCSV()
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-Transfer-History-\(UUID().uuidString.prefix(6)).csv")
            try Data(csv.utf8).write(to: url, options: .atomic)
            exportURL = url
            showExporter = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportJSON() {
        do {
            let data = try history.exportJSON()
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-Transfer-History-\(UUID().uuidString.prefix(6)).json")
            try data.write(to: url, options: .atomic)
            exportURL = url
            showExporter = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TransferHistoryRow: View {
    let entry: TransferHistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(entry.kind.title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(entry.finishedAt.shortString)
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }

            Text(routeText)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)

            if let presetName = entry.presetName, !presetName.isEmpty {
                Text("Preset: \(presetName)")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.accent)
            }

            HStack(spacing: 6) {
                Text("\(entry.filesTransferred) file\(entry.filesTransferred == 1 ? "" : "s") · \(entry.bytesTransferred.byteString)")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
            }

            HStack(spacing: 6) {
                if entry.sha256Verified {
                    Pill(text: "SHA-256 Verified", tone: Theme.success)
                }
                if entry.kind == .dualBackup || entry.kind == .motorsportDualBackup {
                    Pill(text: "Dual Copy", tone: Theme.accent)
                }
                if entry.cancelled {
                    Pill(text: "Cancelled", tone: Theme.textSecondary)
                }
                if entry.filesFailed > 0 {
                    Pill(text: "\(entry.filesFailed) Failed", tone: Theme.danger)
                }
            }

            if let errorSummary = entry.errorSummary, !errorSummary.isEmpty {
                Text(errorSummary)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.danger)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }

    private var routeText: String {
        if let secondary = entry.secondaryDestinationTitle, !secondary.isEmpty {
            return "\(entry.sourceTitle) → \(entry.destinationTitle) + \(secondary)"
        }
        return "\(entry.sourceTitle) → \(entry.destinationTitle)"
    }
}
