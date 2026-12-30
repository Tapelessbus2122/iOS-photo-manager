import Foundation
import UIKit

struct BatchCubeExportSpec: @unchecked Sendable {
    let items: [CubeBatchSourceItem]
    let lutID: String?
    let lutName: String?
    let lutIntensity: Double
    let includeExistingEdits: Bool
    let options: PhotoExportOptions
    let destination: PhotoExportTarget
    let preparedCube: PreparedColorCube?
}

struct BatchCubeRunResult: Sendable {
    var succeeded: Int = 0
    var cancelled: Bool = false
    var expired: Bool = false
    var failures: [String] = []
    var shareURLs: [URL] = []
}

enum BatchCubeRunner {
    @MainActor
    @discardableResult
    static func startManagedExport(
        spec: BatchCubeExportSpec,
        onProgress: @escaping @MainActor (_ processed: Int, _ currentName: String) -> Void = { _, _ in },
        onCompleted: @escaping @MainActor (BatchCubeRunResult) -> Void
    ) -> UUID {
        let total = spec.items.count
        let usesNetwork: Bool = {
            if case .folder(let location, _) = spec.destination, !location.isLocalFilesystem {
                return true
            }
            return spec.items.contains { entry in
                if let loc = entry.location { return !loc.isLocalFilesystem }
                return false
            }
        }()

        let payload = BackgroundJobPayload.cubeBatch(
            lutID: spec.lutID,
            intensity: spec.lutIntensity,
            itemPaths: spec.items.map(\.id)
        )
        let lutTitle = spec.lutName ?? "Adjustments"

        return JobManager.shared.enqueue(
            kind: .cubeBatch,
            title: "Batch .cube: \(lutTitle) (\(total))",
            subtitle: "Preparing export…",
            totalItems: total,
            payload: payload,
            requiresNetwork: usesNetwork
        ) { context in
            let outcome = await run(spec: spec, jobContext: context, onProgress: onProgress)
            await MainActor.run {
                onCompleted(outcome)
            }
            if outcome.expired {
                return .interrupted
            }
            if outcome.cancelled {
                return .cancelled
            }
            if !outcome.failures.isEmpty {
                return .needsAttention("\(outcome.failures.count) photo\(outcome.failures.count == 1 ? "" : "s") failed during .cube export.")
            }
            return .finished(subtitle: "Exported \(outcome.succeeded) \(spec.options.format.title) photo\(outcome.succeeded == 1 ? "" : "s")")
        }
    }

