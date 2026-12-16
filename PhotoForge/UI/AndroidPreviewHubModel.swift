import Foundation

@MainActor
final class AndroidPreviewHubModel: ObservableObject {
    let profile: ServerProfile

    @Published private(set) var entries: [AndroidPreviewEntry] = []
    @Published private(set) var statusText: String?
    @Published var selection: Set<String> = []
    @Published var searchText = ""
    @Published private(set) var importJobIDs: [UUID] = []
    @Published private var isSummaryDismissed = false

    private let refresher: AndroidPreviewAutoRefreshController
    private let preferences: AndroidPreviewPreferences
    private let coordinator: AndroidBridgeJobCoordinator
    private let jobs: JobManager
    private var receiptStore: PhotoBridgeReceiptStore?

    init(
        profile: ServerProfile,
        provider: RemoteProvider? = nil,
        refresher: AndroidPreviewAutoRefreshController = .shared,
        preferences: AndroidPreviewPreferences = .shared,
        coordinator: AndroidBridgeJobCoordinator = .shared,
        jobs: JobManager = .shared
    ) {
        self.profile = profile
        self.refresher = refresher
        self.preferences = preferences
        self.coordinator = coordinator
        self.jobs = jobs
        self.receiptStore = try? PhotoBridgeReceiptStore()
        self.entries = refresher.catalog(for: profile)?.entries ?? []
        // Kept for source compatibility with existing previews/tests that inject a provider.
        _ = provider
    }

    private var trackedJobs: [BackgroundJobRecord] {
        importJobIDs.compactMap { jobs.record(for: $0) }
    }

    private var originalJobs: [BackgroundJobRecord] {
        trackedJobs.filter {
            if case .androidBridge(let payload) = $0.payload,
               case .downloadOriginals = payload.operation { return true }
            return false
        }
    }

    private var relevantJobs: [BackgroundJobRecord] {
        guard let earliest = originalJobs.map(\.createdAt).min() else { return trackedJobs }
        let trackedIDs = Set(trackedJobs.map(\.id))
        let receiptJobs = jobs.records.filter { record in
            guard !trackedIDs.contains(record.id),
                  case .androidBridge(let payload) = record.payload,
                  payload.serverID == profile.id,
                  payload.operation == .publishReceipt,
                  record.createdAt >= earliest else { return false }
            return true
        }
        return trackedJobs + receiptJobs
    }

    var isRefreshing: Bool { refresher.refreshingServers.contains(profile.id) }
    var refreshError: String? { refresher.errors[profile.id] }

    var isImporting: Bool {
        relevantJobs.contains { $0.state.isActive || $0.state == .queued }
    }

    var completedImports: Int {
        originalJobs.reduce(0) {
            $0 + ($1.state == .finished ? $1.totalItems : $1.completedItems)
        }
    }

    var importTotal: Int {
        originalJobs.reduce(0) { $0 + $1.totalItems }
    }

    var importProgress: Double {
        let active = originalJobs.filter { $0.state.isActive || $0.state == .queued }
        guard let job = active.first else { return 0 }
        return job.progress
    }

    var summary: PhotoBridgeImportSummary? {
        guard !isSummaryDismissed else { return nil }
        let jobs = relevantJobs
        guard !jobs.isEmpty, jobs.allSatisfy(\.state.isTerminal) else { return nil }
        var result = PhotoBridgeImportSummary()
        result.importedCount = completedImports
        result.cancelled = jobs.contains { $0.state == .cancelled }
        result.failures = jobs.compactMap {
            $0.errorMessage ?? $0.needsAttentionMessage
        }
        let receiptJobs = jobs.filter {
            if case .androidBridge(let payload) = $0.payload {
                return payload.operation == .publishReceipt
            }
            return false
        }
        if let latestReceipt = receiptJobs.max(by: { $0.createdAt < $1.createdAt }) {
            result.receiptSynced = latestReceipt.state == .finished
            if latestReceipt.state != .finished {
                result.receiptError = latestReceipt.errorMessage
                    ?? latestReceipt.needsAttentionMessage
                    ?? "Receipt publication was interrupted. Retry when the Android server is available."
            }
        }
        return result
    }

    var receiptNeedsRetry: Bool {
        relevantJobs.contains { record in
            guard case .androidBridge(let payload) = record.payload,
                  payload.operation == .publishReceipt else { return false }
            return record.state == .interrupted
                || record.state == .needsAttention
                || record.state == .failed
        }
    }

    var lastUpdated: Date? {
        refresher.catalog(for: profile)?.updatedAt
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

    var downloadedOriginalCount: Int {
        receiptStore?.records(serverID: profile.id, root: "/").count ?? 0
    }

    func start() async {
        preferences.setServerEnabled(true, profile.id)
        _ = await refresher.refresh(profile: profile, manual: true)
    }

    func refresh() async {
        _ = await refresher.refresh(profile: profile, manual: true)
    }

    func apply(catalog: AndroidPreviewCatalog?) {
        entries = (catalog?.entries ?? []).sorted { lhs, rhs in
            let leftDate = lhs.captureDateMilliseconds ?? lhs.originalModifiedMilliseconds
            let rightDate = rhs.captureDateMilliseconds ?? rhs.originalModifiedMilliseconds
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.original.path.localizedStandardCompare(rhs.original.path) == .orderedAscending
        }
        selection.formIntersection(Set(entries.map(\.id)))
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
        isSummaryDismissed = true
        if let failed = originalJobs.first(where: { $0.state == .failed || $0.state == .needsAttention }) {
            statusText = failed.errorMessage ?? failed.needsAttentionMessage
        }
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
        guard !isImporting, receiptNeedsRetry || summary?.receiptError != nil else { return }
        if let id = coordinator.retryReceiptSync(profile: profile) {
            isSummaryDismissed = false
            if !importJobIDs.contains(id) { importJobIDs.append(id) }
            statusText = "Publishing Android receipt…"
        }
    }

    private func download(_ requested: [AndroidPreviewEntry]) async {
        guard !isImporting, !requested.isEmpty else { return }
        let result = coordinator.enqueueOriginals(
            profile: profile,
            references: requested.map { PhotoBridgeOriginalReference(item: $0.original) }
        )
        isSummaryDismissed = false
        importJobIDs.append(contentsOf: result.jobIDs.filter { !importJobIDs.contains($0) })
        if result.jobIDs.isEmpty {
            statusText = result.skippedOriginals > 0
                ? "Those originals are already downloaded or queued."
                : "No originals were selected."
        } else {
            statusText = "Queued \(result.jobIDs.count) original download job\(result.jobIDs.count == 1 ? "" : "s")."
            if result.skippedOriginals > 0 {
                selection.removeAll()
            }
        }
    }
}
