import Foundation
import XCTest
@testable import PhotoForge

private struct MockPhotoItem: Identifiable {
    let id: String
    let folder: String
    let name: String
    var isDirectory: Bool = false
}

final class RawCompanionPairerTests: XCTestCase {
    @MainActor
    func testPairingPreferenceDefaultsOffAndPersists() throws {
        let suiteName = "photoforge.test.pairing.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initial = PhotoPairingPreferences(defaults: defaults)
        XCTAssertFalse(initial.groupRawCompanionPairs)

        initial.groupRawCompanionPairs = true
        let reloaded = PhotoPairingPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.groupRawCompanionPairs)
    }

    func testPhotoFileFormatRecognizesHEIFAndHIF() {
        XCTAssertTrue(PhotoFileFormat.isRAW("DSC0001.ARW"))
        XCTAssertTrue(PhotoFileFormat.isCompanion("DSC0001.JPG"))
        XCTAssertTrue(PhotoFileFormat.isCompanion("DSC0001.JPEG"))
        XCTAssertTrue(PhotoFileFormat.isCompanion("DSC0001.HEIC"))
        XCTAssertTrue(PhotoFileFormat.isCompanion("DSC0001.HEIF"))
        XCTAssertTrue(PhotoFileFormat.isCompanion("DSC0001.HIF"))
        XCTAssertTrue(PhotoFileFormat.isPhoto("DSC0001.HIF"))
        XCTAssertTrue(PhotoFileFormat.isPhoto("DSC0001.HEIF"))
        XCTAssertFalse(PhotoFileFormat.isCompanion("DSC0001.ARW"))
        XCTAssertTrue(PhotoFileFormat.isSidecar("DSC0001.xmp"))
    }

    func testGroupingDisabledReturnsFlatUnpairedList() {
        let items = [
            MockPhotoItem(id: "1", folder: "/DCIM", name: "A001.JPG"),
            MockPhotoItem(id: "2", folder: "/DCIM", name: "A001.ARW"),
        ]
        let groups = RawCompanionPairer.group(
            items,
            enabled: false,
            folderPath: \.folder,
            filename: \.name,
            isDirectory: \.isDirectory
        )
        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(groups.allSatisfy { $0.badgeText == nil && !$0.hasPairedCompanions })
    }

    func testGroupingEnabledCollapsesRAWWithJPEGOrHEIFOrHIFAndSelectsRAWPrimary() {
        let items = [
            MockPhotoItem(id: "folder", folder: "/DCIM", name: "Sub", isDirectory: true),
            MockPhotoItem(id: "comp1", folder: "/DCIM", name: "DSC0001.HIF"),
            MockPhotoItem(id: "raw1", folder: "/DCIM", name: "DSC0001.ARW"),
            MockPhotoItem(id: "raw2", folder: "/DCIM", name: "DSC0002.CR3"),
            MockPhotoItem(id: "comp2", folder: "/DCIM", name: "DSC0002.HEIF"),
            MockPhotoItem(id: "solo", folder: "/DCIM", name: "DSC0003.JPG"),
            MockPhotoItem(id: "otherFolderComp", folder: "/Other", name: "DSC0001.JPG"),
        ]

        let groups = RawCompanionPairer.group(
            items,
            enabled: true,
            folderPath: \.folder,
            filename: \.name,
            isDirectory: \.isDirectory
        )

        XCTAssertEqual(groups.count, 5)
        XCTAssertEqual(groups[0].primary.id, "folder")
        XCTAssertEqual(groups[1].primary.id, "raw1")
        XCTAssertEqual(groups[1].badgeText, "RAW+HIF")
        XCTAssertEqual(groups[1].companions.map(\.id), ["comp1"])
        XCTAssertEqual(groups[2].primary.id, "raw2")
        XCTAssertEqual(groups[2].badgeText, "RAW+HEIF")
        XCTAssertEqual(groups[3].primary.id, "solo")
        XCTAssertNil(groups[3].badgeText)
        XCTAssertEqual(groups[4].primary.id, "otherFolderComp")

        let expanded = RawCompanionPairer.siblingItems(
            for: [items[2]],
            in: items,
            enabled: true,
            folderPath: \.folder,
            filename: \.name,
            isDirectory: \.isDirectory
        )
        XCTAssertEqual(Set(expanded.map(\.id)), Set(["raw1", "comp1"]))
    }

    func testPhotoCleanupPlannerModesPreserveSafeFiles() {
        let entries: [CleanupFileEntry] = [
            CleanupFileEntry(url: URL(fileURLWithPath: "/s/A001.ARW"), folderPath: "/s", sizeBytes: 40_000_000, isRejected: false),
            CleanupFileEntry(url: URL(fileURLWithPath: "/s/A001.HIF"), folderPath: "/s", sizeBytes: 5_000_000, isRejected: false),
            CleanupFileEntry(url: URL(fileURLWithPath: "/s/A001.xmp"), folderPath: "/s", sizeBytes: 2_000, isRejected: false),
            CleanupFileEntry(url: URL(fileURLWithPath: "/s/B002.ARW"), folderPath: "/s", sizeBytes: 42_000_000, isRejected: true),
            CleanupFileEntry(url: URL(fileURLWithPath: "/s/B002.JPG"), folderPath: "/s", sizeBytes: 6_000_000, isRejected: true),
            CleanupFileEntry(url: URL(fileURLWithPath: "/s/C003.JPG"), folderPath: "/s", sizeBytes: 4_000_000, isRejected: false),
            CleanupFileEntry(url: URL(fileURLWithPath: "/s/ORPHAN.xmp"), folderPath: "/s", sizeBytes: 3_000, isRejected: false),
        ]

        let rejectedPlan = PhotoCleanupPlanner.buildPlan(mode: .rejectedPhotos, entries: entries)
        XCTAssertEqual(Set(rejectedPlan.candidates.map(\.filename)), Set(["B002.ARW", "B002.JPG"]))
        XCTAssertEqual(rejectedPlan.totalBytes, 48_000_000)

        let orphanPlan = PhotoCleanupPlanner.buildPlan(mode: .orphanSidecars, entries: entries)
        XCTAssertEqual(orphanPlan.candidates.map(\.filename), ["ORPHAN.xmp"])
        XCTAssertEqual(orphanPlan.totalBytes, 3_000)

        let keepRawPlan = PhotoCleanupPlanner.buildPlan(mode: .companionKeepRawOnly, entries: entries)
        XCTAssertEqual(Set(keepRawPlan.candidates.map(\.filename)), Set(["A001.HIF", "B002.JPG"]))
        XCTAssertFalse(keepRawPlan.candidates.map(\.filename).contains("C003.JPG"))
        XCTAssertFalse(keepRawPlan.candidates.map(\.filename).contains("A001.ARW"))
    }
}
