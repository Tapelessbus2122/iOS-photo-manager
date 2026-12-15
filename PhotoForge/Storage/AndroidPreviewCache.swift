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

    private struct InFlight {
        let id: UUID
        let task: Task<UIImage?, Never>
    }

    private let memoryCache = NSCache<NSString, UIImage>()
    private let cacheDirectory: URL
    private var inFlight: [String: InFlight] = [:]
    private var activeDownloads = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let maxConcurrentDownloads = 2

    init(directoryURL: URL? = nil) {
        let defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AndroidPreviews", isDirectory: true)
        cacheDirectory = directoryURL ?? defaultDirectory
        memoryCache.countLimit = 200
        memoryCache.totalCostLimit = 64 * 1_024 * 1_024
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
        if let image = loadFromDisk(key: key) {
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
        await acquireDownloadSlot()
        defer { releaseDownloadSlot() }
        guard !Task.isCancelled else { return nil }
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-android-preview-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        do {
            try await provider.connect()
            try await provider.download(path: derivative.item.path, to: temporaryURL) { _ in }
            guard !Task.isCancelled else { return nil }
            let attributes = try FileManager.default.attributesOfItem(atPath: temporaryURL.path)
            guard let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
                  fileSize == derivative.size,
                  fileSize > 0,
                  fileSize <= Int64(Self.maximumEncodedBytes) else { return nil }
            let data = try Data(contentsOf: temporaryURL)
            guard data.count == Int(derivative.size),
                  let image = Self.decodeJPEG(data: data) else { return nil }
            guard !Task.isCancelled else { return nil }
            setInMemory(image, key: key)
            saveToDisk(data: data, key: key)
            return image
        } catch {
            return nil
        }
    }

    private func acquireDownloadSlot() async {
        while activeDownloads >= maxConcurrentDownloads {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        activeDownloads += 1
    }

    private func releaseDownloadSlot() {
        activeDownloads = max(0, activeDownloads - 1)
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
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

    private func loadFromDisk(key: String) -> UIImage? {
        let url = diskURL(for: key)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              size > 0, size <= Int64(Self.maximumEncodedBytes),
              let data = try? Data(contentsOf: url) else { return nil }
        guard let image = Self.decodeJPEG(data: data) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return image
    }

    private func saveToDisk(data: Data, key: String) {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try data.write(to: diskURL(for: key), options: .atomic)
        } catch {
            // A memory hit remains useful when the caches directory is unavailable.
        }
    }

    private func setInMemory(_ image: UIImage, key: String) {
        let width = Int(image.cgImage?.width ?? 0)
        let height = Int(image.cgImage?.height ?? 0)
        let cost = width > 0 && height > 0 ? width * height * 4 : 0
        memoryCache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private static func decodeJPEG(data: Data) -> UIImage? {
        guard data.count > 3, data.count <= maximumEncodedBytes,
              data[0] == 0xff, data[1] == 0xd8, data[2] == 0xff,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let widthNumber = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let heightNumber = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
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
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0,
              image.width <= maximumDecodedDimension,
              image.height <= maximumDecodedDimension,
              image.width <= maximumDecodedPixels / image.height else { return nil }
        return UIImage(cgImage: image)
    }
}
