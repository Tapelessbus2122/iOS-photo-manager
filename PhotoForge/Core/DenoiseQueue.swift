import CoreImage
import CoreML
import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

enum JobStatus: String, Codable {
    case queued
    case running
    case finished
    case failed
    case cancelled

    var label: String {
        switch self {
        case .queued: return "Queued"
        case .running: return "Denoising"
        case .finished: return "Done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}

struct DenoiseExportDestination: Equatable {
    var location: StorageLocation
    var path: String

    static var defaultLocal: DenoiseExportDestination {
        DenoiseExportDestination(location: .local, path: LocalStore.exports.path)
    }

    var isDefaultLocal: Bool {
        location == .local && path == LocalStore.exports.path
    }

    var displayTitle: String {
        if isDefaultLocal { return "Files → Exports" }
        switch location {
        case .local:
            return path == "/" ? location.title : "\(location.title) · \(URL(fileURLWithPath: path).lastPathComponent)"
        case .external, .server:
            return "\(location.title) · \(path == "/" ? "Root" : path)"
        }
    }
}

struct DenoiseJob: Identifiable {
    let id: UUID
    let url: URL
    var model: DenoiseModel
    var settings: DenoiseSettings
    var usesCustomTuning: Bool
    var status: JobStatus
    var progress: Double
    var outputURL: URL?
    var xmpData: Data?
    var exportedDestinationSummary: String?
    var gradedOutputURL: URL?
    var gradedDestinationSummary: String?
    var outputIsTemporary: Bool
    var message: String
    var startedAt: Date?
    var finishedAt: Date?

    init(id: UUID = UUID(),
         url: URL,
         model: DenoiseModel,
         settings: DenoiseSettings = DenoiseSettings(),
         usesCustomTuning: Bool = false,
         status: JobStatus = .queued,
         progress: Double = 0,
         outputURL: URL? = nil,
         xmpData: Data? = nil,
         exportedDestinationSummary: String? = nil,
         gradedOutputURL: URL? = nil,
         gradedDestinationSummary: String? = nil,
         outputIsTemporary: Bool = false,
         message: String = "",
         startedAt: Date? = nil,
         finishedAt: Date? = nil) {
        self.id = id
        self.url = url
        self.model = model
        self.settings = settings
        self.usesCustomTuning = usesCustomTuning
        self.status = status
        self.progress = progress
        self.outputURL = outputURL
        self.xmpData = xmpData
        self.exportedDestinationSummary = exportedDestinationSummary
        self.gradedOutputURL = gradedOutputURL
        self.gradedDestinationSummary = gradedDestinationSummary
        self.outputIsTemporary = outputIsTemporary
        self.message = message
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    var title: String { url.deletingPathExtension().lastPathComponent }
    var fileExtension: String { url.pathExtension.uppercased() }
}

private struct PersistedDenoiseJob: Codable {
    let id: UUID
    let urlPath: String
    let model: DenoiseModel
    let settings: DenoiseSettings
    let usesCustomTuning: Bool
    let status: JobStatus
    let outputPath: String?
    let xmpData: Data?
    let exportedDestinationSummary: String?
    let gradedOutputPath: String?
    let gradedDestinationSummary: String?
    let outputIsTemporary: Bool
    let message: String
    let startedAt: Date?
    let finishedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, urlPath, model, settings, usesCustomTuning, status
        case outputPath, xmpData, exportedDestinationSummary
        case gradedOutputPath, gradedDestinationSummary
        case outputIsTemporary, message, startedAt, finishedAt
    }

    init(
        id: UUID,
        urlPath: String,
        model: DenoiseModel,
        settings: DenoiseSettings,
        usesCustomTuning: Bool,
        status: JobStatus,
        outputPath: String?,
        xmpData: Data?,
        exportedDestinationSummary: String?,
        gradedOutputPath: String?,
        gradedDestinationSummary: String?,
        outputIsTemporary: Bool,
        message: String,
        startedAt: Date?,
        finishedAt: Date?
    ) {
        self.id = id
        self.urlPath = urlPath
        self.model = model
        self.settings = settings
        self.usesCustomTuning = usesCustomTuning
        self.status = status
        self.outputPath = outputPath
        self.xmpData = xmpData
        self.exportedDestinationSummary = exportedDestinationSummary
        self.gradedOutputPath = gradedOutputPath
        self.gradedDestinationSummary = gradedDestinationSummary
        self.outputIsTemporary = outputIsTemporary
        self.message = message
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        urlPath = try container.decode(String.self, forKey: .urlPath)
        model = try container.decode(DenoiseModel.self, forKey: .model)
        settings = try container.decode(DenoiseSettings.self, forKey: .settings)
        usesCustomTuning = try container.decodeIfPresent(Bool.self, forKey: .usesCustomTuning) ?? false
        status = try container.decode(JobStatus.self, forKey: .status)
        outputPath = try container.decodeIfPresent(String.self, forKey: .outputPath)
        xmpData = try container.decodeIfPresent(Data.self, forKey: .xmpData)
        exportedDestinationSummary = try container.decodeIfPresent(String.self, forKey: .exportedDestinationSummary)
        gradedOutputPath = try container.decodeIfPresent(String.self, forKey: .gradedOutputPath)
        gradedDestinationSummary = try container.decodeIfPresent(String.self, forKey: .gradedDestinationSummary)
        outputIsTemporary = try container.decodeIfPresent(Bool.self, forKey: .outputIsTemporary) ?? false
        message = try container.decodeIfPresent(String.self, forKey: .message) ?? ""
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt)
        finishedAt = try container.decodeIfPresent(Date.self, forKey: .finishedAt)
    }
}

/// Shared Core ML model instances. Loading a model takes long enough that it
/// should happen once per app run, not once per photo.
final class ModelCache: @unchecked Sendable {
    static let shared = ModelCache()
    private var models: [String: MLModel] = [:]
    private var accessOrder: [String] = []
    private let maxCachedModels = 2
    private let lock = NSLock()
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clear()
        }
    }

