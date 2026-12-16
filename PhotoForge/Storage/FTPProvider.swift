import Foundation

final class FTPProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .ftp

    private let profile: ServerProfile
    private let password: String
    private var client: FTPClient?
    private let clientReplacementLock = FTPProviderReplacementLock()

    init(profile: ServerProfile, password: String) {
        self.profile = profile
        self.password = password
    }

    private func connection() async throws -> FTPClient {
        try await clientReplacementLock.withLock {
            if let client { return client }
            let client = FTPClient(host: profile.host,
                                   port: UInt16(profile.port),
                                   username: profile.username.isEmpty ? "anonymous" : profile.username,
                                   password: password,
                                   tlsMode: profile.ftpTLSMode)
            self.client = client
            return client
        }
    }

    func connect() async throws {
        try await connection().connect()
    }

    func disconnect() async {
        let existing = await clientReplacementLock.withLock { () -> FTPClient? in
            let current = client
            client = nil
            return current
        }
        await existing?.disconnect()
    }

    /// Provider-owned single-flight socket reset. Client replacement and reconnect
    /// happen under the same lock, so another operation cannot capture a stale client.
    func reconnect() async throws {
        try await clientReplacementLock.withLock {
            if let client {
                try await client.reconnect()
            } else {
                let client = FTPClient(
                    host: profile.host,
                    port: UInt16(profile.port),
                    username: profile.username.isEmpty ? "anonymous" : profile.username,
                    password: password,
                    tlsMode: profile.ftpTLSMode
                )
                self.client = client
                try await client.connect()
            }
        }
    }

    private func ready() async throws -> FTPClient {
        let client = try await connection()
        try await client.connect()
        return client
    }

    func list(path: String) async throws -> [RemoteItem] {
        try await ready().list(path: path)
    }

    func fileSize(at path: String) async throws -> Int64? {
        try await ready().size(path: path)
    }

    func download(path: String, to localURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await ready().download(path: path, to: localURL, progress: progress)
    }

    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await ready().upload(file: localURL, to: path, progress: progress)
    }

    func createDirectory(path: String) async throws {
        try await ready().createDirectory(path: path)
    }

    func remove(path: String, isDirectory: Bool) async throws {
        try await ready().remove(path: path, isDirectory: isDirectory)
    }

    func move(from: String, to: String) async throws {
        try await ready().rename(from: from, to: to)
    }

    func rename(from: String, to: String) async throws {
        try await ready().rename(from: from, to: to)
    }
}

private actor FTPProviderReplacementLock {
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func withLock<T>(_ operation: () async throws -> T) async rethrows -> T {
        while isLocked {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        isLocked = true
        defer { release() }
        return try await operation()
    }

    private func release() {
        isLocked = false
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        }
    }
}
