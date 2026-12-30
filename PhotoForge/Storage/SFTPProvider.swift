import Citadel
import CryptoKit
import Foundation
import NIO
import NIOSSH

extension NIOSSHError: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch type {
        case .keyExchangeNegotiationFailure:
            return "SSH algorithm negotiation failed. The SFTP server may require different or legacy SSH algorithms. Update the server’s SSH configuration or enable a compatible algorithm. (\(description))"
        case .unsupportedVersion:
            return "The server offered an unsupported SSH version. \(description)"
        case .invalidSSHMessage, .invalidPacketFormat, .protocolViolation:
            return "SSH protocol error. Check that the configured port is an SSH/SFTP service (usually port 22), not FTP or FTPS. \(description)"
        case .channelSetupRejected:
            return "The SSH server rejected the SFTP channel. \(description)"
        case .tcpShutdown:
            return "The SSH server closed the connection. \(description)"
        case .invalidUserAuthSignature:
            return "SSH private-key authentication failed. Check that the public key is authorized for this username. \(description)"
        default:
            // NIOSSHError is a struct, so Foundation's default bridge reports the
            // unhelpful "NIOSSHError error 1" for every failure. Its description
            // contains the actual error type and any server diagnostic details.
            return "SSH error: \(description)"
        }
    }
}