    func model(for denoiseModel: DenoiseModel, computeUnits: MLComputeUnits) throws -> MLModel {
        let key = "\(denoiseModel.rawValue)-\(computeUnits.rawValue)"
        lock.lock()
        if let existing = models[key] {
            accessOrder.removeAll { $0 == key }
            accessOrder.append(key)
            lock.unlock()
            return existing
        }
        lock.unlock()

        let loaded = try TiledDenoiser.loadModel(denoiseModel, computeUnits: computeUnits)

        lock.lock()
        if let existing = models[key] {
            accessOrder.removeAll { $0 == key }
            accessOrder.append(key)
            lock.unlock()
            return existing
        }
        while models.count >= maxCachedModels, let oldestKey = accessOrder.first {
            accessOrder.removeFirst()
            models.removeValue(forKey: oldestKey)
        }
        models[key] = loaded
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
        lock.unlock()
        return loaded
    }

    func clear() {
        lock.lock()
        models.removeAll()
        accessOrder.removeAll()
        lock.unlock()
    }
}

/// Copies picked files into the app's own storage. Files chosen in the system
/// picker arrive as security-scoped URLs that lose access once the callback
/// returns, so the queue works on private copies instead.
enum ImportedFileStore {
    static let denoisableExtensions: Set<String> = [
        "DNG", "CR2", "CR3", "NEF", "ARW", "RAF", "ORF", "RW2"
    ]

    static var inbox: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func copy(urls: [URL]) -> [URL] {
        urls.compactMap { try? copy(url: $0) }
    }

    static func copy(url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        var candidate = inbox.appendingPathComponent(name)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let base = url.deletingPathExtension().lastPathComponent
            candidate = inbox.appendingPathComponent("\(base)-\(counter).\(url.pathExtension)")
            counter += 1
        }
        try FileManager.default.copyItem(at: url, to: candidate)
        return candidate
    }
}

enum DenoisePipeline {
    enum Stage: Double {
        case decoding = 0.02
        case writing = 0.99
    }

