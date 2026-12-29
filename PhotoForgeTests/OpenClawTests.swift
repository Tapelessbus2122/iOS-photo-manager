import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import PhotoForge

private final class MockOpenClawTransport: OpenClawWebSocketTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var inboundQueue: [String] = []
    private var receiveWaiters: [CheckedContinuation<String, Error>] = []
    private var closed = false
    private(set) var sentFrames: [String] = []
    private(set) var connectedURL: URL?
    var onSend: ((String, MockOpenClawTransport) -> Void)?

    func connect(url: URL) async throws {
        lock.lock()
        connectedURL = url
        lock.unlock()
    }

    func sendText(_ text: String) async throws {
        let handler: ((String, MockOpenClawTransport) -> Void)?
        lock.lock()
        if closed {
            lock.unlock()
            throw OpenClawGatewayError.notConnected
        }
        sentFrames.append(text)
        handler = onSend
        lock.unlock()
        handler?(text, self)
    }

    func receiveText() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if !inboundQueue.isEmpty {
                let next = inboundQueue.removeFirst()
                lock.unlock()
                continuation.resume(returning: next)
                return
            }
            if closed {
                lock.unlock()
                continuation.resume(throwing: OpenClawGatewayError.notConnected)
                return
            }
            receiveWaiters.append(continuation)
            lock.unlock()
        }
    }

    func close(code: URLSessionWebSocketTask.CloseCode, reason: String?) {
        lock.lock()
        closed = true
        let waiters = receiveWaiters
        receiveWaiters.removeAll()
        lock.unlock()
        for waiter in waiters {
            waiter.resume(throwing: OpenClawGatewayError.protocolError("WebSocket closed (\(code.rawValue))"))
        }
    }

    func enqueueInbound(_ json: OpenClawJSONValue) {
        enqueueInboundText(json.jsonString(pretty: false))
    }

    func enqueueInboundText(_ text: String) {
        lock.lock()
        if !receiveWaiters.isEmpty {
            let waiter = receiveWaiters.removeFirst()
            lock.unlock()
            waiter.resume(returning: text)
        } else {
            inboundQueue.append(text)
            lock.unlock()
        }
    }

    func sentJSONFrames() -> [OpenClawJSONValue] {
        lock.lock()
        let copy = sentFrames
        lock.unlock()
        return copy.compactMap(OpenClawJSONValue.parse)
    }
}

final class OpenClawTests: XCTestCase {

    // MARK: - Ed25519 Identity & V3 Signing

    func testDeviceIdentityV3SigningAndBase64URL() throws {
        let seed = Data((0..<32).map { UInt8($0) })
        let identity = try OpenClawDeviceIdentity(privateKeyRaw: seed)

        XCTAssertEqual(identity.deviceID.count, 64)
        XCTAssertEqual(identity.deviceID, identity.deviceID.lowercased())
        XCTAssertFalse(identity.publicKeyBase64URL.contains("+"))
        XCTAssertFalse(identity.publicKeyBase64URL.contains("/"))
        XCTAssertFalse(identity.publicKeyBase64URL.contains("="))

        let payload = OpenClawDeviceIdentity.buildAuthPayloadV3(
            deviceID: identity.deviceID,
            clientID: OpenClawProtocolConstants.clientID,
            clientMode: "ui",
            role: "operator",
            scopes: ["operator.read", "operator.write"],
            signedAtMs: 1_700_000_000_000,
            token: "secret-token",
            nonce: "nonce-123",
            platform: " iOS ",
            deviceFamily: " iPad "
        )
        XCTAssertEqual(
            payload,
            "v3|\(identity.deviceID)|openclaw-ios|ui|operator|operator.read,operator.write|1700000000000|secret-token|nonce-123|ios|ipad"
        )

        let deviceObj = try identity.makeConnectDeviceObject(
            clientID: OpenClawProtocolConstants.clientID,
            clientMode: "ui",
            role: "operator",
            scopes: ["operator.read", "operator.write"],
            token: "secret-token",
            nonce: "nonce-123",
            platform: "ios",
            deviceFamily: "iPad",
            signedAtMs: 1_700_000_000_000
        )

        let sigB64URL = try XCTUnwrap(deviceObj["signature"]?.stringValue)
        var padded = sigB64URL
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while padded.count % 4 != 0 { padded += "=" }
        let sigData = try XCTUnwrap(Data(base64Encoded: padded))

        let pubKey = try Curve25519.Signing.PublicKey(rawRepresentation: identity.publicKeyRaw)
        XCTAssertTrue(pubKey.isValidSignature(sigData, for: Data(payload.utf8)))
    }

    // MARK: - Gateway Protocol v4 Operator & Node Handshakes

