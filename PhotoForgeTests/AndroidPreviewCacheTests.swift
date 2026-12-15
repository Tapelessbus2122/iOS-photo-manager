import Foundation
import UIKit
import XCTest
@testable import PhotoForge

final class AndroidPreviewCacheTests: XCTestCase {
    private var temporaryDirectory: URL!
    private var cacheDirectory: URL!
    private var profile: ServerProfile!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AndroidPreviewCacheTests-\(UUID().uuidString)", isDirectory: true)
        cacheDirectory = temporaryDirectory.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        profile = ServerProfile(id: UUID(), name: "Android", kind: .ftp, host: "example.test")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    func testNoOriginalFallbackWhenDerivativeIsMissingOrCorrupt() async throws {
        let originalPath = "/DCIM/photo.jpg"
        let validJPEG = makeJPEG()
        let derivative = makeDerivative(data: validJPEG)
        let provider = MockAndroidPreviewCacheProvider()
        provider.set(validJPEG, for: originalPath)
        let cache = AndroidPreviewCache(directoryURL: cacheDirectory)

        let missing = await cache.image(
            for: derivative, profile: profile, revision: "1", provider: provider
        )
        XCTAssertNil(missing)
        XCTAssertEqual(provider.downloadedPaths, [derivative.item.path])
        XCTAssertFalse(provider.downloadedPaths.contains(originalPath))

        provider.set(Data("corrupt".utf8), for: derivative.item.path)
        let corrupt = await cache.image(
            for: derivative, profile: profile, revision: "2", provider: provider
        )
        XCTAssertNil(corrupt)
        XCTAssertEqual(provider.downloadedPaths, [derivative.item.path, derivative.item.path])
        XCTAssertFalse(provider.downloadedPaths.contains(originalPath))
    }

    func testMemoryAndDiskHitsAndRevisionProfileAndOriginalInvalidation() async throws {
        let jpeg = makeJPEG()
        let derivative = makeDerivative(data: jpeg)
        let provider = MockAndroidPreviewCacheProvider()
        provider.set(jpeg, for: derivative.item.path)
        let firstCache = AndroidPreviewCache(directoryURL: cacheDirectory)

        let first = await firstCache.image(for: derivative, profile: profile, revision: "1", provider: provider)
        let memoryHit = await firstCache.image(for: derivative, profile: profile, revision: "1", provider: provider)
        XCTAssertNotNil(first)
        XCTAssertNotNil(memoryHit)
        XCTAssertEqual(provider.downloadedPaths.count, 1)

        let secondCache = AndroidPreviewCache(directoryURL: cacheDirectory)
        let diskHit = await secondCache.image(for: derivative, profile: profile, revision: "1", provider: provider)
        XCTAssertNotNil(diskHit)
        XCTAssertEqual(provider.downloadedPaths.count, 1, "A fresh actor must load the validated disk entry")

        let changedRevision = await secondCache.image(for: derivative, profile: profile, revision: "2", provider: provider)
        XCTAssertNotNil(changedRevision)
        XCTAssertEqual(provider.downloadedPaths.count, 2)

        var otherProfile = profile!
        otherProfile.id = UUID()
        let changedProfile = await secondCache.image(for: derivative, profile: otherProfile, revision: "2", provider: provider)
        XCTAssertNotNil(changedProfile)
        XCTAssertEqual(provider.downloadedPaths.count, 3)

        let changedOriginal = makeDerivative(data: jpeg, photoID: String(repeating: "b", count: 64))
        provider.set(jpeg, for: changedOriginal.item.path)
        let changedIdentity = await secondCache.image(for: changedOriginal, profile: profile, revision: "2", provider: provider)
        XCTAssertNotNil(changedIdentity)
        XCTAssertEqual(provider.downloadedPaths.count, 4)
    }

    func testConcurrentRequestsCoalesceAndDerivativeKindsStaySeparate() async throws {
        let jpeg = makeJPEG()
        let derivative = makeDerivative(data: jpeg)
        let provider = MockAndroidPreviewCacheProvider(delayNanoseconds: 100_000_000)
        provider.set(jpeg, for: derivative.item.path)
        let cache = AndroidPreviewCache(directoryURL: cacheDirectory)

        async let first = cache.image(for: derivative, profile: profile, revision: "1", provider: provider)
        async let second = cache.image(for: derivative, profile: profile, revision: "1", provider: provider)
        let images = await (first, second)
        XCTAssertNotNil(images.0)
        XCTAssertNotNil(images.1)
        XCTAssertEqual(provider.downloadedPaths.count, 1, "Same-key callers must share one download")

        let review = makeDerivative(data: jpeg, kind: .review)
        provider.set(jpeg, for: review.item.path)
        let reviewImage = await cache.image(for: review, profile: profile, revision: "1", provider: provider)
        XCTAssertNotNil(reviewImage)
        XCTAssertEqual(Set(provider.downloadedPaths), [derivative.item.path, review.item.path])
        XCTAssertEqual(provider.downloadedPaths.count, 2)
    }

