import Foundation
import UIKit

enum DeviceIdentityStore {
    private static let idKey = "photoforge.sync.deviceID"

    static var currentDeviceID: String {
        if let existing = UserDefaults.standard.string(forKey: idKey), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: idKey)
        return generated
    }

    @MainActor
    static var currentDeviceName: String {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? UIDevice.current.model : name
    }
}

struct HybridLogicalClock: Codable, Comparable, Hashable, Sendable {
    var physicalMillis: Int64
    var logicalCounter: Int
    var deviceID: String

    init(
        physicalMillis: Int64 = Int64((Date().timeIntervalSince1970 * 1000).rounded()),
        logicalCounter: Int = 0,
        deviceID: String = DeviceIdentityStore.currentDeviceID
    ) {
        self.physicalMillis = physicalMillis
        self.logicalCounter = logicalCounter
        self.deviceID = deviceID
    }

    static func < (lhs: HybridLogicalClock, rhs: HybridLogicalClock) -> Bool {
        if lhs.physicalMillis != rhs.physicalMillis {
            return lhs.physicalMillis < rhs.physicalMillis
        }
        if lhs.logicalCounter != rhs.logicalCounter {
            return lhs.logicalCounter < rhs.logicalCounter
        }
        return lhs.deviceID < rhs.deviceID
    }

    mutating func tick(nowMillis: Int64 = Int64((Date().timeIntervalSince1970 * 1000).rounded())) -> HybridLogicalClock {
        if nowMillis > physicalMillis {
            physicalMillis = nowMillis
            logicalCounter = 0
        } else {
            logicalCounter += 1
        }
        return self
    }

    mutating func receive(remote: HybridLogicalClock, nowMillis: Int64 = Int64((Date().timeIntervalSince1970 * 1000).rounded())) -> HybridLogicalClock {
        let maxPhysical = max(nowMillis, max(physicalMillis, remote.physicalMillis))
        if maxPhysical == physicalMillis && maxPhysical == remote.physicalMillis {
            logicalCounter = max(logicalCounter, remote.logicalCounter) + 1
        } else if maxPhysical == physicalMillis {
            logicalCounter += 1
        } else if maxPhysical == remote.physicalMillis {
            physicalMillis = remote.physicalMillis
            logicalCounter = remote.logicalCounter + 1
        } else {
            physicalMillis = nowMillis
            logicalCounter = 0
        }
        return self
    }
}

struct PhotoAnnotationFieldTimestamps: Codable, Equatable, Hashable, Sendable {
    var rating: HybridLogicalClock?
    var rejected: HybridLogicalClock?
    var event: HybridLogicalClock?
    var track: HybridLogicalClock?
    var session: HybridLogicalClock?
    var carNumber: HybridLogicalClock?
    var driver: HybridLogicalClock?
    var corner: HybridLogicalClock?
    var captureDetails: HybridLogicalClock?
    var adjustments: HybridLogicalClock?
    var mediaType: HybridLogicalClock?
}

struct MotorsportFieldTimestamps: Codable, Equatable, Hashable, Sendable {
    var rating: HybridLogicalClock?
    var colorLabel: HybridLogicalClock?
    var rejected: HybridLogicalClock?
    var driver: HybridLogicalClock?
    var carNumber: HybridLogicalClock?
    var carClass: HybridLogicalClock?
    var position: HybridLogicalClock?
    var mediaType: HybridLogicalClock?
}

enum SyncEntityKind: String, Codable, CaseIterable, Sendable {
    case motorsportCatalog
    case motorsportMetadata
    case photoAnnotation
    case workflow
    case cubeLUTPreset
    case backupPreset
    case gearPlanner
    case serverProfile
    case photoTombstone
}

struct SyncChangeRecord: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var clock: HybridLogicalClock
    var entityKind: SyncEntityKind
    var entityKey: String
    var isDelete: Bool = false
    var payloadJSON: Data? = nil
    var relativeFilePath: String? = nil
    var sha256: String? = nil
    var byteSize: Int64? = nil
}

enum SyncEntityTombstones {
    static func latest(
        kind: SyncEntityKind,
        changes: [SyncChangeRecord]
    ) -> [String: HybridLogicalClock] {
        var result: [String: HybridLogicalClock] = [:]
        for record in changes where record.entityKind == kind && record.isDelete {
            if let existing = result[record.entityKey], existing >= record.clock { continue }
            result[record.entityKey] = record.clock
        }
        return result
    }