    func testOperatorHandshakeChatSendAndStreaming() async throws {
        let identity = OpenClawDeviceIdentity.generate()
        let mock = MockOpenClawTransport()
        let tokenIssuedExpectation = expectation(description: "deviceToken issued")
        let finalEventExpectation = expectation(description: "final chat event")
        var issuedToken: String?
        var receivedStates: [String] = []
        var receivedDeltas: [String] = []

        mock.onSend = { text, transport in
            guard let frame = OpenClawJSONValue.parse(text),
                  frame["type"]?.stringValue == "req",
                  let id = frame["id"]?.stringValue,
                  let method = frame["method"]?.stringValue else {
                return
            }
            if method == "connect" {
                XCTAssertEqual(frame["params"]?["client"]?["id"]?.stringValue, "openclaw-ios")
                XCTAssertEqual(frame["params"]?["client"]?["mode"]?.stringValue, "ui")
                XCTAssertEqual(frame["params"]?["auth"]?["token"]?.stringValue, "shared-tok")
                transport.enqueueInbound(.object([
                    "type": .string("res"),
                    "id": .string(id),
                    "ok": .bool(true),
                    "payload": .object([
                        "protocol": .int(4),
                        "server": .object(["version": .string("2026.12"), "connId": .string("c1")]),
                        "auth": .object([
                            "scopes": .array([.string("operator.read"), .string("operator.write")]),
                            "deviceToken": .string("dev-tok-op")
                        ]),
                        "policy": .object([
                            "maxPayload": .int(16_000_000),
                            "tickIntervalMs": .int(20_000),
                            "attachments": .object(["maxBytes": .int(8_000_000), "maxImageBytes": .int(4_000_000)])
                        ])
                    ])
                ]))
            } else if method == "chat.send" {
                transport.enqueueInbound(.object([
                    "type": .string("res"),
                    "id": .string(id),
                    "ok": .bool(true),
                    "payload": .object(["runId": .string("run-1")])
                ]))
                transport.enqueueInbound(.object([
                    "type": .string("event"),
                    "event": .string("chat"),
                    "payload": .object([
                        "runId": .string("run-1"),
                        "sessionKey": .string("photoforge"),
                        "state": .string("delta"),
                        "deltaText": .string("Hello "),
                        "replace": .bool(false)
                    ])
                ]))
                transport.enqueueInbound(.object([
                    "type": .string("event"),
                    "event": .string("chat"),
                    "payload": .object([
                        "runId": .string("run-1"),
                        "sessionKey": .string("photoforge"),
                        "state": .string("delta"),
                        "deltaText": .string("Hello world"),
                        "replace": .bool(true)
                    ])
                ]))
                transport.enqueueInbound(.object([
                    "type": .string("event"),
                    "event": .string("chat"),
                    "payload": .object([
                        "runId": .string("run-1"),
                        "sessionKey": .string("photoforge"),
                        "state": .string("final"),
                        "message": .object(["content": .string("Hello world!")])
                    ])
                ]))
            }
        }

        let client = OpenClawGatewayClient(
            role: .operator,
            identity: identity,
            deviceFamily: "iPhone",
            transportFactory: { mock }
        )
        await client.setCallbacks(
            onDeviceTokenIssued: { token in
                issuedToken = token
                tokenIssuedExpectation.fulfill()
            },
            onChatEvent: { evt in
                receivedStates.append(evt.state)
                if let d = evt.deltaText { receivedDeltas.append(d) }
                if evt.state == "final" { finalEventExpectation.fulfill() }
            }
        )

        mock.enqueueInbound(.object([
            "type": .string("event"),
            "event": .string("connect.challenge"),
            "payload": .object(["nonce": .string("test-nonce")])
        ]))

        await client.start(
            url: URL(string: "ws://192.168.1.50:18789")!,
            displayName: "PhotoForge Test",
            sharedTokenProvider: { "shared-tok" },
            cachedDeviceTokenProvider: { nil },
            autoReconnect: false
        )

        await fulfillment(of: [tokenIssuedExpectation], timeout: 3.0)
        XCTAssertEqual(issuedToken, "dev-tok-op")
        let pol = await client.policy
        XCTAssertEqual(pol.maxImageBytes, 4_000_000)

        let runID = try await client.chatSend(sessionKey: "photoforge", message: "Hi")
        XCTAssertEqual(runID, "run-1")
        await fulfillment(of: [finalEventExpectation], timeout: 3.0)
        XCTAssertEqual(receivedStates, ["delta", "delta", "final"])
        XCTAssertEqual(receivedDeltas, ["Hello ", "Hello world"])

        await client.stop()
    }

    func testPairingRequiredHaltsReconnect() async {
        let identity = OpenClawDeviceIdentity.generate()
        let mock = MockOpenClawTransport()
        let pairedExp = expectation(description: "pairing required state")

        mock.onSend = { text, transport in
            guard let frame = OpenClawJSONValue.parse(text),
                  frame["method"]?.stringValue == "connect",
                  let id = frame["id"]?.stringValue else { return }
            transport.enqueueInbound(.object([
                "type": .string("res"),
                "id": .string(id),
                "ok": .bool(false),
                "error": .object([
                    "code": .string("1008"),
                    "message": .string("pairing required: approve device")
                ])
            ]))
        }

        let client = OpenClawGatewayClient(
            role: .node,
            identity: identity,
            deviceFamily: "iPad",
            transportFactory: { mock }
        )
        await client.setCallbacks(onStateChange: { state in
            if case .pairingRequired(let devID, _) = state {
                XCTAssertEqual(devID, identity.deviceID)
                pairedExp.fulfill()
            }
        })

        mock.enqueueInbound(.object([
            "type": .string("event"),
            "event": .string("connect.challenge"),
            "payload": .object(["nonce": .string("n1")])
        ]))

        await client.start(
            url: URL(string: "ws://192.168.1.50:18789")!,
            displayName: "PhotoForge iPad",
            sharedTokenProvider: { "tok" },
            cachedDeviceTokenProvider: { nil },
            autoReconnect: true
        )

        await fulfillment(of: [pairedExp], timeout: 3.0)
        let state = await client.currentState
        guard case .pairingRequired = state else {
            return XCTFail("Expected pairingRequired state, got \(state)")
        }
    }

