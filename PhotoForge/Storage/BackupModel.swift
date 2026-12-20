import Foundation
import UIKit
import CryptoKit

/// A file that is in the backup source and should be copied (missing or updated) to the destination.
struct BackupFile: Identifiable, Sendable {
    let id = UUID()
    /// The file's path in the source location's own path format.
    let sourcePath: String
    let name: String
    let size: Int64
    /// Folder names between the destination folder and the file.
    let folder: [String]
    /// The destination folder still holds a partial copy from an interrupted run.
    let hasStalePartial: Bool
    /// True when replacing an older or size-mismatched file at the destination.
    let isUpdate: Bool

    init(sourcePath: String,
         name: String,
         size: Int64,
         folder: [String],
         hasStalePartial: Bool,
         isUpdate: Bool = false) {
        self.sourcePath = sourcePath
        self.name = name
        self.size = size
        self.folder = folder
        self.hasStalePartial = hasStalePartial
        self.isUpdate = isUpdate
    }

    var relativePath: String { (folder + [name]).joined(separator: "/") }
}

/// The result of comparing the source selection with the destination.
struct BackupPlan {
    /// Files missing or needing update at the destination, in source order.
    var files: [BackupFile]
    /// How many source files were compared.
    var checkedCount: Int
    /// Destination folders (relative, "/"-joined) that already exist.
    var existingFolders: Set<String>
    /// Every source folder the scan walked, parents before children.
    var sourceFolders: [BackupSourceFolder]

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    var newCount: Int { files.filter { !$0.isUpdate }.count }
    var updatedCount: Int { files.filter(\.isUpdate).count }
    /// Source files that are already up to date at the destination.
    var presentCount: Int { checkedCount - files.count }
}

/// A folder inside the selection, with its place below the destination.
struct BackupSourceFolder: Sendable {
    let sourcePath: String
    let folder: [String]
}

struct BackupProgress {
    var totalFiles = 0
    var completedFiles = 0
    var totalBytes: Int64 = 0
    var completedBytes: Int64 = 0
    var currentIndex = 0
    var currentName = ""
    var currentSize: Int64 = 0
    var currentFraction = 0.0
    var startedAt: Date? = nil
    var bytesPerSecond: Double = 0

    var fraction: Double {
        guard totalBytes > 0 else {
            return totalFiles > 0 ? Double(completedFiles) / Double(totalFiles) : 0
        }
        let done = Double(completedBytes) + Double(currentSize) * currentFraction
        return min(1, done / Double(totalBytes))
    }

    var transferredBytesSoFar: Int64 {
        completedBytes + Int64((Double(currentSize) * currentFraction).rounded())
    }

    var estimatedSecondsRemaining: TimeInterval? {
        guard bytesPerSecond > 1024, totalBytes > transferredBytesSoFar else { return nil }
        return Double(totalBytes - transferredBytesSoFar) / bytesPerSecond
    }

    var speedString: String? {
        guard bytesPerSecond >= 1024 else { return nil }
        return "\(Int64(bytesPerSecond.rounded()).byteString)/s"
    }

    var etaString: String? {
        guard let seconds = estimatedSecondsRemaining else { return nil }
        let totalSeconds = max(1, Int(seconds.rounded()))
        if totalSeconds < 60 {
            return "~\(totalSeconds)s left"
        }
        let minutes = totalSeconds / 60
        let remSeconds = totalSeconds % 60
        if minutes < 60 {
            return remSeconds > 0 ? "~\(minutes)m \(remSeconds)s left" : "~\(minutes)m left"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes > 0 ? "~\(hours)h \(remMinutes)m left" : "~\(hours)h left"
    }

    mutating func recordThroughputSample(at now: Date,
                                         lastSampleDate: inout Date?,
                                         lastSampleBytes: inout Int64) {
        let currentBytes = transferredBytesSoFar
        guard let prevDate = lastSampleDate else {
            lastSampleDate = now
            lastSampleBytes = currentBytes
            return
        }
        let dt = now.timeIntervalSince(prevDate)
        guard dt >= 0.4 else { return }
        let deltaBytes = max(0, currentBytes - lastSampleBytes)
        let instantRate = Double(deltaBytes) / dt
        if instantRate > 0 {
            bytesPerSecond = bytesPerSecond > 0
                ? (bytesPerSecond * 0.65 + instantRate * 0.35)
                : instantRate
        }
        lastSampleDate = now
        lastSampleBytes = currentBytes
    }
}

struct BackupFailure: Identifiable {
    let id = UUID()
    let path: String
    let message: String
}

struct BackupResult {
    /// Files written to the destination (copied, or moved).
    var copied = 0
    var copiedBytes: Int64 = 0
    var verifiedFiles = 0
    var failures: [BackupFailure] = []
    var cancelled = false
    /// Emptied source folders removed after a move.
    var removedFolders = 0
}

/// One directory entry, listed from any storage location.
struct BackupEntry: Sendable {
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date?

    init(name: String, isDirectory: Bool, size: Int64, modified: Date? = nil) {
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.modified = modified
    }
}

/// A moved file reached the destination but its original stayed behind.
private struct SourceNotRemovedError: LocalizedError {
    let underlying: Error

    var errorDescription: String? {
        "Copied, but the original could not be removed: \(underlying.localizedDescription)"
    }
}

/// Collects scan results while the source tree is walked.
private final class BackupScanAccumulator {
    var files: [BackupFile] = []
    var checked = 0
    var folders = 0
    var existingFolders: Set<String> = [""]
    var sourceFolders: [BackupSourceFolder] = []
}

/// Caches source directory listings across primary & secondary backup scans.
private final class BackupSourceCache {
    var entriesByPath: [String: [BackupEntry]] = [:]
}

/// Backs up or moves selected files and folders from one storage location
/// (this device, an external drive or a server) to a folder on another,
/// transferring only the files that are not already there.
///
/// A file counts as present when a file with the same name exists at the
/// same relative place under the destination folder. Each copy is written
/// under a hidden partial name and renamed once complete, so an interrupted
/// run never leaves a truncated file that a later scan would skip. A move
/// removes each source file only after its copy is complete, and leaves
/// source files that were already at the destination in place.
@MainActor
final class BackupModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable, Codable, Sendable {
        case backup
        case move

        var id: String { rawValue }

        var title: String {
            switch self {
            case .backup: return "Back Up"
            case .move: return "Move"
            }
        }
    }

    enum Phase: Equatable {
        case idle
        case scanning
        case scanned
        case running
        case finished
    }