    static func suppressesUpdate(
        updatedAt: Date,
        updateClock: HybridLogicalClock? = nil,
        tombstone: HybridLogicalClock?
    ) -> Bool {
        guard let tombstone else { return false }
        if let updateClock {
            return updateClock <= tombstone
        }
        let updatedMillis = Int64((updatedAt.timeIntervalSince1970 * 1000).rounded())
        return updatedMillis <= tombstone.physicalMillis
    }

    static func shouldTakeRemote(
        localUpdatedAt: Date,
        localClock: HybridLogicalClock?,
        remoteUpdatedAt: Date,
        remoteClock: HybridLogicalClock?
    ) -> Bool {
        switch (localClock, remoteClock) {
        case let (.some(local), .some(remote)):
            return remote > local
        case (.none, .some):
            return remoteUpdatedAt >= localUpdatedAt
        case (.some, .none):
            return remoteUpdatedAt > localUpdatedAt
        case (.none, .none):
            return remoteUpdatedAt > localUpdatedAt
        }
    }
}

struct PairedSyncPeer: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String // remote deviceID
    var name: String
    var pairingKeyBase64: String // 32-byte symmetric pairing secret
    var pairedAt: Date = Date()
    var lastSyncAt: Date? = nil
    var syncServerCredentialsOverP2P: Bool = false
    var lastKnownHost: String? = nil
    var lastKnownPort: UInt16? = nil
}

struct SyncPairingPayload: Codable, Equatable, Sendable {
    static let version = 1
    var v: Int = version
    var deviceID: String
    var deviceName: String
    var pairingKeyBase64: String
    var code6: String
    var createdAt: Date = Date()
    var hostHints: [String]? = nil
    var port: UInt16? = nil

    func encodedQRString() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return "photoforge-pair://v1/" + data.base64EncodedString()
    }

    static func decode(qrString: String) -> SyncPairingPayload? {
        let prefix = "photoforge-pair://v1/"
        let base64 = qrString.hasPrefix(prefix) ? String(qrString.dropFirst(prefix.count)) : qrString
        guard let data = Data(base64Encoded: base64) else { return nil }
        return try? JSONDecoder().decode(SyncPairingPayload.self, from: data)
    }
}

struct NASHubSyncConfig: Codable, Equatable, Hashable, Sendable {
    var isEnabled: Bool = false
    var serverID: UUID? = nil
    var remoteFolderPath: String = "/PhotoForgeSync"
    var syncOriginalPhotos: Bool = true
    var lastSyncedAt: Date? = nil
    var lastStatus: String? = nil

    enum CodingKeys: String, CodingKey {
        case isEnabled, serverID, remoteFolderPath, syncOriginalPhotos, lastSyncedAt, lastStatus
    }

    init(
        isEnabled: Bool = false,
        serverID: UUID? = nil,
        remoteFolderPath: String = "/PhotoForgeSync",
        syncOriginalPhotos: Bool = true,
        lastSyncedAt: Date? = nil,
        lastStatus: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.serverID = serverID
        self.remoteFolderPath = remoteFolderPath
        self.syncOriginalPhotos = syncOriginalPhotos
        self.lastSyncedAt = lastSyncedAt
        self.lastStatus = lastStatus
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        serverID = try c.decodeIfPresent(UUID.self, forKey: .serverID)
        remoteFolderPath = try c.decodeIfPresent(String.self, forKey: .remoteFolderPath) ?? "/PhotoForgeSync"
        syncOriginalPhotos = try c.decodeIfPresent(Bool.self, forKey: .syncOriginalPhotos) ?? true
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        lastStatus = try c.decodeIfPresent(String.self, forKey: .lastStatus)
    }
}

struct RecentlyDeletedEntry: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var filename: String
    var trashedFilename: String
    var originalRelativePath: String
    var eventID: UUID? = nil
    var sessionID: UUID? = nil
    var sha256: String? = nil
    var byteSize: Int64 = 0
    var deletedAt: Date = Date()
    var purgeAfter: Date = Date().addingTimeInterval(30 * 86400)
    var sourceDeviceID: String = DeviceIdentityStore.currentDeviceID

    var daysRemaining: Int {
        max(0, Int(ceil(purgeAfter.timeIntervalSince(Date()) / 86400)))
    }
}

