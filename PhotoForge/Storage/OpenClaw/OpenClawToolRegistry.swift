import CoreGraphics
import CoreLocation
import Foundation
import ImageIO
import UIKit

struct OpenClawToolSpec: Identifiable, Sendable {
    let name: String
    let domain: OpenClawToolDomain
    let tier: OpenClawToolTier
    let description: String
    let parametersSchema: [String: OpenClawJSONValue]
    let required: [String]

    var id: String { name }

    var nodeExposedName: String {
        "\(OpenClawProtocolConstants.toolNamePrefix)\(name)"
    }

    var inputSchemaJSON: OpenClawJSONValue {
        var schema: [String: OpenClawJSONValue] = [
            "type": .string("object"),
            "properties": .object(parametersSchema),
            "additionalProperties": .bool(false)
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map(OpenClawJSONValue.string))
        }
        return .object(schema)
    }

    var nodePluginDescriptor: OpenClawJSONValue {
        .object([
            "pluginId": .string(OpenClawProtocolConstants.nodeMCPPluginID),
            "name": .string(nodeExposedName),
            "description": .string(String(description.prefix(1024))),
            "parameters": inputSchemaJSON,
            "command": .string(OpenClawProtocolConstants.mcpToolsCallCommand),
            "mcp": .object([
                "server": .string(OpenClawProtocolConstants.mcpServerName),
                "tool": .string(name)
            ])
        ])
    }

    var mcpToolDefinition: OpenClawJSONValue {
        .object([
            "name": .string(name),
            "description": .string(String(description.prefix(1024))),
            "inputSchema": inputSchemaJSON
        ])
    }
}

struct OpenClawToolMediaConfig: Sendable {
    var maxLongEdge: Int = 1600
    var jpegQuality: Double = 0.82
    var maxDecodedBytes: Int = 4 * 1024 * 1024
    var stripGPS: Bool = true
}

@MainActor
final class OpenClawToolRegistry {
    static let live = OpenClawToolRegistry()

    private let localRootProvider: @MainActor () -> URL
    private let motorsportProvider: @MainActor () -> MotorsportLibrary
    private let gearStoreProvider: @MainActor () -> GearPlannerStore
    private let workflowStoreProvider: @MainActor () -> WorkflowStore
    private let workflowEngineProvider: @MainActor () -> WorkflowEngine
    private let denoiseQueueProvider: @MainActor () -> DenoiseQueue
    private let lutLibraryProvider: @MainActor () -> CubeLUTLibrary
    private let jobManagerProvider: @MainActor () -> JobManager
    private let ftpIngestProvider: @MainActor () -> FTPLiveIngestManager
    private let serverStoreProvider: @MainActor () -> ServerStore
    private let backupPresetStoreProvider: @MainActor () -> BackupPresetStore
    private let transferHistoryProvider: @MainActor () -> TransferHistoryStore
    private let shootHealthProvider: @MainActor () -> ShootHealthMonitor
    private let catalogSyncProvider: @MainActor () -> CatalogSyncEngine

    init(
        localRootProvider: @escaping @MainActor () -> URL = { LocalStore.root },
        motorsportProvider: @escaping @MainActor () -> MotorsportLibrary = { .shared },
        gearStoreProvider: @escaping @MainActor () -> GearPlannerStore = { .shared },
        workflowStoreProvider: @escaping @MainActor () -> WorkflowStore = { .shared },
        workflowEngineProvider: @escaping @MainActor () -> WorkflowEngine = { .shared },
        denoiseQueueProvider: @escaping @MainActor () -> DenoiseQueue = { .shared },
        lutLibraryProvider: @escaping @MainActor () -> CubeLUTLibrary = { .shared },
        jobManagerProvider: @escaping @MainActor () -> JobManager = { .shared },
        ftpIngestProvider: @escaping @MainActor () -> FTPLiveIngestManager = { .shared },
        serverStoreProvider: @escaping @MainActor () -> ServerStore = { .shared },
        backupPresetStoreProvider: @escaping @MainActor () -> BackupPresetStore = { .shared },
        transferHistoryProvider: @escaping @MainActor () -> TransferHistoryStore = { .shared },
        shootHealthProvider: @escaping @MainActor () -> ShootHealthMonitor = { .shared },
        catalogSyncProvider: @escaping @MainActor () -> CatalogSyncEngine = { .shared }
    ) {
        self.localRootProvider = localRootProvider
        self.motorsportProvider = motorsportProvider
        self.gearStoreProvider = gearStoreProvider
        self.workflowStoreProvider = workflowStoreProvider
        self.workflowEngineProvider = workflowEngineProvider
        self.denoiseQueueProvider = denoiseQueueProvider
        self.lutLibraryProvider = lutLibraryProvider
        self.jobManagerProvider = jobManagerProvider
        self.ftpIngestProvider = ftpIngestProvider
        self.serverStoreProvider = serverStoreProvider
        self.backupPresetStoreProvider = backupPresetStoreProvider
        self.transferHistoryProvider = transferHistoryProvider
        self.shootHealthProvider = shootHealthProvider
        self.catalogSyncProvider = catalogSyncProvider
    }

    // MARK: - Canonical 29-Tool Catalog (No File Deletion, No Keychain Secrets)

