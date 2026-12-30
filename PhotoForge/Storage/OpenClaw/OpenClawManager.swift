import Foundation
import SwiftUI

private struct OpenClawPersistedState: Codable {
    var version: Int = 2
    var config: OpenClawConnectionConfig = OpenClawConnectionConfig()
    var permissions: OpenClawPermissionConfig = OpenClawPermissionConfig()
    var auditLog: [OpenClawAuditEntry] = []
    var activeSessionKey: String? = nil
    var presets: [OpenClawConnectionPreset] = []
    var activePresetID: UUID? = nil
    var eventPings: OpenClawEventPingConfig = OpenClawEventPingConfig()

    enum CodingKeys: String, CodingKey {
        case version, config, permissions, auditLog, activeSessionKey, presets, activePresetID, eventPings
    }

    init() {}

    init(
        version: Int = 2,
        config: OpenClawConnectionConfig,
        permissions: OpenClawPermissionConfig,
        auditLog: [OpenClawAuditEntry],
        activeSessionKey: String,
        presets: [OpenClawConnectionPreset] = [],
        activePresetID: UUID? = nil,
        eventPings: OpenClawEventPingConfig = OpenClawEventPingConfig()
    ) {
        self.version = version
        self.config = config
        self.permissions = permissions
        self.auditLog = auditLog
        self.activeSessionKey = activeSessionKey
        self.presets = presets
        self.activePresetID = activePresetID
        self.eventPings = eventPings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        config = try c.decodeIfPresent(OpenClawConnectionConfig.self, forKey: .config) ?? OpenClawConnectionConfig()
        permissions = try c.decodeIfPresent(OpenClawPermissionConfig.self, forKey: .permissions) ?? OpenClawPermissionConfig()
        auditLog = try c.decodeIfPresent([OpenClawAuditEntry].self, forKey: .auditLog) ?? []
        activeSessionKey = try c.decodeIfPresent(String.self, forKey: .activeSessionKey)
        presets = try c.decodeIfPresent([OpenClawConnectionPreset].self, forKey: .presets) ?? []
        activePresetID = try c.decodeIfPresent(UUID.self, forKey: .activePresetID)
        eventPings = try c.decodeIfPresent(OpenClawEventPingConfig.self, forKey: .eventPings) ?? OpenClawEventPingConfig()
    }
}

enum OpenClawStatusTone: Equatable, Sendable {
    case connected
    case warning
    case offline
}

enum OpenClawManagerError: LocalizedError, Sendable {
    case invalidGatewayURL
    case operatorDisabledOrOffline
    case timeoutWaitingForReply

    var errorDescription: String? {
        switch self {
        case .invalidGatewayURL:
            return "Configure a valid OpenClaw Gateway host and port first."
        case .operatorDisabledOrOffline:
            return "OpenClaw Operator connection is disabled or offline."
        case .timeoutWaitingForReply:
            return "Timed out waiting for OpenClaw agent reply."
        }
    }
}

@MainActor
final class OpenClawManager: ObservableObject {
    static let shared = OpenClawManager()
    static let maxAuditEntries = 200
    static let approvalTimeoutSeconds: Double = 60.0

    @Published var config: OpenClawConnectionConfig {
        didSet {
            guard !isBootstrapping else { return }
            saveState()
        }
    }

    @Published var permissions: OpenClawPermissionConfig {
        didSet {
            guard !isBootstrapping else { return }
            saveState()
            if nodeState.isConnected {
                Task { await publishNodeToolsAndSkill() }
            }
        }
    }

    @Published var eventPings: OpenClawEventPingConfig = OpenClawEventPingConfig() {
        didSet {
            guard !isBootstrapping else { return }
            saveState()
        }
    }

    @Published private(set) var auditLog: [OpenClawAuditEntry] = []
    @Published private(set) var connectionPresets: [OpenClawConnectionPreset] = []
    @Published private(set) var activePresetID: UUID?

    let identity: OpenClawDeviceIdentity
    let toolRegistry: OpenClawToolRegistry

    @Published private(set) var operatorState: OpenClawConnectionState = .disconnected
    @Published private(set) var nodeState: OpenClawConnectionState = .disconnected
    @Published private(set) var gatewayPolicy = OpenClawGatewayPolicy()
    @Published private(set) var activeSessionKey: String = OpenClawProtocolConstants.defaultSessionKey
    @Published private(set) var availableSessions: [OpenClawSessionSummary] = []
    @Published private(set) var messages: [OpenClawChatMessage] = []
    @Published private(set) var isStreaming = false
    @Published private(set) var activeRunID: String?
    @Published var draftText: String = ""
    @Published var pendingAttachments: [OpenClawAttachmentDraft] = []
    @Published var pendingContext: OpenClawContextDraft?
    @Published private(set) var pendingApprovals: [OpenClawApprovalRequest] = []
    @Published private(set) var localMCPRunning = false
    @Published private(set) var localMCPActivePort: UInt16?
    @Published private(set) var localMCPError: String?
    @Published private(set) var lastChatError: String?
    @Published private(set) var publishedToolCount: Int = 0
    @Published private(set) var lastToolPublishError: String?

    private let storageURL: URL
    private let operatorClient: OpenClawGatewayClient
    private let nodeClient: OpenClawGatewayClient
    private let mcpServer: OpenClawMCPServer
    private let sharedTokenProvider: @Sendable () -> String
    private let cachedOperatorTokenProvider: @Sendable () -> String?
    private let cachedNodeTokenProvider: @Sendable () -> String?
    private let localMCPTokenProvider: @Sendable () -> String
    private let onDeviceTokenStore: @Sendable (String?, OpenClawRole) -> Void

    private var isBootstrapping = true
    private var isBackgrounded = false
    private var wasPausedForBackground = false
    private var wantsConnection = false
    private var connectionRevision: UInt64 = 0
    private var lifecycleTask: Task<Void, Never>?
    private var approvalContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var approvalTimeoutTasks: [UUID: Task<Void, Never>] = [:]
    private var workflowReplyWaiters: [String: CheckedContinuation<String, Error>] = [:]
    private var workflowReplyBuffers: [String: String] = [:]
    private var chatRawBuffers: [String: String] = [:]
    private var lastEventPingDates: [String: Date] = [:]

