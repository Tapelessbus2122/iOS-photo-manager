import CryptoKit
import Foundation
import Network
import XCTest
@testable import PhotoForge

final class FTPLiveIngestTests: XCTestCase {
    func testFTPCommandParsingVirtualPathsAndTraversalGuard() throws {
        XCTAssertEqual(FTPCommandParser.parse(line: "USER sony\r\n"), .user("sony"))
        XCTAssertEqual(FTPCommandParser.parse(line: "PASS SECRET\n"), .pass("SECRET"))
        XCTAssertEqual(FTPCommandParser.parse(line: "SYST"), .syst)
        XCTAssertEqual(FTPCommandParser.parse(line: "FEAT"), .feat)
        XCTAssertEqual(FTPCommandParser.parse(line: "TYPE I"), .type("I"))
        XCTAssertEqual(FTPCommandParser.parse(line: "PWD"), .pwd)
        XCTAssertEqual(FTPCommandParser.parse(line: "XPWD"), .pwd)
        XCTAssertEqual(FTPCommandParser.parse(line: "CWD /DCIM/100MSDCF"), .cwd("/DCIM/100MSDCF"))
        XCTAssertEqual(FTPCommandParser.parse(line: "MKD Session1"), .mkd("Session1"))
        XCTAssertEqual(FTPCommandParser.parse(line: "PASV"), .pasv)
        XCTAssertEqual(FTPCommandParser.parse(line: "EPSV"), .epsv)
        XCTAssertEqual(FTPCommandParser.parse(line: "STOR DSC00001.ARW"), .stor("DSC00001.ARW"))
        XCTAssertEqual(FTPCommandParser.parse(line: "REST 4096"), .rest(4096))
        XCTAssertEqual(FTPCommandParser.parse(line: "AUTH TLS"), .auth("TLS"))
        XCTAssertEqual(FTPCommandParser.parse(line: "PROT P"), .prot("P"))
        XCTAssertEqual(FTPCommandParser.parse(line: "QUIT"), .quit)
        XCTAssertNil(FTPCommandParser.parse(line: "   \r\n"))

        var state = FTPSessionState()
        XCTAssertEqual(state.resolveVirtualPath("DCIM\\100MSDCF\\..\\101MSDCF"), "/DCIM/101MSDCF")
        state.currentVirtualDirectory = "/DCIM/100MSDCF"
        XCTAssertEqual(state.resolveVirtualPath("../../../../../../etc/passwd"), "/etc/passwd")

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-ftp-root-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let safeURL = try state.safeLocalURL(for: "../../../outside.arw", rootDirectory: tmpRoot)
        XCTAssertTrue(safeURL.standardizedFileURL.path.hasPrefix(tmpRoot.standardizedFileURL.path + "/"))
        XCTAssertEqual(safeURL.lastPathComponent, "outside.arw")

        XCTAssertEqual(
            FTPSessionState.formatPASVResponse(ipAddress: "172.20.10.1", port: 50000),
            "227 Entering Passive Mode (172,20,10,1,195,80)."
        )
        XCTAssertEqual(
            FTPSessionState.formatEPSVResponse(port: 50000),
            "229 Entering Extended Passive Mode (|||50000|)."
        )
    }

