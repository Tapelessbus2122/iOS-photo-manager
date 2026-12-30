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
    case objectStreamStart(relativePath: String, sha256: String, byteSize: Int64, chunkCount: Int)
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
    @Published private(set) var listeningPort: UInt16?
    @Published private(set) var lastTransportError: String?
    @Published private(set) var discoveredPeers: [DiscoveredSyncPeer] = []

    private var listener: NWListener?
    private var browser: NWBrowser?
    nonisolated private static let networkQueue = DispatchQueue(label: "com.tapelessbus.photoforge.p2p-sync")

    private init() {}

    nonisolated static func makePeerToPeerTCPParameters() -> NWParameters {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        return params
    }

    func localLANIPv4Hints() -> [String] {
        LocalIPAddressResolver.allIPv4Interfaces()
            .filter { info in
                info.interfaceName.hasPrefix("en") || info.interfaceName.hasPrefix("bridge")
            }
            .map(\.ipAddress)
    }

    func startAdvertisingAndBrowsing() {
        startListener()
        startBrowser()
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
    }

    func stop() {
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        isAdvertising = false
        listeningPort = nil
        discoveredPeers.removeAll()
    }

    func startListener() {
        guard listener == nil else { return }
        do {
            let params = Self.makePeerToPeerTCPParameters()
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
                let readyPort = nwListener.port?.rawValue
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isAdvertising = true
                        self?.listeningPort = readyPort
                        self?.lastTransportError = nil
                    case .failed(let error):
                        self?.isAdvertising = false
                        self?.listeningPort = nil
                        self?.lastTransportError = error.localizedDescription
                        if self?.listener === nwListener {
                            self?.listener = nil
                        }
                    case .cancelled:
                        self?.isAdvertising = false
                        self?.listeningPort = nil
                        if self?.listener === nwListener {
                            self?.listener = nil
                        }
                    default:
                        break
                    }
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                Task.detached(priority: .userInitiated) { [weak self] in
                    await self?.handleIncomingConnection(conn)
                }
            }
            nwListener.start(queue: Self.networkQueue)
            self.listener = nwListener
        } catch {
            self.lastTransportError = error.localizedDescription
            AppDiagnostics.recordError("sync.p2p_listener_failed", error: error)
        }
    }

    func startBrowser() {
        guard browser == nil else { return }
        // IMPORTANT: Must use `.bonjourWithTXTRecord` so NWBrowser populates `result.metadata`
        // with the peer's `deviceID` and `name` TXT keys (plain `.bonjour` omits TXT records).
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: Self.serviceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: Self.makePeerToPeerTCPParameters())
        nwBrowser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed(let error):
                    self?.lastTransportError = error.localizedDescription
                    if self?.browser === nwBrowser {
                        self?.browser = nil
                    }
                case .cancelled:
                    if self?.browser === nwBrowser {
                        self?.browser = nil
                    }
                default:
                    break
                }
            }
        }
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
        nwBrowser.start(queue: Self.networkQueue)
        self.browser = nwBrowser
    }

    // MARK: - Outbound Pairing Confirmation

    nonisolated func performPairingConfirmation(
        with peer: PairedSyncPeer,
        endpoint: NWEndpoint
    ) async throws {
        let conn = NWConnection(to: endpoint, using: Self.makePeerToPeerTCPParameters())
        defer { conn.cancel() }

        try await connect(conn, timeoutSeconds: 5.0)

        let localDeviceID = DeviceIdentityStore.currentDeviceID
        let localDeviceName = await MainActor.run { DeviceIdentityStore.currentDeviceName }
        let session = try SyncCryptoSession(
            role: .initiator,
            pairingKeyBase64: peer.pairingKeyBase64,
            localDeviceID: localDeviceID,
            localDeviceName: localDeviceName
        )
        let myHello = session.makeHandshakeMessage()
        try await SyncWireFrame.sendRawFrame(JSONEncoder().encode(myHello), on: conn)
        let peerHelloData = try await SyncWireFrame.receiveRawFrame(on: conn)
        let peerHello = try JSONDecoder().decode(SyncHandshakePayload.self, from: peerHelloData)
        try session.completeHandshake(remote: peerHello)

        try await sendEncrypted(
            PeerSyncMessage.pairConfirm(
                deviceID: localDeviceID,
                deviceName: localDeviceName
            ),
            session: session,
            on: conn
        )
        let reply = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
        guard case .ack = reply else {
            throw RemoteError.protocolError("Unexpected pairing confirmation response from \(peer.name).")
        }
    }

    /// Tries Bonjour endpoint first (if discovered), then falls back to direct Wi-Fi/Hotspot IPv4 hostHints:port
    /// embedded in the QR payload so pairing works even when routers block multicast mDNS.
    nonisolated func performPairingConfirmation(
        with peer: PairedSyncPeer,
        preferredEndpoint: NWEndpoint?,
        hostHints: [String],
        port: UInt16?
    ) async throws -> (host: String?, port: UInt16?) {
        var candidates: [(endpoint: NWEndpoint, host: String?, port: UInt16?)] = []
        if let preferredEndpoint {
            candidates.append((preferredEndpoint, nil, port))
        }
        if let port, let nwPort = NWEndpoint.Port(rawValue: port) {
            for host in hostHints where !host.isEmpty {
                candidates.append((.hostPort(host: NWEndpoint.Host(host), port: nwPort), host, port))
            }
        }
        guard !candidates.isEmpty else {
            throw RemoteError.protocolError("No reachable Wi-Fi or Bonjour endpoint was found for \(peer.name).")
        }

        var lastError: Error = RemoteError.protocolError("Could not connect to \(peer.name).")
        for candidate in candidates {
            do {
                try await performPairingConfirmation(with: peer, endpoint: candidate.endpoint)
                return (candidate.host, candidate.port)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - Outbound Initiator Sync

    nonisolated func performSync(
        with peer: PairedSyncPeer,
        endpoint: NWEndpoint,
        jobContext: JobExecutionContext?
    ) async throws -> (appliedChanges: Int, transferredPhotos: Int) {
        let conn = NWConnection(to: endpoint, using: Self.makePeerToPeerTCPParameters())
        defer { conn.cancel() }

        try await connect(conn, timeoutSeconds: 8.0)

        let localDeviceID = DeviceIdentityStore.currentDeviceID
        let localDeviceName = await MainActor.run { DeviceIdentityStore.currentDeviceName }
        let session = try SyncCryptoSession(
            role: .initiator,
            pairingKeyBase64: peer.pairingKeyBase64,
            localDeviceID: localDeviceID,
            localDeviceName: localDeviceName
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
            for (index, _) in missingPhotoPaths.enumerated() {
                await jobContext?.updateProgress(
                    0.35 + (0.35 * Double(index) / Double(max(1, missingPhotoPaths.count))),
                    index,
                    missingPhotoPaths.count,
                    "Receiving photo \(index + 1)/\(missingPhotoPaths.count)…",
                    nil,
                    nil
                )
                if try await receivePhotoObject(session: session, on: conn) {
                    downloadedCount += 1
                }
            }
            let didDownload = downloadedCount > 0
            await MainActor.run {
                CatalogSyncEngine.shared.finalizeIncomingPhotoBatch(refreshPhotos: didDownload)
            }
        } else {
            try await sendEncrypted(PeerSyncMessage.requestObjects(relativePaths: []), session: session, on: conn)
        }

        // Fulfill any requested photo objects if responder asks
        let peerRequest = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
        if case .requestObjects(let wantedPaths) = peerRequest {
            let photoPaths = wantedPaths.filter { !PhotoFileFormat.isVideo($0) }
            for (index, relPath) in photoPaths.enumerated() {
                await jobContext?.updateProgress(
                    0.70 + (0.25 * Double(index) / Double(max(1, photoPaths.count))),
                    index,
                    photoPaths.count,
                    "Sending photo \(index + 1)/\(photoPaths.count)…",
                    nil,
                    nil
                )
                try await sendPhotoObjectStreamed(relativePath: relPath, session: session, on: conn)
            }
            if !photoPaths.isEmpty {
                await MainActor.run {
                    CatalogSyncEngine.shared.finalizeIncomingPhotoBatch(refreshPhotos: false)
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

    nonisolated private func handleIncomingConnection(_ conn: NWConnection) async {
        defer { conn.cancel() }
        do {
            try await connect(conn)

            let peerHelloData = try await SyncWireFrame.receiveRawFrame(on: conn)
            let peerHello = try JSONDecoder().decode(SyncHandshakePayload.self, from: peerHelloData)

            guard let resolved = await MainActor.run(body: {
                CatalogSyncEngine.shared.resolveOrCompleteIncomingPairing(for: peerHello)
            }) else {
                throw SyncCryptoError.handshakeAuthenticationFailed
            }
            let matchedPeer = resolved.peer

            let localDeviceID = DeviceIdentityStore.currentDeviceID
            let localDeviceName = await MainActor.run { DeviceIdentityStore.currentDeviceName }
            let session = try SyncCryptoSession(
                role: .responder,
                pairingKeyBase64: matchedPeer.pairingKeyBase64,
                localDeviceID: localDeviceID,
                localDeviceName: localDeviceName
            )
            try session.completeHandshake(remote: peerHello)
            let myHello = session.makeHandshakeMessage()
            try await SyncWireFrame.sendRawFrame(JSONEncoder().encode(myHello), on: conn)

            let firstMessage = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
            switch firstMessage {
            case .pairConfirm(let deviceID, let deviceName):
                await MainActor.run {
                    CatalogSyncEngine.shared.updatePeerName(peerID: deviceID, name: deviceName)
                }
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

                // Serve requested photos to initiator using low-RAM binary chunked streaming (strictly skip videos)
                let reqMsg = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
                var sentAny = false
                if case .requestObjects(let paths) = reqMsg {
                    for relPath in paths where !PhotoFileFormat.isVideo(relPath) {
                        try await sendPhotoObjectStreamed(relativePath: relPath, session: session, on: conn)
                        sentAny = true
                    }
                }

                let missingPhotos = mergeOutcome.missingPhotoPaths.filter { !PhotoFileFormat.isVideo($0) }
                try await sendEncrypted(PeerSyncMessage.requestObjects(relativePaths: missingPhotos), session: session, on: conn)
                var receivedAny = false
                for _ in missingPhotos {
                    if try await receivePhotoObject(session: session, on: conn) {
                        receivedAny = true
                    }
                }
                if sentAny || receivedAny {
                    let shouldRefresh = receivedAny
                    await MainActor.run {
                        CatalogSyncEngine.shared.finalizeIncomingPhotoBatch(refreshPhotos: shouldRefresh)
                    }
                }

                _ = try? await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
                await MainActor.run {
                    CatalogSyncEngine.shared.markPeerSynced(peerID: matchedPeer.id)
                }

            default:
                return
            }
        } catch {
            AppDiagnostics.recordError("sync.p2p_responder_failed", error: error)
        }
    }

    // MARK: - Binary Chunked Photo Streaming

    nonisolated static let streamChunkSize = 512 * 1024

    nonisolated private func sendPhotoObjectStreamed(
        relativePath: String,
        session: SyncCryptoSession,
        on conn: NWConnection
    ) async throws {
        guard let info = try? await MainActor.run(body: {
            try CatalogSyncEngine.shared.localPhotoObjectFileInfo(relativePath: relativePath, deferPersist: true)
        }) else {
            // Send empty stream header so receiver doesn't stall on a missing file
            try await sendEncrypted(
                PeerSyncMessage.objectStreamStart(relativePath: relativePath, sha256: "", byteSize: 0, chunkCount: 0),
                session: session,
                on: conn
            )
            return
        }

        let chunkSize = Self.streamChunkSize
        let chunkCount = info.byteSize == 0 ? 0 : Int((info.byteSize + Int64(chunkSize) - 1) / Int64(chunkSize))
        try await sendEncrypted(
            PeerSyncMessage.objectStreamStart(
                relativePath: relativePath,
                sha256: info.sha256,
                byteSize: info.byteSize,
                chunkCount: chunkCount
            ),
            session: session,
            on: conn
        )

        guard chunkCount > 0 else { return }
        let handle = try FileHandle(forReadingFrom: info.url)
        defer { try? handle.close() }

        for _ in 0..<chunkCount {
            let sealedChunk: Data = try autoreleasepool {
                let chunk = try handle.read(upToCount: chunkSize) ?? Data()
                return try session.seal(chunk)
            }
            try await SyncWireFrame.sendRawFrame(sealedChunk, on: conn)
        }
    }

    nonisolated private func receivePhotoObject(
        session: SyncCryptoSession,
        on conn: NWConnection
    ) async throws -> Bool {
        let header = try await receiveEncrypted(PeerSyncMessage.self, session: session, on: conn)
        switch header {
        case .objectChunk(let relPath, let digest, let data):
            guard !PhotoFileFormat.isVideo(relPath) else { return false }
            return try await MainActor.run {
                try CatalogSyncEngine.shared.saveIncomingPhotoObject(
                    relativePath: relPath,
                    expectedSHA256: digest,
                    data: data,
                    deferSideEffects: true
                )
            }

        case .objectStreamStart(let relPath, let expectedSHA, let byteSize, let chunkCount):
            guard !PhotoFileFormat.isVideo(relPath), byteSize > 0, !expectedSHA.isEmpty else {
                // Drain any unexpected chunks if needed
                for _ in 0..<max(0, chunkCount) {
                    let cipher = try await SyncWireFrame.receiveRawFrame(on: conn)
                    _ = try session.open(cipher)
                }
                return false
            }

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-P2PStream-\(UUID().uuidString).partial")
            FileManager.default.createFile(atPath: tempURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tempURL)
            var hasher = SHA256()

            do {
                for _ in 0..<chunkCount {
                    let cipher = try await SyncWireFrame.receiveRawFrame(on: conn)
                    try autoreleasepool {
                        let plainChunk = try session.open(cipher)
                        if !plainChunk.isEmpty {
                            hasher.update(data: plainChunk)
                            try handle.write(contentsOf: plainChunk)
                        }
                    }
                }
                try handle.close()
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                throw error
            }

            let actualSHA = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return try await MainActor.run {
                try CatalogSyncEngine.shared.commitStreamedPhotoObject(
                    tempFileURL: tempURL,
                    relativePath: relPath,
                    actualSHA256: actualSHA,
                    expectedSHA256: expectedSHA,
                    deferSideEffects: true
                )
            }

        default:
            return false
        }
    }

    nonisolated private func connect(_ conn: NWConnection, timeoutSeconds: Double = 8.0) async throws {
        let queue = Self.networkQueue
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = PeerOnceFlag()
            let timeoutWork = DispatchWorkItem {
                if once.tryFire() {
                    conn.cancel()
                    cont.resume(throwing: RemoteError.protocolError("Timed out connecting to peer on local network."))
                }
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.tryFire() {
                        timeoutWork.cancel()
                        cont.resume()
                    }
                case .failed(let err):
                    if once.tryFire() {
                        timeoutWork.cancel()
                        cont.resume(throwing: err)
                    }
                case .cancelled:
                    if once.tryFire() {
                        timeoutWork.cancel()
                        cont.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + max(1.0, timeoutSeconds), execute: timeoutWork)
        }
    }

    nonisolated private func sendEncrypted<T: Encodable>(_ value: T, session: SyncCryptoSession, on conn: NWConnection) async throws {
        let cipher: Data = try autoreleasepool {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let plain = try encoder.encode(value)
            return try session.seal(plain)
        }
        try await SyncWireFrame.sendRawFrame(cipher, on: conn)
    }

    nonisolated private func receiveEncrypted<T: Decodable>(_ type: T.Type, session: SyncCryptoSession, on conn: NWConnection) async throws -> T {
        let cipher = try await SyncWireFrame.receiveRawFrame(on: conn)
        return try autoreleasepool {
            let plain = try session.open(cipher)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(T.self, from: plain)
        }
    }
}
