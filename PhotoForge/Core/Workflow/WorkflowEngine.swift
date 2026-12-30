import CoreImage
import CoreML
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UIKit
import UserNotifications

@MainActor
final class WorkflowStore: ObservableObject {
    static let shared = WorkflowStore()

    @Published private(set) var workflows: [WorkflowDefinition] = []

    let storageURL: URL

    init(storageURL: URL? = nil, seedTemplatesIfMissing: Bool = true) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("workflows.json")
        }

        if FileManager.default.fileExists(atPath: self.storageURL.path) {
            load()
        } else if seedTemplatesIfMissing {
            workflows = WorkflowTemplates.builtIn()
            saveAll()
        }
    }

    func workflow(id: UUID) -> WorkflowDefinition? {
        workflows.first { $0.id == id }
    }

    func save(_ workflow: WorkflowDefinition) {
        var updated = workflow
        updated.updatedAt = Date()
        updated.syncClock = CatalogSyncEngine.shared.recordLocalChange(
            entityKind: .workflow,
            entityKey: updated.id.uuidString
        ) ?? workflow.syncClock
        if let index = workflows.firstIndex(where: { $0.id == updated.id }) {
            workflows[index] = updated
        } else {
            workflows.insert(updated, at: 0)
        }
        saveAll()
    }

    func delete(id: UUID) {
        workflows.removeAll { $0.id == id }
        saveAll()
        CatalogSyncEngine.shared.recordLocalChange(entityKind: .workflow, entityKey: id.uuidString, isDelete: true)
    }

    @discardableResult
    func duplicate(id: UUID) -> WorkflowDefinition? {
        guard let original = workflow(id: id) else { return nil }
        var idMap: [UUID: UUID] = [:]
        for node in original.nodes {
            idMap[node.id] = UUID()
        }
        let clonedNodes = original.nodes.map { node in
            WorkflowNode(
                id: idMap[node.id] ?? UUID(),
                label: node.label,
                step: node.step,
                positionX: node.positionX,
                positionY: node.positionY,
                isEnabled: node.isEnabled
            )
        }
        let clonedEdges = original.edges.map { edge in
            WorkflowEdge(
                id: UUID(),
                fromNodeID: idMap[edge.fromNodeID] ?? edge.fromNodeID,
                toNodeID: idMap[edge.toNodeID] ?? edge.toNodeID,
                variantFilterID: edge.variantFilterID,
                condition: edge.condition,
                conditionLabel: edge.conditionLabel
            )
        }
        var copy = WorkflowDefinition(
            id: UUID(),
            name: "\(original.name) Copy",
            notes: original.notes,
            preferredEditor: original.preferredEditor,
            trigger: original.trigger,
            nodes: clonedNodes,
            edges: clonedEdges,
            createdAt: Date(),
            updatedAt: Date()
        )
        copy.syncClock = CatalogSyncEngine.shared.recordLocalChange(
            entityKind: .workflow,
            entityKey: copy.id.uuidString
        )
        workflows.insert(copy, at: 0)
        saveAll()
        return copy
    }

    func matchingOnIngest(
        source: WorkflowTriggerMode,
        eventID: UUID?,
        sessionID: UUID?
    ) -> [WorkflowDefinition] {
        workflows.filter {
            $0.trigger.matchesIngest(source: source, eventID: eventID, sessionID: sessionID)
        }
    }

    @discardableResult
    func mergeImported(_ imported: [WorkflowDefinition]) -> Int {
        var addedOrUpdated = 0
        for item in imported {
            if let index = workflows.firstIndex(where: { $0.id == item.id }) {
                if item.updatedAt > workflows[index].updatedAt {
                    workflows[index] = item
                    addedOrUpdated += 1
                }
            } else {
                workflows.append(item)
                addedOrUpdated += 1
            }
        }
        if addedOrUpdated > 0 {
            saveAll()
        }
        return addedOrUpdated
    }

    /// Merges full workflow snapshots from another device with causal-clock
    /// conflict resolution and persistent deletion tombstones. Manual workflow
    /// imports intentionally use `mergeImported` instead so they never delete.
    @discardableResult
    func mergeSynced(
        _ imported: [WorkflowDefinition],
        changes: [SyncChangeRecord]
    ) -> Int {
        let tombstones = SyncEntityTombstones.latest(kind: .workflow, changes: changes)
        var applied = 0

        for (index, existing) in workflows.enumerated().reversed() {
            guard let tombstone = tombstones[existing.id.uuidString],
                  SyncEntityTombstones.suppressesUpdate(
                      updatedAt: existing.updatedAt,
                      updateClock: existing.syncClock,
                      tombstone: tombstone
                  ) else {
                continue
            }
            workflows.remove(at: index)
            applied += 1
        }

        for item in imported {
            let tombstone = tombstones[item.id.uuidString]
            guard !SyncEntityTombstones.suppressesUpdate(
                updatedAt: item.updatedAt,
                updateClock: item.syncClock,
                tombstone: tombstone
            ) else {
                continue
            }
            if let index = workflows.firstIndex(where: { $0.id == item.id }) {
                if SyncEntityTombstones.shouldTakeRemote(
                    localUpdatedAt: workflows[index].updatedAt,
                    localClock: workflows[index].syncClock,
                    remoteUpdatedAt: item.updatedAt,
                    remoteClock: item.syncClock
                ) {
                    workflows[index] = item
                    applied += 1
                }
            } else {
                workflows.append(item)
                applied += 1
            }
        }

        if applied > 0 {
            workflows.sort { $0.updatedAt > $1.updatedAt }
            saveAll()
        }
        return applied
    }

    /// Exports one or more workflows as a shareable `.pfworkflow` JSON archive in a temporary file.
    func exportWorkflowFile(_ workflow: WorkflowDefinition) throws -> URL {
        try exportWorkflowsFile([workflow], suggestedName: workflow.name)
    }

    func exportWorkflowsFile(_ items: [WorkflowDefinition], suggestedName: String = "PhotoForge-Workflows") throws -> URL {
        let archive = WorkflowArchiveDocument(
            exportedAt: Date(),
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.17.0",
            workflows: items
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(archive)

        let slug = suggestedName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let fileName = (slug.isEmpty ? "workflow" : slug) + ".\(WorkflowArchiveDocument.fileExtension)"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-Export-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(fileName)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Imports a `.pfworkflow` (or raw JSON workflow) file, assigning fresh timestamps so imported copies
    /// merge cleanly, and returns the number of workflows added or updated.
    @discardableResult
    func importWorkflowFile(from url: URL) throws -> Int {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        let iso = JSONDecoder()
        iso.dateDecodingStrategy = .iso8601
        let plain = JSONDecoder()

        let decodedWorkflows: [WorkflowDefinition]
        if let archive = (try? iso.decode(WorkflowArchiveDocument.self, from: data)) ?? (try? plain.decode(WorkflowArchiveDocument.self, from: data)) {
            try archive.validate()
            decodedWorkflows = archive.workflows
        } else if let list = (try? iso.decode([WorkflowDefinition].self, from: data)) ?? (try? plain.decode([WorkflowDefinition].self, from: data)), !list.isEmpty {
            decodedWorkflows = list
        } else if let single = (try? iso.decode(WorkflowDefinition.self, from: data)) ?? (try? plain.decode(WorkflowDefinition.self, from: data)) {
            decodedWorkflows = [single]
        } else {
            throw RemoteError.protocolError("File is not a valid PhotoForge workflow (.pfworkflow).")
        }

        // Validate DAG acyclicity for each imported workflow and assign fresh IDs if an identical ID already exists with different content.
        var normalized: [WorkflowDefinition] = []
        for var wf in decodedWorkflows {
            guard WorkflowGraphValidator.topologicalOrder(nodes: wf.nodes, edges: wf.edges) != nil else {
                throw RemoteError.protocolError("Workflow “\(wf.name)” contains a cycle and cannot be imported.")
            }
            if let existing = workflows.first(where: { $0.id == wf.id }) {
                if existing.nodes != wf.nodes || existing.edges != wf.edges || existing.name != wf.name {
                    wf.id = UUID()
                    wf.name = "\(wf.name) (Imported)"
                }
            }
            wf.updatedAt = Date()
            wf.syncClock = CatalogSyncEngine.shared.recordLocalChange(
                entityKind: .workflow,
                entityKey: wf.id.uuidString
            ) ?? wf.syncClock
            normalized.append(wf)
        }

        let count = mergeImported(normalized)
        return max(count, normalized.count)
    }

    func replaceAll(_ updated: [WorkflowDefinition]) {
        workflows = updated
        saveAll()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let iso = JSONDecoder()
        iso.dateDecodingStrategy = .iso8601
        if let decoded = try? iso.decode([WorkflowDefinition].self, from: data) {
            workflows = decoded
            return
        }
        if let decoded = try? JSONDecoder().decode([WorkflowDefinition].self, from: data) {
            workflows = decoded
        }
    }

    private func saveAll() {
        do {
            try FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(workflows)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            AppDiagnostics.recordError("workflow.store_save_failed", error: error)
        }
    }
}

struct WorkflowRunCheckpoint: Codable, Equatable, Sendable {
    var completedInputPaths: [String] = []
    var processedCount: Int = 0
    var exportedCount: Int = 0
    var errors: [String] = []
}

struct WorkflowExportedArtifact: Sendable {
    var variantID: UUID?
    var variantLabel: String
    var url: URL
    var filename: String
    var format: WorkflowExportFormat
    var isTemporary: Bool
}

struct WorkflowBranchPacket: Sendable {
    var sourceURL: URL
    var workingURL: URL
    var workingIsTemporary: Bool
    var adjustments: PhotoAdjustments
    var watermark: WorkflowWatermarkConfig?
    var renamedStem: String?
    var artifacts: [WorkflowExportedArtifact]
    var renameTokens: WorkflowRenameTokens
    var rating: Int
    var rejected: Bool
    var colorLabel: MotorsportColorLabel?
    var iso: Double
    var cameraName: String
    var eventName: String
    var sessionName: String
}

@MainActor
final class WorkflowEngine: ObservableObject {
    static let shared = WorkflowEngine()

    typealias BackupStepRunner = @MainActor (
        WorkflowBackupConfig,
        UUID?,
        UUID?,
        JobExecutionContext?
    ) async throws -> (summary: String, failures: Int)

    private static let videoExtensions: Set<String> = ["MP4", "MOV", "M4V", "MTS", "M2TS"]

    private init() {
        registerJobResumer()
    }

    func registerJobResumer() {
        JobManager.shared.registerPayloadResumer(for: .workflowRun) { [weak self] record, context in
            guard let self else { return .cancelled }
            guard case .workflowRun(let workflowID, let workflowName, let inputPaths, let eventID, let sessionID) = record.payload else {
                return .failed("Missing workflow run parameters.")
            }
            return await self.resumeWorkflowRun(
                workflowID: workflowID,
                workflowName: workflowName,
                inputPaths: inputPaths,
                eventID: eventID,
                sessionID: sessionID,
                jobContext: context
            )
        }
    }

    @MainActor
    private func resumeWorkflowRun(
        workflowID: UUID,
        workflowName: String,
        inputPaths: [String],
        eventID: UUID?,
        sessionID: UUID?,
        jobContext: JobExecutionContext
    ) async -> BackgroundJobOutcome {
        guard let workflow = WorkflowStore.shared.workflow(id: workflowID) else {
            return .needsAttention("Workflow “\(workflowName)” was deleted before resumption.")
        }
        let urls = inputPaths.map { URL(fileURLWithPath: $0) }
        return await runSynchronously(
            workflow: workflow,
            inputURLs: urls,
            eventID: eventID,
            sessionID: sessionID,
            jobContext: jobContext
        )
    }

    @discardableResult
    func enqueue(
        workflow: WorkflowDefinition,
        inputURLs: [URL],
        eventID: UUID? = nil,
        sessionID: UUID? = nil
    ) -> UUID {
        let payload = BackgroundJobPayload.workflowRun(
            workflowID: workflow.id,
            workflowName: workflow.name,
            inputPaths: inputURLs.map(\.path),
            eventID: eventID,
            sessionID: sessionID
        )
        return JobManager.shared.enqueue(
            kind: .workflowRun,
            title: "Workflow: \(workflow.name)",
            subtitle: inputURLs.isEmpty ? "Session / Backup workflow" : "\(inputURLs.count) item\(inputURLs.count == 1 ? "" : "s")",
            totalItems: max(1, inputURLs.count),
            payload: payload,
            requiresNetwork: Self.workflowRequiresNetwork(workflow)
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.runSynchronously(
                workflow: workflow,
                inputURLs: inputURLs,
                eventID: eventID,
                sessionID: sessionID,
                jobContext: context
            )
        }
    }

    func triggerOnIngest(
        source: WorkflowTriggerMode,
        fileURLs: [URL],
        eventID: UUID?,
        sessionID: UUID?
    ) {
        guard FeatureFlags.shared.workflowsEnabled, !fileURLs.isEmpty else { return }
        let matching = WorkflowStore.shared.matchingOnIngest(
            source: source,
            eventID: eventID,
            sessionID: sessionID
        )
        for workflow in matching {
            _ = enqueue(
                workflow: workflow,
                inputURLs: fileURLs,
                eventID: eventID,
                sessionID: sessionID
            )
        }
    }

    func runSynchronously(
        workflow: WorkflowDefinition,
        inputURLs: [URL],
        eventID: UUID? = nil,
        sessionID: UUID? = nil,
        jobContext: JobExecutionContext? = nil,
        backupRunner: BackupStepRunner? = nil
    ) async -> BackgroundJobOutcome {
        guard let orderedNodes = WorkflowGraphValidator.topologicalOrder(nodes: workflow.nodes, edges: workflow.edges) else {
            return .failed("Workflow “\(workflow.name)” contains a cycle and cannot run.")
        }

        let enabledNodes = orderedNodes.filter(\.isEnabled)
        guard !enabledNodes.isEmpty else {
            return .finished(subtitle: "No enabled steps in workflow.")
        }

        var checkpoint = WorkflowRunCheckpoint()
        if let jobContext,
           let savedData = await jobContext.loadCheckpointData(),
           let decoded = try? JSONDecoder().decode(WorkflowRunCheckpoint.self, from: savedData) {
            checkpoint = decoded
        }

        let completedSet = Set(checkpoint.completedInputPaths)
        let effectiveInputs = inputURLs.filter { !completedSet.contains($0.path) }
        var outgoing: [UUID: [WorkflowEdge]] = [:]
        var inDegree: [UUID: Int] = Dictionary(uniqueKeysWithValues: orderedNodes.map { ($0.id, 0) })
        let nodeIDs = Set(orderedNodes.map(\.id))
        for edge in workflow.edges where nodeIDs.contains(edge.fromNodeID) && nodeIDs.contains(edge.toNodeID) {
            outgoing[edge.fromNodeID, default: []].append(edge)
            inDegree[edge.toNodeID, default: 0] += 1
        }
        let rootNodeIDs = Set(orderedNodes.filter { (inDegree[$0.id] ?? 0) == 0 }.map(\.id))

        let hasPerItemNodes = enabledNodes.contains {
            switch $0.step {
            case .filter, .denoise, .adjustments, .watermark, .export, .rename, .save, .writeMetadata:
                return true
            case .openClaw(let cfg):
                return cfg.executionMode == .perItem
            case .backup, .notify:
                return false
            }
        }

        let backupExecutor: BackupStepRunner = backupRunner ?? { config, evID, sessID, ctx in
            try await Self.defaultBackupRunner(
                config: config,
                eventID: evID,
                sessionID: sessID,
                jobContext: ctx
            )
        }

        let library = MotorsportLibrary.shared
        var photosByPath: [String: MotorsportPhoto] = [:]
        photosByPath.reserveCapacity(library.photos.count)
        for photo in library.photos {
            photosByPath[photo.url.standardizedFileURL.path] = photo
        }
        let resolvedEvent = eventID.flatMap { id in library.events.first(where: { $0.id == id }) } ?? library.selectedEvent
        let resolvedSession = sessionID.flatMap { id in resolvedEvent?.sessions.first(where: { $0.id == id }) } ?? library.selectedSession

        var pendingAnnotationUpdates: [(item: RemoteItem, annotation: PhotoAnnotation)] = []
        var overlayAnnotations: [String: PhotoAnnotation] = [:]
        func flushPendingAnnotations() {
            guard !pendingAnnotationUpdates.isEmpty else { return }
            let batch = pendingAnnotationUpdates
            pendingAnnotationUpdates.removeAll()
            try? PhotoAnnotationStore.save(batch, in: .local)
        }
        defer {
            flushPendingAnnotations()
        }

        let totalInputs = max(1, inputURLs.count)
        var processedImageURLs: [URL] = []

        if hasPerItemNodes && !inputURLs.isEmpty {
            for (offset, sourceURL) in effectiveInputs.enumerated() {
                if Task.isCancelled || jobContext?.taskHandle.isCancelled == true {
                    return jobContext?.taskHandle.isExpired == true ? .interrupted : .cancelled
                }
                if let jobContext {
                    do {
                        try await jobContext.waitIfPaused(nil)
                    } catch {
                        return jobContext.taskHandle.isExpired ? .interrupted : .cancelled
                    }
                }

                let overallIndex = checkpoint.completedInputPaths.count + offset
                processedImageURLs.append(sourceURL)
                await jobContext?.updateProgress(
                    Double(overallIndex) / Double(totalInputs),
                    overallIndex,
                    inputURLs.count,
                    "\(sourceURL.lastPathComponent) (\(overallIndex + 1)/\(inputURLs.count))",
                    AppRuntimeState.shared.isBackgrounded,
                    nil
                )

                var packetsByNode: [UUID: [WorkflowBranchPacket]] = [:]
                let initialPacket = await makeInitialPacket(
                    for: sourceURL,
                    sequence: overallIndex + 1,
                    photosByPath: photosByPath,
                    resolvedEvent: resolvedEvent,
                    resolvedSession: resolvedSession,
                    overlayAnnotations: overlayAnnotations
                )
                for rootID in rootNodeIDs {
                    packetsByNode[rootID] = [initialPacket]
                }

                var tempURLsToCleanup: [URL] = []

                for node in orderedNodes {
                    let incomingPackets = packetsByNode[node.id] ?? []
                    guard !incomingPackets.isEmpty else { continue }

                    var outgoingPackets: [WorkflowBranchPacket] = []

                    if !node.isEnabled {
                        outgoingPackets = incomingPackets
                    } else {
                        for packet in incomingPackets {
                            switch node.step {
                            case .backup, .notify:
                                outgoingPackets.append(packet)

                            case .openClaw(let cfg) where cfg.executionMode == .batchSummary:
                                outgoingPackets.append(packet)

                            default:
                                let (nextPacket, stepTemps, stepErrors, stepExports) = await executeItemStep(
                                    node: node,
                                    packet: packet,
                                    sequenceNumber: overallIndex + 1,
                                    workflowName: workflow.name,
                                    totalCount: inputURLs.count,
                                    jobContext: jobContext,
                                    overlayAnnotations: &overlayAnnotations,
                                    pendingAnnotationUpdates: &pendingAnnotationUpdates
                                )
                                tempURLsToCleanup.append(contentsOf: stepTemps)
                                checkpoint.errors.append(contentsOf: stepErrors)
                                checkpoint.exportedCount += stepExports
                                if let nextPacket {
                                    outgoingPackets.append(nextPacket)
                                }
                            }
                        }
                    }

                    guard !outgoingPackets.isEmpty else { continue }
                    for edge in outgoing[node.id] ?? [] {
                        for packet in outgoingPackets {
                            if let condition = edge.condition, !passesFilter(condition, packet: packet) {
                                continue
                            }
                            if let filterID = edge.variantFilterID {
                                let matched = packet.artifacts.filter { $0.variantID == filterID }
                                guard !matched.isEmpty else { continue }
                                var filteredPacket = packet
                                filteredPacket.artifacts = matched
                                packetsByNode[edge.toNodeID, default: []].append(filteredPacket)
                            } else {
                                packetsByNode[edge.toNodeID, default: []].append(packet)
                            }
                        }
                    }
                }

                for tempURL in tempURLsToCleanup {
                    try? FileManager.default.removeItem(at: tempURL)
                }

                checkpoint.completedInputPaths.append(sourceURL.path)
                checkpoint.processedCount += 1
                let isLastInput = (overallIndex + 1) >= totalInputs
                let shouldSaveCheckpoint = isLastInput || (checkpoint.processedCount % 5 == 0)
                let encodedCheckpoint: Data? = shouldSaveCheckpoint ? (try? JSONEncoder().encode(checkpoint)) : nil
                await jobContext?.updateProgress(
                    Double(overallIndex + 1) / Double(totalInputs),
                    overallIndex + 1,
                    inputURLs.count,
                    "Completed \(sourceURL.lastPathComponent)",
                    AppRuntimeState.shared.isBackgrounded,
                    encodedCheckpoint
                )
            }
            flushPendingAnnotations()
        } else {
            processedImageURLs = effectiveInputs
        }

        // Run graph-level global steps (`.backup`, `.notify`, batch `.openClaw`) after item branches finish
        var attentionMessage: String?
        for node in enabledNodes {
            if Task.isCancelled || jobContext?.taskHandle.isCancelled == true {
                return jobContext?.taskHandle.isExpired == true ? .interrupted : .cancelled
            }
            switch node.step {
            case .backup(let cfg):
                if cfg.abortOnPriorVerificationError && !checkpoint.errors.isEmpty {
                    let preview = checkpoint.errors.first ?? "Verification error"
                    attentionMessage = "Backup step “\(node.label)” blocked because \(checkpoint.errors.count) upstream error(s) occurred (\(preview))."
                    break
                }
                do {
                    let (_, backupFailures) = try await backupExecutor(cfg, eventID, sessionID, jobContext)
                    if backupFailures > 0 {
                        checkpoint.errors.append("\(node.label): \(backupFailures) verification/copy failure(s)")
                    }
                } catch is CancellationError {
                    return jobContext?.taskHandle.isExpired == true ? .interrupted : .cancelled
                } catch {
                    checkpoint.errors.append("\(node.label): \(error.localizedDescription)")
                }

            case .notify(let cfg):
                postWorkflowNotification(
                    cfg,
                    workflowName: workflow.name,
                    processedCount: max(checkpoint.processedCount, checkpoint.exportedCount),
                    errorCount: checkpoint.errors.count
                )

            case .openClaw(let cfg) where cfg.executionMode == .batchSummary:
                let itemCount = max(checkpoint.processedCount, processedImageURLs.count)
                let rendered = Self.renderOpenClawPrompt(
                    cfg.promptTemplate,
                    workflowName: workflow.name,
                    eventName: resolvedEvent?.name ?? "",
                    sessionName: resolvedSession?.name ?? "",
                    count: itemCount,
                    errorCount: checkpoint.errors.count
                )
                let urls = cfg.attachThumbnails ? Array(processedImageURLs.prefix(max(0, min(8, cfg.maxAttachedThumbnails)))) : []
                do {
                    _ = try await OpenClawManager.shared.sendWorkflowPrompt(
                        config: cfg,
                        summaryText: rendered,
                        imageURLs: urls
                    )
                } catch is CancellationError {
                    return jobContext?.taskHandle.isExpired == true ? .interrupted : .cancelled
                } catch {
                    if cfg.failWorkflowIfOffline {
                        checkpoint.errors.append("\(node.label): \(error.localizedDescription)")
                    } else {
                        AppDiagnostics.record("workflow.openclaw.skipped \(error.localizedDescription)")
                    }
                }

            default:
                break
            }
        }

        if let attentionMessage {
            return .needsAttention(attentionMessage)
        }
        if !checkpoint.errors.isEmpty {
            return .needsAttention("\(checkpoint.errors.count) step issue(s): \(checkpoint.errors.first ?? "")")
        }
        let itemWord = checkpoint.processedCount == 1 ? "item" : "items"
        return .finished(subtitle: "\(checkpoint.processedCount) \(itemWord) · \(checkpoint.exportedCount) saved")
    }

    // MARK: - Per-Item Step Execution

    private func executeItemStep(
        node: WorkflowNode,
        packet: WorkflowBranchPacket,
        sequenceNumber: Int,
        workflowName: String = "",
        totalCount: Int = 1,
        jobContext: JobExecutionContext?,
        overlayAnnotations: inout [String: PhotoAnnotation],
        pendingAnnotationUpdates: inout [(item: RemoteItem, annotation: PhotoAnnotation)]
    ) async -> (next: WorkflowBranchPacket?, temps: [URL], errors: [String], savedCount: Int) {
        var next = packet
        var temps: [URL] = []
        var errors: [String] = []
        var savedCount = 0

        let ext = packet.workingURL.pathExtension.uppercased()
        let isVideo = Self.videoExtensions.contains(ext)

        switch node.step {
        case .filter(let cfg):
            guard passesFilter(cfg, packet: packet) else {
                return (nil, [], [], 0)
            }

        case .denoise(let cfg):
            if isVideo || !ImportedFileStore.denoisableExtensions.contains(ext) {
                if cfg.skipNonRAW || isVideo {
                    return (next, [], [], 0)
                }
                errors.append("\(packet.sourceURL.lastPathComponent): not a supported RAW file for denoise")
                return (next, [], errors, 0)
            }
            do {
                try await jobContext?.waitIfPaused(false)
                let denoisedURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-WFDenoise-\(UUID().uuidString)")
                    .appendingPathExtension("dng")
                temps.append(denoisedURL)

                let settings = DenoiseSettings(strength: cfg.strength, isoOverride: cfg.isoOverride)
                let preferANE = !AppRuntimeState.shared.isBackgrounded
                let initialUnits: MLComputeUnits = preferANE ? .cpuAndNeuralEngine : .cpuOnly
                let srcURL = packet.workingURL
                let cancelFlag = CancelFlag()
                jobContext?.taskHandle.onExpire {
                    cancelFlag.cancelled = true
                }

                let task = Task.detached(priority: .userInitiated) {
                    try DenoisePipeline.process(
                        url: srcURL,
                        model: cfg.model,
                        destination: denoisedURL,
                        computeUnits: initialUnits,
                        settings: settings,
                        xmpData: nil,
                        progress: { _ in },
                        isCancelled: { cancelFlag.cancelled || (jobContext?.taskHandle.isCancelled ?? false) },
                        computeUnitsProvider: {
                            (!AppRuntimeState.shared.isBackgrounded) ? .cpuAndNeuralEngine : .cpuOnly
                        },
                        softwareRendererProvider: {
                            AppRuntimeState.shared.isBackgrounded
                        },
                        pauseGate: {
                            AppRuntimeState.shared.shouldPauseCPUHeavyWork
                        }
                    )
                }
                try await withTaskCancellationHandler {
                    _ = try await task.value
                } onCancel: {
                    cancelFlag.cancelled = true
                    task.cancel()
                }

                next.workingURL = denoisedURL
                next.workingIsTemporary = true
            } catch is CancellationError {
                return (nil, temps, errors, savedCount)
            } catch DenoiseError.cancelled {
                return (nil, temps, errors, savedCount)
            } catch {
                errors.append("\(packet.sourceURL.lastPathComponent) denoise: \(error.localizedDescription)")
            }

        case .adjustments(let cfg):
            guard !isVideo else { return (next, [], [], 0) }
            var merged = cfg.adjustments
            if cfg.includeExistingItemAdjustments {
                let remoteItem = RemoteItem(
                    name: packet.sourceURL.lastPathComponent,
                    path: packet.sourceURL.path,
                    isDirectory: false,
                    size: 0,
                    modified: nil
                )
                let savedAnnotation = overlayAnnotations[packet.sourceURL.standardizedFileURL.path]
                    ?? PhotoAnnotationStore.annotation(for: remoteItem, in: .local)
                if let saved = savedAnnotation.adjustments {
                    merged = saved
                    if let explicitLut = cfg.lutID {
                        merged.lutID = explicitLut
                        merged.lutIntensity = cfg.lutIntensity
                    }
                } else if let explicitLut = cfg.lutID {
                    merged.lutID = explicitLut
                    merged.lutIntensity = cfg.lutIntensity
                }
            } else if let explicitLut = cfg.lutID {
                merged.lutID = explicitLut
                merged.lutIntensity = cfg.lutIntensity
            }
            next.adjustments = merged

        case .watermark(let cfg):
            guard !isVideo else { return (next, [], [], 0) }
            next.watermark = cfg

        case .rename(let cfg):
            var tokens = packet.renameTokens
            tokens.sequence = max(1, cfg.sequenceStart + sequenceNumber - 1)
            tokens.sequenceDigits = cfg.sequenceDigits
            let stem = WorkflowGraphValidator.resolveRenameTemplate(cfg.pattern, tokens: tokens)
            next.renamedStem = stem
            next.artifacts = packet.artifacts.map { art in
                var copy = art
                let variantSuffix = packet.artifacts.count > 1
                    ? "_\(Self.sanitizedSlug(art.variantLabel))"
                    : ""
                copy.filename = "\(stem)\(variantSuffix).\(art.format.fileExtension)"
                return copy
            }

        case .export(let cfg):
            guard !isVideo else { return (next, [], [], 0) }
            let lutCube = packet.adjustments.lutID.flatMap { CubeLUTRuntimeResolver.shared.preparedCube(for: $0) }
            let useCPU = AppRuntimeState.shared.isBackgrounded
            var slots: [WorkflowExportedArtifact?] = Array(repeating: nil, count: cfg.variants.count)

            struct NonDNGExportItem {
                let variantIndex: Int
                let variant: WorkflowExportVariant
                let outName: String
                let outURL: URL
                let request: PhotoExportVariantRequest
            }

            var nonDNGItems: [NonDNGExportItem] = []

            for (variantIndex, variant) in cfg.variants.enumerated() {
                var tokens = packet.renameTokens
                tokens.variantLabel = Self.sanitizedSlug(variant.label)
                let baseStem = packet.renamedStem ?? tokens.originalStem
                let suffix = cfg.variants.count > 1 ? "_\(Self.sanitizedSlug(variant.label))" : ""
                let outName = "\(baseStem)\(suffix).\(variant.format.fileExtension)"
                let outURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-WFExport-\(UUID().uuidString)")
                    .appendingPathExtension(variant.format.fileExtension)
                temps.append(outURL)

                if variant.format == .dng {
                    do {
                        try await jobContext?.waitIfPaused(false)
                        if packet.workingURL.pathExtension.lowercased() == "dng" {
                            let srcURL = packet.workingURL
                            try await Task.detached(priority: .userInitiated) {
                                try? FileManager.default.removeItem(at: outURL)
                                let inHandle = try FileHandle(forReadingFrom: srcURL)
                                defer { try? inHandle.close() }
                                FileManager.default.createFile(atPath: outURL.path, contents: nil)
                                let outHandle = try FileHandle(forWritingTo: outURL)
                                defer { try? outHandle.close() }
                                var srcHasher = SHA256()
                                while let chunk = try inHandle.read(upToCount: 1_048_576), !chunk.isEmpty {
                                    srcHasher.update(data: chunk)
                                    try outHandle.write(contentsOf: chunk)
                                }
                                try outHandle.close()
                                let srcDigest = srcHasher.finalize().map { String(format: "%02x", $0) }.joined()
                                let copyDigest = try FileDigest.sha256(outURL)
                                guard srcDigest == copyDigest else {
                                    throw RemoteError.protocolError("SHA-256 verification failed copying Linear DNG.")
                                }
                            }.value
                            slots[variantIndex] = WorkflowExportedArtifact(
                                variantID: variant.id,
                                variantLabel: variant.label,
                                url: outURL,
                                filename: outName,
                                format: variant.format,
                                isTemporary: true
                            )
                        } else {
                            throw RemoteError.protocolError("DNG export variant requires a .dng file or a Denoise step before Export.")
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        errors.append("\(packet.sourceURL.lastPathComponent) [\(variant.label)]: \(error.localizedDescription)")
                    }
                } else if let photoFormat = variant.format.photoExportFormat {
                    let options = PhotoExportOptions(
                        format: photoFormat,
                        quality: variant.jpegQuality,
                        resize: .original,
                        preserveMetadata: variant.preserveMetadata
                    )
                    let activeWM = variant.watermarkOverride ?? packet.watermark
                    let req = PhotoExportVariantRequest(
                        options: options,
                        overrideMaxLongEdge: variant.maxLongEdge,
                        stripLocation: variant.stripLocation,
                        imageTransform: activeWM.map { wm in { ci in WatermarkRenderer.apply(wm, to: ci) } },
                        destinationURL: outURL
                    )
                    nonDNGItems.append(NonDNGExportItem(
                        variantIndex: variantIndex,
                        variant: variant,
                        outName: outName,
                        outURL: outURL,
                        request: req
                    ))
                }
            }

            if nonDNGItems.count >= 2 {
                do {
                    try await jobContext?.waitIfPaused(false)
                    let srcURL = packet.workingURL
                    let adj = packet.adjustments
                    let requests = nonDNGItems.map(\.request)
                    let outcomes = try await Task.detached(priority: .userInitiated) {
                        try PhotoAdjustmentRenderer.exportVariants(
                            from: srcURL,
                            adjustments: adj,
                            lutCube: lutCube,
                            useCPU: useCPU,
                            variants: requests
                        )
                    }.value
                    for (item, outcome) in zip(nonDNGItems, outcomes) {
                        switch outcome {
                        case .success:
                            slots[item.variantIndex] = WorkflowExportedArtifact(
                                variantID: item.variant.id,
                                variantLabel: item.variant.label,
                                url: item.outURL,
                                filename: item.outName,
                                format: item.variant.format,
                                isTemporary: true
                            )
                        case .failure(let error):
                            errors.append("\(packet.sourceURL.lastPathComponent) [\(item.variant.label)]: \(error.localizedDescription)")
                        }
                    }
                } catch is CancellationError {
                    // Preserve any prior artifacts
                } catch {
                    for item in nonDNGItems {
                        errors.append("\(packet.sourceURL.lastPathComponent) [\(item.variant.label)]: \(error.localizedDescription)")
                    }
                }
            } else if let item = nonDNGItems.first {
                do {
                    try await jobContext?.waitIfPaused(false)
                    let srcURL = packet.workingURL
                    let adj = packet.adjustments
                    let req = item.request
                    try await Task.detached(priority: .userInitiated) {
                        try PhotoAdjustmentRenderer.exportAdjustedImage(
                            from: srcURL,
                            adjustments: adj,
                            options: req.options,
                            lutCube: lutCube,
                            overrideMaxLongEdge: req.overrideMaxLongEdge,
                            useCPU: useCPU,
                            stripLocation: req.stripLocation,
                            imageTransform: req.imageTransform,
                            to: req.destinationURL
                        )
                    }.value
                    slots[item.variantIndex] = WorkflowExportedArtifact(
                        variantID: item.variant.id,
                        variantLabel: item.variant.label,
                        url: item.outURL,
                        filename: item.outName,
                        format: item.variant.format,
                        isTemporary: true
                    )
                } catch is CancellationError {
                    // Stopped by caller
                } catch {
                    errors.append("\(packet.sourceURL.lastPathComponent) [\(item.variant.label)]: \(error.localizedDescription)")
                }
            }
            next.artifacts = slots.compactMap { $0 }

        case .save(let cfg):
            let candidates: [WorkflowExportedArtifact]
            if packet.artifacts.isEmpty {
                candidates = [
                    WorkflowExportedArtifact(
                        variantID: nil,
                        variantLabel: "Original",
                        url: packet.workingURL,
                        filename: Self.resolvedSaveFilename(for: packet),
                        format: .dng,
                        isTemporary: false
                    )
                ]
            } else if cfg.selectedVariantIDs.isEmpty {
                candidates = packet.artifacts
            } else {
                let wanted = Set(cfg.selectedVariantIDs)
                candidates = packet.artifacts.filter { art in
                    guard let vid = art.variantID else { return false }
                    return wanted.contains(vid)
                }
            }

            for artifact in candidates {
                for dest in cfg.destinations {
                    do {
                        switch dest {
                        case .localExports:
                            let delivery = try await PhotoExportDelivery.deliverFile(
                                at: artifact.url,
                                preferredFilename: artifact.filename,
                                to: .filesExports
                            )
                            if delivery.deliveredURL != nil { savedCount += 1 }

                        case .folder(let locationRef, let folderPath):
                            guard let location = locationRef.resolve(
                                drives: ExternalDriveStore.shared.drives,
                                servers: ServerStore.shared.profiles
                            ) else {
                                errors.append("\(artifact.filename): destination “\(dest.title)” is unavailable.")
                                continue
                            }
                            try await jobContext?.waitIfPaused(!location.isLocalFilesystem)
                            var acquiredDrive: ExternalDrive?
                            if case .external(let drive) = location {
                                _ = try ExternalDriveStore.shared.beginAccess(drive)
                                acquiredDrive = drive
                            }
                            defer {
                                if let acquiredDrive { ExternalDriveStore.shared.endAccess(acquiredDrive) }
                            }
                            _ = try await PhotoExportDelivery.deliverFile(
                                at: artifact.url,
                                preferredFilename: artifact.filename,
                                to: .folder(location: location, path: folderPath)
                            )
                            savedCount += 1

                        case .photosLibrary(let albumName):
                            if Self.videoExtensions.contains(artifact.url.pathExtension.uppercased()) {
                                errors.append("\(artifact.filename): saving videos via workflow Photos step is unsupported.")
                            } else {
                                try await PhotoExportDelivery.saveToPhotoLibrary(url: artifact.url, albumName: albumName)
                                savedCount += 1
                            }
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        errors.append("\(artifact.filename) → \(dest.title): \(error.localizedDescription)")
                    }
                }
            }

        case .writeMetadata(let cfg):
            do {
                let item = RemoteItem(
                    name: packet.sourceURL.lastPathComponent,
                    path: packet.sourceURL.path,
                    isDirectory: false,
                    size: 0,
                    modified: nil
                )
                let stdPath = packet.sourceURL.standardizedFileURL.path
                var annotation = overlayAnnotations[stdPath]
                    ?? PhotoAnnotationStore.annotation(for: item, in: .local)
                if let rating = cfg.setRating {
                    annotation.rating = rating
                }
                if !cfg.driverOverride.isEmpty {
                    annotation.driver = cfg.driverOverride
                }
                if !cfg.carNumberOverride.isEmpty {
                    annotation.carNumber = cfg.carNumberOverride
                }
                overlayAnnotations[stdPath] = annotation
                pendingAnnotationUpdates.append((item: item, annotation: annotation))

                if cfg.writeXMPSidecar, FileManager.default.isWritableFile(atPath: packet.sourceURL.deletingLastPathComponent().path) {
                    let xmpURL = packet.sourceURL.deletingPathExtension().appendingPathExtension("xmp")
                    let data = Self.buildXMPSidecarData(
                        rating: cfg.setRating ?? packet.rating,
                        colorLabel: cfg.setColorLabel ?? packet.colorLabel,
                        keywords: cfg.appendKeywords + [packet.eventName, packet.sessionName, packet.renameTokens.driver, packet.renameTokens.carNumber].filter { !$0.isEmpty }
                    )
                    try await Task.detached(priority: .utility) {
                        try data.write(to: xmpURL, options: .atomic)
                    }.value
                }
            } catch {
                errors.append("\(packet.sourceURL.lastPathComponent) XMP: \(error.localizedDescription)")
            }

        case .openClaw(let cfg):
            guard cfg.executionMode == .perItem else { break }
            let rendered = Self.renderOpenClawPrompt(
                cfg.promptTemplate,
                workflowName: workflowName,
                eventName: packet.eventName,
                sessionName: packet.sessionName,
                count: totalCount,
                errorCount: errors.count,
                fileName: packet.sourceURL.lastPathComponent,
                carNumber: packet.renameTokens.carNumber,
                driver: packet.renameTokens.driver,
                rating: packet.rating
            )
            let urls = cfg.attachThumbnails ? [packet.workingURL] : []
            do {
                _ = try await OpenClawManager.shared.sendWorkflowPrompt(
                    config: cfg,
                    summaryText: rendered,
                    imageURLs: urls
                )
            } catch {
                if cfg.failWorkflowIfOffline {
                    errors.append("\(packet.sourceURL.lastPathComponent) OpenClaw: \(error.localizedDescription)")
                } else {
                    AppDiagnostics.record("workflow.openclaw.item.skipped \(error.localizedDescription)")
                }
            }

        case .backup, .notify:
            break
        }

        return (next, temps, errors, savedCount)
    }

    private func passesFilter(_ cfg: WorkflowFilterConfig, packet: WorkflowBranchPacket) -> Bool {
        if cfg.excludeRejected && packet.rejected { return false }
        if packet.rating < cfg.minRating { return false }
        if cfg.rawOnly {
            let ext = packet.workingURL.pathExtension.uppercased()
            guard ImportedFileStore.denoisableExtensions.contains(ext) else { return false }
        }
        if let requiredColor = cfg.requiredColorLabel, packet.colorLabel != requiredColor {
            return false
        }
        if cfg.minISO > 0 && packet.iso < cfg.minISO {
            return false
        }
        if !cfg.cameraContains.isEmpty && !packet.cameraName.localizedCaseInsensitiveContains(cfg.cameraContains) {
            return false
        }
        if !cfg.eventContains.isEmpty && !packet.eventName.localizedCaseInsensitiveContains(cfg.eventContains) {
            return false
        }
        if !cfg.sessionContains.isEmpty && !packet.sessionName.localizedCaseInsensitiveContains(cfg.sessionContains) {
            return false
        }
        return true
    }

    private func makeInitialPacket(
        for url: URL,
        sequence: Int,
        photosByPath: [String: MotorsportPhoto],
        resolvedEvent: MotorsportEvent?,
        resolvedSession: MotorsportSession?,
        overlayAnnotations: [String: PhotoAnnotation]
    ) async -> WorkflowBranchPacket {
        let stem = url.deletingPathExtension().lastPathComponent
        let item = RemoteItem(
            name: url.lastPathComponent,
            path: url.path,
            isDirectory: false,
            size: 0,
            modified: nil
        )
        let stdPath = url.standardizedFileURL.path
        let annotation = overlayAnnotations[stdPath] ?? PhotoAnnotationStore.annotation(for: item, in: .local)
        let motorsportPhoto = photosByPath[stdPath]
        let exif = await Task.detached(priority: .utility) {
            Self.readEXIFInfo(url: url)
        }.value

        let rating = max(motorsportPhoto?.metadata.rating ?? 0, annotation.rating)
        let rejected = motorsportPhoto?.metadata.rejected ?? annotation.rejected
        let driver = motorsportPhoto?.metadata.driver.isEmpty == false ? motorsportPhoto!.metadata.driver : annotation.driver
        let carNumber = motorsportPhoto?.metadata.carNumber.isEmpty == false ? motorsportPhoto!.metadata.carNumber : annotation.carNumber
        let carClass = motorsportPhoto?.metadata.carClass ?? ""
        let position = motorsportPhoto?.metadata.position ?? ""
        let colorLabel = motorsportPhoto?.metadata.colorLabel
        let eventName = resolvedEvent?.name ?? annotation.event
        let sessionName = resolvedSession?.name ?? annotation.session
        let cameraName = exif.camera.isEmpty ? (motorsportPhoto?.camera.displayName ?? "") : exif.camera
        let iso = exif.iso > 0 ? exif.iso : Double(motorsportPhoto?.captureSettings.iso ?? 0)

        let tokens = WorkflowRenameTokens(
            event: eventName,
            session: sessionName,
            driver: driver,
            carNumber: carNumber,
            carClass: carClass,
            position: position,
            camera: cameraName,
            date: exif.date ?? motorsportPhoto?.captureDate ?? Date(),
            sequence: sequence,
            sequenceDigits: 4,
            originalStem: stem,
            variantLabel: ""
        )

        return WorkflowBranchPacket(
            sourceURL: url,
            workingURL: url,
            workingIsTemporary: false,
            adjustments: annotation.adjustments ?? PhotoAdjustments(),
            watermark: nil,
            renamedStem: nil,
            artifacts: [],
            renameTokens: tokens,
            rating: rating,
            rejected: rejected,
            colorLabel: colorLabel,
            iso: iso,
            cameraName: cameraName,
            eventName: eventName,
            sessionName: sessionName
        )
    }

    private static func resolvedSaveFilename(for packet: WorkflowBranchPacket) -> String {
        let ext = packet.workingURL.pathExtension
        if let renamed = packet.renamedStem, !renamed.isEmpty {
            return ext.isEmpty ? renamed : "\(renamed).\(ext)"
        }
        return packet.workingURL.lastPathComponent
    }

    private static func sanitizedSlug(_ label: String) -> String {
        let cleaned = label
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return cleaned.isEmpty ? "export" : cleaned
    }

    nonisolated private static func readEXIFInfo(url: URL) -> (iso: Double, camera: String, date: Date?) {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, opts as CFDictionary) as? [CFString: Any] else {
            return (0, "", nil)
        }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue ?? 0
        let camera = (tiff[kCGImagePropertyTIFFModel] as? String) ?? ""
        return (iso, camera, nil)
    }

    private static func defaultBackupRunner(
        config: WorkflowBackupConfig,
        eventID: UUID?,
        sessionID: UUID?,
        jobContext: JobExecutionContext?
    ) async throws -> (summary: String, failures: Int) {
        switch config.target {
        case .preset(let presetID, let presetName):
            guard let preset = BackupPresetStore.shared.presets.first(where: { $0.id == presetID }) else {
                throw RemoteError.protocolError("Backup preset “\(presetName)” was not found.")
            }
            let backupModel = BackupModel()
            let result = try await backupModel.executePresetSynchronously(preset, jobContext: jobContext)
            if result.cancelled {
                throw CancellationError()
            }
            return ("Copied \(result.copied)", result.failures.count)

        case .motorsportDual(let targetRefs):
            let evID = eventID ?? MotorsportLibrary.shared.selectedEventID
            let sessID = sessionID ?? MotorsportLibrary.shared.selectedSessionID
            guard let evID, let sessID else {
                throw RemoteError.protocolError("Select a Motorsport event and session before running dual backup.")
            }
            let resolvedTargets = targetRefs.compactMap {
                $0.resolve(drives: ExternalDriveStore.shared.drives, servers: ServerStore.shared.profiles)
            }
            guard resolvedTargets.count == 2 else {
                throw RemoteError.protocolError("Dual backup targets could not be resolved.")
            }
            let summary = try await MotorsportLibrary.shared.backupSessionSynchronously(
                eventID: evID,
                sessionID: sessID,
                targets: resolvedTargets,
                jobContext: jobContext
            )
            return ("Verified \(summary.verifiedCopies)", summary.failures.count)
        }
    }

    private static func workflowRequiresNetwork(_ workflow: WorkflowDefinition) -> Bool {
        workflow.nodes.filter(\.isEnabled).contains { node in
            switch node.step {
            case .save(let cfg):
                return cfg.destinations.contains { dest in
                    if case .folder(let ref, _) = dest, case .server = ref { return true }
                    return false
                }
            case .backup(let cfg):
                switch cfg.target {
                case .preset:
                    return true
                case .motorsportDual(let refs):
                    return refs.contains {
                        if case .server = $0.location { return true }
                        return false
                    }
                }
            case .openClaw:
                return true
            default:
                return false
            }
        }
    }

    private static func renderOpenClawPrompt(
        _ template: String,
        workflowName: String,
        eventName: String,
        sessionName: String,
        count: Int,
        errorCount: Int,
        fileName: String = "",
        carNumber: String = "",
        driver: String = "",
        rating: Int = 0
    ) -> String {
        template
            .replacingOccurrences(of: "{workflow}", with: workflowName)
            .replacingOccurrences(of: "{event}", with: eventName.isEmpty ? "Unassigned Event" : eventName)
            .replacingOccurrences(of: "{session}", with: sessionName.isEmpty ? "Unassigned Session" : sessionName)
            .replacingOccurrences(of: "{count}", with: String(count))
            .replacingOccurrences(of: "{errors}", with: String(errorCount))
            .replacingOccurrences(of: "{file}", with: fileName)
            .replacingOccurrences(of: "{car}", with: carNumber)
            .replacingOccurrences(of: "{driver}", with: driver)
            .replacingOccurrences(of: "{rating}", with: String(rating))
    }

    private static func buildXMPSidecarData(
        rating: Int,
        colorLabel: MotorsportColorLabel?,
        keywords: [String]
    ) -> Data {
        let escapedKeywords = Set(keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
            .sorted()
            .map { "      <rdf:li>\(xmlEscape($0))</rdf:li>" }
            .joined(separator: "\n")
        let labelElement = colorLabel.map { "   <xmp:Label>\($0.title)</xmp:Label>\n" } ?? ""
        let xmp = """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:dc="http://purl.org/dc/elements/1.1/">
           <xmp:Rating>\(max(0, min(5, rating)))</xmp:Rating>
        \(labelElement)   <dc:subject>
            <rdf:Bag>
        \(escapedKeywords)
            </rdf:Bag>
           </dc:subject>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
        return Data(xmp.utf8)
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private func postWorkflowNotification(
        _ cfg: WorkflowNotifyConfig,
        workflowName: String,
        processedCount: Int,
        errorCount: Int
    ) {
        guard JobManager.shared.guardRails.notificationsEnabled else { return }
        JobNotificationManager.shared.requestAuthorizationIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = cfg.title
        content.body = cfg.messageTemplate
            .replacingOccurrences(of: "{workflow}", with: workflowName)
            .replacingOccurrences(of: "{count}", with: "\(processedCount)")
            .replacingOccurrences(of: "{errors}", with: "\(errorCount)")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "photoforge-wf-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Live 1-Photo Dry-Run Preview

    /// Simulates a workflow on a single sample photo without writing to Files, Photos, NAS, XMP, or Backups.
    /// Full-resolution AI Denoise is skipped by default (`includeDenoise == false`) for instant feedback.
    func dryRunPreview(
        workflow: WorkflowDefinition,
        sampleURL: URL,
        eventID: UUID? = nil,
        sessionID: UUID? = nil,
        includeDenoise: Bool = false
    ) async -> WorkflowDryRunResult {
        let startedAt = Date()
        var traces: [WorkflowDryRunStepTrace] = []
        var warnings: [String] = []
        var denoiseSkipped = false

        let basePreview = await ThumbnailDiskCache.shared.loadAsync(url: sampleURL, maxPixel: 1200)

        guard let orderedNodes = WorkflowGraphValidator.topologicalOrder(nodes: workflow.nodes, edges: workflow.edges) else {
            warnings.append("Workflow “\(workflow.name)” contains a cycle and cannot run.")
            return WorkflowDryRunResult(
                sampleURL: sampleURL,
                originalPreview: basePreview,
                variants: [],
                traces: traces,
                warnings: warnings,
                denoiseWasSkippedForSpeed: false,
                elapsedSeconds: Date().timeIntervalSince(startedAt)
            )
        }

        var outgoing: [UUID: [WorkflowEdge]] = [:]
        var inDegree: [UUID: Int] = Dictionary(uniqueKeysWithValues: orderedNodes.map { ($0.id, 0) })
        let nodeIDs = Set(orderedNodes.map(\.id))
        let nodesByID = Dictionary(uniqueKeysWithValues: orderedNodes.map { ($0.id, $0) })
        for edge in workflow.edges where nodeIDs.contains(edge.fromNodeID) && nodeIDs.contains(edge.toNodeID) {
            outgoing[edge.fromNodeID, default: []].append(edge)
            inDegree[edge.toNodeID, default: 0] += 1
        }
        let rootNodeIDs = Set(orderedNodes.filter { (inDegree[$0.id] ?? 0) == 0 }.map(\.id))

        let library = MotorsportLibrary.shared
        var photosByPath: [String: MotorsportPhoto] = [:]
        photosByPath.reserveCapacity(library.photos.count)
        for photo in library.photos {
            photosByPath[photo.url.standardizedFileURL.path] = photo
        }
        let resolvedEvent = eventID.flatMap { id in library.events.first(where: { $0.id == id }) } ?? library.selectedEvent
        let resolvedSession = sessionID.flatMap { id in resolvedEvent?.sessions.first(where: { $0.id == id }) } ?? library.selectedSession

        let initialPacket = await makeInitialPacket(
            for: sampleURL,
            sequence: 1,
            photosByPath: photosByPath,
            resolvedEvent: resolvedEvent,
            resolvedSession: resolvedSession,
            overlayAnnotations: [:]
        )
        var packetsByNode: [UUID: [WorkflowBranchPacket]] = [:]
        for rootID in rootNodeIDs {
            packetsByNode[rootID] = [initialPacket]
        }

        var variantPreviews: [WorkflowDryRunVariantPreview] = []
        var variantIndexByID: [UUID: Int] = [:]
        var tempURLsToCleanup: [URL] = []
        defer {
            for tempURL in tempURLsToCleanup {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        for node in orderedNodes {
            let incomingPackets = packetsByNode[node.id] ?? []
            guard !incomingPackets.isEmpty else { continue }

            if !node.isEnabled {
                traces.append(WorkflowDryRunStepTrace(
                    nodeID: node.id,
                    label: node.label,
                    stepKind: node.step.kind.title,
                    status: .skippedDisabled,
                    detail: "Disabled step — passed through unchanged."
                ))
                for edge in outgoing[node.id] ?? [] {
                    for packet in incomingPackets {
                        if let cond = edge.condition, !passesFilter(cond, packet: packet) { continue }
                        packetsByNode[edge.toNodeID, default: []].append(packet)
                    }
                }
                continue
            }

            var outgoingPackets: [WorkflowBranchPacket] = []

            for packet in incomingPackets {
                var next = packet
                let ext = packet.workingURL.pathExtension.uppercased()
                let isVideo = Self.videoExtensions.contains(ext)

                switch node.step {
                case .filter(let cfg):
                    let filterSummary = WorkflowStepConfig.filter(cfg).summary
                    if passesFilter(cfg, packet: packet) {
                        traces.append(WorkflowDryRunStepTrace(
                            nodeID: node.id,
                            label: node.label,
                            stepKind: node.step.kind.title,
                            status: .executed,
                            detail: "Matched filter (\(filterSummary))."
                        ))
                        outgoingPackets.append(next)
                    } else {
                        traces.append(WorkflowDryRunStepTrace(
                            nodeID: node.id,
                            label: node.label,
                            stepKind: node.step.kind.title,
                            status: .filteredOut,
                            detail: "Did not match filter (\(filterSummary)) — branch stopped."
                        ))
                    }

                case .denoise(let cfg):
                    if isVideo || !ImportedFileStore.denoisableExtensions.contains(ext) {
                        traces.append(WorkflowDryRunStepTrace(
                            nodeID: node.id,
                            label: node.label,
                            stepKind: node.step.kind.title,
                            status: .simulated,
                            detail: "Non-RAW input — denoise step skipped."
                        ))
                        outgoingPackets.append(next)
                    } else if !includeDenoise {
                        denoiseSkipped = true
                        traces.append(WorkflowDryRunStepTrace(
                            nodeID: node.id,
                            label: node.label,
                            stepKind: node.step.kind.title,
                            status: .skippedFastMode,
                            detail: "Skipped \(cfg.model.title) (\(Int(cfg.strength * 100))%) for fast preview. Enable “Include Full Denoise” to run AI denoise."
                        ))
                        outgoingPackets.append(next)
                    } else {
                        do {
                            let denoisedURL = FileManager.default.temporaryDirectory
                                .appendingPathComponent("PhotoForge-WFDryRun-\(UUID().uuidString)")
                                .appendingPathExtension("dng")
                            tempURLsToCleanup.append(denoisedURL)
                            let settings = DenoiseSettings(strength: cfg.strength, isoOverride: cfg.isoOverride)
                            let srcURL = packet.workingURL
                            let cancelFlag = CancelFlag()
                            let task = Task.detached(priority: .userInitiated) {
                                try DenoisePipeline.process(
                                    url: srcURL,
                                    model: cfg.model,
                                    destination: denoisedURL,
                                    computeUnits: AppRuntimeState.shared.isBackgrounded ? .cpuOnly : .cpuAndNeuralEngine,
                                    settings: settings,
                                    xmpData: nil,
                                    progress: { _ in },
                                    isCancelled: { cancelFlag.cancelled },
                                    computeUnitsProvider: {
                                        AppRuntimeState.shared.isBackgrounded ? .cpuOnly : .cpuAndNeuralEngine
                                    },
                                    softwareRendererProvider: {
                                        AppRuntimeState.shared.isBackgrounded
                                    },
                                    pauseGate: {
                                        AppRuntimeState.shared.shouldPauseCPUHeavyWork
                                    }
                                )
                            }
                            try await withTaskCancellationHandler {
                                _ = try await task.value
                            } onCancel: {
                                cancelFlag.cancelled = true
                                task.cancel()
                            }
                            next.workingURL = denoisedURL
                            next.workingIsTemporary = true
                            traces.append(WorkflowDryRunStepTrace(
                                nodeID: node.id,
                                label: node.label,
                                stepKind: node.step.kind.title,
                                status: .executed,
                                detail: "Ran \(cfg.model.title) (\(Int(cfg.strength * 100))%) in memory/temp."
                            ))
                            outgoingPackets.append(next)
                        } catch {
                            warnings.append("Denoise failed: \(error.localizedDescription)")
                            traces.append(WorkflowDryRunStepTrace(
                                nodeID: node.id,
                                label: node.label,
                                stepKind: node.step.kind.title,
                                status: .error,
                                detail: error.localizedDescription
                            ))
                            outgoingPackets.append(next)
                        }
                    }

                case .adjustments(let cfg):
                    if isVideo {
                        traces.append(WorkflowDryRunStepTrace(
                            nodeID: node.id,
                            label: node.label,
                            stepKind: node.step.kind.title,
                            status: .simulated,
                            detail: "Video clip — adjustments skipped."
                        ))
                        outgoingPackets.append(next)
                        continue
                    }
                    var merged = cfg.adjustments
                    if cfg.includeExistingItemAdjustments {
                        let remoteItem = RemoteItem(
                            name: packet.sourceURL.lastPathComponent,
                            path: packet.sourceURL.path,
                            isDirectory: false,
                            size: 0,
                            modified: nil
                        )
                        if let saved = PhotoAnnotationStore.annotation(for: remoteItem, in: .local).adjustments {
                            merged = saved
                        }
                    }
                    if let explicitLut = cfg.lutID {
                        merged.lutID = explicitLut
                        merged.lutIntensity = cfg.lutIntensity
                    }
                    next.adjustments = merged
                    let lutNote = merged.lutID.flatMap { id in
                        CubeLUTRuntimeResolver.shared.presetName(for: id)
                    }.map { " + LUT “\($0)”" } ?? ""
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .executed,
                        detail: "Applied adjustments\(lutNote)."
                    ))
                    outgoingPackets.append(next)

                case .watermark(let cfg):
                    next.watermark = cfg
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .executed,
                        detail: "Staged watermark “\(cfg.text)” (\(cfg.position.title))."
                    ))
                    outgoingPackets.append(next)

                case .rename(let cfg):
                    var tokens = packet.renameTokens
                    tokens.sequence = max(1, cfg.sequenceStart)
                    tokens.sequenceDigits = cfg.sequenceDigits
                    let stem = WorkflowGraphValidator.resolveRenameTemplate(cfg.pattern, tokens: tokens)
                    next.renamedStem = stem
                    next.artifacts = packet.artifacts.map { art in
                        var copy = art
                        let variantSuffix = packet.artifacts.count > 1
                            ? "_\(Self.sanitizedSlug(art.variantLabel))"
                            : ""
                        copy.filename = "\(stem)\(variantSuffix).\(art.format.fileExtension)"
                        if let vid = art.variantID, let idx = variantIndexByID[vid] {
                            variantPreviews[idx].resolvedFilename = copy.filename
                        }
                        return copy
                    }
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .executed,
                        detail: "Resolved filename stem → “\(stem)”."
                    ))
                    outgoingPackets.append(next)

                case .export(let cfg):
                    if isVideo {
                        traces.append(WorkflowDryRunStepTrace(
                            nodeID: node.id,
                            label: node.label,
                            stepKind: node.step.kind.title,
                            status: .simulated,
                            detail: "Video clip — still image export skipped."
                        ))
                        outgoingPackets.append(next)
                        continue
                    }
                    let workingPreview: UIImage?
                    if packet.workingURL.standardizedFileURL == sampleURL.standardizedFileURL {
                        workingPreview = basePreview
                    } else {
                        let previewURL = packet.workingURL
                        workingPreview = await Task.detached(priority: .utility) { () -> UIImage? in
                            let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                            guard let src = CGImageSourceCreateWithURL(previewURL as CFURL, opts as CFDictionary) else {
                                return nil
                            }
                            let thumbOpts: [CFString: Any] = [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceCreateThumbnailWithTransform: true,
                                kCGImageSourceThumbnailMaxPixelSize: 1200,
                                kCGImageSourceShouldCache: false
                            ]
                            return CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary).map(UIImage.init(cgImage:))
                        }.value ?? basePreview
                    }
                    let lutCube = packet.adjustments.lutID.flatMap { CubeLUTRuntimeResolver.shared.preparedCube(for: $0) }
                    var generated: [WorkflowExportedArtifact] = []

                    for variant in cfg.variants {
                        var tokens = packet.renameTokens
                        tokens.variantLabel = Self.sanitizedSlug(variant.label)
                        let baseStem = packet.renamedStem ?? tokens.originalStem
                        let suffix = cfg.variants.count > 1 ? "_\(Self.sanitizedSlug(variant.label))" : ""
                        let outName = "\(baseStem)\(suffix).\(variant.format.fileExtension)"
                        let activeWM = variant.watermarkOverride ?? packet.watermark
                        let adjustmentsCopy = packet.adjustments
                        let maxEdgeCopy = variant.maxLongEdge
                        let rendered = await Task.detached(priority: .userInitiated) {
                            Self.renderDryRunPreviewImage(
                                baseImage: workingPreview,
                                adjustments: adjustmentsCopy,
                                lutCube: lutCube,
                                watermark: activeWM,
                                maxLongEdge: maxEdgeCopy
                            )
                        }.value
                        generated.append(WorkflowExportedArtifact(
                            variantID: variant.id,
                            variantLabel: variant.label,
                            url: packet.workingURL,
                            filename: outName,
                            format: variant.format,
                            isTemporary: false
                        ))
                        let previewEntry = WorkflowDryRunVariantPreview(
                            variantLabel: variant.label,
                            format: variant.format,
                            resolvedFilename: outName,
                            destinations: [],
                            previewImage: rendered
                        )
                        variantIndexByID[variant.id] = variantPreviews.count
                        variantPreviews.append(previewEntry)
                    }
                    next.artifacts = generated
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .executed,
                        detail: "Rendered \(cfg.variants.count) preview variant\(cfg.variants.count == 1 ? "" : "s") in memory."
                    ))
                    outgoingPackets.append(next)

                case .save(let cfg):
                    let destTitles = cfg.destinations.map(\.title)
                    if packet.artifacts.isEmpty {
                        let fallbackName = Self.resolvedSaveFilename(for: packet)
                        let lutCube = packet.adjustments.lutID.flatMap { CubeLUTRuntimeResolver.shared.preparedCube(for: $0) }
                        let adjustmentsCopy = packet.adjustments
                        let watermarkCopy = packet.watermark
                        let rendered = await Task.detached(priority: .userInitiated) {
                            Self.renderDryRunPreviewImage(
                                baseImage: basePreview,
                                adjustments: adjustmentsCopy,
                                lutCube: lutCube,
                                watermark: watermarkCopy,
                                maxLongEdge: nil
                            )
                        }.value
                        variantPreviews.append(WorkflowDryRunVariantPreview(
                            variantLabel: "Original",
                            format: .dng,
                            resolvedFilename: fallbackName,
                            destinations: destTitles,
                            previewImage: rendered
                        ))
                    } else {
                        let wanted = Set(cfg.selectedVariantIDs)
                        for art in packet.artifacts {
                            if !wanted.isEmpty, let vid = art.variantID, !wanted.contains(vid) { continue }
                            if let vid = art.variantID, let idx = variantIndexByID[vid] {
                                for title in destTitles where !variantPreviews[idx].destinations.contains(title) {
                                    variantPreviews[idx].destinations.append(title)
                                }
                            }
                        }
                    }
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .simulated,
                        detail: "Would save to: \(destTitles.isEmpty ? "None" : destTitles.joined(separator: ", ")) (no files written)."
                    ))
                    outgoingPackets.append(next)

                case .writeMetadata(let cfg):
                    var parts: [String] = []
                    if let r = cfg.setRating { parts.append("rating \(r)★") }
                    if cfg.writeXMPSidecar { parts.append("XMP sidecar") }
                    if !cfg.appendKeywords.isEmpty { parts.append("\(cfg.appendKeywords.count) keywords") }
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .simulated,
                        detail: "Would write \(parts.isEmpty ? "metadata" : parts.joined(separator: ", ")) (no files written)."
                    ))
                    outgoingPackets.append(next)

                case .backup(let cfg):
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .simulated,
                        detail: "Would run backup (\(WorkflowStepConfig.backup(cfg).summary)) — skipped in dry-run."
                    ))
                    outgoingPackets.append(next)

                case .notify(let cfg):
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .simulated,
                        detail: "Would send notification “\(cfg.title)” — skipped in dry-run."
                    ))
                    outgoingPackets.append(next)

                case .openClaw(let cfg):
                    let sessionLabel = cfg.sessionKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
                    let session = sessionLabel.isEmpty ? "default" : sessionLabel
                    let attachInfo = cfg.attachThumbnails ? "up to \(cfg.maxAttachedThumbnails) preview(s)" : "no previews"
                    traces.append(WorkflowDryRunStepTrace(
                        nodeID: node.id,
                        label: node.label,
                        stepKind: node.step.kind.title,
                        status: .simulated,
                        detail: "Would send \(cfg.executionMode.title) prompt to OpenClaw session “\(session)” (\(attachInfo)) — skipped in dry-run."
                    ))
                    outgoingPackets.append(next)
                }
            }

            guard !outgoingPackets.isEmpty else { continue }
            for edge in outgoing[node.id] ?? [] {
                for packet in outgoingPackets {
                    if let cond = edge.condition, !passesFilter(cond, packet: packet) {
                        let targetName = nodesByID[edge.toNodeID]?.label ?? "Next Step"
                        let badge = edge.conditionBadge ?? WorkflowStepConfig.filter(cond).summary
                        traces.append(WorkflowDryRunStepTrace(
                            nodeID: edge.toNodeID,
                            label: "Branch → \(targetName)",
                            stepKind: "Condition",
                            status: .filteredOut,
                            detail: "Skipped branch (\(badge)) — sample did not match."
                        ))
                        continue
                    }
                    if let filterID = edge.variantFilterID {
                        let matched = packet.artifacts.filter { $0.variantID == filterID }
                        guard !matched.isEmpty else { continue }
                        var filteredPacket = packet
                        filteredPacket.artifacts = matched
                        packetsByNode[edge.toNodeID, default: []].append(filteredPacket)
                    } else {
                        packetsByNode[edge.toNodeID, default: []].append(packet)
                    }
                }
            }
        }

        // If the workflow had no Export or Save step, still render an adjusted preview if adjustments/watermark changed.
        if variantPreviews.isEmpty, let basePreview {
            let finalPacket = orderedNodes.reversed().compactMap { packetsByNode[$0.id]?.first }.first ?? initialPacket
            let lutCube = finalPacket.adjustments.lutID.flatMap { CubeLUTRuntimeResolver.shared.preparedCube(for: $0) }
            let adjustmentsCopy = finalPacket.adjustments
            let watermarkCopy = finalPacket.watermark
            let rendered = await Task.detached(priority: .userInitiated) {
                Self.renderDryRunPreviewImage(
                    baseImage: basePreview,
                    adjustments: adjustmentsCopy,
                    lutCube: lutCube,
                    watermark: watermarkCopy,
                    maxLongEdge: nil
                )
            }.value
            variantPreviews.append(WorkflowDryRunVariantPreview(
                variantLabel: "Preview",
                format: .jpeg,
                resolvedFilename: Self.resolvedSaveFilename(for: finalPacket),
                destinations: [],
                previewImage: rendered
            ))
        }

        return WorkflowDryRunResult(
            sampleURL: sampleURL,
            originalPreview: basePreview,
            variants: variantPreviews,
            traces: traces,
            warnings: warnings,
            denoiseWasSkippedForSpeed: denoiseSkipped,
            elapsedSeconds: Date().timeIntervalSince(startedAt)
        )
    }

    nonisolated private static func renderDryRunPreviewImage(
        baseImage: UIImage?,
        adjustments: PhotoAdjustments,
        lutCube: PreparedColorCube?,
        watermark: WorkflowWatermarkConfig?,
        maxLongEdge: Int?
    ) -> UIImage? {
        guard let baseImage else { return nil }
        guard var ciImage = CIImage(image: baseImage) else { return baseImage }
        if !adjustments.isIdentity || lutCube != nil {
            ciImage = PhotoAdjustmentRenderer.apply(adjustments, to: ciImage, lutCube: lutCube)
        }
        if let watermark {
            ciImage = WatermarkRenderer.apply(watermark, to: ciImage)
        }
        if let maxEdge = maxLongEdge, maxEdge > 0 {
            let capped = CGFloat(min(maxEdge, 1200))
            let extent = ciImage.extent
            let longSide = max(extent.width, extent.height)
            if longSide > capped, longSide > 0 {
                let scale = capped / longSide
                ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
        }
        let extent = ciImage.extent
        guard extent.width > 0, extent.height > 0,
              let cgImage = PhotoAdjustmentRenderer.context.createCGImage(ciImage, from: extent) else {
            return baseImage
        }
        return UIImage(cgImage: cgImage)
    }
}

enum WorkflowDryRunStepStatus: String, Sendable {
    case executed
    case simulated
    case filteredOut
    case skippedDisabled
    case skippedFastMode
    case error

    var symbolName: String {
        switch self {
        case .executed: return "checkmark.circle.fill"
        case .simulated: return "eye.circle.fill"
        case .filteredOut: return "line.3.horizontal.decrease.circle"
        case .skippedDisabled: return "pause.circle"
        case .skippedFastMode: return "bolt.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }
}

struct WorkflowDryRunStepTrace: Identifiable, Sendable {
    let id = UUID()
    let nodeID: UUID
    let label: String
    let stepKind: String
    let status: WorkflowDryRunStepStatus
    let detail: String
}

struct WorkflowDryRunVariantPreview: Identifiable {
    let id = UUID()
    let variantLabel: String
    let format: WorkflowExportFormat
    var resolvedFilename: String
    var destinations: [String]
    let previewImage: UIImage?
}

struct WorkflowDryRunResult {
    let sampleURL: URL
    let originalPreview: UIImage?
    let variants: [WorkflowDryRunVariantPreview]
    let traces: [WorkflowDryRunStepTrace]
    let warnings: [String]
    let denoiseWasSkippedForSpeed: Bool
    let elapsedSeconds: Double
}
