import CryptoKit
import Foundation
import UIKit

// MARK: - Recursive Sendable JSON Value

enum OpenClawJSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([OpenClawJSONValue])
    case object([String: OpenClawJSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([OpenClawJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: OpenClawJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    static func from(foundation object: Any?) -> OpenClawJSONValue {
        guard let object, !(object is NSNull) else { return .null }
        if let value = object as? OpenClawJSONValue { return value }
        if let number = object as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            let objCType = String(cString: number.objCType)
            if objCType == "f" || objCType == "d" {
                let d = number.doubleValue
                return d.isFinite ? .double(d) : .null
            }
            return .int(number.int64Value)
        }
        if let value = object as? Bool { return .bool(value) }
        if let value = object as? Int { return .int(Int64(value)) }
        if let value = object as? Int64 { return .int(value) }
        if let value = object as? Double { return value.isFinite ? .double(value) : .null }
        if let value = object as? String { return .string(value) }
        if let value = object as? [Any] { return .array(value.map { from(foundation: $0) }) }
        if let value = object as? [String: Any] {
            var dict: [String: OpenClawJSONValue] = [:]
            dict.reserveCapacity(value.count)
            for (k, v) in value {
                dict[k] = from(foundation: v)
            }
            return .object(dict)
        }
        return .string(String(describing: object))
    }

    var foundationObject: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .string(let value): return value
        case .array(let value): return value.map(\.foundationObject)
        case .object(let value):
            var dict: [String: Any] = [:]
            dict.reserveCapacity(value.count)
            for (k, v) in value {
                dict[k] = v.foundationObject
            }
            return dict
        }
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let value): return Int(clamping: value)
        case .double(let value) where value.isFinite: return Int(value.rounded())
        default: return nil
        }
    }

    var int64Value: Int64? {
        switch self {
        case .int(let value): return value
        case .double(let value) where value.isFinite: return Int64(value.rounded())
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        default: return nil
        }
    }

    var arrayValue: [OpenClawJSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var objectValue: [String: OpenClawJSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    subscript(_ key: String) -> OpenClawJSONValue? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    func jsonString(pretty: Bool = false) -> String {
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        if case .object = self,
           let data = try? JSONSerialization.data(withJSONObject: foundationObject, options: options),
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        if case .array = self,
           let data = try? JSONSerialization.data(withJSONObject: foundationObject, options: options),
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        if let data = try? JSONEncoder().encode(self),
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        return "null"
    }

    func jsonData() throws -> Data {
        try JSONEncoder().encode(self)
    }

    static func parse(_ data: Data) -> OpenClawJSONValue? {
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return from(foundation: raw)
    }

    static func parse(_ string: String) -> OpenClawJSONValue? {
        guard let data = string.data(using: .utf8) else { return nil }
        return parse(data)
    }
}

// MARK: - Roles, Policies & Configuration

enum OpenClawRole: String, Codable, CaseIterable, Sendable {
    case `operator`
    case node

    var clientMode: String {
        switch self {
        case .operator: return "ui"
        case .node: return "node"
        }
    }

    var requestedScopes: [String] {
        switch self {
        case .operator: return ["operator.read", "operator.write"]
        case .node: return []
        }
    }

    var caps: [String] {
        switch self {
        case .operator: return []
        case .node: return ["mcp"]
        }
    }

    var commands: [String] {
        switch self {
        case .operator: return []
        case .node: return [OpenClawProtocolConstants.mcpToolsCallCommand]
        }
    }
}

enum OpenClawProtocolConstants {
    static let clientID = "openclaw-ios"
    static let minProtocol = 3
    static let maxProtocol = 4
    static let mcpToolsCallCommand = "mcp.tools.call.v1"
    static let mcpServerName = "photoforge"
    static let nodeMCPPluginID = "node-mcp"
    static let defaultGatewayPort = 18789
    static let defaultLocalMCPPort = 18795
    static let defaultSessionKey = "photoforge"
    static let toolNamePrefix = "photoforge__"
}

enum OpenClawBackgroundPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case autoDisconnect
    case keepAliveDuringActiveJobs
    case keepAliveWhilePermitted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .autoDisconnect: return "Pause in Background"
        case .keepAliveDuringActiveJobs: return "Keep Alive During Jobs"
        case .keepAliveWhilePermitted: return "Keep Alive While Permitted"
        }
    }

    var subtitle: String {
        switch self {
        case .autoDisconnect:
            return "Disconnects WebSockets and pauses local MCP when PhotoForge enters background to save battery. Auto-reconnects on foreground."
        case .keepAliveDuringActiveJobs:
            return "Stays connected while active PhotoForge jobs are running, then disconnects once idle in background."
        case .keepAliveWhilePermitted:
            return "Attempts to keep WebSockets and local MCP active in background as long as iOS keeps the process running."
        }
    }
}

