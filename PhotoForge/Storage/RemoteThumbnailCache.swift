import CryptoKit
import Foundation
import ImageIO
import UIKit

actor RemoteThumbnailCache {
    static let shared = RemoteThumbnailCache()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let maxConcurrentDownloads = 2
    private let maxAutoDownloadBytes: Int64 = 120 * 1024 * 1024

    private var activeDownloads = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("RemoteThumbnails", isDirectory: true)
    }

    func thumbnail(for item: RemoteItem,
                   on profile: ServerProfile,
                   maxPixel: CGFloat = 360) async -> UIImage? {
        guard !item.isDirectory else { return nil }
        let key = cacheKey(for: item, profileID: profile.id, maxPixel: maxPixel)

        if let cached = memoryCache.object(forKey: key as NSString) {
            return cached
        }
        if let diskImage = loadFromDisk(key: key) {
            memoryCache.setObject(diskImage, forKey: key as NSString)
            return diskImage
        }
        if item.size > maxAutoDownloadBytes {
            return nil
        }

        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.fetchAndCache(item: item, profile: profile, maxPixel: maxPixel, key: key)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight.removeValue(forKey: key)
        return result
    }

    func clearCache() {
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    private func fetchAndCache(item: RemoteItem,
                               profile: ServerProfile,
                               maxPixel: CGFloat,
                               key: String) async -> UIImage? {
        await acquireSlot()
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

            let rendered = await Task.detached(priority: .utility) { () -> (UIImage, Data?)? in
                guard let source = CGImageSourceCreateWithURL(temporary as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                ]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    return nil
                }
                let image = UIImage(cgImage: cgImage)
                let jpeg = image.jpegData(compressionQuality: 0.78)
                return (image, jpeg)
            }.value

            guard let (image, jpeg) = rendered else { return nil }
            memoryCache.setObject(image, forKey: key as NSString)
            if let jpeg {
                saveToDisk(data: jpeg, key: key)
            }
            return image
        } catch {
            return nil
        }
    }

    private func acquireSlot() async {
        while activeDownloads >= maxConcurrentDownloads {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        activeDownloads += 1
    }

    private func releaseSlot() {
        activeDownloads = max(0, activeDownloads - 1)
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        }
    }

    private func cacheKey(for item: RemoteItem, profileID: UUID, maxPixel: CGFloat) -> String {
        let modifiedEpoch = Int(item.modified?.timeIntervalSince1970 ?? 0)
        let raw = "\(profileID.uuidString)|\(item.path)|\(item.size)|\(modifiedEpoch)|\(Int(maxPixel))"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func diskURL(for key: String) -> URL {
        cacheDirectory.appendingPathComponent("\(key).jpg")
    }

    private func loadFromDisk(key: String) -> UIImage? {
        let url = diskURL(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func saveToDisk(data: Data, key: String) {
        let directory = cacheDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: diskURL(for: key), options: .atomic)
    }
}
