import Foundation
import Security

enum ServerKind: String, Codable, CaseIterable, Identifiable {
    case smb
    case ftp
    case sftp
    case webdav

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smb: return "SMB"
        case .ftp: return "FTP"
        case .sftp: return "SFTP"
        case .webdav: return "WebDAV"
        }
    }

    var symbol: String {
        switch self {
        case .smb: return "externaldrive.connected.to.line.below"
        case .ftp: return "arrow.up.arrow.down.square"
        case .sftp: return "lock.shield"
        case .webdav: return "globe"
        }
    }

    var defaultPort: Int {
        switch self {
        case .smb: return 445
        case .ftp: return 21
        case .sftp: return 22
        case .webdav: return 443
        }
    }

    var defaultPath: String {
        switch self {
        case .smb: return "/"
        case .ftp: return "/"
        case .sftp: return "/"
        case .webdav: return "/"
        }
    }
}

enum SFTPAuthMode: String, Codable, CaseIterable, Identifiable {
    case password
    case privateKey

    var id: String { rawValue }

    var title: String {
        switch self {
        case .password: return "Password"
        case .privateKey: return "SSH Key"
        }
    }
}

enum FTPTLSMode: String, Codable, CaseIterable, Identifiable {
    case none
    case explicitTLS
    case implicitTLS

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Plain FTP (Unencrypted)"
        case .explicitTLS: return "FTPS (Explicit AUTH TLS)"
        case .implicitTLS: return "FTPS (Implicit TLS)"
        }
    }

    var defaultPort: Int {
        switch self {
        case .none, .explicitTLS: return 21
        case .implicitTLS: return 990
        }
    }
}

struct ServerProfile: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var kind: ServerKind = .smb
    var host: String = ""
    var port: Int = 445
    var username: String = ""
    var basePath: String = "/"
    var useTLS: Bool = true
    var smbDomain: String = ""
    var sftpHostKey: String? = nil
    var sftpAuthMode: SFTPAuthMode = .password
    var ftpTLSMode: FTPTLSMode = .none

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case kind
        case host
        case port
        case username
        case basePath
        case useTLS
        case smbDomain
        case sftpHostKey
        case sftpAuthMode
        case ftpTLSMode
    }

    init(id: UUID = UUID(),
         name: String = "",
         kind: ServerKind = .smb,
         host: String = "",
         port: Int = 445,
         username: String = "",
         basePath: String = "/",
         useTLS: Bool = true,
         smbDomain: String = "",
         sftpHostKey: String? = nil,
         sftpAuthMode: SFTPAuthMode = .password,
         ftpTLSMode: FTPTLSMode = .none) {
        self.id = id
        self.name = name
        self.kind = kind
        self.host = host
        self.port = port
        self.username = username
        self.basePath = basePath
        self.useTLS = useTLS
        self.smbDomain = smbDomain
        self.sftpHostKey = sftpHostKey
        self.sftpAuthMode = sftpAuthMode
        self.ftpTLSMode = ftpTLSMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try container.decodeIfPresent(ServerKind.self, forKey: .kind) ?? .smb
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? kind.defaultPort
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        basePath = try container.decodeIfPresent(String.self, forKey: .basePath) ?? "/"
        useTLS = try container.decodeIfPresent(Bool.self, forKey: .useTLS) ?? true
        smbDomain = try container.decodeIfPresent(String.self, forKey: .smbDomain) ?? ""
        sftpHostKey = try container.decodeIfPresent(String.self, forKey: .sftpHostKey)
        sftpAuthMode = try container.decodeIfPresent(SFTPAuthMode.self, forKey: .sftpAuthMode) ?? .password
        ftpTLSMode = try container.decodeIfPresent(FTPTLSMode.self, forKey: .ftpTLSMode) ?? .none
    }

    var subtitle: String {
        let protocolLabel = (kind == .ftp && ftpTLSMode != .none) ? "FTPS" : kind.title
        let defaultPortForMode = (kind == .ftp) ? ftpTLSMode.defaultPort : kind.defaultPort
        return "\(protocolLabel) · \(host)\(port == defaultPortForMode ? "" : ":\(port)")"
    }

    var displayName: String { name.isEmpty ? host : name }
}

enum Keychain {
    private static let service = "com.tapelessbus.photoforge.servers"

    static func set(_ secret: String, for account: String) {
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !secret.isEmpty else { return }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }

    static func secret(for account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    static func remove(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class ServerStore: ObservableObject {
    static let shared = ServerStore()

    @Published private(set) var profiles: [ServerProfile] = []

    private let defaultsKey = "photoforge.servers"
    private var connections: [UUID: RemoteProvider] = [:]

    init() {
        load()
    }

    func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return }
        profiles = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private static func sshKeyAccount(for id: UUID) -> String {
        "\(id.uuidString).sshKey"
    }

    func upsert(_ profile: ServerProfile, password: String?, sshPrivateKey: String? = nil) {
        if let password {
            Keychain.set(password, for: profile.id.uuidString)
        }
        if let sshPrivateKey {
            Keychain.set(sshPrivateKey, for: Self.sshKeyAccount(for: profile.id))
        }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        persist()
        disconnect(profile.id)
        CatalogSyncEngine.shared.recordLocalChange(entityKind: .serverProfile, entityKey: profile.id.uuidString)
    }

    /// Merges server profiles from an app backup snapshot without reading or modifying Keychain secrets.
    @discardableResult
    func mergeImportedProfiles(_ incoming: [ServerProfile]) -> Int {
        var changed = 0
        for profile in incoming {
            if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
                if profiles[index] != profile {
                    profiles[index] = profile
                    disconnect(profile.id)
                    changed += 1
                }
            } else {
                profiles.append(profile)
                changed += 1
            }
        }
        if changed > 0 {
            persist()
        }
        return changed
    }

    func delete(_ profile: ServerProfile) {
        profiles.removeAll { $0.id == profile.id }
        Keychain.remove(account: profile.id.uuidString)
        Keychain.remove(account: Self.sshKeyAccount(for: profile.id))
        disconnect(profile.id)
        persist()
        CatalogSyncEngine.shared.recordLocalChange(entityKind: .serverProfile, entityKey: profile.id.uuidString, isDelete: true)
    }

    func password(for profile: ServerProfile) -> String {
        Keychain.secret(for: profile.id.uuidString)
    }

    func sshPrivateKey(for profile: ServerProfile) -> String {
        Keychain.secret(for: Self.sshKeyAccount(for: profile.id))
    }

    func disconnect(_ id: UUID) {
        if let provider = connections.removeValue(forKey: id) {
            Task { await provider.disconnect() }
        }
    }

    func disconnectIdleConnections() {
        guard !connections.isEmpty else { return }
        let providers = Array(connections.values)
        connections.removeAll()
        for provider in providers {
            Task { await provider.disconnect() }
        }
    }

    func provider(for profile: ServerProfile) -> RemoteProvider {
        if let existing = connections[profile.id] { return existing }
        let provider = RemoteProviderFactory.make(
            profile: profile,
            password: password(for: profile),
            sshPrivateKey: sshPrivateKey(for: profile)
        )
        connections[profile.id] = provider
        return provider
    }
}