    /// Decodes, denoises and writes a 16-bit linear DNG.
    static func process(url: URL,
                        model: DenoiseModel,
                        destination: URL,
                        computeUnits: MLComputeUnits = .cpuAndNeuralEngine,
                        settings: DenoiseSettings = DenoiseSettings(),
                        xmpData: Data? = nil,
                        progress: @escaping (Double) -> Void,
                        isCancelled: @escaping () -> Bool,
                        computeUnitsProvider: (() -> MLComputeUnits)? = nil,
                        softwareRendererProvider: (() -> Bool)? = nil,
                        pauseGate: (() -> Bool)? = nil) throws -> URL {
        let raw = try RawDecoder.decode(url: url)
        progress(Stage.decoding.rawValue)

        let configuration = DenoiseConfiguration(model: model, computeUnits: computeUnits, settings: settings)
        let mlModel = try ModelCache.shared.model(for: model, computeUnits: computeUnits)
        let denoiser = TiledDenoiser(configuration: configuration, model: mlModel)

        let planes = try denoiser.run(image: raw.image,
                                      width: raw.width,
                                      height: raw.height,
                                      iso: raw.iso,
                                      progress: { value in progress(0.02 + value * 0.96) },
                                      isCancelled: isCancelled,
                                      computeUnitsProvider: computeUnitsProvider,
                                      softwareRendererProvider: softwareRendererProvider,
                                      pauseGate: pauseGate)

        if isCancelled() { throw DenoiseError.cancelled }

        let metadata = DNGMetadata(width: raw.width,
                                   height: raw.height,
                                   make: raw.make,
                                   model: raw.model,
                                   iso: raw.iso,
                                   orientation: raw.orientation,
                                   captureDate: raw.captureDate,
                                   exposureTime: raw.exposureTime,
                                   fNumber: raw.fNumber,
                                   focalLength: raw.focalLength,
                                   focalLengthIn35mm: raw.focalLengthIn35mm,
                                   exposureBias: raw.exposureBias,
                                   lensMake: raw.lensMake,
                                   lensModel: raw.lensModel,
                                   gpsLatitude: raw.gpsLatitude,
                                   gpsLongitude: raw.gpsLongitude,
                                   gpsAltitude: raw.gpsAltitude,
                                   xmpData: xmpData)
        try DNGWriter.write(image: planes, metadata: metadata, to: destination)
        if let xmpData, !xmpData.isEmpty {
            let sidecarURL = destination.deletingPathExtension().appendingPathExtension("xmp")
            try xmpData.write(to: sidecarURL, options: .atomic)
        }
        progress(1)
        return destination
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false

    var cancelled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _cancelled
        }
        set {
            lock.lock()
            _cancelled = newValue
            lock.unlock()
        }
    }
}

@MainActor
final class DenoiseQueue: ObservableObject {
    static let shared = DenoiseQueue()

    private static let postLUTDefaultsKey = "PhotoForge.denoisePostLUTSettings"

    @Published private(set) var jobs: [DenoiseJob] = []
    @Published private(set) var isRunning = false
    @Published var selectedModel: DenoiseModel = .treeNetLight
    @Published var settings = DenoiseSettings()
    @Published var computeOnNeuralEngine = true
    @Published var exportDestination: DenoiseExportDestination = .defaultLocal
    @Published var postLUTSettings: DenoisePostLUTSettings {
        didSet {
            persistPostLUTSettings()
        }
    }
    @Published var lastError: String?
    @Published private(set) var lastOutput: URL?

    let exportsDirectory: URL
    private let persistenceURL: URL
    private let defaults: UserDefaults
    private var worker: Task<Void, Never>?
    private var cancelFlag: CancelFlag?
    private var activeManagedJobID: UUID?