final class SFTPProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .sftp
    var supportsResumableUpload: Bool { true }

    private let profile: ServerProfile
    private let password: String
    private let sshPrivateKey: String
    private let operationLock = SFTPAsyncLock()
    private var sshClient: SSHClient?
    private var sftpClient: SFTPClient?
    private let allocator = ByteBufferAllocator()

    init(profile: ServerProfile, password: String, sshPrivateKey: String = "") {
        self.profile = profile
        self.password = password
        self.sshPrivateKey = sshPrivateKey
    }

    func connect() async throws {
        try await withExclusiveAccess {
            try await connectUnlocked()
        }
    }

    private func connectUnlocked() async throws {
        guard sshClient == nil else { return }
        let username = profile.username
        let authMethod: SSHAuthenticationMethod
        switch profile.sftpAuthMode {
        case .password:
            authMethod = .passwordBased(username: username, password: password)
        case .privateKey:
            authMethod = try SSHKeyUtility.authenticationMethod(
                username: username,
                privateKeyPEM: sshPrivateKey
            )
        }
        let hostKeyValidator = SSHHostKeyValidator.custom(
            SFTPHostKeyValidator(pinnedKey: profile.sftpHostKey)
        )
        let settings = SSHClientSettings(
            host: profile.host,
            port: profile.port,
            authenticationMethod: { authMethod },
            hostKeyValidator: hostKeyValidator
        )
        sshClient = try await SSHClient.connect(to: settings)
    }

    func disconnect() async {
        try? await withExclusiveAccess {
            if let sftpClient {
                try? await sftpClient.close()
                self.sftpClient = nil
            }
            if let sshClient {
                try? await sshClient.close()
                self.sshClient = nil
            }
        }
    }

    private func withExclusiveAccess<T>(_ operation: () async throws -> T) async throws -> T {
        await operationLock.acquire()
        do {
            let result = try await operation()
            await operationLock.release()
            return result
        } catch {
            await operationLock.release()
            throw error
        }
    }

    private func withSFTP<T: Sendable>(
        _ operation: @escaping @Sendable (SFTPClient) async throws -> T
    ) async throws -> T {
        try await withExclusiveAccess {
            try await connectUnlocked()
            guard let activeSSH = sshClient else {
                throw RemoteError.connection("SSH session is unavailable")
            }

            let activeSFTP: SFTPClient
            if let existing = sftpClient, existing.isActive {
                activeSFTP = existing
            } else {
                if let stale = sftpClient {
                    sftpClient = nil
                    try? await stale.close()
                }
                do {
                    let opened = try await activeSSH.openSFTP()
                    sftpClient = opened
                    activeSFTP = opened
                } catch {
                    try? await activeSSH.close()
                    sshClient = nil
                    try await connectUnlocked()
                    guard let refreshedSSH = sshClient else {
                        throw RemoteError.connection("SSH session is unavailable")
                    }
                    let opened = try await refreshedSSH.openSFTP()
                    sftpClient = opened
                    activeSFTP = opened
                }
            }

            do {
                return try await operation(activeSFTP)
            } catch {
                if !activeSFTP.isActive {
                    sftpClient = nil
                    try? await activeSFTP.close()
                }
                throw error
            }
        }
    }

    func list(path: String) async throws -> [RemoteItem] {
        try await withSFTP { sftp in
            let listings = try await sftp.listDirectory(atPath: path)
            return listings.flatMap(\.components)
                .filter { entry in
                    let name = entry.filename
                    return name != "." && name != ".." && !name.isEmpty
                }
                .map { entry in
                    let name = entry.filename
                    let isDirectory: Bool
                    if let mode = entry.attributes.permissions {
                        isDirectory = (mode & 0o170000) == 0o040000
                    } else {
                        isDirectory = entry.longname.hasPrefix("d")
                    }
                    let size = entry.attributes.size.map { Int64(clamping: $0) } ?? 0
                    return RemoteItem(
                        name: name,
                        path: RemotePath.join(path, name),
                        isDirectory: isDirectory,
                        size: isDirectory ? 0 : size,
                        modified: entry.attributes.accessModificationTime?.modificationTime
                    )
                }
                .sorted { lhs, rhs in
                    if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
        }
    }

    func download(path: String, to localURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withSFTP { sftp in
            let throttle = ProgressThrottle()
            let attributes = try await sftp.getAttributes(at: path)
            let total = attributes.size
            let remoteFile = try await sftp.openFile(filePath: path, flags: .read)
            do {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: localURL.path, isDirectory: &isDirectory) {
                    guard !isDirectory.boolValue else {
                        throw RemoteError.protocolError("download destination is a directory")
                    }
                    try FileManager.default.removeItem(at: localURL)
                }
                guard FileManager.default.createFile(atPath: localURL.path, contents: nil) else {
                    throw RemoteError.connection("could not create local file")
                }
                let localFile = try FileHandle(forWritingTo: localURL)
                do {
                    var offset: UInt64 = 0
                    var reachedEOF = false
                    if let total, total > 32_000 {
                        let chunkSize: UInt32 = 32_000
                        let maxInFlight = 6
                        let flushThreshold = 512 * 1024
                        var nextRequestOffset: UInt64 = 0
                        var nextRequestIndex = 0
                        var nextWriteIndex = 0
                        var pendingChunks: [Int: (UInt32, Data)] = [:]
                        var writeBuffer = Data()
                        writeBuffer.reserveCapacity(flushThreshold)
                        var usePipelining = true

                        try await withThrowingTaskGroup(of: (Int, UInt32, Data).self) { group in
                            func enqueueMore() {
                                while usePipelining && (nextRequestIndex - nextWriteIndex) < maxInFlight && nextRequestOffset < total {
                                    let reqIndex = nextRequestIndex
                                    let reqOffset = nextRequestOffset
                                    let reqLen = UInt32(min(UInt64(chunkSize), total - reqOffset))
                                    nextRequestIndex += 1
                                    nextRequestOffset += UInt64(reqLen)
                                    group.addTask {
                                        let buffer = try await remoteFile.read(from: reqOffset, length: reqLen)
                                        return (reqIndex, reqLen, Data(buffer.readableBytesView))
                                    }
                                }
                            }

                            enqueueMore()
                            while let item = try await group.next() {
                                pendingChunks[item.0] = (item.1, item.2)
                                while let ready = pendingChunks.removeValue(forKey: nextWriteIndex) {
                                    let (reqLen, chunk) = ready
                                    nextWriteIndex += 1
                                    if chunk.isEmpty {
                                        reachedEOF = true
                                        usePipelining = false
                                        group.cancelAll()
                                        break
                                    }
                                    writeBuffer.append(chunk)
                                    offset += UInt64(chunk.count)
                                    if writeBuffer.count >= flushThreshold {
                                        try localFile.write(contentsOf: writeBuffer)
                                        writeBuffer.removeAll(keepingCapacity: true)
                                    }
                                    let fraction = min(1, Double(offset) / Double(total))
                                    if throttle.shouldEmit(fraction) {
                                        progress(fraction)
                                    }
                                    if chunk.count < Int(reqLen) {
                                        usePipelining = false
                                        group.cancelAll()
                                        break
                                    }
                                }
                                enqueueMore()
                            }
                        }
                        if !writeBuffer.isEmpty {
                            try localFile.write(contentsOf: writeBuffer)
                        }
                    }

                    if !reachedEOF {
                        while true {
                            let buffer = try await remoteFile.read(from: offset, length: 1 << 16)
                            let chunk = Data(buffer.readableBytesView)
                            guard !chunk.isEmpty else { break }
                            try localFile.write(contentsOf: chunk)
                            offset += UInt64(chunk.count)
                            if let total, total > 0 {
                                let fraction = min(1, Double(offset) / Double(total))
                                if throttle.shouldEmit(fraction) {
                                    progress(fraction)
                                }
                            }
                        }
                    }
                    try localFile.close()
                } catch {
                    try? localFile.close()
                    throw error
                }
                try await remoteFile.close()
            } catch {
                try? await remoteFile.close()
                throw error
            }
            progress(1)
        }
    }

    func fileSize(at path: String) async throws -> Int64? {
        try await withSFTP { sftp in
            guard let attributes = try? await sftp.getAttributes(at: path),
                  let size = attributes.size else {
                return nil
            }
            return Int64(clamping: size)
        }
    }

    func downloadRange(path: String, offset: Int64, length: Int) async throws -> Data {
        guard length > 0, offset >= 0 else { return Data() }
        return try await withSFTP { sftp in
            let remoteFile = try await sftp.openFile(filePath: path, flags: .read)
            do {
                var result = Data()
                result.reserveCapacity(length)
                var currentOffset = UInt64(offset)
                var remaining = length
                while remaining > 0 {
                    let requestLength = UInt32(min(remaining, 1 << 16))
                    let buffer = try await remoteFile.read(from: currentOffset, length: requestLength)
                    let chunk = Data(buffer.readableBytesView)
                    guard !chunk.isEmpty else { break }
                    result.append(chunk)
                    currentOffset += UInt64(chunk.count)
                    remaining -= chunk.count
                }
                try await remoteFile.close()
                return result
            } catch {
                try? await remoteFile.close()
                throw error
            }
        }
    }

    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await uploadResuming(localURL: localURL, to: path, offset: 0, progress: progress)
    }

    func uploadResuming(localURL: URL, to path: String, offset: Int64, progress: @escaping @Sendable (Double) -> Void) async throws {
        let allocator = self.allocator
        try await withSFTP { sftp in
            let throttle = ProgressThrottle()
            let attributes = try FileManager.default.attributesOfItem(atPath: localURL.path)
            let total = max(0, (attributes[.size] as? NSNumber)?.int64Value ?? 0)
            let startOffset = max(0, offset)
            let localFile = try FileHandle(forReadingFrom: localURL)
            do {
                try localFile.seek(toOffset: UInt64(startOffset))
                let flags: SFTPOpenFileFlags = startOffset > 0 ? [.write, .create] : [.write, .create, .truncate]
                let remoteFile = try await sftp.openFile(
                    filePath: path,
                    flags: flags
                )
                do {
                    let sliceSize = 32_000
                    let maxInFlight = 6
                    var readOffset = UInt64(startOffset)
                    var completedBytes = UInt64(startOffset)
                    var inFlight = 0
                    var reachedEOF = false

                    try await withThrowingTaskGroup(of: UInt64.self) { group in
                        func enqueueUpToLimit() throws {
                            while !reachedEOF && inFlight < maxInFlight {
                                let chunk = try localFile.read(upToCount: sliceSize) ?? Data()
                                if chunk.isEmpty {
                                    reachedEOF = true
                                    break
                                }
                                let writeOffset = readOffset
                                readOffset += UInt64(chunk.count)
                                let chunkLength = UInt64(chunk.count)
                                var buffer = allocator.buffer(capacity: chunk.count)
                                buffer.writeBytes(chunk)
                                inFlight += 1
                                group.addTask {
                                    try await remoteFile.write(buffer, at: writeOffset)
                                    return chunkLength
                                }
                            }
                        }

                        try enqueueUpToLimit()
                        while let finishedLength = try await group.next() {
                            inFlight -= 1
                            completedBytes += finishedLength
                            if total > 0 {
                                let fraction = min(1, Double(completedBytes) / Double(total))
                                if throttle.shouldEmit(fraction) {
                                    progress(fraction)
                                }
                            }
                            try enqueueUpToLimit()
                        }
                    }
                    try await remoteFile.close()
                } catch {
                    try? await remoteFile.close()
                    throw error
                }
                try localFile.close()
            } catch {
                try? localFile.close()
                throw error
            }
            progress(1)
        }
    }

    func createDirectory(path: String) async throws {
        try await withSFTP { sftp in
            try await sftp.createDirectory(atPath: path)
        }
    }

    func remove(path: String, isDirectory: Bool) async throws {
        try await withSFTP { sftp in
            if isDirectory {
                try await sftp.rmdir(at: path)
            } else {
                try await sftp.remove(at: path)
            }
        }
    }

    func move(from: String, to: String) async throws {
        try await rename(from: from, to: to)
    }

    func rename(from: String, to: String) async throws {
        try await withSFTP { sftp in
            try await sftp.rename(at: from, to: to)
        }
    }
}