@MainActor
final class RecentlyDeletedStore: ObservableObject {
    static let shared = RecentlyDeletedStore()

    @Published private(set) var entries: [RecentlyDeletedEntry] = []

    let rootDirectory: URL
    private let indexURL: URL
    private let retentionDays = 30

    init(storageDirectory: URL? = nil) {
        let baseDir = storageDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("RecentlyDeleted", isDirectory: true)
        self.rootDirectory = baseDir
        self.indexURL = baseDir.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        load()
        purgeExpired()
    }

    @discardableResult
    func moveToRecentlyDeleted(
        fileURL: URL,
        originalRelativePath: String,
        eventID: UUID? = nil,
        sessionID: UUID? = nil,
        sourceDeviceID: String = DeviceIdentityStore.currentDeviceID,
        precomputedSHA256: String? = nil
    ) throws -> RecentlyDeletedEntry {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let entryID = UUID()
        let trashedName = "\(entryID.uuidString)-\(fileURL.lastPathComponent)"
        let trashURL = rootDirectory.appendingPathComponent(trashedName)
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let digest = precomputedSHA256 ?? (try? FileDigest.sha256(fileURL))

        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.moveItem(at: fileURL, to: trashURL)
        }

        let now = Date()
        let entry = RecentlyDeletedEntry(
            id: entryID,
            filename: fileURL.lastPathComponent,
            trashedFilename: trashedName,
            originalRelativePath: originalRelativePath,
            eventID: eventID,
            sessionID: sessionID,
            sha256: digest,
            byteSize: size,
            deletedAt: now,
            purgeAfter: now.addingTimeInterval(TimeInterval(retentionDays) * 86400),
            sourceDeviceID: sourceDeviceID
        )
        entries.insert(entry, at: 0)
        persist()
        return entry
    }

    @discardableResult
    func restore(entryID: UUID, to destinationFolder: URL? = nil) throws -> URL {
        guard let idx = entries.firstIndex(where: { $0.id == entryID }) else {
            throw RemoteError.protocolError("Deleted file record no longer exists.")
        }
        let entry = entries[idx]
        let trashedURL = rootDirectory.appendingPathComponent(entry.trashedFilename)
        let destURL: URL
        if let destinationFolder {
            try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            destURL = LocalStore.unique(destinationFolder.appendingPathComponent(entry.filename))
        } else if let eventID = entry.eventID, let sessionID = entry.sessionID {
            let sessionDir = MotorsportLibrary.libraryRoot
                .appendingPathComponent(eventID.uuidString, isDirectory: true)
                .appendingPathComponent(sessionID.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
            destURL = LocalStore.unique(sessionDir.appendingPathComponent(entry.filename))
        } else {
            LocalStore.prepare()
            destURL = LocalStore.unique(LocalStore.root.appendingPathComponent(entry.originalRelativePath))
            try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        if FileManager.default.fileExists(atPath: trashedURL.path) {
            try FileManager.default.moveItem(at: trashedURL, to: destURL)
        }
        entries.remove(at: idx)
        persist()
        return destURL
    }

    func deletePermanently(entryID: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let entry = entries.remove(at: idx)
        let trashedURL = rootDirectory.appendingPathComponent(entry.trashedFilename)
        try? FileManager.default.removeItem(at: trashedURL)
        persist()
    }

    @discardableResult
    func purgeExpired(now: Date = Date()) -> Int {
        let expired = entries.filter { $0.purgeAfter <= now }
        guard !expired.isEmpty else { return 0 }
        for entry in expired {
            let trashedURL = rootDirectory.appendingPathComponent(entry.trashedFilename)
            try? FileManager.default.removeItem(at: trashedURL)
        }
        entries.removeAll { $0.purgeAfter <= now }
        persist()
        return expired.count
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let iso = JSONDecoder()
        iso.dateDecodingStrategy = .iso8601
        if let decoded = try? iso.decode([RecentlyDeletedEntry].self, from: data) {
            entries = decoded
            return
        }
        entries = (try? JSONDecoder().decode([RecentlyDeletedEntry].self, from: data)) ?? []
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(entries)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            AppDiagnostics.recordError("recently_deleted.save_failed", error: error)
        }
    }
}

