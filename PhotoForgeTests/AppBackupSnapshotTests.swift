import Foundation
import XCTest
@testable import PhotoForge

final class AppBackupSnapshotTests: XCTestCase {
    @MainActor
    func testSnapshotJSONRoundTripBackwardDecodeValidationAndZeroKeychainSecrets() throws {
        // 1. Minimal legacy JSON decodes cleanly with backward-compatible defaults
        let minimalJSON = """
        {
          "format": "com.tapelessbus.photoforge.app-snapshot",
          "schemaVersion": 1,
          "groupRawCompanionPairs": false
        }
        """
        let minimal = try JSONDecoder().decode(PhotoForgeAppSnapshot.self, from: Data(minimalJSON.utf8))
        XCTAssertNoThrow(try minimal.validate())
        XCTAssertEqual(minimal.schemaVersion, 1)
        XCTAssertNil(minimal.gearPlanner)
        XCTAssertTrue(minimal.backupPresets.isEmpty)
        XCTAssertTrue(minimal.transferHistory.isEmpty)
        XCTAssertTrue(minimal.serverProfiles.isEmpty)
        XCTAssertEqual(minimal.groupRawCompanionPairs, false)

        // Wrong format or future schema version throws
        let wrongFormatJSON = """
        {
          "format": "com.example.other",
          "schemaVersion": 1
        }
        """
        let wrongFormat = try JSONDecoder().decode(PhotoForgeAppSnapshot.self, from: Data(wrongFormatJSON.utf8))
        XCTAssertThrowsError(try wrongFormat.validate())

        let futureVersionJSON = """
        {
          "format": "com.tapelessbus.photoforge.app-snapshot",
          "schemaVersion": 99
        }
        """
        let futureSnapshot = try JSONDecoder().decode(PhotoForgeAppSnapshot.self, from: Data(futureVersionJSON.utf8))
        XCTAssertThrowsError(try futureSnapshot.validate())

        // 2. Full snapshot round-trip + merge across isolated stores + zero Keychain secret check
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-snapshot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let gearURL = tmpDir.appendingPathComponent("gear.json")
        let backupURL = tmpDir.appendingPathComponent("backups.json")
        let historyURL = tmpDir.appendingPathComponent("history.json")
        let suiteName = "photoforge.snapshot.prefs.\(UUID().uuidString)"
        let prefsDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { prefsDefaults.removePersistentDomain(forName: suiteName) }

        let gearStore = GearPlannerStore(storageURL: gearURL)
        gearStore.upsertInventoryItem(GearItem(
            name: "Sony A9 III",
            category: .cameraBody,
            weightGrams: 702,
            isEssential: true,
            brand: "Sony",
            serialNumber: "SN-999111",
            purchasePrice: 5998,
            currencyCode: "USD"
        ))
        let gearSnapshot = gearStore.currentSnapshot()

        let server = ServerProfile(
            name: "Trackside SFTP",
            kind: .sftp,
            host: "nas.example.com",
            port: 22,
            username: "photographer",
            basePath: "/srv/photos"
        )

        let backupStore = BackupPresetStore(storageURL: backupURL)
        let preset = BackupPreset(
            name: "Daily Card Backup",
            mode: .backup,
            source: StorageLocationRef(.local),
            selection: [BackupPresetItem(name: "DCIM", path: "/DCIM", isDirectory: true)],
            destination: StorageLocationRef(.server(server)),
            destinationPath: "/srv/photos/daily",
            verifyCopies: true,
            syncMode: .updateSidecars
        )
        backupStore.save(preset)

        let historyStore = TransferHistoryStore(storageURL: historyURL)
        let historyEntry = TransferHistoryEntry(
            startedAt: Date(timeIntervalSince1970: 1_790_000_000),
            finishedAt: Date(timeIntervalSince1970: 1_790_000_120),
            kind: .dualBackup,
            sourceTitle: "Card A",
            destinationTitle: "Trackside SFTP",
            secondaryDestinationTitle: "Portable SSD",
            filesTransferred: 45,
            filesFailed: 0,
            bytesTransferred: 1_200_000_000,
            verifiedFiles: 45,
            sha256Verified: true
        )
        historyStore.record(historyEntry)

        let pairingPrefs = PhotoPairingPreferences(defaults: prefsDefaults)
        pairingPrefs.groupRawCompanionPairs = true

        let msEvent = MotorsportEvent(name: "Monza Test", track: "Monza", date: Date(timeIntervalSince1970: 1_790_000_000))
        let msProfile = MotorsportProfile(
            events: [msEvent],
            tracksidePins: [:],
            gpxTracks: [:],
            cameraClockOffsets: [:]
        )

        let appearanceSnap = AppearancePreferencesSnapshot(
            themePreset: .midnight,
            customAccentHex: "#33AAFF",
            backgroundOpacity: 0.72,
            backgroundBlur: 4.0
        )

        let exportedSnapshot = PhotoForgeAppSnapshot(
            appVersion: "1.11.2",
            gearPlanner: gearSnapshot,
            motorsportProfile: msProfile,
            motorsportMetadataPresets: [
                MotorsportMetadataPreset(
                    name: "GT3 Preset",
                    metadata: MotorsportPhotoMetadata(carClass: "GT3", position: "Parabolica")
                )
            ],
            backupPresets: backupStore.presets,
            transferHistory: historyStore.entries,
            serverProfiles: [server],
            appearance: appearanceSnap,
            groupRawCompanionPairs: pairingPrefs.groupRawCompanionPairs
        )

        let data = try AppBackupSnapshotManager.encodeSnapshot(exportedSnapshot)
        let jsonString = try XCTUnwrap(String(data: data, encoding: .utf8))
        let rootDict = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let serversArray = try XCTUnwrap(rootDict["serverProfiles"] as? [[String: Any]])
        let firstServerKeys = Set(try XCTUnwrap(serversArray.first).keys)
        XCTAssertTrue(jsonString.contains("nas.example.com"))
        XCTAssertFalse(jsonString.contains("sshPrivateKey"))
        XCTAssertFalse(jsonString.contains("sshPassphrase"))
        XCTAssertFalse(firstServerKeys.contains("password"))
        XCTAssertFalse(firstServerKeys.contains("privateKey"))

        let snapshotURL = tmpDir.appendingPathComponent("snapshot.json")
        try data.write(to: snapshotURL, options: .atomic)
        let loaded = try AppBackupSnapshotManager.loadSnapshot(from: snapshotURL)

        XCTAssertEqual(loaded.appVersion, "1.11.2")
        XCTAssertEqual(loaded.gearPlanner?.inventory.first?.serialNumber, "SN-999111")
        XCTAssertEqual(loaded.motorsportProfile?.events.first?.name, "Monza Test")
        XCTAssertEqual(loaded.motorsportMetadataPresets.first?.name, "GT3 Preset")
        XCTAssertEqual(loaded.backupPresets.first?.name, "Daily Card Backup")
        XCTAssertEqual(loaded.transferHistory.first?.sha256Verified, true)
        XCTAssertEqual(loaded.serverProfiles.first?.host, "nas.example.com")
        XCTAssertEqual(loaded.appearance, appearanceSnap)
        XCTAssertEqual(loaded.groupRawCompanionPairs, true)

        // Idempotent merges on clean destination stores
        let destGear = GearPlannerStore(storageURL: tmpDir.appendingPathComponent("gear-dest.json"))
        let firstGearMerge = destGear.importSnapshot(try XCTUnwrap(loaded.gearPlanner))
        XCTAssertEqual(firstGearMerge.addedInventory, 1)
        let secondGearMerge = destGear.importSnapshot(try XCTUnwrap(loaded.gearPlanner))
        XCTAssertEqual(secondGearMerge.addedInventory, 0)

        let destBackups = BackupPresetStore(storageURL: tmpDir.appendingPathComponent("backups-dest.json"))
        XCTAssertEqual(destBackups.mergeImported(loaded.backupPresets), 1)
        XCTAssertEqual(destBackups.mergeImported(loaded.backupPresets), 0)

        let destHistory = TransferHistoryStore(storageURL: tmpDir.appendingPathComponent("history-dest.json"))
        XCTAssertEqual(destHistory.mergeImported(loaded.transferHistory), 1)
        XCTAssertEqual(destHistory.mergeImported(loaded.transferHistory), 0)
    }
}
