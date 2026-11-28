import Citadel
import CryptoKit
import Foundation
import NIO
import NIOSSH

final class SFTPProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .sftp

    private let profile: ServerProfile
    private let password: String
    private let operationLock = SFTPAsyncLock()
    private var sshClient: SSHClient?

    init(profile: ServerProfile, password: String) {
        self.profile = profile
        self.password = password
    }

    func connect() async throws {
        try await withExclusiveAccess {
            try await connectUnlocked()
        }
    }

    private func connectUnlocked() async throws {
        guard sshClient == nil else { return }
        let username = profile.username
        let password = self.password
        let hostKeyValidator = SSHHostKeyValidator.custom(
            SFTPHostKeyValidator(pinnedKey: profile.sftpHostKey)
        )
        let settings = SSHClientSettings(
            host: profile.host,
            port: profile.port,
            authenticationMethod: {
                .passwordBased(username: username, password: password)
            },
            hostKeyValidator: hostKeyValidator
        )
        sshClient = try await SSHClient.connect(to: settings)
    }

    func disconnect() async {
        try? await withExclusiveAccess {
            if let sshClient {
                try? await sshClient.close()
            }
            sshClient = nil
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
            guard let sshClient else {
                throw RemoteError.connection("SSH session is unavailable")
            }
            return try await sshClient.withSFTP { sftp in
                try await operation(sftp)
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
                    while true {
                        let buffer = try await remoteFile.read(from: offset, length: 1 << 16)
                        let chunk = Data(buffer.readableBytesView)
                        guard !chunk.isEmpty else { break }
                        try localFile.write(contentsOf: chunk)
                        offset += UInt64(chunk.count)
                        if let total, total > 0 {
                            progress(min(1, Double(offset) / Double(total)))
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

    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withSFTP { sftp in
            let attributes = try FileManager.default.attributesOfItem(atPath: localURL.path)
            let total = max(0, (attributes[.size] as? NSNumber)?.int64Value ?? 0)
            let localFile = try FileHandle(forReadingFrom: localURL)
            do {
                let remoteFile = try await sftp.openFile(
                    filePath: path,
                    flags: [.write, .create, .truncate]
                )
                do {
                    var offset: UInt64 = 0
                    while true {
                        let chunk = try localFile.read(upToCount: 1 << 16) ?? Data()
                        guard !chunk.isEmpty else { break }
                        var buffer = ByteBufferAllocator().buffer(capacity: chunk.count)
                        buffer.writeBytes(chunk)
                        try await remoteFile.write(buffer, at: offset)
                        offset += UInt64(chunk.count)
                        if total > 0 {
                            progress(min(1, Double(offset) / Double(total)))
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
