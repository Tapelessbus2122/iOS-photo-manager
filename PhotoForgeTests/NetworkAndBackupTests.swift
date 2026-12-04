import Foundation
import XCTest
@testable import PhotoForge

final class NetworkAndBackupTests: XCTestCase {
    func testRemotePathHelpers() {
        XCTAssertEqual(RemotePath.join("/", "photos"), "/photos")
        XCTAssertEqual(RemotePath.join("/nas", "2026/spa.dng"), "/nas/2026/spa.dng")
        XCTAssertEqual(RemotePath.parent(of: "/nas/2026/spa.dng"), "/nas/2026")
        XCTAssertEqual(RemotePath.parent(of: "/nas/"), "/")
        XCTAssertEqual(RemotePath.lastComponent("/nas/2026/spa.dng"), "spa.dng")
    }

    func testServerProfileBackwardCompatibleDecodingAndSubtitles() throws {
        let legacyJSON = """
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "name": "Home NAS",
          "kind": "ftp",
          "host": "nas.local",
          "port": 21,
          "username": "user",
          "basePath": "/"
        }
        """
        var profile = try JSONDecoder().decode(ServerProfile.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(profile.sftpAuthMode, .password)
        XCTAssertEqual(profile.ftpTLSMode, .none)
        XCTAssertEqual(profile.subtitle, "FTP · nas.local")

        profile.ftpTLSMode = .explicitTLS
        XCTAssertEqual(profile.subtitle, "FTPS · nas.local")

        profile.ftpTLSMode = .implicitTLS
        profile.port = 990
        XCTAssertEqual(profile.subtitle, "FTPS · nas.local")
    }

    func testSSHKeyGenerationAndAuthRoundTrip() throws {
        let pair = SSHKeyUtility.generateEd25519KeyPair(comment: "test@photoforge")
        XCTAssertTrue(pair.privateKeyPEM.contains("BEGIN OPENSSH PRIVATE KEY"))
        XCTAssertTrue(pair.publicKeyOpenSSH.hasPrefix("ssh-ed25519 "))

        let derivedPublic = SSHKeyUtility.publicKeyOpenSSH(fromPrivateKeyPEM: pair.privateKeyPEM)
        XCTAssertEqual(derivedPublic, pair.publicKeyOpenSSH)

        XCTAssertNoThrow(try SSHKeyUtility.authenticationMethod(username: "shooter", privateKeyPEM: pair.privateKeyPEM))
        XCTAssertThrowsError(try SSHKeyUtility.authenticationMethod(username: "shooter", privateKeyPEM: ""))
        XCTAssertThrowsError(try SSHKeyUtility.authenticationMethod(username: "shooter", privateKeyPEM: "invalid key"))
    }

    func testRemoteUploadResumerResumesValidPrefixAndRejectsCorruptPrefix() async throws {
        let payload = Data((0..<200_000).map { UInt8($0 % 251) })
        let localURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-resume-src-\(UUID().uuidString).bin")
        try payload.write(to: localURL)
        defer { try? FileManager.default.removeItem(at: localURL) }

        let partialPath = "/uploads/.photo.partial"
        let mock = MockResumableProvider()

        // 1. Seed a valid 80 KB partial prefix -> should resume from offset 80_000.
        mock.files[partialPath] = Data(payload.prefix(80_000))
        try await RemoteUploadResumer.uploadResumingIfPossible(
            localURL: localURL,
            to: partialPath,
            provider: mock
        ) { _ in }
        XCTAssertEqual(mock.resumedOffsets, [80_000])
        XCTAssertEqual(mock.files[partialPath], payload)

        // 2. Seed a corrupted prefix -> should remove and upload from 0.
        mock.resumedOffsets.removeAll()
        mock.fullUploadCount = 0
        mock.files[partialPath] = Data(repeating: 0xAA, count: 80_000)
        try await RemoteUploadResumer.uploadResumingIfPossible(
            localURL: localURL,
            to: partialPath,
            provider: mock
        ) { _ in }
        XCTAssertTrue(mock.resumedOffsets.isEmpty)
        XCTAssertEqual(mock.fullUploadCount, 1)
        XCTAssertEqual(mock.files[partialPath], payload)

        // 3. Seed an already complete matching partial -> should skip upload.
        mock.fullUploadCount = 0
        try await RemoteUploadResumer.uploadResumingIfPossible(
            localURL: localURL,
            to: partialPath,
            provider: mock
        ) { _ in }
        XCTAssertTrue(mock.resumedOffsets.isEmpty)
        XCTAssertEqual(mock.fullUploadCount, 0)
    }
}

private final class MockResumableProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .sftp
    var supportsResumableUpload: Bool { true }

    var files: [String: Data] = [:]
    var resumedOffsets: [Int64] = []
    var fullUploadCount = 0

    func connect() async throws {}
    func disconnect() async {}
    func list(path: String) async throws -> [RemoteItem] { [] }

    func fileSize(at path: String) async throws -> Int64? {
        files[path].map { Int64($0.count) }
    }

    func download(path: String, to localURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let data = files[path] else { throw RemoteError.notFound(path) }
        try data.write(to: localURL)
        progress(1)
    }

    func downloadRange(path: String, offset: Int64, length: Int) async throws -> Data {
        guard let data = files[path] else { throw RemoteError.notFound(path) }
        let start = max(0, min(data.count, Int(offset)))
        let end = max(start, min(data.count, start + length))
        return data.subdata(in: start..<end)
    }

    func upload(localURL: URL, to path: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        fullUploadCount += 1
        files[path] = try Data(contentsOf: localURL)
        progress(1)
    }

    func uploadResuming(localURL: URL, to path: String, offset: Int64, progress: @escaping @Sendable (Double) -> Void) async throws {
        resumedOffsets.append(offset)
        let source = try Data(contentsOf: localURL)
        var existing = files[path] ?? Data()
        if existing.count > Int(offset) {
            existing = existing.prefix(Int(offset))
        }
        existing.append(source.dropFirst(Int(offset)))
        files[path] = existing
        progress(1)
    }

    func createDirectory(path: String) async throws {}
    func remove(path: String, isDirectory: Bool) async throws { files.removeValue(forKey: path) }
    func move(from: String, to: String) async throws {}
    func rename(from: String, to: String) async throws {
        files[to] = files.removeValue(forKey: from)
    }
}
