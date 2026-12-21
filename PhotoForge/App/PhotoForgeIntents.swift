import AppIntents
import Foundation

@MainActor
final class AppNavigationState: ObservableObject {
    static let shared = AppNavigationState()

    @Published var selectedTab: RootView.Tab = .files
    @Published var selectedGearListID: UUID?
    @Published var incomingFileURL: URL?
    @Published var incomingBannerMessage: String?
    @Published var showJobsCenter = false
    @Published var showWorkflows = false
    @Published var showCatalogSync = false
    @Published var showOpenClaw = false

    private static let supportedImageExtensions: Set<String> = [
        "DNG", "CR2", "CR3", "NEF", "ARW", "RAF", "ORF", "RW2",
        "TIF", "TIFF", "JPG", "JPEG", "HEIC", "HEIF", "HIF", "PNG"
    ]

    func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "photoforge" {
            let route = (url.host ?? url.pathComponents.dropFirst().first ?? "").lowercased()
            switch route {
            case "jobs":
                showJobsCenter = true
            case "workflows":
                showWorkflows = true
            case "sync":
                showCatalogSync = true
            case "openclaw":
                showOpenClaw = true
            default:
                showJobsCenter = true
            }
            return
        }

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.uppercased()
        do {
            let localCopy: URL
            if Self.supportedImageExtensions.contains(ext) {
                localCopy = try ImportedFileStore.copy(url: url)
            } else {
                let incomingDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-Incoming", isDirectory: true)
                try FileManager.default.createDirectory(at: incomingDir, withIntermediateDirectories: true)
                let target = LocalStore.unique(incomingDir.appendingPathComponent(url.lastPathComponent))
                try FileManager.default.copyItem(at: url, to: target)
                localCopy = target
            }
            incomingFileURL = localCopy
        } catch {
            incomingBannerMessage = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }
}

enum DenoiseModelAppEnum: String, AppEnum {
    case treeNetSuperLight
    case treeNetLight
    case treeNet
    case treeNetHeavy

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Denoise Model"

    static var caseDisplayRepresentations: [DenoiseModelAppEnum: DisplayRepresentation] = [
        .treeNetSuperLight: "TreeNet SuperLight",
        .treeNetLight: "TreeNet Light",
        .treeNet: "TreeNet Standard",
        .treeNetHeavy: "TreeNet Heavy",
    ]

    var denoiseModel: DenoiseModel {
        switch self {
        case .treeNetSuperLight: return .treeNetSuperLight
        case .treeNetLight: return .treeNetLight
        case .treeNet: return .treeNet
        case .treeNetHeavy: return .treeNetHeavy
        }
    }
}

struct QueueDenoiseIntent: AppIntent {
    static var title: LocalizedStringResource = "Queue RAW Photos for Denoise"
    static var description = IntentDescription("Copies RAW photos into PhotoForge's TreeNet denoise queue and opens the Denoise tab.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "RAW Photos", supportedTypeIdentifiers: ["public.camera-raw-image", "public.image"])
    var photos: [IntentFile]

    @Parameter(title: "Model", default: .treeNetLight)
    var model: DenoiseModelAppEnum

    @Parameter(title: "Start Immediately", default: false)
    var startImmediately: Bool

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var copiedURLs: [URL] = []
        for file in photos {
            let filename = file.filename.isEmpty ? "photo-\(UUID().uuidString).dng" : file.filename
            let ext = URL(fileURLWithPath: filename).pathExtension.uppercased()
            guard ImportedFileStore.denoisableExtensions.contains(ext) else { continue }
            let destination = LocalStore.unique(ImportedFileStore.inbox.appendingPathComponent(filename))
            try file.data.write(to: destination, options: .atomic)
            copiedURLs.append(destination)
        }

        guard !copiedURLs.isEmpty else {
            throw RemoteError.protocolError("No supported RAW files (DNG, CR2, CR3, NEF, ARW, RAF, ORF, RW2) were provided.")
        }

        await MainActor.run {
            let queue = DenoiseQueue.shared
            queue.selectedModel = model.denoiseModel
            queue.add(urls: copiedURLs)
            if startImmediately {
                queue.start()
            }
            AppNavigationState.shared.selectedTab = .denoise
        }

        return .result(dialog: IntentDialog("Queued \(copiedURLs.count) RAW photo\(copiedURLs.count == 1 ? "" : "s") in PhotoForge."))
    }
}

struct ImportToMotorsportIntent: AppIntent {
    static var title: LocalizedStringResource = "Import Photos to Motorsport Session"
    static var description = IntentDescription("Imports photos into the active Motorsport event and session in PhotoForge.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Photos & Videos", supportedTypeIdentifiers: ["public.image", "public.camera-raw-image", "public.movie", "public.mpeg-4", "com.apple.quicktime-movie"])
    var photos: [IntentFile]