    init(persistenceURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.postLUTDefaultsKey),
           let decoded = try? JSONDecoder().decode(DenoisePostLUTSettings.self, from: data) {
            self.postLUTSettings = decoded
        } else {
            self.postLUTSettings = DenoisePostLUTSettings()
        }

        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        exportsDirectory = documents.appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)

        let isDefaultSharedStore = (persistenceURL == nil)
        if let persistenceURL {
            self.persistenceURL = persistenceURL
        } else {
            self.persistenceURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("denoise-queue.json")
        }
        self.jobs = Self.loadPersistedJobs(from: self.persistenceURL)

        if isDefaultSharedStore {
            JobManager.shared.registerPayloadResumer(for: .denoise) { [weak self] _, context in
                guard let self else { return .failed("Denoise queue unavailable.") }
                return await self.executeManagedQueue(context: context)
            }
        }
    }

    private func persistPostLUTSettings() {
        guard let data = try? JSONEncoder().encode(postLUTSettings) else { return }
        defaults.set(data, forKey: Self.postLUTDefaultsKey)
    }

    var pendingCount: Int { jobs.filter { $0.status == .queued || $0.status == .running }.count }

    func add(urls: [URL], xmpByURL: [URL: Data] = [:]) {
        let existing = Set(jobs.map(\.url.standardizedFileURL))
        var addedAny = false
        for url in urls where !existing.contains(url.standardizedFileURL) {
            let sidecarURL = url.deletingPathExtension().appendingPathExtension("xmp")
            let resolvedXMP = xmpByURL[url]
                ?? xmpByURL[url.standardizedFileURL]
                ?? (try? Data(contentsOf: sidecarURL))
            jobs.append(DenoiseJob(url: url, model: selectedModel, settings: settings, xmpData: resolvedXMP))
            addedAny = true
        }
        if addedAny {
            persistQueue()
        }
    }

    func updateJob(_ id: UUID, model: DenoiseModel, settings: DenoiseSettings) {
        guard let index = jobs.firstIndex(where: { $0.id == id }),
              jobs[index].status == .queued else { return }
        jobs[index].model = model
        jobs[index].settings = settings
        jobs[index].usesCustomTuning = true
        persistQueue()
    }

    func applySettingsToAllQueued(model: DenoiseModel, settings: DenoiseSettings) {
        selectedModel = model
        self.settings = settings
        for index in jobs.indices where jobs[index].status == .queued {
            jobs[index].model = model
            jobs[index].settings = settings
            jobs[index].usesCustomTuning = false
        }
        persistQueue()
    }

    func remove(_ job: DenoiseJob) {
        cleanupTemporaryOutput(for: job)
        jobs.removeAll { $0.id == job.id }
        persistQueue()
    }

    func clearFinished() {
        for job in jobs where job.status == .finished || job.status == .failed || job.status == .cancelled {
            cleanupTemporaryOutput(for: job)
        }
        jobs.removeAll { $0.status == .finished || $0.status == .failed || $0.status == .cancelled }
        persistQueue()
    }

    private func cleanupTemporaryOutput(for job: DenoiseJob) {
        guard job.outputIsTemporary, let output = job.outputURL else { return }
        try? FileManager.default.removeItem(at: output)
        let sidecar = output.deletingPathExtension().appendingPathExtension("xmp")
        try? FileManager.default.removeItem(at: sidecar)
    }

    func start() {
        guard !isRunning else { return }
        let queuedCount = jobs.filter { $0.status == .queued }.count
        guard queuedCount > 0 else { return }

        for index in jobs.indices where jobs[index].status == .queued && !jobs[index].usesCustomTuning {
            jobs[index].model = selectedModel
            jobs[index].settings = settings
        }
        persistQueue()
        isRunning = true

        let payload = BackgroundJobPayload.denoise(
            model: selectedModel,
            destinationPath: exportDestination.displayTitle
        )
        let requiresNetwork = !exportDestination.location.isLocalFilesystem
        activeManagedJobID = JobManager.shared.enqueue(
            kind: .denoise,
            title: "RAW Denoise (\(queuedCount) file\(queuedCount == 1 ? "" : "s"))",
            subtitle: "Starting queue…",
            totalItems: queuedCount,
            payload: payload,
            requiresNetwork: requiresNetwork
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.executeManagedQueue(context: context)
        }
    }

    func cancelAll() {
        cancelFlag?.cancelled = true
        worker?.cancel()
        if let activeManagedJobID {
            self.activeManagedJobID = nil
            JobManager.shared.cancel(jobID: activeManagedJobID)
        }
        for index in jobs.indices where jobs[index].status == .queued {
            jobs[index].status = .cancelled
        }
        persistQueue()
    }

    private func executeManagedQueue(context: JobExecutionContext) async -> BackgroundJobOutcome {
        isRunning = true
        let flag = CancelFlag()
        cancelFlag = flag
        context.taskHandle.onExpire {
            flag.cancelled = true
        }
        defer {
            isRunning = false
            worker = nil
            activeManagedJobID = nil
            persistQueue()
        }

        let initialQueued = jobs.filter { $0.status == .queued }
        let total = max(1, initialQueued.count)
        var completed = 0
        var failedCount = 0
        var lastErrText: String?

        while let next = jobs.first(where: { $0.status == .queued }) {
            if Task.isCancelled || context.taskHandle.isCancelled {
                if context.taskHandle.isExpired {
                    return .interrupted
                }
                return .cancelled
            }
            do {
                try await context.waitIfPaused(nil)
            } catch {
                return context.taskHandle.isExpired ? .interrupted : .cancelled
            }

            let fileIndex = completed
            await runJob(next.id, jobContext: context, fileIndex: fileIndex, totalFiles: total, sharedFlag: flag)

            if let updated = jobs.first(where: { $0.id == next.id }) {
                if updated.status == .failed {
                    failedCount += 1
                    lastErrText = updated.message
                } else if updated.status == .cancelled {
                    if context.taskHandle.isExpired {
                        return .interrupted
                    }
                    return .cancelled
                }
            }
            completed += 1
        }

        if context.taskHandle.isExpired {
            return .interrupted
        }
        if failedCount > 0 {
            return .needsAttention("\(failedCount) RAW file\(failedCount == 1 ? "" : "s") failed: \(lastErrText ?? "Check Denoise tab.")")
        }
        return .finished(subtitle: "Denoised \(completed) file\(completed == 1 ? "" : "s")")
    }

    private func runJob(
        _ id: UUID,
        jobContext: JobExecutionContext? = nil,
        fileIndex: Int = 0,
        totalFiles: Int = 1,
        sharedFlag: CancelFlag? = nil
    ) async {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let job = jobs[index]
        jobs[index].status = .running
        jobs[index].startedAt = Date()
        jobs[index].progress = 0
        persistQueue()

        let model = job.model
        let jobSettings = job.settings
        let preferANE = computeOnNeuralEngine
        let initialUnits: MLComputeUnits = (preferANE && !AppRuntimeState.shared.isBackgrounded)
            ? .cpuAndNeuralEngine
            : .cpuOnly
        let targetDestination = exportDestination
        let jobXMP = job.xmpData
        let source = job.url
        let flag = sharedFlag ?? CancelFlag()
        cancelFlag = flag

        let needsRemoteDelivery = !targetDestination.location.isLocalFilesystem || targetDestination.location.drive != nil
        let localWriteURL: URL
        do {
            localWriteURL = try resolveLocalWriteURL(for: job, destination: targetDestination)
        } catch {
            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .failed
                jobs[index].message = error.localizedDescription
                lastError = error.localizedDescription
                persistQueue()
            }
            return
        }

        let jobTitle = job.title
        let progressThrottle = ProgressThrottle(minInterval: 0.15, minDelta: 0.01)
        let relay: @Sendable (Double) -> Void = { value in
            let scaled = needsRemoteDelivery ? value * 0.90 : value
            guard progressThrottle.shouldEmit(scaled) else { return }
            Task { @MainActor [weak self] in
                self?.updateProgress(id, scaled)
                if let jobContext {
                    let overall = (Double(fileIndex) + scaled) / Double(max(totalFiles, 1))
                    let bgCPU = AppRuntimeState.shared.isBackgrounded
                    await jobContext.updateProgress(
                        overall,
                        fileIndex,
                        totalFiles,
                        "\(jobTitle) (\(fileIndex + 1)/\(totalFiles))",
                        bgCPU,
                        nil
                    )
                }
            }
        }

        do {
            let output = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                try DenoisePipeline.process(url: source,
                                            model: model,
                                            destination: localWriteURL,
                                            computeUnits: initialUnits,
                                            settings: jobSettings,
                                            xmpData: jobXMP,
                                            progress: relay,
                                            isCancelled: { flag.cancelled },
                                            computeUnitsProvider: {
                                                (preferANE && !AppRuntimeState.shared.isBackgrounded) ? .cpuAndNeuralEngine : .cpuOnly
                                            },
                                            softwareRendererProvider: {
                                                AppRuntimeState.shared.isBackgrounded
                                            },
                                            pauseGate: {
                                                AppRuntimeState.shared.shouldPauseCPUHeavyWork
                                            })
            }.value

            var summary: String?
            var isTemporary = false

            switch targetDestination.location {
            case .local:
                if !targetDestination.isDefaultLocal {
                    summary = "Saved to \(targetDestination.displayTitle)"
                }
            case .external(let drive):
                isTemporary = true
                let deliveryThrottle = ProgressThrottle()
                let deliveredName = try await deliverToExternalDrive(dngURL: output,
                                                                     baseName: job.title,
                                                                     drive: drive,
                                                                     folderPath: targetDestination.path) { fraction in
                    guard deliveryThrottle.shouldEmit(fraction) else { return }
                    Task { @MainActor [weak self] in
                        self?.updateProgress(id, 0.90 + fraction * 0.10)
                    }
                }
                summary = "Saved to \(drive.name) · \(deliveredName)"
            case .server(let profile):
                if let jobContext {
                    try await jobContext.waitIfPaused(true)
                }
                isTemporary = true
                let deliveryThrottle = ProgressThrottle()
                let deliveredName = try await deliverToServer(dngURL: output,
                                                              baseName: job.title,
                                                              profile: profile,
                                                              folderPath: targetDestination.path) { fraction in
                    guard deliveryThrottle.shouldEmit(fraction) else { return }
                    Task { @MainActor [weak self] in
                        self?.updateProgress(id, 0.90 + fraction * 0.10)
                    }
                }
                summary = "Uploaded to \(profile.displayName) · \(deliveredName)"
            }

            var gradedOutputURL: URL?
            var gradedSummary: String?
            let postLUT = postLUTSettings
            if postLUT.isEnabled,
               let lutID = postLUT.lutID,
               let preparedCube = CubeLUTRuntimeResolver.shared.preparedCube(for: lutID) {
                let lutName = CubeLUTRuntimeResolver.shared.presetName(for: lutID)
                let gradedAdjustments = PhotoAdjustments(lutID: lutID, lutIntensity: postLUT.intensity)
                let gradedFilename = PhotoAdjustmentRenderer.suggestedExportFilename(
                    sourceName: "\(job.title)_denoised.dng",
                    adjustments: gradedAdjustments,
                    lutName: lutName,
                    format: postLUT.exportOptions.format
                )
                let tempGradedURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-PostDenoiseLUT-\(UUID().uuidString)")
                    .appendingPathExtension(postLUT.exportOptions.format.fileExtension)
                defer { try? FileManager.default.removeItem(at: tempGradedURL) }

                do {
                    try await Task.detached(priority: .userInitiated) {
                        try PhotoAdjustmentRenderer.exportAdjustedImage(
                            from: output,
                            adjustments: gradedAdjustments,
                            options: postLUT.exportOptions,
                            lutCube: preparedCube,
                            useCPU: AppRuntimeState.shared.isBackgrounded,
                            to: tempGradedURL
                        )
                    }.value

                    let exportTarget: PhotoExportTarget = targetDestination.isDefaultLocal
                        ? .filesExports
                        : .folder(location: targetDestination.location, path: targetDestination.path)
                    let delivered = try await PhotoExportDelivery.deliverFile(
                        at: tempGradedURL,
                        preferredFilename: gradedFilename,
                        to: exportTarget
                    )
                    gradedOutputURL = targetDestination.location == .local ? delivered.deliveredURL : nil
                    var summaryParts = [delivered.summary]
                    if postLUT.alsoSaveToPhotos {
                        try await PhotoExportDelivery.saveToPhotoLibrary(url: tempGradedURL)
                        summaryParts.append("Photos")
                    }
                    gradedSummary = ".cube copy: " + summaryParts.joined(separator: " + ")
                } catch {
                    gradedSummary = "DNG saved, but .cube copy failed: \(error.localizedDescription)"
                }
            }

            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .finished
                jobs[index].progress = 1
                jobs[index].outputURL = output
                jobs[index].exportedDestinationSummary = summary
                jobs[index].gradedOutputURL = gradedOutputURL
                jobs[index].gradedDestinationSummary = gradedSummary
                jobs[index].outputIsTemporary = isTemporary
                jobs[index].finishedAt = Date()
                lastOutput = output
                persistQueue()
            }
        } catch is CancellationError {
            if targetDestination.location != .local {
                try? FileManager.default.removeItem(at: localWriteURL)
                try? FileManager.default.removeItem(at: localWriteURL.deletingPathExtension().appendingPathExtension("xmp"))
            }
            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .cancelled
                persistQueue()
            }
        } catch DenoiseError.cancelled {
            if targetDestination.location != .local {
                try? FileManager.default.removeItem(at: localWriteURL)
                try? FileManager.default.removeItem(at: localWriteURL.deletingPathExtension().appendingPathExtension("xmp"))
            }
            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = (jobContext?.taskHandle.isExpired == true) ? .queued : .cancelled
                persistQueue()
            }
        } catch {
            if targetDestination.location != .local {
                try? FileManager.default.removeItem(at: localWriteURL)
                try? FileManager.default.removeItem(at: localWriteURL.deletingPathExtension().appendingPathExtension("xmp"))
            }
            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .failed
                jobs[index].message = error.localizedDescription
                lastError = error.localizedDescription
                persistQueue()
            }
        }
    }

    private func resolveLocalWriteURL(for job: DenoiseJob, destination: DenoiseExportDestination) throws -> URL {
        switch destination.location {
        case .local:
            if destination.isDefaultLocal {
                return Self.uniqueOutputURL(baseName: job.title, in: exportsDirectory)
            }
            let folder = try LocalStore.localURL(path: destination.path, in: .local)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return Self.uniqueOutputURL(baseName: job.title, in: folder)
        case .external, .server:
            let tempFolder = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-DenoisePreview", isDirectory: true)
            try FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
            return Self.uniqueOutputURL(baseName: "\(job.title)-\(UUID().uuidString.prefix(6))", in: tempFolder)
        }
    }

    private func deliverToExternalDrive(dngURL: URL,
                                        baseName: String,
                                        drive: ExternalDrive,
                                        folderPath: String,
                                        progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let folderURL = try await MainActor.run {
            _ = try ExternalDriveStore.shared.beginAccess(drive)
            return try LocalStore.localURL(path: folderPath, in: .external(drive))
        }
        do {
            let deliveredName = try await Task.detached(priority: .userInitiated) { () throws -> String in
                let fileManager = FileManager.default
                try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
                let finalURL = Self.uniqueOutputURL(baseName: baseName, in: folderURL)
                let partialURL = folderURL.appendingPathComponent(".\(finalURL.lastPathComponent).photoforge-partial")
                try? fileManager.removeItem(at: partialURL)
                do {
                    try fileManager.copyItem(at: dngURL, to: partialURL)
                    try fileManager.moveItem(at: partialURL, to: finalURL)
                } catch {
                    try? fileManager.removeItem(at: partialURL)
                    throw error
                }
                progress(0.85)

                let sidecarSource = dngURL.deletingPathExtension().appendingPathExtension("xmp")
                if fileManager.fileExists(atPath: sidecarSource.path) {
                    let finalXMP = finalURL.deletingPathExtension().appendingPathExtension("xmp")
                    let partialXMP = folderURL.appendingPathComponent(".\(finalXMP.lastPathComponent).photoforge-partial")
                    try? fileManager.removeItem(at: partialXMP)
                    try? fileManager.removeItem(at: finalXMP)
                    do {
                        try fileManager.copyItem(at: sidecarSource, to: partialXMP)
                        try fileManager.moveItem(at: partialXMP, to: finalXMP)
                    } catch {
                        try? fileManager.removeItem(at: partialXMP)
                        throw error
                    }
                }
                progress(1)
                return finalURL.lastPathComponent
            }.value
            ExternalDriveStore.shared.endAccess(drive)
            ExternalDriveIndex.shared.invalidate(drive)
            return deliveredName
        } catch {
            ExternalDriveStore.shared.endAccess(drive)
            throw error
        }
    }

    private func deliverToServer(dngURL: URL,
                                 baseName: String,
                                 profile: ServerProfile,
                                 folderPath: String,
                                 progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let provider = ServerStore.shared.provider(for: profile)
        try await provider.connect()
        let existingEntries = try await provider.list(path: folderPath)
        let existingNames = Set(existingEntries.map(\.name))

        let finalFilename = Self.uniqueFilename(baseName: baseName, existingNames: existingNames)
        let finalPath = RemotePath.join(folderPath, finalFilename)
        let partialPath = RemotePath.join(folderPath, ".\(finalFilename).photoforge-partial")

        try? await provider.remove(path: partialPath, isDirectory: false)
        do {
            try await provider.upload(localURL: dngURL, to: partialPath) { fraction in
                progress(fraction * 0.9)
            }
            try await provider.rename(from: partialPath, to: finalPath)
        } catch {
            try? await provider.remove(path: partialPath, isDirectory: false)
            throw error
        }

        let sidecarSource = dngURL.deletingPathExtension().appendingPathExtension("xmp")
        if FileManager.default.fileExists(atPath: sidecarSource.path) {
            let finalXMPName = URL(fileURLWithPath: finalFilename).deletingPathExtension().lastPathComponent + ".xmp"
            let finalXMPPath = RemotePath.join(folderPath, finalXMPName)
            let partialXMPPath = RemotePath.join(folderPath, ".\(finalXMPName).photoforge-partial")
            try? await provider.remove(path: partialXMPPath, isDirectory: false)
            try? await provider.remove(path: finalXMPPath, isDirectory: false)
            do {
                try await provider.upload(localURL: sidecarSource, to: partialXMPPath) { _ in }
                try await provider.rename(from: partialXMPPath, to: finalXMPPath)
            } catch {
                try? await provider.remove(path: partialXMPPath, isDirectory: false)
                throw error
            }
        }
        progress(1)
        return finalFilename
    }

    private func updateProgress(_ id: UUID, _ value: Double) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        guard abs(jobs[index].progress - value) > 0.005 else { return }
        jobs[index].progress = value
    }

    nonisolated private static func uniqueOutputURL(baseName: String, in directory: URL) -> URL {
        var candidate = directory.appendingPathComponent("\(baseName)_denoised.dng")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)_denoised_\(counter).dng")
            counter += 1
        }
        return candidate
    }

    nonisolated private static func uniqueFilename(baseName: String, existingNames: Set<String>) -> String {
        var candidate = "\(baseName)_denoised.dng"
        var counter = 2
        while existingNames.contains(candidate) {
            candidate = "\(baseName)_denoised_\(counter).dng"
            counter += 1
        }
        return candidate
    }

    func exportToPhotoLibrary(_ job: DenoiseJob) {
        guard let output = job.outputURL else { return }
        PHPhotoLibraryImport.shared.save(url: output)
    }

    func importFromPhotos(identifiers: [String]) async -> (added: Int, skippedNonRAW: Int, failures: [String]) {
        guard !identifiers.isEmpty else { return (0, 0, []) }
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let status: PHAuthorizationStatus
        if currentStatus == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            status = currentStatus
        }
        guard status == .authorized || status == .limited else {
            return (0, 0, ["Photo Library read access is required to import original RAW files from Photos."])
        }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }

        var copiedURLs: [URL] = []
        var skippedNonRAW = 0
        var failures: [String] = []

        for asset in assets {
            let resources = PHAssetResource.assetResources(for: asset)
            guard let rawResource = Self.preferredRAWResource(in: resources) else {
                skippedNonRAW += 1
                continue
            }

            let rawFilename = rawResource.originalFilename.isEmpty
                ? "photo-\(UUID().uuidString.prefix(6)).dng"
                : rawResource.originalFilename
            let destination = LocalStore.unique(ImportedFileStore.inbox.appendingPathComponent(rawFilename))

            do {
                try await Self.writeAssetResource(rawResource, to: destination)
                copiedURLs.append(destination)
            } catch {
                try? FileManager.default.removeItem(at: destination)
                failures.append("\(rawFilename): \(error.localizedDescription)")
            }
        }

        if !copiedURLs.isEmpty {
            add(urls: copiedURLs)
        }
        return (copiedURLs.count, skippedNonRAW, failures)
    }

    private static func preferredRAWResource(in resources: [PHAssetResource]) -> PHAssetResource? {
        let candidates = resources.filter { resource in
            let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension.uppercased()
            if ImportedFileStore.denoisableExtensions.contains(ext) {
                return true
            }
            if let utType = UTType(resource.uniformTypeIdentifier), utType.conforms(to: .rawImage) {
                return true
            }
            return false
        }
        return candidates.first(where: { $0.type == .photo || $0.type == .alternatePhoto }) ?? candidates.first
    }

    private static func writeAssetResource(_ resource: PHAssetResource, to destination: URL) async throws {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: destination, options: options) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    // MARK: - Persistence

    private static let persistenceQueue = DispatchQueue(
        label: "com.tapelessbus.photoforge.denoise-queue.persist",
        qos: .utility
    )

    private func persistQueue() {
        let snapshot = jobs
        let url = persistenceURL
        Self.persistenceQueue.async {
            Self.savePersistedJobs(snapshot, to: url)
        }
    }

    nonisolated static func savePersistedJobs(_ jobs: [DenoiseJob], to url: URL) {
        let payload = jobs.map { job in
            PersistedDenoiseJob(
                id: job.id,
                urlPath: job.url.path,
                model: job.model,
                settings: job.settings,
                usesCustomTuning: job.usesCustomTuning,
                status: job.status,
                outputPath: job.outputURL?.path,
                xmpData: job.xmpData,
                exportedDestinationSummary: job.exportedDestinationSummary,
                gradedOutputPath: job.gradedOutputURL?.path,
                gradedDestinationSummary: job.gradedDestinationSummary,
                outputIsTemporary: job.outputIsTemporary,
                message: job.message,
                startedAt: job.startedAt,
                finishedAt: job.finishedAt
            )
        }
        do {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(payload)
            try data.write(to: url, options: .atomic)
        } catch {
            AppDiagnostics.recordError("denoise_queue.persist_failed", error: error)
        }
    }

    nonisolated static func loadPersistedJobs(from url: URL) -> [DenoiseJob] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let entries = try? decoder.decode([PersistedDenoiseJob].self, from: data) else {
            return []
        }

        let fileManager = FileManager.default
        return entries.compactMap { entry in
            guard fileManager.fileExists(atPath: entry.urlPath) else { return nil }
            let restoredStatus: JobStatus = entry.status == .running ? .queued : entry.status
            let restoredOutput: URL?
            if let outputPath = entry.outputPath, fileManager.fileExists(atPath: outputPath) {
                restoredOutput = URL(fileURLWithPath: outputPath)
            } else {
                restoredOutput = nil
            }
            let restoredGradedOutput: URL?
            if let gradedPath = entry.gradedOutputPath, fileManager.fileExists(atPath: gradedPath) {
                restoredGradedOutput = URL(fileURLWithPath: gradedPath)
            } else {
                restoredGradedOutput = nil
            }
            return DenoiseJob(
                id: entry.id,
                url: URL(fileURLWithPath: entry.urlPath),
                model: entry.model,
                settings: entry.settings,
                usesCustomTuning: entry.usesCustomTuning,
                status: restoredStatus,
                progress: restoredStatus == .finished ? 1 : 0,
                outputURL: restoredOutput,
                xmpData: entry.xmpData,
                exportedDestinationSummary: entry.exportedDestinationSummary,
                gradedOutputURL: restoredGradedOutput,
                gradedDestinationSummary: entry.gradedDestinationSummary,
                outputIsTemporary: entry.outputIsTemporary,
                message: entry.message,
                startedAt: entry.startedAt,
                finishedAt: entry.finishedAt
            )
        }
    }
}

final class PHPhotoLibraryImport: @unchecked Sendable {
    static let shared = PHPhotoLibraryImport()

    func save(url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: url, options: nil)
            }
        }
    }
}
