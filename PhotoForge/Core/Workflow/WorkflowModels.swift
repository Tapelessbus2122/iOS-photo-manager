import CoreGraphics
import Foundation

enum WorkflowEditorMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case linear
    case graph

    var id: String { rawValue }

    var title: String {
        switch self {
        case .linear: return "Linear Steps"
        case .graph: return "Branching Graph"
        }
    }
}

enum WorkflowTriggerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual
    case onCardIngest
    case onFTPIngest
    case shortcuts

    var id: String { rawValue }
}

struct WorkflowTriggerConfig: Codable, Equatable, Hashable, Sendable {
    var manualEnabled: Bool = true
    var onCardIngest: Bool = false
    var onFTPIngest: Bool = false
    var allowShortcuts: Bool = true
    var scopedEventID: UUID? = nil
    var scopedSessionID: UUID? = nil

    func matchesIngest(source: WorkflowTriggerMode, eventID: UUID?, sessionID: UUID?) -> Bool {
        let sourceMatches: Bool
        switch source {
        case .onCardIngest: sourceMatches = onCardIngest
        case .onFTPIngest: sourceMatches = onFTPIngest
        case .manual: sourceMatches = manualEnabled
        case .shortcuts: sourceMatches = allowShortcuts
        }
        guard sourceMatches else { return false }
        if let scopedEventID, scopedEventID != eventID { return false }
        if let scopedSessionID, scopedSessionID != sessionID { return false }
        return true
    }

    var badgeText: String? {
        var tags: [String] = []
        if onCardIngest { tags.append("Card Ingest") }
        if onFTPIngest { tags.append("FTP Live") }
        return tags.isEmpty ? nil : tags.joined(separator: " + ")
    }
}

enum WorkflowStepKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case filter
    case denoise
    case adjustments
    case watermark
    case export
    case rename
    case save
    case writeMetadata
    case backup
    case notify
    case openClaw

    var id: String { rawValue }

    var title: String {
        switch self {
        case .filter: return "Filter"
        case .denoise: return "Denoise"
        case .adjustments: return "LUT & Adjustments"
        case .watermark: return "Watermark"
        case .export: return "Export Variants"
        case .rename: return "Rename"
        case .save: return "Save To"
        case .writeMetadata: return "Write XMP / Tags"
        case .backup: return "Back Up"
        case .notify: return "Notify"
        case .openClaw: return "OpenClaw Agent"
        }
    }

    var symbol: String {
        switch self {
        case .filter: return "line.3.horizontal.decrease.circle"
        case .denoise: return "wand.and.stars"
        case .adjustments: return "camera.filters"
        case .watermark: return "textformat.abc"
        case .export: return "photo.badge.arrow.down"
        case .rename: return "pencil.line"
        case .save: return "square.and.arrow.down.on.square"
        case .writeMetadata: return "tag"
        case .backup: return "externaldrive.badge.checkmark"
        case .notify: return "bell.badge"
        case .openClaw: return "sparkles.rectangle.stack"
        }
    }

    var defaultConfig: WorkflowStepConfig {
        switch self {
        case .filter: return .filter(WorkflowFilterConfig())
        case .denoise: return .denoise(WorkflowDenoiseConfig())
        case .adjustments: return .adjustments(WorkflowAdjustmentsConfig())
        case .watermark: return .watermark(WorkflowWatermarkConfig(text: "© PhotoForge"))
        case .export: return .export(WorkflowExportConfig())
        case .rename: return .rename(WorkflowRenameConfig())
        case .save: return .save(WorkflowSaveConfig())
        case .writeMetadata: return .writeMetadata(WorkflowMetadataConfig())
        case .backup: return .backup(WorkflowBackupConfig(target: .preset(presetID: UUID(), presetName: "Select Backup Preset")))
        case .notify: return .notify(WorkflowNotifyConfig())
        case .openClaw: return .openClaw(WorkflowOpenClawConfig())
        }
    }
}

