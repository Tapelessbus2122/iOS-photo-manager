import Foundation

// MARK: - Transport Abstraction (Testable)

protocol OpenClawWebSocketTransport: AnyObject, Sendable {
    func connect(url: URL) async throws
    func sendText(_ text: String) async throws
    func receiveText() async throws -> String
    func close(code: URLSessionWebSocketTask.CloseCode, reason: String?)
}

final class URLSessionWebSocketTransport: NSObject, OpenClawWebSocketTransport, @unchecked Sendable {
    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?

    func connect(url: URL) async throws {
        let wsTask = Self.sharedSession.webSocketTask(with: url)
        wsTask.maximumMessageSize = 32 * 1024 * 1024
        lock.lock()
        let previous = self.task
        self.task = wsTask
        lock.unlock()
        previous?.cancel(with: .normalClosure, reason: nil)
        wsTask.resume()
    }

    func sendText(_ text: String) async throws {
        guard let wsTask = currentTask() else {
            throw OpenClawGatewayError.notConnected
        }
        try await wsTask.send(.string(text))
    }

    func receiveText() async throws -> String {
        guard let wsTask = currentTask() else {
            throw OpenClawGatewayError.notConnected
        }
        let message: URLSessionWebSocketTask.Message
        do {
            message = try await wsTask.receive()
        } catch {
            let code = wsTask.closeCode
            let reasonText = wsTask.closeReason.flatMap { String(data: $0, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if code != .invalid || !reasonText.isEmpty {
                let suffix = reasonText.isEmpty ? "" : ": \(reasonText)"
                throw OpenClawGatewayError.protocolError("WebSocket closed (\(code.rawValue))\(suffix)")
            }
            throw error
        }
        switch message {
        case .string(let text):
            return text
        case .data(let data):
            guard let text = String(data: data, encoding: .utf8) else {
                throw OpenClawGatewayError.protocolError("Received non-UTF8 binary frame.")
            }
            return text
        @unknown default:
            throw OpenClawGatewayError.protocolError("Unsupported WebSocket frame.")
        }
    }

    func close(code: URLSessionWebSocketTask.CloseCode, reason: String?) {
        lock.lock()
        let wsTask = self.task
        self.task = nil
        lock.unlock()
        wsTask?.cancel(with: code, reason: reason.flatMap { $0.data(using: .utf8) })
    }

    private func currentTask() -> URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        return task
    }
}

// MARK: - Errors & Events

enum OpenClawGatewayError: LocalizedError, Sendable {
    case invalidURL
    case notConnected
    case challengeTimeout
    case pairingRequired(deviceID: String, message: String)
    case rpcError(code: String, message: String)
    case timeout(method: String)
    case protocolError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Enter a valid OpenClaw Gateway host and port."
        case .notConnected:
            return "Not connected to the OpenClaw Gateway."
        case .challengeTimeout:
            return "Timed out waiting for OpenClaw connect.challenge nonce."
        case .pairingRequired(_, let message):
            return message.isEmpty ? "Device pairing approval required on your OpenClaw Gateway." : message
        case .rpcError(let code, let message):
            return "[\(code)] \(message)"
        case .timeout(let method):
            return "Request \(method) timed out."
        case .protocolError(let message):
            return message
        }
    }
}

struct OpenClawNodeInvokeRequest: Sendable {
    let id: String
    let nodeID: String
    let command: String
    let paramsJSON: String?
    let timeoutMs: Int?
    let idempotencyKey: String?
}

struct OpenClawChatStreamEvent: Sendable {
    let runID: String
    let sessionKey: String
    let state: String
    let deltaText: String?
    let replace: Bool
    let messageText: String?
    let errorMessage: String?
}

struct OpenClawHelloInfo: Sendable {
    let protocolVersion: Int
    let serverVersion: String?
    let connID: String?
    let grantedScopes: [String]
    let issuedDeviceToken: String?
    let policy: OpenClawGatewayPolicy
}

// MARK: - Gateway WebSocket Client