    func testCorruptDiskEntryIsRemovedAndDownloadedAgain() async throws {
        let jpeg = makeJPEG()
        let derivative = makeDerivative(data: jpeg)
        let provider = MockAndroidPreviewCacheProvider()
        provider.set(jpeg, for: derivative.item.path)
        let firstCache = AndroidPreviewCache(directoryURL: cacheDirectory)
        let initial = await firstCache.image(for: derivative, profile: profile, revision: "1", provider: provider)
        XCTAssertNotNil(initial)

        let cachedFiles = try FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)
        let cachedFile = try XCTUnwrap(cachedFiles.first)
        XCTAssertEqual(cachedFiles.count, 1)
        try Data("not a jpeg".utf8).write(to: cachedFile)

        let secondCache = AndroidPreviewCache(directoryURL: cacheDirectory)
        let recovered = await secondCache.image(for: derivative, profile: profile, revision: "1", provider: provider)
        XCTAssertNotNil(recovered)
        XCTAssertEqual(provider.downloadedPaths.count, 2)
        XCTAssertEqual(try Data(contentsOf: cachedFile), jpeg)
    }

    func testInvalidJPEGAndOversizedRequestFailWithoutCachingOrOriginalRead() async throws {
        let provider = MockAndroidPreviewCacheProvider()
        let corruptData = Data("not a jpeg".utf8)
        let corrupt = makeDerivative(data: corruptData, width: 320, height: 240)
        provider.set(corruptData, for: corrupt.item.path)
        provider.set(makeJPEG(), for: "/DCIM/photo.jpg")
        let cache = AndroidPreviewCache(directoryURL: cacheDirectory)

        let corruptImage = await cache.image(for: corrupt, profile: profile, revision: "1", provider: provider)
        XCTAssertNil(corruptImage)
        XCTAssertEqual(provider.downloadedPaths, [corrupt.item.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDirectory.path))

        let oversized = makeDerivative(
            data: makeJPEG(),
            sizeOverride: Int64(AndroidPreviewCache.maximumEncodedBytes + 1)
        )
        let oversizedImage = await cache.image(for: oversized, profile: profile, revision: "1", provider: provider)
        XCTAssertNil(oversizedImage)
        XCTAssertEqual(provider.downloadedPaths.count, 1, "Oversized metadata must be rejected before connecting")
    }

    func testDecodedImageDimensionsAreBounded() async throws {
        let jpeg = makeJPEG(width: 5_000, height: 20)
        let derivative = makeDerivative(data: jpeg)
        let provider = MockAndroidPreviewCacheProvider()
        provider.set(jpeg, for: derivative.item.path)
        let cache = AndroidPreviewCache(directoryURL: cacheDirectory)

        let loaded = await cache.image(
            for: derivative, profile: profile, revision: "1", provider: provider
        )
        let image = try XCTUnwrap(loaded)
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertLessThanOrEqual(cgImage.width, AndroidPreviewCache.maximumDecodedDimension)
        XCTAssertLessThanOrEqual(cgImage.height, AndroidPreviewCache.maximumDecodedDimension)
        XCTAssertLessThanOrEqual(cgImage.width * cgImage.height, AndroidPreviewCache.maximumDecodedPixels)
        XCTAssertLessThan(cgImage.width, 5_000)
    }

    private func makeDerivative(data: Data,
                                kind: AndroidPreviewDerivativeKind = .thumbnail,
                                photoID: String = String(repeating: "a", count: 64),
                                width: Int? = nil,
                                height: Int? = nil,
                                sizeOverride: Int64? = nil) -> AndroidPreviewDerivative {
        let decoded = UIImage(data: data)
        let relativePath = AndroidPreviewHub.derivativeRelativePath(photoID: photoID, kind: kind)
        return AndroidPreviewDerivative(
            photoID: photoID,
            kind: kind,
            relativePath: relativePath,
            item: RemoteItem(
                name: "\(photoID).jpg",
                path: "/" + relativePath,
                isDirectory: false,
                size: sizeOverride ?? Int64(data.count),
                modified: nil
            ),
            width: width ?? decoded?.cgImage?.width ?? 320,
            height: height ?? decoded?.cgImage?.height ?? 240
        )
    }

    private func makeJPEG(width: Int = 320, height: Int = 240) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.jpegData(withCompressionQuality: 0.85) { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }
}

private final class MockAndroidPreviewCacheProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .ftp

    private let lock = NSLock()
    private var dataByPath: [String: Data] = [:]
    private var paths: [String] = []
    private let delayNanoseconds: UInt64

    init(delayNanoseconds: UInt64 = 0) {
        self.delayNanoseconds = delayNanoseconds
    }

    var downloadedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }

    func set(_ data: Data, for path: String) {
        lock.lock()
        dataByPath[path] = data
        lock.unlock()
    }

    func connect() async throws {}
    func disconnect() async {}
    func list(path: String) async throws -> [RemoteItem] { [] }

    func download(path: String, to localURL: URL,
                  progress: @escaping @Sendable (Double) -> Void) async throws {
        lock.lock()
        paths.append(path)
        let data = dataByPath[path]
        lock.unlock()
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        guard let data else { throw RemoteError.notFound(path) }
        try data.write(to: localURL)
        progress(1)
    }

    func upload(localURL: URL, to path: String,
                progress: @escaping @Sendable (Double) -> Void) async throws {}
    func createDirectory(path: String) async throws {}
    func remove(path: String, isDirectory: Bool) async throws {}
    func move(from: String, to: String) async throws {}
    func rename(from: String, to: String) async throws {}
}
