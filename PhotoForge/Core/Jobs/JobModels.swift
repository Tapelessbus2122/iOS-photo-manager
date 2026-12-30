import Foundation

enum BackgroundJobKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case denoise
    case transferBackup
    case motorsportBackup
    case cardIngest
    case ftpLiveIngest
    case cubeBatch
    case filesOperation
    case workflowRun
    case catalogSync
    case androidBridge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .denoise: return "RAW Denoise"
        case .transferBackup: return "Transfer Backup / Move"
        case .motorsportBackup: return "Motorsport Dual Backup"
        case .cardIngest: return "Card / Drive Ingest"
        case .ftpLiveIngest: return "Camera FTP Live Ingest"
        case .cubeBatch: return "Batch .cube LUT"
        case .filesOperation: return "Files Copy / Move"
        case .workflowRun: return "Workflow Run"
        case .catalogSync: return "Catalog Sync"
        case .androidBridge: return "Android Photo Bridge"
        }
    }

    var symbol: String {
        switch self {
        case .denoise: return "wand.and.stars"
        case .transferBackup: return "arrow.left.arrow.right"
        case .motorsportBackup: return "externaldrive.badge.checkmark"
        case .cardIngest: return "sdcard"
        case .ftpLiveIngest: return "antenna.radiowaves.left.and.right"
        case .cubeBatch: return "camera.filters"
        case .filesOperation: return "doc.on.doc"
        case .workflowRun: return "flowchart"
        case .catalogSync: return "arrow.triangle.2.circlepath"
        case .androidBridge: return "arrow.down.circle"
        }
    }

    var isCPUHeavy: Bool {
        switch self {
        case .denoise, .cubeBatch, .workflowRun:
            return true
        case .transferBackup, .motorsportBackup, .cardIngest, .ftpLiveIngest, .filesOperation, .catalogSync, .androidBridge:
            return false
        }
    }

    var usesNetwork: Bool {
        switch self {
        case .transferBackup, .motorsportBackup, .filesOperation, .catalogSync, .ftpLiveIngest, .androidBridge:
            return true
        case .denoise, .cardIngest, .cubeBatch, .workflowRun:
            return false
        }
    }
}

enum BackgroundJobState: String, Codable, Equatable, Sendable {
    case queued
    case running
    case paused
    case finished
    case failed
    case cancelled
    case interrupted
    case needsAttention

    var label: String {
        switch self {
        case .queued: return "Queued"
        case .running: return "Running"
        case .paused: return "Paused"
        case .finished: return "Finished"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .interrupted: return "Interrupted"
        case .needsAttention: return "Needs Attention"
        }
    }

    var isActive: Bool {
        self == .running || self == .paused
    }

    var isTerminal: Bool {
        switch self {
        case .finished, .failed, .cancelled, .needsAttention:
            return true
        case .queued, .running, .paused, .interrupted:
            return false
        }
    }
}

enum JobConcurrencyMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case parallel
    case serial
    case serialWorkflow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .parallel: return "Parallel by Type"
        case .serial: return "Global Serial"
        case .serialWorkflow: return "Serial + Workflow"
        }
    }

    var summary: String {
        switch self {
        case .parallel:
            return "Runs different job types side by side (e.g. NAS backup alongside RAW denoise); jobs of the same type queue in order."
        case .serial:
            return "Runs one background job at a time across the whole app."
        case .serialWorkflow:
            return "Runs one job at a time, including saved multi-step Workflows that automate follow-on actions."
        }
    }
}

struct JobGuardRailSettings: Codable, Equatable, Sendable {
    var pauseCPUOnSeriousThermal: Bool = true
    var pauseCPUOnLowBattery: Bool = true
    var lowBatteryThresholdPercent: Int = 20
    var pauseCPUOnLowPowerMode: Bool = true
    var allowNetworkTransfersOnCellular: Bool = false
    var notificationsEnabled: Bool = true
    var hapticAndSoundInForeground: Bool = true
    var liveActivityEnabled: Bool = true

    enum CodingKeys: String, CodingKey {
        case pauseCPUOnSeriousThermal
        case pauseCPUOnLowBattery
        case lowBatteryThresholdPercent
        case pauseCPUOnLowPowerMode
        case allowNetworkTransfersOnCellular
        case notificationsEnabled
        case hapticAndSoundInForeground
        case liveActivityEnabled
    }