struct SFTPHostKeyChallenge: LocalizedError {
    let openSSHKey: String
    let fingerprint: String
    let previousFingerprint: String?

    var errorDescription: String? {
        previousFingerprint == nil
            ? "The SFTP server's SSH host key is not trusted yet."
            : "The SFTP server's SSH host key has changed."
    }

    init(openSSHKey: String, previousKey: String?) {
        self.openSSHKey = openSSHKey
        self.fingerprint = Self.fingerprint(for: openSSHKey)
        self.previousFingerprint = previousKey.map(Self.fingerprint(for:))
    }

    private static func fingerprint(for openSSHKey: String) -> String {
        let components = openSSHKey.split(separator: " ")
        guard components.count >= 2,
              let keyData = Data(base64Encoded: String(components[1])) else {
            return "unavailable"
        }
        let digest = Data(SHA256.hash(data: keyData))
        let encoded = digest.base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:\(encoded)"
    }
}

private final class SFTPHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let pinnedKey: String?

    init(pinnedKey: String?) {
        self.pinnedKey = pinnedKey
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let observedKey = String(openSSHPublicKey: hostKey)
        if let pinnedKey,
           let trustedKey = try? NIOSSHPublicKey(openSSHPublicKey: pinnedKey),
           trustedKey == hostKey {
            validationCompletePromise.succeed(())
            return
        }
        validationCompletePromise.fail(
            SFTPHostKeyChallenge(openSSHKey: observedKey, previousKey: pinnedKey)
        )
    }
}