    @Published var mode: Mode = .backup {
        didSet {
            guard mode != oldValue else { return }
            if isBusy {
                mode = oldValue
                return
            }
            if mode == .move {
                secondaryDestination = nil
                secondaryDestinationPath = "/"
                secondaryPlan = nil
            }
            if !isApplyingPreset { activePresetID = nil }
            resetResults()
        }
    }
    @Published var source: StorageLocation = .local {
        didSet {
            guard source != oldValue else { return }
            if !isApplyingPreset {
                activePresetID = nil
                selection.removeAll()
            }
            resetResults()
        }
    }
    @Published private(set) var selection: [RemoteItem] = []
    @Published private(set) var destination: StorageLocation?
    @Published private(set) var destinationPath = "/"
    @Published private(set) var secondaryDestination: StorageLocation?
    @Published private(set) var secondaryDestinationPath = "/"
    @Published var activePresetID: UUID?

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scanStatus = ""
    @Published private(set) var plan: BackupPlan?
    @Published private(set) var secondaryPlan: BackupPlan?
    @Published private(set) var progress = BackupProgress()
    @Published private(set) var result: BackupResult?
    /// The mode of the run in progress or last finished.
    @Published private(set) var runningMode: Mode = .backup
    @Published var errorText: String?
    @Published var verifyCopies = UserDefaults.standard.bool(forKey: "backup.verifyCopies") {
        didSet { UserDefaults.standard.set(verifyCopies, forKey: "backup.verifyCopies") }
    }
    @Published var syncMode: BackupSyncMode = BackupSyncMode(
        rawValue: UserDefaults.standard.string(forKey: "backup.syncMode") ?? ""
    ) ?? .missingOnly {
        didSet {
            guard syncMode != oldValue else { return }
            if isBusy {
                syncMode = oldValue
                return
            }
            UserDefaults.standard.set(syncMode.rawValue, forKey: "backup.syncMode")
            resetResults()
        }
    }
    @Published private(set) var verifiedFiles = 0

    private var scanTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var knownFolders: Set<String> = []
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var isApplyingPreset = false
    private var lastThroughputSampleDate: Date?
    private var lastThroughputSampleBytes: Int64 = 0

    var isBusy: Bool { phase == .scanning || phase == .running }

    var canScan: Bool { !isBusy && !selection.isEmpty && destination != nil }

    var sourceRootPath: String { Self.rootPath(of: source) }

    var destinationDisplayPath: String {
        guard let destination else { return "" }
        return Self.displayPath(destinationPath, in: destination)
    }

    var secondaryDestinationDisplayPath: String {
        guard let secondaryDestination else { return "" }
        return Self.displayPath(secondaryDestinationPath, in: secondaryDestination)
    }

    var totalPlannedTransferFiles: Int {
        (plan?.files.count ?? 0) + (secondaryPlan?.files.count ?? 0)
    }

    var totalPlannedTransferBytes: Int64 {
        (plan?.totalBytes ?? 0) + (secondaryPlan?.totalBytes ?? 0)
    }

    /// Short status for the app-wide banner.
    var bannerText: String? {
        switch phase {
        case .scanning:
            return "Scanning for files to back up"
        case .running:
            let verb = runningMode == .move ? "Moving" : "Backing up"
            return "\(verb) \(min(progress.completedFiles + 1, progress.totalFiles)) of \(progress.totalFiles) files"
        default:
            return nil
        }
    }

    // MARK: Selection

    func isSelected(_ item: RemoteItem) -> Bool {
        selection.contains { $0.path == item.path }
    }

    /// True when a selected folder already includes the item.
    func isCovered(_ item: RemoteItem) -> Bool {
        selection.contains { $0.isDirectory && Self.isDescendant(item.path, of: $0.path) }
    }

    func toggle(_ item: RemoteItem) {
        guard !isBusy else { return }
        if let index = selection.firstIndex(where: { $0.path == item.path }) {
            selection.remove(at: index)
        } else if !isCovered(item) {
            if item.isDirectory {
                selection.removeAll { Self.isDescendant($0.path, of: item.path) }
            }
            selection.append(item)
        }
        resetResults()
    }

    func select(_ items: [RemoteItem]) {
        guard !isBusy else { return }
        for item in items where !isSelected(item) && !isCovered(item) {
            if item.isDirectory {
                selection.removeAll { Self.isDescendant($0.path, of: item.path) }
            }
            selection.append(item)
        }
        resetResults()
    }

    func deselect(_ items: [RemoteItem]) {
        guard !isBusy else { return }
        let paths = Set(items.map(\.path))
        selection.removeAll { paths.contains($0.path) }
        resetResults()
    }

    func removeSelection(at offsets: IndexSet) {
        guard !isBusy else { return }
        for index in offsets.sorted(by: >) where selection.indices.contains(index) {
            selection.remove(at: index)
        }
        resetResults()
    }

    func setDestination(_ location: StorageLocation, path: String) {
        guard !isBusy else { return }
        if !isApplyingPreset { activePresetID = nil }
        destination = location
        destinationPath = path
        resetResults()
    }

    func setSecondaryDestination(_ location: StorageLocation, path: String) {
        guard !isBusy, mode == .backup else { return }
        if !isApplyingPreset { activePresetID = nil }
        secondaryDestination = location
        secondaryDestinationPath = path
        resetResults()
    }

    func clearSecondaryDestination() {
        guard !isBusy else { return }
        if !isApplyingPreset { activePresetID = nil }
        secondaryDestination = nil
        secondaryDestinationPath = "/"
        secondaryPlan = nil
        resetResults()
    }

    func applyPreset(_ preset: BackupPreset,
                     drives: [ExternalDrive],
                     servers: [ServerProfile]) throws {
        guard !isBusy else { return }
        guard let resolvedSource = preset.source.resolve(drives: drives, servers: servers) else {
            throw RemoteError.connection("The preset's source “\(preset.source.fallbackTitle)” is not available. Reconnect or edit it first.")
        }
        guard let resolvedDestination = preset.destination.resolve(drives: drives, servers: servers) else {
            throw RemoteError.connection("The preset's destination “\(preset.destination.fallbackTitle)” is not available. Reconnect or edit it first.")
        }
        let resolvedSecondary: StorageLocation?
        if preset.mode == .backup, let secondaryRef = preset.secondaryDestination {
            guard let resolved = secondaryRef.resolve(drives: drives, servers: servers) else {
                throw RemoteError.connection("The preset's secondary destination “\(secondaryRef.fallbackTitle)” is not available. Reconnect or edit it first.")
            }
            resolvedSecondary = resolved
        } else {
            resolvedSecondary = nil
        }

        isApplyingPreset = true
        defer { isApplyingPreset = false }

        mode = preset.mode
        source = resolvedSource
        selection = preset.selection.map(\.remoteItem)
        destination = resolvedDestination
        destinationPath = preset.destinationPath
        secondaryDestination = resolvedSecondary
        secondaryDestinationPath = resolvedSecondary == nil ? "/" : (preset.secondaryDestinationPath ?? "/")
        verifyCopies = preset.verifyCopies
        syncMode = preset.syncMode
        activePresetID = preset.id
        resetResults()
    }

