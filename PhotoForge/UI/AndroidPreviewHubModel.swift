import Foundation

@MainActor
final class AndroidPreviewHubModel: ObservableObject {
    let profile: ServerProfile

    @Published private(set) var entries: [AndroidPreviewEntry] = []
    @Published private(set) var isImporting = false
    @Published private(set) var completedImports = 0
    @Published private(set) var importTotal = 0
    @Published private(set) var importProgress = 0.0
    @Published private(set) var statusText: String?
    @Published private(set) var summary: PhotoBridgeImportSummary?
    @Published var selection: Set<String> = []
    @Published var searchText = ""

    private let provider: RemoteProvider
    private let refresher: AndroidPreviewAutoRefreshController
    private let preferences: AndroidPreviewPreferences
    private var receiptStore: PhotoBridgeReceiptStore?

    init(
        profile: ServerProfile,
        provider: RemoteProvider? = nil,
        refresher: AndroidPreviewAutoRefreshController = .shared,
        preferences: AndroidPreviewPreferences = .shared
    ) {
        self.profile = profile
        self.provider = provider ?? ServerStore.shared.provider(for: profile)
        self.refresher = refresher
        self.preferences = preferences
        self.receiptStore = try? PhotoBridgeReceiptStore()
        self.entries = refresher.catalog(for: profile)?.entries ?? []
    }

    var isRefreshing: Bool {
        refresher.refreshingServers.contains(profile.id)
    }

    var refreshError: String? {
        refresher.errors[profile.id]
    }

    var lastUpdated: Date? {
        refresher.catalog(for: profile).map {
            Date(timeIntervalSince1970: Double($0.updatedAtMilliseconds) / 1000)
        }
    }

    var filteredEntries: [AndroidPreviewEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.original.name.localizedCaseInsensitiveContains(query)
                || $0.original.path.localizedCaseInsensitiveContains(query)
        }
    }

    var keeperEntries: [AndroidPreviewEntry] {
        entries.filter {
            let annotation = PhotoAnnotationStore.annotation(for: $0.original, in: .server(profile))
            return annotation.rating >= 4 && !annotation.rejected
        }
    }

    var selectedEntries: [AndroidPreviewEntry] {
        entries.filter { selection.contains($0.id) }
    }

    func start() async {
        preferences.setServerEnabled(true, profile.id)
        await refresher.refresh(profile: profile, manual: true)
    }

    func refresh() async {
        await refresher.refresh(profile: profile, manual: true)
    }

    func apply(catalog: AndroidPreviewCatalog?) {
        entries = (catalog?.entries ?? []).sorted { lhs, rhs in
            let leftDate = lhs.captureDateMilliseconds ?? lhs.originalModifiedMilliseconds
            let rightDate = rhs.captureDateMilliseconds ?? rhs.originalModifiedMilliseconds
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.original.path.localizedStandardCompare(rhs.original.path) == .orderedAscending
        }
        let validIDs = Set(entries.map(\.id))
        selection.formIntersection(validIDs)
    }

    func annotation(for entry: AndroidPreviewEntry) -> PhotoAnnotation {
        PhotoAnnotationStore.annotation(for: entry.original, in: .server(profile))
    }

    func isImported(_ entry: AndroidPreviewEntry) -> Bool {
        guard let receiptStore else { return false }
        return !receiptStore.needsImport(entry.original, serverID: profile.id, root: "/")
    }

    func setRating(_ rating: Int, for entry: AndroidPreviewEntry) {
        var annotation = annotation(for: entry)
        annotation.rating = min(5, max(0, rating))
        do {
            try PhotoAnnotationStore.save(annotation, for: entry.original, in: .server(profile))
        } catch {
            statusText = error.localizedDescription
        }
    }

    func dismissSummary() {
        summary = nil
    }

    func toggleRejected(for entry: AndroidPreviewEntry) {
        var annotation = annotation(for: entry)
        annotation.rejected.toggle()
        do {
            try PhotoAnnotationStore.save(annotation, for: entry.original, in: .server(profile))
        } catch {
            statusText = error.localizedDescription
        }
    }

    func toggleSelection(for entry: AndroidPreviewEntry) {
        if selection.contains(entry.id) {
            selection.remove(entry.id)
        } else {
            selection.insert(entry.id)
        }
    }

    func downloadOriginal(_ entry: AndroidPreviewEntry) async {
        await download([entry])
    }

    func downloadSelected() async {
        await download(selectedEntries)
    }

    func downloadKeepers() async {
        await download(keeperEntries)
    }

    func retryReceiptSync() async {
        guard !isImporting,
              var updated = summary,
              updated.receiptError != nil,
              let receiptStore else { return }

        isImporting = true
        statusText = "Publishing Android receipt…"
        refresher.setImporting(true, for: profile.id)
        defer {
            refresher.setImporting(false, for: profile.id)
            isImporting = false
        }

        do {
            try await PhotoBridgeImporter.synchronizeReceipt(
                provider: provider,
                store: receiptStore,
                serverID: profile.id
            )
            updated.receiptSynced = true
            updated.receiptError = nil
            summary = updated
            statusText = "Android receipt published."
        } catch {
            updated.receiptSynced = false
            updated.receiptError = error.localizedDescription
            summary = updated
            statusText = "Receipt sync failed. Your local originals are preserved; retry when the Android server is available."
        }
    }

    private func download(_ requested: [AndroidPreviewEntry]) async {
        guard !isImporting, !requested.isEmpty, let receiptStore else { return }
        isImporting = true
        completedImports = 0
        importTotal = requested.count
        importProgress = 0
        summary = nil
        statusText = "Downloading \(requested.count) original\(requested.count == 1 ? "" : "s")…"
        refresher.setImporting(true, for: profile.id)
        defer {
            refresher.setImporting(false, for: profile.id)
            isImporting = false
            importProgress = 0
        }

        let result = await PhotoBridgeImporter.importPhotos(
            requested.map(\.original),
            provider: provider,
            serverID: profile.id,
            store: receiptStore,
            progress: { [weak self] index, _, name, fraction in
                Task { @MainActor [weak self] in
                    guard let self, isImporting else { return }
                    completedImports = index - 1
                    importProgress = fraction
                    statusText = "Downloading \(index) of \(importTotal): \(name)"
                }
            }
        )
        completedImports = result.importedCount
        summary = result
        if result.failures.isEmpty && !result.cancelled {
            selection.removeAll()
        }
        statusText = result.cancelled
            ? "Original download cancelled."
            : "Downloaded \(result.importedCount) original\(result.importedCount == 1 ? "" : "s") to Inbox."
        if let receiptError = result.receiptError {
            statusText = (statusText ?? "") + " Receipt sync needs retry: \(receiptError)"
        }
    }
}
