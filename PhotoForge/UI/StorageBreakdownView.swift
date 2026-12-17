import SwiftUI

struct StorageCategoryUsage: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let bytes: Int64
    let fileCount: Int
    let colorHex: String

    var color: Color {
        switch colorHex {
        case "accent": return Theme.accent
        case "success": return Theme.success
        case "orange": return Color.orange
        case "purple": return Color.purple
        default: return Theme.textSecondary
        }
    }
}

struct MotorsportEventStorageUsage: Identifiable, Hashable, Sendable {
    let id: UUID
    let eventName: String
    let track: String
    let bytes: Int64
    let fileCount: Int
}

struct StorageUsageReport: Sendable {
    let categories: [StorageCategoryUsage]
    let eventBreakdown: [MotorsportEventStorageUsage]
    let totalBytes: Int64
}

enum StorageUsageScanner {
    static func scan(events: [MotorsportEvent]) async -> StorageUsageReport {
        let rootURL = LocalStore.root
        let inboxURL = ImportedFileStore.inbox
        let exportsURL = LocalStore.exports
        let motorsportURL = await MotorsportLibrary.libraryRoot
        let cachesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let eventInputs = events.map { ($0.id, $0.name, $0.track) }

        return await Task.detached(priority: .utility) {
            let inboxStats = folderStats(at: inboxURL)
            let exportsStats = folderStats(at: exportsURL)
            let (motorsportStats, eventStatsByID) = motorsportStatsAndEvents(at: motorsportURL)
            let cachesStats = cachesURL.map { folderStats(at: $0) } ?? (0, 0)

            var otherDocsBytes: Int64 = 0
            var otherDocsFiles = 0
            let excludedNames = Set([
                inboxURL.lastPathComponent.lowercased(),
                exportsURL.lastPathComponent.lowercased(),
                motorsportURL.lastPathComponent.lowercased()
            ])
            if let topEntries = try? FileManager.default.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) {
                for entry in topEntries {
                    if excludedNames.contains(entry.lastPathComponent.lowercased()) {
                        continue
                    }
                    let stats = folderOrFileStats(at: entry)
                    otherDocsBytes += stats.bytes
                    otherDocsFiles += stats.files
                }
            }

            let eventBreakdown: [MotorsportEventStorageUsage] = eventInputs.map { id, name, track in
                let stats = eventStatsByID[id.uuidString.lowercased()] ?? (0, 0)
                return MotorsportEventStorageUsage(
                    id: id,
                    eventName: name,
                    track: track,
                    bytes: stats.bytes,
                    fileCount: stats.files
                )
            }
            .sorted { $0.bytes > $1.bytes }

            let categories = [
                StorageCategoryUsage(
                    id: "motorsport",
                    title: "Motorsport Library",
                    subtitle: "\(eventInputs.count) event\(eventInputs.count == 1 ? "" : "s")",
                    bytes: motorsportStats.bytes,
                    fileCount: motorsportStats.files,
                    colorHex: "accent"
                ),
                StorageCategoryUsage(
                    id: "inbox",
                    title: "Denoise Inbox",
                    subtitle: "Documents/Inbox",
                    bytes: inboxStats.bytes,
                    fileCount: inboxStats.files,
                    colorHex: "purple"
                ),
                StorageCategoryUsage(
                    id: "exports",
                    title: "Exported Files",
                    subtitle: "Files → Exports",
                    bytes: exportsStats.bytes,
                    fileCount: exportsStats.files,
                    colorHex: "success"
                ),
                StorageCategoryUsage(
                    id: "other_docs",
                    title: "Other Local Folders",
                    subtitle: "Files root & local folders",
                    bytes: otherDocsBytes,
                    fileCount: otherDocsFiles,
                    colorHex: "orange"
                ),
                StorageCategoryUsage(
                    id: "caches",
                    title: "App Caches",
                    subtitle: "Thumbnails, drive index & model cache",
                    bytes: cachesStats.bytes,
                    fileCount: cachesStats.files,
                    colorHex: "secondary"
                )
            ]

            let total = categories.reduce(Int64(0)) { $0 + $1.bytes }
            return StorageUsageReport(categories: categories, eventBreakdown: eventBreakdown, totalBytes: total)
        }.value
    }

    private static func motorsportStatsAndEvents(at motorsportURL: URL) -> (
        total: (bytes: Int64, files: Int),
        byEventID: [String: (bytes: Int64, files: Int)]
    ) {
        guard FileManager.default.fileExists(atPath: motorsportURL.path) else {
            return ((0, 0), [:])
        }
        guard let enumerator = FileManager.default.enumerator(
            at: motorsportURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ((0, 0), [:])
        }

        let rootPath = motorsportURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var totalBytes: Int64 = 0
        var totalFiles = 0
        var byEvent: [String: (bytes: Int64, files: Int)] = [:]

        while let next = autoreleasepool(invoking: { enumerator.nextObject() as? URL }) {
            autoreleasepool {
                guard let values = try? next.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true else {
                    return
                }
                let size = Int64(values.fileSize ?? 0)
                totalBytes += size
                totalFiles += 1

                let fullPath = next.resolvingSymlinksInPath().standardizedFileURL.path
                if fullPath.hasPrefix(prefix) {
                    let rel = fullPath.dropFirst(prefix.count)
                    let eventFolder = rel.split(separator: "/", maxSplits: 1).first.map { String($0).lowercased() }
                    if let eventFolder, !eventFolder.isEmpty {
                        var current = byEvent[eventFolder] ?? (0, 0)
                        current.bytes += size
                        current.files += 1
                        byEvent[eventFolder] = current
                    }
                }
            }
        }
        return ((totalBytes, totalFiles), byEvent)
    }

    private static func folderStats(at directory: URL) -> (bytes: Int64, files: Int) {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return (0, 0)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return (0, 0)
        }
        var totalBytes: Int64 = 0
        var totalFiles = 0
        while let fileURL = autoreleasepool(invoking: { enumerator.nextObject() as? URL }) {
            autoreleasepool {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true else {
                    return
                }
                totalBytes += Int64(values.fileSize ?? 0)
                totalFiles += 1
            }
        }
        return (totalBytes, totalFiles)
    }

    private static func folderOrFileStats(at url: URL) -> (bytes: Int64, files: Int) {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            return folderStats(at: url)
        }
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return (size, 1)
    }
}