struct WorkflowFilterConfig: Codable, Equatable, Hashable, Sendable {
    var rawOnly: Bool = false
    var minRating: Int = 0
    var requiredColorLabel: MotorsportColorLabel? = nil
    var minISO: Double = 0
    var cameraContains: String = ""
    var eventContains: String = ""
    var sessionContains: String = ""
    var excludeRejected: Bool = true
}

struct WorkflowDenoiseConfig: Codable, Equatable, Hashable, Sendable {
    var model: DenoiseModel = .treeNetLight
    var strength: Double = 1.0
    var isoOverride: Double? = nil
    var skipNonRAW: Bool = true
}

struct WorkflowAdjustmentsConfig: Codable, Equatable, Hashable, Sendable {
    var lutID: String? = nil
    var lutName: String? = nil
    var lutIntensity: Double = 1.0
    var adjustments: PhotoAdjustments = PhotoAdjustments()
    var includeExistingItemAdjustments: Bool = true
}

enum WatermarkPosition: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case center

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .center: return "Center"
        }
    }
}

struct WorkflowWatermarkConfig: Codable, Equatable, Hashable, Sendable {
    var text: String = ""
    var logoAssetName: String? = nil
    var position: WatermarkPosition = .bottomRight
    var opacity: Double = 0.78
    var scalePercent: Double = 16
    var marginPercent: Double = 3
    var useLightText: Bool = true
    var dropShadow: Bool = true
}

enum WorkflowExportFormat: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case jpeg
    case heif
    case png
    case tiff16
    case dng

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jpeg: return "JPEG"
        case .heif: return "HEIF"
        case .png: return "PNG"
        case .tiff16: return "16-bit TIFF"
        case .dng: return "DNG"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heif: return "heic"
        case .png: return "png"
        case .tiff16: return "tiff"
        case .dng: return "dng"
        }
    }

    var photoExportFormat: PhotoExportFormat? {
        switch self {
        case .jpeg: return .jpeg
        case .heif: return .heif
        case .png: return .png
        case .tiff16: return .tiff16
        case .dng: return nil
        }
    }
}

struct WorkflowExportVariant: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID = UUID()
    var label: String = "Default"
    var format: WorkflowExportFormat = .jpeg
    var maxLongEdge: Int? = nil
    var jpegQuality: Double = 0.92
    var stripLocation: Bool = false
    var preserveMetadata: Bool = true
    var watermarkOverride: WorkflowWatermarkConfig? = nil

    var summary: String {
        let edgeText = maxLongEdge.map { "\($0)px" } ?? "Full Res"
        let wmText = watermarkOverride == nil ? "" : " + WM"
        return "\(label): \(format.title) · \(edgeText)\(wmText)"
    }
}

struct WorkflowExportConfig: Codable, Equatable, Hashable, Sendable {
    var variants: [WorkflowExportVariant] = [WorkflowExportVariant()]
}

struct WorkflowRenameConfig: Codable, Equatable, Hashable, Sendable {
    var pattern: String = "{event}_{session}_{car}_{seq}"
    var sequenceStart: Int = 1
    var sequenceDigits: Int = 4
}

enum WorkflowSaveDestination: Codable, Equatable, Hashable, Identifiable, Sendable {
    case localExports
    case folder(location: StorageLocationRef, path: String)
    case photosLibrary(albumName: String?)

    var id: String {
        switch self {
        case .localExports:
            return "localExports"
        case .folder(let loc, let path):
            return "folder-\(loc.idKey)-\(path)"
        case .photosLibrary(let album):
            return "photos-\(album ?? "")"
        }
    }

    var title: String {
        switch self {
        case .localExports:
            return "Files → Exports"
        case .folder(let loc, let path):
            return "\(loc.displayLabel) · \(path)"
        case .photosLibrary(let album):
            if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "Photos Album “\(album)”"
            }
            return "Photos Library"
        }
    }
}

private extension StorageLocationRef {
    var idKey: String {
        switch self {
        case .local: return "local"
        case .external(let id, _): return "ext-\(id.uuidString)"
        case .server(let id, _, _): return "srv-\(id.uuidString)"
        }
    }

    var displayLabel: String {
        switch self {
        case .local: return "On Device"
        case .external(_, let name): return name
        case .server(_, let name, _): return name
        }
    }
}