actor OpenClawGatewayClient {
    let role: OpenClawRole
    private let identity: OpenClawDeviceIdentity
    private let platform: String
    private let deviceFamily: String
    private let appVersion: String
    private let transportFactory: @Sendable () -> OpenClawWebSocketTransport

    var onStateChange: (@Sendable (OpenClawConnectionState) -> Void)?
    var onHello: (@Sendable (OpenClawHelloInfo) -> Void)?
    var onDeviceTokenIssued: (@Sendable (String) -> Void)?
    var onChatEvent: (@Sendable (OpenClawChatStreamEvent) -> Void)?
    var onNodeInvokeRequest: (@Sendable (OpenClawNodeInvokeRequest) -> Void)?

    private struct ChallengePayload: Sendable {
        let nonce: String
        let ts: Int64?
    }

    private var transport: OpenClawWebSocketTransport?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var challengeTimeoutTask: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<OpenClawJSONValue, Error>] = [:]
    private var pendingTimeouts: [String: Task<Void, Never>] = [:]
    private var challengeContinuation: CheckedContinuation<ChallengePayload, Error>?
    private var lastInboundAt = Date()
    private var shouldReconnect = false
    private var reconnectAttempt = 0
    private var connectionGeneration: UInt64 = 0
    private var activeURL: URL?
    private var activeDisplayName: String = "PhotoForge"
    private var sharedTokenProvider: @Sendable () -> String = { "" }
    private var cachedDeviceTokenProvider: @Sendable () -> String? = { nil }

    private(set) var policy = OpenClawGatewayPolicy()
    private(set) var isConnected = false
    private(set) var currentState: OpenClawConnectionState = .disconnected

    init(
        role: OpenClawRole,
        identity: OpenClawDeviceIdentity,
        platform: String = "ios",
        deviceFamily: String,
        appVersion: String = "2.0.0",
        transportFactory: @escaping @Sendable () -> OpenClawWebSocketTransport = { URLSessionWebSocketTransport() }
    ) {
        self.role = role
        self.identity = identity
        self.platform = platform
        self.deviceFamily = deviceFamily
        self.appVersion = appVersion
        self.transportFactory = transportFactory
    }

    func setCallbacks(
        onStateChange: (@Sendable (OpenClawConnectionState) -> Void)? = nil,
        onHello: (@Sendable (OpenClawHelloInfo) -> Void)? = nil,
        onDeviceTokenIssued: (@Sendable (String) -> Void)? = nil,
        onChatEvent: (@Sendable (OpenClawChatStreamEvent) -> Void)? = nil,
        onNodeInvokeRequest: (@Sendable (OpenClawNodeInvokeRequest) -> Void)? = nil
    ) {
        self.onStateChange = onStateChange
        self.onHello = onHello
        self.onDeviceTokenIssued = onDeviceTokenIssued
        self.onChatEvent = onChatEvent
        self.onNodeInvokeRequest = onNodeInvokeRequest
    }

    func start(
        url: URL,
        displayName: String,
        sharedTokenProvider: @escaping @Sendable () -> String,
        cachedDeviceTokenProvider: @escaping @Sendable () -> String?,
        autoReconnect: Bool = true
    ) async {
        self.activeURL = url
        self.activeDisplayName = displayName
        self.sharedTokenProvider = sharedTokenProvider
        self.cachedDeviceTokenProvider = cachedDeviceTokenProvider
        self.shouldReconnect = autoReconnect
        self.reconnectAttempt = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        await connectOnce()
    }

    func stop() {
        shouldReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownSocket()
        updateState(.disconnected)
    }

    private func connectOnce() async {
        guard let url = activeURL else {
            updateState(.error("Invalid Gateway URL"))
            return
        }
        teardownSocket()
        connectionGeneration &+= 1
        let gen = connectionGeneration
        updateState(.connecting)

        let ws = transportFactory()
        self.transport = ws

        do {
            try await ws.connect(url: url)
        } catch {
            guard gen == connectionGeneration else { return }
            updateState(.error(error.localizedDescription))
            scheduleReconnectIfNeeded(gen: gen)
            return
        }

        lastInboundAt = Date()
        receiveTask = Task { [weak self] in
            await self?.runReceiveLoop(transport: ws, generation: gen)
        }

        let challenge: ChallengePayload
        do {
            challenge = try await waitForChallengeNonce(timeoutSeconds: 15.0)
        } catch {
            guard gen == connectionGeneration else { return }
            teardownSocket()
            updateState(.error(error.localizedDescription))
            scheduleReconnectIfNeeded(gen: connectionGeneration)
            return
        }

        let sharedToken = sharedTokenProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        let cachedDeviceToken = cachedDeviceTokenProvider()?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Always sign with the exact same effective token sent in auth.token
        let effectiveToken = !sharedToken.isEmpty ? sharedToken : (cachedDeviceToken ?? "")
        let signedAtMs = challenge.ts ?? Int64(Date().timeIntervalSince1970 * 1000)

        do {
            let deviceObj = try identity.makeConnectDeviceObject(
                clientID: OpenClawProtocolConstants.clientID,
                clientMode: role.clientMode,
                role: role.rawValue,
                scopes: role.requestedScopes,
                token: effectiveToken,
                nonce: challenge.nonce,
                platform: platform,
                deviceFamily: deviceFamily,
                signedAtMs: signedAtMs
            )

            var authObj: [String: OpenClawJSONValue] = [:]
            if !effectiveToken.isEmpty {
                authObj["token"] = .string(effectiveToken)
            }

            var clientObj: [String: OpenClawJSONValue] = [
                "id": .string(OpenClawProtocolConstants.clientID),
                "displayName": .string(activeDisplayName),
                "version": .string(appVersion),
                "platform": .string(platform),
                "deviceFamily": .string(deviceFamily),
                "mode": .string(role.clientMode)
            ]
            let tz = TimeZone.current.identifier
            if !tz.isEmpty && tz.count <= 64 {
                clientObj["timeZone"] = .string(tz)
            }

            var params: [String: OpenClawJSONValue] = [
                "minProtocol": .int(Int64(OpenClawProtocolConstants.minProtocol)),
                "maxProtocol": .int(Int64(OpenClawProtocolConstants.maxProtocol)),
                "client": .object(clientObj),
                "caps": .array(role.caps.map(OpenClawJSONValue.string)),
                "commands": .array(role.commands.map(OpenClawJSONValue.string)),
                "role": .string(role.rawValue),
                "scopes": .array(role.requestedScopes.map(OpenClawJSONValue.string)),
                "device": .object(deviceObj),
                "locale": .string(Locale.current.identifier)
            ]
            if !authObj.isEmpty {
                params["auth"] = .object(authObj)
            }

            let payload = try await sendRequest(method: "connect", params: .object(params), timeoutSeconds: 20.0)
            guard gen == connectionGeneration else { return }

            let hello = parseHelloOk(payload)
            self.policy = hello.policy
            self.isConnected = true
            self.reconnectAttempt = 0
            if let issuedToken = hello.issuedDeviceToken, !issuedToken.isEmpty {
                onDeviceTokenIssued?(issuedToken)
            }
            startWatchdog(generation: gen)
            updateState(.connected(serverVersion: hello.serverVersion, protocolVersion: hello.protocolVersion))
            onHello?(hello)
        } catch let error as OpenClawGatewayError {
            guard gen == connectionGeneration else { return }
            let message = error.localizedDescription
            if case .pairingRequired = error {
                shouldReconnect = false
                teardownSocket()
                updateState(.pairingRequired(deviceID: identity.deviceID, message: message))
                return
            }
            if isPairingErrorMessage(message) {
                shouldReconnect = false
                teardownSocket()
                updateState(.pairingRequired(deviceID: identity.deviceID, message: message))
                return
            }
            if isNonRetryableAuthOrProtocolError(message) {
                shouldReconnect = false
                teardownSocket()
                updateState(.error(message))
                return
            }
            teardownSocket()
            updateState(.error(message))
            scheduleReconnectIfNeeded(gen: connectionGeneration)
        } catch {
            guard gen == connectionGeneration else { return }
            let message = error.localizedDescription
            if isPairingErrorMessage(message) {
                shouldReconnect = false
                teardownSocket()
                updateState(.pairingRequired(deviceID: identity.deviceID, message: message))
                return
            }
            if isNonRetryableAuthOrProtocolError(message) {
                shouldReconnect = false
                teardownSocket()
                updateState(.error(message))
                return
            }
            teardownSocket()
            updateState(.error(message))
            scheduleReconnectIfNeeded(gen: connectionGeneration)
        }
    }

    private func waitForChallengeNonce(timeoutSeconds: Double) async throws -> ChallengePayload {
        challengeTimeoutTask?.cancel()
        return try await withCheckedThrowingContinuation { continuation in
            self.challengeContinuation = continuation
            self.challengeTimeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.expireChallengeWaiter()
            }
        }
    }

    private func expireChallengeWaiter() {
        challengeTimeoutTask = nil
        guard let cont = challengeContinuation else { return }
        challengeContinuation = nil
        cont.resume(throwing: OpenClawGatewayError.challengeTimeout)
    }

    private func runReceiveLoop(transport: OpenClawWebSocketTransport, generation: UInt64) async {
        while !Task.isCancelled && generation == connectionGeneration {
            do {
                let text = try await transport.receiveText()
                guard !Task.isCancelled && generation == connectionGeneration else { return }
                lastInboundAt = Date()
                handleFrameText(text)
            } catch {
                guard !Task.isCancelled && generation == connectionGeneration else { return }
                let msg = error.localizedDescription
                let wasConnected = isConnected
                teardownSocket()
                if isPairingErrorMessage(msg) {
                    shouldReconnect = false
                    updateState(.pairingRequired(deviceID: identity.deviceID, message: msg))
                } else if isNonRetryableAuthOrProtocolError(msg) {
                    shouldReconnect = false
                    updateState(.error(msg))
                } else if shouldReconnect {
                    updateState(.error(wasConnected ? "Connection lost: \(msg)" : msg))
                    scheduleReconnectIfNeeded(gen: connectionGeneration)
                } else {
                    updateState(.disconnected)
                }
                return
            }
        }
    }

    private func handleFrameText(_ text: String) {
        guard let frame = OpenClawJSONValue.parse(text),
              let type = frame["type"]?.stringValue else {
            return
        }

        switch type {
        case "res":
            guard let id = frame["id"]?.stringValue,
                  let cont = pending.removeValue(forKey: id) else {
                return
            }
            pendingTimeouts.removeValue(forKey: id)?.cancel()
            let ok = frame["ok"]?.boolValue ?? false
            if ok {
                cont.resume(returning: frame["payload"] ?? .null)
            } else {
                let errCode = frame["error"]?["code"]?.stringValue ?? "ERROR"
                let errMsg = frame["error"]?["message"]?.stringValue ?? "Gateway rejected request."
                if isPairingErrorMessage("\(errCode) \(errMsg)") {
                    cont.resume(throwing: OpenClawGatewayError.pairingRequired(deviceID: identity.deviceID, message: errMsg))
                } else {
                    cont.resume(throwing: OpenClawGatewayError.rpcError(code: errCode, message: errMsg))
                }
            }

        case "event":
            guard let eventName = frame["event"]?.stringValue else { return }
            let payload = frame["payload"]
            switch eventName {
            case "connect.challenge":
                if let nonce = payload?["nonce"]?.stringValue, !nonce.isEmpty,
                   let cont = challengeContinuation {
                    challengeContinuation = nil
                    challengeTimeoutTask?.cancel()
                    challengeTimeoutTask = nil
                    let rawTS = payload?["ts"]?.int64Value
                    let validTS = rawTS.flatMap { $0 >= 0 ? $0 : nil }
                    cont.resume(returning: ChallengePayload(nonce: nonce, ts: validTS))
                }

            case "tick":
                lastInboundAt = Date()

            case "shutdown":
                let reason = payload?["reason"]?.stringValue ?? "Gateway shutting down"
                updateState(.error(reason))

            case "chat":
                if let chatEvent = parseChatEvent(payload) {
                    onChatEvent?(chatEvent)
                }

            case "node.invoke.request":
                if let req = parseNodeInvokeRequest(payload) {
                    onNodeInvokeRequest?(req)
                }

            default:
                break
            }

        default:
            break
        }
    }

    private func startWatchdog(generation: UInt64) {
        watchdogTask?.cancel()
        let tickSeconds = max(10.0, Double(policy.tickIntervalMs) / 1000.0)
        let maxSilence = tickSeconds * 3.0
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let remaining = await self.remainingWatchdogDelay(generation: generation, maxSilence: maxSilence)
                guard let remaining else { return }
                if remaining <= 0 {
                    await self.handleWatchdogTimeout(generation: generation)
                    return
                }
                try? await Task.sleep(nanoseconds: UInt64(max(1.0, remaining) * 1_000_000_000))
            }
        }
    }

    private func remainingWatchdogDelay(generation: UInt64, maxSilence: Double) -> Double? {
        guard generation == connectionGeneration, isConnected else { return nil }
        return maxSilence - Date().timeIntervalSince(lastInboundAt)
    }

    private func handleWatchdogTimeout(generation: UInt64) async {
        guard generation == connectionGeneration else { return }
        teardownSocket()
        updateState(.error("Connection timed out (no heartbeat from Gateway)."))
        scheduleReconnectIfNeeded(gen: connectionGeneration)
    }

    private func scheduleReconnectIfNeeded(gen: UInt64) {
        guard shouldReconnect, gen == connectionGeneration else { return }
        reconnectTask?.cancel()
        guard reconnectAttempt < 12 else {
            shouldReconnect = false
            updateState(.error("Stopped reconnecting after repeated failures. Tap Reconnect to try again."))
            return
        }
        let baseDelay = min(120.0, pow(2.0, Double(min(reconnectAttempt, 7))))
        let jitter = Double.random(in: 0.0...min(5.0, baseDelay * 0.25))
        let delay = baseDelay + jitter
        reconnectAttempt += 1
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            let allowed = await self.shouldStillReconnect(expectedGen: gen)
            if allowed {
                await self.connectOnce()
            }
        }
    }

    private func shouldStillReconnect(expectedGen: UInt64) -> Bool {
        shouldReconnect && expectedGen == connectionGeneration
    }

    private func teardownSocket() {
        connectionGeneration &+= 1
        isConnected = false
        receiveTask?.cancel()
        receiveTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        challengeTimeoutTask?.cancel()
        challengeTimeoutTask = nil
        transport?.close(code: .normalClosure, reason: "closing")
        transport = nil
        if let cont = challengeContinuation {
            challengeContinuation = nil
            cont.resume(throwing: OpenClawGatewayError.notConnected)
        }
        let timeouts = pendingTimeouts
        pendingTimeouts.removeAll()
        for (_, timeoutTask) in timeouts {
            timeoutTask.cancel()
        }
        let waiters = pending
        pending.removeAll()
        for (_, cont) in waiters {
            cont.resume(throwing: OpenClawGatewayError.notConnected)
        }
    }

    private func updateState(_ newState: OpenClawConnectionState) {
        currentState = newState
        onStateChange?(newState)
    }

    private func isPairingErrorMessage(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("pairing required")
            || lower.contains("not_paired")
            || lower.contains("device_not_paired")
            || lower.contains("not approved yet")
    }

    private func isNonRetryableAuthOrProtocolError(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("unauthorized")
            || lower.contains("token mismatch")
            || lower.contains("token missing")
            || lower.contains("auth_token_")
            || lower.contains("auth_scope_")
            || lower.contains("device identity required")
            || lower.contains("invalid connect")
            || lower.contains("protocol mismatch")
            || lower.contains("origin not allowed")
            || lower.contains("forbidden")
    }

    // MARK: - Raw RPC

    @discardableResult
    func sendRequest(
        method: String,
        params: OpenClawJSONValue? = nil,
        timeoutSeconds: Double = 30.0
    ) async throws -> OpenClawJSONValue {
        guard let ws = transport else {
            throw OpenClawGatewayError.notConnected
        }
        let id = UUID().uuidString
        var frame: [String: OpenClawJSONValue] = [
            "type": .string("req"),
            "id": .string(id),
            "method": .string(method)
        ]
        if let params {
            frame["params"] = params
        }
        let encoded = OpenClawJSONValue.object(frame).jsonString(pretty: false)

        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task { [weak self] in
                do {
                    try await ws.sendText(encoded)
                } catch {
                    await self?.failPending(id: id, error: error)
                }
            }
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.failPending(id: id, error: OpenClawGatewayError.timeout(method: method))
            }
            pendingTimeouts[id] = timeoutTask
        }
    }

    private func failPending(id: String, error: Error) {
        pendingTimeouts.removeValue(forKey: id)?.cancel()
        guard let cont = pending.removeValue(forKey: id) else { return }
        cont.resume(throwing: error)
    }

    // MARK: - Typed Operator & Node RPCs

    func sessionsList() async throws -> [OpenClawSessionSummary] {
        let payload = try await sendRequest(method: "sessions.list", params: .object([:]))
        let rawList = payload["sessions"]?.arrayValue ?? payload.arrayValue ?? []
        return rawList.compactMap { entry in
            guard let key = entry["key"]?.stringValue ?? entry["sessionKey"]?.stringValue, !key.isEmpty else {
                return nil
            }
            let label = entry["displayName"]?.stringValue
                ?? entry["label"]?.stringValue
                ?? entry["title"]?.stringValue
                ?? key
            let agentID = entry["agentId"]?.stringValue
            let updatedAt = entry["updatedAt"]?.int64Value ?? entry["updatedAtMs"]?.int64Value
            return OpenClawSessionSummary(key: key, label: label, agentID: agentID, updatedAtMs: updatedAt)
        }
    }

    func chatHistory(sessionKey: String, limit: Int = 50) async throws -> [OpenClawChatMessage] {
        let params: OpenClawJSONValue = .object([
            "sessionKey": .string(sessionKey),
            "limit": .int(Int64(max(1, min(200, limit))))
        ])
        let payload = try await sendRequest(method: "chat.history", params: params)
        let rawMessages = payload["messages"]?.arrayValue ?? []
        return rawMessages.compactMap { msg in
            let roleStr = msg["role"]?.stringValue?.lowercased() ?? "assistant"
            let role: OpenClawChatMessage.Role = roleStr == "user" ? .user : (roleStr == "system" ? .system : .assistant)
            let rawText = Self.extractMessageText(from: msg)
            let text: String
            switch role {
            case .assistant:
                text = OpenClawMessageFormatter.stripThinking(rawText)
            case .user:
                text = Self.stripInjectedContextBlock(from: rawText)
            case .system:
                text = rawText
            }
            guard !text.isEmpty else { return nil }
            let id = msg["id"]?.stringValue ?? UUID().uuidString
            let tsMs = msg["timestamp"]?.int64Value ?? msg["ts"]?.int64Value
            let timestamp = tsMs.map { Date(timeIntervalSince1970: Double($0) / 1000.0) } ?? Date()
            return OpenClawChatMessage(id: id, role: role, text: text, timestamp: timestamp)
        }
    }

    static func stripInjectedContextBlock(from text: String) -> String {
        let startMarker = "[PhotoForge Context]"
        let endMarker = "[/PhotoForge Context]"
        var result = text
        while let start = result.range(of: startMarker),
              let end = result.range(of: endMarker, range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    func chatSend(
        sessionKey: String,
        message: String,
        attachments: [OpenClawAttachmentDraft] = [],
        contexts: [OpenClawContextDraft] = [],
        idempotencyKey: String = UUID().uuidString
    ) async throws -> String? {
        let wireMessage: String
        if contexts.isEmpty {
            wireMessage = message
        } else {
            let contextLines = contexts.prefix(6).map { ctx -> String in
                var block = "\(ctx.title): \(String(ctx.summary.prefix(1200)))"
                if !ctx.detail.isEmpty {
                    let details = ctx.detail.prefix(16)
                        .sorted(by: { $0.key < $1.key })
                        .map { "\($0.key)=\(String($0.value.prefix(400)))" }
                        .joined(separator: "; ")
                    block += " [\(details)]"
                }
                return block
            }.joined(separator: "\n")
            wireMessage = "[PhotoForge Context]\n\(contextLines)\n[/PhotoForge Context]\n\n\(message)"
        }

        var params: [String: OpenClawJSONValue] = [
            "sessionKey": .string(sessionKey),
            "message": .string(wireMessage),
            "idempotencyKey": .string(idempotencyKey)
        ]

        if !attachments.isEmpty {
            let encodedAttachments: [OpenClawJSONValue] = attachments.map { att in
                .object([
                    "type": .string("image"),
                    "mimeType": .string(att.mimeType),
                    "fileName": .string(att.fileName),
                    "content": .string(att.jpegData.base64EncodedString()),
                    "sizeBytes": .int(Int64(att.jpegData.count)),
                    "width": .int(Int64(att.width)),
                    "height": .int(Int64(att.height))
                ])
            }
            params["attachments"] = .array(encodedAttachments)
        }

        if let firstContext = contexts.first {
            let appContexts: [OpenClawJSONValue] = contexts.prefix(6).map { ctx in
                .object([
                    "title": .string(String(ctx.title.prefix(120))),
                    "description": .string(String(ctx.summary.prefix(1200)))
                ])
            }
            params["appContext"] = .array(appContexts)

            var workObj: [String: OpenClawJSONValue] = [
                "page": .string(String(firstContext.page.prefix(80))),
                "title": .string(String(firstContext.title.prefix(120)))
            ]
            if !firstContext.detail.isEmpty {
                var detailObj: [String: OpenClawJSONValue] = [:]
                for (k, v) in firstContext.detail.prefix(16) {
                    detailObj[String(k.prefix(64))] = .string(String(v.prefix(400)))
                }
                workObj["detail"] = .object(detailObj)
            }
            params["workContext"] = .object(workObj)
        }

        let payload = try await sendRequest(method: "chat.send", params: .object(params), timeoutSeconds: 45.0)
        return payload["runId"]?.stringValue
    }

    func chatAbort(sessionKey: String, runID: String? = nil) async throws {
        var params: [String: OpenClawJSONValue] = [
            "sessionKey": .string(sessionKey),
            "userInitiated": .bool(true)
        ]
        if let runID, !runID.isEmpty {
            params["runId"] = .string(runID)
        }
        _ = try await sendRequest(method: "chat.abort", params: .object(params), timeoutSeconds: 10.0)
    }

    func modelsList() async throws -> [String] {
        let payload = try await sendRequest(method: "models.list", params: .object([:]))
        let models = payload["models"]?.arrayValue ?? []
        return models.compactMap { $0["id"]?.stringValue ?? $0["name"]?.stringValue }
    }

    func status() async throws -> OpenClawJSONValue {
        try await sendRequest(method: "status", params: .object([:]))
    }

    func nodePluginToolsUpdate(tools: [OpenClawJSONValue]) async throws {
        _ = try await sendRequest(
            method: "node.pluginTools.update",
            params: .object(["tools": .array(tools)]),
            timeoutSeconds: 15.0
        )
    }

    func nodeSkillsUpdate(skills: [OpenClawJSONValue]) async throws {
        _ = try await sendRequest(
            method: "node.skills.update",
            params: .object(["skills": .array(skills)]),
            timeoutSeconds: 15.0
        )
    }

    func nodeInvokeResult(
        id: String,
        nodeID: String,
        ok: Bool,
        payload: OpenClawJSONValue? = nil,
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) async throws {
        var params: [String: OpenClawJSONValue] = [
            "id": .string(id),
            "nodeId": .string(nodeID),
            "ok": .bool(ok)
        ]
        if let payload {
            params["payload"] = payload
        }
        if !ok {
            var errObj: [String: OpenClawJSONValue] = [:]
            if let errorCode, !errorCode.isEmpty { errObj["code"] = .string(errorCode) }
            if let errorMessage, !errorMessage.isEmpty { errObj["message"] = .string(errorMessage) }
            params["error"] = .object(errObj)
        }
        _ = try await sendRequest(method: "node.invoke.result", params: .object(params), timeoutSeconds: 20.0)
    }

    // MARK: - Parsers

    private func parseHelloOk(_ payload: OpenClawJSONValue) -> OpenClawHelloInfo {
        let protocolVersion = payload["protocol"]?.intValue ?? OpenClawProtocolConstants.maxProtocol
        let serverVersion = payload["server"]?["version"]?.stringValue
        let connID = payload["server"]?["connId"]?.stringValue
        let grantedScopes = payload["auth"]?["scopes"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let issuedDeviceToken = payload["auth"]?["deviceToken"]?.stringValue

        var parsedPolicy = OpenClawGatewayPolicy()
        if let pol = payload["policy"] {
            if let v = pol["maxPayload"]?.intValue, v > 0 { parsedPolicy.maxPayloadBytes = v }
            if let v = pol["maxBufferedBytes"]?.intValue, v > 0 { parsedPolicy.maxBufferedBytes = v }
            if let v = pol["tickIntervalMs"]?.intValue, v > 0 { parsedPolicy.tickIntervalMs = v }
            if let att = pol["attachments"] {
                if let v = att["maxBytes"]?.intValue, v > 0 { parsedPolicy.maxAttachmentBytes = v }
                if let v = att["maxImageBytes"]?.intValue, v > 0 { parsedPolicy.maxImageBytes = v }
            }
        }

        return OpenClawHelloInfo(
            protocolVersion: protocolVersion,
            serverVersion: serverVersion,
            connID: connID,
            grantedScopes: grantedScopes,
            issuedDeviceToken: issuedDeviceToken,
            policy: parsedPolicy
        )
    }

    private func parseChatEvent(_ payload: OpenClawJSONValue?) -> OpenClawChatStreamEvent? {
        guard let payload,
              let runID = payload["runId"]?.stringValue,
              let sessionKey = payload["sessionKey"]?.stringValue,
              let state = payload["state"]?.stringValue else {
            return nil
        }
        let deltaText = payload["deltaText"]?.stringValue
        let replace = payload["replace"]?.boolValue ?? false
        let messageText = payload["message"].map { Self.extractMessageText(from: $0) }
        let errorMessage = payload["errorMessage"]?.stringValue
            ?? payload["error"]?["message"]?.stringValue
        return OpenClawChatStreamEvent(
            runID: runID,
            sessionKey: sessionKey,
            state: state,
            deltaText: deltaText,
            replace: replace,
            messageText: (messageText?.isEmpty == false) ? messageText : nil,
            errorMessage: errorMessage
        )
    }

    private func parseNodeInvokeRequest(_ payload: OpenClawJSONValue?) -> OpenClawNodeInvokeRequest? {
        guard let payload,
              let id = payload["id"]?.stringValue,
              let nodeID = payload["nodeId"]?.stringValue,
              let command = payload["command"]?.stringValue else {
            return nil
        }
        return OpenClawNodeInvokeRequest(
            id: id,
            nodeID: nodeID,
            command: command,
            paramsJSON: payload["paramsJSON"]?.stringValue,
            timeoutMs: payload["timeoutMs"]?.intValue,
            idempotencyKey: payload["idempotencyKey"]?.stringValue
        )
    }

    static func extractMessageText(from message: OpenClawJSONValue) -> String {
        if let direct = message["text"]?.stringValue, !direct.isEmpty {
            return direct
        }
        if let contentStr = message["content"]?.stringValue {
            return contentStr
        }
        if let blocks = message["content"]?.arrayValue {
            let texts = blocks.compactMap { block -> String? in
                guard block["type"]?.stringValue == "text" || block["type"] == nil else { return nil }
                return block["text"]?.stringValue
            }
            return texts.joined()
        }
        return ""
    }
}
