import Foundation

@MainActor
final class AndroidBridgeJobCoordinator: ObservableObject {
    static let shared = AndroidBridgeJobCoordinator()

    private let jobManager: JobManager
    private var registered = false

    init(jobManager: JobManager = .shared) {
        self.jobManager = jobManager
        registerIfNeeded()
    }

    func registerIfNeeded() {
        guard !registered else { return }
        registered = true
        jobManager.registerPayloadResumer(for: .androidBridge) { [weak self] record, context in
            guard let self else { return .cancelled }
            guard case .androidBridge(let payload) = record.payload else {
                return .needsAttention("Missing Android bridge parameters.")
            }
            return await self.execute(payload: payload, context: context)
        }
    }

    @discardableResult
    func enqueueOriginals(
        profile: ServerProfile,
        references: [PhotoBridgeOriginalReference]
    ) -> AndroidBridgeEnqueueResult {
        let receiptStore = try? PhotoBridgeReceiptStore()
        let pending = references.filter {
            guard let receiptStore else { return true }
            return receiptStore.needsImport($0.item, serverID: profile.id, root: "/")
        }
        let skipped = references.count - pending.count
        guard !pending.isEmpty else {
            return AndroidBridgeEnqueueResult(jobIDs: [], skippedOriginals: skipped)
        }

        let activeOriginals = activeOriginalIdentities(serverID: profile.id)
        let deduplicated = pending.filter {
            !activeOriginals.contains("\($0.path)|\($0.size)|\($0.modifiedMilliseconds)")
        }
        guard !deduplicated.isEmpty else {
            return AndroidBridgeEnqueueResult(jobIDs: [], skippedOriginals: skipped)
        }

        let payload = AndroidBridgePayload(
            serverID: profile.id,
            operation: .downloadOriginals(deduplicated)
        )
        let id = jobManager.enqueue(
            kind: .androidBridge,
            title: "Android Originals · \(profile.displayName)",
            subtitle: "Downloading \(deduplicated.count) original\(deduplicated.count == 1 ? "" : "s")",
            totalItems: deduplicated.count,
            payload: .androidBridge(payload),
            requiresNetwork: true
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.execute(payload: payload, context: context)
        }
        return AndroidBridgeEnqueueResult(
            jobIDs: [id],
            skippedOriginals: skipped + (pending.count - deduplicated.count)
        )
    }

    @discardableResult
    func retryReceiptSync(profile: ServerProfile) -> UUID? {
        if let interrupted = jobManager.records.first(where: { record in
            guard case .androidBridge(let payload) = record.payload,
                  payload.serverID == profile.id,
                  payload.operation == .publishReceipt,
                  record.state == .interrupted else { return false }
            return true
        }) {
            jobManager.retry(jobID: interrupted.id)
            return interrupted.id
        }
        return enqueueReceiptSync(profile: profile)
    }

    @discardableResult
    func enqueueReceiptSync(profile: ServerProfile) -> UUID? {
        let hasPendingReceipt = jobManager.records.contains { record in
            guard case .androidBridge(let payload) = record.payload else { return false }
            return payload.serverID == profile.id
                && payload.operation == .publishReceipt
                && (!record.state.isTerminal || record.state == .interrupted)
        }
        guard !hasPendingReceipt else { return nil }
        let payload = AndroidBridgePayload(serverID: profile.id, operation: .publishReceipt)
        return jobManager.enqueue(
            kind: .androidBridge,
            title: "Android Receipt · \(profile.displayName)",
            subtitle: "Publishing import receipt",
            totalItems: 1,
            payload: .androidBridge(payload),
            requiresNetwork: true
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.execute(payload: payload, context: context)
        }
    }

    func resumeInterrupted(serverID: UUID) {
        for record in jobManager.records {
            guard case .androidBridge(let payload) = record.payload,
                  payload.serverID == serverID,
                  record.state == .interrupted else { continue }
            jobManager.retry(jobID: record.id)
        }
    }

    private func activeOriginalIdentities(serverID: UUID) -> Set<String> {
        var result: Set<String> = []
        for record in jobManager.records where !record.state.isTerminal || record.state == .interrupted {
            guard case .androidBridge(let payload) = record.payload,
                  payload.serverID == serverID,
                  case .downloadOriginals(let references) = payload.operation else { continue }
            for reference in references {
                result.insert("\(reference.path)|\(reference.size)|\(reference.modifiedMilliseconds)")
            }
        }
        return result
    }

