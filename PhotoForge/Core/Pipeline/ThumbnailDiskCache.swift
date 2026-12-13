import CryptoKit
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

    let directoryURL: URL
    private let maxBytesProvider: @Sendable () -> Int64
    private let memoryCache = NSCache<NSString, UIImage>()
    private let ioQueue = DispatchQueue(label: "com.tapelessbus.photoforge.thumb-disk", qos: .utility)
    private let prefetchQueue = DispatchQueue(label: "com.tapelessbus.photoforge.thumb-prefetch", qos: .utility, attributes: .concurrent)
    private let stateLock = NSLock()
    private var writesSinceLastEviction = 0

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
    }

    func load(url: URL, maxPixel: CGFloat = 240) -> UIImage? {
        let bucket = Int(max(64, maxPixel.rounded()))
        let cacheKey = makeCacheKey(for: url, maxPixel: bucket)
        let nsKey = cacheKey as NSString

        if let mem = memoryCache.object(forKey: nsKey) {
            return mem
        }

        let diskURL = directoryURL.appendingPathComponent("\(cacheKey).jpg")
        if let diskData = try? Data(contentsOf: diskURL),
           let diskImage = UIImage(data: diskData) {
            memoryCache.setObject(diskImage, forKey: nsKey, cost: diskData.count)
            touchLRU(diskURL)
            return diskImage
        }

        guard let decoded = decodeThumbnail(url: url, maxPixel: CGFloat(bucket)) else {
            return nil
        }

        let estimatedCost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
        memoryCache.setObject(decoded, forKey: nsKey, cost: estimatedCost)
        writeToDisk(decoded, diskURL: diskURL)
        return decoded
    }

    func prefetch(urls: [URL], maxPixel: CGFloat = 1600) {
        guard !urls.isEmpty else { return }
        let unique = Array(NSOrderedSet(array: urls).compactMap { $0 as? URL })
        for url in unique {
            prefetchQueue.async { [weak self] in
                _ = self?.load(url: url, maxPixel: maxPixel)
            }
        }
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: directoryURL)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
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
        var total: Int64 = 0
        for url in urls where !url.hasDirectoryPath {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? .distantPast
            items.append((url, size, mtime))
            total += size
        }

        guard total > cap else { return 0 }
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
        return removed
    }

    func diskCacheURL(for url: URL, maxPixel: CGFloat = 240) -> URL {
        let bucket = Int(max(64, maxPixel.rounded()))
        let key = makeCacheKey(for: url, maxPixel: bucket)
        return directoryURL.appendingPathComponent("\(key).jpg")
    }

    private func makeCacheKey(for url: URL, maxPixel: Int) -> String {
        let stdPath = url.standardizedFileURL.path
        let attrs = try? FileManager.default.attributesOfItem(atPath: stdPath)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let modDate = attrs?[.modificationDate] as? Date
        let modMillis = Int64(((modDate?.timeIntervalSince1970 ?? 0) * 1000).rounded())
        let raw = "\(stdPath)|\(maxPixel)|\(size)|\(modMillis)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func decodeThumbnail(url: URL, maxPixel: CGFloat) -> UIImage? {
        if PhotoFileFormat.isVideo(url.lastPathComponent) {
            return VideoToolkit.generateThumbnailSync(url: url, maxPixel: maxPixel)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }

    private func writeToDisk(_ image: UIImage, diskURL: URL) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            guard let data = image.jpegData(compressionQuality: 0.82) else { return }
            try? FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
            try? data.write(to: diskURL, options: .atomic)

            var shouldEvict = false
            self.stateLock.lock()
            self.writesSinceLastEviction += 1
            if self.writesSinceLastEviction >= 25 {
                self.writesSinceLastEviction = 0
                shouldEvict = true
            }
            self.stateLock.unlock()

            if shouldEvict {
                _ = self.evictIfNeededSynchronously()
            }
        }
    }

    private func touchLRU(_ diskURL: URL) {
        ioQueue.async {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: diskURL.path)
        }
    }
}