struct OpenClawConnectionConfig: Codable, Equatable, Sendable {
    var host: String = ""
    var port: Int = OpenClawProtocolConstants.defaultGatewayPort
    var useTLS: Bool = false
    var deviceDisplayName: String = OpenClawDeviceIdentity.defaultDisplayName()
    var defaultSessionKey: String = OpenClawProtocolConstants.defaultSessionKey
    var enableOperatorRole: Bool = true
    var enableNodeRole: Bool = true
    var enableLocalMCPServer: Bool = false
    var localMCPPort: Int = OpenClawProtocolConstants.defaultLocalMCPPort
    var maxImageLongEdge: Int = 1600
    var jpegQuality: Double = 0.82
    var stripGPSMetadata: Bool = true
    var backgroundPolicy: OpenClawBackgroundPolicy = .autoDisconnect
    var autoConnectOnLaunch: Bool = true

    var trimmedHost: String {
        var cleaned = host.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["ws://", "wss://", "http://", "https://"] {
            if cleaned.lowercased().hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
            }
        }
        if let slashIdx = cleaned.firstIndex(of: "/") {
            cleaned = String(cleaned[..<slashIdx])
        }
        if cleaned.hasPrefix("["), let close = cleaned.firstIndex(of: "]") {
            return String(cleaned[cleaned.index(after: cleaned.startIndex)..<close])
        }
        if cleaned.filter({ $0 == ":" }).count == 1,
           let colon = cleaned.lastIndex(of: ":") {
            return String(cleaned[..<colon])
        }
        return cleaned
    }

    var effectivePort: Int {
        min(65535, max(1, port))
    }

    var effectiveLocalMCPPort: Int {
        min(65535, max(1024, localMCPPort))
    }

    var gatewayWebSocketURL: URL? {
        var cleaned = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        var scheme = useTLS ? "wss" : "ws"
        var hasExplicitScheme = false
        let lower = cleaned.lowercased()
        if lower.hasPrefix("wss://") {
            scheme = "wss"
            hasExplicitScheme = true
            cleaned = String(cleaned.dropFirst(6))
        } else if lower.hasPrefix("ws://") {
            scheme = "ws"
            hasExplicitScheme = true
            cleaned = String(cleaned.dropFirst(5))
        } else if lower.hasPrefix("https://") {
            scheme = "wss"
            hasExplicitScheme = true
            cleaned = String(cleaned.dropFirst(8))
        } else if lower.hasPrefix("http://") {
            scheme = "ws"
            hasExplicitScheme = true
            cleaned = String(cleaned.dropFirst(7))
        }

        var path = ""
        if let slashIdx = cleaned.firstIndex(of: "/") {
            path = String(cleaned[slashIdx...])
            while path.hasSuffix("/") && path.count > 1 {
                path.removeLast()
            }
            if path == "/" {
                path = ""
            }
            cleaned = String(cleaned[..<slashIdx])
        }

        var resolvedHost = cleaned
        var explicitPort: Int?
        if cleaned.hasPrefix("["), let close = cleaned.firstIndex(of: "]") {
            resolvedHost = String(cleaned[cleaned.index(after: cleaned.startIndex)..<close])
            let afterBracket = cleaned[cleaned.index(after: close)...]
            if afterBracket.hasPrefix(":"),
               let parsedPort = Int(afterBracket.dropFirst()),
               (1...65535).contains(parsedPort) {
                explicitPort = parsedPort
            }
        } else if cleaned.filter({ $0 == ":" }).count == 1,
                  let colon = cleaned.lastIndex(of: ":") {
            let hostPart = String(cleaned[..<colon])
            let portPart = String(cleaned[cleaned.index(after: colon)...])
            if !hostPart.isEmpty {
                resolvedHost = hostPart
            }
            if let parsedPort = Int(portPart), (1...65535).contains(parsedPort) {
                explicitPort = parsedPort
            }
        }
        guard !resolvedHost.isEmpty else { return nil }

        let isTailscaleHost = resolvedHost.lowercased().hasSuffix(".ts.net")
        let resolvedPort: Int
        if let explicitPort {
            resolvedPort = explicitPort
        } else if scheme == "wss" && (hasExplicitScheme || isTailscaleHost) && effectivePort == OpenClawProtocolConstants.defaultGatewayPort {
            resolvedPort = 443
        } else {
            resolvedPort = effectivePort
        }

        let formattedHost = resolvedHost.contains(":") ? "[\(resolvedHost)]" : resolvedHost
        let omitPort = (scheme == "wss" && resolvedPort == 443) || (scheme == "ws" && resolvedPort == 80)
        let portSegment = omitPort ? "" : ":\(resolvedPort)"
        return URL(string: "\(scheme)://\(formattedHost)\(portSegment)\(path)")
    }

    var normalizedSessionKey: String {
        let trimmed = defaultSessionKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? OpenClawProtocolConstants.defaultSessionKey : trimmed
    }

    var maxImageBytesBudget: Int {
        // Conservative cap for local encoding before honoring hello-ok policy.attachments
        5 * 1024 * 1024
    }
}

