import SwiftUI

@MainActor
final class PhotoBridgeImportModel: ObservableObject {
    enum Phase {
        case idle
        case scanning
        case ready
        case importing
        case finished
    }

    let startPath: String
    private let profile: ServerProfile
    private let provider: RemoteProvider
    private var store: PhotoBridgeReceiptStore?
    private var pending: [RemoteItem] = []
    private var work: Task<Void, Never>?

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var statusText = "Preparing to scan…"
    @Published private(set) var photoCount = 0
    @Published private(set) var pendingCount = 0
    @Published private(set) var unchangedCount = 0
    @Published private(set) var completedCount = 0
    @Published private(set) var fileProgress = 0.0
    @Published private(set) var errorText: String?
    @Published private(set) var summary: PhotoBridgeImportSummary?

    var isRunning: Bool { phase == .scanning || phase == .importing }
    var overallProgress: Double {
        guard !pending.isEmpty else { return 0 }
        return (Double(completedCount) + fileProgress) / Double(pending.count)
    }

    init(profile: ServerProfile, path: String, provider: RemoteProvider) {
        self.profile = profile
        self.startPath = path
        self.provider = provider
    }

    func scan() {
        work?.cancel()
        phase = .scanning
        statusText = "Scanning \(startPath)…"
        errorText = nil
        summary = nil
        pending = []
        pendingCount = 0
        unchangedCount = 0
        photoCount = 0
        work = Task { await performScan() }
    }

    func importPhotos() {
        guard phase == .ready, !pending.isEmpty else { return }
        phase = .importing
        completedCount = 0
        fileProgress = 0
        statusText = "Starting import…"
        errorText = nil
        work = Task { await performImport() }
    }

    func cancel() {
        work?.cancel()
        if isRunning { statusText = "Cancelling…" }
    }

    func retryReceipt() {
        guard let store, let summary, summary.receiptError != nil else { return }
        phase = .importing
        statusText = "Publishing receipt manifest…"
        work = Task {
            do {
                try await PhotoBridgeImporter.synchronizeReceipt(
                    provider: provider,
                    store: store,
                    serverID: profile.id
                )
                var updated = summary
                updated.receiptSynced = true
                updated.receiptError = nil
                self.summary = updated
            } catch {
                var updated = summary
                updated.receiptSynced = false
                updated.receiptError = error.localizedDescription
                self.summary = updated
            }
            phase = .finished
            statusText = "Import finished"
        }
    }

    private func performScan() async {
        AndroidPreviewAutoRefreshController.shared.setImporting(true, for: profile.id)
        defer { AndroidPreviewAutoRefreshController.shared.setImporting(false, for: profile.id) }
        do {
            let store = try PhotoBridgeReceiptStore()
            try await provider.connect()
            let result = try await PhotoBridgeImporter.scan(
                provider: provider,
                from: startPath,
                serverID: profile.id,
                store: store,
                progress: { [weak self] text in
                    Task { @MainActor in
                        guard self?.phase == .scanning else { return }
                        self?.statusText = text
                    }
                }
            )
            guard !Task.isCancelled else { return }
            self.store = store
            pending = result.pending
            photoCount = result.photoCount
            pendingCount = result.pending.count
            unchangedCount = result.unchangedCount
            phase = .ready
            statusText = result.pending.isEmpty
                ? "Nothing new to import."
                : "Ready to import \(result.pending.count) photo\(result.pending.count == 1 ? "" : "s")."
        } catch {
            guard !Task.isCancelled else { return }
            phase = .ready
            errorText = error.localizedDescription
            statusText = "Scan failed."
        }
    }

    private func performImport() async {
        guard let store else { return }
        AndroidPreviewAutoRefreshController.shared.setImporting(true, for: profile.id)
        defer { AndroidPreviewAutoRefreshController.shared.setImporting(false, for: profile.id) }
        let count = pending.count
        let result = await PhotoBridgeImporter.importPhotos(
            pending,
            provider: provider,
            serverID: profile.id,
            store: store,
            progress: { [weak self] index, _, name, fraction in
                Task { @MainActor in
                    guard self?.phase == .importing else { return }
                    self?.completedCount = index - 1
                    self?.fileProgress = fraction
                    self?.statusText = "Importing \(index) of \(count): \(name)"
                }
            }
        )
        completedCount = result.importedCount
        fileProgress = 0
        summary = result
        pending = []
        pendingCount = 0
        phase = .finished
        statusText = result.cancelled ? "Import cancelled." : "Import finished."
    }
}

struct PhotoBridgeImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PhotoBridgeImportModel

    init(profile: ServerProfile, path: String, provider: RemoteProvider) {
        _model = StateObject(wrappedValue: PhotoBridgeImportModel(
            profile: profile,
            path: path,
            provider: provider
        ))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Label("Import New Photos", systemImage: "square.and.arrow.down.on.square")
                    .font(.title2.bold())
                Text("Recursively scans \(model.startPath). Hidden folders, .part files, non-photo files, and previously imported unchanged photos are skipped.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if model.isRunning {
                    ProgressView(value: model.phase == .importing ? model.overallProgress : nil)
                    if model.phase == .importing {
                        Text("\(model.completedCount) of \(model.pendingCount) imported")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(model.statusText)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if model.photoCount > 0 {
                    Text("\(model.photoCount) photos found · \(model.pendingCount) new or changed · \(model.unchangedCount) unchanged")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = model.errorText {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                if let summary = model.summary {
                    resultView(summary)
                }

                Spacer()

                if model.phase == .ready, model.errorText != nil {
                    Button("Retry Scan") { model.scan() }
                        .buttonStyle(.borderedProminent)
                } else if model.phase == .ready {
                    Button("Import \(model.pendingCount) New Photo\(model.pendingCount == 1 ? "" : "s")") {
                        model.importPhotos()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.pendingCount == 0)
                } else if let summary = model.summary, summary.receiptError != nil {
                    Button("Retry Receipt Sync") { model.retryReceipt() }
                        .buttonStyle(.bordered)
                }
            }
            .padding()
            .frame(minWidth: 340, minHeight: 360)
            .navigationTitle("PhotoForge Bridge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.isRunning ? "Cancel" : "Done") {
                        model.cancel()
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.isRunning)
        .onAppear {
            if model.phase == .idle { model.scan() }
        }
        .onDisappear { model.cancel() }
    }

    @ViewBuilder
    private func resultView(_ summary: PhotoBridgeImportSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Imported \(summary.importedCount) photo\(summary.importedCount == 1 ? "" : "s") into Inbox.")
                .font(.headline)
            if !summary.failures.isEmpty {
                Text("\(summary.failures.count) issue\(summary.failures.count == 1 ? "" : "s"):")
                    .font(.subheadline.bold())
                ForEach(Array(summary.failures.prefix(3).enumerated()), id: \.offset) { _, failure in
                    Text(failure).font(.caption).foregroundStyle(.red)
                }
            }
            if summary.receiptSynced {
                Label("Android receipt manifest published.", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else if let receiptError = summary.receiptError {
                Text("Receipt sync failed: \(receiptError). Your local receipt history is preserved; retry to let Android authorize matching cleanup.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