    private func execute(
        payload: AndroidBridgePayload,
        context: JobExecutionContext
    ) async -> BackgroundJobOutcome {
        guard let profile = ServerStore.shared.profiles.first(where: { $0.id == payload.serverID }) else {
            return .needsAttention("The Android server profile no longer exists.")
        }
        let provider = ServerStore.shared.provider(for: profile)
        AndroidPreviewAutoRefreshController.shared.setImporting(true, for: profile.id)
        defer { AndroidPreviewAutoRefreshController.shared.setImporting(false, for: profile.id) }
        do {
            try await context.waitIfPaused(true)
            try await provider.connect()
            let store = try PhotoBridgeReceiptStore()
            switch payload.operation {
            case .downloadOriginals(let references):
                return await download(
                    references,
                    profile: profile,
                    provider: provider,
                    store: store,
                    context: context
                )
            case .publishReceipt:
                try await PhotoBridgeImporter.synchronizeReceipt(
                    provider: provider,
                    store: store,
                    serverID: profile.id
                )
                await context.updateProgress(1, 1, 1, "Android receipt published", nil, nil)
                return .finished(subtitle: "Android receipt published")
            }
        } catch is CancellationError {
            return context.taskHandle.isExpired ? .interrupted : .cancelled
        } catch {
            return outcome(for: error, context: context)
        }
    }

    private func download(
        references: [PhotoBridgeOriginalReference],
        profile: ServerProfile,
        provider: RemoteProvider,
        store: PhotoBridgeReceiptStore,
        context: JobExecutionContext
    ) async -> BackgroundJobOutcome {
        // Filter again on every execution/resume. importPhotos deliberately does not
        // skip receipted inputs, so replaying the original selection would duplicate.
        let catalog = try await AndroidPreviewHub.loadCatalog(provider: provider)
        let currentIDs = Set(catalog.entries.map(\.photoID))
        let missing = references.filter {
            !currentIDs.contains($0.photoID)
        }
        let pending = references.filter {
            currentIDs.contains($0.photoID)
                && store.needsImport($0.item, serverID: profile.id, root: "/")
        }
        guard !pending.isEmpty else {
            if !missing.isEmpty {
                return .needsAttention("One or more requested originals changed or disappeared on Android. Refresh the preview catalog before downloading again.")
            }
            return .finished(subtitle: "All requested originals were already downloaded")
        }

        let result = await PhotoBridgeImporter.importPhotos(
            pending.map(\.item),
            provider: provider,
            serverID: profile.id,
            store: store,
            progress: { index, total, name, fraction in
                Task {
                    await context.updateProgress(
                        (Double(index - 1) + fraction) / Double(max(1, total)),
                        index - 1,
                        total,
                        "Downloading \(index) of \(total): \(name)",
                        nil,
                        nil
                    )
                }
            }
        )

        if result.cancelled {
            return context.taskHandle.isExpired ? .interrupted : .cancelled
        }
        if let receiptError = result.receiptError {
            _ = enqueueReceiptSync(profile: profile)
        }
        if let firstFailure = result.failures.first {
            let message = result.importedCount == 0 ? firstFailure : "Some originals could not be downloaded: \(firstFailure)"
            let lower = message.lowercased()
            if lower.contains("size verification")
                || lower.contains("not found")
                || lower.contains("permission")
                || lower.contains("authentication")
                || lower.contains("unsupported") {
                return .needsAttention(message)
            }
            return .interrupted
        }
        if !missing.isEmpty {
            return .needsAttention("Some requested originals changed or disappeared on Android. Refresh the preview catalog before retrying the missing items.")
        }
        return .finished(subtitle: "Downloaded \(result.importedCount) original\(result.importedCount == 1 ? "" : "s") to Inbox")
    }

    private func outcome(
        for error: Error,
        context: JobExecutionContext
    ) -> BackgroundJobOutcome {
        switch ShootHealthErrorClassifier.classify(error) {
        case .transient(let message):
            if context.taskHandle.isCancelled {
                return .cancelled
            }
            _ = message
            return .interrupted
        case .attention(let message):
            return .needsAttention(message)
        }
    }
}
