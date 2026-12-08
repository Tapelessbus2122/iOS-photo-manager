import Foundation

struct PhotoForgeAppSnapshot: Codable {
    static let formatIdentifier = "com.tapelessbus.photoforge.app-snapshot"
    static let currentSchemaVersion = 1

    var format: String = Self.formatIdentifier
    var schemaVersion: Int = Self.currentSchemaVersion
    var exportedAt: Date = Date()
    var appVersion: String = "1.15.0"
    var gearPlanner: GearPlannerSnapshot? = nil
    var motorsportProfile: MotorsportProfile? = nil
    var motorsportMetadataPresets: [MotorsportMetadataPreset] = []
    var backupPresets: [BackupPreset] = []
    var transferHistory: [TransferHistoryEntry] = []
    var serverProfiles: [ServerProfile] = []
    var appearance: AppearancePreferencesSnapshot? = nil
    var groupRawCompanionPairs: Bool? = nil
    var autoAdvanceAfterCull: Bool? = nil
    var cubeLUTLibrary: CubeLUTLibrarySnapshot? = nil
    var workflows: [WorkflowDefinition]? = nil
    var jobConcurrencyMode: JobConcurrencyMode? = nil
    var jobGuardRails: JobGuardRailSettings? = nil
    var nasHubSyncConfig: NASHubSyncConfig? = nil

    enum CodingKeys: String, CodingKey {
        case format, schemaVersion, exportedAt, appVersion
        case gearPlanner, motorsportProfile, motorsportMetadataPresets
        case backupPresets, transferHistory, serverProfiles
        case appearance, groupRawCompanionPairs, autoAdvanceAfterCull
        case cubeLUTLibrary
        case workflows, jobConcurrencyMode, jobGuardRails, nasHubSyncConfig
    }

    init(
        format: String = Self.formatIdentifier,
        schemaVersion: Int = Self.currentSchemaVersion,
        exportedAt: Date = Date(),
        appVersion: String = "1.15.0",
        gearPlanner: GearPlannerSnapshot? = nil,
        motorsportProfile: MotorsportProfile? = nil,
        motorsportMetadataPresets: [MotorsportMetadataPreset] = [],
        backupPresets: [BackupPreset] = [],
        transferHistory: [TransferHistoryEntry] = [],
        serverProfiles: [ServerProfile] = [],
        appearance: AppearancePreferencesSnapshot? = nil,
        groupRawCompanionPairs: Bool? = nil,
        autoAdvanceAfterCull: Bool? = nil,
        cubeLUTLibrary: CubeLUTLibrarySnapshot? = nil,
        workflows: [WorkflowDefinition]? = nil,
        jobConcurrencyMode: JobConcurrencyMode? = nil,
        jobGuardRails: JobGuardRailSettings? = nil,
        nasHubSyncConfig: NASHubSyncConfig? = nil
    ) {
        self.format = format
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.gearPlanner = gearPlanner
        self.motorsportProfile = motorsportProfile
        self.motorsportMetadataPresets = motorsportMetadataPresets
        self.backupPresets = backupPresets
        self.transferHistory = transferHistory
        self.serverProfiles = serverProfiles
        self.appearance = appearance
        self.groupRawCompanionPairs = groupRawCompanionPairs
        self.autoAdvanceAfterCull = autoAdvanceAfterCull
        self.cubeLUTLibrary = cubeLUTLibrary
        self.workflows = workflows
        self.jobConcurrencyMode = jobConcurrencyMode
        self.jobGuardRails = jobGuardRails
        self.nasHubSyncConfig = nasHubSyncConfig
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decodeIfPresent(String.self, forKey: .format) ?? Self.formatIdentifier
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? "1.12.0"
        gearPlanner = try container.decodeIfPresent(GearPlannerSnapshot.self, forKey: .gearPlanner)
        motorsportProfile = try container.decodeIfPresent(MotorsportProfile.self, forKey: .motorsportProfile)
        motorsportMetadataPresets = try container.decodeIfPresent([MotorsportMetadataPreset].self, forKey: .motorsportMetadataPresets) ?? []
        backupPresets = try container.decodeIfPresent([BackupPreset].self, forKey: .backupPresets) ?? []
        transferHistory = try container.decodeIfPresent([TransferHistoryEntry].self, forKey: .transferHistory) ?? []
        serverProfiles = try container.decodeIfPresent([ServerProfile].self, forKey: .serverProfiles) ?? []
        appearance = try container.decodeIfPresent(AppearancePreferencesSnapshot.self, forKey: .appearance)
        groupRawCompanionPairs = try container.decodeIfPresent(Bool.self, forKey: .groupRawCompanionPairs)
        autoAdvanceAfterCull = try container.decodeIfPresent(Bool.self, forKey: .autoAdvanceAfterCull)
        cubeLUTLibrary = try container.decodeIfPresent(CubeLUTLibrarySnapshot.self, forKey: .cubeLUTLibrary)
        workflows = try container.decodeIfPresent([WorkflowDefinition].self, forKey: .workflows)
        jobConcurrencyMode = try container.decodeIfPresent(JobConcurrencyMode.self, forKey: .jobConcurrencyMode)
        jobGuardRails = try container.decodeIfPresent(JobGuardRailSettings.self, forKey: .jobGuardRails)
        nasHubSyncConfig = try container.decodeIfPresent(NASHubSyncConfig.self, forKey: .nasHubSyncConfig)
    }