    static func run(
        spec: BatchCubeExportSpec,
        jobContext: JobExecutionContext?,
        onProgress: @escaping @MainActor (_ processed: Int, _ currentName: String) -> Void = { _, _ in }
    ) async -> BatchCubeRunResult {
        var result = BatchCubeRunResult()
        let total = max(1, spec.items.count)

        let prepared = await MainActor.run {
            var adjustmentsByID: [String: PhotoAdjustments] = [:]
            var resolvedLocalURLs: [String: URL] = [:]
            var acquiredDrives: [UUID: ExternalDrive] = [:]
            var providersByProfileID: [UUID: RemoteProvider] = [:]
            var setupErrors: [String: String] = [:]

            for entry in spec.items {
                if spec.includeExistingEdits, let remote = entry.remoteItem, let loc = entry.location {
                    adjustmentsByID[entry.id] = PhotoAnnotationStore.annotation(for: remote, in: loc).adjustments
                }
                if case .remote(let remoteItem, let location) = entry.sourceKind {
                    switch location {
                    case .local:
                        do {
                            resolvedLocalURLs[entry.id] = try LocalStore.localURL(path: remoteItem.path, in: .local)
                        } catch {
                            setupErrors[entry.id] = error.localizedDescription
                        }
                    case .external(let drive):
                        do {
                            if acquiredDrives[drive.id] == nil {
                                _ = try ExternalDriveStore.shared.beginAccess(drive)
                                acquiredDrives[drive.id] = drive
                            }
                            resolvedLocalURLs[entry.id] = try LocalStore.localURL(path: remoteItem.path, in: .external(drive))
                        } catch {
                            setupErrors[entry.id] = error.localizedDescription
                        }
                    case .server(let profile):
                        if providersByProfileID[profile.id] == nil {
                            providersByProfileID[profile.id] = ServerStore.shared.provider(for: profile)
                        }
                    }
                }
            }
            return (
                adjustmentsByID: adjustmentsByID,
                resolvedLocalURLs: resolvedLocalURLs,
                acquiredDrives: Array(acquiredDrives.values),
                providersByProfileID: providersByProfileID,
                setupErrors: setupErrors
            )
        }

        defer {
            if !prepared.acquiredDrives.isEmpty {
                let drives = prepared.acquiredDrives
                Task { @MainActor in
                    for drive in drives {
                        ExternalDriveStore.shared.endAccess(drive)
                    }
                }
            }
        }

        var connectedServerIDs = Set<UUID>()

        for (index, entry) in spec.items.enumerated() {
            if Task.isCancelled || jobContext?.taskHandle.isCancelled == true {
                result.cancelled = true
                result.expired = jobContext?.taskHandle.isExpired == true
                break
            }
            if let jobContext {
                do {
                    try await jobContext.waitIfPaused(nil)
                } catch {
                    result.cancelled = true
                    result.expired = jobContext.taskHandle.isExpired
                    break
                }
            }

            await MainActor.run {
                onProgress(index, entry.title)
            }
            await jobContext?.updateProgress(
                Double(index) / Double(total),
                index,
                spec.items.count,
                "\(entry.title) (\(index + 1)/\(spec.items.count))",
                AppRuntimeState.shared.isBackgrounded,
                nil
            )

            if let setupErr = prepared.setupErrors[entry.id] {
                result.failures.append("\(entry.title): \(setupErr)")
                await MainActor.run {
                    onProgress(index + 1, entry.title)
                }
                continue
            }

            var adjustments = prepared.adjustmentsByID[entry.id] ?? PhotoAdjustments()
            adjustments.lutID = spec.lutID
            adjustments.lutIntensity = spec.lutIntensity

            let outFilename = PhotoAdjustmentRenderer.suggestedExportFilename(
                sourceName: entry.title,
                adjustments: adjustments,
                lutName: spec.lutName,
                format: spec.options.format
            )

            let renderTempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-BatchOut-\(UUID().uuidString)")
                .appendingPathExtension(spec.options.format.fileExtension)
            var downloadedSourceURL: URL?

            do {
                let sourceURL: URL
                switch entry.sourceKind {
                case .localURL(let url):
                    sourceURL = url
                case .remote(let remoteItem, let location):
                    switch location {
                    case .local, .external:
                        guard let resolved = prepared.resolvedLocalURLs[entry.id] else {
                            throw RemoteError.connection("Source file path unavailable.")
                        }
                        sourceURL = resolved
                    case .server(let profile):
                        guard let provider = prepared.providersByProfileID[profile.id] else {
                            throw RemoteError.connection("Server unavailable.")
                        }
                        if !connectedServerIDs.contains(profile.id) {
                            try await provider.connect()
                            connectedServerIDs.insert(profile.id)
                        }
                        let tempDL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("PhotoForge-BatchSrc-\(UUID().uuidString)")
                            .appendingPathExtension(entry.fileExtension.lowercased())
                        downloadedSourceURL = tempDL
                        try await provider.download(path: remoteItem.path, to: tempDL) { _ in }
                        sourceURL = tempDL
                    }
                }

                let useCPU = AppRuntimeState.shared.isBackgrounded
                let options = spec.options
                let cube = spec.preparedCube
                let adjCopy = adjustments
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    DispatchQueue.global(qos: .utility).async {
                        do {
                            try autoreleasepool {
                                try PhotoAdjustmentRenderer.exportAdjustedImage(
                                    from: sourceURL,
                                    adjustments: adjCopy,
                                    options: options,
                                    lutCube: cube,
                                    useCPU: useCPU,
                                    to: renderTempURL
                                )
                            }
                            continuation.resume()
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }

                let delivered = try await PhotoExportDelivery.deliverFile(
                    at: renderTempURL,
                    preferredFilename: outFilename,
                    to: spec.destination
                )
                if case .share = spec.destination, let shareURL = delivered.deliveredURL {
                    result.shareURLs.append(shareURL)
                }
                result.succeeded += 1
            } catch {
                result.failures.append("\(entry.title): \(error.localizedDescription)")
            }

            if let downloadedSourceURL {
                try? FileManager.default.removeItem(at: downloadedSourceURL)
            }
            try? FileManager.default.removeItem(at: renderTempURL)
            await MainActor.run {
                onProgress(index + 1, entry.title)
            }
        }

        return result
    }
}