struct OpenClawConnectionPreset: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var useTLS: Bool
    var defaultSessionKey: String
    var deviceDisplayName: String
    var enableOperatorRole: Bool
    var enableNodeRole: Bool

    init(
        id: UUID = UUID(),
        name: String,
        host: String,
        port: Int = OpenClawProtocolConstants.defaultGatewayPort,
        useTLS: Bool = false,
        defaultSessionKey: String = OpenClawProtocolConstants.defaultSessionKey,
        deviceDisplayName: String = OpenClawDeviceIdentity.defaultDisplayName(),
        enableOperatorRole: Bool = true,
        enableNodeRole: Bool = true
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.useTLS = useTLS
        self.defaultSessionKey = defaultSessionKey
        self.deviceDisplayName = deviceDisplayName
        self.enableOperatorRole = enableOperatorRole
        self.enableNodeRole = enableNodeRole
    }

    init(id: UUID = UUID(), name: String, config: OpenClawConnectionConfig) {
        self.init(
            id: id,
            name: name,
            host: config.host,
            port: config.effectivePort,
            useTLS: config.useTLS,
            defaultSessionKey: config.normalizedSessionKey,
            deviceDisplayName: config.deviceDisplayName,
            enableOperatorRole: config.enableOperatorRole,
            enableNodeRole: config.enableNodeRole
        )
    }

    func applying(to config: OpenClawConnectionConfig) -> OpenClawConnectionConfig {
        var updated = config
        updated.host = host
        updated.port = min(65535, max(1, port))
        updated.useTLS = useTLS
        let trimmedSession = defaultSessionKey.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.defaultSessionKey = trimmedSession.isEmpty ? OpenClawProtocolConstants.defaultSessionKey : trimmedSession
        if !deviceDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.deviceDisplayName = deviceDisplayName
        }
        updated.enableOperatorRole = enableOperatorRole
        updated.enableNodeRole = enableNodeRole
        return updated
    }

    func matchesConnectionFields(of config: OpenClawConnectionConfig) -> Bool {
        host == config.host
            && min(65535, max(1, port)) == config.effectivePort
            && useTLS == config.useTLS
            && (defaultSessionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? OpenClawProtocolConstants.defaultSessionKey : defaultSessionKey.trimmingCharacters(in: .whitespacesAndNewlines)) == config.normalizedSessionKey
            && deviceDisplayName == config.deviceDisplayName
            && enableOperatorRole == config.enableOperatorRole
            && enableNodeRole == config.enableNodeRole
    }

    var endpointSubtitle: String {
        var temp = OpenClawConnectionConfig()
        temp.host = host
        temp.port = port
        temp.useTLS = useTLS
        if let url = temp.gatewayWebSocketURL {
            return url.absoluteString
        }
        return "No host configured"
    }
}

