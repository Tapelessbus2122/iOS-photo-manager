import CryptoKit
import Foundation
import Network

final class SyncSuppressionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var suppressed = false

    var isSuppressed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return suppressed
    }

    func set(_ value: Bool) {
        lock.lock()
        suppressed = value
        lock.unlock()
    }
}

@MainActor
final class CatalogSyncEngine: ObservableObject {
    static let shared = CatalogSyncEngine()
    nonisolated static let suppressionGate = SyncSuppressionGate()

    @Published private(set) var pairedPeers: [PairedSyncPeer] = []
    @Published private(set) var pendingPairingSessions: [SyncPairingPayload] = []
    @Published var recentPairingNotice: String?
    @Published var nasConfig: NASHubSyncConfig {
        didSet { persistNASConfig() }
    }
    @Published var receivePolicy: SyncReceiveOriginalsPolicy {
        didSet { persistReceivePolicy() }
    }
    @Published private(set) var isSyncing = false
    @Published private(set) var statusText = "Idle"
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var changelog: [SyncChangeRecord] = []
    @Published private(set) var lastError: String?

    private(set) var isApplyingRemoteChanges = false
    private(set) var clock: HybridLogicalClock

    let storageDirectory: URL
    let digestCache: SyncDigestCache
    private let debouncePersistence: Bool
    private let persistQueue = DispatchQueue(label: "com.tapelessbus.photoforge.sync-persist", qos: .utility)
    private var persistDebounceTask: Task<Void, Never>?
    private var hasDirtyClock = false
    private var hasDirtyChangelog = false
    private let peersURL: URL
    private let pendingPairingsURL: URL
    private let nasConfigURL: URL
    private let receivePolicyURL: URL
    private let changelogURL: URL
    private let clockURL: URL
    private let pendingPairingTTLSeconds: TimeInterval = 15 * 60

    init(storageDirectory: URL? = nil, debouncePersistence: Bool? = nil) {
        let dir = storageDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("CatalogSync", isDirectory: true)
        self.storageDirectory = dir
        self.debouncePersistence = debouncePersistence ?? (storageDirectory == nil)
        self.peersURL = dir.appendingPathComponent("paired-peers.json")
        self.pendingPairingsURL = dir.appendingPathComponent("pending-pairings.json")
        self.nasConfigURL = dir.appendingPathComponent("nas-hub-config.json")
        self.receivePolicyURL = dir.appendingPathComponent("receive-policy.json")
        self.changelogURL = dir.appendingPathComponent("changelog.json")
        self.clockURL = dir.appendingPathComponent("hlc-clock.json")
        self.digestCache = SyncDigestCache(storageURL: dir.appendingPathComponent("digest-cache.json"))

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if let clockData = try? Data(contentsOf: clockURL),
           let loadedClock = try? JSONDecoder().decode(HybridLogicalClock.self, from: clockData) {
            self.clock = loadedClock
        } else {
            self.clock = HybridLogicalClock(deviceID: DeviceIdentityStore.currentDeviceID)
        }

        if let nasData = try? Data(contentsOf: nasConfigURL),
           let loadedNAS = try? JSONDecoder().decode(NASHubSyncConfig.self, from: nasData) {
            self.nasConfig = loadedNAS
        } else {
            self.nasConfig = NASHubSyncConfig()
        }

        if let policyData = try? Data(contentsOf: receivePolicyURL),
           let loadedPolicy = try? JSONDecoder().decode(SyncReceiveOriginalsPolicy.self, from: policyData) {
            self.receivePolicy = loadedPolicy
        } else {
            self.receivePolicy = SyncReceiveOriginalsPolicy()
        }

        if let peersData = try? Data(contentsOf: peersURL),
           let loadedPeers = try? JSONDecoder().decode([PairedSyncPeer].self, from: peersData) {
            self.pairedPeers = loadedPeers
        }

        if let pendingData = try? Data(contentsOf: pendingPairingsURL),
           let loadedPending = try? JSONDecoder().decode([SyncPairingPayload].self, from: pendingData) {
            self.pendingPairingSessions = loadedPending
            pruneExpiredPendingPairings()
        }

        if let logData = try? Data(contentsOf: changelogURL) {
            let iso = JSONDecoder()
            iso.dateDecodingStrategy = .iso8601
            self.changelog = (try? iso.decode([SyncChangeRecord].self, from: logData)) ?? []
        }

        registerJobResumer()
    }

    nonisolated static func currentHLCNow() -> HybridLogicalClock {
        HybridLogicalClock(deviceID: DeviceIdentityStore.currentDeviceID)
    }

    func registerJobResumer() {
        JobManager.shared.registerPayloadResumer(for: .catalogSync) { [weak self] record, context in
            guard let self else { return .cancelled }
            guard case .catalogSync(let modeDescription, let peerDeviceID) = record.payload else {
                return .failed("Missing catalog sync parameters.")
            }
            return await self.resumeCatalogSync(
                modeDescription: modeDescription,
                peerDeviceID: peerDeviceID,
                jobContext: context
            )
        }
    }

