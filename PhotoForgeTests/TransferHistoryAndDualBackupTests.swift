import Foundation
import XCTest
@testable import PhotoForge

final class TransferHistoryAndDualBackupTests: XCTestCase {
    @MainActor
    func testTransferHistoryStoreCapsAt200PersistsAndFindsVerifiedDate() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("transfer-history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = TransferHistoryStore(storageURL: url)
        let base = Date(timeIntervalSince1970: 1_790_000_000)

        for index in 0..<215 {
            store.record(TransferHistoryEntry(
                startedAt: base.addingTimeInterval(Double(index) * 60),
                finishedAt: base.addingTimeInterval(Double(index) * 60 + 10),
                kind: index % 2 == 0 ? .backup : .dualBackup,
                sourceTitle: index == 210 ? "Imola GP · Qualifying" : "Card \(index)",
                destinationTitle: "Primary SSD",
                secondaryDestinationTitle: index % 2 == 0 ? nil : "Studio NAS",
                filesTransferred: 50,
                filesFailed: 0,
                bytesTransferred: 500_000_000,
                verifiedFiles: 50,
                sha256Verified: true,
                cancelled: false,
                presetName: "Trackside Dual"
            ))
        }

        XCTAssertEqual(store.entries.count, TransferHistoryStore.maxEntries)
        XCTAssertEqual(store.entries.first?.sourceTitle, "Card 214")

        // Unverified / failed / cancelled should not count as verified backup date
        store.record(TransferHistoryEntry(
            startedAt: base.addingTimeInterval(50_000),
            finishedAt: base.addingTimeInterval(50_010),
            kind: .motorsportDualBackup,
            sourceTitle: "Imola GP · Race",
            destinationTitle: "Primary SSD",
            secondaryDestinationTitle: "Backup SSD",
            filesTransferred: 10,
            filesFailed: 1,
            bytesTransferred: 100_000_000,
            verifiedFiles: 9,
            sha256Verified: true,
            cancelled: false
        ))

        let matchedDate = store.lastVerifiedBackupDate(matchingSourceContains: "Imola GP")
        XCTAssertEqual(matchedDate, base.addingTimeInterval(210 * 60 + 10))

        let csv = store.exportCSV()
        XCTAssertTrue(csv.contains("Finished At,Started At,Kind,Source"))
        XCTAssertTrue(csv.contains("Imola GP · Qualifying"))

        let jsonData = try store.exportJSON()
        let decoded = try JSONDecoder().decode([TransferHistoryEntry].self, from: jsonData)
        XCTAssertEqual(decoded.count, TransferHistoryStore.maxEntries)

        let reloaded = TransferHistoryStore(storageURL: url)
        XCTAssertEqual(reloaded.entries.count, TransferHistoryStore.maxEntries)
    }

    @MainActor
    func testBackupPresetBackwardCompatibleDecodeAndSecondaryDestinationRoundTrip() throws {
        // Legacy preset JSON without secondaryDestination fields
        let legacyJSON = """
        {
          "id": "33333333-3333-3333-3333-333333333333",
          "name": "Legacy Preset",
          "mode": "backup",
          "source": {"kind": "local", "id": null, "fallbackTitle": "On This iPad"},
          "selection": [],
          "destination": {"kind": "local", "id": null, "fallbackTitle": "On This iPad"},
          "destinationPath": "/Backups",
          "verifyCopies": true,
          "syncMode": "missingOnly"
        }
        """
        let legacyDecoded = try JSONDecoder().decode(BackupPreset.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyDecoded.name, "Legacy Preset")
        XCTAssertNil(legacyDecoded.secondaryDestination)
        XCTAssertNil(legacyDecoded.secondaryDestinationPath)

        // New dual-destination preset save/reload
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-presets-dual-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let drive1 = ExternalDrive(name: "SSD A", bookmarkData: Data([0x01]))
        let drive2 = ExternalDrive(name: "SSD B", bookmarkData: Data([0x02]))
        let dualPreset = BackupPreset(
            name: "Card -> Dual SSD",
            mode: .backup,
            source: StorageLocationRef(.local),
            selection: [BackupPresetItem(name: "DCIM", path: "/DCIM", isDirectory: true)],
            destination: StorageLocationRef(.external(drive1)),
            destinationPath: "/Primary",
            secondaryDestination: StorageLocationRef(.external(drive2)),
            secondaryDestinationPath: "/Secondary",
            verifyCopies: true,
            syncMode: .missingOnly
        )

        let store = BackupPresetStore(storageURL: url)
        store.save(dualPreset)

        let reloaded = BackupPresetStore(storageURL: url)
        let loaded = try XCTUnwrap(reloaded.presets.first)
        XCTAssertEqual(loaded.secondaryDestination, StorageLocationRef(.external(drive2)))
        XCTAssertEqual(loaded.secondaryDestinationPath, "/Secondary")

        // Moving should reject secondary destination when applying preset or clear it
        let model = BackupModel()
        model.setSecondaryDestination(.external(drive2), path: "/Secondary")
        XCTAssertNotNil(model.secondaryDestination)
        model.mode = .move
        XCTAssertNil(model.secondaryDestination)
        XCTAssertEqual(model.secondaryDestinationPath, "/")
    }
}