    init(
        pauseCPUOnSeriousThermal: Bool = true,
        pauseCPUOnLowBattery: Bool = true,
        lowBatteryThresholdPercent: Int = 20,
        pauseCPUOnLowPowerMode: Bool = true,
        allowNetworkTransfersOnCellular: Bool = false,
        notificationsEnabled: Bool = true,
        hapticAndSoundInForeground: Bool = true,
        liveActivityEnabled: Bool = true
    ) {
        self.pauseCPUOnSeriousThermal = pauseCPUOnSeriousThermal
        self.pauseCPUOnLowBattery = pauseCPUOnLowBattery
        self.lowBatteryThresholdPercent = min(max(lowBatteryThresholdPercent, 5), 50)
        self.pauseCPUOnLowPowerMode = pauseCPUOnLowPowerMode
        self.allowNetworkTransfersOnCellular = allowNetworkTransfersOnCellular
        self.notificationsEnabled = notificationsEnabled
        self.hapticAndSoundInForeground = hapticAndSoundInForeground
        self.liveActivityEnabled = liveActivityEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pauseCPUOnSeriousThermal = try c.decodeIfPresent(Bool.self, forKey: .pauseCPUOnSeriousThermal) ?? true
        pauseCPUOnLowBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseCPUOnLowBattery) ?? true
        lowBatteryThresholdPercent = min(max(try c.decodeIfPresent(Int.self, forKey: .lowBatteryThresholdPercent) ?? 20, 5), 50)
        pauseCPUOnLowPowerMode = try c.decodeIfPresent(Bool.self, forKey: .pauseCPUOnLowPowerMode) ?? true
        allowNetworkTransfersOnCellular = try c.decodeIfPresent(Bool.self, forKey: .allowNetworkTransfersOnCellular) ?? false
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        hapticAndSoundInForeground = try c.decodeIfPresent(Bool.self, forKey: .hapticAndSoundInForeground) ?? true
        liveActivityEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveActivityEnabled) ?? true
    }
}

enum JobPauseReason: String, Codable, Equatable, Sendable {
    case thermalSerious
    case lowBattery
    case lowPowerMode
    case cellularDisallowed

    var title: String {
        switch self {
        case .thermalSerious: return "Waiting to cool down"
        case .lowBattery: return "Paused: low battery"
        case .lowPowerMode: return "Paused: Low Power Mode"
        case .cellularDisallowed: return "Paused: waiting for Wi-Fi"
        }
    }

    var detail: String {
        switch self {
        case .thermalSerious:
            return "Device temperature reached Serious. CPU-heavy processing will resume automatically when cool."
        case .lowBattery:
            return "Battery dropped below the configured background threshold. Plug in power to resume."
        case .lowPowerMode:
            return "Low Power Mode is enabled while PhotoForge is in the background."
        case .cellularDisallowed:
            return "Network transfer is waiting for Wi-Fi (cellular transfers are disabled in Settings)."
        }
    }
}

struct MotorsportBackupTargetRef: Codable, Equatable, Hashable, Sendable {
    var location: StorageLocationRef
    var path: String

    init(location: StorageLocationRef, path: String) {
        self.location = location
        self.path = path
    }

    init(_ target: MotorsportBackupTarget) {
        self.location = StorageLocationRef(target.location)
        self.path = target.path
    }

    @MainActor
    func resolve(drives: [ExternalDrive], servers: [ServerProfile]) -> MotorsportBackupTarget? {
        guard let resolvedLocation = location.resolve(drives: drives, servers: servers) else {
            return nil
        }
        return MotorsportBackupTarget(location: resolvedLocation, path: path)
    }
}

enum BackgroundJobPayload: Codable, Equatable, Sendable {
    case none
    case denoise(model: DenoiseModel, destinationPath: String)
    case transferBackup(presetID: UUID?, modeRaw: String, summary: String)
    case motorsportBackup(eventID: UUID, sessionID: UUID, targets: [MotorsportBackupTargetRef])
    case cardIngest(eventID: UUID, sessionID: UUID, driveID: UUID, folderPath: String, skipDuplicates: Bool, filePaths: [String])
    case ftpLiveIngest(eventID: UUID, sessionID: UUID, durationMinutes: Int)
    case cubeBatch(lutID: String?, intensity: Double, itemPaths: [String])
    case filesOperation(itemNames: [String], move: Bool, destinationTitle: String)
    case workflowRun(workflowID: UUID, workflowName: String, inputPaths: [String], eventID: UUID?, sessionID: UUID?)
    case catalogSync(modeDescription: String, peerDeviceID: String?)
    case androidBridge(AndroidBridgePayload)
}

