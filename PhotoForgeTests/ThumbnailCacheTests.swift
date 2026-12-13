import Foundation
import UIKit
import XCTest
@testable import PhotoForge

final class ThumbnailCacheTests: XCTestCase {
    private func makeSamplePNG(color: UIColor, size: CGSize = CGSize(width: 400, height: 300)) -> Data {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.pngData { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testDiskCachePersistsAcrossInstancesAndInvalidatesOnFileChange() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-thumb-cache-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("Cache", isDirectory: true)
        let imgURL = tmp.appendingPathComponent("TRACK_001.png")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try makeSamplePNG(color: .systemRed).write(to: imgURL)

        let cacheA = ThumbnailDiskCache(directoryURL: cacheDir)
        let first = try XCTUnwrap(cacheA.load(url: imgURL, maxPixel: 240))
        XCTAssertGreaterThan(first.size.width, 0)
        cacheA.flushPendingWrites()

        let usageAfterFirst = cacheA.currentDiskUsageBytes()
        XCTAssertGreaterThan(usageAfterFirst, 0)

        // Fresh cache instance (empty RAM) must hit disk cache cleanly
        let cacheB = ThumbnailDiskCache(directoryURL: cacheDir)
        let second = try XCTUnwrap(cacheB.load(url: imgURL, maxPixel: 240))
        XCTAssertGreaterThan(second.size.width, 0)

        // Overwriting file with different size/mtime must produce a new cache entry (automatic invalidation)
        let biggerData = makeSamplePNG(color: .systemGreen, size: CGSize(width: 640, height: 480))
        try biggerData.write(to: imgURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: imgURL.path)

        let third = try XCTUnwrap(cacheB.load(url: imgURL, maxPixel: 240))
        XCTAssertGreaterThan(third.size.width, 0)
        cacheB.flushPendingWrites()

        let cachedFiles = try FileManager.default.contentsOfDirectory(atPath: cacheDir.path)
        XCTAssertEqual(cachedFiles.count, 2, "Modified file should generate a distinct cache key instead of serving stale entry")

        // clearCache removes all disk entries
        cacheB.clearCache()
        XCTAssertEqual(cacheB.currentDiskUsageBytes(), 0)
    }

    func testLRUEvictionRemovesOldestEntriesWhenOverCap() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-thumb-lru-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // ThumbnailDiskCache enforces a minimum cap floor of 1 MB (1_048_576 bytes).
        let capBytes: Int64 = 1_048_576
        let cache = ThumbnailDiskCache(directoryURL: cacheDir, maxBytesProvider: { capBytes })

        // Write 4 synthetic 400 KB cache files (~1.6 MB total) with staggered modification dates
        let chunk = Data(repeating: 0xAB, count: 400_000)
        let now = Date()
        for idx in 0..<4 {
            let fileURL = cacheDir.appendingPathComponent("entry_\(idx).jpg")
            try chunk.write(to: fileURL)
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(TimeInterval(-3600 * (4 - idx)))],
                ofItemAtPath: fileURL.path
            )
        }

        XCTAssertGreaterThan(cache.currentDiskUsageBytes(), capBytes)
        let removed = cache.evictIfNeededSynchronously()
        XCTAssertGreaterThanOrEqual(removed, 2)
        XCTAssertLessThanOrEqual(cache.currentDiskUsageBytes(), capBytes)

        // Oldest entry (entry_0) must be evicted while newest entry (entry_3) remains
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDir.appendingPathComponent("entry_0.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheDir.appendingPathComponent("entry_3.jpg").path))
    }
}
