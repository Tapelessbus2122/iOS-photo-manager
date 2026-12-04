import Foundation
import UIKit
import CryptoKit

/// A file that is in the backup source but not at the destination.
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

    var relativePath: String { (folder + [name]).joined(separator: "/") }
}

/// The result of comparing the source selection with the destination.
struct BackupPlan {
    /// Files missing at the destination, in source order.
    var files: [BackupFile]
    /// How many source files were compared.
    var checkedCount: Int
    /// Destination folders (relative, "/"-joined) that already exist.
    var existingFolders: Set<String>
    /// Every source folder the scan walked, parents before children.
    var sourceFolders: [BackupSourceFolder]

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    /// Source files that are already at the destination.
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

    var fraction: Double {
        guard totalBytes > 0 else {
            return totalFiles > 0 ? Double(completedFiles) / Double(totalFiles) : 0
        }
        let done = Double(completedBytes) + Double(currentSize) * currentFraction
        return min(1, done / Double(totalBytes))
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
private struct BackupEntry: Sendable {
    let name: String
    let isDirectory: Bool
    let size: Int64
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
    enum Mode: String, CaseIterable, Identifiable {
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
            resetResults()
        }
    }
    @Published var source: StorageLocation = .local {
        didSet {
            guard source != oldValue else { return }
            selection.removeAll()
            resetResults()
        }
    }
    @Published private(set) var selection: [RemoteItem] = []
    @Published private(set) var destination: StorageLocation?
    @Published private(set) var destinationPath = "/"

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scanStatus = ""
    @Published private(set) var plan: BackupPlan?
    @Published private(set) var progress = BackupProgress()
    @Published private(set) var result: BackupResult?
    /// The mode of the run in progress or last finished.
    @Published private(set) var runningMode: Mode = .backup
    @Published var errorText: String?
    @Published var verifyCopies = UserDefaults.standard.bool(forKey: "backup.verifyCopies") {
        didSet { UserDefaults.standard.set(verifyCopies, forKey: "backup.verifyCopies") }
    }
    @Published private(set) var verifiedFiles = 0

    private var scanTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var knownFolders: Set<String> = []
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var isBusy: Bool { phase == .scanning || phase == .running }

    var canScan: Bool { !isBusy && !selection.isEmpty && destination != nil }

    var sourceRootPath: String { Self.rootPath(of: source) }

    var destinationDisplayPath: String {
        guard let destination else { return "" }
        return Self.displayPath(destinationPath, in: destination)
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
        destination = location
        destinationPath = path
        resetResults()
    }

    /// Where a selected item sits, for display.
    func displayParent(of item: RemoteItem) -> String {
        let parent = RemotePath.parent(of: Self.displayPath(item.path, in: source))
        return parent == "/" ? source.title : source.title + parent
    }

    // MARK: Scan

    func scan() {
        guard canScan, let destination else { return }
        if let problem = validationProblem(destination: destination) {
            errorText = problem
            return
        }
        plan = nil
        result = nil
        phase = .scanning
        scanStatus = "Starting…"
        AppDiagnostics.record("backup.scan_started mode=\(mode.rawValue) source=\(Self.kind(source)) destination=\(Self.kind(destination)) items=\(selection.count)")
        scanTask = Task { await runScan(destination: destination) }
    }

    private func runScan(destination: StorageLocation) async {
        let source = self.source
        let items = self.selection
        let root = Self.normalizedPath(destinationPath, in: destination)
        let sourceHeld = acquire(source)
        let destinationHeld = acquire(destination)
        defer {
            if sourceHeld { release(source) }
            if destinationHeld { release(destination) }
        }

        do {
            try await connect(source)
            try await connect(destination)

            let accumulator = BackupScanAccumulator()
            let rootEntries = try await listEntries(destination, path: root)
            let rootFiles = Set(rootEntries.filter { !$0.isDirectory }.map(\.name))
            let rootFolders = Set(rootEntries.filter(\.isDirectory).map(\.name))
            let rootNames = Set(rootEntries.map(\.name))

            for item in items {
                try Task.checkCancellation()
                if item.isDirectory {
                    let existing = rootFolders.contains(item.name)
                    try await scanFolder(sourcePath: item.path,
                                         destinationPath: existing ? RemotePath.join(root, item.name) : nil,
                                         folder: [item.name],
                                         source: source,
                                         destination: destination,
                                         into: accumulator)
                } else {
                    accumulator.checked += 1
                    if !rootFiles.contains(item.name) {
                        accumulator.files.append(BackupFile(sourcePath: item.path,
                                                            name: item.name,
                                                            size: item.size,
                                                            folder: [],
                                                            hasStalePartial: rootNames.contains(Self.partialName(for: item.name))))
                    }
                }
            }

            plan = BackupPlan(files: accumulator.files,
                              checkedCount: accumulator.checked,
                              existingFolders: accumulator.existingFolders,
                              sourceFolders: accumulator.sourceFolders)
            phase = .scanned
            AppDiagnostics.record("backup.scan_finished checked=\(accumulator.checked) missing=\(accumulator.files.count)")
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

    /// Compares one source folder with its destination counterpart, then
    /// recurses. `destinationPath` is nil when the destination folder does
    /// not exist yet, in which case every file below it is missing.
    private func scanFolder(sourcePath: String,
                            destinationPath: String?,
                            folder: [String],
                            source: StorageLocation,
                            destination: StorageLocation,
                            into accumulator: BackupScanAccumulator) async throws {
        try Task.checkCancellation()
        accumulator.sourceFolders.append(BackupSourceFolder(sourcePath: sourcePath, folder: folder))
        let sourceEntries = try await listEntries(source, path: sourcePath)
        var destinationFiles = Set<String>()
        var destinationFolders = Set<String>()
        var destinationNames = Set<String>()
        if let destinationPath {
            accumulator.existingFolders.insert(folder.joined(separator: "/"))
            for entry in try await listEntries(destination, path: destinationPath) {
                destinationNames.insert(entry.name)
                if entry.isDirectory {
                    destinationFolders.insert(entry.name)
                } else {
                    destinationFiles.insert(entry.name)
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
                                     into: accumulator)
            } else {
                accumulator.checked += 1
                if !destinationFiles.contains(entry.name) {
                    accumulator.files.append(BackupFile(sourcePath: childPath,
                                                        name: entry.name,
                                                        size: entry.size,
                                                        folder: folder,
                                                        hasStalePartial: destinationNames.contains(Self.partialName(for: entry.name))))
                }
            }
        }
    }

    // MARK: Backup

    func startBackup() {
        guard phase == .scanned, let plan, !plan.files.isEmpty, let destination else { return }
        let mode = self.mode
        phase = .running
        runningMode = mode
        result = BackupResult()
        verifiedFiles = 0
        progress = BackupProgress(totalFiles: plan.files.count, totalBytes: plan.totalBytes)
        knownFolders = plan.existingFolders
        beginBackgroundWork()
        AppDiagnostics.record("backup.started mode=\(mode.rawValue) files=\(plan.files.count) bytes=\(plan.totalBytes)")
        runTask = Task {
            await runBackup(plan.files, sourceFolders: plan.sourceFolders, destination: destination, mode: mode)
        }
    }

    func cancel() {
        scanTask?.cancel()
        runTask?.cancel()
    }

    private func runBackup(_ files: [BackupFile], sourceFolders: [BackupSourceFolder],
                           destination: StorageLocation, mode: Mode) async {
        let source = self.source
        let root = Self.normalizedPath(destinationPath, in: destination)
        let sourceHeld = acquire(source)
        let destinationHeld = acquire(destination)
        var outcome = BackupResult()
        defer {
            if sourceHeld { release(source) }
            if destinationHeld { release(destination) }
            endBackgroundWork()
        }

        do {
            try await connect(source)
            try await connect(destination)
            let rootURL: URL? = try destination.isLocalFilesystem ? LocalStore.localURL(path: root, in: destination) : nil

            for (index, file) in files.enumerated() {
                if Task.isCancelled {
                    outcome.cancelled = true
                    break
                }
                progress.currentIndex = index
                progress.currentName = file.name
                progress.currentSize = file.size
                progress.currentFraction = 0
                do {
                    switch mode {
                    case .backup:
                        try await copy(file, index: index, source: source, destination: destination,
                                       root: root, rootURL: rootURL)
                    case .move:
                        try await move(file, index: index, source: source, destination: destination,
                                       root: root, rootURL: rootURL)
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
                progress.completedFiles = index + 1
                progress.completedBytes += file.size
                progress.currentFraction = 0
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

        if let drive = destination.drive {
            ExternalDriveIndex.shared.invalidate(drive)
        }
        if mode == .move, let drive = source.drive {
            ExternalDriveIndex.shared.invalidate(drive)
        }

        result = outcome
        plan = nil
        phase = .finished
        runTask = nil
        AppDiagnostics.record("backup.finished mode=\(mode.rawValue) copied=\(outcome.copied) failed=\(outcome.failures.count) cancelled=\(outcome.cancelled) removed_folders=\(outcome.removedFolders)")
    }

    /// Moves one file. Within one device or server it is a rename; across
    /// devices the file is copied first and the original is removed only
    /// once the copy is complete.
    private func move(_ file: BackupFile, index: Int, source: StorageLocation, destination: StorageLocation,
                      root: String, rootURL: URL?) async throws {
        if source == destination,
           try await renameWithinLocation(file, location: source, root: root, rootURL: rootURL) {
            progress.currentFraction = 1
            return
        }
        try await copy(file, index: index, source: source, destination: destination, root: root, rootURL: rootURL)
        do {
            try await removeSourceFile(file, source: source)
        } catch {
            throw SourceNotRemovedError(underlying: error)
        }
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
                      root: String, rootURL: URL?) async throws {
        let partialName = Self.partialName(for: file.name)

        if let rootURL {
            // Destination is this device or an external drive.
            let folderURL = file.folder.reduce(rootURL) { $0.appendingPathComponent($1, isDirectory: true) }
            let finalURL = folderURL.appendingPathComponent(file.name)
            let partialURL = folderURL.appendingPathComponent(partialName)
            try await Task.detached(priority: .userInitiated) {
                try Self.prepareFilesystemTarget(folder: folderURL, partial: partialURL)
            }.value

            switch source {
            case .local, .external:
                let sourceURL = try LocalStore.localURL(path: file.sourcePath, in: source)
                try await Task.detached(priority: .userInitiated) {
                    try Self.copyFilesystem(from: sourceURL, to: finalURL, via: partialURL)
                }.value
            case .server(let profile):
                do {
                    try await provider(profile).download(path: file.sourcePath, to: partialURL,
                                                         progress: progressHandler(index: index))
                    try await Task.detached(priority: .userInitiated) {
                        try FileManager.default.moveItem(at: partialURL, to: finalURL)
                    }.value
                } catch {
                    try? FileManager.default.removeItem(at: partialURL)
                    throw error
                }
            }
            if verifyCopies {
                do {
                    try await verifyCopy(sourcePath: file.sourcePath, source: source,
                                         destinationPath: finalURL.path, destination: destination)
                    verifiedFiles += 1
                } catch let verificationError {
                    do {
                        try FileManager.default.removeItem(at: finalURL)
                    } catch let cleanupError {
                        throw RemoteError.protocolError("\(verificationError.localizedDescription) Could not remove the unverified destination copy: \(cleanupError.localizedDescription)")
                    }
                    throw verificationError
                }
            }
            return
        }

        // Destination is a server.
        guard case .server(let destinationProfile) = destination else { return }
        let destinationProvider = provider(destinationProfile)
        let folderPath = try await ensureRemoteFolder(file.folder, root: root, provider: destinationProvider)
        let partialPath = RemotePath.join(folderPath, partialName)
        let finalPath = RemotePath.join(folderPath, file.name)
        if !destinationProvider.supportsResumableUpload && file.hasStalePartial {
            try? await destinationProvider.remove(path: partialPath, isDirectory: false)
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
                defer { try? FileManager.default.removeItem(at: temporary) }
                try await provider(sourceProfile).download(path: file.sourcePath, to: temporary,
                                                           progress: progressHandler(index: index, offset: 0, scale: 0.5))
                try await RemoteUploadResumer.uploadResumingIfPossible(
                    localURL: temporary,
                    to: partialPath,
                    provider: destinationProvider,
                    progress: progressHandler(index: index, offset: 0.5, scale: 0.5)
                )
            }
            try await destinationProvider.rename(from: partialPath, to: finalPath)
            if verifyCopies {
                do {
                    try await verifyCopy(sourcePath: file.sourcePath, source: source,
                                         destinationPath: finalPath, destination: destination)
                    verifiedFiles += 1
                } catch let verificationError {
                    do {
                        try await destinationProvider.remove(path: finalPath, isDirectory: false)
                    } catch let cleanupError {
                        throw RemoteError.protocolError("\(verificationError.localizedDescription) Could not remove the unverified destination copy: \(cleanupError.localizedDescription)")
                    }
                    throw verificationError
                }
            }
        } catch {
            if !destinationProvider.supportsResumableUpload {
                try? await destinationProvider.remove(path: partialPath, isDirectory: false)
            }
            throw error
        }
    }

    private func verifyCopy(sourcePath: String, source: StorageLocation,
                            destinationPath: String, destination: StorageLocation) async throws {
        let (sourceURL, removeSourceURL) = try await verificationURL(path: sourcePath, in: source)
        defer { if removeSourceURL { try? FileManager.default.removeItem(at: sourceURL) } }
        let (destinationURL, removeDestinationURL) = try await verificationURL(path: destinationPath, in: destination)
        defer { if removeDestinationURL { try? FileManager.default.removeItem(at: destinationURL) } }

        let (sourceHash, destinationHash) = try await Task.detached(priority: .utility) {
            (try Self.sha256(of: sourceURL), try Self.sha256(of: destinationURL))
        }.value
        guard sourceHash == destinationHash else {
            throw RemoteError.protocolError("SHA-256 verification failed for \(RemotePath.lastComponent(sourcePath)).")
        }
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
        { [weak self] value in
            Task { @MainActor in
                guard let self, self.phase == .running, self.progress.currentIndex == index else { return }
                self.progress.currentFraction = min(1, offset + value * scale)
            }
        }
    }

    // MARK: Helpers

    private func resetResults() {
        guard !isBusy else { return }
        plan = nil
        result = nil
        phase = .idle
    }

    private func validationProblem(destination: StorageLocation) -> String? {
        var names = Set<String>()
        for item in selection {
            if !names.insert(item.name).inserted {
                return "Two selected items are named “\(item.name)”, and both would be backed up to the same place. Back them up separately or rename one."
            }
        }
        if case .server(let profile) = destination, profile.kind == .smb,
           RemotePath.lastComponent(destinationPath).isEmpty {
            return "Choose a shared folder on \(profile.displayName) to back up to."
        }
        if source == destination {
            let root = Self.normalizedPath(destinationPath, in: destination)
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
        case .local:
            let url = try LocalStore.localURL(path: path, in: location)
            return try await Task.detached(priority: .userInitiated) {
                try Self.listFilesystem(url)
            }.value
        case .external(let drive):
            try await ExternalDriveIndex.shared.ensureIndexed(drive)
            let url = try LocalStore.localURL(path: path, in: location)
            return try await Task.detached(priority: .userInitiated) {
                try Self.listFilesystem(url)
            }.value
        case .server(let profile):
            return try await provider(profile).list(path: path).map {
                BackupEntry(name: $0.name, isDirectory: $0.isDirectory, size: $0.size)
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
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        let contents = try FileManager.default.contentsOfDirectory(at: directory,
                                                                   includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])
        return contents.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return BackupEntry(name: url.lastPathComponent,
                               isDirectory: values?.isDirectory ?? false,
                               size: Int64(values?.fileSize ?? 0))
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

    nonisolated private static func copyFilesystem(from source: URL, to final: URL, via partial: URL) throws {
        do {
            try FileManager.default.copyItem(at: source, to: partial)
            try FileManager.default.moveItem(at: partial, to: final)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
}
