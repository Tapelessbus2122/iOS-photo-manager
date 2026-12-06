import SwiftUI

/// Backs up or moves chosen files and folders from one storage location to a
/// folder on another, transferring only what the destination does not have.
struct BackupView: View {
    @EnvironmentObject private var backup: BackupModel
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var drives: ExternalDriveStore
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var presetStore = BackupPresetStore.shared

    @State private var showDestinationPicker = false
    @State private var showSecondaryDestinationPicker = false
    @State private var showTransferHistory = false
    @State private var confirmMove = false
    @State private var showSavePresetPrompt = false
    @State private var newPresetName = ""

    private let missingListLimit = 200

    private var isMove: Bool { backup.mode == .move }

    var body: some View {
        List {
            presetsSection
            modeSection
            sourceSection
            destinationSection
            actionSection
            missingFilesSection
            failuresSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle(backup.mode.title)
        .tint(appearance.accentColor)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showTransferHistory = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .accessibilityLabel("Transfer history")
            }
            AppSettingsToolbar()
        }
        .sheet(isPresented: $showTransferHistory) {
            TransferHistoryView()
        }
        .sheet(isPresented: $showDestinationPicker) {
            DestinationPicker(initial: backup.destination ?? .local,
                              initialPath: backup.destination == nil ? "/" : backup.destinationPath,
                              isMove: isMove,
                              title: isMove ? "Move To" : "Back Up To") { location, path in
                backup.setDestination(location, path: path)
            }
        }
        .sheet(isPresented: $showSecondaryDestinationPicker) {
            DestinationPicker(initial: backup.secondaryDestination ?? .local,
                              initialPath: backup.secondaryDestination == nil ? "/" : backup.secondaryDestinationPath,
                              isMove: false,
                              title: "Secondary Destination (Dual Copy)") { location, path in
                backup.setSecondaryDestination(location, path: path)
            }
        }
        .alert("Save Backup Preset", isPresented: $showSavePresetPrompt) {
            TextField("Preset name (e.g. Card → Studio NAS)", text: $newPresetName)
            Button("Save") {
                if let preset = backup.makePreset(named: newPresetName) {
                    presetStore.save(preset)
                    backup.activePresetID = preset.id
                }
                newPresetName = ""
            }
            Button("Cancel", role: .cancel) { newPresetName = "" }
        } message: {
            Text("Saves the current mode, source, selected folders, destination, and verification settings for one-tap reuse.")
        }
        .alert(backup.mode.title,
               isPresented: Binding(get: { backup.errorText != nil },
                                    set: { if !$0 { backup.errorText = nil } })) {
            Button("OK", role: .cancel) { backup.errorText = nil }
        } message: {
            Text(backup.errorText ?? "")
        }
        .alert(moveConfirmationTitle, isPresented: $confirmMove) {
            Button("Move", role: .destructive) { backup.startBackup() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each file is removed from \(backup.source.title) once its copy in \(backup.destination?.title ?? "the destination") is complete. Files already at the destination stay where they are.")
        }
    }

    private var moveConfirmationTitle: String {
        let count = backup.totalPlannedTransferFiles
        return "Move \(count) File\(count == 1 ? "" : "s")?"
    }

    // MARK: Presets

