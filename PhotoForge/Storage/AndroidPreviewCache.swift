import CryptoKit
import Foundation
import ImageIO
import UIKit

actor AndroidPreviewCache {
    static let shared = AndroidPreviewCache()

    static let maximumEncodedBytes = 64 * 1_024 * 1_024
    static let maximumSourceDimension = 16_384
    static let maximumSourcePixels = 200_000_000
    static let maximumDecodedDimension = 4_096
    static let maximumDecodedPixels = 16_777_216
    static let maximumDiskBytes: Int64 = 200 * 1_024 * 1_024

    private struct InFlight {
        let id: UUID
        let task: Task<UIImage?, Never>
    }

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Never>
    }

    private final class MemoryWarningToken: @unchecked Sendable {
        private let token: NSObjectProtocol
        init(handler: @escaping @Sendable () -> Void) {
            self.token = NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: nil
            ) { _ in
                handler()
            }
        }
        deinit {
            NotificationCenter.default.removeObserver(token)
        }
    }

    private let memoryCache = NSCache<NSString, UIImage>()
    private let cacheDirectory: URL
    private var inFlight: [String: InFlight] = [:]
    private var activeDownloads = 0
    private var waiters: [Waiter] = []
    private let maxConcurrentDownloads = 2
    private var savesSinceLastEviction = 0
    private var memoryWarningToken: MemoryWarningToken?

    init(directoryURL: URL? = nil) {
        let defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AndroidPreviews", isDirectory: true)
        cacheDirectory = directoryURL ?? defaultDirectory
        memoryCache.countLimit = 200
        memoryCache.totalCostLimit = 64 * 1_024 * 1_024
        final class WeakCacheRef: @unchecked Sendable {
            weak var cache: NSCache<NSString, UIImage>?
            init(_ cache: NSCache<NSString, UIImage>) { self.cache = cache }
        }
        let cacheRef = WeakCacheRef(self.memoryCache)
        memoryWarningToken = MemoryWarningToken {
            cacheRef.cache?.removeAllObjects()
        }
    }

    /// Convenience entry point for a foreground controller. Tests and view models
    /// that already own a connection can use the provider-injecting overload.
    func image(for derivative: AndroidPreviewDerivative,
               profile: ServerProfile,
               revision: String) async -> UIImage? {
        let provider = await MainActor.run {
            ServerStore.shared.provider(for: profile)
        }
        return await image(for: derivative, profile: profile, revision: revision, provider: provider)
    }

    /// Loads only the canonical thumbnail or review JPEG. There is deliberately
    /// no entry/original parameter that could be used as a download fallback.
    func image(for derivative: AndroidPreviewDerivative,
               profile: ServerProfile,
               revision: String,
               provider: RemoteProvider) async -> UIImage? {
        guard Self.isValidRequest(derivative, revision: revision) else { return nil }
        let key = Self.cacheKey(for: derivative, profileID: profile.id, revision: revision)
        if let image = memoryCache.object(forKey: key as NSString) { return image }

        let targetURL = diskURL(for: key)
        if let image = await loadFromDisk(diskURL: targetURL) {
            setInMemory(image, key: key)
            return image
        }
        if let existing = inFlight[key] { return await existing.task.value }

        let id = UUID()
        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.fetchAndCache(derivative, key: key, provider: provider)
        }
        inFlight[key] = InFlight(id: id, task: task)
        let result = await task.value
        if inFlight[key]?.id == id { inFlight.removeValue(forKey: key) }
        return result
    }

    func removeAll() {
        for request in inFlight.values { request.task.cancel() }
        inFlight.removeAll()
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    private func fetchAndCache(_ derivative: AndroidPreviewDerivative,
                               key: String,
                               provider: RemoteProvider) async -> UIImage? {
        guard await acquireDownloadSlot() else { return nil }
        defer { releaseDownloadSlot() }
        guard !Task.isCancelled else { return nil }
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-android-preview-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        do {
            try await provider.connect()
            guard !Task.isCancelled else { return nil }
            try await provider.download(path: derivative.item.path, to: temporaryURL) { _ in }
            guard !Task.isCancelled else { return nil }

            let expectedSize = derivative.size
            let decoded: UIImage? = await Task.detached(priority: .utility) {
                let attributes = try? FileManager.default.attributesOfItem(atPath: temporaryURL.path)
                guard let fileSize = (attributes?[.size] as? NSNumber)?.int64Value,
                      fileSize == expectedSize,
                      fileSize > 3,
                      fileSize <= Int64(Self.maximumEncodedBytes) else {
                    return nil
                }
                return Self.decodeJPEG(fileURL: temporaryURL)
            }.value

            guard let image = decoded else { return nil }
            guard !Task.isCancelled else { return nil }
            setInMemory(image, key: key)

            let destURL = diskURL(for: key)
            let dirURL = cacheDirectory
            var shouldEvict = false
            savesSinceLastEviction += 1
            if savesSinceLastEviction >= 30 {
                savesSinceLastEviction = 0
                shouldEvict = true
            }
            do {
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: destURL.path) {
                    try FileManager.default.removeItem(at: destURL)
                }
                try FileManager.default.moveItem(at: temporaryURL, to: destURL)
                if shouldEvict {
                    Task.detached(priority: .utility) {
                        Self.evictDiskCacheIfNeeded(in: dirURL, cap: Self.maximumDiskBytes)
                    }
                }
            } catch {
                // Memory hit remains usable if moving to disk fails.
            }
            return image
        } catch {
            return nil
        }
    }

    private func acquireDownloadSlot() async -> Bool {
        while activeDownloads >= maxConcurrentDownloads {
            if Task.isCancelled { return false }
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if Task.isCancelled {
                        continuation.resume()
                        return
                    }
                    waiters.append(Waiter(id: waiterID, continuation: continuation))
                }
            } onCancel: {
                Task { await self.cancelWaiter(waiterID) }
            }
            if Task.isCancelled { return false }
        }
        if Task.isCancelled { return false }
        activeDownloads += 1
        return true
    }

    private func cancelWaiter(_ id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let removed = waiters.remove(at: idx)
            removed.continuation.resume()
        }
    }

    private func releaseDownloadSlot() {
        activeDownloads = max(0, activeDownloads - 1)
        if !waiters.isEmpty {
            waiters.removeFirst().continuation.resume()
        }
    }

    private static func isValidRequest(_ derivative: AndroidPreviewDerivative,
                                       revision: String) -> Bool {
        guard !revision.isEmpty, revision.utf8.count <= 128,
              derivative.size > 0, derivative.size <= Int64(maximumEncodedBytes),
              derivative.width > 0, derivative.height > 0,
              derivative.width <= maximumSourceDimension,
              derivative.height <= maximumSourceDimension,
              derivative.width <= maximumSourcePixels / derivative.height,
              !derivative.item.isDirectory else { return false }
        let expectedRelativePath = AndroidPreviewHub.derivativeRelativePath(
            photoID: derivative.photoID,
            kind: derivative.kind
        )
        return derivative.relativePath == expectedRelativePath
            && derivative.item.path == "/" + expectedRelativePath
            && derivative.item.name == "\(derivative.photoID).jpg"
    }

    private static func cacheKey(for derivative: AndroidPreviewDerivative,
                                 profileID: UUID,
                                 revision: String) -> String {
        let raw = [
            profileID.uuidString,
            derivative.photoID,
            revision,
            derivative.kind.rawValue,
            derivative.relativePath,
            String(derivative.size),
        ].joined(separator: "|")
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func diskURL(for key: String) -> URL {
        cacheDirectory.appendingPathComponent("\(key).jpg")
    }

    private func loadFromDisk(diskURL: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: diskURL.path),
                  let size = (attributes[.size] as? NSNumber)?.int64Value,
                  size > 3, size <= Int64(Self.maximumEncodedBytes) else {
                return nil
            }
            guard let image = Self.decodeJPEG(fileURL: diskURL) else {
                try? FileManager.default.removeItem(at: diskURL)
                return nil
            }
            return image
        }.value
    }

    private func setInMemory(_ image: UIImage, key: String) {
        let width = Int(image.cgImage?.width ?? 0)
        let height = Int(image.cgImage?.height ?? 0)
        let cost = width > 0 && height > 0 ? width * height * 4 : 0
        memoryCache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private static func hasJPEGHeader(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 3), header.count == 3 else { return false }
        return header[0] == 0xff && header[1] == 0xd8 && header[2] == 0xff
    }

    private static func decodeJPEG(fileURL: URL) -> UIImage? {
        autoreleasepool {
            guard hasJPEGHeader(at: fileURL),
                  let source = CGImageSourceCreateWithURL(
                    fileURL as CFURL,
                    [kCGImageSourceShouldCache: false] as CFDictionary
                  ),
                  CGImageSourceGetCount(source) == 1,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let widthNumber = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let heightNumber = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
                return nil
            }
            let width = widthNumber.intValue
            let height = heightNumber.intValue
            guard width > 0, height > 0,
                  width <= maximumSourceDimension, height <= maximumSourceDimension,
                  width <= maximumSourcePixels / height else { return nil }

            let dimensionScale = Double(maximumDecodedDimension) / Double(max(width, height))
            let pixelScale = (Double(maximumDecodedPixels) / Double(width * height)).squareRoot()
            let scale = min(1, dimensionScale, pixelScale)
            let maxPixelSize = max(1, Int((Double(max(width, height)) * scale).rounded(.down)))
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  image.width > 0, image.height > 0,
                  image.width <= maximumDecodedDimension,
                  image.height <= maximumDecodedDimension,
                  image.width <= maximumDecodedPixels / image.height else { return nil }
            return UIImage(cgImage: image)
        }
    }

    private static func evictDiskCacheIfNeeded(in directory: URL, cap: Int64) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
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
        guard total > cap else { return }
        let target = Int64(Double(cap) * 0.8)
        items.sort { $0.mtime < $1.mtime }
        for item in items {
            guard total > target else { break }
            if (try? fm.removeItem(at: item.url)) != nil {
                total -= item.size
            }
        }
    }
}
