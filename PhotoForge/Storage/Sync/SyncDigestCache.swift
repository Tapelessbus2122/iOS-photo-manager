import Foundation

/// Per-device receiver-side rule controlling which missing photo originals are downloaded
/// during P2P or NAS Hub Catalog Sync. Catalog metadata (events, sessions, ratings, tags,
/// pins, GPX, workflows, LUTs, gear plans) ALWAYS syncs regardless of this setting, and
/// tightening this filter NEVER deletes photos already stored locally on this device.
enum SyncReceiveOriginalsScope: Codable, Equatable, Hashable, Sendable {
    case allPhotos
    case metadataOnly
    case minRating(Int)
    case selectedEvents([UUID])

    var title: String {
        switch self {
        case .allPhotos:
            return "All Photos"
        case .metadataOnly:
            return "Metadata Only (No Originals)"
        case .minRating(let stars):
            return "Keepers Only (\(stars)★+)"
        case .selectedEvents(let ids):
            return ids.isEmpty ? "Selected Events (None)" : "Selected Events (\(ids.count))"
        }
    }

    var summary: String {
        switch self {
        case .allPhotos:
            return "Downloads every missing non-video photo original."
        case .metadataOnly:
            return "Syncs events, ratings, tags, pins, workflows, LUTs, and gear without downloading photo files."
        case .minRating(let stars):
            return "Downloads only non-video photos rated \(stars)★ or higher (all metadata still syncs)."
        case .selectedEvents(let ids):
            return ids.isEmpty
                ? "Pick one or more events below to pull their photo originals."
                : "Downloads photo originals only for the \(ids.count) chosen event\(ids.count == 1 ? "" : "s")."
        }
    }
}

struct SyncReceiveOriginalsPolicy: Codable, Equatable, Hashable, Sendable {
    var scope: SyncReceiveOriginalsScope = .allPhotos
    var excludeRejected: Bool = true

    func shouldDownloadOriginal(
        relativePath: String,
        eventID: UUID?,
        rating: Int,
        isRejected: Bool
    ) -> Bool {
        guard !PhotoFileFormat.isVideo(relativePath) else { return false }
        if excludeRejected && isRejected { return false }
        switch scope {
        case .allPhotos:
            return true
        case .metadataOnly:
            return false
        case .minRating(let minStars):
            return rating >= minStars
        case .selectedEvents(let allowedIDs):
            guard let eventID else { return false }
            return allowedIDs.contains(eventID)
        }
    }
}

/// Persistent `(standardizedPath -> (fileSize, modifiedMillis, sha256))` cache so Catalog Sync
/// avoids re-reading gigabytes of unchanged RAW files on every sync pass.
final class SyncDigestCache: @unchecked Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var fileSize: Int64
        var modifiedMillis: Int64
        var sha256: String
    }

    private let lock = NSLock()
    private let storageURL: URL
    private var entries: [String: Entry] = [:]
    private var isDirty = false

    init(storageURL: URL) {
        self.storageURL = storageURL
        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            self.entries = decoded
        }
    }

    var cachedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    func sha256(for url: URL, knownSize: Int64? = nil, knownModified: Date? = nil) throws -> String {
        let stdPath = url.standardizedFileURL.path
        let size: Int64
        let modDate: Date?
        if let knownSize {
            size = knownSize
            modDate = knownModified
        } else {
            let attrs = try FileManager.default.attributesOfItem(atPath: stdPath)
            size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            modDate = attrs[.modificationDate] as? Date
        }
        let modMillis = Int64(((modDate?.timeIntervalSince1970 ?? 0) * 1000).rounded())

        lock.lock()
        if let cached = entries[stdPath],
           cached.fileSize == size,
           cached.modifiedMillis == modMillis,
           !cached.sha256.isEmpty {
            lock.unlock()
            return cached.sha256
        }
        lock.unlock()

        let digest = try FileDigest.sha256(url)
        lock.lock()
        entries[stdPath] = Entry(fileSize: size, modifiedMillis: modMillis, sha256: digest)
        isDirty = true
        lock.unlock()
        return digest
    }

    func record(url: URL, sha256: String) {
        let stdPath = url.standardizedFileURL.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: stdPath) else {
            return
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let modDate = attrs[.modificationDate] as? Date
        let modMillis = Int64(((modDate?.timeIntervalSince1970 ?? 0) * 1000).rounded())
        lock.lock()
        entries[stdPath] = Entry(fileSize: size, modifiedMillis: modMillis, sha256: sha256)
        isDirty = true
        lock.unlock()
    }

    func pruneMissing(keepingPaths validPaths: Set<String>) {
        lock.lock()
        let before = entries.count
        entries = entries.filter { validPaths.contains($0.key) }
        if entries.count != before {
            isDirty = true
        }
        lock.unlock()
    }

    func persistIfDirty() {
        lock.lock()
        guard isDirty else {
            lock.unlock()
            return
        }
        let snapshot = entries
        isDirty = false
        lock.unlock()

        do {
            let fm = FileManager.default
            let dir = storageURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            lock.lock()
            isDirty = true
            lock.unlock()
            AppDiagnostics.recordError("sync.digest_cache_save_failed", error: error)
        }
    }
}