private actor SFTPAsyncLock {
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isLocked else {
            isLocked = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            isLocked = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

enum SSHKeyUtility {
    static func generateEd25519KeyPair(comment: String = "photoforge") -> (privateKeyPEM: String, publicKeyOpenSSH: String) {
        let key = Curve25519.Signing.PrivateKey()
        let suffix = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        var publicBlob = Data()
        appendSSHString("ssh-ed25519", to: &publicBlob)
        appendSSHData(key.publicKey.rawRepresentation, to: &publicBlob)
        let privateKeyPEM = makeOpenSSHPrivateKeyPEM(for: key, publicBlob: publicBlob, comment: suffix)
        let publicKey = suffix.isEmpty
            ? "ssh-ed25519 \(publicBlob.base64EncodedString())"
            : "ssh-ed25519 \(publicBlob.base64EncodedString()) \(suffix)"
        return (privateKeyPEM, publicKey)
    }

    private static func makeOpenSSHPrivateKeyPEM(for key: Curve25519.Signing.PrivateKey,
                                                 publicBlob: Data,
                                                 comment: String) -> String {
        var container = Data("openssh-key-v1\0".utf8)
        appendSSHString("none", to: &container)     // cipher
        appendSSHString("none", to: &container)     // kdf
        appendSSHData(Data(), to: &container)       // kdf options
        appendUInt32(1, to: &container)             // key count
        appendSSHData(publicBlob, to: &container)   // public key blob

        var privateSection = Data()
        let check = UInt32.random(in: UInt32.min...UInt32.max)
        appendUInt32(check, to: &privateSection)
        appendUInt32(check, to: &privateSection)
        appendSSHString("ssh-ed25519", to: &privateSection)
        appendSSHData(key.publicKey.rawRepresentation, to: &privateSection)
        appendSSHData(key.rawRepresentation + key.publicKey.rawRepresentation, to: &privateSection)
        appendSSHString(comment, to: &privateSection)

        var pad: UInt8 = 1
        while privateSection.count % 8 != 0 {
            privateSection.append(pad)
            pad &+= 1
        }
        appendSSHData(privateSection, to: &container)

        let base64 = container.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN OPENSSH PRIVATE KEY-----\n\(base64)\n-----END OPENSSH PRIVATE KEY-----\n"
    }

    private static func appendUInt32(_ value: UInt32, to buffer: inout Data) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { buffer.append(contentsOf: $0) }
    }

    static func publicKeyOpenSSH(fromPrivateKeyPEM pem: String) -> String? {
        let trimmed = pem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.contains("BEGIN OPENSSH PRIVATE KEY") {
            guard let parsed = try? parseOpenSSHContainer(trimmed) else { return nil }
            var reader = SSHWireReader(data: parsed.publicKeyBlob)
            guard let keyType = try? reader.readString() else { return nil }
            let base64 = parsed.publicKeyBlob.base64EncodedString()
            return parsed.comment.isEmpty ? "\(keyType) \(base64)" : "\(keyType) \(base64) \(parsed.comment)"
        }

        if let p256 = try? P256.Signing.PrivateKey(pemRepresentation: trimmed) {
            return ecdsaPublicKeyString(keyType: "ecdsa-sha2-nistp256", curveName: "nistp256", x963: p256.publicKey.x963Representation)
        }
        if let p384 = try? P384.Signing.PrivateKey(pemRepresentation: trimmed) {
            return ecdsaPublicKeyString(keyType: "ecdsa-sha2-nistp384", curveName: "nistp384", x963: p384.publicKey.x963Representation)
        }
        if let p521 = try? P521.Signing.PrivateKey(pemRepresentation: trimmed) {
            return ecdsaPublicKeyString(keyType: "ecdsa-sha2-nistp521", curveName: "nistp521", x963: p521.publicKey.x963Representation)
        }
        return nil
    }

    static func authenticationMethod(username: String, privateKeyPEM: String) throws -> SSHAuthenticationMethod {
        let trimmed = privateKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw RemoteError.connection("Import or generate an SSH private key before connecting.")
        }

        if trimmed.contains("BEGIN OPENSSH PRIVATE KEY") {
            let parsed = try parseOpenSSHContainer(trimmed)
            switch parsed.keyType {
            case "ssh-ed25519":
                var reader = parsed.privateReader
                _ = try reader.readData() // public key
                let privatePayload = try reader.readData()
                guard privatePayload.count >= 32 else {
                    throw RemoteError.connection("The OpenSSH Ed25519 private key is malformed.")
                }
                let key = try Curve25519.Signing.PrivateKey(rawRepresentation: privatePayload.prefix(32))
                return .ed25519(username: username, privateKey: key)

            case "ecdsa-sha2-nistp256":
                var reader = parsed.privateReader
                _ = try reader.readString() // curve name
                _ = try reader.readData()   // public point
                let scalar = try fixedWidthScalar(from: try reader.readData(), byteCount: 32)
                let key = try P256.Signing.PrivateKey(rawRepresentation: scalar)
                return .p256(username: username, privateKey: key)

            case "ecdsa-sha2-nistp384":
                var reader = parsed.privateReader
                _ = try reader.readString()
                _ = try reader.readData()
                let scalar = try fixedWidthScalar(from: try reader.readData(), byteCount: 48)
                let key = try P384.Signing.PrivateKey(rawRepresentation: scalar)
                return .p384(username: username, privateKey: key)

            case "ecdsa-sha2-nistp521":
                var reader = parsed.privateReader
                _ = try reader.readString()
                _ = try reader.readData()
                let scalar = try fixedWidthScalar(from: try reader.readData(), byteCount: 66)
                let key = try P521.Signing.PrivateKey(rawRepresentation: scalar)
                return .p521(username: username, privateKey: key)

            default:
                throw RemoteError.connection("Unsupported SSH key type “\(parsed.keyType)”. Use an Ed25519 or ECDSA (P-256/P-384/P-521) key.")
            }
        }

        if let p256 = try? P256.Signing.PrivateKey(pemRepresentation: trimmed) {
            return .p256(username: username, privateKey: p256)
        }
        if let p384 = try? P384.Signing.PrivateKey(pemRepresentation: trimmed) {
            return .p384(username: username, privateKey: p384)
        }
        if let p521 = try? P521.Signing.PrivateKey(pemRepresentation: trimmed) {
            return .p521(username: username, privateKey: p521)
        }

        throw RemoteError.connection("Could not read SSH private key. Use an unencrypted OpenSSH Ed25519 or ECDSA key, or generate one in PhotoForge.")
    }

    private struct ParsedOpenSSHKey {
        let publicKeyBlob: Data
        let keyType: String
        let privateReader: SSHWireReader
        let comment: String
    }

    private static func parseOpenSSHContainer(_ pem: String) throws -> ParsedOpenSSHKey {
        let beginMarker = "-----BEGIN OPENSSH PRIVATE KEY-----"
        let endMarker = "-----END OPENSSH PRIVATE KEY-----"
        guard let startRange = pem.range(of: beginMarker),
              let endRange = pem.range(of: endMarker),
              startRange.upperBound <= endRange.lowerBound else {
            throw RemoteError.connection("Invalid OpenSSH private key header.")
        }
        let body = pem[startRange.upperBound..<endRange.lowerBound]
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard let rawData = Data(base64Encoded: body) else {
            throw RemoteError.connection("Invalid base64 payload in SSH private key.")
        }

        let magic = Data("openssh-key-v1\0".utf8)
        guard rawData.starts(with: magic) else {
            throw RemoteError.connection("Unrecognized OpenSSH private key header.")
        }

        var container = SSHWireReader(data: rawData.dropFirst(magic.count))
        let cipherName = try container.readString()
        _ = try container.readString() // kdfName
        _ = try container.readData()   // kdfOptions
        guard cipherName == "none" else {
            throw RemoteError.connection("Encrypted SSH keys with a passphrase are not supported yet. Import an unencrypted OpenSSH Ed25519 or ECDSA key, or generate a new key in PhotoForge.")
        }
        let keyCount = try container.readUInt32()
        guard keyCount == 1 else {
            throw RemoteError.connection("Only single-key OpenSSH private key files are supported.")
        }

        let publicKeyBlob = try container.readData()
        let privateBlob = try container.readData()
        var privateReader = SSHWireReader(data: privateBlob)
        let check1 = try privateReader.readUInt32()
        let check2 = try privateReader.readUInt32()
        guard check1 == check2 else {
            throw RemoteError.connection("OpenSSH private key checksum mismatch.")
        }
        let keyType = try privateReader.readString()

        var comment = ""
        if keyType == "ssh-ed25519" {
            var copy = privateReader
            _ = try? copy.readData()
            _ = try? copy.readData()
            comment = (try? copy.readString()) ?? ""
        } else if keyType.hasPrefix("ecdsa-sha2-") {
            var copy = privateReader
            _ = try? copy.readString()
            _ = try? copy.readData()
            _ = try? copy.readData()
            comment = (try? copy.readString()) ?? ""
        }

        return ParsedOpenSSHKey(
            publicKeyBlob: publicKeyBlob,
            keyType: keyType,
            privateReader: privateReader,
            comment: comment
        )
    }

    private static func ecdsaPublicKeyString(keyType: String, curveName: String, x963: Data) -> String {
        var blob = Data()
        appendSSHString(keyType, to: &blob)
        appendSSHString(curveName, to: &blob)
        appendSSHData(x963, to: &blob)
        return "\(keyType) \(blob.base64EncodedString())"
    }

    private static func fixedWidthScalar(from mpint: Data, byteCount: Int) throws -> Data {
        var trimmed = mpint
        while trimmed.first == 0 && trimmed.count > byteCount {
            trimmed.removeFirst()
        }
        guard trimmed.count <= byteCount else {
            throw RemoteError.connection("ECDSA private key scalar length is invalid.")
        }
        if trimmed.count == byteCount {
            return trimmed
        }
        return Data(repeating: 0, count: byteCount - trimmed.count) + trimmed
    }

    private static func appendSSHString(_ value: String, to buffer: inout Data) {
        appendSSHData(Data(value.utf8), to: &buffer)
    }

    private static func appendSSHData(_ data: Data, to buffer: inout Data) {
        var length = UInt32(data.count).bigEndian
        withUnsafeBytes(of: &length) { buffer.append(contentsOf: $0) }
        buffer.append(data)
    }
}

private struct SSHWireReader {
    private let data: Data
    private var offset: Int

    init(data: Data) {
        self.data = Data(data)
        self.offset = 0
    }

    mutating func readUInt32() throws -> UInt32 {
        guard offset + 4 <= data.count else {
            throw RemoteError.connection("Unexpected end of SSH key data.")
        }
        let b0 = UInt32(data[offset]) << 24
        let b1 = UInt32(data[offset + 1]) << 16
        let b2 = UInt32(data[offset + 2]) << 8
        let b3 = UInt32(data[offset + 3])
        offset += 4
        return b0 | b1 | b2 | b3
    }

    mutating func readData() throws -> Data {
        let length = Int(try readUInt32())
        guard length >= 0, offset + length <= data.count else {
            throw RemoteError.connection("Truncated SSH key field.")
        }
        let slice = data.subdata(in: offset..<(offset + length))
        offset += length
        return slice
    }

    mutating func readString() throws -> String {
        let bytes = try readData()
        guard let string = String(data: bytes, encoding: .utf8) else {
            throw RemoteError.connection("Invalid UTF-8 string in SSH key.")
        }
        return string
    }
}