struct WorkflowSaveConfig: Codable, Equatable, Hashable, Sendable {
    var destinations: [WorkflowSaveDestination] = [.localExports]
    var selectedVariantIDs: [UUID] = []
    var overwriteExisting: Bool = false
}

struct WorkflowMetadataConfig: Codable, Equatable, Hashable, Sendable {
    var writeXMPSidecar: Bool = true
    var setRating: Int? = nil
    var setColorLabel: MotorsportColorLabel? = nil
    var appendKeywords: [String] = []
    var driverOverride: String = ""
    var carNumberOverride: String = ""
}

enum WorkflowBackupTargetSpec: Codable, Equatable, Hashable, Sendable {
    case preset(presetID: UUID, presetName: String)
    case motorsportDual(targets: [MotorsportBackupTargetRef])
}

struct WorkflowBackupConfig: Codable, Equatable, Hashable, Sendable {
    var target: WorkflowBackupTargetSpec
    var abortOnPriorVerificationError: Bool = true
}

struct WorkflowNotifyConfig: Codable, Equatable, Hashable, Sendable {
    var title: String = "Workflow Complete"
    var messageTemplate: String = "Finished {workflow}: {count} item(s) exported ({errors} error(s))."
}

enum WorkflowOpenClawExecutionMode: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case batchSummary
    case perItem

    var id: String { rawValue }

    var title: String {
        switch self {
        case .batchSummary: return "Batch Summary"
        case .perItem: return "Per Item"
        }
    }
}

struct WorkflowOpenClawConfig: Codable, Equatable, Hashable, Sendable {
    var promptTemplate: String = "Review these {count} photos from {workflow} ({event} / {session}) and suggest keeper ratings and follow-up actions."
    var sessionKeyOverride: String = ""
    var executionMode: WorkflowOpenClawExecutionMode = .batchSummary
    var attachThumbnails: Bool = true
    var maxAttachedThumbnails: Int = 4
    var waitForReply: Bool = false
    var timeoutSeconds: Int = 45
    var failWorkflowIfOffline: Bool = false
}

enum WorkflowStepConfig: Codable, Equatable, Hashable, Sendable {
    case filter(WorkflowFilterConfig)
    case denoise(WorkflowDenoiseConfig)
    case adjustments(WorkflowAdjustmentsConfig)
    case watermark(WorkflowWatermarkConfig)
    case export(WorkflowExportConfig)
    case rename(WorkflowRenameConfig)
    case save(WorkflowSaveConfig)
    case writeMetadata(WorkflowMetadataConfig)
    case backup(WorkflowBackupConfig)
    case notify(WorkflowNotifyConfig)
    case openClaw(WorkflowOpenClawConfig)

    var kind: WorkflowStepKind {
        switch self {
        case .filter: return .filter
        case .denoise: return .denoise
        case .adjustments: return .adjustments
        case .watermark: return .watermark
        case .export: return .export
        case .rename: return .rename
        case .save: return .save
        case .writeMetadata: return .writeMetadata
        case .backup: return .backup
        case .notify: return .notify
        case .openClaw: return .openClaw
        }
    }