    func testFTPSPEMEncodingAndRandomPasswordGeneration() {
        let sampleDER = Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02])
        let pem = FTPSIdentityManager.pemEncode(certificateDER: sampleDER)
        XCTAssertTrue(pem.hasPrefix("-----BEGIN CERTIFICATE-----\n"))
        XCTAssertTrue(pem.hasSuffix("-----END CERTIFICATE-----\n"))
        XCTAssertTrue(pem.contains(sampleDER.base64EncodedString()))

        let pass = FTPServerConfig.generateRandomPassword(length: 10)
        XCTAssertEqual(pass.count, 10)

        XCTAssertEqual(FTPServerConfig.sanitizedUsername(from: "iPhone"), "iPhone")
        XCTAssertEqual(FTPServerConfig.sanitizedUsername(from: "iPad Pro"), "iPad-Pro")
        XCTAssertEqual(FTPServerConfig.sanitizedUsername(from: "Alex’s iPhone"), "Alexs-iPhone")
        XCTAssertEqual(FTPServerConfig.sanitizedUsername(from: "   "), "PhotoForge")
        XCTAssertFalse(FTPServerConfig.defaultDeviceUsername().isEmpty)
    }

    func testFTPLiveIngestServerRealLocalhostUploadAndSHA256Deduplication() async throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-ftp-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let collector = FTPEventCollector()
        let config = FTPServerConfig(
            port: 0,
            username: "sony",
            password: "TESTPASS",
            allowAnonymous: false,
            useFTPS: false
        )
        let server = FTPLiveIngestServer(
            config: config,
            rootDirectory: tmpRoot,
            existingDigests: []
        ) { event in
            await collector.append(event)
        }

        let listenPort = try await server.start()
        XCTAssertGreaterThan(listenPort, 0)
        defer {
            Task { await server.stop() }
        }

        let client = try await LoopbackFTPTestClient.connect(port: listenPort)
        defer { client.close() }

        let banner = try await client.readResponse()
        XCTAssertTrue(banner.hasPrefix("220"), "Unexpected FTP banner: \(banner)")

        try await client.sendLine("USER sony")
        let userReply = try await client.readResponse()
        XCTAssertTrue(userReply.hasPrefix("331"))

        try await client.sendLine("PASS TESTPASS")
        let passReply = try await client.readResponse()
        XCTAssertTrue(passReply.hasPrefix("230"))

        try await client.sendLine("TYPE I")
        let typeReply = try await client.readResponse()
        XCTAssertTrue(typeReply.hasPrefix("200"))

        // Upload 1: unique file -> wasDuplicate == false
        let payload = Data("RAW-TEST-IMAGE-BYTES-0123456789".utf8)
        let expectedSHA = FileDigest.sha256(payload)

        try await client.sendLine("PASV")
        let pasv1 = try await client.readResponse()
        let dataPort1 = try XCTUnwrap(Self.parsePASVPort(from: pasv1), "Could not parse PASV port from \(pasv1)")

        let dataConn1 = try await LoopbackFTPTestClient.connectData(port: dataPort1)
        defer { dataConn1.close() }
        try await client.sendLine("STOR DSC00001.JPG")
        let pre1 = try await client.readResponse()
        XCTAssertTrue(pre1.hasPrefix("150") || pre1.hasPrefix("125"), "Unexpected STOR 150 reply: \(pre1)")
        try await dataConn1.sendFinal(payload)
        let done1 = try await client.readResponse()
        XCTAssertTrue(done1.hasPrefix("226"), "Expected 226 transfer complete, got \(done1)")

        // Give server async event callback a moment
        try await Task.sleep(nanoseconds: 100_000_000)
        let isKnown = await server.isKnownDigest(expectedSHA)
        XCTAssertTrue(isKnown)

        // Upload 2: identical bytes under another filename -> should flag wasDuplicate == true
        try await client.sendLine("PASV")
        let pasv2 = try await client.readResponse()
        let dataPort2 = try XCTUnwrap(Self.parsePASVPort(from: pasv2), "Could not parse PASV port from \(pasv2)")

        let dataConn2 = try await LoopbackFTPTestClient.connectData(port: dataPort2)
        defer { dataConn2.close() }
        try await client.sendLine("STOR DSC00002.JPG")
        let pre2 = try await client.readResponse()
        XCTAssertTrue(pre2.hasPrefix("150") || pre2.hasPrefix("125"))
        try await dataConn2.sendFinal(payload)
        let done2 = try await client.readResponse()
        XCTAssertTrue(done2.hasPrefix("226"))

        try await client.sendLine("QUIT")

        for _ in 0..<20 {
            if await collector.count >= 2 { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let events = await collector.events
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].filename, "DSC00001.JPG")
        XCTAssertEqual(events[0].sha256, expectedSHA)
        XCTAssertFalse(events[0].wasDuplicate)
        XCTAssertEqual(events[1].filename, "DSC00002.JPG")
        XCTAssertTrue(events[1].wasDuplicate)

        // Atomic file must exist and zero lingering .part files
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpRoot.appendingPathComponent("DSC00001.JPG").path))
        let dirContents = try FileManager.default.contentsOfDirectory(atPath: tmpRoot.path)
        XCTAssertFalse(dirContents.contains { $0.contains(".part") })

        await server.stop()
    }

    private static func parsePASVPort(from reply: String) -> UInt16? {
        guard let openParen = reply.firstIndex(of: "("),
              let closeParen = reply[openParen...].firstIndex(of: ")") else {
            return nil
        }
        let inner = reply[reply.index(after: openParen)..<closeParen]
        let parts = inner.split(separator: ",").compactMap { UInt16($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 6 else { return nil }
        return parts[4] * 256 + parts[5]
    }
}

private actor FTPEventCollector {
    private(set) var events: [FTPLiveIngestEvent] = []
    var count: Int { events.count }
    func append(_ event: FTPLiveIngestEvent) { events.append(event) }
}

private final class LoopbackFTPTestClient: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.tapelessbus.photoforge.test-ftp-client")
    private var buffer = Data()

    private init(connection: NWConnection) {
        self.connection = connection
    }

    static func connect(port: UInt16) async throws -> LoopbackFTPTestClient {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw RemoteError.protocolError("Invalid test port \(port)")
        }
        let conn = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: nwPort, using: .tcp)
        let client = LoopbackFTPTestClient(connection: conn)
        try await client.waitReady()
        return client
    }

    static func connectData(port: UInt16) async throws -> LoopbackFTPTestClient {
        try await connect(port: port)
    }

    private func waitReady() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = TestOnceFlag()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.tryFire() {
                        continuation.resume()
                    }
                case .failed(let err):
                    if once.tryFire() {
                        continuation.resume(throwing: err)
                    }
                case .cancelled:
                    if once.tryFire() {
                        continuation.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    func sendLine(_ line: String) async throws {
        let data = Data("\(line)\r\n".utf8)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func readResponse() async throws -> String {
        while true {
            if let range = buffer.range(of: Data("\n".utf8)) {
                let lineData = buffer.subdata(in: buffer.startIndex..<range.upperBound)
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                return String(data: lineData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: RemoteError.protocolError("Unexpected EOF"))
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
            buffer.append(chunk)
        }
    }

    func sendFinal(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func close() {
        connection.cancel()
    }
}

private final class TestOnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func tryFire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !fired else { return false }
        fired = true
        return true
    }
}