    func makePreset(named name: String, existingID: UUID? = nil) -> BackupPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let destination, !selection.isEmpty else { return nil }
        let secRef = mode == .backup ? secondaryDestination.map { StorageLocationRef($0) } : nil
        let secPath = mode == .backup && secondaryDestination != nil ? secondaryDestinationPath : nil
        return BackupPreset(
            id: existingID ?? UUID(),
            name: trimmed,
            mode: mode,
            source: StorageLocationRef(source),
            selection: selection.map { BackupPresetItem(name: $0.name, path: $0.path, isDirectory: $0.isDirectory) },
            destination: StorageLocationRef(destination),
            destinationPath: destinationPath,
            secondaryDestination: secRef,
            secondaryDestinationPath: secPath,
            verifyCopies: verifyCopies,
            syncMode: syncMode
        )
    }

    /// Where a selected item sits, for display.
    func displayParent(of item: RemoteItem) -> String {
        let parent = RemotePath.parent(of: Self.displayPath(item.path, in: source))
        return parent == "/" ? source.title : source.title + parent
    }

    nonisolated static func shouldTransfer(source: BackupEntry,
                                           destination: BackupEntry?,
                                           syncMode: BackupSyncMode) -> (transfer: Bool, isUpdate: Bool) {
        guard let destination else { return (true, false) }
        switch syncMode {
        case .missingOnly:
            return (false, false)
        case .updateSidecars:
            guard BackupSyncMode.isSidecar(filename: source.name) else {
                return (false, false)
            }
        case .updateModified:
            break
        }
        if source.size != destination.size {
            return (true, true)
        }
        if let sourceModified = source.modified,
           let destinationModified = destination.modified,
           sourceModified.timeIntervalSince(destinationModified) > 2.0 {
            return (true, true)
        }
        return (false, false)
    }

    // MARK: Scan

    func scan() {
        guard canScan, let destination else { return }
        if let problem = validationProblem(destination: destination, path: destinationPath) {
            errorText = problem
            return
        }
        let sec = mode == .backup ? secondaryDestination : nil
        let secPath = mode == .backup ? secondaryDestinationPath : "/"
        if let sec {
            if let problem = validationProblem(destination: sec, path: secPath) {
                errorText = problem
                return
            }
            if destination == sec,
               Self.normalizedPath(destinationPath, in: destination) == Self.normalizedPath(secPath, in: sec) {
                errorText = "Primary and secondary destinations point to the same folder. Choose two different destinations."
                return
            }
        }
        plan = nil
        secondaryPlan = nil
        result = nil
        phase = .scanning
        scanStatus = "Starting…"
        AppDiagnostics.record("backup.scan_started mode=\(mode.rawValue) sync=\(syncMode.rawValue) source=\(Self.kind(source)) destination=\(Self.kind(destination)) secondary=\(sec.map { Self.kind($0) } ?? "none") items=\(selection.count)")
        scanTask = Task {
            await runScan(
                destination: destination,
                primaryPath: destinationPath,
                secondaryDestination: sec,
                secondaryPath: secPath
            )
        }
    }

    private func runScan(destination: StorageLocation,
                         primaryPath: String,
                         secondaryDestination: StorageLocation?,
                         secondaryPath: String) async {
        let source = self.source
        let items = self.selection
        let currentSyncMode = self.syncMode
        let sourceHeld = acquire(source)
        defer {
            if sourceHeld { release(source) }
        }

        do {
            try await connect(source)
            let sourceCache = BackupSourceCache()
            scanStatus = secondaryDestination == nil ? "Scanning destination…" : "Scanning primary destination…"
            let primaryPlan = try await scanSingleDestination(
                destination: destination,
                rawDestinationPath: primaryPath,
                source: source,
                items: items,
                currentSyncMode: currentSyncMode,
                sourceCache: sourceCache
            )

            var scannedSecondary: BackupPlan?
            if let secondaryDestination {
                scanStatus = "Scanning secondary destination…"
                scannedSecondary = try await scanSingleDestination(
                    destination: secondaryDestination,
                    rawDestinationPath: secondaryPath,
                    source: source,
                    items: items,
                    currentSyncMode: currentSyncMode,
                    sourceCache: sourceCache
                )
            }

            plan = primaryPlan
            secondaryPlan = scannedSecondary
            phase = .scanned
            let secMissing = scannedSecondary?.files.count ?? 0
            AppDiagnostics.record("backup.scan_finished checked=\(primaryPlan.checkedCount) missing=\(primaryPlan.files.count) secondary_missing=\(secMissing)")
        } catch is CancellationError {
            phase = .idle
            AppDiagnostics.record("backup.scan_cancelled")
        } catch {
            phase = .idle
            errorText = error.localizedDescription
            AppDiagnostics.recordError("backup.scan_failed", error: error)
        }
        scanTask = nil
    }

    private func cachedSourceEntries(_ source: StorageLocation,
                                     path: String,
                                     cache: BackupSourceCache) async throws -> [BackupEntry] {
        if let cached = cache.entriesByPath[path] {
            return cached
        }
        let entries = try await listEntries(source, path: path)
        cache.entriesByPath[path] = entries
        return entries
    }

    private func scanSingleDestination(destination: StorageLocation,
                                       rawDestinationPath: String,
                                       source: StorageLocation,
                                       items: [RemoteItem],
                                       currentSyncMode: BackupSyncMode,
                                       sourceCache: BackupSourceCache) async throws -> BackupPlan {
        let root = Self.normalizedPath(rawDestinationPath, in: destination)
        let destinationHeld = acquire(destination)
        defer {
            if destinationHeld { release(destination) }
        }

        try await connect(destination)

        let accumulator = BackupScanAccumulator()
        let rootEntries = try await listEntries(destination, path: root)
        var rootFiles: [String: BackupEntry] = [:]
        var rootFolders = Set<String>()
        var rootNames = Set<String>()
        for entry in rootEntries {
            rootNames.insert(entry.name)
            if entry.isDirectory {
                rootFolders.insert(entry.name)
            } else {
                rootFiles[entry.name] = entry
            }
        }

        var cachedSourceParents: [String: [String: BackupEntry]] = [:]

        for item in items {
            try Task.checkCancellation()
            if item.isDirectory {
                let existing = rootFolders.contains(item.name)
                try await scanFolder(sourcePath: item.path,
                                     destinationPath: existing ? RemotePath.join(root, item.name) : nil,
                                     folder: [item.name],
                                     source: source,
                                     destination: destination,
                                     syncMode: currentSyncMode,
                                     sourceCache: sourceCache,
                                     into: accumulator)
            } else {
                accumulator.checked += 1
                let parentPath = RemotePath.parent(of: item.path)
                if cachedSourceParents[parentPath] == nil {
                    let parentEntries = (try? await cachedSourceEntries(source, path: parentPath, cache: sourceCache)) ?? []
                    var map: [String: BackupEntry] = [:]
                    for entry in parentEntries where !entry.isDirectory {
                        map[entry.name] = entry
                    }
                    cachedSourceParents[parentPath] = map
                }
                let liveEntry = cachedSourceParents[parentPath]?[item.name]
                let sourceEntry = liveEntry ?? BackupEntry(
                    name: item.name,
                    isDirectory: false,
                    size: item.size,
                    modified: item.modified
                )
                let decision = Self.shouldTransfer(
                    source: sourceEntry,
                    destination: rootFiles[item.name],
                    syncMode: currentSyncMode
                )
                if decision.transfer {
                    accumulator.files.append(BackupFile(sourcePath: item.path,
                                                        name: item.name,
                                                        size: sourceEntry.size,
                                                        folder: [],
                                                        hasStalePartial: rootNames.contains(Self.partialName(for: item.name)),
                                                        isUpdate: decision.isUpdate))
                }
            }
        }

        return BackupPlan(files: accumulator.files,
                          checkedCount: accumulator.checked,
                          existingFolders: accumulator.existingFolders,
                          sourceFolders: accumulator.sourceFolders)
    }

    /// Compares one source folder with its destination counterpart, then
    /// recurses. `destinationPath` is nil when the destination folder does
    /// not exist yet, in which case every file below it is missing.
    private func scanFolder(sourcePath: String,
                            destinationPath: String?,
                            folder: [String],
                            source: StorageLocation,
                            destination: StorageLocation,
                            syncMode: BackupSyncMode,
                            sourceCache: BackupSourceCache,
                            into accumulator: BackupScanAccumulator) async throws {
        try Task.checkCancellation()
        accumulator.sourceFolders.append(BackupSourceFolder(sourcePath: sourcePath, folder: folder))
        let sourceEntries = try await cachedSourceEntries(source, path: sourcePath, cache: sourceCache)
        var destinationFiles: [String: BackupEntry] = [:]
        var destinationFolders = Set<String>()
        var destinationNames = Set<String>()
        if let destinationPath {
            accumulator.existingFolders.insert(folder.joined(separator: "/"))
            for entry in try await listEntries(destination, path: destinationPath) {
                destinationNames.insert(entry.name)
                if entry.isDirectory {
                    destinationFolders.insert(entry.name)
                } else {
                    destinationFiles[entry.name] = entry
                }
            }
        }

        accumulator.folders += 1
        scanStatus = "Checked \(accumulator.checked) files in \(accumulator.folders) folders"

        for entry in sourceEntries where !entry.name.hasPrefix(".") {
            let childPath = RemotePath.join(sourcePath, entry.name)
            if entry.isDirectory {
                let childDestination = destinationFolders.contains(entry.name) ? destinationPath.map { RemotePath.join($0, entry.name) } : nil
                try await scanFolder(sourcePath: childPath,
                                     destinationPath: childDestination,
                                     folder: folder + [entry.name],
                                     source: source,
                                     destination: destination,
                                     syncMode: syncMode,
                                     sourceCache: sourceCache,
                                     into: accumulator)
            } else {
                accumulator.checked += 1
                let decision = Self.shouldTransfer(
                    source: entry,
                    destination: destinationFiles[entry.name],
                    syncMode: syncMode
                )
                if decision.transfer {
                    accumulator.files.append(BackupFile(sourcePath: childPath,
                                                        name: entry.name,
                                                        size: entry.size,
                                                        folder: folder,
                                                        hasStalePartial: destinationNames.contains(Self.partialName(for: entry.name)),
                                                        isUpdate: decision.isUpdate))
                }
            }
        }
    }

    // MARK: Backup

    private var activeManagedJobID: UUID?

    func startBackup() {
        guard phase == .scanned,
              let plan,
              let destination,
              totalPlannedTransferFiles > 0 else { return }
        let mode = self.mode
        let sec = mode == .backup ? secondaryDestination : nil
        let secPlan = mode == .backup ? secondaryPlan : nil
        let secPath = secondaryDestinationPath
        let totalFiles = totalPlannedTransferFiles
        let totalBytes = totalPlannedTransferBytes

        phase = .running
        runningMode = mode
        result = BackupResult()
        verifiedFiles = 0
        lastThroughputSampleDate = nil
        lastThroughputSampleBytes = 0
        progress = BackupProgress(totalFiles: totalFiles, totalBytes: totalBytes, startedAt: Date())
        knownFolders = plan.existingFolders
        AppDiagnostics.record("backup.started mode=\(mode.rawValue) files=\(totalFiles) bytes=\(totalBytes) secondary=\(sec != nil)")

        let usesNetwork = !source.isLocalFilesystem || !destination.isLocalFilesystem || (sec.map { !$0.isLocalFilesystem } ?? false)
        let title = "\(mode.title) (\(totalFiles) file\(totalFiles == 1 ? "" : "s"))"
        let subtitle = "\(source.title) → \(destination.title)"
        let payload = BackgroundJobPayload.transferBackup(
            presetID: activePresetID,
            modeRaw: mode.rawValue,
            summary: subtitle
        )

        activeManagedJobID = JobManager.shared.enqueue(
            kind: .transferBackup,
            title: title,
            subtitle: subtitle,
            totalItems: totalFiles,
            payload: payload,
            requiresNetwork: usesNetwork
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.runBackup(
                primaryPlan: plan,
                primaryDestination: destination,
                primaryPath: self.destinationPath,
                secondaryPlan: secPlan,
                secondaryDestination: sec,
                secondaryPath: secPath,
                mode: mode,
                totalPlannedFiles: totalFiles,
                jobContext: context
            )
        }
    }

    func cancel() {
        scanTask?.cancel()
        runTask?.cancel()
        if let activeManagedJobID {
            self.activeManagedJobID = nil
            JobManager.shared.cancel(jobID: activeManagedJobID)
        }
    }

    func executePresetSynchronously(
        _ preset: BackupPreset,
        jobContext: JobExecutionContext? = nil
    ) async throws -> BackupResult {
        try applyPreset(
            preset,
            drives: ExternalDriveStore.shared.drives,
            servers: ServerStore.shared.profiles
        )
        guard let destination else {
            throw RemoteError.connection("Backup destination is unavailable.")
        }
        let sec = mode == .backup ? secondaryDestination : nil
        let secPath = mode == .backup ? secondaryDestinationPath : "/"
        await runScan(
            destination: destination,
            primaryPath: destinationPath,
            secondaryDestination: sec,
            secondaryPath: secPath
        )
        if let errorText {
            throw RemoteError.protocolError(errorText)
        }
        guard let scannedPlan = plan else {
            return BackupResult()
        }
        let total = totalPlannedTransferFiles
        if total == 0 {
            return BackupResult()
        }
        phase = .running
        runningMode = mode
        result = BackupResult()
        verifiedFiles = 0
        progress = BackupProgress(totalFiles: total, totalBytes: totalPlannedTransferBytes, startedAt: Date())
        knownFolders = scannedPlan.existingFolders
        _ = await runBackup(
            primaryPlan: scannedPlan,
            primaryDestination: destination,
            primaryPath: destinationPath,
            secondaryPlan: secondaryPlan,
            secondaryDestination: sec,
            secondaryPath: secPath,
            mode: mode,
            totalPlannedFiles: total,
            jobContext: jobContext
        )
        return result ?? BackupResult()
    }

    @discardableResult
    private func runBackup(
        primaryPlan: BackupPlan,
        primaryDestination: StorageLocation,
        primaryPath: String,
        secondaryPlan: BackupPlan?,
        secondaryDestination: StorageLocation?,
        secondaryPath: String,
        mode: Mode,
        totalPlannedFiles: Int = 0,
        jobContext: JobExecutionContext? = nil
    ) async -> BackgroundJobOutcome {
        let source = self.source
        let startedAt = Date()
        var outcome = BackupResult()
        if jobContext == nil {
            beginBackgroundWork()
        }
        defer {
            if jobContext == nil {
                endBackgroundWork()
            }
            activeManagedJobID = nil
        }

        var primaryManifestEntries: [OffloadManifestEntry] = []
        var secondaryManifestEntries: [OffloadManifestEntry] = []

        if !primaryPlan.files.isEmpty || mode == .move {
            outcome = await transferLeg(
                files: primaryPlan.files,
                sourceFolders: primaryPlan.sourceFolders,
                existingFolders: primaryPlan.existingFolders,
                source: source,
                destination: primaryDestination,
                rawDestinationPath: primaryPath,
                mode: mode,
                indexOffset: 0,
                totalPlannedFiles: max(totalPlannedFiles, primaryPlan.files.count),
                initialOutcome: outcome,
                jobContext: jobContext,
                manifestEntries: &primaryManifestEntries
            )
        }

        let secondaryWillRun = mode == .backup
            && !outcome.cancelled
            && secondaryDestination != nil
            && secondaryPlan != nil
            && !(secondaryPlan?.files.isEmpty ?? true)

        if secondaryWillRun, let secondaryDestination, let secondaryPlan {
            outcome = await transferLeg(
                files: secondaryPlan.files,
                sourceFolders: secondaryPlan.sourceFolders,
                existingFolders: secondaryPlan.existingFolders,
                source: source,
                destination: secondaryDestination,
                rawDestinationPath: secondaryPath,
                mode: .backup,
                indexOffset: primaryPlan.files.count,
                totalPlannedFiles: max(totalPlannedFiles, primaryPlan.files.count + secondaryPlan.files.count),
                initialOutcome: outcome,
                jobContext: jobContext,
                manifestEntries: &secondaryManifestEntries
            )
        }

        let historyKind: TransferHistoryKind = mode == .move
            ? .move
            : (secondaryDestination != nil ? .dualBackup : .backup)

        var primaryManifestID: UUID? = nil
        var secondaryManifestID: UUID? = nil
        var primarySidecarPath: String? = nil
        var secondarySidecarPath: String? = nil

        if verifyCopies && !primaryManifestEntries.isEmpty {
            let root = Self.normalizedPath(primaryPath, in: primaryDestination)
            let manifest = OffloadManifest(
                transferKind: historyKind,
                sourceTitle: source.title,
                destinationTitle: primaryDestination.title,
                destinationRootPath: root,
                destinationLocationKind: Self.locationKindString(primaryDestination),
                externalDriveID: primaryDestination.drive?.id,
                entries: primaryManifestEntries
            )
            primaryManifestID = manifest.id
            try? OffloadManifestStore.shared.save(manifest)
            let held = acquire(primaryDestination)
            let sidecars = await OffloadManifestStore.writeDestinationSidecars(
                manifest: manifest,
                destination: primaryDestination,
                rootPath: root
            )
            if held { release(primaryDestination) }
            primarySidecarPath = sidecars.mhlPath
        }

        if verifyCopies && !secondaryManifestEntries.isEmpty, let secondaryDestination {
            let root = Self.normalizedPath(secondaryPath, in: secondaryDestination)
            let manifest = OffloadManifest(
                transferKind: historyKind,
                sourceTitle: source.title,
                destinationTitle: secondaryDestination.title,
                destinationRootPath: root,
                destinationLocationKind: Self.locationKindString(secondaryDestination),
                externalDriveID: secondaryDestination.drive?.id,
                entries: secondaryManifestEntries
            )
            secondaryManifestID = manifest.id
            try? OffloadManifestStore.shared.save(manifest)
            let held = acquire(secondaryDestination)
            let sidecars = await OffloadManifestStore.writeDestinationSidecars(
                manifest: manifest,
                destination: secondaryDestination,
                rootPath: root
            )
            if held { release(secondaryDestination) }
            secondarySidecarPath = sidecars.mhlPath
        }

        if let drive = primaryDestination.drive {
            ExternalDriveIndex.shared.invalidate(drive)
        }
        if let secDrive = secondaryDestination?.drive {
            ExternalDriveIndex.shared.invalidate(secDrive)
        }
        if mode == .move, let drive = source.drive {
            ExternalDriveIndex.shared.invalidate(drive)
        }

        result = outcome
        plan = nil
        self.secondaryPlan = nil
        phase = .finished
        runTask = nil

        let activePresetName = activePresetID.flatMap { presetID in
            BackupPresetStore.shared.presets.first(where: { $0.id == presetID })?.name
        }
        if let activePresetID, !outcome.cancelled {
            let verb = mode == .move ? "Moved" : "Copied"
            let summary = "\(verb) \(outcome.copied) file\(outcome.copied == 1 ? "" : "s") (\(outcome.copiedBytes.byteString))"
            BackupPresetStore.shared.recordRun(presetID: activePresetID, summary: summary)
        }

        let errorSummary: String? = outcome.failures.isEmpty
            ? nil
            : outcome.failures.prefix(3).map { "\($0.path): \($0.message)" }.joined(separator: "; ")
        TransferHistoryStore.shared.record(
            TransferHistoryEntry(
                startedAt: startedAt,
                finishedAt: Date(),
                kind: historyKind,
                sourceTitle: source.title,
                destinationTitle: primaryDestination.title,
                secondaryDestinationTitle: secondaryDestination?.title,
                filesTransferred: outcome.copied,
                filesFailed: outcome.failures.count,
                bytesTransferred: outcome.copiedBytes,
                verifiedFiles: outcome.verifiedFiles,
                sha256Verified: verifyCopies && outcome.verifiedFiles > 0,
                cancelled: outcome.cancelled,
                presetName: activePresetName,
                errorSummary: errorSummary,
                primaryManifestID: primaryManifestID,
                secondaryManifestID: secondaryManifestID,
                primaryManifestSidecarPath: primarySidecarPath,
                secondaryManifestSidecarPath: secondarySidecarPath
            )
        )
        AppDiagnostics.record("backup.finished mode=\(mode.rawValue) copied=\(outcome.copied) failed=\(outcome.failures.count) cancelled=\(outcome.cancelled) removed_folders=\(outcome.removedFolders)")

        if jobContext?.taskHandle.isExpired == true {
            return .interrupted
        }
        if outcome.cancelled {
            return .cancelled
        }
        if !outcome.failures.isEmpty {
            return .needsAttention("\(outcome.failures.count) item\(outcome.failures.count == 1 ? "" : "s") failed: \(errorSummary ?? "Check Transfer tab.")")
        }
        let verb = mode == .move ? "Moved" : "Copied"
        return .finished(subtitle: "\(verb) \(outcome.copied) files (\(outcome.copiedBytes.byteString))")
    }

    private static func locationKindString(_ location: StorageLocation) -> String {
        switch location {
        case .local: return "local"
        case .external: return "external"
        case .server: return "server"
        }
    }

    private func transferLeg(
        files: [BackupFile],
        sourceFolders: [BackupSourceFolder],
        existingFolders: Set<String>,
        source: StorageLocation,
        destination: StorageLocation,
        rawDestinationPath: String,
        mode: Mode,
        indexOffset: Int,
        totalPlannedFiles: Int,
        initialOutcome: BackupResult,
        jobContext: JobExecutionContext?,
        manifestEntries: inout [OffloadManifestEntry]
    ) async -> BackupResult {
        var outcome = initialOutcome
        let root = Self.normalizedPath(rawDestinationPath, in: destination)
        let sourceHeld = acquire(source)
        let destinationHeld = acquire(destination)
        defer {
            if sourceHeld { release(source) }
            if destinationHeld { release(destination) }
        }

        knownFolders = existingFolders
        do {
            try await connect(source)
            try await connect(destination)
            let rootURL: URL? = try destination.isLocalFilesystem ? LocalStore.localURL(path: root, in: destination) : nil
            let legUsesNetwork = !source.isLocalFilesystem || !destination.isLocalFilesystem

            for (localIndex, file) in files.enumerated() {
                if Task.isCancelled || jobContext?.taskHandle.isCancelled == true {
                    outcome.cancelled = true
                    break
                }
                if let jobContext {
                    do {
                        try await jobContext.waitIfPaused(legUsesNetwork)
                    } catch {
                        outcome.cancelled = true
                        break
                    }
                }
                let globalIndex = indexOffset + localIndex
                progress.currentIndex = globalIndex
                progress.currentName = file.name
                progress.currentSize = file.size
                progress.currentFraction = 0
                await jobContext?.updateProgress(
                    Double(globalIndex) / Double(max(totalPlannedFiles, 1)),
                    globalIndex,
                    totalPlannedFiles,
                    "\(file.name) (\(globalIndex + 1)/\(max(totalPlannedFiles, 1)))",
                    nil,
                    nil
                )
                do {
                    let manifestEntry: OffloadManifestEntry?
                    switch mode {
                    case .backup:
                        manifestEntry = try await copy(
                            file,
                            index: globalIndex,
                            source: source,
                            destination: destination,
                            root: root,
                            rootURL: rootURL
                        )
                    case .move:
                        manifestEntry = try await move(
                            file,
                            index: globalIndex,
                            source: source,
                            destination: destination,
                            root: root,
                            rootURL: rootURL
                        )
                    }
                    if let manifestEntry {
                        manifestEntries.append(manifestEntry)
                    }
                    outcome.verifiedFiles = verifiedFiles
                    outcome.copied += 1
                    outcome.copiedBytes += file.size
                } catch let error as SourceNotRemovedError {
                    outcome.verifiedFiles = verifiedFiles
                    outcome.copied += 1
                    outcome.copiedBytes += file.size
                    outcome.failures.append(BackupFailure(path: file.relativePath, message: error.localizedDescription))
                    AppDiagnostics.recordError("move.source_not_removed", error: error.underlying)
                } catch is CancellationError {
                    outcome.cancelled = true
                    break
                } catch {
                    outcome.failures.append(BackupFailure(path: file.relativePath, message: error.localizedDescription))
                    AppDiagnostics.recordError("backup.file_failed", error: error)
                }
                progress.completedFiles = globalIndex + 1
                progress.completedBytes += file.size
                progress.currentFraction = 0
                progress.recordThroughputSample(
                    at: Date(),
                    lastSampleDate: &lastThroughputSampleDate,
                    lastSampleBytes: &lastThroughputSampleBytes
                )
                result = outcome
            }

            if mode == .move && !outcome.cancelled {
                outcome.removedFolders = await finishMovedFolders(sourceFolders, source: source,
                                                                  destination: destination,
                                                                  root: root, rootURL: rootURL)
            }
        } catch {
            outcome.failures.append(BackupFailure(path: destination.title, message: error.localizedDescription))
            AppDiagnostics.recordError("backup.failed", error: error)
        }
        return outcome
    }

    /// Moves one file. Within one device or server it is a rename; across
    /// devices the file is copied first and the original is removed only
    /// once the copy is complete.
    private func move(_ file: BackupFile, index: Int, source: StorageLocation, destination: StorageLocation,
                      root: String, rootURL: URL?) async throws -> OffloadManifestEntry? {
        if source == destination,
           try await renameWithinLocation(file, location: source, root: root, rootURL: rootURL) {
            progress.currentFraction = 1
            return nil
        }
        let manifestEntry = try await copy(file, index: index, source: source, destination: destination, root: root, rootURL: rootURL)
        do {
            try await removeSourceFile(file, source: source)
        } catch {
            throw SourceNotRemovedError(underlying: error)
        }
        return manifestEntry
    }

    /// Returns false when the server cannot rename across the two paths (for
    /// example between SMB shares), so the caller copies instead.
    private func renameWithinLocation(_ file: BackupFile, location: StorageLocation,
                                      root: String, rootURL: URL?) async throws -> Bool {
        switch location {
        case .local, .external:
            guard let rootURL else { return false }
            let sourceURL = try LocalStore.localURL(path: file.sourcePath, in: location)
            let folderURL = file.folder.reduce(rootURL) { $0.appendingPathComponent($1, isDirectory: true) }
            let finalURL = folderURL.appendingPathComponent(file.name)
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: sourceURL, to: finalURL)
            }.value
            return true
        case .server(let profile):
            let server = provider(profile)
            let folderPath = try await ensureRemoteFolder(file.folder, root: root, provider: server)
            do {
                try await server.move(from: file.sourcePath, to: RemotePath.join(folderPath, file.name))
                return true
            } catch {
                AppDiagnostics.recordError("move.rename_failed", error: error)
                return false
            }
        }
    }

    private func removeSourceFile(_ file: BackupFile, source: StorageLocation) async throws {
        switch source {
        case .local, .external:
            let url = try LocalStore.localURL(path: file.sourcePath, in: source)
            try await Task.detached(priority: .utility) {
                try FileManager.default.removeItem(at: url)
            }.value
        case .server(let profile):
            try await provider(profile).remove(path: file.sourcePath, isDirectory: false)
        }
    }

    /// After a move, recreates the moved folders at the destination (so empty
    /// folders survive) and then removes source folders the move left empty,
    /// deepest first. Folders that still hold files are kept.
    private func finishMovedFolders(_ folders: [BackupSourceFolder], source: StorageLocation,
                                    destination: StorageLocation, root: String, rootURL: URL?) async -> Int {
        for folder in folders {
            do {
                if let rootURL {
                    let url = folder.folder.reduce(rootURL) { $0.appendingPathComponent($1, isDirectory: true) }
                    try await Task.detached(priority: .utility) {
                        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    }.value
                } else if case .server(let profile) = destination {
                    _ = try await ensureRemoteFolder(folder.folder, root: root, provider: provider(profile))
                }
            } catch {
                AppDiagnostics.recordError("move.create_folder_failed", error: error)
            }
        }

        var removed = 0
        for folder in folders.reversed() where Self.isRemovableFolder(folder.sourcePath, in: source) {
            do {
                if try await removeFolderIfEmpty(folder.sourcePath, in: source) {
                    removed += 1
                }
            } catch {
                AppDiagnostics.recordError("move.remove_folder_failed", error: error)
            }
        }
        return removed
    }

    private func removeFolderIfEmpty(_ path: String, in location: StorageLocation) async throws -> Bool {
        switch location {
        case .local, .external:
            let url = try LocalStore.localURL(path: path, in: location)
            return try await Task.detached(priority: .utility) {
                try Self.removeDirectoryIfEmpty(url)
            }.value
        case .server(let profile):
            let server = provider(profile)
            guard try await server.list(path: path).isEmpty else { return false }
            try await server.remove(path: path, isDirectory: true)
            return true
        }
    }

    /// Never removes a location's top folder or an SMB share.
    private static func isRemovableFolder(_ path: String, in location: StorageLocation) -> Bool {
        guard !path.isEmpty, path != "/" else { return false }
        switch location {
        case .local:
            return path != LocalStore.root.path
        case .external:
            return true
        case .server(let profile):
            if path == profile.basePath { return false }
            if profile.kind == .smb && RemotePath.parent(of: path) == "/" { return false }
            return true
        }
    }

    private func copy(_ file: BackupFile, index: Int, source: StorageLocation, destination: StorageLocation,
                      root: String, rootURL: URL?) async throws -> OffloadManifestEntry? {
        let partialName = Self.partialName(for: file.name)

        if let rootURL {
            // Destination is this device or an external drive.
            let folderURL = file.folder.reduce(rootURL) { $0.appendingPathComponent($1, isDirectory: true) }
            let finalURL = folderURL.appendingPathComponent(file.name)
            let partialURL = folderURL.appendingPathComponent(partialName)
            try await Task.detached(priority: .userInitiated) {
                try Self.prepareFilesystemTarget(folder: folderURL, partial: partialURL)
            }.value

            let replaceExisting = file.isUpdate
            switch source {
            case .local, .external:
                let sourceURL = try LocalStore.localURL(path: file.sourcePath, in: source)
                try await Task.detached(priority: .userInitiated) {
                    try Self.copyFilesystem(from: sourceURL, to: finalURL, via: partialURL, replaceExisting: replaceExisting)
                }.value
            case .server(let profile):
                do {
                    try await provider(profile).download(path: file.sourcePath, to: partialURL,
                                                         progress: progressHandler(index: index))
                    try await Task.detached(priority: .userInitiated) {
                        if replaceExisting && FileManager.default.fileExists(atPath: finalURL.path) {
                            _ = try FileManager.default.replaceItemAt(finalURL, withItemAt: partialURL)
                        } else {
                            try FileManager.default.moveItem(at: partialURL, to: finalURL)
                        }
                    }.value
                } catch {
                    try? FileManager.default.removeItem(at: partialURL)
                    throw error
                }
            }
            if verifyCopies {
                do {
                    let verifiedHash = try await verifyCopy(sourcePath: file.sourcePath, source: source,
                                                            destinationPath: finalURL.path, destination: destination)
                    verifiedFiles += 1
                    let modDate = (try? finalURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                    return OffloadManifestEntry(
                        relativePath: file.relativePath,
                        sizeBytes: file.size,
                        sha256: verifiedHash.lowercased(),
                        fileModificationDate: modDate,
                        hashDate: Date()
                    )
                } catch let verificationError {
                    do {
                        try FileManager.default.removeItem(at: finalURL)
                    } catch let cleanupError {
                        throw RemoteError.protocolError("\(verificationError.localizedDescription) Could not remove the unverified destination copy: \(cleanupError.localizedDescription)")
                    }
                    throw verificationError
                }
            }
            return nil
        }

        // Destination is a server.
        guard case .server(let destinationProfile) = destination else { return nil }
        let destinationProvider = provider(destinationProfile)
        let folderPath = try await ensureRemoteFolder(file.folder, root: root, provider: destinationProvider)
        let partialPath = RemotePath.join(folderPath, partialName)
        let finalPath = RemotePath.join(folderPath, file.name)
        if !destinationProvider.supportsResumableUpload && file.hasStalePartial {
            try? await destinationProvider.remove(path: partialPath, isDirectory: false)
        }

        var downloadedSourceTemp: URL?
        defer {
            if let downloadedSourceTemp {
                try? FileManager.default.removeItem(at: downloadedSourceTemp)
            }
        }
        do {
            switch source {
            case .local, .external:
                let sourceURL = try LocalStore.localURL(path: file.sourcePath, in: source)
                try await RemoteUploadResumer.uploadResumingIfPossible(
                    localURL: sourceURL,
                    to: partialPath,
                    provider: destinationProvider,
                    progress: progressHandler(index: index)
                )
            case .server(let sourceProfile):
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent("backup-\(UUID().uuidString)")
                downloadedSourceTemp = temporary
                try await provider(sourceProfile).download(path: file.sourcePath, to: temporary,
                                                           progress: progressHandler(index: index, offset: 0, scale: 0.5))
                try await RemoteUploadResumer.uploadResumingIfPossible(
                    localURL: temporary,
                    to: partialPath,
                    provider: destinationProvider,
                    progress: progressHandler(index: index, offset: 0.5, scale: 0.5)
                )
            }
            do {
                try await destinationProvider.rename(from: partialPath, to: finalPath)
            } catch {
                if file.isUpdate {
                    try? await destinationProvider.remove(path: finalPath, isDirectory: false)
                    try await destinationProvider.rename(from: partialPath, to: finalPath)
                } else {
                    throw error
                }
            }
            if verifyCopies {
                do {
                    let verifiedHash = try await verifyCopy(sourcePath: file.sourcePath, source: source,
                                                            destinationPath: finalPath, destination: destination,
                                                            knownSourceURL: downloadedSourceTemp)
                    verifiedFiles += 1
                    return OffloadManifestEntry(
                        relativePath: file.relativePath,
                        sizeBytes: file.size,
                        sha256: verifiedHash.lowercased(),
                        fileModificationDate: nil,
                        hashDate: Date()
                    )
                } catch let verificationError {
                    do {
                        try await destinationProvider.remove(path: finalPath, isDirectory: false)
                    } catch let cleanupError {
                        throw RemoteError.protocolError("\(verificationError.localizedDescription) Could not remove the unverified destination copy: \(cleanupError.localizedDescription)")
                    }
                    throw verificationError
                }
            }
            return nil
        } catch {
            if !destinationProvider.supportsResumableUpload {
                try? await destinationProvider.remove(path: partialPath, isDirectory: false)
            }
            throw error
        }
    }

    private func verifyCopy(sourcePath: String, source: StorageLocation,
                            destinationPath: String, destination: StorageLocation,
                            knownSourceURL: URL? = nil) async throws -> String {
        let sourceURL: URL
        let removeSourceURL: Bool
        if let knownSourceURL {
            sourceURL = knownSourceURL
            removeSourceURL = false
        } else {
            (sourceURL, removeSourceURL) = try await verificationURL(path: sourcePath, in: source)
        }
        defer { if removeSourceURL { try? FileManager.default.removeItem(at: sourceURL) } }
        let (destinationURL, removeDestinationURL) = try await verificationURL(path: destinationPath, in: destination)
        defer { if removeDestinationURL { try? FileManager.default.removeItem(at: destinationURL) } }

        let (sourceHash, destinationHash) = try await Task.detached(priority: .utility) {
            (try Self.sha256(of: sourceURL), try Self.sha256(of: destinationURL))
        }.value
        guard sourceHash == destinationHash else {
            throw RemoteError.protocolError("SHA-256 verification failed for \(RemotePath.lastComponent(sourcePath)).")
        }
        return sourceHash
    }

    private func verificationURL(path: String, in location: StorageLocation) async throws -> (URL, Bool) {
        switch location {
        case .local, .external:
            return (try LocalStore.localURL(path: path, in: location), false)
        case .server(let profile):
            let temporary = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-verify-\(UUID().uuidString)")
            do {
                try await provider(profile).download(path: path, to: temporary) { _ in }
                return (temporary, true)
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                throw error
            }
        }
    }

    nonisolated private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Creates the destination folders a file needs on a server, skipping
    /// folders the scan found or that were already created this run.
    private func ensureRemoteFolder(_ folder: [String], root: String, provider: RemoteProvider) async throws -> String {
        var key = ""
        var path = root
        for component in folder {
            key = key.isEmpty ? component : key + "/" + component
            path = RemotePath.join(path, component)
            guard !knownFolders.contains(key) else { continue }
            do {
                try await provider.createDirectory(path: path)
            } catch {
                // It may already exist; the upload reports a real failure.
                AppDiagnostics.recordError("backup.create_folder_failed", error: error)
            }
            knownFolders.insert(key)
        }
        return path
    }

    private func progressHandler(index: Int, offset: Double = 0, scale: Double = 1) -> @Sendable (Double) -> Void {
        let throttle = ProgressThrottle()
        return { [weak self] value in
            let scaled = min(1, offset + value * scale)
            guard throttle.shouldEmit(scaled) else { return }
            Task { @MainActor in
                guard let self, self.phase == .running, self.progress.currentIndex == index else { return }
                self.progress.currentFraction = scaled
                self.progress.recordThroughputSample(
                    at: Date(),
                    lastSampleDate: &self.lastThroughputSampleDate,
                    lastSampleBytes: &self.lastThroughputSampleBytes
                )
            }
        }
    }

    // MARK: Helpers

    private func resetResults() {
        guard !isBusy else { return }
        plan = nil
        secondaryPlan = nil
        result = nil
        phase = .idle
    }

    private func validationProblem(destination: StorageLocation, path: String) -> String? {
        var names = Set<String>()
        for item in selection {
            if !names.insert(item.name).inserted {
                return "Two selected items are named “\(item.name)”, and both would be backed up to the same place. Back them up separately or rename one."
            }
        }
        if case .server(let profile) = destination, profile.kind == .smb,
           RemotePath.lastComponent(path).isEmpty {
            return "Choose a shared folder on \(profile.displayName) to back up to."
        }
        if source == destination {
            let root = Self.normalizedPath(path, in: destination)
            for item in selection where item.isDirectory {
                if root == item.path || Self.isDescendant(root, of: item.path) {
                    return "The destination is inside “\(item.name)”, which is being \(mode == .move ? "moved" : "backed up"). Choose a folder outside it."
                }
            }
            if mode == .move {
                for item in selection where RemotePath.parent(of: item.path) == root {
                    return "“\(item.name)” is already in that folder. Choose a different destination."
                }
            }
        }
        return nil
    }

    private func listEntries(_ location: StorageLocation, path: String) async throws -> [BackupEntry] {
        switch location {
        case .local, .external:
            let url = try LocalStore.localURL(path: path, in: location)
            return try await Task.detached(priority: .userInitiated) {
                try Self.listFilesystem(url)
            }.value
        case .server(let profile):
            return try await provider(profile).list(path: path).map {
                BackupEntry(name: $0.name, isDirectory: $0.isDirectory, size: $0.size, modified: $0.modified)
            }
        }
    }

    private func connect(_ location: StorageLocation) async throws {
        guard case .server(let profile) = location else { return }
        try await provider(profile).connect()
    }

    private func provider(_ profile: ServerProfile) -> RemoteProvider {
        ServerStore.shared.provider(for: profile)
    }

    /// Holds security-scoped access open for an external drive.
    private func acquire(_ location: StorageLocation) -> Bool {
        guard case .external(let drive) = location else { return false }
        return (try? ExternalDriveStore.shared.beginAccess(drive)) != nil
    }

    private func release(_ location: StorageLocation) {
        guard case .external(let drive) = location else { return }
        ExternalDriveStore.shared.endAccess(drive)
    }

    /// Keeps the screen awake and asks for extra time if the app is
    /// backgrounded, since iOS suspends apps that leave the foreground.
    private func beginBackgroundWork() {
        UIApplication.shared.isIdleTimerDisabled = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "PhotoForge backup") { [weak self] in
            self?.endBackgroundWork()
        }
    }

    private func endBackgroundWork() {
        UIApplication.shared.isIdleTimerDisabled = false
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    static func rootPath(of location: StorageLocation) -> String {
        switch location {
        case .local, .external:
            return "/"
        case .server(let profile):
            return profile.basePath.isEmpty ? "/" : profile.basePath
        }
    }

    /// Paths for this device are absolute, except "/" for the app's own root.
    private static func normalizedPath(_ path: String, in location: StorageLocation) -> String {
        if case .local = location, path == "/" || path.isEmpty {
            return LocalStore.root.path
        }
        return path
    }

    static func displayPath(_ path: String, in location: StorageLocation) -> String {
        if case .local = location {
            let rootPath = LocalStore.root.path
            if path.hasPrefix(rootPath) {
                let relative = String(path.dropFirst(rootPath.count))
                return relative.isEmpty ? "/" : relative
            }
        }
        return path.isEmpty ? "/" : path
    }

    private static func isDescendant(_ path: String, of ancestor: String) -> Bool {
        let prefix = ancestor.hasSuffix("/") ? ancestor : ancestor + "/"
        return path.hasPrefix(prefix)
    }

    private static func partialName(for name: String) -> String {
        ".\(name).photoforge-partial"
    }

    private static func kind(_ location: StorageLocation) -> String {
        switch location {
        case .local: return "local"
        case .external: return "external"
        case .server(let profile): return profile.kind.rawValue
        }
    }

    nonisolated private static func listFilesystem(_ directory: URL) throws -> [BackupEntry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = try FileManager.default.contentsOfDirectory(at: directory,
                                                                   includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])
        return contents.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return BackupEntry(name: url.lastPathComponent,
                               isDirectory: values?.isDirectory ?? false,
                               size: Int64(values?.fileSize ?? 0),
                               modified: values?.contentModificationDate)
        }
    }

    nonisolated private static func prepareFilesystemTarget(folder: URL, partial: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: partial)
    }

    nonisolated private static func removeDirectoryIfEmpty(_ url: URL) throws -> Bool {
        guard try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty else { return false }
        try FileManager.default.removeItem(at: url)
        return true
    }

    nonisolated private static func copyFilesystem(from source: URL,
                                                   to final: URL,
                                                   via partial: URL,
                                                   replaceExisting: Bool = false) throws {
        do {
            try FileManager.default.copyItem(at: source, to: partial)
            if replaceExisting && FileManager.default.fileExists(atPath: final.path) {
                _ = try FileManager.default.replaceItemAt(final, withItemAt: partial)
            } else {
                try FileManager.default.moveItem(at: partial, to: final)
            }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
}