enum OpenClawToolDomain: String, Codable, CaseIterable, Identifiable, Sendable {
    case motorsport
    case gear
    case workflowsAndFiles
    case serversAndSync

    var id: String { rawValue }

    var title: String {
        switch self {
        case .motorsport: return "Motorsport & Culling"
        case .gear: return "Gear Planner & Power"
        case .workflowsAndFiles: return "Workflows, Denoise & Files"
        case .serversAndSync: return "Backups, Transfers & Sync"
        }
    }
}

enum OpenClawToolTier: String, Codable, Sendable {
    case read
    case metadataWrite
    case heavyJob

    var title: String {
        switch self {
        case .read: return "Read"
        case .metadataWrite: return "Metadata Write"
        case .heavyJob: return "Job Trigger"
        }
    }
}

enum OpenClawToolSource: String, Codable, Sendable {
    case gatewayNode
    case localMCP

    var title: String {
        switch self {
        case .gatewayNode: return "Gateway Node"
        case .localMCP: return "Local MCP"
        }
    }
}

struct OpenClawPermissionConfig: Codable, Equatable, Sendable {
    var readOnlyMode: Bool = false

    var readMotorsport: Bool = true
    var readGear: Bool = true
    var readWorkflowsAndFiles: Bool = true
    var readServersAndSync: Bool = true

    var writeMotorsportMetadata: Bool = true
    var writeGearAndPower: Bool = true
    var allowWorkflowAndDenoiseJobs: Bool = true
    var allowBackupAndSyncJobs: Bool = true

    var requireApprovalForMetadataWrites: Bool = false
    var requireApprovalForHeavyJobs: Bool = true

    func allows(domain: OpenClawToolDomain, tier: OpenClawToolTier) -> Bool {
        if tier != .read && readOnlyMode {
            return false
        }
        switch (domain, tier) {
        case (.motorsport, .read): return readMotorsport
        case (.gear, .read): return readGear
        case (.workflowsAndFiles, .read): return readWorkflowsAndFiles
        case (.serversAndSync, .read): return readServersAndSync
        case (.motorsport, .metadataWrite): return writeMotorsportMetadata
        case (.gear, .metadataWrite): return writeGearAndPower
        case (.workflowsAndFiles, .heavyJob): return allowWorkflowAndDenoiseJobs
        case (.serversAndSync, .heavyJob): return allowBackupAndSyncJobs
        default: return false
        }
    }

    func requiresApproval(tier: OpenClawToolTier) -> Bool {
        switch tier {
        case .read: return false
        case .metadataWrite: return requireApprovalForMetadataWrites
        case .heavyJob: return requireApprovalForHeavyJobs
        }
    }

    var isHandsOffPresetActive: Bool {
        !readOnlyMode
            && readMotorsport
            && readGear
            && readWorkflowsAndFiles
            && readServersAndSync
            && writeMotorsportMetadata
            && writeGearAndPower
            && allowWorkflowAndDenoiseJobs
            && allowBackupAndSyncJobs
            && !requireApprovalForMetadataWrites
            && !requireApprovalForHeavyJobs
    }