    var summary: String {
        switch self {
        case .filter(let cfg):
            var parts: [String] = []
            if cfg.rawOnly { parts.append("RAW only") }
            if cfg.minRating > 0 { parts.append("\(cfg.minRating)★+") }
            if let color = cfg.requiredColorLabel { parts.append(color.title) }
            if cfg.minISO > 0 { parts.append("ISO \(Int(cfg.minISO))+") }
            if cfg.excludeRejected { parts.append("Not rejected") }
            return parts.isEmpty ? "All files" : parts.joined(separator: " · ")

        case .denoise(let cfg):
            return "\(cfg.model.title) · \(Int((cfg.strength * 100).rounded()))%"

        case .adjustments(let cfg):
            if let lutName = cfg.lutName, !lutName.isEmpty {
                return "\(lutName) (\(Int((cfg.lutIntensity * 100).rounded()))%)"
            }
            return cfg.lutID != nil ? "LUT + Adjustments" : "Adjustments"

        case .watermark(let cfg):
            if let logo = cfg.logoAssetName, !logo.isEmpty {
                return cfg.text.isEmpty ? "Logo: \(logo)" : "Logo + “\(cfg.text)”"
            }
            return cfg.text.isEmpty ? "Overlay" : "“\(cfg.text)” · \(cfg.position.title)"

        case .export(let cfg):
            return cfg.variants.map(\.summary).joined(separator: " | ")

        case .rename(let cfg):
            return cfg.pattern

        case .save(let cfg):
            let destText = cfg.destinations.map(\.title).joined(separator: ", ")
            if cfg.selectedVariantIDs.isEmpty {
                return destText
            }
            return "\(destText) (\(cfg.selectedVariantIDs.count) variant(s))"

        case .writeMetadata(let cfg):
            var items: [String] = []
            if cfg.writeXMPSidecar { items.append("Write XMP") }
            if let r = cfg.setRating { items.append("\(r)★") }
            if let c = cfg.setColorLabel { items.append(c.title) }
            if !cfg.appendKeywords.isEmpty { items.append("+\(cfg.appendKeywords.count) tags") }
            return items.isEmpty ? "Metadata" : items.joined(separator: " · ")

        case .backup(let cfg):
            switch cfg.target {
            case .preset(_, let name):
                return "Preset: \(name)"
            case .motorsportDual(let targets):
                return "Dual (\(targets.count) targets)"
            }

        case .notify(let cfg):
            return cfg.title

        case .openClaw(let cfg):
            let session = cfg.sessionKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            let sessionText = session.isEmpty ? "default" : session
            return "\(cfg.executionMode.title) · \(sessionText)"
        }
    }
}

struct WorkflowNode: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID = UUID()
    var label: String
    var step: WorkflowStepConfig
    var positionX: Double
    var positionY: Double
    var isEnabled: Bool = true
}

struct WorkflowEdge: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID = UUID()
    var fromNodeID: UUID
    var toNodeID: UUID
    var variantFilterID: UUID? = nil
    var condition: WorkflowFilterConfig? = nil
    var conditionLabel: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, fromNodeID, toNodeID, variantFilterID, condition, conditionLabel
    }

    init(
        id: UUID = UUID(),
        fromNodeID: UUID,
        toNodeID: UUID,
        variantFilterID: UUID? = nil,
        condition: WorkflowFilterConfig? = nil,
        conditionLabel: String? = nil
    ) {
        self.id = id
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.variantFilterID = variantFilterID
        self.condition = condition
        self.conditionLabel = conditionLabel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fromNodeID = try c.decode(UUID.self, forKey: .fromNodeID)
        toNodeID = try c.decode(UUID.self, forKey: .toNodeID)
        variantFilterID = try c.decodeIfPresent(UUID.self, forKey: .variantFilterID)
        condition = try c.decodeIfPresent(WorkflowFilterConfig.self, forKey: .condition)
        conditionLabel = try c.decodeIfPresent(String.self, forKey: .conditionLabel)
    }

    var conditionBadge: String? {
        if let label = conditionLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        guard let cfg = condition else { return nil }
        var parts: [String] = []
        if cfg.rawOnly { parts.append("RAW") }
        if cfg.minRating > 0 { parts.append("\(cfg.minRating)★+") }
        if let color = cfg.requiredColorLabel { parts.append(color.title) }
        if cfg.minISO > 0 { parts.append("ISO \(Int(cfg.minISO))+") }
        return parts.isEmpty ? "Filtered" : parts.joined(separator: " · ")
    }
}

struct WorkflowArchiveDocument: Codable, Equatable, Sendable {
    static let formatIdentifier = "com.tapelessbus.photoforge.workflow"
    static let fileExtension = "pfworkflow"
    static let currentSchemaVersion = 1

    var format: String = Self.formatIdentifier
    var schemaVersion: Int = Self.currentSchemaVersion
    var exportedAt: Date = Date()
    var appVersion: String? = nil
    var workflows: [WorkflowDefinition]