enum SyncConflictMerger {
    static func stampModifiedAnnotation(
        previous: PhotoAnnotation?,
        current: PhotoAnnotation,
        clock: HybridLogicalClock
    ) -> PhotoAnnotation {
        var result = current
        if result.stableID == nil {
            result.stableID = previous?.stableID ?? UUID()
        }
        var ts = result.fieldTimestamps ?? previous?.fieldTimestamps ?? PhotoAnnotationFieldTimestamps()
        if previous == nil || previous?.rating != current.rating { ts.rating = clock }
        if previous == nil || previous?.rejected != current.rejected { ts.rejected = clock }
        if previous == nil || previous?.event != current.event { ts.event = clock }
        if previous == nil || previous?.track != current.track { ts.track = clock }
        if previous == nil || previous?.session != current.session { ts.session = clock }
        if previous == nil || previous?.carNumber != current.carNumber { ts.carNumber = clock }
        if previous == nil || previous?.driver != current.driver { ts.driver = clock }
        if previous == nil || previous?.corner != current.corner { ts.corner = clock }
        if previous == nil || previous?.captureDetails != current.captureDetails { ts.captureDetails = clock }
        if previous == nil || previous?.adjustments != current.adjustments { ts.adjustments = clock }
        if previous == nil || previous?.mediaType != current.mediaType { ts.mediaType = clock }
        result.fieldTimestamps = ts
        return result
    }

    static func merge(local: PhotoAnnotation, remote: PhotoAnnotation) -> PhotoAnnotation {
        var merged = local
        merged.stableID = local.stableID ?? remote.stableID

        let lt = local.fieldTimestamps ?? PhotoAnnotationFieldTimestamps()
        let rt = remote.fieldTimestamps ?? PhotoAnnotationFieldTimestamps()
        var mt = lt

        if shouldTakeRemote(localClock: lt.rating, remoteClock: rt.rating, localIsDefault: local.rating == 0, remoteIsDefault: remote.rating == 0) {
            merged.rating = remote.rating
            mt.rating = rt.rating
        }
        if shouldTakeRemote(localClock: lt.rejected, remoteClock: rt.rejected, localIsDefault: !local.rejected, remoteIsDefault: !remote.rejected) {
            merged.rejected = remote.rejected
            mt.rejected = rt.rejected
        }
        if shouldTakeRemote(localClock: lt.event, remoteClock: rt.event, localIsDefault: local.event.isEmpty, remoteIsDefault: remote.event.isEmpty) {
            merged.event = remote.event
            mt.event = rt.event
        }
        if shouldTakeRemote(localClock: lt.track, remoteClock: rt.track, localIsDefault: local.track.isEmpty, remoteIsDefault: remote.track.isEmpty) {
            merged.track = remote.track
            mt.track = rt.track
        }
        if shouldTakeRemote(localClock: lt.session, remoteClock: rt.session, localIsDefault: local.session.isEmpty, remoteIsDefault: remote.session.isEmpty) {
            merged.session = remote.session
            mt.session = rt.session
        }
        if shouldTakeRemote(localClock: lt.carNumber, remoteClock: rt.carNumber, localIsDefault: local.carNumber.isEmpty, remoteIsDefault: remote.carNumber.isEmpty) {
            merged.carNumber = remote.carNumber
            mt.carNumber = rt.carNumber
        }
        if shouldTakeRemote(localClock: lt.driver, remoteClock: rt.driver, localIsDefault: local.driver.isEmpty, remoteIsDefault: remote.driver.isEmpty) {
            merged.driver = remote.driver
            mt.driver = rt.driver
        }
        if shouldTakeRemote(localClock: lt.corner, remoteClock: rt.corner, localIsDefault: local.corner.isEmpty, remoteIsDefault: remote.corner.isEmpty) {
            merged.corner = remote.corner
            mt.corner = rt.corner
        }
        if shouldTakeRemote(localClock: lt.captureDetails, remoteClock: rt.captureDetails, localIsDefault: local.captureDetails.isEmpty, remoteIsDefault: remote.captureDetails.isEmpty) {
            merged.captureDetails = remote.captureDetails
            mt.captureDetails = rt.captureDetails
        }
        if shouldTakeRemote(localClock: lt.adjustments, remoteClock: rt.adjustments, localIsDefault: local.adjustments == nil, remoteIsDefault: remote.adjustments == nil) {
            merged.adjustments = remote.adjustments
            mt.adjustments = rt.adjustments
        }
        if shouldTakeRemote(localClock: lt.mediaType, remoteClock: rt.mediaType, localIsDefault: local.mediaType == .photo, remoteIsDefault: remote.mediaType == .photo) {
            merged.mediaType = remote.mediaType
            mt.mediaType = rt.mediaType
        }

        merged.fieldTimestamps = mt
        return merged
    }