    var isAnyConnected: Bool {
        operatorState.isConnected || nodeState.isConnected || localMCPRunning
    }

    var needsPairingApproval: Bool {
        if case .pairingRequired = operatorState { return true }
        if case .pairingRequired = nodeState { return true }
        return false
    }

    var pendingApprovalCount: Int {
        pendingApprovals.count
    }

    var statusTone: OpenClawStatusTone {
        if needsPairingApproval || pendingApprovalCount > 0 {
            return .warning
        }
        if operatorState.isConnected || nodeState.isConnected || localMCPRunning {
            return .connected
        }
        if case .connecting = operatorState { return .warning }
        if case .connecting = nodeState { return .warning }
        if case .error = operatorState { return .warning }
        if case .error = nodeState { return .warning }
        return .offline
    }

    var statusSummary: String {
        if pendingApprovalCount > 0 {
            return "\(pendingApprovalCount) approval\(pendingApprovalCount == 1 ? "" : "s") pending"
        }
        if needsPairingApproval {
            return "Gateway pairing approval needed"
        }
        var parts: [String] = []
        if operatorState.isConnected { parts.append("Chat") }
        if nodeState.isConnected { parts.append("Node") }
        if localMCPRunning { parts.append("MCP") }
        if !parts.isEmpty {
            return "Connected · \(parts.joined(separator: " + "))"
        }
        if case .error(let msg) = operatorState { return msg }
        if case .error(let msg) = nodeState { return msg }
        if case .connecting = operatorState { return "Connecting…" }
        if case .connecting = nodeState { return "Connecting…" }
        return "Offline"
    }

    private final class WeakManagerBox: @unchecked Sendable {
        weak var value: OpenClawManager?
    }

