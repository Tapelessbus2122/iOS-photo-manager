import CryptoKit
import Darwin
import Foundation
import ImageIO
import UIKit

enum ThumbnailDiskCacheCap: Int, CaseIterable, Identifiable, Codable, Sendable {
    case mb250 = 250
    case mb500 = 500
    case gb1 = 1024

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .mb250: return "250 MB"
        case .mb500: return "500 MB"
        case .gb1: return "1 GB"
        }
    }

    var byteLimit: Int64 {
        Int64(rawValue) * 1_048_576
    }
}

@MainActor
final class ThumbnailCachePreferences: ObservableObject {
    static let shared = ThumbnailCachePreferences()
    private static let capKey = "photoforge.thumbnails.diskCapMB"

    @Published var diskCap: ThumbnailDiskCacheCap {
        didSet {
            UserDefaults.standard.set(diskCap.rawValue, forKey: Self.capKey)
            ThumbnailDiskCache.shared.evictIfNeededAsync()
        }
    }

    private init() {
        let saved = UserDefaults.standard.integer(forKey: Self.capKey)
        self.diskCap = ThumbnailDiskCacheCap(rawValue: saved) ?? .mb500
    }

    nonisolated static var currentCapBytes: Int64 {
        let saved = UserDefaults.standard.integer(forKey: capKey)
        return (ThumbnailDiskCacheCap(rawValue: saved) ?? .mb500).byteLimit
    }
}

/// Two-tier (RAM `NSCache` + persistent LRU JPEG disk cache) thumbnail store.
/// Keys incorporate standardized path, requested pixel size, file size, and mtime so modified files
/// automatically invalidate without stale previews.
final class ThumbnailDiskCache: @unchecked Sendable {
    static let shared = ThumbnailDiskCache()

    private struct CacheKeyInput: Hashable {
        let path: String
        let maxPixel: Int
        let size: Int64
        let modMillis: Int64
    }

    private final class InFlightDecode: @unchecked Sendable {
        private let lock = NSLock()
        private var waiters = 0
        var task: Task<UIImage?, Never>?

        func addWaiter() {
            lock.lock()
            waiters += 1
            lock.unlock()
        }

        func removeWaiter() {
            lock.lock()
            waiters = max(0, waiters - 1)
            lock.unlock()
        }

        var isAbandoned: Bool {
            lock.lock()
            defer { lock.unlock() }
            return waiters == 0
        }
    }

