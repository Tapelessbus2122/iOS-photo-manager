import CryptoKit
import Darwin
import Foundation
import Security
#if canImport(UIKit)
import UIKit
#endif

struct FTPServerConfig: Equatable, Codable, Sendable {
    var port: UInt16 = 2121
    var username: String = FTPServerConfig.defaultDeviceUsername()
    var password: String = FTPServerConfig.generateRandomPassword()
    var allowAnonymous: Bool = false
    var useFTPS: Bool = false

    static func defaultDeviceUsername() -> String {
        #if canImport(UIKit)
        if Thread.isMainThread {
            return sanitizedUsername(from: MainActor.assumeIsolated { UIDevice.current.name })
        }
        #endif
        let host = ProcessInfo.processInfo.hostName
            .replacingOccurrences(of: ".local", with: "", options: [.caseInsensitive, .anchored, .backwards])
        return sanitizedUsername(from: host)
    }

    static func sanitizedUsername(from rawName: String) -> String {
        let stripped = rawName
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        var result = ""
        var lastWasDash = false
        for scalar in stripped.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "." {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
        }
        while result.hasSuffix("-") {
            result.removeLast()
        }
        let trimmed = String(result.prefix(32))
        return trimmed.isEmpty ? "PhotoForge" : trimmed
    }

    static func generateRandomPassword(length: Int = 8) -> String {
        let chars = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
        return String((0..<max(4, length)).compactMap { _ in chars.randomElement() })
    }
}

enum FTPCommand: Equatable, Sendable {
    case user(String)
    case pass(String)
    case syst
    case feat
    case type(String)
    case opts(String)
    case pwd
    case cwd(String)
    case cdup
    case mkd(String)
    case pasv
    case epsv
    case size(String)
    case stor(String)
    case appe(String)
    case rest(Int64)
    case rnfr(String)
    case rnto(String)
    case dele(String)
    case noop
    case quit
    case auth(String)
    case pbsz(String)
    case prot(String)
    case list(String?)
    case nlst(String?)
    case unknown(String, String)
}

enum FTPCommandParser {
    static func parse(line: String) -> FTPCommand? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        let verb = String(parts[0]).trimmingCharacters(in: .whitespaces).uppercased()
        let arg = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        switch verb {
        case "USER": return .user(arg)
        case "PASS": return .pass(arg)
        case "SYST": return .syst
        case "FEAT": return .feat
        case "TYPE": return .type(arg)
        case "OPTS": return .opts(arg)
        case "PWD", "XPWD": return .pwd
        case "CWD", "XCWD": return .cwd(arg)
        case "CDUP", "XCUP": return .cdup
        case "MKD", "XMKD": return .mkd(arg)
        case "PASV": return .pasv
        case "EPSV": return .epsv
        case "SIZE": return .size(arg)
        case "STOR": return .stor(arg)
        case "APPE": return .appe(arg)
        case "REST": return .rest(Int64(arg.trimmingCharacters(in: .whitespaces)) ?? 0)
        case "RNFR": return .rnfr(arg)
        case "RNTO": return .rnto(arg)
        case "DELE": return .dele(arg)
        case "NOOP": return .noop
        case "QUIT": return .quit
        case "AUTH": return .auth(arg.uppercased())
        case "PBSZ": return .pbsz(arg)
        case "PROT": return .prot(arg.uppercased())
        case "LIST": return .list(arg.isEmpty ? nil : arg)
        case "NLST": return .nlst(arg.isEmpty ? nil : arg)
        default: return .unknown(verb, arg)
        }
    }
}

struct FTPSessionState: Sendable {
    var pendingUsername: String = ""
    var isAuthenticated: Bool = false
    var currentVirtualDirectory: String = "/"
    var transferType: String = "I"
    var restartOffset: Int64 = 0
    var renameFromRelativePath: String? = nil
    var tlsUpgraded: Bool = false
    var protectionLevel: String = "C"

