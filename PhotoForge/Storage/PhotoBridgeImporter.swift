import Foundation

struct PhotoBridgeReceiptRecord: Codable, Hashable, Sendable {
    let relativePath: String
    let size: Int64
    let modifiedMilliseconds: Int64
}

struct PhotoBridgeScanResult: Sendable {
    let pending: [RemoteItem]
    let unchangedCount: Int
    let photoCount: Int
}

struct PhotoBridgeImportSummary: Sendable {
    var importedCount = 0
    var failures: [String] = []
    var cancelled = false
    var receiptSynced = false
    var receiptError: String?
}

enum PhotoBridgeManifest {
    static let bridgeDirectory = ".photoforge-bridge"
    static let partialComponent = ".part"

    static func modifiedMilliseconds(for date: Date?) -> Int64 {
        guard let date else { return 0 }
        let value = (date.timeIntervalSince1970 * 1_000).rounded()
        guard value.isFinite else { return 0 }
        if value >= Double(Int64.max) { return Int64.max }
        if value <= Double(Int64.min) { return Int64.min }
        return Int64(value)
    }

    static func relativePath(forRemotePath path: String) -> String? {
        let normalized = RemotePath.normalized(path)
        guard normalized.count > 1 else { return nil }
        let relative = String(normalized.dropFirst())
        let components = relative.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty,
              components.allSatisfy({ $0 != "." && $0 != ".." }) else { return nil }
        return relative
    }

    static func isSkipped(path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: true).contains { component in
            let name = String(component)
            return name == "." || name == ".." || name.hasPrefix(".") || name.hasSuffix(partialComponent)
        }
    }

    static func isImportablePhoto(_ item: RemoteItem) -> Bool {
        !item.isDirectory && !isSkipped(path: item.path) && PhotoFileFormat.isPhoto(item.name)
    }

    static func shouldVisit(directory item: RemoteItem) -> Bool {
        item.isDirectory && !isSkipped(path: item.path)
    }

    static func needsImport(_ item: RemoteItem, previous: PhotoBridgeReceiptRecord?) -> Bool {
        guard let previous,
              let relativePath = relativePath(forRemotePath: item.path) else { return true }
        return previous.relativePath != relativePath
            || previous.size != item.size
            || previous.modifiedMilliseconds != modifiedMilliseconds(for: item.modified)
    }

    static func base64URL(_ relativePath: String) -> String {
        Data(relativePath.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func data(records: [PhotoBridgeReceiptRecord]) -> Data {
        let rows = records.sorted { $0.relativePath < $1.relativePath }.map { record in
            "\(base64URL(record.relativePath))\t\(record.size)\t\(record.modifiedMilliseconds)"
        }
        return Data((["PFBR1"] + rows).joined(separator: "\n").appending("\n").utf8)
    }

    static func remoteReceiptPath(receiptUUID: UUID) -> String {
        RemotePath.join("/\(bridgeDirectory)", "receipts-\(receiptUUID.uuidString).tsv")
    }
}

private struct PhotoBridgeReceiptArchive: Codable {
    var receiptUUID: UUID
    var recordsByScope: [String: [String: PhotoBridgeReceiptRecord]] = [:]
}

/// Synchronous, locked persistence makes each completed download durable before
/// the next transfer starts. The receipt UUID lives beside the records so it is
/// stable for this app install without depending on a server profile.
final class PhotoBridgeReceiptStore: @unchecked Sendable {
    private static let defaultURL: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("PhotoBridgeReceipts.json")
    }()

    private let storageURL: URL
    private let lock = NSLock()
    private var archive: PhotoBridgeReceiptArchive

    init(storageURL: URL? = nil) throws {
        self.storageURL = storageURL ?? Self.defaultURL
        if FileManager.default.fileExists(atPath: self.storageURL.path) {
            let data = try Data(contentsOf: self.storageURL)
            archive = try JSONDecoder().decode(PhotoBridgeReceiptArchive.self, from: data)
        } else {
            archive = PhotoBridgeReceiptArchive(receiptUUID: UUID())
            try persist()
        }
    }

    var receiptUUID: UUID {
        lock.lock()
        defer { lock.unlock() }
        return archive.receiptUUID
    }

    func records(serverID: UUID, root: String) -> [PhotoBridgeReceiptRecord] {
        lock.lock()
        defer { lock.unlock() }
        return Array((archive.recordsByScope[Self.scopeKey(serverID: serverID, root: root)] ?? [:]).values)
    }

    func needsImport(_ item: RemoteItem, serverID: UUID, root: String) -> Bool {
        guard let relativePath = PhotoBridgeManifest.relativePath(forRemotePath: item.path) else { return false }
        lock.lock()
        defer { lock.unlock() }
        let record = archive.recordsByScope[Self.scopeKey(serverID: serverID, root: root)]?[relativePath]
        return PhotoBridgeManifest.needsImport(item, previous: record)
    }

    func recordSuccess(_ item: RemoteItem, serverID: UUID, root: String) throws {
        guard let relativePath = PhotoBridgeManifest.relativePath(forRemotePath: item.path) else {
            throw RemoteError.protocolError("Cannot make a receipt path for \(item.path)")
        }
        let record = PhotoBridgeReceiptRecord(
            relativePath: relativePath,
            size: item.size,
            modifiedMilliseconds: PhotoBridgeManifest.modifiedMilliseconds(for: item.modified)
        )
        lock.lock()
        defer { lock.unlock() }
        let scope = Self.scopeKey(serverID: serverID, root: root)
        var scopedRecords = archive.recordsByScope[scope] ?? [:]
        scopedRecords[relativePath] = record
        archive.recordsByScope[scope] = scopedRecords
        try persist()
    }

    private func persist() throws {
        let directory = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(archive)
        try data.write(to: storageURL, options: .atomic)
    }

    private static func scopeKey(serverID: UUID, root: String) -> String {
        "\(serverID.uuidString)|\(RemotePath.normalized(root))"
    }
}