    @MainActor
    private func resumeCatalogSync(
        modeDescription: String,
        peerDeviceID: String?,
        jobContext: JobExecutionContext
    ) async -> BackgroundJobOutcome {
        if let peerID = peerDeviceID,
           let peer = pairedPeers.first(where: { $0.id == peerID }) {
            let endpoint: NWEndpoint?
            if let discovered = PeerSyncTransport.shared.discoveredPeers.first(where: { $0.deviceID == peerID }) {
                endpoint = discovered.endpoint
            } else if let host = peer.lastKnownHost,
                      let portVal = peer.lastKnownPort,
                      let nwPort = NWEndpoint.Port(rawValue: portVal) {
                endpoint = .hostPort(host: NWEndpoint.Host(host), port: nwPort)
            } else {
                endpoint = nil
            }
            guard let endpoint else {
                return .needsAttention("Peer “\(peer.name)” is not currently visible on the local network.")
            }
            return await executePeerSync(peer: peer, endpoint: endpoint, jobContext: jobContext)
        }
        if modeDescription.contains("NAS") {
            return await executeNASHubSync(jobContext: jobContext)
        }
        return .needsAttention("Start sync from the Catalog Sync screen.")
    }

    // MARK: - Pairing

    func generatePairingPayload() -> SyncPairingPayload {
        pruneExpiredPendingPairings()
        PeerSyncTransport.shared.startAdvertisingAndBrowsing()
        let keyBase64 = SyncCryptoSession.generatePairingKeyBase64()
        let code = String(format: "%06d", Int.random(in: 0...999_999))
        let hints = PeerSyncTransport.shared.localLANIPv4Hints()
        let payload = SyncPairingPayload(
            deviceID: DeviceIdentityStore.currentDeviceID,
            deviceName: DeviceIdentityStore.currentDeviceName,
            pairingKeyBase64: keyBase64,
            code6: code,
            hostHints: hints.isEmpty ? nil : hints,
            port: PeerSyncTransport.shared.listeningPort
        )
        pendingPairingSessions.append(payload)
        if pendingPairingSessions.count > 10 {
            pendingPairingSessions.removeFirst(pendingPairingSessions.count - 10)
        }
        persistPendingPairings()
        return payload
    }

    @discardableResult
    func acceptPairing(payload: SyncPairingPayload) -> PairedSyncPeer? {
        guard payload.deviceID != DeviceIdentityStore.currentDeviceID else { return nil }
        let saved: PairedSyncPeer
        if let idx = pairedPeers.firstIndex(where: { $0.id == payload.deviceID }) {
            pairedPeers[idx].name = payload.deviceName
            pairedPeers[idx].pairingKeyBase64 = payload.pairingKeyBase64
            if let host = payload.hostHints?.first, !host.isEmpty {
                pairedPeers[idx].lastKnownHost = host
            }
            if let port = payload.port {
                pairedPeers[idx].lastKnownPort = port
            }
            saved = pairedPeers[idx]
        } else {
            let peer = PairedSyncPeer(
                id: payload.deviceID,
                name: payload.deviceName,
                pairingKeyBase64: payload.pairingKeyBase64,
                lastKnownHost: payload.hostHints?.first,
                lastKnownPort: payload.port
            )
            pairedPeers.append(peer)
            saved = peer
        }
        persistPeers()
        return saved
    }

    func updatePeerEndpoint(peerID: String, host: String?, port: UInt16?) {
        guard let idx = pairedPeers.firstIndex(where: { $0.id == peerID }) else { return }
        var changed = false
        if let host, !host.isEmpty, pairedPeers[idx].lastKnownHost != host {
            pairedPeers[idx].lastKnownHost = host
            changed = true
        }
        if let port, pairedPeers[idx].lastKnownPort != port {
            pairedPeers[idx].lastKnownPort = port
            changed = true
        }
        if changed {
            persistPeers()
        }
    }

    /// Resolves an already-paired peer or promotes a newly connecting peer whose handshake HMAC
    /// proves possession of one of this device's active QR pairing keys.
    func resolveOrCompleteIncomingPairing(for peerHello: SyncHandshakePayload) -> (peer: PairedSyncPeer, wasNewlyPaired: Bool)? {
        guard peerHello.deviceID != DeviceIdentityStore.currentDeviceID else { return nil }

        let cleanedName = peerHello.deviceName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = pairedPeers.firstIndex(where: { $0.id == peerHello.deviceID }) {
            if let cleanedName, !cleanedName.isEmpty, pairedPeers[idx].name != cleanedName {
                pairedPeers[idx].name = cleanedName
                persistPeers()
            }
            return (pairedPeers[idx], false)
        }

        pruneExpiredPendingPairings()
        guard let matchIdx = pendingPairingSessions.firstIndex(where: {
            SyncCryptoSession.verifyHandshakeHMAC(peerHello, pairingKeyBase64: $0.pairingKeyBase64)
        }) else {
            return nil
        }

        let matchedSession = pendingPairingSessions.remove(at: matchIdx)
        persistPendingPairings()

        let peerDisplayName = (cleanedName?.isEmpty == false) ? cleanedName! : "Paired Device"
        let newPeer = PairedSyncPeer(
            id: peerHello.deviceID,
            name: peerDisplayName,
            pairingKeyBase64: matchedSession.pairingKeyBase64
        )
        pairedPeers.append(newPeer)
        persistPeers()
        recentPairingNotice = "Paired with \(newPeer.name) (code \(matchedSession.code6))."
        statusText = "Paired with \(newPeer.name)"
        return (newPeer, true)
    }