    mutating func applyHandsOffPreset() {
        readOnlyMode = false
        readMotorsport = true
        readGear = true
        readWorkflowsAndFiles = true
        readServersAndSync = true
        writeMotorsportMetadata = true
        writeGearAndPower = true
        allowWorkflowAndDenoiseJobs = true
        allowBackupAndSyncJobs = true
        requireApprovalForMetadataWrites = false
        requireApprovalForHeavyJobs = false
    }
}

enum OpenClawEventPingKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowBattery
    case missingCar
    case ftpIngest
    case backupOrSync
    case workflowOrDenoise

    var id: String { rawValue }
}

struct OpenClawEventPingConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var lowBatteryBeforeShoot: Bool = true
    var lowBatteryThresholdPercent: Int = 40
    var missingEntryListCar: Bool = true
    var ftpIngestComplete: Bool = true
    var backupOrSyncComplete: Bool = true
    var workflowOrDenoiseComplete: Bool = true
    var alertsSessionKeyOverride: String = ""
    var cooldownMinutes: Int = 30

    func allows(_ kind: OpenClawEventPingKind) -> Bool {
        guard enabled else { return false }
        switch kind {
        case .lowBattery: return lowBatteryBeforeShoot
        case .missingCar: return missingEntryListCar
        case .ftpIngest: return ftpIngestComplete
        case .backupOrSync: return backupOrSyncComplete
        case .workflowOrDenoise: return workflowOrDenoiseComplete
        }
    }

    func targetSessionKey(fallbackActiveKey: String) -> String {
        let trimmed = alertsSessionKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallbackActiveKey : trimmed
    }

    var clampedCooldownSeconds: TimeInterval {
        TimeInterval(max(1, min(240, cooldownMinutes)) * 60)
    }

    var clampedLowBatteryThreshold: Int {
        max(5, min(95, lowBatteryThresholdPercent))
    }
}

// MARK: - Keychain Secret Store & Ed25519 Device Identity

enum OpenClawSecretStore {
    private static let gatewayTokenAccount = "openclaw.gateway.sharedToken"
    private static let operatorDeviceTokenAccount = "openclaw.deviceToken.operator"
    private static let nodeDeviceTokenAccount = "openclaw.deviceToken.node"
    private static let devicePrivateKeyAccount = "openclaw.device.ed25519.privateKey"
    private static let localMCPTokenAccount = "openclaw.localMCP.bearerToken"

    static func gatewayToken() -> String {
        Keychain.secret(for: gatewayTokenAccount)
    }

    static func setGatewayToken(_ token: String) {
        Keychain.set(token.trimmingCharacters(in: .whitespacesAndNewlines), for: gatewayTokenAccount)
    }

