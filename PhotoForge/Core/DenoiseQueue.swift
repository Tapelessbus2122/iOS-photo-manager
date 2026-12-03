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

struct DenoiseJob: Identifiable {
    let id = UUID()
    let url: URL
    var model: DenoiseModel
    var status: JobStatus = .queued
    var progress: Double = 0
    var outputURL: URL?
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
                                   captureDate: raw.captureDate)
        try DNGWriter.write(image: planes, metadata: metadata, to: destination)
        progress(1)
        return destination
    }
}

final class CancelFlag: @unchecked Sendable {
    var cancelled = false
}

@MainActor
final class DenoiseQueue: ObservableObject {
    @Published private(set) var jobs: [DenoiseJob] = []
    @Published private(set) var isRunning = false
    @Published var selectedModel: DenoiseModel = .treeNetLight
    @Published var computeOnNeuralEngine = true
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

    func add(urls: [URL]) {
        let existing = Set(jobs.map(\.url.standardizedFileURL))
        for url in urls where !existing.contains(url.standardizedFileURL) {
            jobs.append(DenoiseJob(url: url, model: selectedModel))
        }
    }

    func remove(_ job: DenoiseJob) {
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        jobs.removeAll { $0.status == .finished || $0.status == .failed || $0.status == .cancelled }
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
        let destination = uniqueOutputURL(for: job)
        let source = job.url
        let flag = CancelFlag()
        cancelFlag = flag
        let relay: @Sendable (Double) -> Void = { value in
            Task { @MainActor [weak self] in
                self?.updateProgress(id, value)
            }
        }

        do {
            let output = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                try DenoisePipeline.process(url: source,
                                            model: model,
                                            destination: destination,
                                            computeUnits: units,
                                            progress: relay,
                                            isCancelled: { flag.cancelled })
            }.value

            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .finished
                jobs[index].progress = 1
                jobs[index].outputURL = output
                jobs[index].finishedAt = Date()
                lastOutput = output
            }
        } catch is CancellationError {
            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .cancelled
            }
        } catch {
            if let index = jobs.firstIndex(where: { $0.id == id }) {
                jobs[index].status = .failed
                jobs[index].message = error.localizedDescription
                lastError = error.localizedDescription
            }
        }
    }

    private func updateProgress(_ id: UUID, _ value: Double) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        guard abs(jobs[index].progress - value) > 0.005 else { return }
        jobs[index].progress = value
    }

    private func uniqueOutputURL(for job: DenoiseJob) -> URL {
        let base = job.url.deletingPathExtension().lastPathComponent
        var candidate = exportsDirectory.appendingPathComponent("\(base)_denoised.dng")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = exportsDirectory.appendingPathComponent("\(base)_denoised_\(counter).dng")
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