    func validate() throws {
        guard format == Self.formatIdentifier else {
            throw RemoteError.protocolError("This file is not a PhotoForge workflow (.pfworkflow).")
        }
        guard (1...Self.currentSchemaVersion).contains(schemaVersion) else {
            throw RemoteError.protocolError("This workflow file version (\(schemaVersion)) is newer than this app supports.")
        }
        guard !workflows.isEmpty else {
            throw RemoteError.protocolError("This workflow file does not contain any workflows.")
        }
    }
}

struct WorkflowDefinition: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var notes: String = ""
    var preferredEditor: WorkflowEditorMode = .linear
    var trigger: WorkflowTriggerConfig = WorkflowTriggerConfig()
    var nodes: [WorkflowNode]
    var edges: [WorkflowEdge]
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Causal sync version; nil for legacy/imported documents until edited locally.
    var syncClock: HybridLogicalClock? = nil

    var isLinearRepresentable: Bool {
        WorkflowGraphValidator.isLinearRepresentable(nodes: nodes, edges: edges)
    }

    var effectiveEditorMode: WorkflowEditorMode {
        isLinearRepresentable ? preferredEditor : .graph
    }
}

struct WorkflowRenameTokens: Sendable {
    var event: String = ""
    var session: String = ""
    var driver: String = ""
    var carNumber: String = ""
    var carClass: String = ""
    var position: String = ""
    var camera: String = ""
    var date: Date = Date()
    var sequence: Int = 1
    var sequenceDigits: Int = 4
    var originalStem: String = "photo"
    var variantLabel: String = ""
}

