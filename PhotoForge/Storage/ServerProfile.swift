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

    var subtitle: String {
        "\(kind.title) · \(host)\(port == kind.defaultPort ? "" : ":\(port)")"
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

    func upsert(_ profile: ServerProfile, password: String?) {
        if let password {
            Keychain.set(password, for: profile.id.uuidString)
        }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        persist()
        disconnect(profile.id)
    }

    func delete(_ profile: ServerProfile) {
        profiles.removeAll { $0.id == profile.id }
        Keychain.remove(account: profile.id.uuidString)
        disconnect(profile.id)
        persist()
    }

    func password(for profile: ServerProfile) -> String {
        Keychain.secret(for: profile.id.uuidString)
    }

    func disconnect(_ id: UUID) {
        if let provider = connections.removeValue(forKey: id) {
            Task { await provider.disconnect() }
        }
    }

    func provider(for profile: ServerProfile) -> RemoteProvider {
        if let existing = connections[profile.id] { return existing }
        let provider = RemoteProviderFactory.make(profile: profile, password: password(for: profile))
        connections[profile.id] = provider
        return provider
    }
}