    @Parameter(title: "Skip Duplicates", default: true)
    var skipDuplicates: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !photos.isEmpty else {
            throw RemoteError.protocolError("Select at least one photo to import.")
        }

        let tempFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-IntentImport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        var tempURLs: [URL] = []
        for file in photos {
            let filename = file.filename.isEmpty ? "photo-\(UUID().uuidString).jpg" : file.filename
            let target = LocalStore.unique(tempFolder.appendingPathComponent(filename))
            try file.data.write(to: target, options: .atomic)
            tempURLs.append(target)
        }

        let library = MotorsportLibrary.shared
        let plan = try await library.prepareImport(tempURLs)
        try await library.importFiles(plan, includingDuplicates: !skipDuplicates)
        AppNavigationState.shared.selectedTab = .motorsport
        let summary = library.statusMessage ?? "Imported photos into Motorsport."

        return .result(dialog: IntentDialog("\(summary)"))
    }
}

struct OpenMotorsportIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Motorsport Workflow"
    static var description = IntentDescription("Opens the Motorsport event and culling workflow in PhotoForge.")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            AppNavigationState.shared.selectedTab = .motorsport
        }
        return .result()
    }
}

struct OpenGearChecklistIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Gear Checklist"
    static var description = IntentDescription("Opens the shoot Gear Planner and packing checklist in PhotoForge.")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            AppNavigationState.shared.selectedTab = .gear
        }
        return .result()
    }
}

struct PhotoForgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QueueDenoiseIntent(),
            phrases: [
                "Denoise RAW photos in \(.applicationName)",
                "Queue RAW files with \(.applicationName)",
            ],
            shortTitle: "Denoise RAWs",
            systemImageName: "wand.and.stars"
        )
        AppShortcut(
            intent: ImportToMotorsportIntent(),
            phrases: [
                "Import photos to Motorsport in \(.applicationName)",
            ],
            shortTitle: "Import to Motorsport",
            systemImageName: "flag.checkered"
        )
        AppShortcut(
            intent: OpenMotorsportIntent(),
            phrases: [
                "Open Motorsport in \(.applicationName)",
            ],
            shortTitle: "Open Motorsport",
            systemImageName: "flag.checkered"
        )
        AppShortcut(
            intent: OpenGearChecklistIntent(),
            phrases: [
                "Open gear checklist in \(.applicationName)",
                "Check camera gear in \(.applicationName)",
            ],
            shortTitle: "Gear Checklist",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: RunWorkflowIntent(),
            phrases: [
                "Run PhotoForge workflow in \(.applicationName)",
                "Run workflow in \(.applicationName)",
            ],
            shortTitle: "Run Workflow",
            systemImageName: "flowchart"
        )
    }
}

struct WorkflowAppEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "PhotoForge Workflow"
    static var defaultQuery = WorkflowEntityQuery()

    var id: UUID
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct WorkflowEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [WorkflowAppEntity] {
        await MainActor.run {
            let store = WorkflowStore.shared
            return identifiers.compactMap { id in
                store.workflow(id: id).map { WorkflowAppEntity(id: $0.id, name: $0.name) }
            }
        }
    }

    func suggestedEntities() async throws -> [WorkflowAppEntity] {
        await MainActor.run {
            WorkflowStore.shared.workflows
                .filter(\.trigger.allowShortcuts)
                .map { WorkflowAppEntity(id: $0.id, name: $0.name) }
        }
    }
}

struct RunWorkflowIntent: AppIntent {
    static var title: LocalizedStringResource = "Run PhotoForge Workflow"
    static var description = IntentDescription("Queues a saved PhotoForge automation workflow on one or more files in the background.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Workflow")
    var workflow: WorkflowAppEntity?

    @Parameter(title: "Files", supportedTypeIdentifiers: ["public.item"])
    var files: [IntentFile]?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var imported: [URL] = []
        for file in (files ?? []) {
            let filename = file.filename.isEmpty ? "workflow-input-\(UUID().uuidString).jpg" : file.filename
            let tempCopy = LocalStore.unique(ImportedFileStore.inbox.appendingPathComponent(filename))
            do {
                try file.data.write(to: tempCopy, options: .atomic)
                imported.append(tempCopy)
            } catch {
                continue
            }
        }

        let startedName: String = try await MainActor.run {
            let definition: WorkflowDefinition
            if let entity = workflow, let found = WorkflowStore.shared.workflow(id: entity.id) {
                definition = found
            } else if let first = WorkflowStore.shared.workflows.first {
                definition = first
            } else {
                throw RemoteError.protocolError("Create a workflow in PhotoForge before running this shortcut.")
            }
            _ = WorkflowEngine.shared.enqueue(workflow: definition, inputURLs: imported)
            return definition.name
        }

        return .result(dialog: "Queued workflow “\(startedName)” on \(imported.count) file(s).")
    }
}

