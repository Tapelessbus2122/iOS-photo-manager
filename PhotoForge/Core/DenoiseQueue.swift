import CoreImage
import CoreML
import Foundation
import Photos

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
    let id = UUID()
    let url: URL
    var model: DenoiseModel
    var status: JobStatus = .queued
    var progress: Double = 0
    var outputURL: URL?
    var xmpData: Data? = nil
    var exportedDestinationSummary: String? = nil
    var outputIsTemporary: Bool = false
    var message: String = ""
    var startedAt: Date?
    var finishedAt: Date?

    var title: String { url.deletingPathExtension().lastPathComponent }
    var fileExtension: String { url.pathExtension.uppercased() }
}

/// Shared Core ML model instances. Loading a model takes long enough that it
/// should happen once per app run, not once per photo.
final class ModelCache: @unchecked Sendable {
    static let shared = ModelCache()
    private var models: [String: MLModel] = [:]
    private let lock = NSLock()

    func model(for denoiseModel: DenoiseModel, computeUnits: MLComputeUnits) throws -> MLModel {
        let key = "\(denoiseModel.rawValue)-\(computeUnits.rawValue)"
        lock.lock()
        defer { lock.unlock() }
        if let existing = models[key] { return existing }
        let loaded = try TiledDenoiser.loadModel(denoiseModel, computeUnits: computeUnits)
        models[key] = loaded
        return loaded
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        models.removeAll()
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
                        xmpData: Data? = nil,
                        progress: @escaping (Double) -> Void,
                        isCancelled: @escaping () -> Bool) throws -> URL {
        let raw = try RawDecoder.decode(url: url)
        progress(Stage.decoding.rawValue)

        let configuration = DenoiseConfiguration(model: model, computeUnits: computeUnits)
        let mlModel = try ModelCache.shared.model(for: model, computeUnits: computeUnits)
        let denoiser = TiledDenoiser(configuration: configuration, model: mlModel)

        let planes = try denoiser.run(image: raw.image,
                                      width: raw.width,
                                      height: raw.height,
                                      iso: raw.iso,
                                      progress: { value in progress(0.02 + value * 0.96) },
                                      isCancelled: isCancelled)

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
    var cancelled = false
}

@MainActor
final class DenoiseQueue: ObservableObject {
    static let shared = DenoiseQueue()

    @Published private(set) var jobs: [DenoiseJob] = []
    @Published private(set) var isRunning = false
    @Published var selectedModel: DenoiseModel = .treeNetLight
    @Published var computeOnNeuralEngine = true
    @Published var exportDestination: DenoiseExportDestination = .defaultLocal
    @Published var lastError: String?
    @Published private(set) var lastOutput: URL?

    let exportsDirectory: URL
    private var worker: Task<Void, Never>?
    private var cancelFlag: CancelFlag?

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        exportsDirectory = documents.appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
    }

    var pendingCount: Int { jobs.filter { $0.status == .queued || $0.status == .running }.count }

    func add(urls: [URL], xmpByURL: [URL: Data] = [:]) {
        let existing = Set(jobs.map(\.url.standardizedFileURL))
        for url in urls where !existing.contains(url.standardizedFileURL) {
            let sidecarURL = url.deletingPathExtension().appendingPathExtension("xmp")
            let resolvedXMP = xmpByURL[url]
                ?? xmpByURL[url.standardizedFileURL]
                ?? (try? Data(contentsOf: sidecarURL))
            jobs.append(DenoiseJob(url: url, model: selectedModel, xmpData: resolvedXMP))
        }
    }

    func remove(_ job: DenoiseJob) {
        cleanupTemporaryOutput(for: job)
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        for job in jobs where job.status == .finished || job.status == .failed || job.status == .cancelled {
            cleanupTemporaryOutput(for: job)
        }
        jobs.removeAll { $0.status == .finished || $0.status == .failed || $0.status == .cancelled }
    }

    private func cleanupTemporaryOutput(for job: DenoiseJob) {
        guard job.outputIsTemporary, let output = job.outputURL else { return }
        try? FileManager.default.removeItem(at: output)
        let sidecar = output.deletingPathExtension().appendingPathExtension("xmp")
        try? FileManager.default.removeItem(at: sidecar)
    }

    func start() {
        guard !isRunning else { return }
        for index in jobs.indices where jobs[index].status == .queued {
            jobs[index].model = selectedModel
        }
        isRunning = true
        worker = Task { await runAll() }
    }

    func cancelAll() {
        cancelFlag?.cancelled = true
        worker?.cancel()
        for index in jobs.indices where jobs[index].status == .queued {
            jobs[index].status = .cancelled
        }
    }

    private func runAll() async {
        defer {
            isRunning = false
            worker = nil
        }
        while let next = jobs.first(where: { $0.status == .queued }) {
            if Task.isCancelled { break }
            await runJob(next.id)
        }
    }

    private func runJob(_ id: UUID) async {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let job = jobs[index]
        jobs[index].status = .running
        jobs[index].startedAt = Date()
        jobs[index].progress = 0

        let model = job.model
        let units: MLComputeUnits = computeOnNeuralEngine ? .cpuAndNeuralEngine : .cpuOnly
        let targetDestination = exportDestination
        let jobXMP = job.xmpData
        let source = job.url
        let flag = CancelFlag()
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
            }
            return
        }

        let relay: @Sendable (Double) -> Void = { value in
            let scaled = needsRemoteDelivery ? value * 0.90 : value
            Task { @MainActor [weak self] in
                self?.updateProgress(id, scaled)
            }
        }

        do {
            let output = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                try DenoisePipeline.process(url: source,
                                            model: model,
                                            destination: localWriteURL,
                                            computeUnits: units,
                                            xmpData: jobXMP,
                                            progress: relay,
                                            isCancelled: { flag.cancelled })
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
                let deliveredName = try await deliverToExternalDrive(dngURL: output,
                                                                     baseName: job.title,
                                                                     drive: drive,
                                                                     folderPath: targetDestination.path) { fraction in
                    Task { @MainActor [weak self] in
                        self?.updateProgress(id, 0.90 + fraction * 0.10)
                    }
                }
                summary = "Saved to \(drive.name) · \(deliveredName)"
            case .server(let profile):
                isTemporary = true
                let deliveredName = try await deliverToServer(dngURL: output,
                                                              baseName: job.title,
                                                              profile: profile,
                                                              folderPath: targetDestination.path) { fraction in
                    Task { @MainActor [weak self] in
                        self?.updateProgress(id, 0.90 + fraction * 0.10)
                    }
                }
                summary = "Uploaded to \(profile.displayName) · \(deliveredName)"
            }

            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .finished
                jobs[index].progress = 1
                jobs[index].outputURL = output
                jobs[index].exportedDestinationSummary = summary
                jobs[index].outputIsTemporary = isTemporary
                jobs[index].finishedAt = Date()
                lastOutput = output
            }
        } catch is CancellationError {
            if targetDestination.location != .local {
                try? FileManager.default.removeItem(at: localWriteURL)
                try? FileManager.default.removeItem(at: localWriteURL.deletingPathExtension().appendingPathExtension("xmp"))
            }
            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .cancelled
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