enum PhotoBridgeImporter {
    static func scan(provider: RemoteProvider,
                     from startPath: String,
                     serverID: UUID,
                     store: PhotoBridgeReceiptStore,
                     progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> PhotoBridgeScanResult {
        var pending: [String: RemoteItem] = [:]
        var visited: Set<String> = []
        var photoCount = 0
        var unchangedCount = 0
        let root = "/"

        func walk(path: String) async throws {
            try Task.checkCancellation()
            let normalized = RemotePath.normalized(path)
            guard !visited.contains(normalized), !PhotoBridgeManifest.isSkipped(path: normalized) else { return }
            visited.insert(normalized)
            progress("Scanning \(normalized)")
            let entries = try await provider.list(path: normalized)
            for item in entries.sorted(by: { $0.path < $1.path }) {
                try Task.checkCancellation()
                if PhotoBridgeManifest.shouldVisit(directory: item) {
                    try await walk(path: item.path)
                } else if PhotoBridgeManifest.isImportablePhoto(item) {
                    photoCount += 1
                    if store.needsImport(item, serverID: serverID, root: root) {
                        pending[item.path] = item
                    } else {
                        unchangedCount += 1
                    }
                }
            }
        }

        try await walk(path: startPath)
        return PhotoBridgeScanResult(
            pending: pending.values.sorted { $0.path < $1.path },
            unchangedCount: unchangedCount,
            photoCount: photoCount
        )
    }

    static func importPhotos(_ items: [RemoteItem],
                             provider: RemoteProvider,
                             serverID: UUID,
                             store: PhotoBridgeReceiptStore,
                             inbox: URL = ImportedFileStore.inbox,
                             fileManager: FileManager = .default,
                             progress: @escaping @Sendable (Int, Int, String, Double) -> Void = { _, _, _, _ in }) async -> PhotoBridgeImportSummary {
        var summary = PhotoBridgeImportSummary()
        let root = "/"
        try? fileManager.createDirectory(at: inbox, withIntermediateDirectories: true)

        for (index, item) in items.enumerated() {
            if Task.isCancelled {
                summary.cancelled = true
                break
            }
            let relativePath = PhotoBridgeManifest.relativePath(forRemotePath: item.path) ?? item.name
            let partialURL = inbox.appendingPathComponent(".photoforge-\(UUID().uuidString).part")
            let preferredURL = LocalStore.unique(inbox.appendingPathComponent(item.name))
            do {
                defer { try? fileManager.removeItem(at: partialURL) }
                progress(index + 1, items.count, relativePath, 0)
                try await provider.download(path: item.path, to: partialURL) { value in
                    progress(index + 1, items.count, relativePath, value)
                }
                let attributes = try fileManager.attributesOfItem(atPath: partialURL.path)
                let downloadedSize = (attributes[.size] as? NSNumber)?.int64Value ?? -1
                guard downloadedSize == item.size else {
                    throw RemoteError.protocolError(
                        "Size verification failed for \(relativePath): expected \(item.size) bytes, received \(downloadedSize)."
                    )
                }
                if Task.isCancelled {
                    summary.cancelled = true
                    break
                }
                let destinationURL = try moveWithoutOverwrite(
                    from: partialURL,
                    preferredDestination: preferredURL,
                    fileManager: fileManager
                )
                if let modified = item.modified {
                    try? fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: destinationURL.path)
                }
                summary.importedCount += 1
                do {
                    try store.recordSuccess(item, serverID: serverID, root: root)
                } catch {
                    summary.failures.append("\(relativePath): imported, but receipt state could not be saved: \(error.localizedDescription)")
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    summary.cancelled = true
                    break
                }
                summary.failures.append("\(relativePath): \(error.localizedDescription)")
            }
        }

        if summary.importedCount > 0 {
            await publishReceipt(provider: provider, store: store, serverID: serverID, summary: &summary)
        }
        return summary
    }