struct BackgroundJobRecord: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var kind: BackgroundJobKind
    var title: String
    var subtitle: String
    var state: BackgroundJobState
    var progress: Double
    var completedItems: Int
    var totalItems: Int
    var pauseReason: JobPauseReason?
    var errorMessage: String?
    var needsAttentionMessage: String?
    var payload: BackgroundJobPayload
    var checkpointData: Data?
    var createdAt: Date
    var startedAt: Date?
    var finishedAt: Date?
    var isBackgroundComputeFallbackActive: Bool
    var requiresNetwork: Bool?

    init(
        id: UUID = UUID(),
        kind: BackgroundJobKind,
        title: String,
        subtitle: String = "",
        state: BackgroundJobState = .queued,
        progress: Double = 0,
        completedItems: Int = 0,
        totalItems: Int = 0,
        pauseReason: JobPauseReason? = nil,
        errorMessage: String? = nil,
        needsAttentionMessage: String? = nil,
        payload: BackgroundJobPayload = .none,
        checkpointData: Data? = nil,
        createdAt: Date = Date(),
        startedAt: Date? = nil,
        finishedAt: Date? = nil,
        isBackgroundComputeFallbackActive: Bool = false,
        requiresNetwork: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.state = state
        self.progress = min(max(progress, 0), 1)
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.pauseReason = pauseReason
        self.errorMessage = errorMessage
        self.needsAttentionMessage = needsAttentionMessage
        self.payload = payload
        self.checkpointData = checkpointData
        self.createdAt = createdAt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.isBackgroundComputeFallbackActive = isBackgroundComputeFallbackActive
        self.requiresNetwork = requiresNetwork
    }
}

final class BackgroundJobStore {
    let storageURL: URL
    private let maxRecentCount = 150

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("background-jobs.json")
        }
    }

    private let saveQueue = DispatchQueue(label: "com.tapelessbus.photoforge.job-store", qos: .utility)
    private let saveLock = NSLock()
    private var pendingSave: [BackgroundJobRecord]?
    private var isSaveScheduled = false
    private static let isoDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
    private static let fallbackDecoder = JSONDecoder()
    private static let isoEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    func load() -> [BackgroundJobRecord] {
        guard let data = try? Data(contentsOf: storageURL) else { return [] }
        if let decoded = try? Self.isoDecoder.decode([BackgroundJobRecord].self, from: data) {
            return decoded
        }
        return (try? Self.fallbackDecoder.decode([BackgroundJobRecord].self, from: data)) ?? []
    }

    func save(_ records: [BackgroundJobRecord]) {
        let trimmed = trimRecent(records)
        writeSynchronously(trimmed)
    }

    func saveAsync(_ records: [BackgroundJobRecord]) {
        let trimmed = trimRecent(records)
        let shouldSchedule: Bool
        saveLock.lock()
        pendingSave = trimmed
        if !isSaveScheduled {
            isSaveScheduled = true
            shouldSchedule = true
        } else {
            shouldSchedule = false
        }
        saveLock.unlock()
        guard shouldSchedule else { return }
        saveQueue.async { [weak self] in
            guard let self else { return }
            while true {
                self.saveLock.lock()
                let next = self.pendingSave
                self.pendingSave = nil
                guard let batch = next else {
                    self.isSaveScheduled = false
                    self.saveLock.unlock()
                    return
                }
                self.saveLock.unlock()
                self.writeSynchronously(batch)
            }
        }
    }

    private func writeSynchronously(_ trimmed: [BackgroundJobRecord]) {
        do {
            let dir = storageURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let data = try Self.isoEncoder.encode(trimmed)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            AppDiagnostics.recordError("jobs.store_save_failed", error: error)
        }
    }

    /// Any `.running`, `.paused`, or `.queued` job left over when the OS terminated
    /// the process is reclassified as `.interrupted` so the user can resume all
    /// safely via one tap (which satisfies iOS 26 user-initiated BGContinuedProcessingTask rules).
    @discardableResult
    func reconcileInterruptedOnLaunch() -> [BackgroundJobRecord] {
        var loaded = load()
        var changed = false
        for index in loaded.indices {
            if loaded[index].state == .running || loaded[index].state == .paused || loaded[index].state == .queued {
                loaded[index].state = .interrupted
                loaded[index].pauseReason = nil
                loaded[index].isBackgroundComputeFallbackActive = false
                if loaded[index].subtitle.isEmpty {
                    loaded[index].subtitle = "Interrupted when app closed"
                }
                changed = true
            }
        }
        if changed {
            save(loaded)
        }
        return loaded
    }

    private func trimRecent(_ records: [BackgroundJobRecord]) -> [BackgroundJobRecord] {
        let activeOrRecoverable = records.filter { !$0.state.isTerminal || $0.state == .needsAttention }
        let terminal = records.filter { $0.state.isTerminal && $0.state != .needsAttention }
            .sorted { ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt) }
        return activeOrRecoverable + Array(terminal.prefix(maxRecentCount))
    }
}
