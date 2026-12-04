import Foundation

final class FTPProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .ftp

    private let profile: ServerProfile
    private let password: String
    private var client: FTPClient?

    init(profile: ServerProfile, password: String) {
        self.profile = profile
        self.password = password
    }

    private func connection() throws -> FTPClient {
        if let client { return client }
        let client = FTPClient(host: profile.host,
                               port: UInt16(profile.port),
                               username: profile.username.isEmpty ? "anonymous" : profile.username,
                               password: password,
                               tlsMode: profile.ftpTLSMode)
        self.client = client
        return client
    }

    func connect() async throws {
        try await connection().connect()
    }

    func disconnect() async {
        await client?.disconnect()
        client = nil
    }

    private func ready() async throws -> FTPClient {
        let client = try connection()
        try await client.connect()
        return client
    }

    func list(path: String) async throws -> [RemoteItem] {
        try await ready().list(path: path)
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