    func testChallengeTimestampUsedAsDeviceSignedAt() async {
        let identity = OpenClawDeviceIdentity.generate()
        let mock = MockOpenClawTransport()
        let expectedTS: Int64 = 1_755_000_123_456
        let connectedExp = expectation(description: "connected using challenge ts")
        var observedSignedAt: Int64?

        mock.onSend = { text, transport in
            guard let frame = OpenClawJSONValue.parse(text),
                  frame["method"]?.stringValue == "connect",
                  let id = frame["id"]?.stringValue else { return }
            observedSignedAt = frame["params"]?["device"]?["signedAt"]?.int64Value
            transport.enqueueInbound(.object([
                "type": .string("res"),
                "id": .string(id),
                "ok": .bool(true),
                "payload": .object([
                    "type": .string("hello-ok"),
                    "protocol": .int(4),
                    "server": .object(["version": .string("2026.12.12")]),
                    "auth": .object(["scopes": .array([.string("operator.read")])])
                ])
            ]))
        }

        let client = OpenClawGatewayClient(
            role: .operator,
            identity: identity,
            deviceFamily: "iPhone",
            transportFactory: { mock }
        )
        await client.setCallbacks(onStateChange: { state in
            if case .connected = state {
                connectedExp.fulfill()
            }
        })

        mock.enqueueInbound(.object([
            "type": .string("event"),
            "event": .string("connect.challenge"),
            "payload": .object([
                "nonce": .string("nonce-ts"),
                "ts": .int(expectedTS)
            ])
        ]))

        await client.start(
            url: URL(string: "ws://192.168.1.50:18789")!,
            displayName: "PhotoForge iPhone",
            sharedTokenProvider: { "tok" },
            cachedDeviceTokenProvider: { nil },
            autoReconnect: false
        )

        await fulfillment(of: [connectedExp], timeout: 3.0)
        XCTAssertEqual(observedSignedAt, expectedTS)
        await client.stop()
    }

    func testUnauthorized1008ReportsErrorNotPairingRequired() async {
        let identity = OpenClawDeviceIdentity.generate()
        let mock = MockOpenClawTransport()
        let errorExp = expectation(description: "error state for unauthorized 1008")

        mock.onSend = { text, transport in
            guard let frame = OpenClawJSONValue.parse(text),
                  frame["method"]?.stringValue == "connect",
                  let id = frame["id"]?.stringValue else { return }
            transport.enqueueInbound(.object([
                "type": .string("res"),
                "id": .string(id),
                "ok": .bool(false),
                "error": .object([
                    "code": .string("1008"),
                    "message": .string("unauthorized: gateway token mismatch")
                ])
            ]))
        }

        let client = OpenClawGatewayClient(
            role: .operator,
            identity: identity,
            deviceFamily: "iPhone",
            transportFactory: { mock }
        )
        await client.setCallbacks(onStateChange: { state in
            if case .error(let msg) = state {
                XCTAssertTrue(msg.lowercased().contains("token mismatch"))
                errorExp.fulfill()
            }
        })

        mock.enqueueInbound(.object([
            "type": .string("event"),
            "event": .string("connect.challenge"),
            "payload": .object(["nonce": .string("n-unauth")])
        ]))

        await client.start(
            url: URL(string: "ws://192.168.1.50:18789")!,
            displayName: "PhotoForge iPhone",
            sharedTokenProvider: { "wrong" },
            cachedDeviceTokenProvider: { nil },
            autoReconnect: true
        )

        await fulfillment(of: [errorExp], timeout: 3.0)
        let state = await client.currentState
        guard case .error = state else {
            return XCTFail("Expected .error state for unauthorized 1008, got \(state)")
        }
    }

    func testGatewayWebSocketURLPreservesInlinePortAndScheme() {
        var cfg = OpenClawConnectionConfig()
        cfg.port = 18789
        cfg.useTLS = false

        cfg.host = "192.168.1.50:19000"
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "ws://192.168.1.50:19000")