    func resolveVirtualPath(_ rawPath: String) -> String {
        let cleaned = rawPath.replacingOccurrences(of: "\\", with: "/")
        let baseComponents: [String]
        if cleaned.hasPrefix("/") {
            baseComponents = []
        } else {
            baseComponents = currentVirtualDirectory
                .split(separator: "/")
                .map(String.init)
        }

        var stack = baseComponents
        for part in cleaned.split(separator: "/") {
            let segment = String(part)
            if segment.isEmpty || segment == "." {
                continue
            } else if segment == ".." {
                if !stack.isEmpty {
                    stack.removeLast()
                }
            } else {
                stack.append(segment)
            }
        }
        return "/" + stack.joined(separator: "/")
    }

    func safeLocalURL(for rawPath: String, rootDirectory: URL) throws -> URL {
        let rootStd = rootDirectory.standardizedFileURL
        let virtual = resolveVirtualPath(rawPath)
        let relative = virtual.hasPrefix("/") ? String(virtual.dropFirst()) : virtual

        let resolved: URL
        if relative.isEmpty {
            resolved = rootStd
        } else {
            resolved = rootStd.appendingPathComponent(relative).standardizedFileURL
        }

        let rootPath = rootStd.path
        let candidatePath = resolved.path
        guard candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") else {
            throw RemoteError.protocolError("550 Access denied outside ingest folder.")
        }
        return resolved
    }

    static func formatPASVResponse(ipAddress: String, port: UInt16) -> String {
        let octets = ipAddress.split(separator: ".").map(String.init)
        let ipPart: String
        if octets.count == 4, octets.allSatisfy({ Int($0) != nil }) {
            ipPart = octets.joined(separator: ",")
        } else {
            ipPart = "127,0,0,1"
        }
        let p1 = port / 256
        let p2 = port % 256
        return "227 Entering Passive Mode (\(ipPart),\(p1),\(p2))."
    }

    static func formatEPSVResponse(port: UInt16) -> String {
        "229 Entering Extended Passive Mode (|||\(port)|)."
    }
}

struct LocalNetworkInterfaceInfo: Equatable, Identifiable, Sendable {
    let interfaceName: String
    let ipAddress: String
    let isHotspot: Bool

    var id: String { "\(interfaceName)-\(ipAddress)" }

    var label: String {
        isHotspot ? "Personal Hotspot (\(interfaceName))" : "Wi-Fi / LAN (\(interfaceName))"
    }
}

enum LocalIPAddressResolver {
    static func allIPv4Interfaces() -> [LocalNetworkInterfaceInfo] {
        var interfaces: [LocalNetworkInterfaceInfo] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return []
        }
        defer { freeifaddrs(ifaddr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = ptr.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let name = String(cString: ptr.pointee.ifa_name)
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard status == 0 else { continue }
            let ip = String(cString: hostname)
            guard !ip.isEmpty, !ip.hasPrefix("169.254.") else { continue }

            let isHotspot = name.hasPrefix("bridge")
            interfaces.append(LocalNetworkInterfaceInfo(
                interfaceName: name,
                ipAddress: ip,
                isHotspot: isHotspot
            ))
        }

        return interfaces.sorted { lhs, rhs in
            if lhs.isHotspot != rhs.isHotspot { return lhs.isHotspot }
            if lhs.interfaceName == "en0", rhs.interfaceName != "en0" { return true }
            if rhs.interfaceName == "en0", lhs.interfaceName != "en0" { return false }
            return lhs.interfaceName < rhs.interfaceName
        }
    }

    static func preferredIPv4Address() -> LocalNetworkInterfaceInfo? {
        allIPv4Interfaces().first
    }
}

enum FTPSIdentityManager {
    private static let keyTag = "com.tapelessbus.photoforge.ftps.identity.key"
    private static let certLabel = "PhotoForge Local FTPS"
    private static let certFileName = "photoforge-ftps-cert.der"

    private static var certStorageURL: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("FTPS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(certFileName)
    }