    func validate() throws {
        guard format == Self.formatIdentifier else {
            throw RemoteError.protocolError("This file is not a PhotoForge App Backup Snapshot.")
        }
        guard (1...Self.currentSchemaVersion).contains(schemaVersion) else {
            throw RemoteError.protocolError("This PhotoForge App Backup Snapshot version (\(schemaVersion)) is newer than this app supports.")
        }
        if let motorsportProfile {
            try motorsportProfile.validate()
        }
    }
}

struct AppBackupSnapshotImportSummary: Equatable, Sendable {
    var gearSummary: GearImportSummary = GearImportSummary(
        addedInventory: 0,
        addedTemplates: 0,
        addedLists: 0,
        addedCatalogEntries: 0
    )
    var motorsportSummary: MotorsportProfileImportSummary? = nil
    var metadataPresetsMerged: Int = 0
    var backupPresetsMerged: Int = 0
    var transferHistoryMerged: Int = 0
    var serverProfilesMerged: Int = 0
    var appliedAppearance: Bool = false
    var appliedPairingPreference: Bool = false
    var appliedCullingPreference: Bool = false
    var lutPresetsMerged: Int = 0
    var lutFilesRestored: Int = 0
    var appliedLUTPreferences: Bool = false
    var workflowsMerged: Int = 0
    var appliedJobSettings: Bool = false
    var appliedNASHubSyncConfig: Bool = false

    var message: String {
        var parts: [String] = []
        let gearTotal = gearSummary.addedInventory + gearSummary.addedTemplates + gearSummary.addedLists + gearSummary.addedCatalogEntries
        if gearTotal > 0 {
            parts.append("Gear Planner (+\(gearSummary.addedInventory) items, +\(gearSummary.addedLists) kits, +\(gearSummary.addedCatalogEntries) catalog)")
        }
        if let ms = motorsportSummary {
            parts.append("Motorsport (+\(ms.addedEvents) new events, \(ms.mergedEvents) merged)")
        }
        if metadataPresetsMerged > 0 {
            parts.append("\(metadataPresetsMerged) tag preset\(metadataPresetsMerged == 1 ? "" : "s")")
        }
        if backupPresetsMerged > 0 {
            parts.append("\(backupPresetsMerged) backup preset\(backupPresetsMerged == 1 ? "" : "s")")
        }
        if transferHistoryMerged > 0 {
            parts.append("\(transferHistoryMerged) transfer record\(transferHistoryMerged == 1 ? "" : "s")")
        }
        if serverProfilesMerged > 0 {
            parts.append("\(serverProfilesMerged) server profile\(serverProfilesMerged == 1 ? "" : "s")")
        }
        if appliedAppearance {
            parts.append("theme/appearance")
        }
        if appliedPairingPreference {
            parts.append("RAW+companion preference")
        }
        if appliedCullingPreference {
            parts.append("culling preferences")
        }
        if lutPresetsMerged > 0 || lutFilesRestored > 0 {
            parts.append(".cube LUT Library (+\(lutPresetsMerged) presets, \(lutFilesRestored) file\(lutFilesRestored == 1 ? "" : "s"))")
        } else if appliedLUTPreferences {
            parts.append(".cube LUT preferences")
        }
        if workflowsMerged > 0 {
            parts.append("\(workflowsMerged) workflow\(workflowsMerged == 1 ? "" : "s")")
        }
        if appliedJobSettings {
            parts.append("background job settings")
        }
        if appliedNASHubSyncConfig {
            parts.append("NAS Hub sync config")
        }
        let body = parts.isEmpty
            ? "Everything in this snapshot was already present."
            : "Imported: " + parts.joined(separator: ", ") + "."
        return "\(body)\n\nNote: Server passwords, SSH private keys, and P2P pairing keys stay in local Keychain/storage only and are never stored in snapshots—re-enter credentials on a new device."
    }
}

