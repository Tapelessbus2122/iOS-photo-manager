import SwiftUI

/// Backs up chosen files and folders from one storage location to a folder
/// on another, copying only what the destination does not have yet.
struct BackupView: View {
    @EnvironmentObject private var backup: BackupModel
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var drives: ExternalDriveStore
    @State private var showDestinationPicker = false

    private let missingListLimit = 200

    var body: some View {
        List {
            sourceSection
            destinationSection
            actionSection
            missingFilesSection
            failuresSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Backup")
        .sheet(isPresented: $showDestinationPicker) {
            DestinationPicker(initial: backup.destination ?? .local,
                              initialPath: backup.destination == nil ? "/" : backup.destinationPath,
                              isMove: false,
                              title: "Back Up To") { location, path in
                backup.setDestination(location, path: path)
            }
        }
        .alert("Backup",
               isPresented: Binding(get: { backup.errorText != nil },
                                    set: { if !$0 { backup.errorText = nil } })) {
            Button("OK", role: .cancel) { backup.errorText = nil }
        } message: {
            Text(backup.errorText ?? "")
        }
    }

    // MARK: Source

    private var sourceSection: some View {
        Section {
            Menu {
                Button {
                    backup.source = .local
                } label: { Label("On My iPhone", systemImage: "iphone") }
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
            SectionLabel(text: "Back up from")
        } footer: {
            Text("Selected folders are backed up with everything inside them. Hidden files are skipped.")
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
        } header: {
            SectionLabel(text: "Back up to")
        } footer: {
            Text("Each selected item is copied into this folder under its own name. A file counts as backed up when a file with the same name is already in the same place.")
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
                Button("Stop Backup", role: .destructive) { backup.cancel() }

            case .scanned:
                if let plan = backup.plan {
                    planSummary(plan)
                    if !plan.files.isEmpty {
                        Button {
                            backup.startBackup()
                        } label: {
                            Text("Back Up \(plan.files.count) File\(plan.files.count == 1 ? "" : "s")")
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
                scanButton(title: "Scan for Missing Files")
            }
        } header: {
            SectionLabel(text: "Backup")
        } footer: {
            if backup.isBusy {
                Text("Keep PhotoForge open until the backup finishes. iOS pauses apps in the background.")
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
            Text("Copying \(progress.currentName)")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("\(progress.completedFiles) of \(progress.totalFiles) files · \(progress.completedBytes.byteString) of \(progress.totalBytes.byteString)")
                .font(.system(size: 11, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func planSummary(_ plan: BackupPlan) -> some View {
        if plan.files.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("Everything is already backed up", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.success)
                Text("All \(plan.checkedCount) file\(plan.checkedCount == 1 ? " is" : "s are") already in \(backup.destination?.title ?? "the destination").")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(plan.files.count) of \(plan.checkedCount) files are missing")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(plan.totalBytes.byteString) to copy to \(backup.destination?.title ?? "the destination")")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func resultSummary(_ result: BackupResult) -> some View {
        let title: String
        let symbol: String
        let tint: Color
        if result.cancelled {
            title = "Backup stopped"
            symbol = "stop.circle.fill"
            tint = Theme.textSecondary
        } else if result.failures.isEmpty {
            title = "Backup complete"
            symbol = "checkmark.circle.fill"
            tint = Theme.success
        } else {
            title = "Backup finished with errors"
            symbol = "exclamationmark.triangle.fill"
            tint = Theme.danger
        }
        var detail = "Copied \(result.copied) file\(result.copied == 1 ? "" : "s") (\(result.copiedBytes.byteString))."
        if !result.failures.isEmpty {
            detail += " \(result.failures.count) could not be copied."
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
        if backup.phase == .scanned, let plan = backup.plan, !plan.files.isEmpty {
            Section {
                ForEach(plan.files.prefix(missingListLimit)) { file in
                    HStack(spacing: 10) {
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
                if plan.files.count > missingListLimit {
                    Text("And \(plan.files.count - missingListLimit) more")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            } header: {
                SectionLabel(text: "Missing at destination")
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
                SectionLabel(text: "Not backed up")
            } footer: {
                Text("Scan again to retry these files.")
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
        .background(Theme.background)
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
            case .local, .external:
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