        cfg.host = "wss://nas.example.com:8443/ws"
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "wss://nas.example.com:8443/ws")

        cfg.host = "wss://nassssss.tail639c0d.ts.net"
        cfg.port = 18789
        cfg.useTLS = false
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "wss://nassssss.tail639c0d.ts.net")

        cfg.host = "nassssss.tail639c0d.ts.net"
        cfg.port = 18789
        cfg.useTLS = true
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "wss://nassssss.tail639c0d.ts.net")

        cfg.host = "nassssss.tail639c0d.ts.net/openclaw/"
        cfg.port = 18789
        cfg.useTLS = true
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "wss://nassssss.tail639c0d.ts.net/openclaw")

        cfg.host = "nassssss.tail639c0d.ts.net"
        cfg.port = 8443
        cfg.useTLS = true
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "wss://nassssss.tail639c0d.ts.net:8443")

        cfg.host = "192.168.1.50"
        cfg.port = 18789
        cfg.useTLS = false
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "ws://192.168.1.50:18789")

        cfg.host = "[::1]:19123"
        XCTAssertEqual(cfg.gatewayWebSocketURL?.absoluteString, "ws://[::1]:19123")
    }

    @MainActor
    func testConnectionPresetsCRUDPersistenceAndMigration() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openclaw-presets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let stateURL = tempDir.appendingPathComponent("openclaw-state.json")

        // 1. Seed a legacy v1 state file (no presets / activePresetID keys) to verify auto-migration.
        var legacyConfig = OpenClawConnectionConfig()
        legacyConfig.host = "192.168.1.50"
        legacyConfig.port = 18789
        legacyConfig.useTLS = false
        legacyConfig.defaultSessionKey = "photoforge"
        legacyConfig.deviceDisplayName = "PhotoForge iPad"
        legacyConfig.enableOperatorRole = true
        legacyConfig.enableNodeRole = true
        let legacyConfigObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacyConfig))
        let legacyJSON: [String: Any] = [
            "version": 1,
            "config": legacyConfigObject
        ]
        try JSONSerialization.data(withJSONObject: legacyJSON).write(to: stateURL)

        let mgr = OpenClawManager(
            storageURL: stateURL,
            identity: OpenClawDeviceIdentity.generate(),
            sharedTokenProvider: { "" },
            cachedOperatorTokenProvider: { nil },
            cachedNodeTokenProvider: { nil },
            localMCPTokenProvider: { "test-mcp-token" },
            onDeviceTokenStore: { _, _ in },
            autoStart: false
        )

        XCTAssertEqual(mgr.connectionPresets.count, 1)
        XCTAssertEqual(mgr.activePreset?.name, "Default")
        XCTAssertEqual(mgr.activePreset?.endpointSubtitle, "ws://192.168.1.50:18789")

        // 2. Create a second preset with different host/port/TLS/session/roles.
        mgr.config.host = "nas.example.com"
        mgr.config.port = 8443
        mgr.config.useTLS = true
        mgr.config.defaultSessionKey = "trackside"
        mgr.config.enableNodeRole = false
        let remote = mgr.saveCurrentAsPreset(name: "Remote VPS", token: "super-secret-remote-token")
        defer { OpenClawSecretStore.deletePresetTokens(for: remote.id) }
        if let firstID = mgr.connectionPresets.first?.id {
            defer { OpenClawSecretStore.deletePresetTokens(for: firstID) }
        }

        XCTAssertEqual(mgr.connectionPresets.count, 2)
        XCTAssertEqual(mgr.activePresetID, remote.id)
        XCTAssertEqual(remote.endpointSubtitle, "wss://nas.example.com:8443")

        // Ensure secrets never leaked to JSON on disk.
        let diskText = try String(contentsOf: stateURL, encoding: .utf8)
        XCTAssertFalse(diskText.contains("super-secret-remote-token"))

        // 3. Reload from disk and verify presets persist.
        let reloaded = OpenClawManager(
            storageURL: stateURL,
            identity: OpenClawDeviceIdentity.generate(),
            sharedTokenProvider: { "" },
            cachedOperatorTokenProvider: { nil },
            cachedNodeTokenProvider: { nil },
            localMCPTokenProvider: { "test-mcp-token" },
            onDeviceTokenStore: { _, _ in },
            autoStart: false
        )
        XCTAssertEqual(reloaded.connectionPresets.count, 2)
        XCTAssertEqual(reloaded.activePresetID, remote.id)

        // 4. Switch back to Default without auto-reconnect and verify config updated.
        let defaultPreset = reloaded.connectionPresets[0]
        reloaded.selectPreset(id: defaultPreset.id, autoReconnect: false)
        XCTAssertEqual(reloaded.config.host, "192.168.1.50")
        XCTAssertEqual(reloaded.config.port, 18789)
        XCTAssertFalse(reloaded.config.useTLS)
        XCTAssertEqual(reloaded.activeSessionKey, "photoforge")
        XCTAssertTrue(reloaded.config.enableNodeRole)

        // 5. Rename, update unsaved changes, and delete.
        reloaded.renamePreset(id: defaultPreset.id, to: "Home LAN")
        XCTAssertEqual(reloaded.activePreset?.name, "Home LAN")

        reloaded.config.port = 18799
        XCTAssertTrue(reloaded.activePresetHasUnsavedChanges)
        reloaded.updateActivePresetFromCurrentConfig()
        XCTAssertFalse(reloaded.activePresetHasUnsavedChanges)
        XCTAssertEqual(reloaded.activePreset?.port, 18799)

        reloaded.deletePreset(id: remote.id)
        XCTAssertEqual(reloaded.connectionPresets.count, 1)
        OpenClawSecretStore.deletePresetTokens(for: defaultPreset.id)
    }

    func testStripThinkingRemovesClosedAndStreamingBlocks() {
        let closed = "<think>Let me check the gear list.\nLine 2</think>\n\nYou have a Sony A1."
        XCTAssertEqual(OpenClawMessageFormatter.stripThinking(closed), "You have a Sony A1.")

        let multi = "<thought>step 1</thought>Answer part 1.<reasoning>step 2</reasoning>\n\nAnswer part 2."
        XCTAssertEqual(OpenClawMessageFormatter.stripThinking(multi), "Answer part 1.\n\nAnswer part 2.")

        let streamingUnclosed = "<think>still reasoning about batteries"
        XCTAssertEqual(OpenClawMessageFormatter.stripThinking(streamingUnclosed), "")

        let mixedStreaming = "Summary:\n<analysis>checking..."
        XCTAssertEqual(OpenClawMessageFormatter.stripThinking(mixedStreaming), "Summary:")

        let clean = "Everything is packed and charged to 100%."
        XCTAssertEqual(OpenClawMessageFormatter.stripThinking(clean), clean)
    }

    func testStripInjectedContextBlockFromUserHistory() {
        let raw = "[PhotoForge Context]\nPhotoForge Live State: Owned Gear (2): Sony A1, NP-FZ100\n[/PhotoForge Context]\n\nWhat gear do I have?"
        XCTAssertEqual(OpenClawGatewayClient.stripInjectedContextBlock(from: raw), "What gear do I have?")
    }

    @MainActor
    func testBuildLiveContextSnapshotRespectsPermissions() {
        let permsOff = OpenClawPermissionConfig(
            readOnlyMode: false,
            readMotorsport: false,
            readGear: false,
            readWorkflowsAndFiles: false,
            readServersAndSync: false
        )
        XCTAssertNil(OpenClawToolRegistry.live.buildLiveContextSnapshot(permissions: permsOff))

        var permsGearOnly = permsOff
        permsGearOnly.readGear = true
        let snapshot = OpenClawToolRegistry.live.buildLiveContextSnapshot(permissions: permsGearOnly)
        XCTAssertNotNil(snapshot)
        XCTAssertTrue(snapshot?.summary.contains("Owned Gear") == true)
        XCTAssertNil(snapshot?.detail["activeEvent"])
    }

    @MainActor
    func testNewTrackPlanningOpticsAndAnalyticsTools() async {
        let circuitsRes = await OpenClawToolRegistry.live.execute(
            toolName: "search_race_circuits",
            arguments: ["query": .string("Laguna")]
        )
        XCTAssertFalse(circuitsRes.isError)
        XCTAssertGreaterThan(circuitsRes.structuredContent?["totalMatched"]?.intValue ?? 0, 0)

        let sunRes = await OpenClawToolRegistry.live.execute(
            toolName: "get_sun_and_light_plan",
            arguments: [
                "circuitQuery": .string("Laguna Seca"),
                "date": .string("2026-07-15T18:00:00Z"),
                "aimBearingDegrees": .double(270)
            ]
        )
        XCTAssertFalse(sunRes.isError)
        XCTAssertNotNil(sunRes.structuredContent?["sunrise"]?.stringValue)
        XCTAssertNotNil(sunRes.structuredContent?["sunset"]?.stringValue)
        XCTAssertNotNil(sunRes.structuredContent?["lightingAssessment"]?["headline"]?.stringValue)

        let opticsRes = await OpenClawToolRegistry.live.execute(
            toolName: "calculate_optics_and_panning",
            arguments: [
                "focalLengthMM": .double(200),
                "aperture": .double(8.0),
                "distanceMeters": .double(25),
                "speedKPH": .double(180)
            ]
        )
        XCTAssertFalse(opticsRes.isError)
        XCTAssertGreaterThan(opticsRes.structuredContent?["depthOfField"]?["hyperfocalMeters"]?.doubleValue ?? 0, 0)
        XCTAssertNotNil(opticsRes.structuredContent?["panning"]?["sweetSpotPanShutter"]?.stringValue)
        XCTAssertNotNil(opticsRes.structuredContent?["framing"]?["verdict"]?.stringValue)

        let analyticsRes = await OpenClawToolRegistry.live.execute(
            toolName: "get_session_analytics",
            arguments: [:]
        )
        XCTAssertFalse(analyticsRes.isError)
        XCTAssertNotNil(analyticsRes.structuredContent?["totalPhotos"]?.intValue)
    }

    func testHandsOffPresetAndEventPingConfig() {
        var perms = OpenClawPermissionConfig()
        perms.readOnlyMode = true
        perms.requireApprovalForMetadataWrites = true
        perms.requireApprovalForHeavyJobs = true
        XCTAssertFalse(perms.isHandsOffPresetActive)

        perms.applyHandsOffPreset()
        XCTAssertTrue(perms.isHandsOffPresetActive)
        XCTAssertFalse(perms.readOnlyMode)
        XCTAssertFalse(perms.requireApprovalForMetadataWrites)
        XCTAssertFalse(perms.requireApprovalForHeavyJobs)

        var pings = OpenClawEventPingConfig()
        XCTAssertFalse(pings.allows(.lowBattery))
        pings.enabled = true
        XCTAssertTrue(pings.allows(.lowBattery))
        pings.lowBatteryBeforeShoot = false
        XCTAssertFalse(pings.allows(.lowBattery))
        XCTAssertEqual(pings.targetSessionKey(fallbackActiveKey: "photoforge"), "photoforge")
        pings.alertsSessionKeyOverride = "photoforge-alerts"
        XCTAssertEqual(pings.targetSessionKey(fallbackActiveKey: "photoforge"), "photoforge-alerts")
    }

    func testNodeHandshakeToolsUpdateAndInvokeResult() async throws {
        let identity = OpenClawDeviceIdentity.generate()
        let mock = MockOpenClawTransport()
        let invokeExp = expectation(description: "node invoke received")

        mock.onSend = { text, transport in
            guard let frame = OpenClawJSONValue.parse(text),
                  let id = frame["id"]?.stringValue,
                  let method = frame["method"]?.stringValue else { return }
            switch method {
            case "connect":
                XCTAssertEqual(frame["params"]?["client"]?["mode"]?.stringValue, "node")
                let cmds = frame["params"]?["commands"]?.arrayValue?.compactMap(\.stringValue) ?? []
                XCTAssertEqual(cmds, ["mcp.tools.call.v1"])
                transport.enqueueInbound(.object([
                    "type": .string("res"),
                    "id": .string(id),
                    "ok": .bool(true),
                    "payload": .object(["protocol": .int(4)])
                ]))
            case "node.pluginTools.update", "node.invoke.result":
                transport.enqueueInbound(.object([
                    "type": .string("res"),
                    "id": .string(id),
                    "ok": .bool(true),
                    "payload": .object([:])
                ]))
            default:
                break
            }
        }

        let client = OpenClawGatewayClient(
            role: .node,
            identity: identity,
            deviceFamily: "iPhone",
            transportFactory: { mock }
        )
        var capturedRequest: OpenClawNodeInvokeRequest?
        await client.setCallbacks(onNodeInvokeRequest: { req in
            capturedRequest = req
            invokeExp.fulfill()
        })

        mock.enqueueInbound(.object([
            "type": .string("event"),
            "event": .string("connect.challenge"),
            "payload": .object(["nonce": .string("node-nonce")])
        ]))

        await client.start(
            url: URL(string: "ws://192.168.1.50:18789")!,
            displayName: "PhotoForge Node",
            sharedTokenProvider: { "tok" },
            cachedDeviceTokenProvider: { nil },
            autoReconnect: false
        )

        try await client.nodePluginToolsUpdate(tools: OpenClawToolRegistry.nodePluginToolDescriptors(for: OpenClawPermissionConfig()))

        mock.enqueueInbound(.object([
            "type": .string("event"),
            "event": .string("node.invoke.request"),
            "payload": .object([
                "id": .string("inv-1"),
                "nodeId": .string(identity.deviceID),
                "command": .string("mcp.tools.call.v1"),
                "paramsJSON": .string("{\"server\":\"photoforge\",\"tool\":\"list_gear_inventory\",\"arguments\":{}}")
            ])
        ]))

        await fulfillment(of: [invokeExp], timeout: 3.0)
        XCTAssertEqual(capturedRequest?.id, "inv-1")
        try await client.nodeInvokeResult(
            id: "inv-1",
            nodeID: identity.deviceID,
            ok: true,
            payload: OpenClawMCPToolResult.json(["total": .int(0)]).jsonValue
        )
        let sentMethods = mock.sentJSONFrames().compactMap { $0["method"]?.stringValue }
        XCTAssertTrue(sentMethods.contains("node.pluginTools.update"))
        XCTAssertTrue(sentMethods.contains("node.invoke.result"))
        await client.stop()
    }

    // MARK: - Local Streamable HTTP MCP Server

    func testLocalMCPServerAuthLifecycleAndChunkedParsing() async throws {
        let server = OpenClawMCPServer(
            bearerTokenProvider: { "super-secret-bearer" },
            toolListHandler: { OpenClawToolRegistry.mcpToolDefinitions(for: OpenClawPermissionConfig()) },
            toolCallHandler: { name, args in
                .json(["called": .string(name), "argCount": .int(Int64(args.count))])
            }
        )

        // /health works without auth
        let healthResp = await server.handleHTTPRequest(OpenClawHTTPRequest(method: "GET", path: "/health", headers: [:], body: Data()))
        XCTAssertEqual(healthResp.statusCode, 200)

        // /mcp without auth -> 401
        let unauthResp = await server.handleHTTPRequest(OpenClawHTTPRequest(method: "POST", path: "/mcp", headers: [:], body: Data("{}".utf8)))
        XCTAssertEqual(unauthResp.statusCode, 401)

        // /mcp with wrong Bearer -> 401
        let wrongResp = await server.handleHTTPRequest(OpenClawHTTPRequest(
            method: "POST",
            path: "/mcp",
            headers: ["Authorization": "Bearer wrong"],
            body: Data("{}".utf8)
        ))
        XCTAssertEqual(wrongResp.statusCode, 401)

        let authHeaders = ["Authorization": "Bearer super-secret-bearer"]

        // initialize
        let initBody = OpenClawJSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .int(1),
            "method": .string("initialize"),
            "params": .object(["protocolVersion": .string("2025-03-26")])
        ]).jsonString()
        let initResp = await server.handleHTTPRequest(OpenClawHTTPRequest(method: "POST", path: "/mcp", headers: authHeaders, body: Data(initBody.utf8)))
        XCTAssertEqual(initResp.statusCode, 200)
        let sessionID = try XCTUnwrap(initResp.headers["Mcp-Session-Id"])

        // tools/list
        let listBody = OpenClawJSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .int(2),
            "method": .string("tools/list")
        ]).jsonString()
        let listResp = await server.handleHTTPRequest(OpenClawHTTPRequest(method: "POST", path: "/mcp", headers: authHeaders.merging(["Mcp-Session-Id": sessionID]) { $1 }, body: Data(listBody.utf8)))
        let listJSON = try XCTUnwrap(OpenClawJSONValue.parse(listResp.body))
        XCTAssertEqual(listJSON["result"]?["tools"]?.arrayValue?.count, 29)

        // tools/call
        let callBody = OpenClawJSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .int(3),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("list_gear_inventory"),
                "arguments": .object(["category": .string("chargers")])
            ])
        ]).jsonString()
        let callResp = await server.handleHTTPRequest(OpenClawHTTPRequest(method: "POST", path: "/mcp", headers: authHeaders, body: Data(callBody.utf8)))
        let callJSON = try XCTUnwrap(OpenClawJSONValue.parse(callResp.body))
        XCTAssertEqual(callJSON["result"]?["structuredContent"]?["called"]?.stringValue, "list_gear_inventory")
        XCTAssertEqual(callJSON["result"]?["structuredContent"]?["argCount"]?.intValue, 1)

        // Chunked HTTP request parsing
        let payload = "{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"ping\"}"
        let chunkLen = String(payload.utf8.count, radix: 16)
        let rawHTTP = "POST /mcp HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\n\r\n\(chunkLen)\r\n\(payload)\r\n0\r\n\r\n"
        let parsed = try XCTUnwrap(OpenClawMCPServer.parseHTTPRequest(from: Data(rawHTTP.utf8)))
        XCTAssertEqual(String(data: parsed.body, encoding: .utf8), payload)
    }

    // MARK: - Tool Registry, Security, Gear, Pan-Check & Approvals

    func testAllToolSpecsValidAndSafe() throws {
        XCTAssertEqual(OpenClawToolRegistry.allSpecs.count, 29)
        let nameRegex = try NSRegularExpression(pattern: "^[A-Za-z][A-Za-z0-9_-]{0,63}$")
        let forbidden = ["delete", "remove", "unlink", "erase", "keychain", "secret", "password"]

        for spec in OpenClawToolRegistry.allSpecs {
            let rawRange = NSRange(location: 0, length: spec.name.utf16.count)
            XCTAssertNotNil(nameRegex.firstMatch(in: spec.name, range: rawRange), "Invalid tool name: \(spec.name)")
            let nodeRange = NSRange(location: 0, length: spec.nodeExposedName.utf16.count)
            XCTAssertNotNil(nameRegex.firstMatch(in: spec.nodeExposedName, range: nodeRange), "Invalid node tool name: \(spec.nodeExposedName)")
            XCTAssertLessThanOrEqual(spec.description.count, 1024)

            let lower = spec.name.lowercased()
            for word in forbidden {
                XCTAssertFalse(lower.contains(word), "Tool \(spec.name) must not expose \(word)")
            }
        }
    }

    @MainActor
    func testPathTraversalSymlinkEscapeAndSecretExclusion() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("openclaw-root-\(UUID().uuidString)", isDirectory: true)
        let outsideDir = fm.temporaryDirectory.appendingPathComponent("openclaw-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: tempRoot)
            try? fm.removeItem(at: outsideDir)
        }

        try Data("ok".utf8).write(to: tempRoot.appendingPathComponent("allowed.txt"))
        try Data("secret".utf8).write(to: outsideDir.appendingPathComponent("secret.txt"))
        try fm.createSymbolicLink(
            at: tempRoot.appendingPathComponent("escape-link"),
            withDestinationURL: outsideDir
        )

        let registry = OpenClawToolRegistry(localRootProvider: { tempRoot })

        let traversal = await registry.execute(toolName: "list_local_files", arguments: ["relativePath": .string("../")])
        XCTAssertTrue(traversal.isError)

        let absolute = await registry.execute(toolName: "list_local_files", arguments: ["relativePath": .string("/etc/passwd")])
        XCTAssertTrue(absolute.isError)

        let symlinkResp = await registry.execute(toolName: "list_local_files", arguments: ["relativePath": .string("escape-link")])
        XCTAssertTrue(symlinkResp.isError)

        let rootList = await registry.execute(toolName: "list_local_files", arguments: [:])
        XCTAssertFalse(rootList.isError)
        let names = rootList.structuredContent?["entries"]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? []
        XCTAssertTrue(names.contains("allowed.txt"))
        XCTAssertFalse(names.contains("escape-link"))

        let serverSummary = await registry.execute(toolName: "get_servers_sync_and_transfers", arguments: [:])
        let rendered = serverSummary.jsonValue.jsonString().lowercased()
        XCTAssertFalse(rendered.contains("pairingkeybase64"))
        XCTAssertFalse(rendered.contains("password"))
    }

    @MainActor
    func testGearSearchAnalyzeAndPanCheckTools() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("openclaw-gear-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let gearStore = GearPlannerStore(storageURL: tempDir.appendingPathComponent("gear.json"))
        let list = gearStore.createList(title: "Track Test", fromTemplate: GearKitTemplate.builtInTemplates[0])
        let registry = OpenClawToolRegistry(
            localRootProvider: { tempDir },
            gearStoreProvider: { gearStore }
        )

        let chargersRes = await registry.execute(
            toolName: "search_gear_database",
            arguments: ["category": .string("chargers"), "limit": .int(10)]
        )
        XCTAssertFalse(chargersRes.isError)
        XCTAssertGreaterThan(chargersRes.structuredContent?["returned"]?.intValue ?? 0, 0)

        let analyzeRes = await registry.execute(
            toolName: "analyze_packing_list",
            arguments: [
                "listId": .string(list.id.uuidString),
                "expectedShots": .int(1500),
                "shootHours": .double(6)
            ]
        )
        XCTAssertFalse(analyzeRes.isError)
        XCTAssertNotNil(analyzeRes.structuredContent?["energyPlan"])

        // Create a synthetic sharp-center / blurred-background JPEG for run_pan_check
        let size = CGSize(width: 240, height: 160)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(white: 0.45, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            // Soft horizontal background streaks
            UIColor(white: 0.55, alpha: 0.4).setFill()
            for y in stride(from: 10, to: 150, by: 20) {
                ctx.fill(CGRect(x: 0, y: y, width: 240, height: 4))
            }
            // High-contrast checkerboard center subject
            for row in 0..<6 {
                for col in 0..<6 {
                    let isLight = (row + col).isMultiple(of: 2)
                    (isLight ? UIColor.white : UIColor.black).setFill()
                    ctx.fill(CGRect(x: 90 + col * 10, y: 50 + row * 10, width: 10, height: 10))
                }
            }
        }
        let jpgData = try XCTUnwrap(img.jpegData(compressionQuality: 0.92))
        try jpgData.write(to: tempDir.appendingPathComponent("pan.jpg"))

        let panRes = await registry.execute(
            toolName: "run_pan_check",
            arguments: ["relativePath": .string("pan.jpg"), "x": .double(0.5), "y": .double(0.5), "regionSize": .string("medium")]
        )
        XCTAssertFalse(panRes.isError)
        XCTAssertNotNil(panRes.structuredContent?["verdict"]?.stringValue)
    }

    @MainActor
    func testReadOnlyKillSwitchApprovalGatingAndAuditLog() async {
        let storageURL = FileManager.default.temporaryDirectory.appendingPathComponent("openclaw-mgr-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let gearStore = GearPlannerStore(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent("openclaw-mgr-gear-\(UUID().uuidString).json"))
        let registry = OpenClawToolRegistry(gearStoreProvider: { gearStore })
        let mgr = OpenClawManager(
            storageURL: storageURL,
            identity: OpenClawDeviceIdentity.generate(),
            toolRegistry: registry,
            sharedTokenProvider: { "tok" },
            cachedOperatorTokenProvider: { nil },
            cachedNodeTokenProvider: { nil },
            localMCPTokenProvider: { "mcp-tok" },
            onDeviceTokenStore: { _, _ in },
            autoStart: false
        )

        // Read-only kill switch blocks metadata writes
        mgr.permissions.readOnlyMode = true
        let blocked = await mgr.invokeToolFromExternal(
            source: .gatewayNode,
            toolName: "create_packing_list",
            arguments: ["title": .string("Blocked List")]
        )
        XCTAssertTrue(blocked.isError)
        XCTAssertEqual(mgr.auditLog.first?.outcome, .deniedByPolicy)

        // Approval gating: approve path
        mgr.permissions.readOnlyMode = false
        mgr.permissions.requireApprovalForMetadataWrites = true
        let approveTask = Task {
            await mgr.invokeToolFromExternal(
                source: .localMCP,
                toolName: "create_packing_list",
                arguments: ["title": .string("Approved List")]
            )
        }
        for _ in 0..<20 where mgr.pendingApprovals.isEmpty {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        let reqID = mgr.pendingApprovals.first?.id
        XCTAssertNotNil(reqID)
        if let reqID {
            mgr.resolveApproval(id: reqID, approved: true)
        }
        let approvedRes = await approveTask.value
        XCTAssertFalse(approvedRes.isError)
        XCTAssertEqual(mgr.auditLog.first?.outcome, .succeeded)

        // Approval gating: deny path
        let denyTask = Task {
            await mgr.invokeToolFromExternal(
                source: .gatewayNode,
                toolName: "create_packing_list",
                arguments: ["title": .string("Denied List")]
            )
        }
        for _ in 0..<20 where mgr.pendingApprovals.isEmpty {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        if let denyID = mgr.pendingApprovals.first?.id {
            mgr.resolveApproval(id: denyID, approved: false)
        }
        let deniedRes = await denyTask.value
        XCTAssertTrue(deniedRes.isError)
        XCTAssertEqual(mgr.auditLog.first?.outcome, .deniedByUser)
    }

    // MARK: - Media Helper GPS Stripping & Resizing

    func testMediaHelperResizesAndStripsGPS() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("gps-test-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let img = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1600)).image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 1600))
        }
        let cg = try XCTUnwrap(img.cgImage)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(tempURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let gpsProps: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 22.3193,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 114.1694,
                kCGImagePropertyGPSLongitudeRef: "E"
            ]
        ]
        CGImageDestinationAddImage(dest, cg, gpsProps as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let stripped = try XCTUnwrap(OpenClawMediaHelper.prepareJPEGAttachment(from: tempURL, maxLongEdge: 1200, quality: 0.80, stripGPS: true))
        XCTAssertLessThanOrEqual(max(stripped.width, stripped.height), 1200)
        XCTAssertFalse(OpenClawMediaHelper.containsGPSMetadata(in: stripped.data))

        let kept = try XCTUnwrap(OpenClawMediaHelper.prepareJPEGAttachment(from: tempURL, maxLongEdge: 1200, quality: 0.80, stripGPS: false))
        XCTAssertTrue(OpenClawMediaHelper.containsGPSMetadata(in: kept.data))
    }

    // MARK: - Workflow Step Codable & Background Power Policy

    func testWorkflowOpenClawConfigCodableRoundTrip() throws {
        XCTAssertEqual(WorkflowStepKind.openClaw.title, "OpenClaw Agent")
        let cfg = WorkflowOpenClawConfig(
            promptTemplate: "Check {count} frames from {event}",
            sessionKeyOverride: "motorsport",
            executionMode: .perItem,
            attachThumbnails: true,
            maxAttachedThumbnails: 3,
            waitForReply: true,
            timeoutSeconds: 60,
            failWorkflowIfOffline: true
        )
        let step = WorkflowStepConfig.openClaw(cfg)
        let data = try JSONEncoder().encode(step)
        let decoded = try JSONDecoder().decode(WorkflowStepConfig.self, from: data)
        XCTAssertEqual(decoded, step)
        XCTAssertEqual(decoded.kind, .openClaw)
    }

    @MainActor
    func testBackgroundPowerPolicyTransitions() async {
        func makeManager(policy: OpenClawBackgroundPolicy) -> OpenClawManager {
            let mgr = OpenClawManager(
                storageURL: FileManager.default.temporaryDirectory.appendingPathComponent("oc-bg-\(UUID().uuidString).json"),
                identity: OpenClawDeviceIdentity.generate(),
                operatorTransportFactory: { MockOpenClawTransport() },
                nodeTransportFactory: { MockOpenClawTransport() },
                sharedTokenProvider: { "tok" },
                cachedOperatorTokenProvider: { nil },
                cachedNodeTokenProvider: { nil },
                localMCPTokenProvider: { "mcp-tok" },
                onDeviceTokenStore: { _, _ in },
                autoStart: false
            )
            mgr.config.host = "192.168.1.50"
            mgr.config.backgroundPolicy = policy
            return mgr
        }

        // autoDisconnect stops on background
        let autoMgr = makeManager(policy: .autoDisconnect)
        autoMgr.connect()
        try? await Task.sleep(nanoseconds: 50_000_000)
        autoMgr.applyBackgroundTransition(isBackground: true, hasActiveJobs: true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(autoMgr.operatorState, .disconnected)

        // keepAliveDuringActiveJobs stays connecting while jobs active, then disconnects when idle
        let jobsMgr = makeManager(policy: .keepAliveDuringActiveJobs)
        jobsMgr.connect()
        try? await Task.sleep(nanoseconds: 50_000_000)
        jobsMgr.applyBackgroundTransition(isBackground: true, hasActiveJobs: true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNotEqual(jobsMgr.operatorState, .disconnected)
        jobsMgr.recheckBackgroundPolicy(hasActiveJobs: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(jobsMgr.operatorState, .disconnected)

        // keepAliveWhilePermitted stays active in background
        let keepMgr = makeManager(policy: .keepAliveWhilePermitted)
        keepMgr.connect()
        try? await Task.sleep(nanoseconds: 50_000_000)
        keepMgr.applyBackgroundTransition(isBackground: true, hasActiveJobs: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNotEqual(keepMgr.operatorState, .disconnected)
        keepMgr.disconnect()
    }
}