@MainActor
enum AppBackupSnapshotManager {
    static func exportSnapshot(
        gearPlanner: GearPlannerStore,
        motorsport: MotorsportLibrary,
        backupPresets: BackupPresetStore,
        transferHistory: TransferHistoryStore,
        servers: ServerStore,
        appearance: AppearanceSettings,
        pairingPreferences: PhotoPairingPreferences,
        cullingPreferences: PhotoCullingPreferences? = nil,
        cubeLUTLibrary: CubeLUTLibrary? = nil,
        denoiseQueue: DenoiseQueue? = nil,
        includeEmbeddedCubeFiles: Bool? = nil,
        workflowStore: WorkflowStore? = nil,
        jobManager: JobManager? = nil,
        catalogSync: CatalogSyncEngine? = nil
    ) throws -> PhotoForgeAppSnapshot {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.15.0"
        let activeCullingPrefs = cullingPreferences ?? .shared
        let activeLUTLibrary = cubeLUTLibrary ?? .shared
        let activeDenoiseQueue = denoiseQueue ?? .shared
        let activeWorkflowStore = workflowStore ?? .shared
        let activeJobManager = jobManager ?? .shared
        let activeCatalogSync = catalogSync ?? .shared
        let lutSnapshot = activeLUTLibrary.makeSnapshot(
            includeEmbeddedFiles: includeEmbeddedCubeFiles,
            denoisePostLUTSettings: activeDenoiseQueue.postLUTSettings
        )
        return PhotoForgeAppSnapshot(
            exportedAt: Date(),
            appVersion: appVersion,
            gearPlanner: gearPlanner.currentSnapshot(),
            motorsportProfile: try motorsport.makeProfileSnapshot(),
            motorsportMetadataPresets: motorsport.metadataPresets,
            backupPresets: backupPresets.presets,
            transferHistory: transferHistory.entries,
            serverProfiles: servers.profiles,
            appearance: appearance.makeSnapshot(),
            groupRawCompanionPairs: pairingPreferences.groupRawCompanionPairs,
            autoAdvanceAfterCull: activeCullingPrefs.autoAdvanceAfterCull,
            cubeLUTLibrary: lutSnapshot,
            workflows: activeWorkflowStore.workflows,
            jobConcurrencyMode: activeJobManager.concurrencyMode,
            jobGuardRails: activeJobManager.guardRails,
            nasHubSyncConfig: activeCatalogSync.nasConfig
        )
    }