    nonisolated static let allSpecs: [OpenClawToolSpec] = [
        // Motorsport & Culling (8)
        OpenClawToolSpec(
            name: "list_motorsport_events",
            domain: .motorsport,
            tier: .read,
            description: "List motorsport events, tracks, dates, sessions, roster counts, and currently selected event/session IDs.",
            parametersSchema: [:],
            required: []
        ),
        OpenClawToolSpec(
            name: "list_session_photos",
            domain: .motorsport,
            tier: .read,
            description: "List photos and clips in the active or specified motorsport session with optional rating, rejected, car number, driver, and color label filters.",
            parametersSchema: [
                "eventId": strProp("Optional event UUID."),
                "sessionId": strProp("Optional session UUID."),
                "minRating": intProp("Minimum star rating (0-5)."),
                "onlyRejected": boolProp("If true, return only rejected items."),
                "excludeRejected": boolProp("If true, exclude rejected items."),
                "carNumber": strProp("Exact or partial car number filter."),
                "colorLabel": strProp("Color label filter (red, orange, yellow, green, blue, purple, gray)."),
                "limit": intProp("Max items to return (default 50, max 200)."),
                "offset": intProp("Pagination offset (default 0).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "get_photo_details",
            domain: .motorsport,
            tier: .read,
            description: "Get culling metadata, camera/lens info, capture settings, and safe EXIF for a photo by photoId (path or filename) or relative local path.",
            parametersSchema: [
                "photoId": strProp("Photo path or filename in the active motorsport session."),
                "relativePath": strProp("Relative path inside PhotoForge local Files storage."),
                "includeGPS": boolProp("Include GPS coordinates only if explicitly needed (default false).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "get_photo_preview",
            domain: .motorsport,
            tier: .read,
            description: "Return a resized JPEG preview (GPS stripped by default) for visual inspection by photoId or relativePath.",
            parametersSchema: [
                "photoId": strProp("Photo path or filename in the active motorsport session."),
                "relativePath": strProp("Relative path inside PhotoForge local Files storage."),
                "maxLongEdge": intProp("Optional max edge in pixels (320-2048, defaults to app setting).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "run_pan_check",
            domain: .motorsport,
            tier: .read,
            description: "Score subject sharpness against background pan blur streakiness at a normalized tap coordinate (x, y in 0..1) and return keeper/borderline/static/mushy/missed verdict.",
            parametersSchema: [
                "photoId": strProp("Photo path or filename in the active motorsport session."),
                "relativePath": strProp("Relative path inside PhotoForge local Files storage."),
                "x": numProp("Normalized horizontal subject center (0.04 to 0.96, default 0.5)."),
                "y": numProp("Normalized vertical subject center (0.04 to 0.96, default 0.5)."),
                "regionSize": strProp("Subject box size: small, medium, or large (default medium).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "get_entry_list_coverage",
            domain: .motorsport,
            tier: .read,
            description: "Return entry-list car coverage counts (covered 4-star+, needs keeper, missing, withdrawn, unrostered cars) for the active or specified event.",
            parametersSchema: [
                "eventId": strProp("Optional event UUID."),
                "allSessionsInEvent": boolProp("Aggregate across all sessions in the event (default true).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "update_photo_culling",
            domain: .motorsport,
            tier: .metadataWrite,
            description: "Update culling metadata (rating 0-5, colorLabel, rejected, driver, carNumber, carClass, position) for one or more photos in the active motorsport session.",
            parametersSchema: [
                "photoIds": .object([
                    "type": .string("array"),
                    "description": .string("Array of photo IDs (paths or filenames) in the active session."),
                    "items": .object(["type": .string("string")])
                ]),
                "rating": intProp("Star rating 0-5."),
                "colorLabel": strProp("Color label name or 'none' to clear."),
                "rejected": boolProp("Set rejected flag."),
                "driver": strProp("Driver name."),
                "carNumber": strProp("Car number."),
                "carClass": strProp("Car class."),
                "position": strProp("Track position / corner name.")
            ],
            required: ["photoIds"]
        ),
        OpenClawToolSpec(
            name: "create_motorsport_event_or_session",
            domain: .motorsport,
            tier: .metadataWrite,
            description: "Create a new motorsport event (name, track, startDate, endDate) or add a session to an existing event.",
            parametersSchema: [
                "action": strProp("Either 'create_event' or 'create_session'."),
                "name": strProp("Event or session name."),
                "track": strProp("Track name (for create_event)."),
                "startDate": strProp("ISO-8601 start date/time."),
                "endDate": strProp("ISO-8601 end date/time."),
                "eventId": strProp("Optional target event UUID (for create_session; defaults to selected event)."),
                "timeZone": strProp("Optional IANA time zone identifier (for create_event).")
            ],
            required: ["action", "name"]
        ),
        OpenClawToolSpec(
            name: "analyze_and_pick_bursts",
            domain: .motorsport,
            tier: .metadataWrite,
            description: "Group session photos into bursts and pick the sharpest frame per burst. Non-destructive by default (stars winners without rejecting other frames unless autoReject=true).",
            parametersSchema: [
                "eventId": strProp("Optional event UUID."),
                "sessionId": strProp("Optional session UUID."),
                "groupingIntervalSeconds": numProp("Max gap in seconds between frames in the same burst (default 1.5, range 0.2..10)."),
                "profile": strProp("Scoring profile: motorsportPanning (default), freezeAction, or portraitEyes."),
                "winnerStarRating": intProp("Star rating to apply to each burst winner (1-5, default 4)."),
                "winnerColorLabel": strProp("Optional color label to apply to each burst winner (e.g. green)."),
                "autoReject": boolProp("If true, mark non-winner burst frames rejected (default false)."),
                "apply": boolProp("If true, write ratings/flags to metadata (default true)."),
                "limit": intProp("Max photos to analyze (default 120, max 300).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "run_car_number_ocr",
            domain: .motorsport,
            tier: .metadataWrite,
            description: "Run on-device OCR across session photos to detect car numbers. Auto-tags high-confidence matches (confidence >= threshold, default 0.7) and fills driver/class from the event entry list; returns uncertain reads for review.",
            parametersSchema: [
                "eventId": strProp("Optional event UUID."),
                "sessionId": strProp("Optional session UUID."),
                "confidenceThreshold": numProp("Minimum confidence (0.0-1.0) required to auto-apply tags (default 0.7)."),
                "onlyUntagged": boolProp("If true, only scan photos without an existing carNumber (default true)."),
                "apply": boolProp("If true, apply high-confidence matches to photo metadata (default true)."),
                "limit": intProp("Max photos to scan (default 60, max 200).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "manage_entry_list",
            domain: .motorsport,
            tier: .metadataWrite,
            description: "List, add/update, remove, toggle withdrawn status, or import CSV/JSON entry-list cars and drivers for the active or specified motorsport event.",
            parametersSchema: [
                "action": strProp("One of: list, upsert, remove, set_withdrawn, import_text."),
                "eventId": strProp("Optional event UUID (defaults to selected event)."),
                "carNumber": strProp("Car number (for upsert, remove, set_withdrawn)."),
                "driver": strProp("Driver name (for upsert)."),
                "team": strProp("Team name (for upsert)."),
                "carClass": strProp("Car class (for upsert)."),
                "withdrawn": boolProp("Withdrawn flag (for upsert or set_withdrawn)."),
                "importData": strProp("Raw CSV or JSON entry list text (for import_text)."),
                "fileExtension": strProp("Format hint: csv or json (for import_text)."),
                "replaceExisting": boolProp("If true, replace existing roster on import_text (default false).")
            ],
            required: ["action"]
        ),
        OpenClawToolSpec(
            name: "get_session_analytics",
            domain: .motorsport,
            tier: .read,
            description: "Summarize keeper rate, star distribution (0-5), rejected count, top cameras/lenses/focal lengths, shutter speeds, and shots per car number for the active or specified session.",
            parametersSchema: [
                "eventId": strProp("Optional event UUID."),
                "sessionId": strProp("Optional session UUID.")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "search_race_circuits",
            domain: .motorsport,
            tier: .read,
            description: "Search PhotoForge's built-in race circuit database by name, alias, country, or region and return coordinates and time zone.",
            parametersSchema: [
                "query": strProp("Circuit name, city, or alias (e.g. Laguna Seca, Spa, Suzuka)."),
                "region": strProp("Optional region filter (e.g. northAmerica, europe, asiaPacific)."),
                "limit": intProp("Max circuits to return (default 15, max 50).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "get_sun_and_light_plan",
            domain: .motorsport,
            tier: .read,
            description: "Calculate sunrise/sunset, golden/blue hours, solar noon, sun azimuth/elevation, and front-lit vs backlit assessment for a circuit or GPS coordinate and date/time.",
            parametersSchema: [
                "circuitQuery": strProp("Optional circuit name/alias from RaceCircuitDatabase."),
                "latitude": numProp("Optional latitude (required if circuitQuery not provided)."),
                "longitude": numProp("Optional longitude (required if circuitQuery not provided)."),
                "date": strProp("Optional ISO-8601 date/time (defaults to now)."),
                "timeZone": strProp("Optional IANA time zone identifier (defaults to circuit time zone)."),
                "aimBearingDegrees": numProp("Optional camera aim bearing (0-360°) to assess front/side/back lighting.")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "calculate_optics_and_panning",
            domain: .gear,
            tier: .read,
            description: "Calculate depth of field, hyperfocal distance, diffraction limit, field of view, and recommended panning shutter speeds from focal length, aperture, distance, and car speed.",
            parametersSchema: [
                "focalLengthMM": numProp("Lens focal length in mm (e.g. 200 or 400)."),
                "aperture": numProp("Aperture f-number (e.g. 4.0 or 8.0, default 4.0)."),
                "distanceMeters": numProp("Subject distance in meters (default 25)."),
                "speedKPH": numProp("Subject speed in km/h for panning shutter recommendations (default 180)."),
                "approachAngleDegrees": numProp("Approach angle in degrees (90 = pure side-on pan, default 90)."),
                "sensorFormat": strProp("Sensor format (e.g. Full Frame, APS-C, Micro Four Thirds; default Full Frame)."),
                "megapixels": numProp("Sensor megapixels (default 24)."),
                "subjectWidthMeters": numProp("Subject width/length in meters for framing check (default 4.6)."),
                "subjectHeightMeters": numProp("Subject height in meters for framing check (default 1.3).")
            ],
            required: ["focalLengthMM"]
        ),

        // Gear Planner & Power (7)
        OpenClawToolSpec(
            name: "list_gear_inventory",
            domain: .gear,
            tier: .read,
            description: "List owned gear inventory items with category, weight, specs summary, essential flag, and battery/power bank unit charge states.",
            parametersSchema: [
                "category": strProp("Optional GearCategory rawValue filter (e.g. cameraBody, lens, power, chargers, memoryCards, storage)."),
                "query": strProp("Optional search text matching name, brand, or notes.")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "search_gear_database",
            domain: .gear,
            tier: .read,
            description: "Search PhotoForge's built-in and custom gear catalog database (including cameras, lenses, power banks, cages, SSDs, and dedicated chargers).",
            parametersSchema: [
                "query": strProp("Search keywords (brand, model, mount, specs)."),
                "category": strProp("Optional GearCategory filter (e.g. chargers, power, lens, cameraBody)."),
                "limit": intProp("Maximum results (default 25, max 100).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "list_packing_lists",
            domain: .gear,
            tier: .read,
            description: "List shoot packing checklists with packed counts, total weight, linked motorsport event ID, and available kit templates.",
            parametersSchema: [
                "includeTemplates": boolProp("Include built-in and custom kit templates (default true).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "analyze_packing_list",
            domain: .gear,
            tier: .read,
            description: "Run GearKitAnalyzer compatibility/weight/capacity checks and EnergyPlannerCalculator power budget analysis for a packing list.",
            parametersSchema: [
                "listId": strProp("Packing list UUID (defaults to first/most recent list)."),
                "expectedShots": intProp("Optional expected shot count for energy budget."),
                "videoMinutes": numProp("Optional video duration in minutes."),
                "shootHours": numProp("Optional shoot duration in hours."),
                "heavyProcessingHours": numProp("Optional heavy iPad/iPhone processing hours."),
                "transferGB": numProp("Optional offload volume in GB."),
                "reservePercent": numProp("Optional reserve margin percent (default 25)."),
                "androidOffload": boolProp("If true, applies Android offload factor (default false).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "create_packing_list",
            domain: .gear,
            tier: .metadataWrite,
            description: "Create a new shoot packing checklist optionally from a template, all inventory, or essentials only.",
            parametersSchema: [
                "title": strProp("Checklist title."),
                "location": strProp("Shoot location or circuit."),
                "shootDate": strProp("Optional ISO-8601 shoot date."),
                "templateName": strProp("Optional template name substring (e.g. 'Motorsport Trackside', 'Night', 'Travel Light')."),
                "includeAllInventory": boolProp("Copy owned inventory into the list."),
                "essentialsOnly": boolProp("When includeAllInventory is true, copy only essential items."),
                "linkedEventId": strProp("Optional motorsport event UUID."),
                "maxBagWeightGrams": intProp("Optional bag weight cap in grams.")
            ],
            required: ["title"]
        ),
        OpenClawToolSpec(
            name: "update_packing_list_items",
            domain: .gear,
            tier: .metadataWrite,
            description: "Add an item (from inventory ID, catalog ID, or custom name) or toggle/set packed state on a checklist entry.",
            parametersSchema: [
                "listId": strProp("Target packing list UUID."),
                "action": strProp("Either 'add_item' or 'set_packed'."),
                "entryId": strProp("Entry UUID for set_packed."),
                "isPacked": boolProp("Desired packed state for set_packed (toggles if omitted)."),
                "inventoryItemId": strProp("Optional GearItem UUID to add."),
                "catalogEntryId": strProp("Optional GearCatalogEntry UUID to add."),
                "name": strProp("Custom item name when adding without IDs."),
                "category": strProp("GearCategory rawValue for custom item (default accessories)."),
                "quantity": intProp("Quantity (default 1)."),
                "weightGrams": intProp("Optional unit weight in grams."),
                "notes": strProp("Optional notes."),
                "isEssential": boolProp("Mark entry essential (default false).")
            ],
            required: ["listId", "action"]
        ),
        OpenClawToolSpec(
            name: "update_battery_charge",
            domain: .gear,
            tier: .metadataWrite,
            description: "Update charge percentage for a specific battery/power bank unit, top up one item's units, or mark all power gear 100% charged.",
            parametersSchema: [
                "action": strProp("One of 'set_unit', 'charge_item_full', or 'charge_all_full'."),
                "itemId": strProp("GearItem UUID (required for set_unit and charge_item_full)."),
                "unitIndex": intProp("0-based unit index (default 0)."),
                "chargePercent": intProp("Charge level 0-100 (for set_unit)."),
                "label": strProp("Optional unit label."),
                "markChargedNow": boolProp("Update lastChargedAt timestamp (default true).")
            ],
            required: ["action"]
        ),

        // Workflows, Denoise & Local Files (5)
        OpenClawToolSpec(
            name: "list_local_files",
            domain: .workflowsAndFiles,
            tier: .read,
            description: "List files and folders inside PhotoForge's local Files storage root (read-only; traversal outside local root is blocked).",
            parametersSchema: [
                "relativePath": strProp("Subdirectory path relative to PhotoForge Files root (default '')."),
                "includeDirectories": boolProp("Include directories (default true)."),
                "limit": intProp("Max entries (default 100, max 300).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "list_workflows_and_luts",
            domain: .workflowsAndFiles,
            tier: .read,
            description: "List saved automation workflows, step counts, available Cube LUT presets, and supported TreeNet denoise models.",
            parametersSchema: [:],
            required: []
        ),
        OpenClawToolSpec(
            name: "list_jobs_and_ingest_status",
            domain: .workflowsAndFiles,
            tier: .read,
            description: "Inspect background jobs (JobManager), DenoiseQueue items, and Camera Wi-Fi/FTP Live Ingest server status.",
            parametersSchema: [
                "jobLimit": intProp("Max background job records to return (default 25).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "run_workflow",
            domain: .workflowsAndFiles,
            tier: .heavyJob,
            description: "Enqueue a PhotoForge workflow on specified local relative file paths or the active motorsport session photos.",
            parametersSchema: [
                "workflowId": strProp("Workflow UUID."),
                "workflowName": strProp("Workflow name substring if workflowId is omitted."),
                "relativePaths": .object([
                    "type": .string("array"),
                    "description": .string("Relative paths under PhotoForge local Files storage."),
                    "items": .object(["type": .string("string")])
                ]),
                "useActiveMotorsportSession": boolProp("Use photos from the active motorsport session (default false)."),
                "minRating": intProp("When using active session, optional minimum rating filter.")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "queue_denoise",
            domain: .workflowsAndFiles,
            tier: .heavyJob,
            description: "Add local RAW/image files (relative to PhotoForge Files root) to DenoiseQueue and optionally start processing.",
            parametersSchema: [
                "relativePaths": .object([
                    "type": .string("array"),
                    "description": .string("Relative file paths inside PhotoForge Files storage."),
                    "items": .object(["type": .string("string")])
                ]),
                "model": strProp("Optional DenoiseModel rawValue (treeNetSuperLight, treeNetLight, treeNet, treeNetHeavy)."),
                "startImmediately": boolProp("Start the queue after adding (default false).")
            ],
            required: ["relativePaths"]
        ),

        // Backups, Transfers & Sync (2)
        OpenClawToolSpec(
            name: "get_servers_sync_and_transfers",
            domain: .serversAndSync,
            tier: .read,
            description: "Return configured server summaries (NO passwords/tokens/keys), backup presets, recent transfer history, shoot health snapshots, and catalog sync status.",
            parametersSchema: [
                "transferLimit": intProp("Max transfer history entries (default 20).")
            ],
            required: []
        ),
        OpenClawToolSpec(
            name: "trigger_backup_or_sync",
            domain: .serversAndSync,
            tier: .heavyJob,
            description: "Trigger NAS Hub catalog sync or enqueue an existing backup preset job.",
            parametersSchema: [
                "action": strProp("Either 'catalog_sync' or 'run_backup_preset'."),
                "presetId": strProp("BackupPreset UUID (for run_backup_preset)."),
                "presetName": strProp("BackupPreset name substring (for run_backup_preset).")
            ],
            required: ["action"]
        )
    ]

    nonisolated static func spec(named rawName: String) -> OpenClawToolSpec? {
        let normalized = normalizeToolName(rawName)
        return allSpecs.first { $0.name == normalized }
    }

    nonisolated static func normalizeToolName(_ rawName: String) -> String {
        if rawName.hasPrefix(OpenClawProtocolConstants.toolNamePrefix) {
            return String(rawName.dropFirst(OpenClawProtocolConstants.toolNamePrefix.count))
        }
        return rawName
    }

    nonisolated static func enabledSpecs(for permissions: OpenClawPermissionConfig) -> [OpenClawToolSpec] {
        allSpecs.filter { permissions.allows(domain: $0.domain, tier: $0.tier) }
    }

    nonisolated static func nodePluginToolDescriptors(for permissions: OpenClawPermissionConfig) -> [OpenClawJSONValue] {
        enabledSpecs(for: permissions).map(\.nodePluginDescriptor)
    }

    nonisolated static func mcpToolDefinitions(for permissions: OpenClawPermissionConfig) -> [OpenClawJSONValue] {
        enabledSpecs(for: permissions).map(\.mcpToolDefinition)
    }

    nonisolated static func bundledNodeSkillDescriptor() -> OpenClawJSONValue {
        let content = """
        ---
        name: photoforge-companion
        description: Guide for using PhotoForge iOS motorsport culling, pan-check, gear planner, workflows, denoise, and backup tools.
        ---

        # PhotoForge Companion Tools

        Use the `photoforge__*` MCP tools to inspect and assist the photographer inside PhotoForge on iPhone/iPad:
        - **Motorsport & Culling**: List events/sessions, filter photos, fetch safe EXIF, inspect resized GPS-stripped previews (`get_photo_preview`), run subject-vs-background panning sharpness analysis (`run_pan_check`), inspect entry-list coverage, and update ratings/color labels/rejects/car metadata.
        - **Gear & Power**: Search the built-in catalog (including dedicated chargers, power banks, cages, lenses, bodies), inspect owned inventory and battery charges, create packing lists, run `analyze_packing_list` for compatibility and Wh budgets, and log battery charges.
        - **Workflows, Denoise & Files**: Browse local PhotoForge files (read-only), inspect workflows/LUTs/jobs/FTP live ingest, enqueue workflows, or queue TreeNet denoise runs.
        - **Backups & Sync**: Inspect server/preset/transfer/sync summaries and trigger NAS Hub catalog sync or backup presets.

        Note: Permanent file deletion and Keychain secrets are intentionally never exposed.
        """
        return .object([
            "name": .string("photoforge-companion"),
            "description": .string("Motorsport culling, pan-check, gear planning, workflow, denoise, and backup guidance for PhotoForge iOS."),
            "content": .string(content)
        ])
    }

    nonisolated static func summarizeInvocation(toolName: String, arguments: [String: OpenClawJSONValue]) -> String {
        let normalized = normalizeToolName(toolName)
        switch normalized {
        case "update_photo_culling":
            let count = arguments["photoIds"]?.arrayValue?.count ?? 0
            return "Update culling metadata on \(count) photo(s)"
        case "create_motorsport_event_or_session":
            let action = arguments["action"]?.stringValue ?? "create"
            let name = arguments["name"]?.stringValue ?? ""
            return "\(action): \(name)"
        case "create_packing_list":
            return "Create packing list “\(arguments["title"]?.stringValue ?? "")”"
        case "update_packing_list_items":
            return "Update packing list items (\(arguments["action"]?.stringValue ?? ""))"
        case "update_battery_charge":
            return "Update battery charge (\(arguments["action"]?.stringValue ?? ""))"
        case "run_workflow":
            let wf = arguments["workflowName"]?.stringValue ?? arguments["workflowId"]?.stringValue ?? "workflow"
            return "Run workflow \(wf)"
        case "queue_denoise":
            let count = arguments["relativePaths"]?.arrayValue?.count ?? 0
            return "Queue \(count) file(s) for TreeNet denoise"
        case "trigger_backup_or_sync":
            let action = arguments["action"]?.stringValue ?? "sync"
            let target = arguments["presetName"]?.stringValue ?? arguments["presetId"]?.stringValue ?? "NAS Hub"
            return "Trigger \(action) (\(target))"
        default:
            return normalized
        }
    }

    // MARK: - Execution

    func execute(
        toolName: String,
        arguments: [String: OpenClawJSONValue],
        mediaConfig: OpenClawToolMediaConfig = OpenClawToolMediaConfig()
    ) async -> OpenClawMCPToolResult {
        let name = Self.normalizeToolName(toolName)
        switch name {
        case "list_motorsport_events": return executeListMotorsportEvents()
        case "list_session_photos": return executeListSessionPhotos(arguments)
        case "get_photo_details": return executeGetPhotoDetails(arguments, mediaConfig: mediaConfig)
        case "get_photo_preview": return executeGetPhotoPreview(arguments, mediaConfig: mediaConfig)
        case "run_pan_check": return await executeRunPanCheck(arguments)
        case "get_entry_list_coverage": return executeGetEntryListCoverage(arguments)
        case "update_photo_culling": return executeUpdatePhotoCulling(arguments)
        case "create_motorsport_event_or_session": return executeCreateEventOrSession(arguments)
        case "analyze_and_pick_bursts": return await executeAnalyzeAndPickBursts(arguments)
        case "run_car_number_ocr": return await executeRunCarNumberOCR(arguments)
        case "manage_entry_list": return executeManageEntryList(arguments)
        case "get_session_analytics": return executeGetSessionAnalytics(arguments)
        case "search_race_circuits": return executeSearchRaceCircuits(arguments)
        case "get_sun_and_light_plan": return executeGetSunAndLightPlan(arguments)
        case "calculate_optics_and_panning": return executeCalculateOpticsAndPanning(arguments)

        case "list_gear_inventory": return executeListGearInventory(arguments)
        case "search_gear_database": return executeSearchGearDatabase(arguments)
        case "list_packing_lists": return executeListPackingLists(arguments)
        case "analyze_packing_list": return executeAnalyzePackingList(arguments)
        case "create_packing_list": return executeCreatePackingList(arguments)
        case "update_packing_list_items": return executeUpdatePackingListItems(arguments)
        case "update_battery_charge": return executeUpdateBatteryCharge(arguments)

        case "list_local_files": return executeListLocalFiles(arguments)
        case "list_workflows_and_luts": return executeListWorkflowsAndLUTs()
        case "list_jobs_and_ingest_status": return executeListJobsAndIngestStatus(arguments)
        case "run_workflow": return executeRunWorkflow(arguments)
        case "queue_denoise": return executeQueueDenoise(arguments)

        case "get_servers_sync_and_transfers": return executeGetServersSyncAndTransfers(arguments)
        case "trigger_backup_or_sync": return executeTriggerBackupOrSync(arguments)

        default:
            return .error("Unknown PhotoForge tool: \(toolName)")
        }
    }

    // MARK: - Motorsport & Culling Handlers

    private func executeListMotorsportEvents() -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        let eventsJSON: [OpenClawJSONValue] = lib.events.map { event in
            let sessionsJSON: [OpenClawJSONValue] = event.sessions.map { session in
                .object([
                    "id": .string(session.id.uuidString),
                    "name": .string(session.name),
                    "scheduledStart": session.scheduledStart.map { .string(isoString($0)) } ?? .null,
                    "scheduledEnd": session.scheduledEnd.map { .string(isoString($0)) } ?? .null,
                    "annotatedCount": .int(Int64(session.annotations.count))
                ])
            }
            return .object([
                "id": .string(event.id.uuidString),
                "name": .string(event.name),
                "track": .string(event.track),
                "date": .string(isoString(event.date)),
                "endDate": event.endDate.map { .string(isoString($0)) } ?? .null,
                "rosterCount": .int(Int64(event.roster.count)),
                "sessions": .array(sessionsJSON)
            ])
        }
        return .json([
            "selectedEventId": lib.selectedEventID.map { .string($0.uuidString) } ?? .null,
            "selectedSessionId": lib.selectedSessionID.map { .string($0.uuidString) } ?? .null,
            "activeSessionPhotoCount": .int(Int64(lib.photos.count)),
            "events": .array(eventsJSON)
        ])
    }

    private func executeListSessionPhotos(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        if let eventIDStr = args["eventId"]?.stringValue, let eventID = UUID(uuidString: eventIDStr), lib.selectedEventID != eventID {
            lib.selectEvent(eventID)
        }
        if let sessionIDStr = args["sessionId"]?.stringValue, let sessionID = UUID(uuidString: sessionIDStr), lib.selectedSessionID != sessionID {
            lib.selectSession(sessionID)
        }
        let minRating = args["minRating"]?.intValue ?? 0
        let onlyRejected = args["onlyRejected"]?.boolValue ?? false
        let excludeRejected = args["excludeRejected"]?.boolValue ?? false
        let carFilter = args["carNumber"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let colorFilter = args["colorLabel"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let limit = max(1, min(200, args["limit"]?.intValue ?? 50))
        let offset = max(0, args["offset"]?.intValue ?? 0)

        let filtered = lib.photos.filter { photo in
            if photo.metadata.rating < minRating { return false }
            if onlyRejected && !photo.metadata.rejected { return false }
            if excludeRejected && photo.metadata.rejected { return false }
            if let carFilter, !carFilter.isEmpty,
               !photo.metadata.carNumber.lowercased().contains(carFilter) {
                return false
            }
            if let colorFilter, !colorFilter.isEmpty {
                let actual = photo.metadata.colorLabel?.rawValue.lowercased() ?? ""
                if actual != colorFilter { return false }
            }
            return true
        }

        let slice = Array(filtered.dropFirst(offset).prefix(limit))
        let items: [OpenClawJSONValue] = slice.map { photo in
            .object([
                "photoId": .string(photo.id),
                "fileName": .string(photo.url.lastPathComponent),
                "mediaKind": .string(photo.isVideo ? "video" : "photo"),
                "captureDate": .string(isoString(photo.correctedCaptureDate)),
                "rating": .int(Int64(photo.metadata.rating)),
                "colorLabel": photo.metadata.colorLabel.map { .string($0.rawValue) } ?? .null,
                "rejected": .bool(photo.metadata.rejected),
                "carNumber": .string(photo.metadata.carNumber),
                "driver": .string(photo.metadata.driver),
                "carClass": .string(photo.metadata.carClass),
                "position": .string(photo.metadata.position),
                "camera": .string(photo.camera.displayName),
                "iso": photo.captureSettings.iso.map { .int(Int64($0)) } ?? .null,
                "aperture": photo.captureSettings.aperture.map(OpenClawJSONValue.double) ?? .null,
                "shutterSeconds": photo.captureSettings.shutterSpeed.map(OpenClawJSONValue.double) ?? .null,
                "focalLengthMM": photo.captureSettings.focalLength.map(OpenClawJSONValue.double) ?? .null
            ])
        }

        return .json([
            "eventId": lib.selectedEventID.map { .string($0.uuidString) } ?? .null,
            "sessionId": lib.selectedSessionID.map { .string($0.uuidString) } ?? .null,
            "totalMatched": .int(Int64(filtered.count)),
            "offset": .int(Int64(offset)),
            "returned": .int(Int64(items.count)),
            "photos": .array(items)
        ])
    }

    private func executeGetPhotoDetails(
        _ args: [String: OpenClawJSONValue],
        mediaConfig: OpenClawToolMediaConfig
    ) -> OpenClawMCPToolResult {
        guard let resolved = resolvePhotoURL(from: args) else {
            return .error("Photo not found. Provide a valid photoId in the active motorsport session or a relativePath inside PhotoForge Files.")
        }
        let includeGPS = !mediaConfig.stripGPS && (args["includeGPS"]?.boolValue ?? false)
        var payload: [String: OpenClawJSONValue] = [
            "fileName": .string(resolved.url.lastPathComponent),
            "exif": .object(OpenClawMediaHelper.extractSafeEXIF(from: resolved.url, includeGPS: includeGPS))
        ]
        if let photo = resolved.photo {
            payload["photoId"] = .string(photo.id)
            payload["rating"] = .int(Int64(photo.metadata.rating))
            payload["colorLabel"] = photo.metadata.colorLabel.map { .string($0.rawValue) } ?? .null
            payload["rejected"] = .bool(photo.metadata.rejected)
            payload["carNumber"] = .string(photo.metadata.carNumber)
            payload["driver"] = .string(photo.metadata.driver)
            payload["carClass"] = .string(photo.metadata.carClass)
            payload["position"] = .string(photo.metadata.position)
            payload["camera"] = .string(photo.camera.displayName)
            payload["captureDate"] = .string(isoString(photo.correctedCaptureDate))
            if includeGPS, let coord = photo.coordinate {
                payload["gps"] = .object([
                    "latitude": .double(coord.latitude),
                    "longitude": .double(coord.longitude)
                ])
            }
        }
        return .json(payload)
    }

    private func executeGetPhotoPreview(
        _ args: [String: OpenClawJSONValue],
        mediaConfig: OpenClawToolMediaConfig
    ) -> OpenClawMCPToolResult {
        guard let resolved = resolvePhotoURL(from: args) else {
            return .error("Photo not found. Provide a valid photoId or relativePath.")
        }
        let requestedEdge = args["maxLongEdge"]?.intValue ?? mediaConfig.maxLongEdge
        let clampedEdge = max(320, min(2048, requestedEdge))
        guard let encoded = OpenClawMediaHelper.prepareJPEGAttachment(
            from: resolved.url,
            maxLongEdge: clampedEdge,
            quality: mediaConfig.jpegQuality,
            maxDecodedBytes: mediaConfig.maxDecodedBytes,
            stripGPS: mediaConfig.stripGPS
        ) else {
            return .error("Could not generate JPEG preview for \(resolved.url.lastPathComponent).")
        }
        let meta: [String: OpenClawJSONValue] = [
            "fileName": .string(encoded.fileName),
            "width": .int(Int64(encoded.width)),
            "height": .int(Int64(encoded.height)),
            "bytes": .int(Int64(encoded.data.count)),
            "gpsStripped": .bool(mediaConfig.stripGPS)
        ]
        return OpenClawMCPToolResult(
            content: [
                .text(OpenClawJSONValue.object(meta).jsonString(pretty: false)),
                .image(base64Data: encoded.data.base64EncodedString(), mimeType: "image/jpeg")
            ],
            structuredContent: meta,
            isError: false
        )
    }

    private func executeRunPanCheck(_ args: [String: OpenClawJSONValue]) async -> OpenClawMCPToolResult {
        guard let resolved = resolvePhotoURL(from: args) else {
            return .error("Photo not found. Provide a valid photoId or relativePath.")
        }
        let photoURL = resolved.url
        let uiImage = await Task.detached(priority: .utility) { () -> UIImage? in
            let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(photoURL as CFURL, srcOpts as CFDictionary) else {
                return nil
            }
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceShouldCache: false
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary).map(UIImage.init(cgImage:))
        }.value
        guard let uiImage else {
            return .error("Could not decode image \(resolved.url.lastPathComponent).")
        }
        let x = args["x"]?.doubleValue ?? 0.5
        let y = args["y"]?.doubleValue ?? 0.5
        let sizeRaw = args["regionSize"]?.stringValue?.lowercased() ?? "medium"
        let regionSize: PanCheckRegionSize = {
            switch sizeRaw {
            case "small": return .small
            case "large": return .large
            default: return .medium
            }
        }()

        guard let analyzed = await PhotoFocusSharpnessAnalyzer.analyzeWithField(uiImage, maxDimension: 512) else {
            return .error("Sharpness analysis failed for \(resolved.url.lastPathComponent).")
        }
        let eval = analyzed.field.evaluatePanCheck(at: CGPoint(x: x, y: y), regionSize: regionSize)
        return .json([
            "fileName": .string(resolved.url.lastPathComponent),
            "verdict": .string(eval.verdict.rawValue),
            "verdictTitle": .string(eval.verdict.title),
            "verdictSummary": .string(eval.verdict.subtitle),
            "subjectScore": .double(round2(eval.subjectScore)),
            "backgroundScore": .double(round2(eval.backgroundScore)),
            "separationRatio": .double(round2(eval.separationRatio)),
            "alongPanRatio": .double(round2(eval.alongPanRatio)),
            "backgroundStreakiness": .double(round2(eval.backgroundStreakiness)),
            "subjectVariance": .double(round2(eval.subjectVariance)),
            "backgroundVariance": .double(round2(eval.backgroundVariance)),
            "point": .object([
                "x": .double(round2(eval.normalizedPoint.x)),
                "y": .double(round2(eval.normalizedPoint.y))
            ]),
            "regionSize": .string(sizeRaw)
        ])
    }

    private func executeGetEntryListCoverage(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        if let eventIDStr = args["eventId"]?.stringValue, let eventID = UUID(uuidString: eventIDStr), lib.selectedEventID != eventID {
            lib.selectEvent(eventID)
        }
        let allSessions = args["allSessionsInEvent"]?.boolValue ?? true
        let summary = lib.entryCoverage(allSessionsInEvent: allSessions)
        let entriesJSON: [OpenClawJSONValue] = summary.entries.map { cov in
            .object([
                "carNumber": .string(cov.entry.carNumber),
                "driver": .string(cov.entry.driver),
                "team": .string(cov.entry.team),
                "carClass": .string(cov.entry.carClass),
                "status": .string(cov.status.rawValue),
                "photoCount": .int(Int64(cov.photoCount)),
                "keeperCount": .int(Int64(cov.keeperCount)),
                "bestRating": .int(Int64(cov.bestRating))
            ])
        }
        return .json([
            "eventId": lib.selectedEventID.map { .string($0.uuidString) } ?? .null,
            "allSessionsInEvent": .bool(allSessions),
            "activeCount": .int(Int64(summary.activeEntries.count)),
            "coveredCount": .int(Int64(summary.coveredCount)),
            "needsKeeperCount": .int(Int64(summary.needsKeeperCount)),
            "missingCount": .int(Int64(summary.missingCount)),
            "withdrawnCount": .int(Int64(summary.withdrawnCount)),
            "unrosteredCarNumbers": .array(summary.unrosteredCarNumbers.map(OpenClawJSONValue.string)),
            "entries": .array(entriesJSON)
        ])
    }

    private func executeUpdatePhotoCulling(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        guard let rawIDs = args["photoIds"]?.arrayValue?.compactMap(\.stringValue), !rawIDs.isEmpty else {
            return .error("Provide at least one photoId in photoIds.")
        }
        var resolvedIDs = Set<String>()
        for raw in rawIDs {
            if let match = findMotorsportPhoto(raw, in: lib) {
                resolvedIDs.insert(match.id)
            }
        }
        guard !resolvedIDs.isEmpty else {
            return .error("None of the requested photoIds matched photos in the active session.")
        }

        let newRating = args["rating"]?.intValue.map { max(0, min(5, $0)) }
        let newRejected = args["rejected"]?.boolValue
        let colorRaw = args["colorLabel"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let newDriver = args["driver"]?.stringValue
        let newCarNumber = args["carNumber"]?.stringValue
        let newCarClass = args["carClass"]?.stringValue
        let newPosition = args["position"]?.stringValue

        do {
            try lib.updateMetadata(for: resolvedIDs) { meta in
                if let newRating { meta.rating = newRating }
                if let newRejected { meta.rejected = newRejected }
                if let colorRaw {
                    if colorRaw == "none" || colorRaw.isEmpty {
                        meta.colorLabel = nil
                    } else if let label = MotorsportColorLabel(rawValue: colorRaw) {
                        meta.colorLabel = label
                    }
                }
                if let newDriver { meta.driver = newDriver }
                if let newCarNumber { meta.carNumber = newCarNumber }
                if let newCarClass { meta.carClass = newCarClass }
                if let newPosition { meta.position = newPosition }
            }
            return .json([
                "updatedCount": .int(Int64(resolvedIDs.count)),
                "photoIds": .array(resolvedIDs.sorted().map(OpenClawJSONValue.string))
            ])
        } catch {
            return .error("Failed to update culling metadata: \(error.localizedDescription)")
        }
    }

    private func executeCreateEventOrSession(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        let action = (args["action"]?.stringValue ?? "").lowercased()
        let name = (args["name"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return .error("name is required.")
        }
        let startDate = args["startDate"]?.stringValue.flatMap(parseISODate)
        let endDate = args["endDate"]?.stringValue.flatMap(parseISODate)

        do {
            switch action {
            case "create_event":
                let track = args["track"]?.stringValue ?? ""
                let start = startDate ?? Date()
                let end = endDate ?? start
                try lib.addEvent(
                    name: name,
                    track: track,
                    startDate: start,
                    endDate: end,
                    timeZoneIdentifier: args["timeZone"]?.stringValue
                )
                return .json([
                    "created": .string("event"),
                    "eventId": lib.selectedEventID.map { .string($0.uuidString) } ?? .null,
                    "name": .string(name),
                    "track": .string(track)
                ])
            case "create_session":
                if let eventIDStr = args["eventId"]?.stringValue, let eventID = UUID(uuidString: eventIDStr) {
                    lib.selectEvent(eventID)
                }
                try lib.addSession(name: name, scheduledStart: startDate, scheduledEnd: endDate)
                return .json([
                    "created": .string("session"),
                    "eventId": lib.selectedEventID.map { .string($0.uuidString) } ?? .null,
                    "sessionId": lib.selectedSessionID.map { .string($0.uuidString) } ?? .null,
                    "name": .string(name)
                ])
            default:
                return .error("action must be 'create_event' or 'create_session'.")
            }
        } catch {
            return .error("Motorsport creation failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Motorsport AI, Analytics & Track Planning Handlers

    private func executeAnalyzeAndPickBursts(_ args: [String: OpenClawJSONValue]) async -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        if let eventIDStr = args["eventId"]?.stringValue, let eventID = UUID(uuidString: eventIDStr), lib.selectedEventID != eventID {
            lib.selectEvent(eventID)
        }
        if let sessionIDStr = args["sessionId"]?.stringValue, let sessionID = UUID(uuidString: sessionIDStr), lib.selectedSessionID != sessionID {
            lib.selectSession(sessionID)
        }

        let groupingInterval = max(0.2, min(10.0, args["groupingIntervalSeconds"]?.doubleValue ?? 1.5))
        let profile = args["profile"]?.stringValue.flatMap(BurstScoringProfile.init(rawValue:)) ?? .motorsportPanning
        let winnerStarRating = max(1, min(5, args["winnerStarRating"]?.intValue ?? 4))
        let winnerColorRaw = args["winnerColorLabel"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let winnerColorLabel: MotorsportColorLabel? = winnerColorRaw.flatMap { MotorsportColorLabel(rawValue: $0) }
        let autoReject = args["autoReject"]?.boolValue ?? false
        let applyChanges = args["apply"]?.boolValue ?? true
        let limit = max(1, min(300, args["limit"]?.intValue ?? 120))

        let candidates = lib.photos.filter { !$0.isVideo }.prefix(limit)
        let inputs = candidates.map {
            MotorsportBurstInput(id: $0.id, url: $0.url, captureDate: $0.correctedCaptureDate)
        }
        guard !inputs.isEmpty else {
            return .json([
                "burstCount": .int(0),
                "analyzedPhotos": .int(0),
                "winners": .array([]),
                "nonWinnerCount": .int(0),
                "applied": .bool(false)
            ])
        }

        let groups = await MotorsportBurstAnalyzer.analyze(
            inputs,
            groupingInterval: groupingInterval,
            profile: profile
        )
        let plan = MotorsportBurstGroup.batchPickPlan(
            groups: groups,
            profile: profile,
            winnerStarRating: winnerStarRating,
            rejectNonWinners: autoReject
        )

        var applied = false
        if applyChanges && !plan.winnerIDs.isEmpty {
            do {
                try lib.updateMetadata(for: Set(plan.winnerIDs)) { meta in
                    if meta.rating < plan.winnerStarRating {
                        meta.rating = plan.winnerStarRating
                    }
                    if let winnerColorLabel {
                        meta.colorLabel = winnerColorLabel
                    }
                }
                if plan.rejectNonWinners && !plan.nonWinnerIDs.isEmpty {
                    try lib.updateMetadata(for: Set(plan.nonWinnerIDs)) { meta in
                        meta.rejected = true
                    }
                }
                applied = true
            } catch {
                return .error("Analyzed \(plan.burstCount) bursts but failed to save metadata: \(error.localizedDescription)")
            }
        }

        let groupSummaries: [OpenClawJSONValue] = groups.prefix(50).map { group in
            let winner = group.suggestedPhoto ?? group.photos.first
            return .object([
                "count": .int(Int64(group.photos.count)),
                "winnerId": winner.map { .string($0.id) } ?? .null,
                "winnerFileName": winner.map { .string($0.input.url.lastPathComponent) } ?? .null,
                "winnerScore": winner?.recommendationScore.map(OpenClawJSONValue.double) ?? .null,
                "sharpness": winner?.sharpness.map(OpenClawJSONValue.double) ?? .null
            ])
        }

        let winnerIDsJSON: [OpenClawJSONValue] = plan.winnerIDs.map(OpenClawJSONValue.string)
        let payload: [String: OpenClawJSONValue] = [
            "profile": .string(profile.rawValue),
            "groupingIntervalSeconds": .double(groupingInterval),
            "analyzedPhotos": .int(Int64(inputs.count)),
            "burstCount": .int(Int64(plan.burstCount)),
            "winnerCount": .int(Int64(plan.winnerCount)),
            "nonWinnerCount": .int(Int64(plan.nonWinnerCount)),
            "winnerStarRating": .int(Int64(plan.winnerStarRating)),
            "autoReject": .bool(plan.rejectNonWinners),
            "applied": .bool(applied),
            "winnerIds": .array(winnerIDsJSON),
            "groups": .array(groupSummaries)
        ]
        return .json(payload)
    }

    private func executeRunCarNumberOCR(_ args: [String: OpenClawJSONValue]) async -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        if let eventIDStr = args["eventId"]?.stringValue, let eventID = UUID(uuidString: eventIDStr), lib.selectedEventID != eventID {
            lib.selectEvent(eventID)
        }
        if let sessionIDStr = args["sessionId"]?.stringValue, let sessionID = UUID(uuidString: sessionIDStr), lib.selectedSessionID != sessionID {
            lib.selectSession(sessionID)
        }

        let threshold = max(0.0, min(1.0, args["confidenceThreshold"]?.doubleValue ?? 0.7))
        let onlyUntagged = args["onlyUntagged"]?.boolValue ?? true
        let applyChanges = args["apply"]?.boolValue ?? true
        let limit = max(1, min(200, args["limit"]?.intValue ?? 60))

        let targetPhotos = lib.photos.filter { photo in
            guard !photo.isVideo else { return false }
            if onlyUntagged && !photo.metadata.carNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
            return true
        }.prefix(limit)

        let inputs = targetPhotos.map { MotorsportCarNumberInput(photoID: $0.id, url: $0.url) }
        guard !inputs.isEmpty else {
            return .json([
                "scanned": .int(0),
                "taggedCount": .int(0),
                "needsReviewCount": .int(0),
                "tagged": .array([]),
                "needsReview": .array([])
            ])
        }

        let roster = lib.events.first(where: { $0.id == lib.selectedEventID })?.roster ?? []
        let suggestions = await MotorsportCarNumberRecognizer.suggest(for: inputs)

        var taggedJSON: [OpenClawJSONValue] = []
        var reviewJSON: [OpenClawJSONValue] = []
        var taggedCount = 0

        for suggestion in suggestions {
            guard let top = suggestion.candidates.first else {
                if let err = suggestion.errorMessage {
                    reviewJSON.append(.object([
                        "photoId": .string(suggestion.photoID),
                        "error": .string(err),
                        "candidates": .array([])
                    ]))
                }
                continue
            }

            let matchedRoster = MotorsportEntryListParser.lookup(carNumber: top, in: roster)
            let confidence: Double
            if matchedRoster != nil {
                confidence = suggestion.candidates.count == 1 ? 0.92 : 0.85
            } else if suggestion.candidates.count == 1 {
                confidence = 0.75
            } else {
                confidence = 0.55
            }

            if confidence >= threshold {
                if applyChanges {
                    do {
                        try lib.updateMetadata(for: [suggestion.photoID]) { meta in
                            meta.carNumber = matchedRoster?.carNumber ?? top
                            if let matchedRoster {
                                if meta.driver.isEmpty { meta.driver = matchedRoster.driver }
                                if meta.carClass.isEmpty { meta.carClass = matchedRoster.carClass }
                            }
                        }
                        taggedCount += 1
                    } catch {
                        reviewJSON.append(.object([
                            "photoId": .string(suggestion.photoID),
                            "candidates": .array(suggestion.candidates.map(OpenClawJSONValue.string)),
                            "confidence": .double(confidence),
                            "error": .string(error.localizedDescription)
                        ]))
                        continue
                    }
                }
                taggedJSON.append(.object([
                    "photoId": .string(suggestion.photoID),
                    "carNumber": .string(matchedRoster?.carNumber ?? top),
                    "driver": matchedRoster.map { .string($0.driver) } ?? .null,
                    "carClass": matchedRoster.map { .string($0.carClass) } ?? .null,
                    "confidence": .double(confidence),
                    "matchedRoster": .bool(matchedRoster != nil)
                ]))
            } else {
                reviewJSON.append(.object([
                    "photoId": .string(suggestion.photoID),
                    "topCandidate": .string(top),
                    "candidates": .array(suggestion.candidates.map(OpenClawJSONValue.string)),
                    "confidence": .double(confidence)
                ]))
            }
        }

        return .json([
            "scanned": .int(Int64(inputs.count)),
            "confidenceThreshold": .double(threshold),
            "applied": .bool(applyChanges),
            "taggedCount": .int(Int64(applyChanges ? taggedCount : taggedJSON.count)),
            "needsReviewCount": .int(Int64(reviewJSON.count)),
            "tagged": .array(taggedJSON),
            "needsReview": .array(reviewJSON)
        ])
    }

    private func executeManageEntryList(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        if let eventIDStr = args["eventId"]?.stringValue, let eventID = UUID(uuidString: eventIDStr), lib.selectedEventID != eventID {
            lib.selectEvent(eventID)
        }
        guard let eventID = lib.selectedEventID,
              let event = lib.events.first(where: { $0.id == eventID }) else {
            return .error("No active motorsport event selected.")
        }

        let action = (args["action"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func encodeRoster(_ roster: [MotorsportRosterEntry]) -> [OpenClawJSONValue] {
            roster.map { entry in
                .object([
                    "id": .string(entry.id.uuidString),
                    "carNumber": .string(entry.carNumber),
                    "driver": .string(entry.driver),
                    "team": .string(entry.team),
                    "carClass": .string(entry.carClass),
                    "isWithdrawn": .bool(entry.isWithdrawn)
                ])
            }
        }

        do {
            switch action {
            case "list":
                return .json([
                    "eventId": .string(event.id.uuidString),
                    "eventName": .string(event.name),
                    "count": .int(Int64(event.roster.count)),
                    "entries": .array(encodeRoster(event.roster))
                ])

            case "upsert":
                let rawCar = (args["carNumber"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawCar.isEmpty else { return .error("carNumber is required for upsert.") }
                let existing = lib.rosterEntry(forCarNumber: rawCar)
                let entry = MotorsportRosterEntry(
                    id: existing?.id ?? UUID(),
                    carNumber: MotorsportRosterEntry.cleanDisplayCarNumber(rawCar),
                    driver: args["driver"]?.stringValue ?? existing?.driver ?? "",
                    team: args["team"]?.stringValue ?? existing?.team ?? "",
                    carClass: args["carClass"]?.stringValue ?? existing?.carClass ?? "",
                    isWithdrawn: args["withdrawn"]?.boolValue ?? existing?.isWithdrawn ?? false
                )
                try lib.upsertRosterEntry(entry)
                return .json([
                    "status": .string(existing == nil ? "added" : "updated"),
                    "carNumber": .string(entry.carNumber),
                    "driver": .string(entry.driver),
                    "team": .string(entry.team),
                    "carClass": .string(entry.carClass),
                    "isWithdrawn": .bool(entry.isWithdrawn)
                ])

            case "remove":
                let rawCar = (args["carNumber"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawCar.isEmpty else { return .error("carNumber is required for remove.") }
                guard let existing = lib.rosterEntry(forCarNumber: rawCar) else {
                    return .error("Car #\(rawCar) not found in entry list.")
                }
                try lib.deleteRosterEntry(id: existing.id)
                return .json([
                    "status": .string("removed"),
                    "carNumber": .string(existing.carNumber)
                ])

            case "set_withdrawn":
                let rawCar = (args["carNumber"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawCar.isEmpty else { return .error("carNumber is required for set_withdrawn.") }
                guard let existing = lib.rosterEntry(forCarNumber: rawCar) else {
                    return .error("Car #\(rawCar) not found in entry list.")
                }
                let withdrawn = args["withdrawn"]?.boolValue ?? true
                try lib.setRosterEntryWithdrawn(withdrawn, id: existing.id)
                return .json([
                    "status": .string("updated"),
                    "carNumber": .string(existing.carNumber),
                    "isWithdrawn": .bool(withdrawn)
                ])

            case "import_text":
                guard let importData = args["importData"]?.stringValue, !importData.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .error("importData is required for import_text.")
                }
                let ext = (args["fileExtension"]?.stringValue ?? "csv").lowercased()
                let replaceExisting = args["replaceExisting"]?.boolValue ?? false
                let parsed = try MotorsportEntryListParser.parse(data: Data(importData.utf8), fileExtension: ext)
                let merged = MotorsportEntryListParser.merge(
                    existing: event.roster,
                    incoming: parsed.entries,
                    replaceExisting: replaceExisting
                )
                if replaceExisting {
                    try lib.clearRoster()
                }
                for entry in merged {
                    try lib.upsertRosterEntry(entry)
                }
                return .json([
                    "status": .string("imported"),
                    "format": .string(parsed.formatLabel),
                    "parsedCount": .int(Int64(parsed.entries.count)),
                    "skippedRows": .int(Int64(parsed.skippedRows)),
                    "totalRosterCount": .int(Int64(merged.count))
                ])

            default:
                return .error("Unsupported action '\(action)'. Use list, upsert, remove, set_withdrawn, or import_text.")
            }
        } catch {
            return .error("Entry list update failed: \(error.localizedDescription)")
        }
    }

    private func executeGetSessionAnalytics(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let lib = motorsportProvider()
        let gearStore = gearStoreProvider()
        if let eventIDStr = args["eventId"]?.stringValue, let eventID = UUID(uuidString: eventIDStr), lib.selectedEventID != eventID {
            lib.selectEvent(eventID)
        }
        if let sessionIDStr = args["sessionId"]?.stringValue, let sessionID = UUID(uuidString: sessionIDStr), lib.selectedSessionID != sessionID {
            lib.selectSession(sessionID)
        }

        let photos = lib.photos
        let total = photos.count
        var starCounts = [Int](repeating: 0, count: 6)
        var rejectedCount = 0
        var keeperCount = 0
        var shutterCounts: [String: Int] = [:]
        var carCounts: [String: Int] = [:]
        var samples: [GearAnalyticsPhotoSample] = []

        for photo in photos {
            let rating = max(0, min(5, photo.metadata.rating))
            starCounts[rating] += 1
            if photo.metadata.rejected {
                rejectedCount += 1
            } else if rating >= 4 {
                keeperCount += 1
            }
            if let shutter = photo.captureSettings.shutterSpeed, shutter > 0 {
                let label = FieldOpticsCalculator.formatShutterSpeed(shutter)
                shutterCounts[label, default: 0] += 1
            }
            let car = photo.metadata.carNumber.trimmingCharacters(in: .whitespacesAndNewlines)
            if !car.isEmpty {
                carCounts[car, default: 0] += 1
            }
            samples.append(GearAnalyticsPhotoSample(
                cameraName: photo.camera.displayName,
                lensName: photo.captureSettings.lens ?? "",
                focalLengthMM: photo.captureSettings.focalLength,
                rating: rating,
                rejected: photo.metadata.rejected
            ))
        }

        let gearAnalytics = MotorsportAnalyticsEngine.computeGearAnalytics(
            samples: samples,
            lockerItems: gearStore.inventory
        )
        let keeperRate = total > 0 ? (Double(keeperCount) / Double(total)) : 0.0

        func encodeBuckets(_ buckets: [GearUsageBucket]) -> [OpenClawJSONValue] {
            buckets.prefix(10).map { b in
                .object([
                    "label": .string(b.label),
                    "totalShots": .int(Int64(b.totalShots)),
                    "keeperShots": .int(Int64(b.keeperShots)),
                    "keeperRate": .double(b.keeperRate)
                ])
            }
        }

        let topShutters: [OpenClawJSONValue] = shutterCounts
            .sorted { $0.value > $1.value }
            .prefix(10)
            .map { .object(["shutter": .string($0.key), "count": .int(Int64($0.value))]) }

        let topCars: [OpenClawJSONValue] = carCounts
            .sorted { $0.value > $1.value }
            .prefix(20)
            .map { .object(["carNumber": .string($0.key), "count": .int(Int64($0.value))]) }

        return .json([
            "totalPhotos": .int(Int64(total)),
            "keeperCount4Plus": .int(Int64(keeperCount)),
            "keeperRate": .double(keeperRate),
            "rejectedCount": .int(Int64(rejectedCount)),
            "starDistribution": .object([
                "0": .int(Int64(starCounts[0])),
                "1": .int(Int64(starCounts[1])),
                "2": .int(Int64(starCounts[2])),
                "3": .int(Int64(starCounts[3])),
                "4": .int(Int64(starCounts[4])),
                "5": .int(Int64(starCounts[5]))
            ]),
            "cameras": .array(encodeBuckets(gearAnalytics.cameras)),
            "lenses": .array(encodeBuckets(gearAnalytics.lenses)),
            "focalLengthRanges": .array(encodeBuckets(gearAnalytics.focalLengthRanges)),
            "topShutterSpeeds": .array(topShutters),
            "shotsPerCar": .array(topCars)
        ])
    }

    private func executeSearchRaceCircuits(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let query = (args["query"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let regionFilter = args["region"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let limit = max(1, min(50, args["limit"]?.intValue ?? 15))

        let matches = RaceCircuitDatabase.allCircuits.filter { circuit in
            if let regionFilter, !regionFilter.isEmpty {
                if circuit.region.rawValue.lowercased() != regionFilter {
                    return false
                }
            }
            if query.isEmpty { return true }
            if circuit.name.lowercased().contains(query) || circuit.shortName.lowercased().contains(query) || circuit.country.lowercased().contains(query) {
                return true
            }
            return circuit.searchAliases.contains { $0.lowercased().contains(query) }
        }

        let jsonCircuits: [OpenClawJSONValue] = matches.prefix(limit).map { c in
            .object([
                "id": .string(c.id),
                "name": .string(c.name),
                "shortName": .string(c.shortName),
                "country": .string(c.country),
                "region": .string(c.region.rawValue),
                "latitude": .double(c.latitude),
                "longitude": .double(c.longitude),
                "timeZone": .string(c.timeZoneIdentifier),
                "aliases": .array(c.searchAliases.map(OpenClawJSONValue.string))
            ])
        }

        return .json([
            "totalMatched": .int(Int64(matches.count)),
            "returned": .int(Int64(jsonCircuits.count)),
            "circuits": .array(jsonCircuits)
        ])
    }

    private func executeGetSunAndLightPlan(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let matchedCircuit = args["circuitQuery"]?.stringValue.flatMap { RaceCircuitDatabase.match(trackName: $0) }
        let lat = args["latitude"]?.doubleValue ?? matchedCircuit?.latitude
        let lon = args["longitude"]?.doubleValue ?? matchedCircuit?.longitude
        guard let lat, let lon else {
            return .error("Provide either a valid circuitQuery or both latitude and longitude.")
        }

        let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        let tz = SolarLunarCalculator.resolvedTimeZone(
            identifier: args["timeZone"]?.stringValue ?? matchedCircuit?.timeZoneIdentifier,
            longitude: lon
        )
        let date = args["date"]?.stringValue.flatMap(parseISODate) ?? Date()
        let aimBearing = args["aimBearingDegrees"]?.doubleValue

        let schedule = SolarLunarCalculator.dailySolarSchedule(for: date, coordinate: coordinate, timeZone: tz)
        let position = SolarLunarCalculator.solarPosition(at: date, coordinate: coordinate)
        let lighting = SolarLunarCalculator.assessLighting(sun: position, aimBearingDegrees: aimBearing)

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = tz
        isoFormatter.formatOptions = [.withInternetDateTime]

        func fmt(_ d: Date?) -> OpenClawJSONValue {
            d.map { .string(isoFormatter.string(from: $0)) } ?? .null
        }

        return .json([
            "circuit": matchedCircuit.map { .string($0.name) } ?? .null,
            "latitude": .double(lat),
            "longitude": .double(lon),
            "timeZone": .string(tz.identifier),
            "date": .string(isoFormatter.string(from: date)),
            "sunrise": fmt(schedule.sunrise),
            "sunriseAzimuthDegrees": schedule.sunriseAzimuthDegrees.map(OpenClawJSONValue.double) ?? .null,
            "morningGoldenHourEnd": fmt(schedule.morningGoldenHourEnd),
            "solarNoon": fmt(schedule.solarNoon),
            "solarNoonElevationDegrees": .double(schedule.solarNoonElevationDegrees),
            "afternoonGoldenHourStart": fmt(schedule.afternoonGoldenHourStart),
            "sunset": fmt(schedule.sunset),
            "sunsetAzimuthDegrees": schedule.sunsetAzimuthDegrees.map(OpenClawJSONValue.double) ?? .null,
            "currentSun": .object([
                "azimuthDegrees": .double(position.azimuthDegrees),
                "cardinal": .string(position.cardinalAzimuth),
                "elevationDegrees": .double(position.elevationDegrees),
                "phase": .string(position.phase.title),
                "isAboveHorizon": .bool(position.isSunAboveHorizon)
            ]),
            "lightingAssessment": .object([
                "headline": .string(lighting.headline),
                "detail": .string(lighting.detail),
                "angleDeltaDegrees": lighting.angleDeltaDegrees.map(OpenClawJSONValue.double) ?? .null
            ])
        ])
    }

    private func executeCalculateOpticsAndPanning(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        guard let focalLengthMM = args["focalLengthMM"]?.doubleValue, focalLengthMM > 0 else {
            return .error("focalLengthMM must be a positive number.")
        }
        let aperture = max(0.7, args["aperture"]?.doubleValue ?? 4.0)
        let distanceMeters = max(0.3, args["distanceMeters"]?.doubleValue ?? 25.0)
        let speedKPH = max(1.0, args["speedKPH"]?.doubleValue ?? 180.0)
        let approachAngle = max(1.0, min(180.0, args["approachAngleDegrees"]?.doubleValue ?? 90.0))
        let sensorRaw = args["sensorFormat"]?.stringValue ?? "Full Frame"
        let megapixels = max(4.0, args["megapixels"]?.doubleValue ?? 24.0)
        let subjectW = max(0.1, args["subjectWidthMeters"]?.doubleValue ?? 4.6)
        let subjectH = max(0.1, args["subjectHeightMeters"]?.doubleValue ?? 1.3)

        let sensor = SensorFormatProfile.resolve(from: sensorRaw)
        let dof = FieldOpticsCalculator.calculateDepthOfField(
            focalLengthMM: focalLengthMM,
            aperture: aperture,
            focusDistanceMeters: distanceMeters,
            sensor: sensor,
            megapixels: megapixels
        )
        let pan = FieldOpticsCalculator.calculatePanning(
            speedKPH: speedKPH,
            distanceMeters: distanceMeters,
            approachAngleDegrees: approachAngle,
            focalLengthMM: focalLengthMM,
            sensor: sensor
        )
        let framing = FieldOpticsCalculator.calculateFraming(
            focalLengthMM: focalLengthMM,
            distanceMeters: distanceMeters,
            sensor: sensor,
            subjectWidthMeters: subjectW,
            subjectHeightMeters: subjectH,
            frameOrientation: .landscape
        )

        return .json([
            "sensor": .string(sensor.name),
            "equivalentFocalLengthMM": .double(focalLengthMM * sensor.cropFactor),
            "depthOfField": .object([
                "hyperfocalMeters": .double(dof.hyperfocalMeters),
                "nearLimitMeters": .double(dof.nearLimitMeters),
                "farLimitMeters": dof.farLimitMeters.map(OpenClawJSONValue.double) ?? .null,
                "totalDepthMeters": dof.totalDepthMeters.map(OpenClawJSONValue.double) ?? .null,
                "diffractionStartFStop": .double(dof.diffractionStartFStop),
                "isDiffractionLimited": .bool(dof.isDiffractionLimited)
            ]),
            "panning": .object([
                "difficulty": .string(pan.difficulty.rawValue),
                "angularVelocityDegPerSec": .double(pan.angularVelocityDegPerSec),
                "artisticPanShutter": .string(FieldOpticsCalculator.formatShutterSpeed(pan.artisticPanSeconds)),
                "sweetSpotPanShutter": .string(FieldOpticsCalculator.formatShutterSpeed(pan.sweetSpotPanSeconds)),
                "safePanShutter": .string(FieldOpticsCalculator.formatShutterSpeed(pan.safePanSeconds)),
                "motionFreezeShutter": .string(FieldOpticsCalculator.formatShutterSpeed(pan.motionFreezeSeconds)),
                "carTravelDuringSweetSpotMeters": .double(pan.carTravelDuringSweetSpotMeters)
            ]),
            "framing": .object([
                "horizontalFoVDeg": .double(framing.horizontalFoVDeg),
                "verticalFoVDeg": .double(framing.verticalFoVDeg),
                "widthFillPercent": .double(framing.widthFillPercent),
                "heightFillPercent": .double(framing.heightFillPercent),
                "recommendedFocalMMFor70Percent": .double(framing.recommendedFocalMMFor70Percent),
                "verdict": .string(framing.verdict.rawValue)
            ])
        ])
    }

    // MARK: - Live Context Snapshot (for Chat Messages)

    func buildLiveContextSnapshot(permissions: OpenClawPermissionConfig) -> OpenClawContextDraft? {
        var summaryParts: [String] = []
        var detail: [String: String] = [:]

        if permissions.readGear {
            let store = gearStoreProvider()
            if !store.inventory.isEmpty {
                let itemDescriptions: [String] = store.inventory.prefix(40).map { item in
                    var desc = item.name
                    if item.defaultQuantity > 1 {
                        desc += " x\(item.defaultQuantity)"
                    }
                    let units = item.resolvedBatteryUnits
                    if !units.isEmpty {
                        let charges = units.map { "\($0.chargePercent)%" }.joined(separator: "/")
                        desc += " [chg \(charges)]"
                    }
                    return desc
                }
                let overflow = store.inventory.count > 40 ? " (+\(store.inventory.count - 40) more)" : ""
                summaryParts.append("Owned Gear (\(store.inventory.count)): \(itemDescriptions.joined(separator: ", "))\(overflow)")
                detail["gearCount"] = "\(store.inventory.count)"
                let byCat = Dictionary(grouping: store.inventory, by: { $0.category.title })
                    .sorted(by: { $0.key < $1.key })
                    .map { "\($0.key): \($0.value.count)" }
                    .joined(separator: ", ")
                if !byCat.isEmpty {
                    detail["gearByCategory"] = byCat
                }
            } else {
                summaryParts.append("Owned Gear: none added yet")
                detail["gearCount"] = "0"
            }

            if !store.lists.isEmpty {
                let listSummaries = store.lists.prefix(8).map { list -> String in
                    let packed = list.entries.filter(\.isPacked).count
                    return "\(list.title) (\(packed)/\(list.entries.count) packed)"
                }.joined(separator: ", ")
                summaryParts.append("Packing Lists (\(store.lists.count)): \(listSummaries)")
                detail["packingListCount"] = "\(store.lists.count)"
            }
        }

        if permissions.readMotorsport {
            let lib = motorsportProvider()
            if let eventID = lib.selectedEventID,
               let event = lib.events.first(where: { $0.id == eventID }) {
                var eventLine = "Active Event: \(event.name)"
                if !event.track.isEmpty {
                    eventLine += " @ \(event.track)"
                }
                if let sessionID = lib.selectedSessionID,
                   let session = event.sessions.first(where: { $0.id == sessionID }) {
                    eventLine += " / Session: \(session.name) (\(lib.photos.count) photos)"
                    detail["activeSession"] = session.name
                }
                summaryParts.append(eventLine)
                detail["activeEvent"] = event.name
                detail["activeSessionPhotos"] = "\(lib.photos.count)"
            }
        }

        guard !summaryParts.isEmpty else { return nil }
        return OpenClawContextDraft(
            title: "PhotoForge Live State",
            summary: summaryParts.joined(separator: " | "),
            page: "OpenClaw Chat",
            detail: detail
        )
    }

    // MARK: - Gear Planner & Power Handlers

    private func executeListGearInventory(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let store = gearStoreProvider()
        let catFilter = args["category"]?.stringValue.flatMap(GearCategory.init(rawValue:))
        let query = args["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""

        let items = store.inventory.filter { item in
            if let catFilter, item.category != catFilter { return false }
            if !query.isEmpty {
                let hay = "\(item.brand) \(item.name) \(item.notes)".lowercased()
                if !hay.contains(query) { return false }
            }
            return true
        }

        let jsonItems: [OpenClawJSONValue] = items.map { item in
            let units: [OpenClawJSONValue] = item.resolvedBatteryUnits.enumerated().map { idx, unit in
                .object([
                    "unitIndex": .int(Int64(idx)),
                    "label": .string(unit.label),
                    "chargePercent": .int(Int64(unit.chargePercent)),
                    "lastChargedAt": unit.lastChargedAt.map { .string(isoString($0)) } ?? .null
                ])
            }
            return .object([
                "id": .string(item.id.uuidString),
                "name": .string(item.name),
                "brand": .string(item.brand),
                "category": .string(item.category.rawValue),
                "categoryTitle": .string(item.category.title),
                "quantity": .int(Int64(item.defaultQuantity)),
                "weightGrams": item.weightGrams.map { .int(Int64($0)) } ?? .null,
                "isEssential": .bool(item.isEssential),
                "powerKind": item.specs.powerKind.map { .string($0.rawValue) } ?? .null,
                "capacityMAh": item.specs.capacityMAh.map { .int(Int64($0)) } ?? .null,
                "energyCapacityWh": item.specs.energyCapacityWh.map(OpenClawJSONValue.double) ?? .null,
                "ratedOutputWh": item.specs.ratedOutputWh.map(OpenClawJSONValue.double) ?? .null,
                "maxOutputWatts": item.specs.maxOutputWatts.map { .int(Int64($0)) } ?? .null,
                "batteryUnits": .array(units)
            ])
        }

        return .json([
            "total": .int(Int64(jsonItems.count)),
            "items": .array(jsonItems)
        ])
    }

    private func executeSearchGearDatabase(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let store = gearStoreProvider()
        let query = args["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let catFilter = args["category"]?.stringValue.flatMap(GearCategory.init(rawValue:))
        let limit = max(1, min(100, args["limit"]?.intValue ?? 25))
        let tokens = query.split(separator: " ").map(String.init)

        let matches = store.catalogEntries.filter { entry in
            if let catFilter, entry.category != catFilter { return false }
            if tokens.isEmpty { return true }
            let hay = "\(entry.brand) \(entry.name) \(entry.modelCode) \(entry.series) \(entry.category.title) \(entry.notes) \(entry.specs.mountSystem) \(entry.specs.batteryType)".lowercased()
            return tokens.allSatisfy { hay.contains($0) }
        }

        let results: [OpenClawJSONValue] = matches.prefix(limit).map { entry in
            .object([
                "id": .string(entry.id.uuidString),
                "brand": .string(entry.brand),
                "name": .string(entry.name),
                "modelCode": .string(entry.modelCode),
                "category": .string(entry.category.rawValue),
                "categoryTitle": .string(entry.category.title),
                "weightGrams": entry.weightGrams.map { .int(Int64($0)) } ?? .null,
                "maxOutputWatts": entry.specs.maxOutputWatts.map { .int(Int64($0)) } ?? .null,
                "capacityMAh": entry.specs.capacityMAh.map { .int(Int64($0)) } ?? .null,
                "energyCapacityWh": entry.specs.energyCapacityWh.map(OpenClawJSONValue.double) ?? .null,
                "ratedOutputWh": entry.specs.ratedOutputWh.map(OpenClawJSONValue.double) ?? .null,
                "notes": .string(entry.notes)
            ])
        }

        return .json([
            "totalMatched": .int(Int64(matches.count)),
            "returned": .int(Int64(results.count)),
            "entries": .array(results)
        ])
    }

    private func executeListPackingLists(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let store = gearStoreProvider()
        let includeTemplates = args["includeTemplates"]?.boolValue ?? true
        let listsJSON: [OpenClawJSONValue] = store.lists.map { list in
            let packedCount = list.entries.filter(\.isPacked).count
            let totalWeight = list.entries.reduce(0) { sum, entry in
                sum + (entry.weightGrams ?? 0) * max(1, entry.quantity)
            }
            return .object([
                "id": .string(list.id.uuidString),
                "title": .string(list.title),
                "location": .string(list.location),
                "shootDate": list.shootDate.map { .string(isoString($0)) } ?? .null,
                "linkedEventId": list.linkedMotorsportEventID.map { .string($0.uuidString) } ?? .null,
                "entryCount": .int(Int64(list.entries.count)),
                "packedCount": .int(Int64(packedCount)),
                "totalWeightGrams": .int(Int64(totalWeight)),
                "maxBagWeightGrams": list.maxBagWeightGrams.map { .int(Int64($0)) } ?? .null,
                "entries": .array(list.entries.map { entry in
                    .object([
                        "id": .string(entry.id.uuidString),
                        "name": .string(entry.name),
                        "category": .string(entry.category.rawValue),
                        "quantity": .int(Int64(entry.quantity)),
                        "isPacked": .bool(entry.isPacked),
                        "isEssential": .bool(entry.isEssential)
                    ])
                })
            ])
        }

        var response: [String: OpenClawJSONValue] = [
            "lists": .array(listsJSON)
        ]
        if includeTemplates {
            response["templates"] = .array(store.allTemplates.map { tpl in
                .object([
                    "id": .string(tpl.id.uuidString),
                    "name": .string(tpl.name),
                    "summary": .string(tpl.summary),
                    "entryCount": .int(Int64(tpl.entries.count))
                ])
            })
        }
        return .json(response)
    }

    private func executeAnalyzePackingList(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let store = gearStoreProvider()
        let list: GearPackingList? = {
            if let idStr = args["listId"]?.stringValue, let id = UUID(uuidString: idStr) {
                return store.lists.first { $0.id == id }
            }
            return store.lists.first
        }()
        guard let list else {
            return .error("No packing list found.")
        }

        let report = GearKitAnalyzer.analyze(list: list, inventory: store.inventory)
        let issuesJSON: [OpenClawJSONValue] = report.issues.map { issue in
            .object([
                "severity": .string(issue.severity.rawValue),
                "title": .string(issue.title),
                "detail": .string(issue.detail)
            ])
        }
        let capacityJSON: [OpenClawJSONValue] = report.capacityEstimates.map { est in
            .object([
                "cameraName": .string(est.cameraName),
                "totalCardCapacityGB": .int(Int64(est.totalCardCapacityGB)),
                "losslessCompressedRAWShots": .int(Int64(est.losslessCompressedRAWShots)),
                "fineJPEGShots": .int(Int64(est.fineJPEGShots))
            ])
        }

        var result: [String: OpenClawJSONValue] = [
            "listId": .string(list.id.uuidString),
            "title": .string(list.title),
            "criticalCount": .int(Int64(report.criticalCount)),
            "warningCount": .int(Int64(report.warningCount)),
            "issues": .array(issuesJSON),
            "capacityEstimates": .array(capacityJSON)
        ]

        let hasEnergyInputs = args["expectedShots"] != nil
            || args["videoMinutes"] != nil
            || args["shootHours"] != nil
            || args["heavyProcessingHours"] != nil
            || args["transferGB"] != nil
        if hasEnergyInputs {
            let worksheet = EnergyPlannerWorksheet(
                expectedShots: args["expectedShots"]?.intValue ?? 0,
                videoMinutes: args["videoMinutes"]?.doubleValue ?? 0,
                shootHours: args["shootHours"]?.doubleValue ?? 0,
                heavyProcessingHours: args["heavyProcessingHours"]?.doubleValue ?? 0,
                transferGB: args["transferGB"]?.doubleValue ?? 0,
                androidOffload: args["androidOffload"]?.boolValue ?? false,
                reservePercent: args["reservePercent"]?.doubleValue ?? 25
            )
            let plan = EnergyPlannerCalculator.plan(
                worksheet: worksheet,
                checklist: list,
                inventory: store.inventory
            )
            result["energyPlan"] = .object([
                "cameraWh": .double(round2(plan.cameraWh)),
                "appleWh": .double(round2(plan.appleWh)),
                "requiredWh": .double(round2(plan.requiredWh)),
                "packedWh": .double(round2(plan.packedWh)),
                "shortfallWh": .double(round2(plan.shortfallWh)),
                "uncoveredWh": .double(round2(plan.uncoveredWh)),
                "suggestions": .array(plan.suggestions.map { s in
                    .object([
                        "itemName": .string(s.itemName),
                        "unitLabel": .string(s.unitLabel),
                        "availableWh": .double(round2(s.availableWh)),
                        "kind": .string(s.kind.rawValue)
                    ])
                })
            ])
        }
        return .json(result)
    }

    private func executeCreatePackingList(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let store = gearStoreProvider()
        let title = (args["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .error("title is required.") }
        let template: GearKitTemplate? = args["templateName"]?.stringValue.flatMap { name in
            let q = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return nil }
            return store.allTemplates.first { $0.name.lowercased().contains(q) }
        }
        let linkedEventID = args["linkedEventId"]?.stringValue.flatMap(UUID.init(uuidString:))
        let created = store.createList(
            title: title,
            shootDate: args["shootDate"]?.stringValue.flatMap(parseISODate),
            location: args["location"]?.stringValue ?? "",
            linkedMotorsportEventID: linkedEventID,
            fromTemplate: template,
            includeAllInventory: args["includeAllInventory"]?.boolValue ?? false,
            essentialsOnly: args["essentialsOnly"]?.boolValue ?? false,
            maxBagWeightGrams: args["maxBagWeightGrams"]?.intValue
        )
        return .json([
            "listId": .string(created.id.uuidString),
            "title": .string(created.title),
            "entryCount": .int(Int64(created.entries.count)),
            "templateUsed": template.map { .string($0.name) } ?? .null
        ])
    }

    private func executeUpdatePackingListItems(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let store = gearStoreProvider()
        guard let listIDStr = args["listId"]?.stringValue,
              let listID = UUID(uuidString: listIDStr),
              let list = store.lists.first(where: { $0.id == listID }) else {
            return .error("Valid listId is required.")
        }
        let action = (args["action"]?.stringValue ?? "").lowercased()
        switch action {
        case "set_packed":
            guard let entryIDStr = args["entryId"]?.stringValue,
                  let entryID = UUID(uuidString: entryIDStr),
                  let entry = list.entries.first(where: { $0.id == entryID }) else {
                return .error("Valid entryId in list is required.")
            }
            if let desired = args["isPacked"]?.boolValue {
                if entry.isPacked != desired {
                    store.togglePacked(entryID: entryID, in: listID)
                }
            } else {
                store.togglePacked(entryID: entryID, in: listID)
            }
            let updated = store.lists.first(where: { $0.id == listID })?.entries.first(where: { $0.id == entryID })
            return .json([
                "listId": .string(listID.uuidString),
                "entryId": .string(entryID.uuidString),
                "isPacked": .bool(updated?.isPacked ?? false)
            ])

        case "add_item":
            let quantity = max(1, args["quantity"]?.intValue ?? 1)
            let entry: GearChecklistEntry
            if let invIDStr = args["inventoryItemId"]?.stringValue,
               let invID = UUID(uuidString: invIDStr),
               let item = store.inventory.first(where: { $0.id == invID }) {
                var copy = GearChecklistEntry(from: item)
                copy.quantity = quantity
                entry = copy
            } else if let catIDStr = args["catalogEntryId"]?.stringValue,
                      let catID = UUID(uuidString: catIDStr),
                      let cat = store.catalogEntries.first(where: { $0.id == catID }) {
                entry = GearChecklistEntry(
                    name: cat.name,
                    category: cat.category,
                    quantity: quantity,
                    weightGrams: cat.weightGrams,
                    notes: args["notes"]?.stringValue ?? cat.notes,
                    isEssential: args["isEssential"]?.boolValue ?? false,
                    brand: cat.brand,
                    specs: cat.specs
                )
            } else {
                let name = (args["name"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else {
                    return .error("Provide inventoryItemId, catalogEntryId, or name.")
                }
                let category = args["category"]?.stringValue.flatMap(GearCategory.init(rawValue:)) ?? .accessories
                entry = GearChecklistEntry(
                    name: name,
                    category: category,
                    quantity: quantity,
                    weightGrams: args["weightGrams"]?.intValue,
                    notes: args["notes"]?.stringValue ?? "",
                    isEssential: args["isEssential"]?.boolValue ?? false
                )
            }
            store.addEntry(entry, to: listID)
            return .json([
                "listId": .string(listID.uuidString),
                "addedName": .string(entry.name),
                "category": .string(entry.category.rawValue),
                "quantity": .int(Int64(entry.quantity))
            ])

        default:
            return .error("action must be 'add_item' or 'set_packed'.")
        }
    }

    private func executeUpdateBatteryCharge(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let store = gearStoreProvider()
        let action = (args["action"]?.stringValue ?? "").lowercased()
        switch action {
        case "charge_all_full":
            store.chargeAllPowerGearToFull()
            return .json(["status": .string("charged_all_power_gear_to_100")])

        case "charge_item_full":
            guard let idStr = args["itemId"]?.stringValue, let id = UUID(uuidString: idStr) else {
                return .error("Valid itemId is required.")
            }
            store.chargeAllUnitsToFull(itemID: id)
            return .json(["itemId": .string(id.uuidString), "status": .string("charged_item_to_100")])

        case "set_unit":
            guard let idStr = args["itemId"]?.stringValue, let id = UUID(uuidString: idStr),
                  let percent = args["chargePercent"]?.intValue else {
                return .error("itemId and chargePercent are required.")
            }
            let unitIndex = max(0, args["unitIndex"]?.intValue ?? 0)
            let clamped = max(0, min(100, percent))
            store.updateBatteryUnit(
                itemID: id,
                unitIndex: unitIndex,
                chargePercent: clamped,
                label: args["label"]?.stringValue,
                markChargedNow: args["markChargedNow"]?.boolValue ?? true
            )
            return .json([
                "itemId": .string(id.uuidString),
                "unitIndex": .int(Int64(unitIndex)),
                "chargePercent": .int(Int64(clamped))
            ])

        default:
            return .error("action must be 'set_unit', 'charge_item_full', or 'charge_all_full'.")
        }
    }

    // MARK: - Workflows, Denoise & Local Files Handlers

    private func executeListLocalFiles(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let relative = args["relativePath"]?.stringValue ?? ""
        guard let targetURL = canonicalLocalURL(relativePath: relative) else {
            return .error("Access denied: path must remain inside PhotoForge's local Files root.")
        }
        let includeDirs = args["includeDirectories"]?.boolValue ?? true
        let limit = max(1, min(300, args["limit"]?.intValue ?? 100))
        let fm = FileManager.default
        let rootURL = canonicalRootURL()
        do {
            let contents = try fm.contentsOfDirectory(
                at: targetURL,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
            var entries: [OpenClawJSONValue] = []
            for url in contents.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
                let isDir = values?.isDirectory ?? false
                if isDir && !includeDirs { continue }
                let resolvedChild = url.resolvingSymlinksInPath().standardizedFileURL
                let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
                guard resolvedChild.path == rootURL.path || resolvedChild.path.hasPrefix(rootPrefix) else {
                    continue
                }
                let relPath = String(resolvedChild.path.dropFirst(rootPrefix.count))
                entries.append(.object([
                    "name": .string(url.lastPathComponent),
                    "relativePath": .string(relPath),
                    "isDirectory": .bool(isDir),
                    "sizeBytes": .int(Int64(values?.fileSize ?? 0)),
                    "modifiedAt": values?.contentModificationDate.map { .string(isoString($0)) } ?? .null
                ]))
                if entries.count >= limit { break }
            }
            return .json([
                "relativePath": .string(relative),
                "count": .int(Int64(entries.count)),
                "entries": .array(entries)
            ])
        } catch {
            return .error("Could not list directory: \(error.localizedDescription)")
        }
    }

    private func executeListWorkflowsAndLUTs() -> OpenClawMCPToolResult {
        let wfStore = workflowStoreProvider()
        let lutLib = lutLibraryProvider()
        let workflowsJSON: [OpenClawJSONValue] = wfStore.workflows.map { wf in
            .object([
                "id": .string(wf.id.uuidString),
                "name": .string(wf.name),
                "notes": .string(wf.notes),
                "nodeCount": .int(Int64(wf.nodes.count)),
                "steps": .array(wf.nodes.filter(\.isEnabled).map { .string($0.step.kind.rawValue) })
            ])
        }
        let lutsJSON: [OpenClawJSONValue] = lutLib.allPresets.prefix(60).map { preset in
            .object([
                "id": .string(preset.id),
                "name": .string(preset.name),
                "packName": .string(preset.packName),
                "isBuiltIn": .bool(preset.isBuiltIn),
                "isFavorite": .bool(preset.isFavorite)
            ])
        }
        let modelsJSON: [OpenClawJSONValue] = DenoiseModel.allCases.map { model in
            .object([
                "id": .string(model.rawValue),
                "title": .string(model.title)
            ])
        }
        return .json([
            "workflows": .array(workflowsJSON),
            "luts": .array(lutsJSON),
            "denoiseModels": .array(modelsJSON)
        ])
    }

    private func executeListJobsAndIngestStatus(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let jobs = jobManagerProvider().records
        let limit = max(1, min(100, args["jobLimit"]?.intValue ?? 25))
        let jobsJSON: [OpenClawJSONValue] = jobs.suffix(limit).reversed().map { rec in
            .object([
                "id": .string(rec.id.uuidString),
                "kind": .string(rec.kind.rawValue),
                "title": .string(rec.title),
                "subtitle": .string(rec.subtitle),
                "state": .string(rec.state.rawValue),
                "progress": .double(round2(rec.progress)),
                "completedItems": .int(Int64(rec.completedItems)),
                "totalItems": .int(Int64(rec.totalItems)),
                "errorMessage": rec.errorMessage.map(OpenClawJSONValue.string) ?? .null
            ])
        }
        let dq = denoiseQueueProvider()
        let ftp = ftpIngestProvider()
        return .json([
            "jobs": .array(jobsJSON),
            "denoiseQueue": .object([
                "isRunning": .bool(dq.isRunning),
                "selectedModel": .string(dq.selectedModel.rawValue),
                "total": .int(Int64(dq.jobs.count)),
                "queued": .int(Int64(dq.jobs.filter { $0.status == .queued }.count)),
                "running": .int(Int64(dq.jobs.filter { $0.status == .running }.count)),
                "finished": .int(Int64(dq.jobs.filter { $0.status == .finished }.count)),
                "failed": .int(Int64(dq.jobs.filter { $0.status == .failed }.count))
            ]),
            "ftpLiveIngest": .object([
                "isRunning": .bool(ftp.isRunning),
                "statusText": .string(ftp.statusText),
                "activeIPAddress": .string(ftp.activeIPAddress),
                "activePort": .int(Int64(ftp.activePort)),
                "receivedCount": .int(Int64(ftp.receivedCount)),
                "duplicateCount": .int(Int64(ftp.duplicateCount))
            ])
        ])
    }

    private func executeRunWorkflow(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let wfStore = workflowStoreProvider()
        let wf: WorkflowDefinition? = {
            if let idStr = args["workflowId"]?.stringValue, let id = UUID(uuidString: idStr) {
                return wfStore.workflows.first { $0.id == id }
            }
            if let name = args["workflowName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty {
                return wfStore.workflows.first { $0.name.lowercased().contains(name) }
            }
            return nil
        }()
        guard let wf else {
            return .error("Workflow not found. Provide a valid workflowId or workflowName.")
        }

        let lib = motorsportProvider()
        var urls: [URL] = []
        if let paths = args["relativePaths"]?.arrayValue?.compactMap(\.stringValue) {
            for rel in paths {
                guard let url = canonicalLocalURL(relativePath: rel) else {
                    return .error("Access denied: path escapes PhotoForge local Files root: \(rel)")
                }
                if FileManager.default.fileExists(atPath: url.path) {
                    urls.append(url)
                }
            }
        }
        if args["useActiveMotorsportSession"]?.boolValue == true {
            let minRating = args["minRating"]?.intValue ?? 0
            urls.append(contentsOf: lib.photos.filter { $0.metadata.rating >= minRating }.map(\.url))
        }
        guard !urls.isEmpty else {
            return .error("No valid input files resolved for workflow \(wf.name).")
        }

        let jobID = workflowEngineProvider().enqueue(
            workflow: wf,
            inputURLs: urls,
            eventID: lib.selectedEventID,
            sessionID: lib.selectedSessionID
        )
        return .json([
            "jobId": .string(jobID.uuidString),
            "workflowId": .string(wf.id.uuidString),
            "workflowName": .string(wf.name),
            "inputCount": .int(Int64(urls.count))
        ])
    }

    private func executeQueueDenoise(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        guard let paths = args["relativePaths"]?.arrayValue?.compactMap(\.stringValue), !paths.isEmpty else {
            return .error("relativePaths array is required.")
        }
        var urls: [URL] = []
        for rel in paths {
            guard let url = canonicalLocalURL(relativePath: rel) else {
                return .error("Access denied: path escapes PhotoForge local Files root: \(rel)")
            }
            if FileManager.default.fileExists(atPath: url.path) {
                urls.append(url)
            }
        }
        guard !urls.isEmpty else {
            return .error("No existing files matched relativePaths.")
        }
        let dq = denoiseQueueProvider()
        if let modelStr = args["model"]?.stringValue, let model = DenoiseModel(rawValue: modelStr) {
            dq.selectedModel = model
        }
        dq.add(urls: urls)
        let started = args["startImmediately"]?.boolValue ?? false
        if started {
            dq.start()
        }
        return .json([
            "queuedCount": .int(Int64(urls.count)),
            "model": .string(dq.selectedModel.rawValue),
            "started": .bool(started)
        ])
    }

    // MARK: - Backups, Transfers & Sync Handlers (NO Secrets / NO Pairing Keys)

    private func executeGetServersSyncAndTransfers(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let servers = serverStoreProvider().profiles.map { profile -> OpenClawJSONValue in
            // Intentionally omits credentials/passwords/Keychain values
            .object([
                "id": .string(profile.id.uuidString),
                "name": .string(profile.displayName),
                "kind": .string(profile.kind.rawValue),
                "host": .string(profile.host),
                "port": .int(Int64(profile.port)),
                "basePath": .string(profile.basePath),
                "useTLS": .bool(profile.useTLS)
            ])
        }
        let presets = backupPresetStoreProvider().presets.map { preset -> OpenClawJSONValue in
            .object([
                "id": .string(preset.id.uuidString),
                "name": .string(preset.name),
                "mode": .string(preset.mode.rawValue),
                "source": .string(preset.source.fallbackTitle),
                "destination": .string(preset.destination.fallbackTitle),
                "destinationPath": .string(preset.destinationPath),
                "verifyCopies": .bool(preset.verifyCopies)
            ])
        }
        let limit = max(1, min(100, args["transferLimit"]?.intValue ?? 20))
        let transfers = transferHistoryProvider().entries.prefix(limit).map { entry -> OpenClawJSONValue in
            .object([
                "id": .string(entry.id.uuidString),
                "kind": .string(entry.kind.rawValue),
                "sourceTitle": .string(entry.sourceTitle),
                "destinationTitle": .string(entry.destinationTitle),
                "filesTransferred": .int(Int64(entry.filesTransferred)),
                "filesFailed": .int(Int64(entry.filesFailed)),
                "bytesTransferred": .int(entry.bytesTransferred),
                "finishedAt": .string(isoString(entry.finishedAt))
            ])
        }
        let health = shootHealthProvider()
        let healthJSON: [OpenClawJSONValue] = health.snapshots.map { serverID, snap in
            .object([
                "serverId": .string(serverID.uuidString),
                "state": .string(snap.state.rawValue),
                "consecutiveFailures": .int(Int64(snap.consecutiveFailures)),
                "lastError": snap.lastError.map(OpenClawJSONValue.string) ?? .null,
                "lastSuccessfulCheck": snap.lastSuccessfulCheck.map { .string(isoString($0)) } ?? .null
            ])
        }
        let sync = catalogSyncProvider()
        let peersJSON: [OpenClawJSONValue] = sync.pairedPeers.map { peer in
            // Intentionally omits pairingKeyBase64
            .object([
                "id": .string(peer.id),
                "name": .string(peer.name),
                "pairedAt": .string(isoString(peer.pairedAt)),
                "lastSyncAt": peer.lastSyncAt.map { .string(isoString($0)) } ?? .null
            ])
        }
        return .json([
            "servers": .array(servers),
            "backupPresets": .array(presets),
            "recentTransfers": .array(transfers),
            "shootHealth": .array(healthJSON),
            "activeHealthAlert": health.activeAlert.map { alert in
                .object([
                    "title": .string(alert.title),
                    "message": .string(alert.message),
                    "kind": .string(alert.kind.rawValue)
                ])
            } ?? .null,
            "catalogSync": .object([
                "isSyncing": .bool(sync.isSyncing),
                "statusText": .string(sync.statusText),
                "lastSyncAt": sync.lastSyncAt.map { .string(isoString($0)) } ?? .null,
                "lastError": sync.lastError.map(OpenClawJSONValue.string) ?? .null,
                "pairedPeers": .array(peersJSON)
            ])
        ])
    }

    private func executeTriggerBackupOrSync(_ args: [String: OpenClawJSONValue]) -> OpenClawMCPToolResult {
        let action = (args["action"]?.stringValue ?? "").lowercased()
        switch action {
        case "catalog_sync":
            let jobID = catalogSyncProvider().syncWithNASHub()
            return .json([
                "action": .string("catalog_sync"),
                "jobId": .string(jobID.uuidString)
            ])

        case "run_backup_preset":
            let presets = backupPresetStoreProvider().presets
            let preset: BackupPreset? = {
                if let idStr = args["presetId"]?.stringValue, let id = UUID(uuidString: idStr) {
                    return presets.first { $0.id == id }
                }
                if let name = args["presetName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty {
                    return presets.first { $0.name.lowercased().contains(name) }
                }
                return nil
            }()
            guard let preset else {
                return .error("Backup preset not found.")
            }
            let jobID = jobManagerProvider().enqueue(
                kind: .transferBackup,
                title: "Backup · \(preset.name)",
                subtitle: "Queued by OpenClaw",
                requiresNetwork: true
            ) { context in
                do {
                    let result = try await BackupModel().executePresetSynchronously(preset, jobContext: context)
                    if result.cancelled {
                        return context.taskHandle.isExpired ? .interrupted : .cancelled
                    }
                    if !result.failures.isEmpty {
                        return .needsAttention("\(result.copied) copied · \(result.failures.count) failed")
                    }
                    return .finished(subtitle: "\(result.copied) copied · \(result.verifiedFiles) verified")
                } catch is CancellationError {
                    return context.taskHandle.isExpired ? .interrupted : .cancelled
                } catch {
                    return .failed(error.localizedDescription)
                }
            }
            return .json([
                "action": .string("run_backup_preset"),
                "presetId": .string(preset.id.uuidString),
                "presetName": .string(preset.name),
                "jobId": .string(jobID.uuidString)
            ])

        default:
            return .error("action must be 'catalog_sync' or 'run_backup_preset'.")
        }
    }

    // MARK: - Path & Lookup Helpers

    private func canonicalRootURL() -> URL {
        localRootProvider().resolvingSymlinksInPath().standardizedFileURL
    }

    func canonicalLocalURL(relativePath: String) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = canonicalRootURL()
        if trimmed.isEmpty || trimmed == "/" || trimmed == "." {
            return root
        }
        if trimmed.hasPrefix("/") {
            return nil
        }
        let segments = trimmed.split(separator: "/").map(String.init)
        if segments.contains("..") {
            return nil
        }
        let candidate = root.appendingPathComponent(trimmed).resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard candidate.path == root.path || candidate.path.hasPrefix(rootPrefix) else {
            return nil
        }
        return candidate
    }

    private func findMotorsportPhoto(_ rawID: String, in library: MotorsportLibrary) -> MotorsportPhoto? {
        if let exact = library.photos.first(where: { $0.id == rawID || $0.url.path == rawID }) {
            return exact
        }
        let targetName = URL(fileURLWithPath: rawID).lastPathComponent.lowercased()
        return library.photos.first(where: { $0.url.lastPathComponent.lowercased() == targetName })
    }

    private func resolvePhotoURL(from args: [String: OpenClawJSONValue]) -> (url: URL, photo: MotorsportPhoto?)? {
        let lib = motorsportProvider()
        if let photoID = args["photoId"]?.stringValue, !photoID.isEmpty,
           let photo = findMotorsportPhoto(photoID, in: lib) {
            return (photo.url, photo)
        }
        if let rel = args["relativePath"]?.stringValue, !rel.isEmpty,
           let url = canonicalLocalURL(relativePath: rel),
           FileManager.default.fileExists(atPath: url.path) {
            return (url, nil)
        }
        return nil
    }

    nonisolated private static func strProp(_ description: String) -> OpenClawJSONValue {
        .object(["type": .string("string"), "description": .string(description)])
    }

    nonisolated private static func intProp(_ description: String) -> OpenClawJSONValue {
        .object(["type": .string("integer"), "description": .string(description)])
    }

    nonisolated private static func numProp(_ description: String) -> OpenClawJSONValue {
        .object(["type": .string("number"), "description": .string(description)])
    }

    nonisolated private static func boolProp(_ description: String) -> OpenClawJSONValue {
        .object(["type": .string("boolean"), "description": .string(description)])
    }

    private func round2(_ value: Double) -> Double {
        (value * 100.0).rounded() / 100.0
    }

    private func isoString(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private func parseISODate(_ raw: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        if let d = f2.date(from: raw) { return d }
        let f3 = DateFormatter()
        f3.dateFormat = "yyyy-MM-dd"
        f3.locale = Locale(identifier: "en_US_POSIX")
        return f3.date(from: raw)
    }
}
