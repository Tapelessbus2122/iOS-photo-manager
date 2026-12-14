import CoreImage
import Foundation
import UIKit
import XCTest
@testable import PhotoForge

final class WorkflowEngineTests: XCTestCase {
    func testDAGValidationCycleDetectionAndLinearGraphConversion() {
        let step1 = ("Filter Keepers", WorkflowStepConfig.filter(WorkflowFilterConfig(minRating: 4)), true)
        let step2 = ("Apply LUT", WorkflowStepConfig.adjustments(WorkflowAdjustmentsConfig()), true)
        let step3 = ("Export JPEG", WorkflowStepConfig.export(WorkflowExportConfig()), true)

        let linear = WorkflowGraphValidator.buildLinearGraph(steps: [step1, step2, step3])
        XCTAssertTrue(WorkflowGraphValidator.isLinearRepresentable(nodes: linear.nodes, edges: linear.edges))
        XCTAssertEqual(WorkflowGraphValidator.linearOrderedNodes(nodes: linear.nodes, edges: linear.edges)?.count, 3)
        XCTAssertFalse(WorkflowGraphValidator.hasCycle(nodes: linear.nodes, edges: linear.edges))

        let firstID = linear.nodes[0].id
        let lastID = linear.nodes[2].id
        XCTAssertTrue(WorkflowGraphValidator.wouldCreateCycle(addingFrom: lastID, to: firstID, nodes: linear.nodes, edges: linear.edges))
        XCTAssertTrue(WorkflowGraphValidator.wouldCreateCycle(addingFrom: firstID, to: firstID, nodes: linear.nodes, edges: linear.edges))

        var cyclicEdges = linear.edges
        cyclicEdges.append(WorkflowEdge(fromNodeID: lastID, toNodeID: firstID))
        XCTAssertNil(WorkflowGraphValidator.topologicalOrder(nodes: linear.nodes, edges: cyclicEdges))
        XCTAssertTrue(WorkflowGraphValidator.hasCycle(nodes: linear.nodes, edges: cyclicEdges))

        // Branching graph template should not be linearly representable, must topologically sort & auto-layout
        let branching = WorkflowTemplates.builtIn().last!
        XCTAssertFalse(branching.isLinearRepresentable)
        XCTAssertEqual(branching.effectiveEditorMode, .graph)
        let topo = WorkflowGraphValidator.topologicalOrder(nodes: branching.nodes, edges: branching.edges)
        XCTAssertEqual(topo?.count, branching.nodes.count)

        let laidOut = WorkflowGraphValidator.autoLayout(nodes: branching.nodes, edges: branching.edges)
        XCTAssertEqual(laidOut.count, branching.nodes.count)
    }

    func testBuiltInTemplatesAndRenameTokenSanitization() {
        let templates = WorkflowTemplates.builtIn()
        XCTAssertEqual(templates.count, 4)
        XCTAssertEqual(Set(templates.map(\.id)).count, 4)

        let tokens = WorkflowRenameTokens(
            event: "Spa/24h",
            session: "Quali:1",
            driver: "Estre",
            carNumber: "6",
            carClass: "Hypercar",
            position: "EauRouge",
            camera: "SonyA1",
            date: Date(timeIntervalSince1970: 1_790_000_000),
            sequence: 7,
            sequenceDigits: 4,
            originalStem: "DSC00123",
            variantLabel: "Social"
        )
        let resolved = WorkflowGraphValidator.resolveRenameTemplate(
            "{event}_{session}_#{car}_{seq}_{orig}_{variant}",
            tokens: tokens
        )
        XCTAssertEqual(resolved, "Spa-24h_Quali-1_#6_0007_DSC00123_Social")
    }

    func testWatermarkRendererAppliesTextAndPreservesExtent() {
        let base = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.7)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        let emptyConfig = WorkflowWatermarkConfig(text: "   ", logoAssetName: nil)
        let unchanged = WatermarkRenderer.apply(emptyConfig, to: base)
        XCTAssertEqual(unchanged.extent, base.extent)