    static func deviceToken(for role: OpenClawRole) -> String? {
        let account = role == .operator ? operatorDeviceTokenAccount : nodeDeviceTokenAccount
        let value = Keychain.secret(for: account).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func setDeviceToken(_ token: String?, for role: OpenClawRole) {
        let account = role == .operator ? operatorDeviceTokenAccount : nodeDeviceTokenAccount
        Keychain.set(token ?? "", for: account)
    }

    static func clearDeviceTokens() {
        Keychain.set("", for: operatorDeviceTokenAccount)
        Keychain.set("", for: nodeDeviceTokenAccount)
    }

    private static func presetGatewayTokenAccount(_ presetID: UUID) -> String {
        "openclaw.preset.\(presetID.uuidString).gatewayToken"
    }

    private static func presetDeviceTokenAccount(_ presetID: UUID, role: OpenClawRole) -> String {
        "openclaw.preset.\(presetID.uuidString).deviceToken.\(role.rawValue)"
    }

    static func presetGatewayToken(for presetID: UUID) -> String {
        Keychain.secret(for: presetGatewayTokenAccount(presetID))
    }

    static func setPresetGatewayToken(_ token: String, for presetID: UUID) {
        Keychain.set(token.trimmingCharacters(in: .whitespacesAndNewlines), for: presetGatewayTokenAccount(presetID))
    }

    static func presetDeviceToken(for presetID: UUID, role: OpenClawRole) -> String? {
        let value = Keychain.secret(for: presetDeviceTokenAccount(presetID, role: role)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func setPresetDeviceToken(_ token: String?, for presetID: UUID, role: OpenClawRole) {
        Keychain.set(token ?? "", for: presetDeviceTokenAccount(presetID, role: role))
    }

    static func deletePresetTokens(for presetID: UUID) {
        Keychain.set("", for: presetGatewayTokenAccount(presetID))
        Keychain.set("", for: presetDeviceTokenAccount(presetID, role: .operator))
        Keychain.set("", for: presetDeviceTokenAccount(presetID, role: .node))
    }

    static func loadOrCreatePrivateKeyData() -> Data {
        let encoded = Keychain.secret(for: devicePrivateKeyAccount)
        if !encoded.isEmpty,
           let data = Data(base64Encoded: encoded),
           data.count == 32,
           (try? Curve25519.Signing.PrivateKey(rawRepresentation: data)) != nil {
            return data
        }
        let generated = Curve25519.Signing.PrivateKey().rawRepresentation
        Keychain.set(generated.base64EncodedString(), for: devicePrivateKeyAccount)
        return generated
    }

    static func loadOrCreateLocalMCPToken() -> String {
        let existing = Keychain.secret(for: localMCPTokenAccount)
        if !existing.isEmpty {
            return existing
        }
        return rotateLocalMCPToken()
    }

    @discardableResult
    static func rotateLocalMCPToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        Keychain.set(token, for: localMCPTokenAccount)
        return token
    }
}

struct OpenClawDeviceIdentity: Sendable {
    let privateKeyRaw: Data
    let publicKeyRaw: Data
    let deviceID: String
    let publicKeyBase64URL: String

    init(privateKeyRaw: Data) throws {
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyRaw)
        let publicKey = privateKey.publicKey.rawRepresentation
        self.privateKeyRaw = privateKey.rawRepresentation
        self.publicKeyRaw = publicKey
        self.deviceID = Self.deriveDeviceID(fromPublicKey: publicKey)
        self.publicKeyBase64URL = Self.base64URLEncode(publicKey)
    }

    static func generate() -> OpenClawDeviceIdentity {
        let key = Curve25519.Signing.PrivateKey()
        return try! OpenClawDeviceIdentity(privateKeyRaw: key.rawRepresentation)
    }

    static func loadOrCreate() -> OpenClawDeviceIdentity {
        let raw = OpenClawSecretStore.loadOrCreatePrivateKeyData()
        if let existing = try? OpenClawDeviceIdentity(privateKeyRaw: raw) {
            return existing
        }
        let fresh = generate()
        return fresh
    }

    static func deriveDeviceID(fromPublicKey publicKey: Data) -> String {
        SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined()
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func normalizeMetadata(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func buildAuthPayloadV3(
        deviceID: String,
        clientID: String,
        clientMode: String,
        role: String,
        scopes: [String],
        signedAtMs: Int64,
        token: String,
        nonce: String,
        platform: String,
        deviceFamily: String
    ) -> String {
        [
            "v3",
            deviceID,
            clientID,
            clientMode,
            role,
            scopes.joined(separator: ","),
            String(signedAtMs),
            token,
            nonce,
            normalizeMetadata(platform),
            normalizeMetadata(deviceFamily)
        ].joined(separator: "|")
    }

    func signPayload(_ payload: String) throws -> String {
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyRaw)
        let signature = try privateKey.signature(for: Data(payload.utf8))
        return Self.base64URLEncode(signature)
    }

    func makeConnectDeviceObject(
        clientID: String,
        clientMode: String,
        role: String,
        scopes: [String],
        token: String,
        nonce: String,
        platform: String,
        deviceFamily: String,
        signedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> [String: OpenClawJSONValue] {
        let payload = Self.buildAuthPayloadV3(
            deviceID: deviceID,
            clientID: clientID,
            clientMode: clientMode,
            role: role,
            scopes: scopes,
            signedAtMs: signedAtMs,
            token: token,
            nonce: nonce,
            platform: platform,
            deviceFamily: deviceFamily
        )
        let signature = try signPayload(payload)
        return [
            "id": .string(deviceID),
            "publicKey": .string(publicKeyBase64URL),
            "signature": .string(signature),
            "signedAt": .int(signedAtMs),
            "nonce": .string(nonce)
        ]
    }

    @MainActor
    static func currentDeviceFamily() -> String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    static func defaultDisplayName() -> String {
        "PhotoForge iOS"
    }
}

// MARK: - Connection, Chat, Session & Context Models

enum OpenClawConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(serverVersion: String?, protocolVersion: Int)
    case pairingRequired(deviceID: String, message: String)
    case error(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var shortLabel: String {
        switch self {
        case .disconnected: return "Offline"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        case .pairingRequired: return "Approve Needed"
        case .error: return "Error"
        }
    }

    var detailMessage: String? {
        switch self {
        case .disconnected, .connecting:
            return nil
        case .connected(let serverVersion, let protocolVersion):
            if let serverVersion, !serverVersion.isEmpty {
                return "Server \(serverVersion) · Protocol v\(protocolVersion)"
            }
            return "Protocol v\(protocolVersion)"
        case .pairingRequired(_, let message):
            return message.isEmpty ? "Approve this device on your OpenClaw Gateway." : message
        case .error(let message):
            return message.isEmpty ? "Connection failed." : message
        }
    }
}

struct OpenClawSessionSummary: Identifiable, Equatable, Sendable {
    let key: String
    let label: String
    let agentID: String?
    let updatedAtMs: Int64?

    var id: String { key }
}

struct OpenClawAttachmentDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    let fileName: String
    let mimeType: String
    let jpegData: Data
    let width: Int
    let height: Int
    let note: String?

    init(
        id: UUID = UUID(),
        fileName: String,
        mimeType: String = "image/jpeg",
        jpegData: Data,
        width: Int,
        height: Int,
        note: String? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.jpegData = jpegData
        self.width = width
        self.height = height
        self.note = note
    }
}

struct OpenClawContextDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let summary: String
    let page: String
    let detail: [String: String]

    init(
        id: UUID = UUID(),
        title: String,
        summary: String,
        page: String = "PhotoForge",
        detail: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.page = page
        self.detail = detail
    }
}

struct OpenClawChatMessage: Identifiable, Equatable, Sendable {
    enum Role: String, Codable, Sendable {
        case user
        case assistant
        case system
    }

