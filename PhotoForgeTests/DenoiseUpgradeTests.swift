import Foundation
import XCTest
@testable import PhotoForge

final class DenoiseUpgradeTests: XCTestCase {
    func testDenoiseSettingsClampingISOAndStrengthBlend() {
        var settings = DenoiseSettings(strength: 1.5, isoOverride: nil)
        XCTAssertEqual(settings.clampedStrength, 1.0, accuracy: 0.0001)
        XCTAssertEqual(settings.effectiveISO(exifISO: 3200), 3200, accuracy: 0.0001)
        XCTAssertEqual(settings.effectiveISO(exifISO: 10), 50, accuracy: 0.0001)

        settings.strength = -0.2
        XCTAssertEqual(settings.clampedStrength, 0.0, accuracy: 0.0001)

        settings.isoOverride = 12800
        XCTAssertEqual(settings.effectiveISO(exifISO: 400), 12800, accuracy: 0.0001)
        XCTAssertFalse(settings.isDefault)

        let original: [Float] = [0.2, 0.4, 0.8]
        let denoised: [Float] = [0.6, 0.8, 0.4]

        XCTAssertEqual(DenoiseSettings.blend(original: original, denoised: denoised, strength: 0.0), original)
        XCTAssertEqual(DenoiseSettings.blend(original: original, denoised: denoised, strength: 1.0), denoised)

        let half = DenoiseSettings.blend(original: original, denoised: denoised, strength: 0.5)
        XCTAssertEqual(half[0], 0.4, accuracy: 0.0001)
        XCTAssertEqual(half[1], 0.6, accuracy: 0.0001)
        XCTAssertEqual(half[2], 0.6, accuracy: 0.0001)
    }

    @MainActor
    func testDenoiseQueuePersistenceRestoresRunningAsQueuedAndPrunesMissingFiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("denoise-queue-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let existingRAW = dir.appendingPathComponent("frame_001.arw")
        let missingRAW = dir.appendingPathComponent("missing.arw")
        try Data("fake-raw".utf8).write(to: existingRAW)

        let persistenceURL = dir.appendingPathComponent("queue.json")
        let jobs = [
            DenoiseJob(
                url: existingRAW,
                model: .treeNetHeavy,
                settings: DenoiseSettings(strength: 0.75, isoOverride: 6400),
                usesCustomTuning: true,
                status: .running,
                progress: 0.42
            ),
            DenoiseJob(
                url: missingRAW,
                model: .treeNetLight,
                status: .queued
            )
        ]

        DenoiseQueue.savePersistedJobs(jobs, to: persistenceURL)
        let restored = DenoiseQueue(persistenceURL: persistenceURL)

        XCTAssertEqual(restored.jobs.count, 1)
        let job = try XCTUnwrap(restored.jobs.first)
        XCTAssertEqual(job.url.standardizedFileURL, existingRAW.standardizedFileURL)
        XCTAssertEqual(job.status, .queued)
        XCTAssertEqual(job.progress, 0)
        XCTAssertEqual(job.model, .treeNetHeavy)
        XCTAssertEqual(job.settings.strength, 0.75, accuracy: 0.001)
        XCTAssertEqual(job.settings.isoOverride, 6400)
        XCTAssertTrue(job.usesCustomTuning)
    }
}