struct StorageBreakdownView: View {
    @EnvironmentObject private var motorsport: MotorsportLibrary
    @ObservedObject private var history = TransferHistoryStore.shared

    @State private var report: StorageUsageReport?
    @State private var isLoading = true
    @State private var confirmClearCache = false
    @State private var confirmClearExports = false
    @State private var eventToDelete: MotorsportEventStorageUsage?
    @State private var statusMessage: String?

    var body: some View {
        List {
            if isLoading && report == nil {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.accent)
                        Text("Scanning on-device storage…")
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .listRowBackground(Theme.surface)
                }
            } else if let report {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Total Managed Storage")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                Text(report.totalBytes.byteString)
                                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            Spacer()
                            Button {
                                Task { await reload() }
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.accent)
                        }

                        if report.totalBytes > 0 {
                            GeometryReader { proxy in
                                HStack(spacing: 2) {
                                    ForEach(report.categories.filter { $0.bytes > 0 }) { cat in
                                        let ratio = Double(cat.bytes) / Double(max(1, report.totalBytes))
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(cat.color)
                                            .frame(width: max(4, proxy.size.width * ratio))
                                    }
                                }
                            }
                            .frame(height: 12)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Theme.surface)
                } header: {
                    SectionLabel(text: "Overview")
                }

                Section {
                    ForEach(report.categories) { category in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(category.color)
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.title)
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text("\(category.subtitle) · \(category.fileCount) file\(category.fileCount == 1 ? "" : "s")")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text(category.bytes.byteString)
                                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.textPrimary)
                        }
                        .listRowBackground(Theme.surface)
                    }
                } header: {
                    SectionLabel(text: "By Category")
                }

                Section {
                    if report.eventBreakdown.isEmpty {
                        Text("No Motorsport events stored on device.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Theme.surface)
                    } else {
                        ForEach(report.eventBreakdown) { event in
                            let verifiedDate = history.lastVerifiedBackupDate(matchingSourceContains: event.eventName)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(event.eventName)
                                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                                            .foregroundStyle(Theme.textPrimary)
                                        Text("\(event.track) · \(event.fileCount) file\(event.fileCount == 1 ? "" : "s")")
                                            .font(.system(size: 11, design: .rounded))
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                    Text(event.bytes.byteString)
                                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Theme.textPrimary)
                                }

                                HStack(spacing: 8) {
                                    if let verifiedDate {
                                        Pill(text: "Verified Backup \(verifiedDate.shortString)", tone: Theme.success)
                                    } else {
                                        Pill(text: "No Verified Backup Logged", tone: Color.orange)
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        eventToDelete = event
                                    } label: {
                                        Label("Delete Event", systemImage: "trash")
                                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(Theme.surface)
                        }
                    }
                } header: {
                    SectionLabel(text: "Motorsport Events")
                }

                Section {
                    Button(role: .destructive) {
                        confirmClearCache = true
                    } label: {
                        Label("Clear App Caches", systemImage: "internaldrive")
                    }
                    .listRowBackground(Theme.surface)

                    Button(role: .destructive) {
                        confirmClearExports = true
                    } label: {
                        Label("Clear Exported Files", systemImage: "folder.badge.minus")
                    }
                    .listRowBackground(Theme.surface)
                } header: {
                    SectionLabel(text: "Quick Cleanup")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle("Storage Breakdown")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .confirmationDialog("Clear app caches?", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("Clear Caches", role: .destructive) {
                clearCaches()
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Clear Files → Exports?", isPresented: $confirmClearExports, titleVisibility: .visible) {
            Button("Delete Exported Files", role: .destructive) {
                clearExports()
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete “\(eventToDelete?.eventName ?? "Event")”?",
            isPresented: Binding(
                get: { eventToDelete != nil },
                set: { if !$0 { eventToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Event & Photos", role: .destructive) {
                if let target = eventToDelete {
                    eventToDelete = nil
                    deleteEvent(target)
                }
            }
            Button("Cancel", role: .cancel) { eventToDelete = nil }
        } message: {
            if let target = eventToDelete {
                if let verifiedDate = history.lastVerifiedBackupDate(matchingSourceContains: target.eventName) {
                    Text("Last SHA-256 verified backup was \(verifiedDate.shortString). Deleting frees \(target.bytes.byteString) on this device.")
                } else {
                    Text("No SHA-256 verified backup was found in Transfer History for this event. Deleting permanently removes \(target.bytes.byteString).")
                }
            }
        }
        .alert("Storage",
               isPresented: Binding(get: { statusMessage != nil },
                                    set: { if !$0 { statusMessage = nil } })) {
            Button("OK", role: .cancel) { statusMessage = nil }
        } message: {
            Text(statusMessage ?? "")
        }
    }

    private func reload() async {
        isLoading = true
        let result = await StorageUsageScanner.scan(events: motorsport.events)
        report = result
        isLoading = false
    }

    private func clearCaches() {
        Thumbnails.clearCache()
        Task { await RemoteThumbnailCache.shared.clearCache() }
        ModelCache.shared.clear()
        URLCache.shared.removeAllCachedResponses()
        do {
            try ExternalDriveIndex.shared.clearCachedIndexes()
            statusMessage = "Cleared app caches."
        } catch {
            statusMessage = "Cache cleanup finished with note: \(error.localizedDescription)"
        }
        Task { await reload() }
    }

    private func clearExports() {
        let exportsFolder = LocalStore.exports
        guard FileManager.default.fileExists(atPath: exportsFolder.path) else {
            statusMessage = "Exports folder is already empty."
            return
        }
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: exportsFolder,
                includingPropertiesForKeys: nil,
                options: []
            )
            for entry in entries {
                try FileManager.default.removeItem(at: entry)
            }
            statusMessage = "Removed \(entries.count) item\(entries.count == 1 ? "" : "s") from Files → Exports."
        } catch {
            statusMessage = "Could not clear exports: \(error.localizedDescription)"
        }
        Task { await reload() }
    }

    private func deleteEvent(_ target: MotorsportEventStorageUsage) {
        do {
            try motorsport.deleteEvent(id: target.id)
            statusMessage = "Deleted \(target.eventName) (\(target.bytes.byteString))."
        } catch {
            statusMessage = error.localizedDescription
        }
        Task { await reload() }
    }
}