    static func encodeSnapshot(_ snapshot: PhotoForgeAppSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    static func exportSnapshotFile(
        gearPlanner: GearPlannerStore? = nil,
        motorsport: MotorsportLibrary? = nil,
        backupPresets: BackupPresetStore? = nil,
        transferHistory: TransferHistoryStore? = nil,
        servers: ServerStore? = nil,
        appearance: AppearanceSettings? = nil,
        pairingPreferences: PhotoPairingPreferences? = nil,
        cullingPreferences: PhotoCullingPreferences? = nil,
        cubeLUTLibrary: CubeLUTLibrary? = nil,
        denoiseQueue: DenoiseQueue? = nil,
        includeEmbeddedCubeFiles: Bool? = nil,
        workflowStore: WorkflowStore? = nil,
        jobManager: JobManager? = nil,
        catalogSync: CatalogSyncEngine? = nil
    ) throws -> URL {
        let snapshot = try exportSnapshot(
            gearPlanner: gearPlanner ?? .shared,
            motorsport: motorsport ?? .shared,
            backupPresets: backupPresets ?? .shared,
            transferHistory: transferHistory ?? .shared,
            servers: servers ?? .shared,
            appearance: appearance ?? .shared,
            pairingPreferences: pairingPreferences ?? .shared,
            cullingPreferences: cullingPreferences ?? .shared,
            cubeLUTLibrary: cubeLUTLibrary ?? .shared,
            denoiseQueue: denoiseQueue ?? .shared,
            includeEmbeddedCubeFiles: includeEmbeddedCubeFiles,
            workflowStore: workflowStore ?? .shared,
            jobManager: jobManager ?? .shared,
            catalogSync: catalogSync ?? .shared
        )
        let data = try encodeSnapshot(snapshot)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-App-Snapshot-\(UUID().uuidString.prefix(6)).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func loadSnapshot(from url: URL) throws -> PhotoForgeAppSnapshot {
        let data = try Data(contentsOf: url)
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        let snapshot: PhotoForgeAppSnapshot
        if let decoded = try? isoDecoder.decode(PhotoForgeAppSnapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = try JSONDecoder().decode(PhotoForgeAppSnapshot.self, from: data)
        }
        try snapshot.validate()
        return snapshot
    }

    @discardableResult
    static func importSnapshot(
        _ snapshot: PhotoForgeAppSnapshot,
        gearPlanner: GearPlannerStore,
        motorsport: MotorsportLibrary,
        backupPresets: BackupPresetStore,
        transferHistory: TransferHistoryStore,
        servers: ServerStore,
        appearance: AppearanceSettings,
        pairingPreferences: PhotoPairingPreferences,
        cullingPreferences: PhotoCullingPreferences? = nil,
        cubeLUTLibrary: CubeLUTLibrary? = nil,
        denoiseQueue: DenoiseQueue? = nil,
        workflowStore: WorkflowStore? = nil,
        jobManager: JobManager? = nil,
        catalogSync: CatalogSyncEngine? = nil
    ) throws -> AppBackupSnapshotImportSummary {
        try snapshot.validate()

        var summary = AppBackupSnapshotImportSummary()

        if let gearSnapshot = snapshot.gearPlanner {
            summary.gearSummary = gearPlanner.importSnapshot(gearSnapshot)
        }
        if let profile = snapshot.motorsportProfile, !profile.events.isEmpty {
            summary.motorsportSummary = try motorsport.importProfile(profile)
        }
        if !snapshot.motorsportMetadataPresets.isEmpty {
            summary.metadataPresetsMerged = try motorsport.mergeImportedMetadataPresets(snapshot.motorsportMetadataPresets)
        }
        if !snapshot.backupPresets.isEmpty {
            summary.backupPresetsMerged = backupPresets.mergeImported(snapshot.backupPresets)
        }
        if !snapshot.transferHistory.isEmpty {
            summary.transferHistoryMerged = transferHistory.mergeImported(snapshot.transferHistory)
        }
        if !snapshot.serverProfiles.isEmpty {
            summary.serverProfilesMerged = servers.mergeImportedProfiles(snapshot.serverProfiles)
        }
        if let appearanceSnapshot = snapshot.appearance {
            appearance.applySnapshot(appearanceSnapshot)
            summary.appliedAppearance = true
        }
        if let groupPairs = snapshot.groupRawCompanionPairs {
            pairingPreferences.groupRawCompanionPairs = groupPairs
            summary.appliedPairingPreference = true
        }
        if let autoAdvance = snapshot.autoAdvanceAfterCull {
            (cullingPreferences ?? .shared).autoAdvanceAfterCull = autoAdvance
            summary.appliedCullingPreference = true
        }
        if let lutSnapshot = snapshot.cubeLUTLibrary {
            let targetLUTLibrary = cubeLUTLibrary ?? .shared
            let lutImport = try targetLUTLibrary.importSnapshot(lutSnapshot)
            summary.lutPresetsMerged = lutImport.addedPresets
            summary.lutFilesRestored = lutImport.restoredFiles
            if let postLUT = lutSnapshot.denoisePostLUTSettings {
                (denoiseQueue ?? .shared).postLUTSettings = postLUT
                summary.appliedLUTPreferences = true
            } else if lutImport.updatedFavorites > 0 || lutSnapshot.defaultExportOptions != nil || lutSnapshot.embedFilesInAppSnapshot != nil {
                summary.appliedLUTPreferences = true
            }
        }
        if let importedWorkflows = snapshot.workflows, !importedWorkflows.isEmpty {
            summary.workflowsMerged = (workflowStore ?? .shared).mergeImported(importedWorkflows)
        }
        let targetJobManager = jobManager ?? .shared
        if let concurrencyMode = snapshot.jobConcurrencyMode {
            targetJobManager.concurrencyMode = concurrencyMode
            summary.appliedJobSettings = true
        }
        if let guardRails = snapshot.jobGuardRails {
            targetJobManager.guardRails = guardRails
            summary.appliedJobSettings = true
        }
        if let importedNASConfig = snapshot.nasHubSyncConfig {
            (catalogSync ?? .shared).nasConfig = importedNASConfig
            summary.appliedNASHubSyncConfig = true
        }

        return summary
    }
}