    let directoryURL: URL
    private let maxBytesProvider: @Sendable () -> Int64
    private let memoryCache = NSCache<NSString, UIImage>()
    private let ioQueue = DispatchQueue(label: "com.tapelessbus.photoforge.thumb-disk", qos: .utility)
    private let prefetchQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.tapelessbus.photoforge.thumb-prefetch"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 3
        return queue
    }()
    private let stateLock = NSLock()
    private var keyCache: [CacheKeyInput: String] = [:]
    private var lastTouchedByPath: [String: CFAbsoluteTime] = [:]
    private var inFlightDecodes: [String: InFlightDecode] = [:]
    private var writesSinceLastEviction = 0
    private var knownTotalBytes: Int64?
    private var memoryWarningObserver: NSObjectProtocol?

    init(
        directoryURL: URL? = nil,
        maxBytesProvider: @escaping @Sendable () -> Int64 = { ThumbnailCachePreferences.currentCapBytes }
    ) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            self.directoryURL = FileManager.default
                .urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("Thumbnails", isDirectory: true)
        }
        self.maxBytesProvider = maxBytesProvider
        self.memoryCache.countLimit = 400
        self.memoryCache.totalCostLimit = 96 * 1024 * 1024
        try? FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)

        let cache = self.memoryCache
        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            cache.removeAllObjects()
        }
    }

    func load(url: URL, maxPixel: CGFloat = 240) -> UIImage? {
        let bucket = Int(max(64, maxPixel.rounded()))
        let cacheKey = makeCacheKey(for: url, maxPixel: bucket)
        return loadSynchronously(url: url, bucket: bucket, cacheKey: cacheKey)
    }

    func loadAsync(url: URL, maxPixel: CGFloat = 240) async -> UIImage? {
        if Task.isCancelled { return nil }
        let bucket = Int(max(64, maxPixel.rounded()))
        let cacheKey = makeCacheKey(for: url, maxPixel: bucket)
        if let mem = memoryCache.object(forKey: cacheKey as NSString) {
            return mem
        }
        if Task.isCancelled { return nil }

        let (entry, _) = joinOrCreateInFlight(url: url, bucket: bucket, cacheKey: cacheKey, trackWaiter: true)
        guard let task = entry.task else { return nil }

        let releaseOnce = CancelFlag()
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            if !releaseOnce.cancelled {
                releaseOnce.cancelled = true
                entry.removeWaiter()
            }
        }
        if !releaseOnce.cancelled {
            releaseOnce.cancelled = true
            entry.removeWaiter()
        }
        return Task.isCancelled ? nil : result
    }

    func prefetch(urls: [URL], maxPixel: CGFloat = 1600) {
        guard !urls.isEmpty else { return }
        let bucket = Int(max(64, maxPixel.rounded()))
        let unique = Array(NSOrderedSet(array: urls).compactMap { $0 as? URL })
        for url in unique {
            let cacheKey = makeCacheKey(for: url, maxPixel: bucket)
            if memoryCache.object(forKey: cacheKey as NSString) != nil {
                continue
            }
            _ = joinOrCreateInFlight(url: url, bucket: bucket, cacheKey: cacheKey, trackWaiter: true)
        }
    }

    private func loadSynchronously(url: URL, bucket: Int, cacheKey: String) -> UIImage? {
        let nsKey = cacheKey as NSString
        if let mem = memoryCache.object(forKey: nsKey) {
            return mem
        }

        let diskURL = directoryURL.appendingPathComponent("\(cacheKey).jpg")
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let decodeOpts: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let source = CGImageSourceCreateWithURL(diskURL as CFURL, sourceOpts as CFDictionary),
           let cgImage = CGImageSourceCreateImageAtIndex(source, 0, decodeOpts as CFDictionary) {
            let diskImage = UIImage(cgImage: cgImage)
            let cost = max(1, cgImage.bytesPerRow * cgImage.height)
            memoryCache.setObject(diskImage, forKey: nsKey, cost: cost)
            touchLRU(diskURL)
            return diskImage
        }

        guard let decoded = decodeThumbnail(url: url, maxPixel: CGFloat(bucket)) else {
            return nil
        }

        let estimatedCost = decoded.cgImage.map { max(1, $0.bytesPerRow * $0.height) }
            ?? max(1, Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4))
        memoryCache.setObject(decoded, forKey: nsKey, cost: estimatedCost)
        writeToDisk(decoded, diskURL: diskURL)
        return decoded
    }

    private func joinOrCreateInFlight(
        url: URL,
        bucket: Int,
        cacheKey: String,
        trackWaiter: Bool
    ) -> (entry: InFlightDecode, created: Bool) {
        stateLock.lock()
        if let existing = inFlightDecodes[cacheKey] {
            if trackWaiter { existing.addWaiter() }
            stateLock.unlock()
            return (existing, false)
        }

        let entry = InFlightDecode()
        if trackWaiter { entry.addWaiter() }
        inFlightDecodes[cacheKey] = entry

        let task = Task<UIImage?, Never>(priority: .utility) { [weak self, entry] in
            defer {
                self?.clearInFlightDecode(for: cacheKey, entry: entry)
            }
            guard let self else { return nil }
            return await self.runOnBoundedQueue {
                guard !entry.isAbandoned else { return nil }
                return self.loadSynchronously(url: url, bucket: bucket, cacheKey: cacheKey)
            }
        }
        entry.task = task
        stateLock.unlock()
        return (entry, true)
    }

    private func clearInFlightDecode(for cacheKey: String, entry: InFlightDecode) {
        stateLock.lock()
        if inFlightDecodes[cacheKey] === entry {
            inFlightDecodes.removeValue(forKey: cacheKey)
        }
        stateLock.unlock()
    }

    private func runOnBoundedQueue(_ work: @escaping @Sendable () -> UIImage?) async -> UIImage? {
        prefetchQueue.maxConcurrentOperationCount = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 3
        return await withCheckedContinuation { continuation in
            prefetchQueue.addOperation {
                autoreleasepool {
                    continuation.resume(returning: work())
                }
            }
        }
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        stateLock.lock()
        keyCache.removeAll()
        lastTouchedByPath.removeAll()
        knownTotalBytes = 0
        stateLock.unlock()
        let oldDir = directoryURL
        let tempURL = oldDir.deletingLastPathComponent().appendingPathComponent(".Thumbnails-trash-\(UUID().uuidString)")
        let fm = FileManager.default
        if fm.fileExists(atPath: oldDir.path) {
            try? fm.moveItem(at: oldDir, to: tempURL)
        }
        try? fm.createDirectory(at: oldDir, withIntermediateDirectories: true)
        ioQueue.async {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }

    func flushPendingWrites() {
        ioQueue.sync {}
    }

    func currentDiskUsageBytes() -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for url in urls {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        stateLock.lock()
        knownTotalBytes = total
        stateLock.unlock()
        return total
    }

    func evictIfNeededAsync() {
        ioQueue.async { [weak self] in
            self?.evictIfNeededSynchronously()
        }
    }

    @discardableResult
    func evictIfNeededSynchronously() -> Int {
        let cap = max(1_048_576, maxBytesProvider())
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var items: [(url: URL, size: Int64, mtime: Date)] = []
        items.reserveCapacity(urls.count)
        var total: Int64 = 0
        for url in urls where !url.hasDirectoryPath {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? .distantPast
            items.append((url, size, mtime))
            total += size
        }

        guard total > cap else {
            stateLock.lock()
            knownTotalBytes = total
            stateLock.unlock()
            return 0
        }
        // Evict oldest-accessed entries first until under 85% of cap
        let target = Int64(Double(cap) * 0.85)
        items.sort { $0.mtime < $1.mtime }
        var removed = 0
        for item in items {
            guard total > target else { break }
            if (try? fm.removeItem(at: item.url)) != nil {
                total -= item.size
                removed += 1
            }
        }
        stateLock.lock()
        knownTotalBytes = total
        stateLock.unlock()
        return removed
    }

    func diskCacheURL(for url: URL, maxPixel: CGFloat = 240) -> URL {
        let bucket = Int(max(64, maxPixel.rounded()))
        let key = makeCacheKey(for: url, maxPixel: bucket)
        return directoryURL.appendingPathComponent("\(key).jpg")
    }

    private func makeCacheKey(for url: URL, maxPixel: Int) -> String {
        let stdPath = url.standardizedFileURL.path
        var st = Darwin.stat()
        var hasStat = Darwin.lstat(stdPath, &st) == 0
        if hasStat && (st.st_mode & S_IFMT) == S_IFLNK {
            let resolvedPath = url.resolvingSymlinksInPath().path
            hasStat = Darwin.lstat(resolvedPath, &st) == 0
        }
        let size: Int64
        let modMillis: Int64
        if hasStat {
            size = Int64(st.st_size)
            modMillis = Int64(st.st_mtimespec.tv_sec) * 1000 + Int64(st.st_mtimespec.tv_nsec / 1_000_000)
        } else {
            size = 0
            modMillis = 0
        }

        let input = CacheKeyInput(path: stdPath, maxPixel: maxPixel, size: size, modMillis: modMillis)
        stateLock.lock()
        if let existing = keyCache[input] {
            stateLock.unlock()
            return existing
        }
        stateLock.unlock()

        let raw = "\(stdPath)|\(maxPixel)|\(size)|\(modMillis)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()

        stateLock.lock()
        if keyCache.count >= 2_000 {
            keyCache.removeAll(keepingCapacity: true)
        }
        keyCache[input] = hex
        stateLock.unlock()
        return hex
    }

    private func decodeThumbnail(url: URL, maxPixel: CGFloat) -> UIImage? {
        if PhotoFileFormat.isVideo(url.lastPathComponent) {
            return VideoToolkit.generateThumbnailSync(url: url, maxPixel: maxPixel, cacheInMemory: false)
        }
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else { return nil }

        // Avoid eagerly decompressing small embedded thumbnails that would be discarded for >=800px previews.
        let fastOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: maxPixel < 800,
        ]
        if let fastCG = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOptions as CFDictionary) {
            if maxPixel < 800 || max(fastCG.width, fastCG.height) >= Int(maxPixel * 0.5) {
                return UIImage(cgImage: fastCG)
            }
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }

    private func writeToDisk(_ image: UIImage, diskURL: URL) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            let writtenBytes: Int64 = autoreleasepool {
                guard let data = image.jpegData(compressionQuality: 0.82) else { return 0 }
                do {
                    try data.write(to: diskURL, options: [])
                    return Int64(data.count)
                } catch {
                    try? FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
                    if (try? data.write(to: diskURL, options: [])) != nil {
                        return Int64(data.count)
                    }
                    return 0
                }
            }
            guard writtenBytes > 0 else { return }

            let cap = max(1_048_576, self.maxBytesProvider())
            var shouldEvict = false
            self.stateLock.lock()
            if let existing = self.knownTotalBytes {
                let updated = existing + writtenBytes
                self.knownTotalBytes = updated
                if updated > cap {
                    shouldEvict = true
                }
            } else {
                self.writesSinceLastEviction += 1
                if self.writesSinceLastEviction >= 25 {
                    self.writesSinceLastEviction = 0
                    shouldEvict = true
                }
            }
            self.stateLock.unlock()

            if shouldEvict {
                _ = self.evictIfNeededSynchronously()
            }
        }
    }

    private func touchLRU(_ diskURL: URL) {
        let now = CFAbsoluteTimeGetCurrent()
        let path = diskURL.path
        stateLock.lock()
        if let last = lastTouchedByPath[path], (now - last) < 3600 {
            stateLock.unlock()
            return
        }
        if lastTouchedByPath.count >= 2_000 {
            lastTouchedByPath.removeAll(keepingCapacity: true)
        }
        lastTouchedByPath[path] = now
        stateLock.unlock()

        ioQueue.async {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
        }
    }
}
