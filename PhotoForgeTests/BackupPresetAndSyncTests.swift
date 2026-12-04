import Foundation
import XCTest
@testable import PhotoForge

final class BackupPresetAndSyncTests: XCTestCase {
    func testShouldTransferSyncModeMatrix() {
        let baseDate = Date(timeIntervalSince1970: 1_780_000_000)
        let rawSrc = BackupEntry(name: "IMG_0001.ARW", isDirectory: false, size: 50_000, modified: baseDate)
        let rawDstSame = BackupEntry(name: "IMG_0001.ARW", isDirectory: false, size: 50_000, modified: baseDate)
        let rawDstOlder = BackupEntry(name: "IMG_0001.ARW", isDirectory: false, size: 50_000, modified: baseDate.addingTimeInterval(-10))

        let xmpSrc = BackupEntry(name: "IMG_0001.xmp", isDirectory: false, size: 1_400, modified: baseDate)
        let xmpDstSame = BackupEntry(name: "IMG_0001.xmp", isDirectory: false, size: 1_400, modified: baseDate)
        let xmpDstSmaller = BackupEntry(name: "IMG_0001.xmp", isDirectory: false, size: 1_100, modified: baseDate)
        let xmpDstOlder = BackupEntry(name: "IMG_0001.xmp", isDirectory: false, size: 1_400, modified: baseDate.addingTimeInterval(-5))
        let xmpDstWithinTolerance = BackupEntry(name: "IMG_0001.xmp", isDirectory: false, size: 1_400, modified: baseDate.addingTimeInterval(-1.5))

        // Missing at destination always transfers as new
        XCTAssertEqual(BackupModel.shouldTransfer(source: rawSrc, destination: nil, syncMode: .missingOnly).transfer, true)
        XCTAssertEqual(BackupModel.shouldTransfer(source: rawSrc, destination: nil, syncMode: .missingOnly).isUpdate, false)

        // missingOnly skips all existing files
        XCTAssertFalse(BackupModel.shouldTransfer(source: xmpSrc, destination: xmpDstSmaller, syncMode: .missingOnly).transfer)

        // updateSidecars updates changed sidecars but skips media
        XCTAssertFalse(BackupModel.shouldTransfer(source: xmpSrc, destination: xmpDstSame, syncMode: .updateSidecars).transfer)
        XCTAssertFalse(BackupModel.shouldTransfer(source: xmpSrc, destination: xmpDstWithinTolerance, syncMode: .updateSidecars).transfer)
        let sizeChangedXMP = BackupModel.shouldTransfer(source: xmpSrc, destination: xmpDstSmaller, syncMode: .updateSidecars)
        XCTAssertTrue(sizeChangedXMP.transfer && sizeChangedXMP.isUpdate)
        let newerXMP = BackupModel.shouldTransfer(source: xmpSrc, destination: xmpDstOlder, syncMode: .updateSidecars)
        XCTAssertTrue(newerXMP.transfer && newerXMP.isUpdate)
        XCTAssertFalse(BackupModel.shouldTransfer(source: rawSrc, destination: rawDstOlder, syncMode: .updateSidecars).transfer)

        // updateModified updates media too when newer/different size
        XCTAssertFalse(BackupModel.shouldTransfer(source: rawSrc, destination: rawDstSame, syncMode: .updateModified).transfer)
        let newerRAW = BackupModel.shouldTransfer(source: rawSrc, destination: rawDstOlder, syncMode: .updateModified)
        XCTAssertTrue(newerRAW.transfer && newerRAW.isUpdate)
    }

    @MainActor
    func testBackupPresetStoreSaveResolveAndRecordRun() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-presets-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let drive = ExternalDrive(name: "CFexpress A", bookmarkData: Data([0x01, 0x02]))
        let profile = ServerProfile(name: "Studio NAS", kind: .smb, host: "nas.local", port: 445, username: "alex", basePath: "/photos")

        let preset = BackupPreset(
            name: "Card -> Studio NAS",
            mode: .backup,
            source: StorageLocationRef(.external(drive)),
            selection: [BackupPresetItem(name: "DCIM", path: "/DCIM", isDirectory: true)],
            destination: StorageLocationRef(.server(profile)),
            destinationPath: "/photos/2026",
            verifyCopies: true,
            syncMode: .updateSidecars
        )

        let store = BackupPresetStore(storageURL: storageURL)
        store.save(preset)
        store.recordRun(presetID: preset.id, summary: "Copied 120 files (4.2 GB)")

        let reloaded = BackupPresetStore(storageURL: storageURL)
        XCTAssertEqual(reloaded.presets.count, 1)
        let loaded = try XCTUnwrap(reloaded.presets.first)
        XCTAssertEqual(loaded.lastSummary, "Copied 120 files (4.2 GB)")
        XCTAssertNotNil(loaded.lastRunAt)
        XCTAssertEqual(loaded.source.resolve(drives: [drive], servers: [profile]), .external(drive))
        XCTAssertEqual(loaded.destination.resolve(drives: [drive], servers: [profile]), .server(profile))
        XCTAssertNil(loaded.source.resolve(drives: [], servers: [profile]))

        reloaded.delete(loaded.id)
        XCTAssertTrue(BackupPresetStore(storageURL: storageURL).presets.isEmpty)
    }

    func testBackupProgressThroughputAndETA() {
        var progress = BackupProgress(totalFiles: 10, completedFiles: 2, totalBytes: 100_000_000, completedBytes: 20_000_000)
        var lastDate: Date?
        var lastBytes: Int64 = 0

        let t0 = Date(timeIntervalSince1970: 1_000)
        progress.recordThroughputSample(at: t0, lastSampleDate: &lastDate, lastSampleBytes: &lastBytes)
        XCTAssertNil(progress.speedString)

        progress.completedBytes = 40_000_000 // +20 MB over 1.0s
        progress.recordThroughputSample(at: t0.addingTimeInterval(1.0), lastSampleDate: &lastDate, lastSampleBytes: &lastBytes)

        XCTAssertEqual(progress.bytesPerSecond, 20_000_000, accuracy: 1)
        XCTAssertNotNil(progress.speedString)
        XCTAssertEqual(progress.estimatedSecondsRemaining ?? 0, 3.0, accuracy: 0.1)
        XCTAssertEqual(progress.etaString, "~3s left")
    }
}