    init(
        storageURL: URL? = nil,
        identity: OpenClawDeviceIdentity? = nil,
        toolRegistry: OpenClawToolRegistry? = nil,
        operatorTransportFactory: @escaping @Sendable () -> OpenClawWebSocketTransport = { URLSessionWebSocketTransport() },
        nodeTransportFactory: @escaping @Sendable () -> OpenClawWebSocketTransport = { URLSessionWebSocketTransport() },
        sharedTokenProvider: @escaping @Sendable () -> String = { OpenClawSecretStore.gatewayToken() },
        cachedOperatorTokenProvider: @escaping @Sendable () -> String? = { OpenClawSecretStore.deviceToken(for: .operator) },
        cachedNodeTokenProvider: @escaping @Sendable () -> String? = { OpenClawSecretStore.deviceToken(for: .node) },
        localMCPTokenProvider: @escaping @Sendable () -> String = { OpenClawSecretStore.loadOrCreateLocalMCPToken() },
        onDeviceTokenStore: @escaping @Sendable (String?, OpenClawRole) -> Void = { OpenClawSecretStore.setDeviceToken($0, for: $1) },
        autoStart: Bool = false
    ) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            self.storageURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PhotoForge", isDirectory: true)
                .appendingPathComponent("openclaw-state.json")
        }

        let resolvedIdentity = identity ?? OpenClawDeviceIdentity.loadOrCreate()
        self.identity = resolvedIdentity
        self.toolRegistry = toolRegistry ?? .live
        self.sharedTokenProvider = sharedTokenProvider
        self.cachedOperatorTokenProvider = cachedOperatorTokenProvider
        self.cachedNodeTokenProvider = cachedNodeTokenProvider
        self.localMCPTokenProvider = localMCPTokenProvider
        self.onDeviceTokenStore = onDeviceTokenStore

        let family = OpenClawDeviceIdentity.currentDeviceFamily()
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"

        self.config = OpenClawConnectionConfig()
        self.permissions = OpenClawPermissionConfig()

        self.operatorClient = OpenClawGatewayClient(
            role: .operator,
            identity: resolvedIdentity,
            platform: "ios",
            deviceFamily: family,
            appVersion: appVersion,
            transportFactory: operatorTransportFactory
        )
        self.nodeClient = OpenClawGatewayClient(
            role: .node,
            identity: resolvedIdentity,
            platform: "ios",
            deviceFamily: family,
            appVersion: appVersion,
            transportFactory: nodeTransportFactory
        )

        let box = WeakManagerBox()
        self.mcpServer = OpenClawMCPServer(
            bearerTokenProvider: localMCPTokenProvider,
            toolListHandler: {
                await MainActor.run {
                    guard let mgr = box.value else { return [] }
                    return OpenClawToolRegistry.mcpToolDefinitions(for: mgr.permissions)
                }
            },
            toolCallHandler: { name, args in
                let mgr = await MainActor.run { box.value }
                guard let mgr else {
                    return .error("OpenClaw manager unavailable.")
                }
                return await mgr.invokeToolFromExternal(source: .localMCP, toolName: name, arguments: args)
            },
            stateHandler: { running, port, error in
                Task { @MainActor in
                    box.value?.localMCPRunning = running
                    box.value?.localMCPActivePort = port
                    box.value?.localMCPError = error
                }
            }
        )
        box.value = self

        loadState()
        self.activeSessionKey = {
            let trimmed = self.activeSessionKey.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? self.config.normalizedSessionKey : trimmed
        }()
        self.availableSessions = Self.mergedSessions([], defaultKey: config.normalizedSessionKey, activeKey: activeSessionKey)
        self.isBootstrapping = false

        configureClientCallbacks()
        if autoStart {
            startIfAutoConnectEnabled()
        }
    }

    // MARK: - Keychain Secret Helpers

    var gatewayToken: String {
        get { sharedTokenProvider() }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            OpenClawSecretStore.setGatewayToken(trimmed)
            if let activePresetID {
                OpenClawSecretStore.setPresetGatewayToken(trimmed, for: activePresetID)
            }
        }
    }

    var localMCPToken: String {
        localMCPTokenProvider()
    }

    @discardableResult
    func rotateLocalMCPToken() -> String {
        OpenClawSecretStore.rotateLocalMCPToken()
    }

    func clearDeviceTokens() {
        onDeviceTokenStore(nil, .operator)
        onDeviceTokenStore(nil, .node)
        if let activePresetID {
            OpenClawSecretStore.setPresetDeviceToken(nil, for: activePresetID, role: .operator)
            OpenClawSecretStore.setPresetDeviceToken(nil, for: activePresetID, role: .node)
        }
    }

    // MARK: - Connection Presets

    var activePreset: OpenClawConnectionPreset? {
        guard let activePresetID else { return nil }
        return connectionPresets.first { $0.id == activePresetID }
    }

    var activePresetHasUnsavedChanges: Bool {
        guard let activePreset else { return false }
        return !activePreset.matchesConnectionFields(of: config)
    }

    @discardableResult
    func saveCurrentAsPreset(name: String, token: String? = nil) -> OpenClawConnectionPreset {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = config.trimmedHost.isEmpty ? "OpenClaw Gateway" : config.trimmedHost
        let finalName = trimmedName.isEmpty ? fallback : trimmedName
        let preset = OpenClawConnectionPreset(name: finalName, config: config)
        connectionPresets.append(preset)
        activePresetID = preset.id

        let resolvedToken = (token ?? gatewayToken).trimmingCharacters(in: .whitespacesAndNewlines)
        OpenClawSecretStore.setGatewayToken(resolvedToken)
        OpenClawSecretStore.setPresetGatewayToken(resolvedToken, for: preset.id)
        if let opToken = cachedOperatorTokenProvider() {
            OpenClawSecretStore.setPresetDeviceToken(opToken, for: preset.id, role: .operator)
        }
        if let ndToken = cachedNodeTokenProvider() {
            OpenClawSecretStore.setPresetDeviceToken(ndToken, for: preset.id, role: .node)
        }

        saveState()
        return preset
    }

    func updateActivePresetFromCurrentConfig(token: String? = nil) {
        guard let activePresetID,
              let idx = connectionPresets.firstIndex(where: { $0.id == activePresetID }) else {
            return
        }
        let existingName = connectionPresets[idx].name
        connectionPresets[idx] = OpenClawConnectionPreset(id: activePresetID, name: existingName, config: config)
        if let token {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            OpenClawSecretStore.setGatewayToken(trimmed)
            OpenClawSecretStore.setPresetGatewayToken(trimmed, for: activePresetID)
        }
        saveState()
    }

    func renamePreset(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = connectionPresets.firstIndex(where: { $0.id == id }) else {
            return
        }
        connectionPresets[idx].name = trimmed
        saveState()
    }

    func deletePreset(id: UUID) {
        connectionPresets.removeAll { $0.id == id }
        OpenClawSecretStore.deletePresetTokens(for: id)
        if activePresetID == id {
            activePresetID = nil
        }
        saveState()
    }

    func selectPreset(id: UUID, autoReconnect: Bool = true) {
        guard let preset = connectionPresets.first(where: { $0.id == id }) else { return }

        // Save current active preset's tokens before switching away.
        if let currentID = activePresetID, currentID != id {
            OpenClawSecretStore.setPresetGatewayToken(gatewayToken, for: currentID)
            OpenClawSecretStore.setPresetDeviceToken(cachedOperatorTokenProvider(), for: currentID, role: .operator)
            OpenClawSecretStore.setPresetDeviceToken(cachedNodeTokenProvider(), for: currentID, role: .node)
        }

        activePresetID = preset.id
        config = preset.applying(to: config)
        activeSessionKey = config.normalizedSessionKey
        availableSessions = Self.mergedSessions(availableSessions, defaultKey: config.normalizedSessionKey, activeKey: activeSessionKey)
        lastChatError = nil

        let presetToken = OpenClawSecretStore.presetGatewayToken(for: preset.id)
        OpenClawSecretStore.setGatewayToken(presetToken)
        onDeviceTokenStore(OpenClawSecretStore.presetDeviceToken(for: preset.id, role: .operator), .operator)
        onDeviceTokenStore(OpenClawSecretStore.presetDeviceToken(for: preset.id, role: .node), .node)

        saveState()
        if autoReconnect {
            reconnect()
        }
    }

    func currentMediaConfig() -> OpenClawToolMediaConfig {
        OpenClawToolMediaConfig(
            maxLongEdge: config.maxImageLongEdge,
            jpegQuality: config.jpegQuality,
            maxDecodedBytes: min(config.maxImageBytesBudget, gatewayPolicy.effectiveSafeDecodedImageBytes),
            stripGPS: config.stripGPSMetadata
        )
    }

    // MARK: - Connection Lifecycle

    func startIfAutoConnectEnabled() {
        guard config.autoConnectOnLaunch else { return }
        if config.gatewayWebSocketURL != nil || config.enableLocalMCPServer {
            connect()
        }
    }

    func connect() {
        wantsConnection = true
        wasPausedForBackground = false
        saveState()
        launchConnectSequence(stopFirst: false)
    }

    func disconnect(userInitiated: Bool = true) {
        if userInitiated {
            wantsConnection = false
            wasPausedForBackground = false
        }
        connectionRevision &+= 1
        lifecycleTask?.cancel()
        let opClient = operatorClient
        let ndClient = nodeClient
        lifecycleTask = Task {
            await opClient.stop()
            await ndClient.stop()
        }
        mcpServer.stop()
    }

    func reconnect() {
        wantsConnection = true
        wasPausedForBackground = false
        saveState()
        mcpServer.stop()
        launchConnectSequence(stopFirst: true)
    }

    private func launchConnectSequence(stopFirst: Bool) {
        connectionRevision &+= 1
        let rev = connectionRevision
        lifecycleTask?.cancel()

        let wsURL = config.gatewayWebSocketURL
        let enableOp = config.enableOperatorRole
        let enableNode = config.enableNodeRole
        let displayName = config.deviceDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? OpenClawDeviceIdentity.defaultDisplayName()
            : config.deviceDisplayName
        let sharedProvider = sharedTokenProvider
        let opTokenProvider = cachedOperatorTokenProvider
        let ndTokenProvider = cachedNodeTokenProvider
        let opClient = operatorClient
        let ndClient = nodeClient

        lifecycleTask = Task { [weak self] in
            if stopFirst {
                await opClient.stop()
                await ndClient.stop()
            }
            guard !Task.isCancelled else { return }
            let isCurrent = await MainActor.run { self?.connectionRevision == rev }
            guard isCurrent else { return }

            if let wsURL {
                async let opWork: Void = {
                    if enableOp {
                        await opClient.start(
                            url: wsURL,
                            displayName: displayName,
                            sharedTokenProvider: sharedProvider,
                            cachedDeviceTokenProvider: opTokenProvider,
                            autoReconnect: true
                        )
                    } else {
                        await opClient.stop()
                    }
                }()
                async let ndWork: Void = {
                    if enableNode {
                        await ndClient.start(
                            url: wsURL,
                            displayName: displayName,
                            sharedTokenProvider: sharedProvider,
                            cachedDeviceTokenProvider: ndTokenProvider,
                            autoReconnect: true
                        )
                    } else {
                        await ndClient.stop()
                    }
                }()
                _ = await (opWork, ndWork)
            } else {
                await opClient.stop()
                await ndClient.stop()
            }
        }

        if config.enableLocalMCPServer {
            mcpServer.start(port: UInt16(config.effectiveLocalMCPPort))
        } else {
            mcpServer.stop()
        }
    }

    func testConnection() async -> String {
        guard config.gatewayWebSocketURL != nil else {
            return OpenClawManagerError.invalidGatewayURL.localizedDescription
        }
        if !operatorState.isConnected {
            reconnect()
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 150_000_000)
                switch operatorState {
                case .connected, .pairingRequired, .error:
                    break
                case .disconnected, .connecting:
                    continue
                }
                break
            }
        }
        if operatorState.isConnected {
            do {
                _ = try await operatorClient.status()
                return "Connected to OpenClaw Gateway (\(operatorState.shortLabel))."
            } catch {
                return "Connected, status check returned: \(error.localizedDescription)"
            }
        }
        if let detail = operatorState.detailMessage {
            return detail
        }
        return statusSummary
    }

    func refreshLocalMCPStateFromConfig() {
        if config.enableLocalMCPServer && (!isBackgrounded || !wasPausedForBackground) {
            mcpServer.start(port: UInt16(config.effectiveLocalMCPPort))
        } else if !config.enableLocalMCPServer {
            mcpServer.stop()
        }
    }

    // MARK: - Power Policy

    func handleScenePhase(_ phase: ScenePhase, hasActiveJobs: Bool) {
        switch phase {
        case .active:
            applyBackgroundTransition(isBackground: false, hasActiveJobs: hasActiveJobs)
        case .background:
            applyBackgroundTransition(isBackground: true, hasActiveJobs: hasActiveJobs)
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    func applyBackgroundTransition(isBackground: Bool, hasActiveJobs: Bool) {
        self.isBackgrounded = isBackground
        if !isBackground {
            if wasPausedForBackground && wantsConnection {
                wasPausedForBackground = false
                connect()
            }
            return
        }

        let shouldBeActive = wantsConnection || isAnyConnected
        guard shouldBeActive else { return }

        switch config.backgroundPolicy {
        case .autoDisconnect:
            wasPausedForBackground = true
            disconnect(userInitiated: false)
        case .keepAliveDuringActiveJobs:
            if !hasActiveJobs {
                wasPausedForBackground = true
                disconnect(userInitiated: false)
            }
        case .keepAliveWhilePermitted:
            break
        }
    }

    func recheckBackgroundPolicy(hasActiveJobs: Bool) {
        guard isBackgrounded,
              config.backgroundPolicy == .keepAliveDuringActiveJobs,
              !hasActiveJobs,
              wantsConnection || isAnyConnected else {
            return
        }
        wasPausedForBackground = true
        disconnect(userInitiated: false)
    }

    // MARK: - Node Tool Publishing

    func publishNodeToolsAndSkill() async {
        let descriptors = OpenClawToolRegistry.nodePluginToolDescriptors(for: permissions)
        do {
            try await nodeClient.nodePluginToolsUpdate(tools: descriptors)
            publishedToolCount = descriptors.count
            lastToolPublishError = nil
        } catch {
            publishedToolCount = 0
            lastToolPublishError = error.localizedDescription
            AppDiagnostics.record("openclaw.nodeToolsUpdate.failed \(error.localizedDescription)")
        }
        do {
            try await nodeClient.nodeSkillsUpdate(skills: [OpenClawToolRegistry.bundledNodeSkillDescriptor()])
        } catch {
            // Older Gateways may not implement node.skills.update; ignore gracefully.
            let lower = error.localizedDescription.lowercased()
            if !lower.contains("unknown method") && !lower.contains("not found") && !lower.contains("unsupported") {
                AppDiagnostics.record("openclaw.nodeSkillsUpdate.failed \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Operator Sessions & Chat

    func refreshSessions() async {
        guard operatorState.isConnected else { return }
        do {
            let fetched = try await operatorClient.sessionsList()
            availableSessions = Self.mergedSessions(fetched, defaultKey: config.normalizedSessionKey, activeKey: activeSessionKey)
        } catch {
            lastChatError = error.localizedDescription
        }
    }

    func selectSession(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activeSessionKey = trimmed
        availableSessions = Self.mergedSessions(availableSessions, defaultKey: config.normalizedSessionKey, activeKey: activeSessionKey)
        lastChatError = nil
        isStreaming = false
        activeRunID = nil
        saveState()
        messages = []
        Task { await loadChatHistory(for: trimmed) }
    }

    func loadChatHistory(for sessionKey: String? = nil) async {
        let key = sessionKey ?? activeSessionKey
        guard operatorState.isConnected else { return }
        do {
            let history = try await operatorClient.chatHistory(sessionKey: key, limit: 60)
            if activeSessionKey == key {
                messages = history
                lastChatError = nil
            }
        } catch {
            if activeSessionKey == key {
                lastChatError = error.localizedDescription
            }
        }
    }

    func presentChat(
        prompt: String,
        attachments: [OpenClawAttachmentDraft] = [],
        context: OpenClawContextDraft? = nil
    ) {
        draftText = prompt
        pendingAttachments = attachments
        pendingContext = context
        AppNavigationState.shared.showOpenClaw = true
    }

    func sendDraft() async {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments
        let context = pendingContext
        guard !text.isEmpty || !attachments.isEmpty else { return }
        draftText = ""
        pendingAttachments = []
        pendingContext = nil
        await sendMessage(text: text.isEmpty ? "Please review the attached image(s)." : text, attachments: attachments, context: context)
    }

    func sendMessage(
        text: String,
        attachments: [OpenClawAttachmentDraft] = [],
        context: OpenClawContextDraft? = nil
    ) async {
        lastChatError = nil
        let userMsg = OpenClawChatMessage(
            role: .user,
            text: text,
            attachmentNames: attachments.map(\.fileName),
            contextTitle: context?.title
        )
        messages.append(userMsg)

        if !operatorState.isConnected {
            let msg = OpenClawManagerError.operatorDisabledOrOffline.localizedDescription
            lastChatError = msg
            messages.append(OpenClawChatMessage(role: .system, text: msg, errorMessage: msg))
            return
        }

        var contextsToSend: [OpenClawContextDraft] = []
        if let context {
            contextsToSend.append(context)
        }
        if let liveSnapshot = toolRegistry.buildLiveContextSnapshot(permissions: permissions) {
            contextsToSend.append(liveSnapshot)
        }

        do {
            isStreaming = true
            let runID = try await operatorClient.chatSend(
                sessionKey: activeSessionKey,
                message: text,
                attachments: attachments,
                contexts: contextsToSend
            )
            if let runID, !runID.isEmpty {
                activeRunID = runID
            }
        } catch {
            isStreaming = false
            activeRunID = nil
            lastChatError = error.localizedDescription
            messages.append(OpenClawChatMessage(role: .system, text: error.localizedDescription, errorMessage: error.localizedDescription))
        }
    }

    func abortActiveRun() async {
        guard operatorState.isConnected else { return }
        do {
            try await operatorClient.chatAbort(sessionKey: activeSessionKey, runID: activeRunID)
        } catch {
            lastChatError = error.localizedDescription
        }
        isStreaming = false
        activeRunID = nil
    }

    func sendWorkflowPrompt(
        config workflowConfig: WorkflowOpenClawConfig,
        summaryText: String,
        imageURLs: [URL]
    ) async throws -> String {
        guard self.config.enableOperatorRole, self.config.gatewayWebSocketURL != nil else {
            throw OpenClawManagerError.operatorDisabledOrOffline
        }
        if !operatorState.isConnected {
            connect()
            let deadline = Date().addingTimeInterval(6.0)
            while !operatorState.isConnected && Date() < deadline {
                if case .pairingRequired(_, let message) = operatorState {
                    throw OpenClawGatewayError.pairingRequired(deviceID: identity.deviceID, message: message)
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        guard operatorState.isConnected else {
            throw OpenClawManagerError.operatorDisabledOrOffline
        }

        let targetSession = workflowConfig.sessionKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? activeSessionKey
            : workflowConfig.sessionKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)

        let media = currentMediaConfig()
        var attachments: [OpenClawAttachmentDraft] = []
        if workflowConfig.attachThumbnails {
            let maxCount = max(0, min(8, workflowConfig.maxAttachedThumbnails))
            for url in imageURLs.prefix(maxCount) {
                if let encoded = OpenClawMediaHelper.prepareJPEGAttachment(
                    from: url,
                    maxLongEdge: media.maxLongEdge,
                    quality: media.jpegQuality,
                    maxDecodedBytes: media.maxDecodedBytes,
                    stripGPS: media.stripGPS
                ) {
                    attachments.append(OpenClawAttachmentDraft(
                        fileName: encoded.fileName,
                        jpegData: encoded.data,
                        width: encoded.width,
                        height: encoded.height
                    ))
                }
            }
        }

        let runID = try await operatorClient.chatSend(
            sessionKey: targetSession,
            message: summaryText,
            attachments: attachments,
            contexts: [OpenClawContextDraft(title: "Workflow Step", summary: String(summaryText.prefix(500)), page: "Workflows")]
        )

        guard workflowConfig.waitForReply, let runID, !runID.isEmpty else {
            return runID ?? "sent"
        }

        let timeout = Double(max(5, min(300, workflowConfig.timeoutSeconds)))
        return try await withCheckedThrowingContinuation { continuation in
            workflowReplyWaiters[runID] = continuation
            workflowReplyBuffers[runID] = ""
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, let waiter = self.workflowReplyWaiters.removeValue(forKey: runID) else { return }
                self.workflowReplyBuffers.removeValue(forKey: runID)
                waiter.resume(throwing: OpenClawManagerError.timeoutWaitingForReply)
            }
        }
    }

    // MARK: - Unified External Tool Execution, Approvals & Audit Log

    func invokeToolFromExternal(
        source: OpenClawToolSource,
        toolName: String,
        arguments: [String: OpenClawJSONValue]
    ) async -> OpenClawMCPToolResult {
        let normalized = OpenClawToolRegistry.normalizeToolName(toolName)
        guard let spec = OpenClawToolRegistry.spec(named: normalized) else {
            return .error("Unknown PhotoForge tool: \(toolName)")
        }

        let summary = OpenClawToolRegistry.summarizeInvocation(toolName: spec.name, arguments: arguments)

        guard permissions.allows(domain: spec.domain, tier: spec.tier) else {
            let reason = permissions.readOnlyMode && spec.tier != .read
                ? "Blocked by PhotoForge Read-Only Mode."
                : "Blocked by PhotoForge permissions (\(spec.domain.title) · \(spec.tier.title))."
            recordAudit(source: source, spec: spec, outcome: .deniedByPolicy, summary: "\(summary) — \(reason)")
            return .error(reason)
        }

        if permissions.requiresApproval(tier: spec.tier) {
            let decision = await requestUserApproval(
                source: source,
                spec: spec,
                summary: summary,
                arguments: arguments
            )
            switch decision {
            case .approved:
                break
            case .denied:
                recordAudit(source: source, spec: spec, outcome: .deniedByUser, summary: "\(summary) — denied by user")
                return .error("User denied execution of \(spec.name) on device.")
            case .timedOut:
                recordAudit(source: source, spec: spec, outcome: .timedOut, summary: "\(summary) — approval timed out")
                return .error("Approval timed out for \(spec.name) on device.")
            }
        }

        let result = await toolRegistry.execute(
            toolName: spec.name,
            arguments: arguments,
            mediaConfig: currentMediaConfig()
        )
        recordAudit(
            source: source,
            spec: spec,
            outcome: result.isError ? .failed : .succeeded,
            summary: result.isError ? "\(summary) — failed" : summary
        )
        return result
    }

    func resolveApproval(id: UUID, approved: Bool) {
        approvalTimeoutTasks.removeValue(forKey: id)?.cancel()
        pendingApprovals.removeAll { $0.id == id }
        guard let continuation = approvalContinuations.removeValue(forKey: id) else { return }
        continuation.resume(returning: approved)
    }

    func clearAuditLog() {
        auditLog = []
        saveState()
    }

    func applyHandsOffPreset() {
        var updated = permissions
        updated.applyHandsOffPreset()
        permissions = updated
    }

    // MARK: - Proactive Event Pings

    func shouldEmitEventPing(kind: OpenClawEventPingKind, dedupKey: String, now: Date = Date()) -> Bool {
        guard eventPings.allows(kind) else { return false }
        if let last = lastEventPingDates[dedupKey],
           now.timeIntervalSince(last) < eventPings.clampedCooldownSeconds {
            return false
        }
        return true
    }

    @discardableResult
    func emitEventPing(
        kind: OpenClawEventPingKind,
        dedupKey: String,
        message: String,
        now: Date = Date()
    ) async -> Bool {
        guard shouldEmitEventPing(kind: kind, dedupKey: dedupKey, now: now) else {
            return false
        }
        guard operatorState.isConnected else {
            return false
        }

        let targetSession = eventPings.targetSessionKey(fallbackActiveKey: activeSessionKey)
        var contextsToSend: [OpenClawContextDraft] = []
        if let liveSnapshot = toolRegistry.buildLiveContextSnapshot(permissions: permissions) {
            contextsToSend.append(liveSnapshot)
        }

        do {
            lastEventPingDates[dedupKey] = now
            let alertText = "[PhotoForge Alert · \(kind.rawValue)] \(message)"
            _ = try await operatorClient.chatSend(
                sessionKey: targetSession,
                message: alertText,
                contexts: contextsToSend
            )
            return true
        } catch {
            AppDiagnostics.record("openclaw.eventPing.failed \(kind.rawValue): \(error.localizedDescription)")
            return false
        }
    }

    func evaluateProactiveChecks() async {
        guard eventPings.enabled, operatorState.isConnected else { return }

        if eventPings.lowBatteryBeforeShoot {
            let threshold = eventPings.clampedLowBatteryThreshold
            let lowItems = GearPlannerStore.shared.inventory.filter { item in
                guard item.isEssential else { return false }
                let units = item.resolvedBatteryUnits
                guard !units.isEmpty else { return false }
                return units.contains { $0.chargePercent < threshold }
            }
            if !lowItems.isEmpty {
                let summary = lowItems.prefix(6).map { item -> String in
                    let minCharge = item.resolvedBatteryUnits.map(\.chargePercent).min() ?? 0
                    return "\(item.name) (\(minCharge)%)"
                }.joined(separator: ", ")
                _ = await emitEventPing(
                    kind: .lowBattery,
                    dedupKey: "lowBattery.\(threshold)",
                    message: "Essential batteries below \(threshold)%: \(summary)."
                )
            }
        }

        if eventPings.missingEntryListCar {
            let lib = MotorsportLibrary.shared
            if let eventID = lib.selectedEventID,
               let event = lib.events.first(where: { $0.id == eventID }),
               !event.roster.isEmpty {
                let coverage = MotorsportAnalyticsEngine.computeEntryCoverage(
                    roster: event.roster,
                    annotations: lib.photos.map(\.metadata)
                )
                if coverage.missingCount > 0 {
                    let missingCars = coverage.entries
                        .filter { $0.status == .missing }
                        .prefix(10)
                        .map { "#\($0.entry.carNumber)" }
                        .joined(separator: ", ")
                    _ = await emitEventPing(
                        kind: .missingCar,
                        dedupKey: "missingCar.\(event.id.uuidString).\(coverage.missingCount)",
                        message: "\(coverage.missingCount) entry-list car(s) still missing in \(event.name): \(missingCars)."
                    )
                }
            }
        }
    }

    private enum ApprovalOutcome {
        case approved
        case denied
        case timedOut
    }

    private func requestUserApproval(
        source: OpenClawToolSource,
        spec: OpenClawToolSpec,
        summary: String,
        arguments: [String: OpenClawJSONValue]
    ) async -> ApprovalOutcome {
        let requestID = UUID()
        let now = Date()
        let preview = String(OpenClawJSONValue.object(arguments).jsonString(pretty: true).prefix(600))
        let request = OpenClawApprovalRequest(
            id: requestID,
            toolName: spec.name,
            domain: spec.domain,
            tier: spec.tier,
            source: source,
            summary: summary,
            argumentsPreview: preview,
            requestedAt: now,
            expiresAt: now.addingTimeInterval(Self.approvalTimeoutSeconds)
        )
        pendingApprovals.append(request)

        var timedOut = false
        let approved = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            approvalContinuations[requestID] = continuation
            let task = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.approvalTimeoutSeconds * 1_000_000_000))
                guard let self, let cont = self.approvalContinuations.removeValue(forKey: requestID) else { return }
                self.approvalTimeoutTasks.removeValue(forKey: requestID)
                self.pendingApprovals.removeAll { $0.id == requestID }
                timedOut = true
                cont.resume(returning: false)
            }
            approvalTimeoutTasks[requestID] = task
        }

        if timedOut { return .timedOut }
        return approved ? .approved : .denied
    }

    private func recordAudit(
        source: OpenClawToolSource,
        spec: OpenClawToolSpec,
        outcome: OpenClawAuditEntry.Outcome,
        summary: String
    ) {
        let entry = OpenClawAuditEntry(
            source: source,
            toolName: spec.name,
            domain: spec.domain,
            tier: spec.tier,
            outcome: outcome,
            summary: summary
        )
        auditLog.insert(entry, at: 0)
        if auditLog.count > Self.maxAuditEntries {
            auditLog = Array(auditLog.prefix(Self.maxAuditEntries))
        }
        saveState()
    }

    // MARK: - Gateway Event Handlers

    private func configureClientCallbacks() {
        let opClient = operatorClient
        let ndClient = nodeClient
        Task { [weak self] in
            await opClient.setCallbacks(
                onStateChange: { [weak self] state in
                    Task { @MainActor in self?.operatorState = state }
                },
                onHello: { [weak self] hello in
                    Task { @MainActor in
                        guard let self else { return }
                        self.gatewayPolicy = hello.policy
                        await self.refreshSessions()
                        await self.loadChatHistory(for: self.activeSessionKey)
                    }
                },
                onDeviceTokenIssued: { [weak self] token in
                    guard let self else { return }
                    self.onDeviceTokenStore(token, .operator)
                    Task { @MainActor in
                        if let presetID = self.activePresetID {
                            OpenClawSecretStore.setPresetDeviceToken(token, for: presetID, role: .operator)
                        }
                    }
                },
                onChatEvent: { [weak self] event in
                    Task { @MainActor in self?.handleChatEvent(event) }
                }
            )

            await ndClient.setCallbacks(
                onStateChange: { [weak self] state in
                    Task { @MainActor in self?.nodeState = state }
                },
                onHello: { [weak self] hello in
                    Task { @MainActor in
                        guard let self else { return }
                        self.gatewayPolicy = hello.policy
                        await self.publishNodeToolsAndSkill()
                    }
                },
                onDeviceTokenIssued: { [weak self] token in
                    guard let self else { return }
                    self.onDeviceTokenStore(token, .node)
                    Task { @MainActor in
                        if let presetID = self.activePresetID {
                            OpenClawSecretStore.setPresetDeviceToken(token, for: presetID, role: .node)
                        }
                    }
                },
                onNodeInvokeRequest: { [weak self] req in
                    Task { @MainActor in
                        await self?.handleNodeInvokeRequest(req)
                    }
                }
            )
        }
    }

    private func handleChatEvent(_ event: OpenClawChatStreamEvent) {
        // Resolve workflow waiters even if sent to a non-active session key
        if workflowReplyWaiters[event.runID] != nil {
            switch event.state {
            case "delta":
                if let delta = event.deltaText {
                    if event.replace {
                        workflowReplyBuffers[event.runID] = delta
                    } else {
                        workflowReplyBuffers[event.runID, default: ""] += delta
                    }
                }
            case "final":
                let rawFinal = event.messageText ?? workflowReplyBuffers[event.runID] ?? ""
                let finalText = OpenClawMessageFormatter.stripThinking(rawFinal)
                workflowReplyBuffers.removeValue(forKey: event.runID)
                workflowReplyWaiters.removeValue(forKey: event.runID)?.resume(returning: finalText)
            case "error":
                let err = OpenClawGatewayError.protocolError(event.errorMessage ?? "Agent run failed.")
                workflowReplyBuffers.removeValue(forKey: event.runID)
                workflowReplyWaiters.removeValue(forKey: event.runID)?.resume(throwing: err)
            case "aborted":
                workflowReplyBuffers.removeValue(forKey: event.runID)
                workflowReplyWaiters.removeValue(forKey: event.runID)?.resume(throwing: CancellationError())
            default:
                break
            }
        }

        guard event.sessionKey == activeSessionKey else { return }

        switch event.state {
        case "delta":
            isStreaming = true
            activeRunID = event.runID
            let incoming = event.deltaText ?? event.messageText ?? ""
            if event.replace {
                chatRawBuffers[event.runID] = incoming
            } else {
                chatRawBuffers[event.runID, default: ""] += incoming
            }
            let visible = OpenClawMessageFormatter.stripThinking(chatRawBuffers[event.runID] ?? "")
            if let idx = messages.lastIndex(where: { $0.role == .assistant && $0.runID == event.runID }) {
                messages[idx].text = visible
                messages[idx].isStreaming = true
            } else {
                messages.append(OpenClawChatMessage(
                    role: .assistant,
                    text: visible,
                    runID: event.runID,
                    isStreaming: true
                ))
            }

        case "final":
            let rawFinal = event.messageText ?? chatRawBuffers[event.runID]
            chatRawBuffers.removeValue(forKey: event.runID)
            let finalText = rawFinal.map(OpenClawMessageFormatter.stripThinking)
            if let idx = messages.lastIndex(where: { $0.role == .assistant && $0.runID == event.runID }) {
                if let finalText, !finalText.isEmpty {
                    messages[idx].text = finalText
                }
                messages[idx].isStreaming = false
            } else if let finalText, !finalText.isEmpty {
                messages.append(OpenClawChatMessage(
                    role: .assistant,
                    text: finalText,
                    runID: event.runID,
                    isStreaming: false
                ))
            }
            isStreaming = false
            activeRunID = nil

        case "aborted":
            chatRawBuffers.removeValue(forKey: event.runID)
            if let idx = messages.lastIndex(where: { $0.role == .assistant && $0.runID == event.runID }) {
                messages[idx].isStreaming = false
            }
            isStreaming = false
            activeRunID = nil

        case "error":
            chatRawBuffers.removeValue(forKey: event.runID)
            let errText = event.errorMessage ?? "OpenClaw agent encountered an error."
            lastChatError = errText
            if let idx = messages.lastIndex(where: { $0.role == .assistant && $0.runID == event.runID }) {
                messages[idx].isStreaming = false
                messages[idx].errorMessage = errText
            } else {
                messages.append(OpenClawChatMessage(role: .system, text: errText, runID: event.runID, errorMessage: errText))
            }
            isStreaming = false
            activeRunID = nil

        default:
            break
        }
    }

    private func handleNodeInvokeRequest(_ req: OpenClawNodeInvokeRequest) async {
        guard req.command == OpenClawProtocolConstants.mcpToolsCallCommand else {
            try? await nodeClient.nodeInvokeResult(
                id: req.id,
                nodeID: req.nodeID,
                ok: false,
                errorCode: "UNSUPPORTED_COMMAND",
                errorMessage: "Unsupported node command: \(req.command)"
            )
            return
        }

        guard let paramsJSON = req.paramsJSON,
              let decoded = OpenClawJSONValue.parse(paramsJSON),
              let toolName = decoded["tool"]?.stringValue,
              !toolName.isEmpty else {
            try? await nodeClient.nodeInvokeResult(
                id: req.id,
                nodeID: req.nodeID,
                ok: false,
                errorCode: "INVALID_PARAMS",
                errorMessage: "Malformed mcp.tools.call.v1 paramsJSON."
            )
            return
        }

        let server = decoded["server"]?.stringValue ?? OpenClawProtocolConstants.mcpServerName
        guard server == OpenClawProtocolConstants.mcpServerName else {
            try? await nodeClient.nodeInvokeResult(
                id: req.id,
                nodeID: req.nodeID,
                ok: false,
                errorCode: "UNKNOWN_SERVER",
                errorMessage: "Unknown MCP server: \(server)"
            )
            return
        }

        let args = decoded["arguments"]?.objectValue ?? [:]
        let result = await invokeToolFromExternal(
            source: .gatewayNode,
            toolName: toolName,
            arguments: args
        )
        try? await nodeClient.nodeInvokeResult(
            id: req.id,
            nodeID: req.nodeID,
            ok: true,
            payload: result.jsonValue
        )
    }

    // MARK: - Persistence & Helpers

    private static func mergedSessions(
        _ fetched: [OpenClawSessionSummary],
        defaultKey: String,
        activeKey: String
    ) -> [OpenClawSessionSummary] {
        var result: [OpenClawSessionSummary] = []
        var seen = Set<String>()

        func appendUnique(_ summary: OpenClawSessionSummary) {
            if seen.insert(summary.key).inserted {
                result.append(summary)
            }
        }

        appendUnique(OpenClawSessionSummary(key: defaultKey, label: defaultKey == "photoforge" ? "PhotoForge (Dedicated)" : defaultKey, agentID: nil, updatedAtMs: nil))
        appendUnique(OpenClawSessionSummary(key: "main", label: "main", agentID: nil, updatedAtMs: nil))
        if activeKey != defaultKey && activeKey != "main" {
            appendUnique(OpenClawSessionSummary(key: activeKey, label: activeKey, agentID: nil, updatedAtMs: nil))
        }
        for item in fetched {
            appendUnique(item)
        }
        return result
    }

    private func loadState() {
        Self.saveQueue.sync {}
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode(OpenClawPersistedState.self, from: data) else {
            return
        }
        config = decoded.config
        permissions = decoded.permissions
        auditLog = Array(decoded.auditLog.prefix(Self.maxAuditEntries))
        if let savedSession = decoded.activeSessionKey, !savedSession.isEmpty {
            activeSessionKey = savedSession
        }
        connectionPresets = decoded.presets
        activePresetID = decoded.activePresetID.flatMap { id in
            connectionPresets.contains(where: { $0.id == id }) ? id : nil
        }
        eventPings = decoded.eventPings

        // Auto-migrate an existing single-host setup into an initial preset so it appears in the list.
        if connectionPresets.isEmpty && !config.trimmedHost.isEmpty {
            let migrated = OpenClawConnectionPreset(name: "Default", config: config)
            connectionPresets = [migrated]
            activePresetID = migrated.id
            let existingToken = gatewayToken
            if !existingToken.isEmpty {
                OpenClawSecretStore.setPresetGatewayToken(existingToken, for: migrated.id)
            }
            if let opToken = cachedOperatorTokenProvider() {
                OpenClawSecretStore.setPresetDeviceToken(opToken, for: migrated.id, role: .operator)
            }
            if let ndToken = cachedNodeTokenProvider() {
                OpenClawSecretStore.setPresetDeviceToken(ndToken, for: migrated.id, role: .node)
            }
        }
    }

    private static let saveQueue = DispatchQueue(label: "com.tapelessbus.photoforge.openclaw-save", qos: .utility)
    private static let saveEncoder = JSONEncoder()

    private func saveState() {
        let state = OpenClawPersistedState(
            config: config,
            permissions: permissions,
            auditLog: Array(auditLog.prefix(Self.maxAuditEntries)),
            activeSessionKey: activeSessionKey,
            presets: connectionPresets,
            activePresetID: activePresetID,
            eventPings: eventPings
        )
        let targetURL = storageURL
        Self.saveQueue.async {
            guard let data = try? Self.saveEncoder.encode(state) else { return }
            let dir = targetURL.deletingLastPathComponent()
            let fm = FileManager.default
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try? data.write(to: targetURL, options: .atomic)
        }
    }
}
