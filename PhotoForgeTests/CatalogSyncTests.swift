import Foundation
import XCTest
@testable import PhotoForge

final class CatalogSyncTests: XCTestCase {
    func testHybridLogicalClockOrderingAndReceive() {
        var a = HybridLogicalClock(physicalMillis: 1_000, logicalCounter: 0, deviceID: "DeviceA")
        let b = HybridLogicalClock(physicalMillis: 1_000, logicalCounter: 0, deviceID: "DeviceB")
        XCTAssertTrue(a < b)

        _ = a.tick(nowMillis: 900)
        XCTAssertEqual(a.physicalMillis, 1_000)
        XCTAssertEqual(a.logicalCounter, 1)
        XCTAssertTrue(b < a)

        var c = HybridLogicalClock(physicalMillis: 500, logicalCounter: 0, deviceID: "DeviceC")
        _ = c.receive(remote: HybridLogicalClock(physicalMillis: 2_000, logicalCounter: 3, deviceID: "DeviceB"), nowMillis: 1_500)
        XCTAssertEqual(c.physicalMillis, 2_000)
        XCTAssertEqual(c.logicalCounter, 4)
    }

    func testPerFieldHLCConflictMergerForAnnotationsAndMotorsportMetadata() {
        let older = HybridLogicalClock(physicalMillis: 1_000, logicalCounter: 0, deviceID: "iPad")
        let newer = HybridLogicalClock(physicalMillis: 2_000, logicalCounter: 0, deviceID: "iPhone")
        let latest = HybridLogicalClock(physicalMillis: 3_000, logicalCounter: 0, deviceID: "iPad")

        let base = PhotoAnnotation()
        var local = SyncConflictMerger.stampModifiedAnnotation(
            previous: base,
            current: PhotoAnnotation(rating: 5, driver: "Norris"),
            clock: newer
        )
        local = SyncConflictMerger.stampModifiedAnnotation(
            previous: local,
            current: {
                var copy = local
                copy.rating = 5
                return copy
            }(),
            clock: newer
        )

        var remote = SyncConflictMerger.stampModifiedAnnotation(
            previous: base,
            current: PhotoAnnotation(rating: 3, driver: "Piastri"),
            clock: older
        )
        remote = SyncConflictMerger.stampModifiedAnnotation(
            previous: remote,
            current: {
                var copy = remote
                copy.corner = "130R"
                return copy
            }(),
            clock: latest
        )

        let merged = SyncConflictMerger.merge(local: local, remote: remote)
        XCTAssertEqual(merged.rating, 5)
        XCTAssertEqual(merged.driver, "Norris")
        XCTAssertEqual(merged.corner, "130R")

        let msBase = MotorsportPhotoMetadata()
        let msLocal = SyncConflictMerger.stampModifiedMetadata(
            previous: msBase,
            current: MotorsportPhotoMetadata(rating: 4, colorLabel: .green, carNumber: "4"),
            clock: newer
        )
        let msRemote = SyncConflictMerger.stampModifiedMetadata(
            previous: msBase,
            current: MotorsportPhotoMetadata(rating: 2, colorLabel: .red, position: "Degner"),
            clock: older
        )
        var msRemoteNewCorner = SyncConflictMerger.stampModifiedMetadata(
            previous: msRemote,
            current: {
                var copy = msRemote
                copy.position = "Spoon"
                return copy
            }(),
            clock: latest
        )
        msRemoteNewCorner.carNumber = ""

        let msMerged = SyncConflictMerger.merge(local: msLocal, remote: msRemoteNewCorner)
        XCTAssertEqual(msMerged.rating, 4)
        XCTAssertEqual(msMerged.colorLabel, .green)
        XCTAssertEqual(msMerged.carNumber, "4")
        XCTAssertEqual(msMerged.position, "Spoon")
    }