    let id: String
    let role: Role
    var text: String
    var timestamp: Date
    var runID: String?
    var isStreaming: Bool
    var attachmentNames: [String]
    var contextTitle: String?
    var errorMessage: String?

    init(
        id: String = UUID().uuidString,
        role: Role,
        text: String,
        timestamp: Date = Date(),
        runID: String? = nil,
        isStreaming: Bool = false,
        attachmentNames: [String] = [],
        contextTitle: String? = nil,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
        self.runID = runID
        self.isStreaming = isStreaming
        self.attachmentNames = attachmentNames
        self.contextTitle = contextTitle
        self.errorMessage = errorMessage
    }
}

enum OpenClawMessageFormatter {
    private static let closedTagPatterns: [NSRegularExpression] = {
        let tags = ["think", "thinking", "thought", "reasoning", "analysis"]
        return tags.compactMap { tag in
            try? NSRegularExpression(
                pattern: "<\\s*\(tag)\\b[^>]*>[\\s\\S]*?<\\s*/\\s*\(tag)\\s*>",
                options: [.caseInsensitive]
            )
        }
    }()

    private static let unclosedTagPatterns: [NSRegularExpression] = {
        let tags = ["think", "thinking", "thought", "reasoning", "analysis"]
        return tags.compactMap { tag in
            try? NSRegularExpression(
                pattern: "<\\s*\(tag)\\b[^>]*>[\\s\\S]*$",
                options: [.caseInsensitive]
            )
        }
    }()