enum WorkflowGraphValidator {
    static func topologicalOrder(nodes: [WorkflowNode], edges: [WorkflowEdge]) -> [WorkflowNode]? {
        let nodeIDs = Set(nodes.map(\.id))
        var inDegree: [UUID: Int] = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, 0) })
        var outgoing: [UUID: [UUID]] = [:]

        for edge in edges where nodeIDs.contains(edge.fromNodeID) && nodeIDs.contains(edge.toNodeID) {
            if edge.fromNodeID == edge.toNodeID {
                return nil
            }
            inDegree[edge.toNodeID, default: 0] += 1
            outgoing[edge.fromNodeID, default: []].append(edge.toNodeID)
        }

        let orderedCandidates = nodes.sorted {
            if abs($0.positionX - $1.positionX) > 24 {
                return $0.positionX < $1.positionX
            }
            return $0.positionY < $1.positionY
        }

        var queue: [WorkflowNode] = orderedCandidates.filter { inDegree[$0.id] == 0 }
        var queueHead = 0
        var result: [WorkflowNode] = []
        result.reserveCapacity(nodes.count)
        let nodeMap = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })

        while queueHead < queue.count {
            let current = queue[queueHead]
            queueHead += 1
            result.append(current)
            for nextID in outgoing[current.id] ?? [] {
                inDegree[nextID, default: 0] -= 1
                if inDegree[nextID] == 0, let nextNode = nodeMap[nextID] {
                    queue.append(nextNode)
                }
            }
        }

        return result.count == nodes.count ? result : nil
    }

    static func hasCycle(nodes: [WorkflowNode], edges: [WorkflowEdge]) -> Bool {
        topologicalOrder(nodes: nodes, edges: edges) == nil
    }

    static func wouldCreateCycle(
        addingFrom fromID: UUID,
        to toID: UUID,
        nodes: [WorkflowNode],
        edges: [WorkflowEdge]
    ) -> Bool {
        if fromID == toID { return true }
        var proposed = edges
        proposed.append(WorkflowEdge(fromNodeID: fromID, toNodeID: toID))
        return hasCycle(nodes: nodes, edges: proposed)
    }

    static func linearOrderedNodes(nodes: [WorkflowNode], edges: [WorkflowEdge]) -> [WorkflowNode]? {
        guard !nodes.isEmpty else { return [] }
        if edges.isEmpty && nodes.count == 1 {
            return nodes
        }
        guard !hasCycle(nodes: nodes, edges: edges) else { return nil }
        if edges.contains(where: { $0.variantFilterID != nil || $0.condition != nil }) { return nil }

        let nodeIDs = Set(nodes.map(\.id))
        var inEdges: [UUID: [WorkflowEdge]] = [:]
        var outEdges: [UUID: [WorkflowEdge]] = [:]
        for edge in edges where nodeIDs.contains(edge.fromNodeID) && nodeIDs.contains(edge.toNodeID) {
            outEdges[edge.fromNodeID, default: []].append(edge)
            inEdges[edge.toNodeID, default: []].append(edge)
        }

        for node in nodes {
            if (inEdges[node.id]?.count ?? 0) > 1 { return nil }
            if (outEdges[node.id]?.count ?? 0) > 1 { return nil }
        }

        let roots = nodes.filter { (inEdges[$0.id]?.count ?? 0) == 0 }
        guard roots.count == 1, let root = roots.first else { return nil }

        var ordered: [WorkflowNode] = []
        var current: WorkflowNode? = root
        let nodeMap = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var visited = Set<UUID>()

        while let node = current {
            guard visited.insert(node.id).inserted else { return nil }
            ordered.append(node)
            if let nextEdge = outEdges[node.id]?.first {
                current = nodeMap[nextEdge.toNodeID]
            } else {
                current = nil
            }
        }

        return ordered.count == nodes.count ? ordered : nil
    }

    static func isLinearRepresentable(nodes: [WorkflowNode], edges: [WorkflowEdge]) -> Bool {
        linearOrderedNodes(nodes: nodes, edges: edges) != nil
    }

    static func buildLinearGraph(
        steps: [(label: String, step: WorkflowStepConfig, isEnabled: Bool)]
    ) -> (nodes: [WorkflowNode], edges: [WorkflowEdge]) {
        var nodes: [WorkflowNode] = []
        var edges: [WorkflowEdge] = []
        for (index, item) in steps.enumerated() {
            let node = WorkflowNode(
                label: item.label,
                step: item.step,
                positionX: 120 + Double(index) * 240,
                positionY: 160,
                isEnabled: item.isEnabled
            )
            if let prev = nodes.last {
                edges.append(WorkflowEdge(fromNodeID: prev.id, toNodeID: node.id))
            }
            nodes.append(node)
        }
        return (nodes, edges)
    }

    static func autoLayout(nodes: [WorkflowNode], edges: [WorkflowEdge]) -> [WorkflowNode] {
        guard let topo = topologicalOrder(nodes: nodes, edges: edges) else { return nodes }
        var depthByID: [UUID: Int] = [:]
        var parents: [UUID: [UUID]] = [:]
        for edge in edges {
            parents[edge.toNodeID, default: []].append(edge.fromNodeID)
        }
        for node in topo {
            let maxParent = parents[node.id, default: []]
                .compactMap { depthByID[$0] }
                .max() ?? -1
            depthByID[node.id] = maxParent + 1
        }
        var rowCountByDepth: [Int: Int] = [:]
        var rowByID: [UUID: Int] = [:]
        for node in topo {
            let depth = depthByID[node.id] ?? 0
            let row = rowCountByDepth[depth, default: 0]
            rowByID[node.id] = row
            rowCountByDepth[depth] = row + 1
        }

        return nodes.map { node in
            let depth = depthByID[node.id] ?? 0
            let row = rowByID[node.id] ?? 0
            var copy = node
            copy.positionX = 120 + Double(depth) * 250
            copy.positionY = 120 + Double(row) * 160
            return copy
        }
    }

    private static let renameDateLock = NSLock()
    private static let renameDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd"
        return df
    }()

    static func resolveRenameTemplate(_ pattern: String, tokens: WorkflowRenameTokens) -> String {
        renameDateLock.lock()
        let dateString = renameDateFormatter.string(from: tokens.date)
        renameDateLock.unlock()
        let seqFormat = "%0\(min(max(tokens.sequenceDigits, 1), 8))d"
        let seqString = String(format: seqFormat, max(0, tokens.sequence))

        var result = pattern
        let replacements: [(String, String)] = [
            ("{event}", tokens.event),
            ("{session}", tokens.session),
            ("{driver}", tokens.driver),
            ("{car}", tokens.carNumber),
            ("{class}", tokens.carClass),
            ("{position}", tokens.position),
            ("{camera}", tokens.camera),
            ("{date}", dateString),
            ("{seq}", seqString),
            ("{orig}", tokens.originalStem),
            ("{variant}", tokens.variantLabel),
        ]
        for (token, rawValue) in replacements {
            result = result.replacingOccurrences(of: token, with: rawValue)
        }

        let sanitized = result
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "__", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: " _-."))
        return sanitized.isEmpty ? tokens.originalStem : sanitized
    }
}

