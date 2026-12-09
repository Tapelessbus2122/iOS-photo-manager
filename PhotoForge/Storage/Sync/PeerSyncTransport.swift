import CryptoKit
import Foundation
import Network

struct DiscoveredSyncPeer: Identifiable, Equatable, Sendable {
    var id: String { deviceID }
    var deviceID: String
    var name: String
    var endpoint: NWEndpoint
}

struct SyncKeychainSecretBundle: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var serverID: UUID
        var password: String
        var sshPrivateKey: String
    }

    var entries: [Entry]
}

struct PeerSyncCatalogPayload: Codable, @unchecked Sendable {
    var deviceID: String
    var deviceName: String
    var changes: [SyncChangeRecord]
    var annotations: [String: PhotoAnnotation]
    var motorsportProfile: MotorsportProfile?
    var motorsportPresets: [MotorsportMetadataPreset]
    var workflows: [WorkflowDefinition]
    var cubeSnapshot: CubeLUTLibrarySnapshot?
    var backupPresets: [BackupPreset]
    var gearSnapshot: GearPlannerSnapshot?
    var serverProfiles: [ServerProfile]
    /// Encrypted P2P channel ONLY — never persisted or written to NAS Hub.
    var keychainSecrets: SyncKeychainSecretBundle?
    /// Photo originals available on sender keyed by relative `eventID/sessionID/filename` -> sha256 (excludes all videos).
    var availablePhotoHashes: [String: String]
}

enum PeerSyncMessage: Codable, @unchecked Sendable {
    case pairConfirm(deviceID: String, deviceName: String)
    case pushCatalog(PeerSyncCatalogPayload)
    case requestObjects(relativePaths: [String])
    case objectChunk(relativePath: String, sha256: String, data: Data)
    case ack(appliedChanges: Int, message: String)
}

private final class PeerOnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func tryFire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !fired else { return false }
        fired = true
        return true
    }
}

@MainActor
final class PeerSyncTransport: ObservableObject {
    static let shared = PeerSyncTransport()
    static let serviceType = "_photoforge-sync._tcp"

    @Published private(set) var isAdvertising = false
    @Published private(set) var discoveredPeers: [DiscoveredSyncPeer] = []

    private var listener: NWListener?
    private var browser: NWBrowser?
    private let networkQueue = DispatchQueue(label: "com.tapelessbus.photoforge.p2p-sync")

    private init() {}

    func startAdvertisingAndBrowsing() {
        startListener()
        startBrowser()
    }

    func stop() {
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        isAdvertising = false
        discoveredPeers.removeAll()
    }

