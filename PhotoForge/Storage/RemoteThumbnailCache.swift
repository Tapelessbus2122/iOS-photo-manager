import CryptoKit
import Foundation
import ImageIO
import UIKit

actor RemoteThumbnailCache {
    static let shared = RemoteThumbnailCache()

    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 200
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    private let maxConcurrentDownloads = 2
    private let maxAutoDownloadBytes: Int64 = 120 * 1024 * 1024
    private let maxDiskCacheBytes: Int64 = 200 * 1024 * 1024

    private var activeDownloads = 0
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var waiterOrder: [UUID] = []
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var diskWritesSinceEviction = 0
    private var memoryWarningObserver: NSObjectProtocol?

    private var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("RemoteThumbnails", isDirectory: true)
    }

    private init() {
        final class WeakCacheRef: @unchecked Sendable {
            weak var cache: NSCache<NSString, UIImage>?
            init(_ cache: NSCache<NSString, UIImage>) { self.cache = cache }
        }
        let cacheRef = WeakCacheRef(self.memoryCache)
        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            cacheRef.cache?.removeAllObjects()
        }
    }

    func thumbnail(for item: RemoteItem,
                   on profile: ServerProfile,
                   maxPixel: CGFloat = 360) async -> UIImage? {
        guard !item.isDirectory else { return nil }
        let reqBucket = max(64, Int(maxPixel.rounded()))
        let canonicalBucket = reqBucket <= 360 ? 360 : reqBucket
        let memKey = cacheKey(for: item, profileID: profile.id, maxPixel: reqBucket)
        let diskKey = cacheKey(for: item, profileID: profile.id, maxPixel: canonicalBucket)

        if let cached = memoryCache.object(forKey: memKey as NSString) {
            return cached
        }

        let diskURL = self.diskURL(for: diskKey)
        if let diskLoaded = await Task.detached(priority: .utility, operation: { () -> (UIImage, Int)? in
            let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(diskURL as CFURL, sourceOpts as CFDictionary) else {
                return nil
            }
            if reqBucket < canonicalBucket {
                let downOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: reqBucket,
                    kCGImageSourceShouldCache: false,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, downOpts as CFDictionary) {
                    return (UIImage(cgImage: cg), max(1, cg.bytesPerRow * cg.height))
                }
            }
            let decodeOpts: [CFString: Any] = [
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let cg = CGImageSourceCreateImageAtIndex(source, 0, decodeOpts as CFDictionary) else {
                return nil
            }
            return (UIImage(cgImage: cg), max(1, cg.bytesPerRow * cg.height))
        }).value {
            memoryCache.setObject(diskLoaded.0, forKey: memKey as NSString, cost: diskLoaded.1)
            return diskLoaded.0
        }

        if item.size > maxAutoDownloadBytes {
            return nil
        }

        if let existing = inFlight[diskKey] {
            if let canonicalImage = await existing.value {
                if reqBucket < canonicalBucket {
                    let downscaled = Self.downscaleInMemory(canonicalImage, maxPixel: CGFloat(reqBucket))
                    if let downscaled {
                        let cost = downscaled.cgImage.map { max(1, $0.bytesPerRow * $0.height) } ?? 1
                        memoryCache.setObject(downscaled, forKey: memKey as NSString, cost: cost)
                        return downscaled
                    }
                }
                memoryCache.setObject(canonicalImage, forKey: memKey as NSString, cost: canonicalImage.cgImage.map { max(1, $0.bytesPerRow * $0.height) } ?? 1)
                return canonicalImage
            }
            return nil
        }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.fetchAndCache(
                item: item,
                profile: profile,
                requestedPixel: CGFloat(reqBucket),
                canonicalPixel: CGFloat(canonicalBucket),
                memKey: memKey,
                diskKey: diskKey
            )
        }
        inFlight[diskKey] = task
        let result = await task.value
        inFlight.removeValue(forKey: diskKey)
        if reqBucket < canonicalBucket, let result {
            let downscaled = Self.downscaleInMemory(result, maxPixel: CGFloat(reqBucket)) ?? result
            let cost = downscaled.cgImage.map { max(1, $0.bytesPerRow * $0.height) } ?? 1
            memoryCache.setObject(downscaled, forKey: memKey as NSString, cost: cost)
            return downscaled
        }
        return result
    }

    private static func downscaleInMemory(_ image: UIImage, maxPixel: CGFloat) -> UIImage? {
        guard let cg = image.cgImage else { return image }
        let maxEdge = CGFloat(max(cg.width, cg.height))
        guard maxEdge > maxPixel, maxEdge > 0 else { return image }
        let scale = maxPixel / maxEdge
        let targetW = max(1, Int((CGFloat(cg.width) * scale).rounded()))
        let targetH = max(1, Int((CGFloat(cg.height) * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: targetW, height: targetH), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        }
    }

    func clearCache() {
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        memoryCache.removeAllObjects()
        let dir = cacheDirectory
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func fetchAndCache(item: RemoteItem,
                               profile: ServerProfile,
                               requestedPixel: CGFloat,
                               canonicalPixel: CGFloat,
                               memKey: String,
                               diskKey: String) async -> UIImage? {
        guard await acquireSlot() else { return nil }
        defer { releaseSlot() }
        guard !Task.isCancelled else { return nil }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-thumb-\(UUID().uuidString)")
            .appendingPathExtension(item.extensionLabel.lowercased())
        defer { try? FileManager.default.removeItem(at: temporary) }

        do {
            let provider = await MainActor.run { ServerStore.shared.provider(for: profile) }
            try await provider.connect()
            guard !Task.isCancelled else { return nil }
            try await provider.download(path: item.path, to: temporary) { _ in }
            guard !Task.isCancelled else { return nil }

            let diskFileURL = self.diskURL(for: diskKey)
            let diskDir = cacheDirectory
            let rendered = await Task.detached(priority: .utility) { () -> (UIImage, Int, Bool)? in
                let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let source = CGImageSourceCreateWithURL(temporary as CFURL, sourceOpts as CFDictionary) else { return nil }
                let fastOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: canonicalPixel,
                    kCGImageSourceShouldCache: false,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                var cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOpts as CFDictionary)
                if cgImage == nil {
                    let fullOpts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: canonicalPixel,
                        kCGImageSourceShouldCache: false,
                        kCGImageSourceShouldCacheImmediately: true,
                    ]
                    cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOpts as CFDictionary)
                }
                guard let canonicalCG = cgImage else { return nil }
                let canonicalImage = UIImage(cgImage: canonicalCG)
                var wroteDisk = false
                if let jpeg = canonicalImage.jpegData(compressionQuality: 0.78) {
                    let fm = FileManager.default
                    if !fm.fileExists(atPath: diskDir.path) {
                        try? fm.createDirectory(at: diskDir, withIntermediateDirectories: true)
                    }
                    try? jpeg.write(to: diskFileURL, options: [])
                    wroteDisk = true
                }
                return (canonicalImage, max(1, canonicalCG.bytesPerRow * canonicalCG.height), wroteDisk)
            }.value

            guard let (image, cost, wroteDisk) = rendered else { return nil }
            memoryCache.setObject(image, forKey: diskKey as NSString, cost: cost)
            if wroteDisk {
                recordDiskWriteAndEvictIfNeeded()
            }
            return image
        } catch {
            return nil
        }
    }

    private func recordDiskWriteAndEvictIfNeeded() {
        diskWritesSinceEviction += 1
        guard diskWritesSinceEviction >= 20 else { return }
        diskWritesSinceEviction = 0
        let dir = cacheDirectory
        let cap = maxDiskCacheBytes
        Task.detached(priority: .utility) {
            Self.evictDiskLRU(directory: dir, maxBytes: cap)
        }
    }

    private static func evictDiskLRU(directory: URL, maxBytes: Int64) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int64, mtime: Date)] = []
        var total: Int64 = 0
        for url in urls where !url.hasDirectoryPath {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? .distantPast
            entries.append((url, size, mtime))
            total += size
        }
        guard total > maxBytes else { return }
        let target = Int64(Double(maxBytes) * 0.85)
        entries.sort { $0.mtime < $1.mtime }
        for entry in entries {
            guard total > target else { break }
            if (try? fm.removeItem(at: entry.url)) != nil {
                total -= entry.size
            }
        }
    }

    private func acquireSlot() async -> Bool {
        guard !Task.isCancelled else { return false }
        while activeDownloads >= maxConcurrentDownloads {
            let waiterID = UUID()
            let granted = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if Task.isCancelled {
                        continuation.resume(returning: false)
                        return
                    }
                    waiters[waiterID] = continuation
                    waiterOrder.append(waiterID)
                }
            } onCancel: {
                Task { await self.cancelWaiter(id: waiterID) }
            }
            if !granted || Task.isCancelled {
                return false
            }
        }
        activeDownloads += 1
        return true
    }

    private func cancelWaiter(id: UUID) {
        waiterOrder.removeAll { $0 == id }
        waiters.removeValue(forKey: id)?.resume(returning: false)
    }

    private func releaseSlot() {
        activeDownloads = max(0, activeDownloads - 1)
        while !waiterOrder.isEmpty {
            let nextID = waiterOrder.removeFirst()
            if let cont = waiters.removeValue(forKey: nextID) {
                cont.resume(returning: true)
                return
            }
        }
    }

    private func cacheKey(for item: RemoteItem, profileID: UUID, maxPixel: Int) -> String {
        let modifiedEpoch = Int(item.modified?.timeIntervalSince1970 ?? 0)
        let raw = "\(profileID.uuidString)|\(item.path)|\(item.size)|\(modifiedEpoch)|\(maxPixel)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func diskURL(for key: String) -> URL {
        cacheDirectory.appendingPathComponent("\(key).jpg")
    }
}