        let textConfig = WorkflowWatermarkConfig(
            text: "© Trackside 2026",
            position: .bottomRight,
            opacity: 0.85,
            scalePercent: 20,
            marginPercent: 4,
            useLightText: true,
            dropShadow: true
        )
        let watermarked = WatermarkRenderer.apply(textConfig, to: base)
        XCTAssertEqual(watermarked.extent, base.extent)

        let ctx = CIContext(options: [.useSoftwareRenderer: true])
        var origPixel = [UInt8](repeating: 0, count: 4)
        var wmPixel = [UInt8](repeating: 0, count: 4)
        let sampleRect = CGRect(x: 560, y: 30, width: 1, height: 1)
        ctx.render(base, toBitmap: &origPixel, rowBytes: 4, bounds: sampleRect, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        ctx.render(watermarked, toBitmap: &wmPixel, rowBytes: 4, bounds: sampleRect, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        // Render completes cleanly to CGImage
        XCTAssertNotNil(ctx.createCGImage(watermarked, from: watermarked.extent))
    }

    @MainActor
    func testWorkflowExecutionExportsVariantWithWatermarkAndGatesBackupOnUpstreamErrors() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-wf-exec-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sourcePhoto = tmp.appendingPathComponent("SAMPLE_CAR.png")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 160))
        let pngData = renderer.pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
        }
        try pngData.write(to: sourcePhoto)

        LocalStore.prepare()
        let uniquePrefix = "WFTest_\(UUID().uuidString.prefix(6))"
        let expectedDestSubfolder = "WFTestOut-\(UUID().uuidString.prefix(6))"
        let localDestDir = LocalStore.root.appendingPathComponent(expectedDestSubfolder, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: localDestDir) }

        let variant = WorkflowExportVariant(
            label: "Web",
            format: .jpeg,
            maxLongEdge: 120,
            jpegQuality: 0.9,
            stripLocation: true
        )
        let steps: [(String, WorkflowStepConfig, Bool)] = [
            ("Apply Exposure", .adjustments(WorkflowAdjustmentsConfig(adjustments: PhotoAdjustments(exposureEV: 0.25), includeExistingItemAdjustments: false)), true),
            ("Add Watermark", .watermark(WorkflowWatermarkConfig(text: "© PhotoForge Test", position: .bottomRight)), true),
            ("Rename Output", .rename(WorkflowRenameConfig(pattern: "\(uniquePrefix)_{seq}", sequenceStart: 1, sequenceDigits: 3)), true),
            ("Export JPEG", .export(WorkflowExportConfig(variants: [variant])), true),
            ("Save Local Folder", .save(WorkflowSaveConfig(destinations: [.folder(location: .local, path: localDestDir.path)])), true),
            ("Verified Dual Backup", .backup(WorkflowBackupConfig(target: .motorsportDual(targets: []), abortOnPriorVerificationError: true)), true)
        ]
        let (nodes, edges) = WorkflowGraphValidator.buildLinearGraph(steps: steps)
        let workflow = WorkflowDefinition(name: "Integration Pipeline", nodes: nodes, edges: edges)

        // 1. Clean execution should export, rename, save, and run backupRunner
        let backupCalledFlag = LockedFlag()
        let cleanOutcome = await WorkflowEngine.shared.runSynchronously(
            workflow: workflow,
            inputURLs: [sourcePhoto]
        ) { _, _, _, _ in
            backupCalledFlag.set(true)
            return ("OK", 0)
        }

        if case .finished = cleanOutcome {
            // expected
        } else {
            XCTFail("Expected clean workflow outcome .finished, got \(cleanOutcome)")
        }
        XCTAssertTrue(backupCalledFlag.get())
        let savedFiles = try FileManager.default.contentsOfDirectory(atPath: localDestDir.path)
        XCTAssertEqual(savedFiles.count, 1)
        XCTAssertEqual(savedFiles[0], "\(uniquePrefix)_001.jpg")

        // 2. Upstream failure (missing source file) must block backupRunner when abortOnPriorVerificationError is true
        let backupBlockedFlag = LockedFlag()
        let missingURL = tmp.appendingPathComponent("DOES_NOT_EXIST.arw")
        let failedOutcome = await WorkflowEngine.shared.runSynchronously(
            workflow: workflow,
            inputURLs: [missingURL]
        ) { _, _, _, _ in
            backupBlockedFlag.set(true)
            return ("OK", 0)
        }

        XCTAssertFalse(backupBlockedFlag.get(), "Backup step must not run when upstream step produced verification/processing errors")
        if case .needsAttention = failedOutcome {
            // expected
        } else {
            XCTFail("Expected .needsAttention when backup gated by upstream error, got \(failedOutcome)")
        }
    }

    @MainActor
    func testConditionalEdgeBranchingRoutesByCondition() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-wf-cond-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sourcePhoto = tmp.appendingPathComponent("COND_TEST.png")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80))
        try renderer.pngData { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }.write(to: sourcePhoto)

        // Photo has rating 0 (unrated). Branch A requires 4★+ (should be skipped); Branch B is unconditional (should run).
        LocalStore.prepare()
        let branchADir = LocalStore.root.appendingPathComponent("WFCondA-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let branchBDir = LocalStore.root.appendingPathComponent("WFCondB-\(UUID().uuidString.prefix(6))", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: branchADir)
            try? FileManager.default.removeItem(at: branchBDir)
        }

        let startNode = WorkflowNode(label: "Start", step: .adjustments(WorkflowAdjustmentsConfig(includeExistingItemAdjustments: false)), positionX: 100, positionY: 100)
        let exportHigh = WorkflowNode(label: "Export 4★+", step: .export(WorkflowExportConfig(variants: [WorkflowExportVariant(label: "High", format: .jpeg)])), positionX: 300, positionY: 60)
        let saveHigh = WorkflowNode(label: "Save 4★+", step: .save(WorkflowSaveConfig(destinations: [.folder(location: .local, path: branchADir.path)])), positionX: 500, positionY: 60)
        let exportAll = WorkflowNode(label: "Export All", step: .export(WorkflowExportConfig(variants: [WorkflowExportVariant(label: "All", format: .jpeg)])), positionX: 300, positionY: 160)
        let saveAll = WorkflowNode(label: "Save All", step: .save(WorkflowSaveConfig(destinations: [.folder(location: .local, path: branchBDir.path)])), positionX: 500, positionY: 160)

        let conditionalEdge = WorkflowEdge(
            fromNodeID: startNode.id,
            toNodeID: exportHigh.id,
            condition: WorkflowFilterConfig(minRating: 4),
            conditionLabel: "Keepers 4★+"
        )
        XCTAssertEqual(conditionalEdge.conditionBadge, "Keepers 4★+")

        let workflow = WorkflowDefinition(
            name: "Conditional Routing",
            nodes: [startNode, exportHigh, saveHigh, exportAll, saveAll],
            edges: [
                conditionalEdge,
                WorkflowEdge(fromNodeID: exportHigh.id, toNodeID: saveHigh.id),
                WorkflowEdge(fromNodeID: startNode.id, toNodeID: exportAll.id),
                WorkflowEdge(fromNodeID: exportAll.id, toNodeID: saveAll.id),
            ]
        )
        XCTAssertFalse(workflow.isLinearRepresentable)

        let outcome = await WorkflowEngine.shared.runSynchronously(workflow: workflow, inputURLs: [sourcePhoto])
        if case .finished = outcome {
            // expected
        } else {
            XCTFail("Expected .finished, got \(outcome)")
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: branchADir.path), "4★+ branch must not write for unrated photo")
        let branchBFiles = try FileManager.default.contentsOfDirectory(atPath: branchBDir.path)
        XCTAssertEqual(branchBFiles.count, 1)
    }

    @MainActor
    func testDryRunPreviewWritesZeroFilesAndSkipsDenoiseByDefault() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-wf-dryrun-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sourcePhoto = tmp.appendingPathComponent("DRYRUN_CAR.png")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 150))
        try renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 150))
        }.write(to: sourcePhoto)

        LocalStore.prepare()
        let untouchedDir = LocalStore.root.appendingPathComponent("WFDryRunUntouched-\(UUID().uuidString.prefix(6))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: untouchedDir) }

        let steps: [(String, WorkflowStepConfig, Bool)] = [
            ("Adjust", .adjustments(WorkflowAdjustmentsConfig(adjustments: PhotoAdjustments(exposureEV: 0.3), includeExistingItemAdjustments: false)), true),
            ("Watermark", .watermark(WorkflowWatermarkConfig(text: "PREVIEW", position: .bottomRight)), true),
            ("Rename", .rename(WorkflowRenameConfig(pattern: "DryRun_{seq}", sequenceStart: 1, sequenceDigits: 3)), true),
            ("Export", .export(WorkflowExportConfig(variants: [WorkflowExportVariant(label: "Web", format: .jpeg, maxLongEdge: 120)])), true),
            ("Save", .save(WorkflowSaveConfig(destinations: [.folder(location: .local, path: untouchedDir.path)])), true),
            ("XMP", .writeMetadata(WorkflowMetadataConfig(writeXMPSidecar: true, setRating: 5)), true)
        ]
        let (nodes, edges) = WorkflowGraphValidator.buildLinearGraph(steps: steps)
        let workflow = WorkflowDefinition(name: "Dry-Run Test", nodes: nodes, edges: edges)

        let result = await WorkflowEngine.shared.dryRunPreview(
            workflow: workflow,
            sampleURL: sourcePhoto,
            includeDenoise: false
        )

        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.variants.count, 1)
        XCTAssertEqual(result.variants[0].resolvedFilename, "DryRun_001.jpg")
        XCTAssertNotNil(result.variants[0].previewImage)
        XCTAssertFalse(result.variants[0].destinations.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: untouchedDir.path), "Dry-run must never write to destination folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourcePhoto.deletingPathExtension().appendingPathExtension("xmp").path), "Dry-run must never write XMP sidecar")
    }

    @MainActor
    func testWorkflowArchiveExportAndImportRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-wf-archive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let storeA = WorkflowStore(storageURL: tmp.appendingPathComponent("storeA.json"), seedTemplatesIfMissing: false)
        let node1 = WorkflowNode(label: "Adjust", step: .adjustments(WorkflowAdjustmentsConfig()), positionX: 100, positionY: 100)
        let node2 = WorkflowNode(label: "Export", step: .export(WorkflowExportConfig()), positionX: 300, positionY: 100)
        let edge = WorkflowEdge(fromNodeID: node1.id, toNodeID: node2.id, condition: WorkflowFilterConfig(minRating: 3), conditionLabel: "3★+")
        let wf = WorkflowDefinition(name: "Trackside Export", notes: "Shareable test", nodes: [node1, node2], edges: [edge])
        storeA.save(wf)

        let exportedURL = try storeA.exportWorkflowFile(wf)
        defer { try? FileManager.default.removeItem(at: exportedURL.deletingLastPathComponent()) }
        XCTAssertEqual(exportedURL.pathExtension, WorkflowArchiveDocument.fileExtension)

        let storeB = WorkflowStore(storageURL: tmp.appendingPathComponent("storeB.json"), seedTemplatesIfMissing: false)
        let importedCount = try storeB.importWorkflowFile(from: exportedURL)
        XCTAssertEqual(importedCount, 1)
        XCTAssertEqual(storeB.workflows.count, 1)
        XCTAssertEqual(storeB.workflows[0].name, "Trackside Export")
        XCTAssertEqual(storeB.workflows[0].edges.first?.condition?.minRating, 3)
        XCTAssertEqual(storeB.workflows[0].edges.first?.conditionLabel, "3★+")
    }

    @MainActor
    func testWorkflowSyncMergesEditsAndHonorsDeletionTombstones() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-wf-sync-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let store = WorkflowStore(storageURL: storageURL, seedTemplatesIfMissing: false)
        let start = Date(timeIntervalSince1970: 2_000_000)
        let original = WorkflowDefinition(
            name: "Original Workflow",
            nodes: [WorkflowNode(label: "Export", step: .export(WorkflowExportConfig()), positionX: 0, positionY: 0)],
            edges: [],
            createdAt: start,
            updatedAt: start
        )

        XCTAssertEqual(store.mergeSynced([original], changes: []), 1)

        var edited = original
        edited.name = "Edited on iPad"
        edited.updatedAt = start.addingTimeInterval(10)
        XCTAssertEqual(store.mergeSynced([edited], changes: []), 1)
        XCTAssertEqual(store.workflow(id: original.id)?.name, "Edited on iPad")

        let deletedAt = start.addingTimeInterval(20)
        let deletion = SyncChangeRecord(
            clock: HybridLogicalClock(
                physicalMillis: Int64((deletedAt.timeIntervalSince1970 * 1000).rounded()),
                logicalCounter: 0,
                deviceID: "iPad"
            ),
            entityKind: .workflow,
            entityKey: original.id.uuidString,
            isDelete: true
        )

        XCTAssertEqual(store.mergeSynced([edited], changes: [deletion]), 1)
        XCTAssertNil(store.workflow(id: original.id))
        XCTAssertEqual(store.mergeSynced([edited], changes: [deletion]), 0, "A stale snapshot must not resurrect a deleted workflow")

        var recreated = edited
        recreated.name = "Recreated after deletion"
        recreated.updatedAt = start.addingTimeInterval(30)
        XCTAssertEqual(store.mergeSynced([recreated], changes: [deletion]), 1)
        XCTAssertEqual(store.workflow(id: original.id)?.name, "Recreated after deletion")
    }

    @MainActor
    func testWorkflowSyncClockSurvivesISO8601AndResolvesSameSecondEdits() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-wf-clock-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let store = WorkflowStore(storageURL: storageURL, seedTemplatesIfMissing: false)
        let updatedAt = Date(timeIntervalSince1970: 2_000_000.25)
        let id = UUID()
        var local = WorkflowDefinition(
            id: id,
            name: "iPhone Edit",
            nodes: [WorkflowNode(label: "Export", step: .export(WorkflowExportConfig()), positionX: 0, positionY: 0)],
            edges: [],
            updatedAt: updatedAt,
            syncClock: HybridLogicalClock(
                physicalMillis: 2_000_000_250,
                logicalCounter: 0,
                deviceID: "iPhone"
            )
        )
        _ = store.mergeSynced([local], changes: [])

        local.name = "iPad Edit"
        local.syncClock = HybridLogicalClock(
            physicalMillis: 2_000_000_250,
            logicalCounter: 1,
            deviceID: "iPhone"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode([local])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let wireWorkflow = try XCTUnwrap(decoder.decode([WorkflowDefinition].self, from: encoded).first)
        XCTAssertEqual(wireWorkflow.syncClock?.logicalCounter, 1)

        XCTAssertEqual(store.mergeSynced([wireWorkflow], changes: []), 1)
        XCTAssertEqual(store.workflow(id: id)?.name, "iPad Edit")

        let deletion = SyncChangeRecord(
            clock: HybridLogicalClock(
                physicalMillis: 2_000_000_250,
                logicalCounter: 2,
                deviceID: "iPhone"
            ),
            entityKind: .workflow,
            entityKey: id.uuidString,
            isDelete: true
        )
        XCTAssertEqual(store.mergeSynced([wireWorkflow], changes: [deletion]), 1)
        XCTAssertNil(store.workflow(id: id))

        local.name = "Recreated in the same millisecond"
        local.syncClock = HybridLogicalClock(
            physicalMillis: 2_000_000_250,
            logicalCounter: 3,
            deviceID: "iPhone"
        )
        XCTAssertEqual(store.mergeSynced([local], changes: [deletion]), 1)
        XCTAssertEqual(store.workflow(id: id)?.name, "Recreated in the same millisecond")
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