    private static func moveWithoutOverwrite(from partialURL: URL,
                                              preferredDestination: URL,
                                              fileManager: FileManager) throws -> URL {
        var destination = preferredDestination
        while true {
            do {
                try fileManager.moveItem(at: partialURL, to: destination)
                return destination
            } catch let error as NSError {
                guard error.domain == NSCocoaErrorDomain,
                      error.code == NSFileWriteFileExistsError else { throw error }
                destination = LocalStore.unique(preferredDestination)
            }
        }
    }

    static func synchronizeReceipt(provider: RemoteProvider,
                                   store: PhotoBridgeReceiptStore,
                                   serverID: UUID) async throws {
        var summary = PhotoBridgeImportSummary()
        await publishReceipt(provider: provider, store: store, serverID: serverID, summary: &summary)
        if let error = summary.receiptError {
            throw RemoteError.protocolError(error)
        }
    }

    private static func publishReceipt(provider: RemoteProvider,
                                       store: PhotoBridgeReceiptStore,
                                       serverID: UUID,
                                       summary: inout PhotoBridgeImportSummary) async {
        do {
            let directoryPath = "/\(PhotoBridgeManifest.bridgeDirectory)"
            // Android intentionally hides this dot directory from MLSD/LIST. If MKD says it
            // already exists, the zero-offset upload below is the authoritative usability check.
            try? await provider.createDirectory(path: directoryPath)
            let records = store.records(serverID: serverID, root: "/")
            let uuid = store.receiptUUID
            let temporaryURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(".photoforge-receipt-\(UUID().uuidString).tsv")
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            try PhotoBridgeManifest.data(records: records).write(to: temporaryURL, options: .atomic)
            try await provider.uploadResuming(
                localURL: temporaryURL,
                to: PhotoBridgeManifest.remoteReceiptPath(receiptUUID: uuid),
                offset: 0,
                progress: { _ in }
            )
            summary.receiptSynced = true
        } catch {
            summary.receiptError = error.localizedDescription
        }
    }
}