    static func stripThinking(_ text: String) -> String {
        guard text.contains("<") else {
            return text
        }
        var result = text
        for regex in closedTagPatterns {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        for regex in unclosedTagPatterns {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        // Collapse 3+ consecutive newlines left behind after removing blocks.
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Approvals, Audit Log & MCP Payloads

struct OpenClawApprovalRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    let toolName: String
    let domain: OpenClawToolDomain
    let tier: OpenClawToolTier
    let source: OpenClawToolSource
    let summary: String
    let argumentsPreview: String
    let requestedAt: Date
    let expiresAt: Date
}

struct OpenClawAuditEntry: Identifiable, Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        case succeeded
        case deniedByPolicy
        case deniedByUser
        case timedOut
        case failed
    }

    let id: UUID
    let timestamp: Date
    let source: OpenClawToolSource
    let toolName: String
    let domain: OpenClawToolDomain
    let tier: OpenClawToolTier
    let outcome: Outcome
    let summary: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        source: OpenClawToolSource,
        toolName: String,
        domain: OpenClawToolDomain,
        tier: OpenClawToolTier,
        outcome: Outcome,
        summary: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.toolName = toolName
        self.domain = domain
        self.tier = tier
        self.outcome = outcome
        self.summary = summary
    }
}

enum OpenClawMCPContentBlock: Equatable, Sendable {
    case text(String)
    case image(base64Data: String, mimeType: String)

    var jsonValue: OpenClawJSONValue {
        switch self {
        case .text(let text):
            return .object([
                "type": .string("text"),
                "text": .string(text)
            ])
        case .image(let base64Data, let mimeType):
            return .object([
                "type": .string("image"),
                "data": .string(base64Data),
                "mimeType": .string(mimeType)
            ])
        }
    }
}

struct OpenClawMCPToolResult: Equatable, Sendable {
    let content: [OpenClawMCPContentBlock]
    let structuredContent: [String: OpenClawJSONValue]?
    let isError: Bool

    static func json(
        _ object: [String: OpenClawJSONValue],
        text: String? = nil,
        isError: Bool = false
    ) -> OpenClawMCPToolResult {
        let renderedText = text ?? OpenClawJSONValue.object(object).jsonString(pretty: false)
        return OpenClawMCPToolResult(
            content: [.text(renderedText)],
            structuredContent: isError ? nil : object,
            isError: isError
        )
    }

    static func text(_ message: String, isError: Bool = false) -> OpenClawMCPToolResult {
        OpenClawMCPToolResult(
            content: [.text(message)],
            structuredContent: nil,
            isError: isError
        )
    }

    static func error(_ message: String) -> OpenClawMCPToolResult {
        OpenClawMCPToolResult(
            content: [.text(message)],
            structuredContent: nil,
            isError: true
        )
    }

    var jsonValue: OpenClawJSONValue {
        var obj: [String: OpenClawJSONValue] = [
            "content": .array(content.map(\.jsonValue))
        ]
        if let structuredContent {
            obj["structuredContent"] = .object(structuredContent)
        }
        if isError {
            obj["isError"] = .bool(true)
        }
        return .object(obj)
    }
}

// MARK: - Gateway Policy

struct OpenClawGatewayPolicy: Equatable, Sendable {
    var maxPayloadBytes: Int = 25 * 1024 * 1024
    var maxBufferedBytes: Int = 50 * 1024 * 1024
    var tickIntervalMs: Int = 30_000
    var maxAttachmentBytes: Int = 20 * 1024 * 1024
    var maxImageBytes: Int = 10 * 1024 * 1024

    var effectiveSafeDecodedImageBytes: Int {
        // Account for ~4/3 base64 expansion plus JSON envelope overhead
        let payloadBudget = max(64_000, Int(Double(maxPayloadBytes) * 0.65))
        return min(maxImageBytes, payloadBudget)
    }
}