    static func loadOrCreateIdentity() throws -> (secIdentity: SecIdentity, certificateDER: Data, pemString: String) {
        if let existingCert = try? Data(contentsOf: certStorageURL),
           let existingSecCert = SecCertificateCreateWithData(nil, existingCert as CFData),
           let identity = findIdentity(matching: existingSecCert) {
            return (identity, existingCert, pemEncode(certificateDER: existingCert))
        }

        // Generate fresh P-256 signing key & self-signed X.509 v3 certificate
        let privateKey = P256.Signing.PrivateKey()
        let certDER = try buildSelfSignedCertificateDER(privateKey: privateKey)

        guard let secCert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw RemoteError.protocolError("Could not build valid X.509 certificate for FTPS.")
        }

        let x963Data = privateKey.x963Representation as CFData
        let keyAttrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits as String: 256
        ]
        var cfError: Unmanaged<CFError>?
        guard let secPrivateKey = SecKeyCreateWithData(x963Data, keyAttrs as CFDictionary, &cfError) else {
            let desc = cfError?.takeRetainedValue().localizedDescription ?? "Unknown SecKey error"
            throw RemoteError.protocolError("FTPS key generation failed: \(desc)")
        }

        // Store key & cert in Keychain so SecIdentity query matches
        let tagData = Data(keyTag.utf8)
        SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tagData] as CFDictionary)
        SecItemDelete([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: certLabel] as CFDictionary)

        let addKeyQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecValueRef as String: secPrivateKey,
            kSecAttrApplicationTag as String: tagData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let keyStatus = SecItemAdd(addKeyQuery as CFDictionary, nil)
        guard keyStatus == errSecSuccess || keyStatus == errSecDuplicateItem else {
            throw RemoteError.protocolError("Could not save FTPS key to Keychain (\(keyStatus)).")
        }

        let addCertQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: secCert,
            kSecAttrLabel as String: certLabel
        ]
        let certStatus = SecItemAdd(addCertQuery as CFDictionary, nil)
        guard certStatus == errSecSuccess || certStatus == errSecDuplicateItem else {
            throw RemoteError.protocolError("Could not save FTPS certificate to Keychain (\(certStatus)).")
        }

        try certDER.write(to: certStorageURL, options: .atomic)

        guard let identity = findIdentity(matching: secCert) else {
            throw RemoteError.protocolError("Keychain could not pair the FTPS certificate and private key.")
        }
        return (identity, certDER, pemEncode(certificateDER: certDER))
    }

    static func exportPEMFile() throws -> URL {
        let (_, _, pem) = try loadOrCreateIdentity()
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-FTPS-Certificate.pem")
        try pem.data(using: .utf8)?.write(to: outURL, options: .atomic)
        return outURL
    }

    static func pemEncode(certificateDER: Data) -> String {
        let base64 = certificateDER.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN CERTIFICATE-----\n\(base64)\n-----END CERTIFICATE-----\n"
    }

    private static func findIdentity(matching certificate: SecCertificate) -> SecIdentity? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let identities = result as? [SecIdentity] else {
            return nil
        }
        let targetDER = SecCertificateCopyData(certificate) as Data
        for identity in identities {
            var certRef: SecCertificate?
            if SecIdentityCopyCertificate(identity, &certRef) == errSecSuccess,
               let certRef,
               (SecCertificateCopyData(certRef) as Data) == targetDER {
                return identity
            }
        }
        return nil
    }

    // MARK: - Minimal ASN.1 DER Self-Signed X.509 v3 Certificate

    private static func buildSelfSignedCertificateDER(privateKey: P256.Signing.PrivateKey) throws -> Data {
        let versionExplicit = derExplicitTag(0, content: derInteger([0x02])) // v3 = 2
        var serialBytes = [UInt8](repeating: 0, count: 8)
        for idx in 0..<8 { serialBytes[idx] = UInt8.random(in: 1...254) }
        serialBytes[0] &= 0x7F
        let serial = derInteger(serialBytes)

        // ecdsa-with-SHA256 OID: 1.2.840.10045.4.3.2
        let sigAlgOID = derOID([1, 2, 840, 10045, 4, 3, 2])
        let sigAlgSeq = derSequence(sigAlgOID)

        // Issuer / Subject CN = PhotoForge Local FTPS
        let cnOID = derOID([2, 5, 4, 3])
        let cnValue = derUTF8String("PhotoForge Local FTPS")
        let attrTypeAndValue = derSequence(cnOID + cnValue)
        let rdn = derSet(attrTypeAndValue)
        let name = derSequence(rdn)

        let now = Date().addingTimeInterval(-3600)
        let expiry = Date().addingTimeInterval(820 * 86400)
        let validity = derSequence(derUTCTime(now) + derUTCTime(expiry))

        // Apple CryptoKit provides valid X.509 SubjectPublicKeyInfo directly
        let spki = privateKey.publicKey.derRepresentation

        // Basic Constraints CA:TRUE + Extended Key Usage serverAuth (optional v3 extensions)
        let bcOID = derOID([2, 5, 29, 19])
        let bcValue = derOctetString(derSequence(Data([0x01, 0x01, 0xFF])))
        let bcExt = derSequence(bcOID + Data([0x01, 0x01, 0xFF]) + bcValue)
        let extensions = derExplicitTag(3, content: derSequence(bcExt))

        let tbsBody = versionExplicit + serial + sigAlgSeq + name + validity + name + spki + extensions
        let tbsCertificate = derSequence(tbsBody)

        let signature = try privateKey.signature(for: tbsCertificate)
        let sigDER = signature.derRepresentation
        var bitStringPayload = Data([0x00]) // 0 unused bits
        bitStringPayload.append(sigDER)
        let bitString = derTag(0x03, content: bitStringPayload)

        return derSequence(tbsCertificate + sigAlgSeq + bitString)
    }

    private static func derLength(_ count: Int) -> Data {
        if count < 0x80 {
            return Data([UInt8(count)])
        }
        var bytes: [UInt8] = []
        var val = count
        while val > 0 {
            bytes.insert(UInt8(val & 0xFF), at: 0)
            val >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    private static func derTag(_ tag: UInt8, content: Data) -> Data {
        var out = Data([tag])
        out.append(derLength(content.count))
        out.append(content)
        return out
    }

    private static func derExplicitTag(_ tagNumber: UInt8, content: Data) -> Data {
        derTag(0xA0 | (tagNumber & 0x1F), content: content)
    }

    private static func derSequence(_ content: Data) -> Data {
        derTag(0x30, content: content)
    }

    private static func derSet(_ content: Data) -> Data {
        derTag(0x31, content: content)
    }

    private static func derInteger(_ rawBytes: [UInt8]) -> Data {
        var bytes = rawBytes.isEmpty ? [0] : rawBytes
        if bytes[0] & 0x80 != 0 {
            bytes.insert(0x00, at: 0)
        }
        return derTag(0x02, content: Data(bytes))
    }

    private static func derOctetString(_ content: Data) -> Data {
        derTag(0x04, content: content)
    }

    private static func derUTF8String(_ text: String) -> Data {
        derTag(0x0C, content: Data(text.utf8))
    }

    private static func derUTCTime(_ date: Date) -> Data {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyMMddHHmmss'Z'"
        return derTag(0x17, content: Data(df.string(from: date).utf8))
    }

    private static func derOID(_ nodes: [UInt64]) -> Data {
        guard nodes.count >= 2 else { return Data() }
        var bytes: [UInt8] = [UInt8(nodes[0] * 40 + nodes[1])]
        for node in nodes.dropFirst(2) {
            var encoded: [UInt8] = []
            var val = node
            encoded.append(UInt8(val & 0x7F))
            val >>= 7
            while val > 0 {
                encoded.insert(UInt8((val & 0x7F) | 0x80), at: 0)
                val >>= 7
            }
            bytes.append(contentsOf: encoded)
        }
        return derTag(0x06, content: Data(bytes))
    }
}