    func updatePeerName(peerID: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = pairedPeers.firstIndex(where: { $0.id == peerID }) else { return }
        if pairedPeers[idx].name != trimmed {
            pairedPeers[idx].name = trimmed
            persistPeers()
        }
    }

    func pruneExpiredPendingPairings(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-pendingPairingTTLSeconds)
        let before = pendingPairingSessions.count
        pendingPairingSessions.removeAll { $0.createdAt < cutoff }
        if pendingPairingSessions.count != before {
            persistPendingPairings()
        }
    }

    func updatePeerCredentialSync(peerID: String, enabled: Bool) {
        guard let idx = pairedPeers.firstIndex(where: { $0.id == peerID }) else { return }
        pairedPeers[idx].syncServerCredentialsOverP2P = enabled
        persistPeers()
    }

    func removePeer(peerID: String) {
        pairedPeers.removeAll { $0.id == peerID }
        persistPeers()
    }

    func markPeerSynced(peerID: String) {
        guard let idx = pairedPeers.firstIndex(where: { $0.id == peerID }) else { return }
        pairedPeers[idx].lastSyncAt = Date()
        lastSyncAt = Date()
        persistPeers()
    }

    // MARK: - Changelog Recording

    @discardableResult
    func recordLocalChange(
        entityKind: SyncEntityKind,
        entityKey: String,
        isDelete: Bool = false,
        relativeFilePath: String? = nil,
        sha256: String? = nil
    ) -> HybridLogicalClock? {
        recordLocalChanges([(
            entityKind: entityKind,
            entityKey: entityKey,
            isDelete: isDelete,
            relativeFilePath: relativeFilePath,
            sha256: sha256
        )]).last
    }

    @discardableResult
    func recordLocalChanges(
        _ entries: [(
            entityKind: SyncEntityKind,
            entityKey: String,
            isDelete: Bool,
            relativeFilePath: String?,
            sha256: String?
        )]
    ) -> [HybridLogicalClock] {
        guard !entries.isEmpty, !isApplyingRemoteChanges, !Self.suppressionGate.isSuppressed else { return [] }
        var clocks: [HybridLogicalClock] = []
        clocks.reserveCapacity(entries.count)
        changelog.reserveCapacity(changelog.count + entries.count)
        for entry in entries {
            let ticked = clock.tick()
            clocks.append(ticked)
            changelog.append(SyncChangeRecord(
                clock: ticked,
                entityKind: entry.entityKind,
                entityKey: entry.entityKey,
                isDelete: entry.isDelete,
                payloadJSON: nil,
                relativeFilePath: entry.relativeFilePath,
                sha256: entry.sha256
            ))
        }
        trimChangelogPreservingTombstones()
        persistClock()
        persistChangelog()
        return clocks
    }

    /// Routine history is capped, but deletion markers are retained so unrelated
    /// photo activity cannot make a forgotten deletion resurrect from an old peer.
    private func trimChangelogPreservingTombstones() {
        guard changelog.count > 2000 else { return }
        let tombstones = changelog.filter {
            $0.isDelete && ($0.entityKind == .workflow || $0.entityKind == .gearPlanner)
        }
        let remainingCapacity = max(0, 2000 - tombstones.count)
        let regularRecords = changelog.filter {
            !($0.isDelete && ($0.entityKind == .workflow || $0.entityKind == .gearPlanner))
        }.suffix(remainingCapacity)
        changelog = Array(regularRecords) + tombstones
        changelog.sort { $0.clock < $1.clock }
    }

    /// Retain workflow and gear tombstones learned from other devices. Keeping the
    /// original record IDs makes this idempotent and lets NAS Hub devices forward
    /// deletions without creating a new change on every sync.
    private func rememberRemoteEntityChanges(_ incoming: [SyncChangeRecord]) {
        let existingIDs = Set(changelog.map(\.id))
        let newRecords = incoming.filter {
            $0.isDelete
                && ($0.entityKind == .workflow || $0.entityKind == .gearPlanner)
                && !existingIDs.contains($0.id)
        }
        guard !newRecords.isEmpty else { return }
        changelog.append(contentsOf: newRecords)
        changelog.sort { $0.clock < $1.clock }
        trimChangelogPreservingTombstones()
        persistChangelog()
    }

    func recordPhotoTombstone(eventID: UUID, sessionID: UUID, filename: String, sha256: String? = nil) {
        guard !PhotoFileFormat.isVideo(filename) else { return }
        let relPath = "\(eventID.uuidString)/\(sessionID.uuidString)/\(filename)"
        recordLocalChange(
            entityKind: .photoTombstone,
            entityKey: relPath,
            isDelete: true,
            relativeFilePath: relPath,
            sha256: sha256
        )
    }

    // MARK: - Enqueue Sync Jobs

    @discardableResult
    func syncWithPeer(_ peer: PairedSyncPeer, endpoint: NWEndpoint) -> UUID {
        lastError = nil
        return JobManager.shared.enqueue(
            kind: .catalogSync,
            title: "Catalog Sync · \(peer.name)",
            subtitle: "Direct encrypted Wi-Fi P2P",
            totalItems: 1,
            payload: .catalogSync(modeDescription: "P2P with \(peer.name)", peerDeviceID: peer.id),
            requiresNetwork: true
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.executePeerSync(peer: peer, endpoint: endpoint, jobContext: context)
        }
    }

    @discardableResult
    func syncWithNASHub() -> UUID {
        lastError = nil
        return JobManager.shared.enqueue(
            kind: .catalogSync,
            title: "Catalog Sync · NAS Hub",
            subtitle: nasConfig.remoteFolderPath,
            totalItems: 1,
            payload: .catalogSync(modeDescription: "NAS Hub", peerDeviceID: nil),
            requiresNetwork: true
        ) { [weak self] context in
            guard let self else { return .cancelled }
            return await self.executeNASHubSync(jobContext: context)
        }
    }

    private func executePeerSync(
        peer: PairedSyncPeer,
        endpoint: NWEndpoint,
        jobContext: JobExecutionContext
    ) async -> BackgroundJobOutcome {
        isSyncing = true
        statusText = "Connecting securely to \(peer.name)…"
        defer { isSyncing = false }

        do {
            try await jobContext.waitIfPaused(true)
            let result = try await PeerSyncTransport.shared.performSync(
                with: peer,
                endpoint: endpoint,
                jobContext: jobContext
            )
            markPeerSynced(peerID: peer.id)
            let summary = "Applied \(result.appliedChanges) update(s), fetched \(result.transferredPhotos) photo(s)"
            statusText = summary
            return .finished(subtitle: summary)
        } catch is CancellationError {
            statusText = "Cancelled"
            return jobContext.taskHandle.isExpired ? .interrupted : .cancelled
        } catch {
            lastError = error.localizedDescription
            statusText = "Sync failed: \(error.localizedDescription)"
            return .failed(error.localizedDescription)
        }
    }

    private func executeNASHubSync(jobContext: JobExecutionContext) async -> BackgroundJobOutcome {
        guard let serverID = nasConfig.serverID,
              let server = ServerStore.shared.profiles.first(where: { $0.id == serverID }) else {
            return .needsAttention("Select a configured NAS / Server in Catalog Sync before syncing via NAS Hub.")
        }

        isSyncing = true
        statusText = "Syncing via \(server.displayName)…"
        defer { isSyncing = false }

        do {
            try await jobContext.waitIfPaused(true)
            let result = try await NASHubSyncTransport.sync(
                config: nasConfig,
                server: server,
                jobContext: jobContext
            )
            nasConfig.lastSyncedAt = Date()
            let summary = "Applied \(result.appliedChanges) update(s), fetched \(result.transferredPhotos) photo(s)"
            nasConfig.lastStatus = summary
            lastSyncAt = nasConfig.lastSyncedAt
            statusText = summary
            return .finished(subtitle: summary)
        } catch is CancellationError {
            statusText = "Cancelled"
            return jobContext.taskHandle.isExpired ? .interrupted : .cancelled
        } catch {
            lastError = error.localizedDescription
            nasConfig.lastStatus = "Failed: \(error.localizedDescription)"
            statusText = "Sync failed: \(error.localizedDescription)"
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Snapshot & Merge Adapters

    func buildPeerPayload(includeSecrets: Bool) async throws -> PeerSyncCatalogPayload {
        flushPendingPersistence()
        let motorsport = MotorsportLibrary.shared
        let profile = try? motorsport.makeProfileSnapshot()
        let annotations = portableAnnotationsDictionary(from: PhotoAnnotationStore.annotationsSnapshot())
        let photoHashes = await computeAvailablePhotoHashes()

        let secrets: SyncKeychainSecretBundle?
        if includeSecrets {
            let entries = ServerStore.shared.profiles.map { server in
                SyncKeychainSecretBundle.Entry(
                    serverID: server.id,
                    password: ServerStore.shared.password(for: server),
                    sshPrivateKey: ServerStore.shared.sshPrivateKey(for: server)
                )
            }
            secrets = SyncKeychainSecretBundle(entries: entries)
        } else {
            secrets = nil
        }

        return PeerSyncCatalogPayload(
            deviceID: DeviceIdentityStore.currentDeviceID,
            deviceName: DeviceIdentityStore.currentDeviceName,
            changes: changelog,
            annotations: annotations,
            motorsportProfile: profile,
            motorsportPresets: motorsport.metadataPresets,
            workflows: WorkflowStore.shared.workflows,
            cubeSnapshot: CubeLUTLibrary.shared.makeSnapshot(includeEmbeddedFiles: true),
            backupPresets: BackupPresetStore.shared.presets,
            gearSnapshot: GearPlannerStore.shared.currentSnapshot(),
            serverProfiles: ServerStore.shared.profiles,
            keychainSecrets: secrets,
            availablePhotoHashes: photoHashes
        )
    }

    func buildNASDocument() async throws -> NASHubCatalogDocument {
        let peerEquivalent = try await buildPeerPayload(includeSecrets: false)
        return NASHubCatalogDocument(
            deviceID: peerEquivalent.deviceID,
            deviceName: peerEquivalent.deviceName,
            updatedAt: Date(),
            changes: peerEquivalent.changes,
            annotations: peerEquivalent.annotations,
            motorsportProfile: peerEquivalent.motorsportProfile,
            motorsportPresets: peerEquivalent.motorsportPresets,
            workflows: peerEquivalent.workflows,
            cubeSnapshot: peerEquivalent.cubeSnapshot,
            backupPresets: peerEquivalent.backupPresets,
            gearSnapshot: peerEquivalent.gearSnapshot,
            serverProfiles: peerEquivalent.serverProfiles,
            availablePhotoHashes: peerEquivalent.availablePhotoHashes.filter { !PhotoFileFormat.isVideo($0.key) }
        )
    }

    func applyIncomingPeerPayload(
        _ payload: PeerSyncCatalogPayload,
        trustSecretsFromPeer: Bool
    ) async throws -> (appliedCount: Int, missingPhotoPaths: [String]) {
        isApplyingRemoteChanges = true
        Self.suppressionGate.set(true)
        defer {
            Self.suppressionGate.set(false)
            isApplyingRemoteChanges = false
        }

        rememberRemoteEntityChanges(payload.changes)
        let entityChanges = changelog + payload.changes

        var applied = 0
        for rec in payload.changes {
            _ = clock.receive(remote: rec.clock)
        }
        persistClock()

        // 1. Motorsport events, pins, GPX, clock offsets, presets (skip if remote profile has 0 events)
        if let profile = payload.motorsportProfile, !profile.events.isEmpty {
            let previousEvents = MotorsportLibrary.shared.events
            if let summary = try? MotorsportLibrary.shared.importProfile(profile) {
                applied += summary.addedEvents + summary.mergedEvents
            }
            // Also merge per-field Motorsport metadata HLC LWW across matching sessions/filenames
            mergeIncomingSessionMetadata(incomingEvents: profile.events, existingEvents: previousEvents)
        }
        if !payload.motorsportPresets.isEmpty {
            applied += (try? MotorsportLibrary.shared.mergeImportedMetadataPresets(payload.motorsportPresets)) ?? 0
        }

        // 2. PhotoAnnotationStore per-field HLC LWW
        let expandedAnnotations = expandPortableAnnotations(payload.annotations)
        if !expandedAnnotations.isEmpty {
            applied += (try? PhotoAnnotationStore.mergeSyncedAnnotations(expandedAnnotations)) ?? 0
        }

        // 3. Workflows (including edits and deletion tombstones)
        applied += WorkflowStore.shared.mergeSynced(
            payload.workflows,
            changes: entityChanges
        )

        // 4. .cube LUT library & embedded files
        if let cube = payload.cubeSnapshot {
            if let res = try? CubeLUTLibrary.shared.importSnapshot(cube) {
                applied += res.addedPresets + res.updatedFavorites + res.restoredFiles
            }
        }

        // 5. Backup Presets
        if !payload.backupPresets.isEmpty {
            applied += BackupPresetStore.shared.mergeImported(payload.backupPresets)
        }

        // 6. Gear Locker, Packing Lists, Templates, Catalog & Battery Charge States
        if let gear = payload.gearSnapshot {
            let gearSummary = GearPlannerStore.shared.mergeSyncedSnapshot(
                gear,
                changes: entityChanges
            )
            applied += gearSummary.addedInventory
                + gearSummary.addedTemplates
                + gearSummary.addedLists
                + gearSummary.addedCatalogEntries
        }

        // 7. Server profiles (always non-secret first)
        if !payload.serverProfiles.isEmpty {
            applied += ServerStore.shared.mergeImportedProfiles(payload.serverProfiles)
        }

        // 8. Keychain secrets STRICTLY OVER ENCRYPTED P2P WHEN ALLOWED BY USER
        if trustSecretsFromPeer, let secrets = payload.keychainSecrets {
            for entry in secrets.entries {
                if let profile = ServerStore.shared.profiles.first(where: { $0.id == entry.serverID }) {
                    ServerStore.shared.upsert(
                        profile,
                        password: entry.password,
                        sshPrivateKey: entry.sshPrivateKey.isEmpty ? nil : entry.sshPrivateKey
                    )
                    applied += 1
                }
            }
        }

        // 9. Process Photo Tombstones -> hash off MainActor, then move local photos to 30-day Recently Deleted
        var deletedRelativePaths = Set<String>()
        var tombstonesToTrash: [(relPath: String, url: URL, eventID: UUID?, sessionID: UUID?)] = []
        let libraryRoot = MotorsportLibrary.libraryRoot
        for rec in payload.changes where rec.entityKind == .photoTombstone && rec.isDelete {
            guard let relPath = rec.relativeFilePath, !PhotoFileFormat.isVideo(relPath) else { continue }
            deletedRelativePaths.insert(relPath)
            let targetURL = libraryRoot.appendingPathComponent(relPath)
            if FileManager.default.fileExists(atPath: targetURL.path) {
                let parts = relPath.split(separator: "/").map(String.init)
                let evID = parts.count >= 2 ? UUID(uuidString: parts[0]) : nil
                let sessID = parts.count >= 3 ? UUID(uuidString: parts[1]) : nil
                tombstonesToTrash.append((relPath, targetURL, evID, sessID))
            }
        }
        var trashedAny = false
        if !tombstonesToTrash.isEmpty {
            let cache = self.digestCache
            let urls = tombstonesToTrash.map(\.url)
            let digests = await Task.detached(priority: .utility) { () -> [String: String] in
                var result: [String: String] = [:]
                for url in urls {
                    if let sha = try? cache.sha256(for: url) {
                        result[url.standardizedFileURL.path] = sha
                    }
                }
                return result
            }.value
            for item in tombstonesToTrash {
                if (try? RecentlyDeletedStore.shared.moveToRecentlyDeleted(
                    fileURL: item.url,
                    originalRelativePath: "MotorsportLibrary/\(item.relPath)",
                    eventID: item.eventID,
                    sessionID: item.sessionID,
                    sourceDeviceID: payload.deviceID,
                    precomputedSHA256: digests[item.url.standardizedFileURL.path]
                )) != nil {
                    applied += 1
                    trashedAny = true
                }
            }
            if trashedAny {
                try? MotorsportLibrary.shared.refreshPhotos()
            }
        }

        // 10. Determine missing photo originals (never request deleted photos, never request videos,
        // and honor this device's per-device Selective Sync receivePolicy)
        let localHashes = await computeAvailablePhotoHashes()
        let localDigestSet = Set(localHashes.values)
        var sessionsByEventAndID: [UUID: [UUID: MotorsportSession]] = [:]
        for event in MotorsportLibrary.shared.events {
            sessionsByEventAndID[event.id] = Dictionary(uniqueKeysWithValues: event.sessions.map { ($0.id, $0) })
        }
        var missingPaths: [String] = []
        for (relPath, remoteSHA) in payload.availablePhotoHashes {
            guard !PhotoFileFormat.isVideo(relPath) else { continue }
            guard !deletedRelativePaths.contains(relPath) else { continue }
            guard localHashes[relPath] == nil && !localDigestSet.contains(remoteSHA) else { continue }

            let parts = relPath.split(separator: "/")
            let evID = parts.count >= 1 ? UUID(uuidString: String(parts[0])) : nil
            let sessID = parts.count >= 2 ? UUID(uuidString: String(parts[1])) : nil
            let filename = parts.last.map(String.init) ?? relPath
            let meta = evID.flatMap { eID in
                sessID.flatMap { sID in
                    sessionsByEventAndID[eID]?[sID]?.annotations[filename]
                }
            }
            let rating = meta?.rating ?? 0
            let rejected = meta?.rejected ?? false

            guard receivePolicy.shouldDownloadOriginal(
                relativePath: relPath,
                eventID: evID,
                rating: rating,
                isRejected: rejected
            ) else {
                continue
            }
            missingPaths.append(relPath)
        }

        return (applied, missingPaths.sorted())
    }

    private func mergeIncomingSessionMetadata(incomingEvents: [MotorsportEvent], existingEvents: [MotorsportEvent]) {
        var existingByEvent: [UUID: [UUID: MotorsportSession]] = [:]
        for event in existingEvents {
            existingByEvent[event.id] = Dictionary(uniqueKeysWithValues: event.sessions.map { ($0.id, $0) })
        }
        var batch: [(eventID: UUID, sessionID: UUID, filename: String, metadata: MotorsportPhotoMetadata)] = []
        for incomingEvent in incomingEvents {
            for incomingSession in incomingEvent.sessions {
                let existingAnnotations = existingByEvent[incomingEvent.id]?[incomingSession.id]?.annotations
                for (filename, incomingMeta) in incomingSession.annotations {
                    guard !PhotoFileFormat.isVideo(filename) else { continue }
                    let merged: MotorsportPhotoMetadata
                    if let localMeta = existingAnnotations?[filename] {
                        merged = SyncConflictMerger.merge(local: localMeta, remote: incomingMeta)
                    } else {
                        merged = incomingMeta
                    }
                    batch.append((incomingEvent.id, incomingSession.id, filename, merged))
                }
            }
        }
        MotorsportLibrary.shared.applySyncedSessionMetadataBatch(batch)
    }

    // MARK: - Object Transfer Helpers (Photos Only)

    func loadLocalPhotoObject(relativePath: String) throws -> (Data, String) {
        guard !PhotoFileFormat.isVideo(relativePath) else {
            throw RemoteError.protocolError("Video files are excluded from catalog sync.")
        }
        let url = try safeLibraryURL(forRelativePath: relativePath)
        let data = try Data(contentsOf: url)
        let sha = FileDigest.sha256(data)
        digestCache.record(url: url, sha256: sha)
        return (data, sha)
    }

    func localPhotoObjectFileInfo(
        relativePath: String,
        deferPersist: Bool = false
    ) throws -> (url: URL, sha256: String, byteSize: Int64) {
        guard !PhotoFileFormat.isVideo(relativePath) else {
            throw RemoteError.protocolError("Video files are excluded from catalog sync.")
        }
        let url = try safeLibraryURL(forRelativePath: relativePath)
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        let byteSize = Int64(values.fileSize ?? 0)
        let sha = try digestCache.sha256(for: url)
        if !deferPersist {
            digestCache.persistIfDirty()
        }
        return (url, sha, byteSize)
    }

    @discardableResult
    func saveIncomingPhotoObject(
        relativePath: String,
        expectedSHA256: String,
        data: Data,
        deferSideEffects: Bool = false
    ) throws -> Bool {
        guard !PhotoFileFormat.isVideo(relativePath) else { return false }
        let actualSHA = FileDigest.sha256(data)
        guard actualSHA.lowercased() == expectedSHA256.lowercased() else {
            throw RemoteError.protocolError("SHA-256 verification failed receiving \(relativePath).")
        }
        let destURL = try safeLibraryURL(forRelativePath: relativePath)
        if FileManager.default.fileExists(atPath: destURL.path) {
            return false
        }
        try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = destURL.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).partial")
        try data.write(to: partial, options: .atomic)
        try FileManager.default.moveItem(at: partial, to: destURL)
        digestCache.record(url: destURL, sha256: actualSHA)
        if !deferSideEffects {
            digestCache.persistIfDirty()
            try? MotorsportLibrary.shared.refreshPhotos()
        }
        return true
    }

    /// Atomically commits a streamed temporary photo file after verifying its SHA-256 digest.
    @discardableResult
    func commitStreamedPhotoObject(
        tempFileURL: URL,
        relativePath: String,
        actualSHA256: String,
        expectedSHA256: String,
        deferSideEffects: Bool = false
    ) throws -> Bool {
        guard !PhotoFileFormat.isVideo(relativePath) else {
            try? FileManager.default.removeItem(at: tempFileURL)
            return false
        }
        guard actualSHA256.lowercased() == expectedSHA256.lowercased() else {
            try? FileManager.default.removeItem(at: tempFileURL)
            throw RemoteError.protocolError("SHA-256 verification failed receiving \(relativePath).")
        }
        let destURL = try safeLibraryURL(forRelativePath: relativePath)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try? FileManager.default.removeItem(at: tempFileURL)
            return false
        }
        try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: tempFileURL, to: destURL)
        digestCache.record(url: destURL, sha256: actualSHA256)
        if !deferSideEffects {
            digestCache.persistIfDirty()
            try? MotorsportLibrary.shared.refreshPhotos()
        }
        return true
    }

    func finalizeIncomingPhotoBatch(refreshPhotos: Bool = true) {
        digestCache.persistIfDirty()
        if refreshPhotos {
            try? MotorsportLibrary.shared.refreshPhotos()
        }
    }

    private func safeLibraryURL(forRelativePath relPath: String) throws -> URL {
        let rootStd = MotorsportLibrary.libraryRoot.standardizedFileURL
        let cleaned = relPath.split(separator: "/").filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        let resolved = cleaned.reduce(rootStd) { $0.appendingPathComponent(String($1)) }.standardizedFileURL
        guard resolved.path.hasPrefix(rootStd.path + "/") else {
            throw RemoteError.protocolError("Invalid sync object path.")
        }
        return resolved
    }

    private func computeAvailablePhotoHashes() async -> [String: String] {
        let root = MotorsportLibrary.libraryRoot
        guard FileManager.default.fileExists(atPath: root.path) else { return [:] }
        let events = MotorsportLibrary.shared.events
        let cache = self.digestCache

        return await Task.detached(priority: .utility) {
            var hashes: [String: String] = [:]
            var validPaths = Set<String>()
            let fm = FileManager.default
            for event in events {
                for session in event.sessions {
                    let folder = root
                        .appendingPathComponent(event.id.uuidString, isDirectory: true)
                        .appendingPathComponent(session.id.uuidString, isDirectory: true)
                    guard let files = try? fm.contentsOfDirectory(
                        at: folder,
                        includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                        options: [.skipsHiddenFiles]
                    ) else {
                        continue
                    }
                    for url in files where !url.hasDirectoryPath {
                        guard PhotoFileFormat.isPhoto(url.lastPathComponent), !PhotoFileFormat.isVideo(url.lastPathComponent) else {
                            continue
                        }
                        validPaths.insert(url.standardizedFileURL.path)
                        if let sha = try? cache.sha256(for: url) {
                            let rel = "\(event.id.uuidString)/\(session.id.uuidString)/\(url.lastPathComponent)"
                            hashes[rel] = sha
                        }
                    }
                }
            }
            cache.pruneMissing(keepingPaths: validPaths)
            cache.persistIfDirty()
            return hashes
        }.value
    }

    // MARK: - Cross-Device Key Normalization

    private func portableAnnotationsDictionary(from raw: [String: PhotoAnnotation]) -> [String: PhotoAnnotation] {
        var result: [String: PhotoAnnotation] = [:]
        let docsRoot = LocalStore.root.standardizedFileURL.path
        for (key, value) in raw {
            if key.hasPrefix("local|") {
                let rawPath = String(key.dropFirst("local|".count))
                if rawPath.hasPrefix(docsRoot + "/") {
                    let rel = String(rawPath.dropFirst(docsRoot.count + 1))
                    result["local-docs|\(rel)"] = value
                } else if let docsRange = rawPath.range(of: "/Documents/") {
                    let rel = String(rawPath[docsRange.upperBound...])
                    result["local-docs|\(rel)"] = value
                }
            } else {
                result[key] = value
            }
        }
        return result
    }

    private func expandPortableAnnotations(_ portable: [String: PhotoAnnotation]) -> [String: PhotoAnnotation] {
        var result: [String: PhotoAnnotation] = [:]
        for (key, value) in portable {
            if key.hasPrefix("local-docs|") {
                let rel = String(key.dropFirst("local-docs|".count))
                let localPath = LocalStore.root.appendingPathComponent(rel).path
                result["local|\(localPath)"] = value
            } else {
                result[key] = value
            }
        }
        return result
    }

    // MARK: - Persistence

    private func persistPeers() {
        if let data = try? JSONEncoder().encode(pairedPeers) {
            try? data.write(to: peersURL, options: .atomic)
        }
    }

    private func persistPendingPairings() {
        if let data = try? JSONEncoder().encode(pendingPairingSessions) {
            try? data.write(to: pendingPairingsURL, options: .atomic)
        }
    }

    private func persistNASConfig() {
        if let data = try? JSONEncoder().encode(nasConfig) {
            try? data.write(to: nasConfigURL, options: .atomic)
        }
    }

    private func persistReceivePolicy() {
        if let data = try? JSONEncoder().encode(receivePolicy) {
            try? data.write(to: receivePolicyURL, options: .atomic)
        }
    }

    func flushPendingPersistence() {
        persistDebounceTask?.cancel()
        persistDebounceTask = nil
        if hasDirtyClock {
            hasDirtyClock = false
            writeClockSynchronously(clock)
        }
        if hasDirtyChangelog {
            hasDirtyChangelog = false
            writeChangelogSynchronously(changelog)
        }
        digestCache.persistIfDirty()
    }

    private func scheduleDebouncedPersist() {
        persistDebounceTask?.cancel()
        persistDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled, let self else { return }
            self.dispatchPendingWritesToBackground()
        }
    }

    private func dispatchPendingWritesToBackground() {
        let clockSnapshot = hasDirtyClock ? clock : nil
        let changelogSnapshot = hasDirtyChangelog ? changelog : nil
        hasDirtyClock = false
        hasDirtyChangelog = false
        guard clockSnapshot != nil || changelogSnapshot != nil else { return }

        let cURL = clockURL
        let lURL = changelogURL
        persistQueue.async {
            if let clockSnapshot, let data = try? JSONEncoder().encode(clockSnapshot) {
                try? data.write(to: cURL, options: .atomic)
            }
            if let changelogSnapshot {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                if let data = try? encoder.encode(changelogSnapshot) {
                    try? data.write(to: lURL, options: .atomic)
                }
            }
        }
    }

    private func persistClock() {
        if debouncePersistence {
            hasDirtyClock = true
            scheduleDebouncedPersist()
        } else {
            hasDirtyClock = false
            writeClockSynchronously(clock)
        }
    }

    private func persistChangelog() {
        if debouncePersistence {
            hasDirtyChangelog = true
            scheduleDebouncedPersist()
        } else {
            hasDirtyChangelog = false
            writeChangelogSynchronously(changelog)
        }
    }

    private func writeClockSynchronously(_ snapshot: HybridLogicalClock) {
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: clockURL, options: .atomic)
        }
    }

    private func writeChangelogSynchronously(_ snapshot: [SyncChangeRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: changelogURL, options: .atomic)
        }
    }
}