    func testEncryptedP2PHandshakeSealingAndTamperReplayRejection() throws {
        let pairingKey = SyncCryptoSession.generatePairingKeyBase64()
        let wrongKey = SyncCryptoSession.generatePairingKeyBase64()

        let initiator = try SyncCryptoSession(role: .initiator, pairingKeyBase64: pairingKey, localDeviceID: "iPhone-1")
        let responder = try SyncCryptoSession(role: .responder, pairingKeyBase64: pairingKey, localDeviceID: "iPad-1")

        let initHello = initiator.makeHandshakeMessage()
        let respHello = responder.makeHandshakeMessage()

        try initiator.completeHandshake(remote: respHello)
        try responder.completeHandshake(remote: initHello)

        let secretPayload = Data("Hello encrypted catalog sync!".utf8)
        let sealed = try initiator.seal(secretPayload)
        let opened = try responder.open(sealed)
        XCTAssertEqual(opened, secretPayload)

        // Reply direction
        let replyData = Data("Ack from iPad".utf8)
        let sealedReply = try responder.seal(replyData)
        XCTAssertEqual(try initiator.open(sealedReply), replyData)

        // Replay must fail
        XCTAssertThrowsError(try responder.open(sealed)) { error in
            guard case SyncCryptoError.replayDetected = error else {
                XCTFail("Expected replayDetected, got \(error)")
                return
            }
        }

        // Tampered ciphertext must fail
        var tampered = try initiator.seal(Data("second message".utf8))
        let lastByteIndex = tampered.count - 1
        tampered[lastByteIndex] ^= 0xFF
        XCTAssertThrowsError(try responder.open(tampered)) { error in
            guard case SyncCryptoError.corruptedPayload = error else {
                XCTFail("Expected corruptedPayload, got \(error)")
                return
            }
        }

        // Mismatched pairing key must reject handshake
        let rogue = try SyncCryptoSession(role: .responder, pairingKeyBase64: wrongKey, localDeviceID: "Rogue")
        XCTAssertThrowsError(try rogue.completeHandshake(remote: initHello)) { error in
            guard case SyncCryptoError.handshakeAuthenticationFailed = error else {
                XCTFail("Expected handshakeAuthenticationFailed, got \(error)")
                return
            }
        }
    }

    @MainActor
    func testRecentlyDeletedMoveRestoreAnd30DayPurge() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-trash-\(UUID().uuidString)", isDirectory: true)
        let storeDir = tmp.appendingPathComponent("RecentlyDeleted", isDirectory: true)
        let sourceDir = tmp.appendingPathComponent("Source", isDirectory: true)
        let restoreDir = tmp.appendingPathComponent("Restore", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = RecentlyDeletedStore(storageDirectory: storeDir)
        let photoURL = sourceDir.appendingPathComponent("IMG_0001.JPG")
        let photoBytes = Data("jpeg-bytes-here".utf8)
        try photoBytes.write(to: photoURL)

        let entry = try store.moveToRecentlyDeleted(
            fileURL: photoURL,
            originalRelativePath: "IMG_0001.JPG",
            sourceDeviceID: "iPhone"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoURL.path))
        XCTAssertEqual(store.entries.count, 1)

