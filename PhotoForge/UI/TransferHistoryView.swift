import SwiftUI

private enum TransferHistoryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case verified = "Verified"
    case withErrors = "With Errors"

    var id: String { rawValue }
}

private struct PendingManifestVerification: Identifiable {
    let id = UUID()
    let title: String
    let entries: [OffloadManifestEntry]
    let defaultLocation: StorageLocation
    let defaultPath: String
}

struct TransferHistoryView: View {
    @ObservedObject private var history = TransferHistoryStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var filter: TransferHistoryFilter = .all
    @State private var exportURL: URL?
    @State private var showExporter = false
    @State private var showClearConfirmation = false
    @State private var showExternalManifestPicker = false
    @State private var pendingVerification: PendingManifestVerification?
    @State private var verifyProgress: (done: Int, total: Int, current: String)?
    @State private var verifyReport: OffloadManifestVerifier.Report?
    @State private var verifyTask: Task<Void, Never>?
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
                            TransferHistoryRow(
                                entry: entry,
                                onExportMHL: { manifestID in
                                    exportManifest(id: manifestID, asCSV: false)
                                },
                                onExportCSV: { manifestID in
                                    exportManifest(id: manifestID, asCSV: true)
                                },
                                onVerifyManifest: { manifestID in
                                    verifyStoredManifest(id: manifestID)
                                }
                            )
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
                            showExternalManifestPicker = true
                        } label: {
                            Label("Verify External .mhl / .csv…", systemImage: "checkmark.shield")
                        }

                        Divider()

                        Button {
                            exportCSV()
                        } label: {
                            Label("Export History CSV", systemImage: "tablecells")
                        }
                        .disabled(history.entries.isEmpty)

                        Button {
                            exportJSON()
                        } label: {
                            Label("Export History JSON", systemImage: "curlybraces")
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
            .overlay {
                if let progress = verifyProgress {
                    ZStack {
                        Color.black.opacity(0.45).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(Theme.accent)
                            Text("Verifying Checksums (\(min(progress.done + 1, max(progress.total, 1)))/\(progress.total))")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Text(progress.current)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                            Button("Cancel", role: .cancel) {
                                verifyTask?.cancel()
                                verifyTask = nil
                                verifyProgress = nil
                            }
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                        }
                        .padding(20)
                        .frame(maxWidth: 300)
                        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 16))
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
            .sheet(isPresented: $showExternalManifestPicker) {
                DocumentPicker(
                    multiple: false,
                    onPick: { urls in
                        showExternalManifestPicker = false
                        if let first = urls.first {
                            loadExternalManifest(from: first)
                        }
                    },
                    onCancel: {
                        showExternalManifestPicker = false
                    }
                )
            }
            .sheet(item: $pendingVerification) { request in
                DestinationPicker(
                    initial: request.defaultLocation,
                    initialPath: request.defaultPath,
                    isMove: false,
                    title: "Select Offload Root Folder"
                ) { location, chosenPath in
                    pendingVerification = nil
                    runVerification(
                        entries: request.entries,
                        location: location,
                        rootPath: chosenPath,
                        title: request.title
                    )
                }
            }
            .sheet(item: $verifyReport) { report in
                OffloadManifestVerifySheet(report: report)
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
            .alert("Manifest / Export Error",
                   isPresented: Binding(get: { errorMessage != nil },
                                        set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func loadExternalManifest(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let entries = try OffloadManifestCodec.parse(data: data, fileExtension: url.pathExtension)
            pendingVerification = PendingManifestVerification(
                title: url.lastPathComponent,
                entries: entries,
                defaultLocation: .local,
                defaultPath: "/"
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func verifyStoredManifest(id: UUID) {
        guard let manifest = OffloadManifestStore.shared.load(id: id) else {
            errorMessage = "The stored offload manifest file could not be found."
            return
        }
        if let location = manifest.resolvedStorageLocation(),
           let rootPath = manifest.destinationRootPath {
            runVerification(
                entries: manifest.entries,
                location: location,
                rootPath: rootPath,
                title: "\(manifest.destinationTitle) · \(manifest.sourceTitle)"
            )
        } else {
            pendingVerification = PendingManifestVerification(
                title: "\(manifest.destinationTitle) · \(manifest.sourceTitle)",
                entries: manifest.entries,
                defaultLocation: .local,
                defaultPath: manifest.destinationRootPath ?? "/"
            )
        }
    }

    private func runVerification(
        entries: [OffloadManifestEntry],
        location: StorageLocation,
        rootPath: String,
        title: String
    ) {
        verifyTask?.cancel()
        verifyProgress = (0, entries.count, "Preparing…")
        verifyTask = Task {
            do {
                let report = try await OffloadManifestVerifier.verify(
                    entries: entries,
                    againstRootLocation: location,
                    rootPath: rootPath,
                    manifestTitle: title
                ) { done, total, current in
                    Task { @MainActor in
                        verifyProgress = (done, total, current)
                    }
                }
                await MainActor.run {
                    verifyProgress = nil
                    verifyReport = report
                    verifyTask = nil
                }
            } catch is CancellationError {
                await MainActor.run {
                    verifyProgress = nil
                    verifyTask = nil
                }
            } catch {
                await MainActor.run {
                    verifyProgress = nil
                    verifyTask = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func exportManifest(id: UUID, asCSV: Bool) {
        guard let manifest = OffloadManifestStore.shared.load(id: id) else {
            errorMessage = "The stored offload manifest file could not be found."
            return
        }
        do {
            exportURL = asCSV
                ? try OffloadManifestStore.shared.writeTemporaryCSV(for: manifest)
                : try OffloadManifestStore.shared.writeTemporaryMHL(for: manifest)
            showExporter = true
        } catch {
            errorMessage = error.localizedDescription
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
    let onExportMHL: (UUID) -> Void
    let onExportCSV: (UUID) -> Void
    let onVerifyManifest: (UUID) -> Void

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
                if entry.hasManifest {
                    Pill(text: "MHL / CSV", tone: Theme.accent)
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

                Spacer()

                if entry.hasManifest {
                    Menu {
                        if let primaryID = entry.primaryManifestID {
                            let prefix = entry.secondaryManifestID != nil ? "Primary · " : ""
                            Button {
                                onVerifyManifest(primaryID)
                            } label: {
                                Label("\(prefix)Verify Offload Now", systemImage: "checkmark.shield")
                            }
                            Button {
                                onExportMHL(primaryID)
                            } label: {
                                Label("\(prefix)Export ASC MHL (.mhl)", systemImage: "doc.plaintext")
                            }
                            Button {
                                onExportCSV(primaryID)
                            } label: {
                                Label("\(prefix)Export Checksum CSV", systemImage: "tablecells")
                            }
                        }

                        if let secondaryID = entry.secondaryManifestID {
                            Divider()
                            Button {
                                onVerifyManifest(secondaryID)
                            } label: {
                                Label("Secondary · Verify Offload Now", systemImage: "checkmark.shield")
                            }
                            Button {
                                onExportMHL(secondaryID)
                            } label: {
                                Label("Secondary · Export ASC MHL (.mhl)", systemImage: "doc.plaintext")
                            }
                            Button {
                                onExportCSV(secondaryID)
                            } label: {
                                Label("Secondary · Export Checksum CSV", systemImage: "tablecells")
                            }
                        }
                    } label: {
                        Label("Manifest", systemImage: "doc.text.magnifyingglass")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Theme.surfaceRaised, in: Capsule())
                    }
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

private struct OffloadManifestVerifySheet: View {
    @Environment(\.dismiss) private var dismiss
    let report: OffloadManifestVerifier.Report
    @State private var showIssuesOnly = false

    private var visibleResults: [OffloadManifestVerifier.FileResult] {
        showIssuesOnly
            ? report.fileResults.filter { $0.status != .match }
            : report.fileResults
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: report.isFullyVerified ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(report.isFullyVerified ? Theme.success : Theme.danger)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(report.isFullyVerified
                                 ? "All \(report.matchedCount) Files Verified"
                                 : "\(report.mismatchedCount + report.missingCount) Issue\(report.mismatchedCount + report.missingCount == 1 ? "" : "s") Detected")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Text(report.manifestTitle)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Theme.surface)

                    LabeledContent("Verified against", value: report.verifiedRootTitle)
                        .listRowBackground(Theme.surface)
                    LabeledContent("Matched", value: "\(report.matchedCount) / \(report.totalEntries)")
                        .listRowBackground(Theme.surface)
                    if report.mismatchedCount > 0 {
                        LabeledContent("SHA-256 Mismatches", value: "\(report.mismatchedCount)")
                            .foregroundStyle(Theme.danger)
                            .listRowBackground(Theme.surface)
                    }
                    if report.missingCount > 0 {
                        LabeledContent("Missing Files", value: "\(report.missingCount)")
                            .foregroundStyle(Theme.danger)
                            .listRowBackground(Theme.surface)
                    }
                }

                if report.mismatchedCount + report.missingCount > 0 {
                    Section {
                        Toggle("Show Issues Only", isOn: $showIssuesOnly)
                            .listRowBackground(Theme.surface)
                    }
                }

                Section("Files (\(visibleResults.count))") {
                    ForEach(visibleResults) { result in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(result.relativePath)
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(2)
                                Spacer()
                                switch result.status {
                                case .match:
                                    Pill(text: "OK", tone: Theme.success)
                                case .mismatch:
                                    Pill(text: "Mismatch", tone: Theme.danger)
                                case .missing:
                                    Pill(text: "Missing", tone: Theme.danger)
                                }
                            }
                            Text("Expected: \(result.expectedSHA256.prefix(16))…")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)
                            if let actual = result.actualSHA256, result.status == .mismatch {
                                Text("Actual:   \(actual.prefix(16))…")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Theme.danger)
                            }
                        }
                        .listRowBackground(Theme.surface)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Offload Verification")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