    static func stampModifiedMetadata(
        previous: MotorsportPhotoMetadata?,
        current: MotorsportPhotoMetadata,
        clock: HybridLogicalClock
    ) -> MotorsportPhotoMetadata {
        var result = current
        var ts = result.fieldTimestamps ?? previous?.fieldTimestamps ?? MotorsportFieldTimestamps()
        if previous == nil || previous?.rating != current.rating { ts.rating = clock }
        if previous == nil || previous?.colorLabel != current.colorLabel { ts.colorLabel = clock }
        if previous == nil || previous?.rejected != current.rejected { ts.rejected = clock }
        if previous == nil || previous?.driver != current.driver { ts.driver = clock }
        if previous == nil || previous?.carNumber != current.carNumber { ts.carNumber = clock }
        if previous == nil || previous?.carClass != current.carClass { ts.carClass = clock }
        if previous == nil || previous?.position != current.position { ts.position = clock }
        if previous == nil || previous?.mediaType != current.mediaType { ts.mediaType = clock }
        result.fieldTimestamps = ts
        return result
    }

    static func merge(local: MotorsportPhotoMetadata, remote: MotorsportPhotoMetadata) -> MotorsportPhotoMetadata {
        var merged = local
        let lt = local.fieldTimestamps ?? MotorsportFieldTimestamps()
        let rt = remote.fieldTimestamps ?? MotorsportFieldTimestamps()
        var mt = lt

        if shouldTakeRemote(localClock: lt.rating, remoteClock: rt.rating, localIsDefault: local.rating == 0, remoteIsDefault: remote.rating == 0) {
            merged.rating = remote.rating
            mt.rating = rt.rating
        }
        if shouldTakeRemote(localClock: lt.colorLabel, remoteClock: rt.colorLabel, localIsDefault: local.colorLabel == nil, remoteIsDefault: remote.colorLabel == nil) {
            merged.colorLabel = remote.colorLabel
            mt.colorLabel = rt.colorLabel
        }
        if shouldTakeRemote(localClock: lt.rejected, remoteClock: rt.rejected, localIsDefault: !local.rejected, remoteIsDefault: !remote.rejected) {
            merged.rejected = remote.rejected
            mt.rejected = rt.rejected
        }
        if shouldTakeRemote(localClock: lt.driver, remoteClock: rt.driver, localIsDefault: local.driver.isEmpty, remoteIsDefault: remote.driver.isEmpty) {
            merged.driver = remote.driver
            mt.driver = rt.driver
        }
        if shouldTakeRemote(localClock: lt.carNumber, remoteClock: rt.carNumber, localIsDefault: local.carNumber.isEmpty, remoteIsDefault: remote.carNumber.isEmpty) {
            merged.carNumber = remote.carNumber
            mt.carNumber = rt.carNumber
        }
        if shouldTakeRemote(localClock: lt.carClass, remoteClock: rt.carClass, localIsDefault: local.carClass.isEmpty, remoteIsDefault: remote.carClass.isEmpty) {
            merged.carClass = remote.carClass
            mt.carClass = rt.carClass
        }
        if shouldTakeRemote(localClock: lt.position, remoteClock: rt.position, localIsDefault: local.position.isEmpty, remoteIsDefault: remote.position.isEmpty) {
            merged.position = remote.position
            mt.position = rt.position
        }
        if shouldTakeRemote(localClock: lt.mediaType, remoteClock: rt.mediaType, localIsDefault: local.mediaType == .photo, remoteIsDefault: remote.mediaType == .photo) {
            merged.mediaType = remote.mediaType
            mt.mediaType = rt.mediaType
        }

        merged.fieldTimestamps = mt
        return merged
    }

    private static func shouldTakeRemote(
        localClock: HybridLogicalClock?,
        remoteClock: HybridLogicalClock?,
        localIsDefault: Bool,
        remoteIsDefault: Bool
    ) -> Bool {
        switch (localClock, remoteClock) {
        case (.some(let l), .some(let r)):
            return r > l
        case (.none, .some):
            return true
        case (.some, .none):
            return false
        case (.none, .none):
            return localIsDefault && !remoteIsDefault
        }
    }
}