enum WorkflowTemplates {
    static func builtIn() -> [WorkflowDefinition] {
        [
            ingestDualBackup(),
            keepersDenoiseLUTToNAS(),
            instagramDeliverable(),
            archivePlusSocialBranch(),
        ]
    }

    private static func ingestDualBackup() -> WorkflowDefinition {
        let s1 = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000101")!,
            label: "Dual Backup Session",
            step: .backup(WorkflowBackupConfig(
                target: .motorsportDual(targets: []),
                abortOnPriorVerificationError: true
            )),
            positionX: 120,
            positionY: 160
        )
        let s2 = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000102")!,
            label: "Notify Completion",
            step: .notify(WorkflowNotifyConfig(
                title: "Session Dual Backup Done",
                messageTemplate: "Verified {count} item(s) across both destinations."
            )),
            positionX: 370,
            positionY: 160
        )
        return WorkflowDefinition(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!,
            name: "Ingest → Dual Backup",
            notes: "Runs SHA-256 verified dual backup whenever configured targets are attached and no prior verification errors occurred.",
            preferredEditor: .linear,
            trigger: WorkflowTriggerConfig(manualEnabled: true, onCardIngest: false, onFTPIngest: false),
            nodes: [s1, s2],
            edges: [WorkflowEdge(fromNodeID: s1.id, toNodeID: s2.id)]
        )
    }

    private static func keepersDenoiseLUTToNAS() -> WorkflowDefinition {
        var filter = WorkflowFilterConfig()
        filter.rawOnly = true
        filter.minRating = 3
        filter.excludeRejected = true

        let exportVariant = WorkflowExportVariant(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000201")!,
            label: "Graded HEIF",
            format: .heif,
            maxLongEdge: nil,
            jpegQuality: 0.92
        )

        let steps: [(String, WorkflowStepConfig, Bool)] = [
            ("RAW Keepers (3★+)", .filter(filter), true),
            ("Denoise → Linear DNG", .denoise(WorkflowDenoiseConfig(model: .treeNetLight, strength: 0.95)), true),
            ("Apply Saved LUT & Edits", .adjustments(WorkflowAdjustmentsConfig(includeExistingItemAdjustments: true)), true),
            ("Export Graded HEIF", .export(WorkflowExportConfig(variants: [exportVariant])), true),
            ("Save to Files → Exports", .save(WorkflowSaveConfig(destinations: [.localExports])), true),
        ]
        let (nodes, edges) = WorkflowGraphValidator.buildLinearGraph(steps: steps)

        return WorkflowDefinition(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000002")!,
            name: "Keepers → Denoise → LUT → Exports",
            notes: "Filters 3★+ RAW keepers, denoises to 16-bit Linear DNG (CPU fallback in background), applies your adjustments/LUT, and exports.",
            preferredEditor: .linear,
            trigger: WorkflowTriggerConfig(manualEnabled: true),
            nodes: nodes,
            edges: edges
        )
    }

    private static func instagramDeliverable() -> WorkflowDefinition {
        let variant = WorkflowExportVariant(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000301")!,
            label: "Instagram 2048px",
            format: .jpeg,
            maxLongEdge: 2048,
            jpegQuality: 0.90,
            stripLocation: true
        )
        let steps: [(String, WorkflowStepConfig, Bool)] = [
            ("LUT & Adjustments", .adjustments(WorkflowAdjustmentsConfig(includeExistingItemAdjustments: true)), true),
            ("Corner Watermark", .watermark(WorkflowWatermarkConfig(text: "© PhotoForge Motorsport", position: .bottomRight, opacity: 0.72)), true),
            ("Export 2048px JPEG", .export(WorkflowExportConfig(variants: [variant])), true),
            ("Save to Photos Album", .save(WorkflowSaveConfig(destinations: [.photosLibrary(albumName: "PhotoForge Deliverables")])), true),
        ]
        let (nodes, edges) = WorkflowGraphValidator.buildLinearGraph(steps: steps)

        return WorkflowDefinition(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000003")!,
            name: "Instagram: LUT → 2048px JPEG + Watermark → Photos",
            notes: "Resizes to 2048px JPEG without GPS coordinates, adds a watermark, and saves straight into a PhotoForge Deliverables Photos album.",
            preferredEditor: .linear,
            trigger: WorkflowTriggerConfig(manualEnabled: true),
            nodes: nodes,
            edges: edges
        )
    }

    private static func archivePlusSocialBranch() -> WorkflowDefinition {
        var filter = WorkflowFilterConfig()
        filter.excludeRejected = true

        let archiveVariant = WorkflowExportVariant(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000401")!,
            label: "Master TIFF",
            format: .tiff16,
            maxLongEdge: nil,
            jpegQuality: 1.0,
            stripLocation: false
        )
        let socialVariant = WorkflowExportVariant(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000402")!,
            label: "Social 2048px",
            format: .jpeg,
            maxLongEdge: 2048,
            jpegQuality: 0.90,
            stripLocation: true,
            watermarkOverride: WorkflowWatermarkConfig(text: "© PhotoForge", position: .bottomRight, opacity: 0.75)
        )

        let nFilter = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000401")!,
            label: "Filter Keepers",
            step: .filter(filter),
            positionX: 120,
            positionY: 220
        )
        let nDenoise = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000402")!,
            label: "Denoise RAWs",
            step: .denoise(WorkflowDenoiseConfig(model: .treeNetLight, strength: 1.0)),
            positionX: 360,
            positionY: 220
        )
        let nLUT = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000403")!,
            label: "Apply LUT",
            step: .adjustments(WorkflowAdjustmentsConfig(includeExistingItemAdjustments: true)),
            positionX: 600,
            positionY: 220
        )
        let nExport = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000404")!,
            label: "Multi-Variant Export",
            step: .export(WorkflowExportConfig(variants: [archiveVariant, socialVariant])),
            positionX: 840,
            positionY: 220
        )
        let nSaveArchive = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000405")!,
            label: "Archive Master → Files",
            step: .save(WorkflowSaveConfig(
                destinations: [.localExports],
                selectedVariantIDs: [archiveVariant.id]
            )),
            positionX: 1090,
            positionY: 120
        )
        let nSaveSocial = WorkflowNode(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000406")!,
            label: "Social JPEG → Photos",
            step: .save(WorkflowSaveConfig(
                destinations: [.photosLibrary(albumName: "Social Deliverables")],
                selectedVariantIDs: [socialVariant.id]
            )),
            positionX: 1090,
            positionY: 320
        )

        let edges = [
            WorkflowEdge(fromNodeID: nFilter.id, toNodeID: nDenoise.id),
            WorkflowEdge(fromNodeID: nDenoise.id, toNodeID: nLUT.id),
            WorkflowEdge(fromNodeID: nLUT.id, toNodeID: nExport.id),
            WorkflowEdge(fromNodeID: nExport.id, toNodeID: nSaveArchive.id, variantFilterID: archiveVariant.id),
            WorkflowEdge(fromNodeID: nExport.id, toNodeID: nSaveSocial.id, variantFilterID: socialVariant.id),
        ]

        return WorkflowDefinition(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000004")!,
            name: "Archive + Social Branch",
            notes: "Graph workflow splitting into two parallel branches after Export: full-resolution 16-bit TIFF master to Files, and watermarked 2048px JPEG to Photos.",
            preferredEditor: .graph,
            trigger: WorkflowTriggerConfig(manualEnabled: true),
            nodes: [nFilter, nDenoise, nLUT, nExport, nSaveArchive, nSaveSocial],
            edges: edges
        )
    }
}