        // Restore to explicit folder
        let restoredURL = try store.restore(entryID: entry.id, to: restoreDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: restoredURL.path))
        XCTAssertEqual(try Data(contentsOf: restoredURL), photoBytes)
        XCTAssertTrue(store.entries.isEmpty)

        // Test 30-day automatic purge
        let photo2 = sourceDir.appendingPathComponent("IMG_0002.JPG")
        try photoBytes.write(to: photo2)
        _ = try store.moveToRecentlyDeleted(fileURL: photo2, originalRelativePath: "IMG_0002.JPG")
        XCTAssertEqual(store.purgeExpired(now: Date().addingTimeInterval(15 * 86400)), 0)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.purgeExpired(now: Date().addingTimeInterval(31 * 86400)), 1)
        XCTAssertTrue(store.entries.isEmpty)
    }

    @MainActor
    func testVideosExcludedFromSyncAndNASHubExcludesKeychainSecrets() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-sync-excl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let engine = CatalogSyncEngine(storageDirectory: tmp)

        XCTAssertThrowsError(try engine.loadLocalPhotoObject(relativePath: "event/session/clip.MP4"))
        let savedVideo = try engine.saveIncomingPhotoObject(
            relativePath: "event/session/clip.MOV",
            expectedSHA256: FileDigest.sha256(Data("v".utf8)),
            data: Data("v".utf8)
        )
        XCTAssertFalse(savedVideo)

        // Verify valid photo object round-trips inside MotorsportLibrary.libraryRoot with SHA-256 verification
        let testEventID = UUID()
        let testSessionID = UUID()
        let relPhoto = "\(testEventID.uuidString)/\(testSessionID.uuidString)/SYNC_TEST.JPG"
        let photoData = Data("synced-photo-payload".utf8)
        let photoSHA = FileDigest.sha256(photoData)
        defer {
            let folder = MotorsportLibrary.libraryRoot.appendingPathComponent(testEventID.uuidString, isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
        }

        // Wrong SHA must fail
        XCTAssertThrowsError(try engine.saveIncomingPhotoObject(
            relativePath: relPhoto,
            expectedSHA256: String(repeating: "0", count: 64),
            data: photoData
        ))

        let savedPhoto = try engine.saveIncomingPhotoObject(
            relativePath: relPhoto,
            expectedSHA256: photoSHA,
            data: photoData
        )
        XCTAssertTrue(savedPhoto)
        let loaded = try engine.loadLocalPhotoObject(relativePath: relPhoto)
        XCTAssertEqual(loaded.0, photoData)
        XCTAssertEqual(loaded.1.lowercased(), photoSHA.lowercased())

        // Verify NASHubCatalogDocument contains zero password/SSH/pairing secret fields
        let doc = NASHubCatalogDocument(
            deviceID: "iPhone-1",
            deviceName: "iPhone",
            updatedAt: Date(),
            changes: [],
            annotations: [:],
            motorsportProfile: nil,
            motorsportPresets: [],
            workflows: WorkflowTemplates.builtIn(),
            cubeSnapshot: nil,
            backupPresets: [],
            gearSnapshot: nil,
            serverProfiles: [
                ServerProfile(name: "Synology", kind: .smb, host: "nas.local", port: 445, username: "user", basePath: "/photos")
            ],
            availablePhotoHashes: [relPhoto: photoSHA]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(doc)
        let jsonText = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(jsonText.contains("keychainSecrets"))
        XCTAssertFalse(jsonText.contains("sshPrivateKey"))
        XCTAssertFalse(jsonText.contains("pairingKeyBase64"))

        let rootDict = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertFalse(rootDict.keys.contains("keychainSecrets"))
        let serversArray = try XCTUnwrap(rootDict["serverProfiles"] as? [[String: Any]])
        let firstServerKeys = Set(try XCTUnwrap(serversArray.first).keys)
        XCTAssertFalse(firstServerKeys.contains("password"))
        XCTAssertFalse(firstServerKeys.contains("privateKey"))
        XCTAssertFalse(firstServerKeys.contains("sshPrivateKey"))
    }

    @MainActor
    func testBidirectionalPairingPromotionFromPendingSession() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-bidir-pair-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 1. iPhone generates QR pairing payload and stores it as a pending session
        let iphoneEngine = CatalogSyncEngine(storageDirectory: tmp)
        let payload = iphoneEngine.generatePairingPayload()
        XCTAssertEqual(iphoneEngine.pendingPairingSessions.count, 1)
        XCTAssertTrue(iphoneEngine.pairedPeers.isEmpty)

        // 2. Rogue device with wrong key must be rejected
        let rogueKey = SyncCryptoSession.generatePairingKeyBase64()
        let rogueSession = try SyncCryptoSession(
            role: .initiator,
            pairingKeyBase64: rogueKey,
            localDeviceID: "Rogue-Device",
            localDeviceName: "Rogue"
        )
        XCTAssertNil(iphoneEngine.resolveOrCompleteIncomingPairing(for: rogueSession.makeHandshakeMessage()))
        XCTAssertTrue(iphoneEngine.pairedPeers.isEmpty)
        XCTAssertEqual(iphoneEngine.pendingPairingSessions.count, 1)

        // 3. iPad scans QR, uses payload.pairingKeyBase64, and sends handshake to iPhone
        let ipadSession = try SyncCryptoSession(
            role: .initiator,
            pairingKeyBase64: payload.pairingKeyBase64,
            localDeviceID: "iPad-Pro-123",
            localDeviceName: "iPad Pro"
        )
        let ipadHello = ipadSession.makeHandshakeMessage()
        let promoted = try XCTUnwrap(iphoneEngine.resolveOrCompleteIncomingPairing(for: ipadHello))
        XCTAssertTrue(promoted.wasNewlyPaired)
        XCTAssertEqual(promoted.peer.id, "iPad-Pro-123")
        XCTAssertEqual(promoted.peer.name, "iPad Pro")
        XCTAssertEqual(promoted.peer.pairingKeyBase64, payload.pairingKeyBase64)

        // iPhone now knows it is paired with iPad, and the one-time pending session is consumed
        XCTAssertEqual(iphoneEngine.pairedPeers.count, 1)
        XCTAssertEqual(iphoneEngine.pairedPeers.first?.id, "iPad-Pro-123")
        XCTAssertTrue(iphoneEngine.pendingPairingSessions.isEmpty)
        XCTAssertNotNil(iphoneEngine.recentPairingNotice)

        // 4. Subsequent sync handshake from same iPad resolves directly from pairedPeers
        let ipadSession2 = try SyncCryptoSession(
            role: .initiator,
            pairingKeyBase64: payload.pairingKeyBase64,
            localDeviceID: "iPad-Pro-123",
            localDeviceName: "iPad Pro M4"
        )
        let existing = try XCTUnwrap(iphoneEngine.resolveOrCompleteIncomingPairing(for: ipadSession2.makeHandshakeMessage()))
        XCTAssertFalse(existing.wasNewlyPaired)
        XCTAssertEqual(existing.peer.name, "iPad Pro M4")
    }

    func testSyncDigestCacheHitsInvalidatesAndPersists() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-digest-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let cacheURL = tmp.appendingPathComponent("digest-cache.json")
        let photoURL = tmp.appendingPathComponent("IMG_5000.JPG")
        let dataV1 = Data("original-raw-bytes-v1".utf8)
        try dataV1.write(to: photoURL)

        let cache1 = SyncDigestCache(storageURL: cacheURL)
        let sha1 = try cache1.sha256(for: photoURL)
        XCTAssertEqual(sha1, FileDigest.sha256(dataV1))
        cache1.persistIfDirty()

        // Reload from disk and confirm cache entry persisted
        let cache2 = SyncDigestCache(storageURL: cacheURL)
        XCTAssertEqual(try cache2.sha256(for: photoURL), sha1)

        // Mutate file content & size -> must invalidate and recompute
        let dataV2 = Data("updated-raw-bytes-with-longer-payload-v2".utf8)
        try dataV2.write(to: photoURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: photoURL.path)

        let sha2 = try cache2.sha256(for: photoURL)
        XCTAssertEqual(sha2, FileDigest.sha256(dataV2))
        XCTAssertNotEqual(sha1, sha2)
    }

    func testSelectiveSyncReceiveOriginalsPolicyFiltering() {
        let eventA = UUID()
        let eventB = UUID()
        let relEventA = "\(eventA.uuidString)/\(UUID().uuidString)/DSC0001.ARW"
        let relEventB = "\(eventB.uuidString)/\(UUID().uuidString)/DSC0002.ARW"

        let allPolicy = SyncReceiveOriginalsPolicy(scope: .allPhotos, excludeRejected: true)
        XCTAssertTrue(allPolicy.shouldDownloadOriginal(relativePath: relEventA, eventID: eventA, rating: 0, isRejected: false))
        XCTAssertFalse(allPolicy.shouldDownloadOriginal(relativePath: relEventA, eventID: eventA, rating: 5, isRejected: true))

        let metadataOnly = SyncReceiveOriginalsPolicy(scope: .metadataOnly, excludeRejected: false)
        XCTAssertFalse(metadataOnly.shouldDownloadOriginal(relativePath: relEventA, eventID: eventA, rating: 5, isRejected: false))

        let keepers4 = SyncReceiveOriginalsPolicy(scope: .minRating(4), excludeRejected: true)
        XCTAssertFalse(keepers4.shouldDownloadOriginal(relativePath: relEventA, eventID: eventA, rating: 3, isRejected: false))
        XCTAssertTrue(keepers4.shouldDownloadOriginal(relativePath: relEventA, eventID: eventA, rating: 4, isRejected: false))
        XCTAssertTrue(keepers4.shouldDownloadOriginal(relativePath: relEventA, eventID: eventA, rating: 5, isRejected: false))

        let selectedEvents = SyncReceiveOriginalsPolicy(
            scope: .selectedEvents([eventA]),
            excludeRejected: true
        )
        XCTAssertTrue(selectedEvents.shouldDownloadOriginal(relativePath: relEventA, eventID: eventA, rating: 1, isRejected: false))
        XCTAssertFalse(selectedEvents.shouldDownloadOriginal(relativePath: relEventB, eventID: eventB, rating: 5, isRejected: false))
    }

    @MainActor
    func testCommitStreamedPhotoObjectVerifiesSHA256AndRejectsMismatch() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-stream-commit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let engine = CatalogSyncEngine(storageDirectory: tmp)
        let testEventID = UUID()
        let testSessionID = UUID()
        let relPhoto = "\(testEventID.uuidString)/\(testSessionID.uuidString)/STREAMED_001.JPG"
        defer {
            let folder = MotorsportLibrary.libraryRoot.appendingPathComponent(testEventID.uuidString, isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
        }

        let payload = Data("streamed-512kb-chunk-test-content".utf8)
        let validSHA = FileDigest.sha256(payload)

        // 1. SHA mismatch must throw and not commit file
        let badTemp = tmp.appendingPathComponent("bad.tmp")
        try payload.write(to: badTemp)
        XCTAssertThrowsError(try engine.commitStreamedPhotoObject(
            tempFileURL: badTemp,
            relativePath: relPhoto,
            actualSHA256: validSHA,
            expectedSHA256: String(repeating: "f", count: 64)
        ))

        // 2. Valid SHA commits file and records digest cache
        let goodTemp = tmp.appendingPathComponent("good.tmp")
        try payload.write(to: goodTemp)
        let committed = try engine.commitStreamedPhotoObject(
            tempFileURL: goodTemp,
            relativePath: relPhoto,
            actualSHA256: validSHA,
            expectedSHA256: validSHA
        )
        XCTAssertTrue(committed)
        let info = try engine.localPhotoObjectFileInfo(relativePath: relPhoto)
        XCTAssertEqual(info.sha256.lowercased(), validSHA.lowercased())
        XCTAssertEqual(info.byteSize, Int64(payload.count))
    }

    @MainActor
    func testPairingPayloadDirectLANHintsRoundTripAndLegacyDecode() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-pair-hints-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let key = SyncCryptoSession.generatePairingKeyBase64()
        let payload = SyncPairingPayload(
            deviceID: "iPad-Pro-M4",
            deviceName: "iPad Pro",
            pairingKeyBase64: key,
            code6: "482910",
            hostHints: ["192.168.1.42", "172.20.10.1"],
            port: 54321
        )
        let qr = try XCTUnwrap(payload.encodedQRString())
        let decoded = try XCTUnwrap(SyncPairingPayload.decode(qrString: qr))
        XCTAssertEqual(decoded.deviceID, "iPad-Pro-M4")
        XCTAssertEqual(decoded.hostHints, ["192.168.1.42", "172.20.10.1"])
        XCTAssertEqual(decoded.port, 54321)

        // Legacy QR payloads without hostHints/port must still decode cleanly
        let legacyJSON = """
        {"v":1,"deviceID":"Legacy-iPad","deviceName":"Old iPad","pairingKeyBase64":"\(key)","code6":"123456","createdAt":0}
        """
        let legacyQR = "photoforge-pair://v1/" + Data(legacyJSON.utf8).base64EncodedString()
        let legacyDecoded = try XCTUnwrap(SyncPairingPayload.decode(qrString: legacyQR))
        XCTAssertEqual(legacyDecoded.deviceID, "Legacy-iPad")
        XCTAssertNil(legacyDecoded.hostHints)
        XCTAssertNil(legacyDecoded.port)

        // Accepting pairing stores lastKnownHost/lastKnownPort and updatePeerEndpoint updates them
        let engine = CatalogSyncEngine(storageDirectory: tmp)
        let peer = try XCTUnwrap(engine.acceptPairing(payload: decoded))
        XCTAssertEqual(peer.lastKnownHost, "192.168.1.42")
        XCTAssertEqual(peer.lastKnownPort, 54321)

        engine.updatePeerEndpoint(peerID: peer.id, host: "172.20.10.1", port: 55000)
        XCTAssertEqual(engine.pairedPeers.first?.lastKnownHost, "172.20.10.1")
        XCTAssertEqual(engine.pairedPeers.first?.lastKnownPort, 55000)
    }

    @MainActor
    func testWorkflowAndGearTombstonesSurviveRoutineChangelogTrimming() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-tombstone-retention-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let engine = CatalogSyncEngine(storageDirectory: tmp)
        let workflowKey = UUID().uuidString
        let gearKey = "inventory/\(UUID().uuidString)"
        engine.recordLocalChange(entityKind: .workflow, entityKey: workflowKey, isDelete: true)
        engine.recordLocalChange(entityKind: .gearPlanner, entityKey: gearKey, isDelete: true)

        let routineEntries = (0..<2_100).map { index in
            (
                entityKind: SyncEntityKind.photoAnnotation,
                entityKey: "photo-\(index)",
                isDelete: false,
                relativeFilePath: String?.none,
                sha256: String?.none
            )
        }
        engine.recordLocalChanges(routineEntries)

        XCTAssertLessThanOrEqual(engine.changelog.count, 2_000)
        XCTAssertTrue(engine.changelog.contains {
            $0.entityKind == .workflow && $0.entityKey == workflowKey && $0.isDelete
        })
        XCTAssertTrue(engine.changelog.contains {
            $0.entityKind == .gearPlanner && $0.entityKey == gearKey && $0.isDelete
        })

        let reloaded = CatalogSyncEngine(storageDirectory: tmp)
        XCTAssertTrue(reloaded.changelog.contains {
            $0.entityKind == .workflow && $0.entityKey == workflowKey && $0.isDelete
        })
        XCTAssertTrue(reloaded.changelog.contains {
            $0.entityKind == .gearPlanner && $0.entityKey == gearKey && $0.isDelete
        })
    }
}