    @ViewBuilder
    private var presetsSection: some View {
        if !presetStore.presets.isEmpty || backup.canScan {
            Section {
                ForEach(presetStore.presets) { preset in
                    HStack(spacing: 10) {
                        Button {
                            loadPreset(preset, autoScan: false)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(preset.name)
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Pill(text: preset.mode.title, tone: preset.mode == .move ? Theme.danger : Theme.accent)
                                    if backup.activePresetID == preset.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.success)
                                    }
                                }
                                Text("\(preset.source.fallbackTitle) → \(preset.destination.fallbackTitle)")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                if let summary = preset.lastSummary, let lastRun = preset.lastRunAt {
                                    Text("\(summary) · \(lastRun.shortString)")
                                        .font(.system(size: 10, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(backup.isBusy)

                        Spacer(minLength: 6)

                        Button("Scan") {
                            loadPreset(preset, autoScan: true)
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.accentSoft))
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(.plain)
                        .disabled(backup.isBusy)
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { offsets in
                    for idx in offsets where presetStore.presets.indices.contains(idx) {
                        let id = presetStore.presets[idx].id
                        presetStore.delete(id)
                        if backup.activePresetID == id {
                            backup.activePresetID = nil
                        }
                    }
                }
                .deleteDisabled(backup.isBusy)

                if backup.canScan {
                    Button {
                        newPresetName = "\(backup.source.title) → \(backup.destination?.title ?? "Backup")"
                        showSavePresetPrompt = true
                    } label: {
                        Label("Save Current Setup as Preset", systemImage: "bookmark.badge.plus")
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(backup.isBusy)
                }
            } header: {
                SectionLabel(text: "Saved presets")
            }
        }
    }

    private func loadPreset(_ preset: BackupPreset, autoScan: Bool) {
        do {
            try backup.applyPreset(preset, drives: drives.drives, servers: servers.profiles)
            if autoScan {
                backup.scan()
            }
        } catch {
            backup.errorText = error.localizedDescription
        }
    }

    // MARK: Mode

    private var modeSection: some View {
        Section {
            Picker("Mode", selection: $backup.mode) {
                ForEach(BackupModel.Mode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(backup.isBusy)

            Picker("Sync rule", selection: $backup.syncMode) {
                ForEach(BackupSyncMode.allCases) { syncMode in
                    Text(syncMode.title).tag(syncMode)
                }
            }
            .font(.system(size: 13, design: .rounded))
            .disabled(backup.isBusy)

            Toggle("Verify transferred files (SHA-256)", isOn: $backup.verifyCopies)
                .font(.system(size: 13, design: .rounded))
                .disabled(backup.isBusy)
        } footer: {
            Text(isMove
                 ? "Moves files matching the sync rule. \(backup.syncMode.summary) Files already up to date stay in the source."
                 : "Copies files matching the sync rule without removing anything from the source. \(backup.syncMode.summary)")
        }
    }

    // MARK: Source

    private var sourceSection: some View {
        Section {
            Menu {
                Button {
                    backup.source = .local
                } label: { Label(StorageLocation.local.title, systemImage: StorageLocation.local.symbol) }
                ForEach(drives.drives) { drive in
                    Button {
                        backup.source = .external(drive)
                    } label: { Label(drive.name, systemImage: "externaldrive") }
                }
                ForEach(servers.profiles) { profile in
                    Button {
                        backup.source = .server(profile)
                    } label: {
                        Label("\(profile.displayName) · \(profile.kind.title)", systemImage: profile.kind.symbol)
                    }
                }
            } label: {
                LocationRow(title: backup.source.title,
                            subtitle: "Tap to choose another device",
                            symbol: backup.source.symbol,
                            tint: Theme.accent)
            }
            .disabled(backup.isBusy)

            NavigationLink {
                BackupSourceBrowser(location: backup.source,
                                    path: backup.sourceRootPath,
                                    title: backup.source.title)
            } label: {
                Label(backup.selection.isEmpty ? "Choose Files and Folders" : "Change Selection",
                      systemImage: "checklist")
                    .foregroundStyle(Theme.accent)
            }
            .disabled(backup.isBusy)

            ForEach(backup.selection) { item in
                HStack(spacing: 12) {
                    Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                        .font(.system(size: 16))
                        .foregroundStyle(item.isDirectory ? Theme.accent : Theme.textSecondary)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(backup.displayParent(of: item))
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .onDelete { offsets in backup.removeSelection(at: offsets) }
            .deleteDisabled(backup.isBusy)
        } header: {
            SectionLabel(text: isMove ? "Move from" : "Back up from")
        } footer: {
            Text(isMove
                 ? "Selected folders are moved with everything inside them, and removed once they're empty. Hidden files are skipped and stay in the source."
                 : "Selected folders are backed up with everything inside them. Hidden files are skipped.")
        }
    }

    // MARK: Destination

    private var destinationSection: some View {
        Section {
            Button {
                showDestinationPicker = true
            } label: {
                if let destination = backup.destination {
                    LocationRow(title: destination.title,
                                subtitle: backup.destinationDisplayPath == "/" ? "Top level" : backup.destinationDisplayPath,
                                symbol: destination.symbol,
                                tint: Theme.accent)
                } else {
                    Label("Choose Destination", systemImage: "externaldrive.badge.plus")
                        .foregroundStyle(Theme.accent)
                }
            }
            .disabled(backup.isBusy)

            if !isMove {
                if let secondary = backup.secondaryDestination {
                    HStack(spacing: 10) {
                        Button {
                            showSecondaryDestinationPicker = true
                        } label: {
                            LocationRow(
                                title: secondary.title,
                                subtitle: backup.secondaryDestinationDisplayPath == "/"
                                    ? "Dual copy · Top level"
                                    : "Dual copy · \(backup.secondaryDestinationDisplayPath)",
                                symbol: secondary.symbol,
                                tint: Theme.success
                            )
                        }
                        .disabled(backup.isBusy)

                        Button(role: .destructive) {
                            backup.clearSecondaryDestination()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(backup.isBusy)
                        .accessibilityLabel("Remove secondary destination")
                    }
                } else {
                    Button {
                        showSecondaryDestinationPicker = true
                    } label: {
                        Label("Add Secondary Destination (Dual Copy)", systemImage: "externaldrive.badge.checkmark")
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(backup.isBusy)
                }
            }
        } header: {
            SectionLabel(text: isMove ? "Move to" : "Back up to")
        } footer: {
            Text(isMove
                 ? "Each selected item goes into this folder under its own name. A file counts as already there when a file with the same name is in the same place."
                 : "Optionally add a second destination to write redundant copies in one run and log SHA-256 verification to Transfer History.")
        }
    }

    // MARK: Actions

    private var actionSection: some View {
        Section {
            switch backup.phase {
            case .scanning:
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.accent)
                    Text(backup.scanStatus)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                Button("Cancel Scan", role: .cancel) { backup.cancel() }

            case .running:
                runningProgress
                Button(backup.runningMode == .move ? "Stop Moving" : "Stop Backup", role: .destructive) {
                    backup.cancel()
                }

            case .scanned:
                if let plan = backup.plan {
                    planSummary(plan)
                    if backup.totalPlannedTransferFiles > 0 {
                        Button {
                            if isMove {
                                confirmMove = true
                            } else {
                                backup.startBackup()
                            }
                        } label: {
                            Text("\(backup.mode.title) \(backup.totalPlannedTransferFiles) File\(backup.totalPlannedTransferFiles == 1 ? "" : "s")")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
                scanButton(title: "Scan Again")

            case .finished:
                if let result = backup.result {
                    resultSummary(result)
                }
                scanButton(title: "Scan Again")

            case .idle:
                scanButton(title: isMove ? "Scan for Files to Move" : "Scan for Missing Files")
            }
        } header: {
            SectionLabel(text: backup.mode.title)
        } footer: {
            if backup.isBusy {
                Text("Keep PhotoForge open until it finishes. iOS pauses apps in the background.")
            }
        }
    }

    private func scanButton(title: String) -> some View {
        Button {
            backup.scan()
        } label: {
            Label(title, systemImage: "magnifyingglass")
                .foregroundStyle(backup.canScan ? Theme.accent : Theme.textSecondary)
        }
        .disabled(!backup.canScan)
    }

    private var runningProgress: some View {
        let progress = backup.progress
        return VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: progress.fraction)
                .tint(Theme.accent)
            Text("\(backup.runningMode == .move ? "Moving" : "Copying") \(progress.currentName)")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("\(progress.completedFiles) of \(progress.totalFiles) files · \(progress.completedBytes.byteString) of \(progress.totalBytes.byteString)")
                .font(.system(size: 11, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
            if progress.speedString != nil || progress.etaString != nil {
                HStack(spacing: 8) {
                    if let speed = progress.speedString {
                        Text(speed)
                    }
                    if progress.speedString != nil && progress.etaString != nil {
                        Text("·")
                    }
                    if let eta = progress.etaString {
                        Text(eta)
                    }
                }
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func planSummary(_ plan: BackupPlan) -> some View {
        let destinationTitle = backup.destination?.title ?? "the destination"
        let secondaryFiles = backup.secondaryPlan?.files.count ?? 0
        if backup.totalPlannedTransferFiles == 0 {
            VStack(alignment: .leading, spacing: 4) {
                Label(isMove ? "Nothing to move" : "Everything is up to date",
                      systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.success)
                Text("All \(plan.checkedCount) file\(plan.checkedCount == 1 ? " is" : "s are") already in place.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if plan.updatedCount > 0 {
                    Text(isMove
                         ? "\(plan.files.count) of \(plan.checkedCount) files will be moved (\(plan.newCount) new, \(plan.updatedCount) updated)"
                         : "\(plan.newCount) missing, \(plan.updatedCount) updated in \(destinationTitle) (of \(plan.checkedCount) checked)")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                } else {
                    Text(isMove
                         ? "\(plan.files.count) of \(plan.checkedCount) files will be moved"
                         : "\(plan.files.count) of \(plan.checkedCount) files missing in \(destinationTitle)")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                }
                if let secDest = backup.secondaryDestination, let secPlan = backup.secondaryPlan {
                    Text("Secondary (\(secDest.title)): \(secPlan.files.count) file\(secPlan.files.count == 1 ? "" : "s") queued (\(secPlan.totalBytes.byteString))")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.accent)
                }
                Text("\(backup.totalPlannedTransferBytes.byteString) total to \(isMove ? "move" : "copy")\(secondaryFiles > 0 ? " across 2 destinations" : " to \(destinationTitle)")")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                if isMove && plan.presentCount > 0 {
                    Text("\(plan.presentCount) file\(plan.presentCount == 1 ? " is" : "s are") already in \(destinationTitle) and will stay in \(backup.source.title).")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func resultSummary(_ result: BackupResult) -> some View {
        let moved = backup.runningMode == .move
        let noun = moved ? "Move" : "Backup"
        let title: String
        let symbol: String
        let tint: Color
        if result.cancelled {
            title = "\(noun) stopped"
            symbol = "stop.circle.fill"
            tint = Theme.textSecondary
        } else if result.failures.isEmpty {
            title = "\(noun) complete"
            symbol = "checkmark.circle.fill"
            tint = Theme.success
        } else {
            title = "\(noun) finished with errors"
            symbol = "exclamationmark.triangle.fill"
            tint = Theme.danger
        }
        var detail = "\(moved ? "Moved" : "Copied") \(result.copied) file\(result.copied == 1 ? "" : "s") (\(result.copiedBytes.byteString))."
        if !result.failures.isEmpty {
            detail += " \(result.failures.count) need\(result.failures.count == 1 ? "s" : "") attention."
        }
        if moved && result.removedFolders > 0 {
            detail += " Removed \(result.removedFolders) emptied folder\(result.removedFolders == 1 ? "" : "s") from the source."
        }
        if result.verifiedFiles > 0 {
            detail += " Verified \(result.verifiedFiles) file\(result.verifiedFiles == 1 ? "" : "s") with SHA-256."
        }
        return VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
            Text(detail)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 4)
    }

    // MARK: Details

    @ViewBuilder
    private var missingFilesSection: some View {
        if backup.phase == .scanned, backup.totalPlannedTransferFiles > 0 {
            if let plan = backup.plan, !plan.files.isEmpty {
                Section {
                    ForEach(plan.files.prefix(missingListLimit)) { file in
                        HStack(spacing: 8) {
                            Text(file.relativePath)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if file.isUpdate {
                                Pill(text: "Update", tone: Theme.accent)
                            }
                            Spacer(minLength: 8)
                            Text(file.size.byteString)
                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    if plan.files.count > missingListLimit {
                        Text("And \(plan.files.count - missingListLimit) more")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                } header: {
                    SectionLabel(text: isMove ? "To move" : (plan.updatedCount > 0 ? "To transfer (Primary)" : "Missing at primary destination"))
                }
            }
            if let secDest = backup.secondaryDestination, let secPlan = backup.secondaryPlan, !secPlan.files.isEmpty {
                Section {
                    ForEach(secPlan.files.prefix(missingListLimit)) { file in
                        HStack(spacing: 8) {
                            Text(file.relativePath)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(file.size.byteString)
                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    if secPlan.files.count > missingListLimit {
                        Text("And \(secPlan.files.count - missingListLimit) more")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                } header: {
                    SectionLabel(text: "Secondary: \(secDest.title) (\(secPlan.files.count))")
                }
            }
        }
    }

    @ViewBuilder
    private var failuresSection: some View {
        if let result = backup.result, !result.failures.isEmpty {
            Section {
                ForEach(result.failures) { failure in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(failure.path)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(failure.message)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.danger)
                    }
                }
            } header: {
                SectionLabel(text: "Needs attention")
            } footer: {
                Text("Scan again to retry files that weren't copied.")
            }
        }
    }
}

/// Browses a storage location so the user can tick files and folders to
/// back up. Selections persist while moving between folders.
struct BackupSourceBrowser: View {
    @EnvironmentObject private var backup: BackupModel
    let location: StorageLocation
    let path: String
    let title: String

    @State private var items: [RemoteItem] = []
    @State private var isLoading = false
    @State private var errorText: String?

    private var allSelected: Bool {
        !items.isEmpty && items.allSatisfy { backup.isSelected($0) || backup.isCovered($0) }
    }

    var body: some View {
        List {
            if let errorText {
                Text(errorText)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.danger)
            }
            ForEach(items) { item in
                row(item)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background { AppAppearanceBackground(appearance: .shared) }
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView().tint(Theme.accent)
            } else if !isLoading && items.isEmpty && errorText == nil {
                ContentUnavailableView("Empty folder", systemImage: "folder")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(allSelected ? "Deselect All" : "Select All") {
                    if allSelected {
                        backup.deselect(items)
                    } else {
                        backup.select(items)
                    }
                }
                .disabled(items.isEmpty || backup.isBusy)
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func row(_ item: RemoteItem) -> some View {
        let covered = backup.isCovered(item)
        let selected = covered || backup.isSelected(item)
        HStack(spacing: 10) {
            Button {
                backup.toggle(item)
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21))
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                    .opacity(covered ? 0.45 : 1)
            }
            .buttonStyle(.borderless)
            .disabled(covered || backup.isBusy)

            if item.isDirectory {
                NavigationLink {
                    BackupSourceBrowser(location: location, path: item.path, title: item.name)
                } label: {
                    ItemRow(item: item)
                }
            } else {
                ItemRow(item: item)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !covered && !backup.isBusy { backup.toggle(item) }
                    }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let listed: [RemoteItem]
            switch location {
            case .local:
                listed = try LocalStore.list(path: path, in: location)
            case .external(let drive):
                try await ExternalDriveIndex.shared.ensureIndexed(drive)
                listed = try LocalStore.list(path: path, in: location)
            case .server(let profile):
                let provider = ServerStore.shared.provider(for: profile)
                try await provider.connect()
                listed = try await provider.list(path: path)
            }
            // The backup skips hidden files, so they are not offered here.
            items = listed.filter { !$0.name.hasPrefix(".") }
            errorText = nil
        } catch {
            items = []
            errorText = error.localizedDescription
        }
    }
}