    func startListener() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            let txt = NWTXTRecord([
                "deviceID": DeviceIdentityStore.currentDeviceID,
                "name": DeviceIdentityStore.currentDeviceName
            ])
            let nwListener = try NWListener(using: params)
            nwListener.service = NWListener.Service(
                name: DeviceIdentityStore.currentDeviceName,
                type: Self.serviceType,
                domain: nil,
                txtRecord: txt
            )
            nwListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isAdvertising = true
                    case .failed, .cancelled:
                        self?.isAdvertising = false
                    default:
                        break
                    }
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                Task {
                    await self?.handleIncomingConnection(conn)
                }
            }
            nwListener.start(queue: networkQueue)
            self.listener = nwListener
        } catch {
            AppDiagnostics.recordError("sync.p2p_listener_failed", error: error)
        }
    }

    func startBrowser() {
        guard browser == nil else { return }
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.serviceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: .tcp)
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            let peers = results.compactMap { result -> DiscoveredSyncPeer? in
                guard case .service(let serviceName, _, _, _) = result.endpoint else { return nil }
                var peerDeviceID = serviceName
                var peerDisplayName = serviceName
                if case .bonjour(let txt) = result.metadata {
                    if let dID = txt.dictionary["deviceID"], !dID.isEmpty {
                        peerDeviceID = dID
                    }
                    if let name = txt.dictionary["name"], !name.isEmpty {
                        peerDisplayName = name
                    }
                }
                guard peerDeviceID != DeviceIdentityStore.currentDeviceID else { return nil }
                return DiscoveredSyncPeer(
                    deviceID: peerDeviceID,
                    name: peerDisplayName,
                    endpoint: result.endpoint
                )
            }
            Task { @MainActor in
                self?.discoveredPeers = peers
            }
        }
        nwBrowser.start(queue: networkQueue)
        self.browser = nwBrowser
    }

    // MARK: - Outbound Pairing Confirmation

    func performPairingConfirmation(
        with peer: PairedSyncPeer,
        endpoint: NWEndpoint
    ) async throws {
        let conn = NWConnection(to: endpoint, using: .tcp)
        defer { conn.cancel() }

        try await connect(conn)

        let session = try SyncCryptoSession(
            role: .initiator,
            pairingKeyBase64: peer.pairingKeyBase64,
            localDeviceID: DeviceIdentityStore.currentDeviceID,
            localDeviceName: DeviceIdentityStore.currentDeviceName
        )
        let myHello = session.makeHandshakeMessage()
        try await SyncWireFrame.sendRawFrame(JSONEncoder().encode(myHello), on: conn)
        let peerHelloData = try await SyncWireFrame.receiveRawFrame(on: conn)
        let peerHello = try JSONDecoder().decode(SyncHandshakePayload.self, from: peerHelloData)
        try session.completeHandshake(remote: peerHello)

        try await sendEncrypted(
            PeerSyncMessage.pairConfirm(
                deviceID: DeviceIdentityStore.currentDeviceID,
                deviceName: DeviceIdentityStore.currentDeviceName
            ),
            session: session,
            on: conn
        )
        let reply = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
        guard case .ack = reply else {
            throw RemoteError.protocolError("Unexpected pairing confirmation response from \(peer.name).")
        }
    }

    // MARK: - Outbound Initiator Sync

    func performSync(
        with peer: PairedSyncPeer,
        endpoint: NWEndpoint,
        jobContext: JobExecutionContext?
    ) async throws -> (appliedChanges: Int, transferredPhotos: Int) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        defer { conn.cancel() }

        try await connect(conn)

        let session = try SyncCryptoSession(
            role: .initiator,
            pairingKeyBase64: peer.pairingKeyBase64,
            localDeviceID: DeviceIdentityStore.currentDeviceID,
            localDeviceName: DeviceIdentityStore.currentDeviceName
        )
        let myHello = session.makeHandshakeMessage()
        try await SyncWireFrame.sendRawFrame(JSONEncoder().encode(myHello), on: conn)
        let peerHelloData = try await SyncWireFrame.receiveRawFrame(on: conn)
        let peerHello = try JSONDecoder().decode(SyncHandshakePayload.self, from: peerHelloData)
        try session.completeHandshake(remote: peerHello)

        await jobContext?.updateProgress(0.2, 0, 1, "Sending catalog state to \(peer.name)…", nil, nil)
        let localPayload = try await CatalogSyncEngine.shared.buildPeerPayload(includeSecrets: peer.syncServerCredentialsOverP2P)
        try await sendEncrypted(PeerSyncMessage.pushCatalog(localPayload), session: session, on: conn)

        // Receive responder's catalog push
        let remotePushMsg = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
        guard case .pushCatalog(let remotePayload) = remotePushMsg else {
            throw RemoteError.protocolError("Unexpected peer sync response.")
        }

        let mergeOutcome = try await CatalogSyncEngine.shared.applyIncomingPeerPayload(
            remotePayload,
            trustSecretsFromPeer: peer.syncServerCredentialsOverP2P
        )

        // Request missing photo originals ONLY (videos are excluded)
        let missingPhotoPaths = mergeOutcome.missingPhotoPaths.filter { !PhotoFileFormat.isVideo($0) }
        var downloadedCount = 0

        if !missingPhotoPaths.isEmpty {
            try await sendEncrypted(PeerSyncMessage.requestObjects(relativePaths: missingPhotoPaths), session: session, on: conn)
            for _ in missingPhotoPaths {
                let msg = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
                if case .objectChunk(let relPath, let digest, let data) = msg {
                    if !PhotoFileFormat.isVideo(relPath) {
                        if try CatalogSyncEngine.shared.saveIncomingPhotoObject(
                            relativePath: relPath,
                            expectedSHA256: digest,
                            data: data
                        ) {
                            downloadedCount += 1
                        }
                    }
                }
            }
        } else {
            try await sendEncrypted(PeerSyncMessage.requestObjects(relativePaths: []), session: session, on: conn)
        }

        // Fulfill any requested photo objects if responder asks
        let peerRequest = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
        if case .requestObjects(let wantedPaths) = peerRequest {
            for relPath in wantedPaths where !PhotoFileFormat.isVideo(relPath) {
                if let (data, sha) = try? CatalogSyncEngine.shared.loadLocalPhotoObject(relativePath: relPath) {
                    try await sendEncrypted(PeerSyncMessage.objectChunk(relativePath: relPath, sha256: sha, data: data), session: session, on: conn)
                }
            }
        }

        try await sendEncrypted(
            PeerSyncMessage.ack(appliedChanges: mergeOutcome.appliedCount, message: "OK"),
            session: session,
            on: conn
        )
        return (mergeOutcome.appliedCount, downloadedCount)
    }

    // MARK: - Inbound Responder Handling

    private func handleIncomingConnection(_ conn: NWConnection) async {
        defer { conn.cancel() }
        do {
            try await connect(conn)

            let peerHelloData = try await SyncWireFrame.receiveRawFrame(on: conn)
            let peerHello = try JSONDecoder().decode(SyncHandshakePayload.self, from: peerHelloData)

            guard let resolved = CatalogSyncEngine.shared.resolveOrCompleteIncomingPairing(for: peerHello) else {
                throw SyncCryptoError.handshakeAuthenticationFailed
            }
            let matchedPeer = resolved.peer

            let session = try SyncCryptoSession(
                role: .responder,
                pairingKeyBase64: matchedPeer.pairingKeyBase64,
                localDeviceID: DeviceIdentityStore.currentDeviceID,
                localDeviceName: DeviceIdentityStore.currentDeviceName
            )
            try session.completeHandshake(remote: peerHello)
            let myHello = session.makeHandshakeMessage()
            try await SyncWireFrame.sendRawFrame(JSONEncoder().encode(myHello), on: conn)

            let firstMessage = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
            switch firstMessage {
            case .pairConfirm(let deviceID, let deviceName):
                CatalogSyncEngine.shared.updatePeerName(peerID: deviceID, name: deviceName)
                try await sendEncrypted(
                    PeerSyncMessage.ack(appliedChanges: 0, message: "Paired"),
                    session: session,
                    on: conn
                )
                return

            case .pushCatalog(let remotePayload):
                let localPayload = try await CatalogSyncEngine.shared.buildPeerPayload(
                    includeSecrets: matchedPeer.syncServerCredentialsOverP2P
                )
                try await sendEncrypted(PeerSyncMessage.pushCatalog(localPayload), session: session, on: conn)

                let mergeOutcome = try await CatalogSyncEngine.shared.applyIncomingPeerPayload(
                    remotePayload,
                    trustSecretsFromPeer: matchedPeer.syncServerCredentialsOverP2P
                )

                // Serve requested photos to initiator (strictly skip videos)
                let reqMsg = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
                if case .requestObjects(let paths) = reqMsg {
                    for relPath in paths where !PhotoFileFormat.isVideo(relPath) {
                        if let (data, sha) = try? CatalogSyncEngine.shared.loadLocalPhotoObject(relativePath: relPath) {
                            try await sendEncrypted(PeerSyncMessage.objectChunk(relativePath: relPath, sha256: sha, data: data), session: session, on: conn)
                        }
                    }
                }

                let missingPhotos = mergeOutcome.missingPhotoPaths.filter { !PhotoFileFormat.isVideo($0) }
                try await sendEncrypted(PeerSyncMessage.requestObjects(relativePaths: missingPhotos), session: session, on: conn)
                for _ in missingPhotos {
                    let chunkMsg = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
                    if case .objectChunk(let relPath, let digest, let data) = chunkMsg, !PhotoFileFormat.isVideo(relPath) {
                        _ = try CatalogSyncEngine.shared.saveIncomingPhotoObject(
                            relativePath: relPath,
                            expectedSHA256: digest,
                            data: data
                        )
                    }
                }

                _ = try? await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
                CatalogSyncEngine.shared.markPeerSynced(peerID: matchedPeer.id)

            default:
                return
            }
        } catch {
            AppDiagnostics.recordError("sync.p2p_responder_failed", error: error)
        }
    }

    private func connect(_ conn: NWConnection) async throws {
        let queue = self.networkQueue
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = PeerOnceFlag()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.tryFire() {
                        cont.resume()
                    }
                case .failed(let err):
                    if once.tryFire() {
                        cont.resume(throwing: err)
                    }
                case .cancelled:
                    if once.tryFire() {
                        cont.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
    }

    private func sendEncrypted<T: Encodable>(_ value: T, session: SyncCryptoSession, on conn: NWConnection) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plain = try encoder.encode(value)
        let cipher = try session.seal(plain)
        try await SyncWireFrame.sendRawFrame(cipher, on: conn)
    }

    private func receiveEncrypted<T: Decodable>(_ type: T.Type, session: SyncCryptoSession, on conn: NWConnection) async throws -> T {
        let cipher = try await SyncWireFrame.receiveRawFrame(on: conn)
        let plain = try session.open(cipher)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: plain)
    }
}
