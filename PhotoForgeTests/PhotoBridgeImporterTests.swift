import Foundation
import XCTest
@testable import PhotoForge

final class PhotoBridgeImporterTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    func testManifestIsExactBase64URLWithoutPaddingAndUsesMilliseconds() throws {
        let dated = Date(timeIntervalSince1970: 1_700_000_000.125)
        let record = PhotoBridgeReceiptRecord(
            relativePath: "DCIM/photo.jpg",
            size: 42,
            modifiedMilliseconds: PhotoBridgeManifest.modifiedMilliseconds(for: dated)
        )
        let undated = PhotoBridgeReceiptRecord(relativePath: "DCIM/未知.arw", size: 9, modifiedMilliseconds: 0)

        let text = String(decoding: PhotoBridgeManifest.data(records: [undated, record]), as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertEqual(lines.first, "PFBR1")
        XCTAssertEqual(lines[1], "RENJTS9waG90by5qcGc\t42\t1700000000125")
        let undatedFields = lines[2].split(separator: "\t", omittingEmptySubsequences: false)
        XCTAssertEqual(undatedFields.count, 3)
        XCTAssertFalse(undatedFields[0].contains("="))
        XCTAssertFalse(undatedFields[0].contains("+"))
        XCTAssertFalse(undatedFields[0].contains("/"))
        let encodedPath = String(undatedFields[0])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - encodedPath.count % 4) % 4)
        XCTAssertEqual(Data(base64Encoded: encodedPath + padding), Data("DCIM/未知.arw".utf8))
        XCTAssertEqual(undatedFields[2], "0")
        XCTAssertEqual(lines.last, "")
        XCTAssertEqual(PhotoBridgeManifest.remoteReceiptPath(receiptUUID: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEFFFF")!),
                       "/.photoforge-bridge/receipts-AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEFFFF.tsv")
    }

    func testAndroidMachineDatesAcceptWholeAndFractionalSeconds() {
        let whole = FTPClient.parseMachineDate("20261213120000")
        let fractional = FTPClient.parseMachineDate("20261213120000.000")
        XCTAssertNotNil(whole)
        XCTAssertEqual(whole, fractional)
        XCTAssertEqual(PhotoBridgeManifest.modifiedMilliseconds(for: fractional), 1_797_163_200_000)
        XCTAssertNil(FTPClient.parseMachineDate("not-a-date"))
    }

    func testFilteringSkipsHiddenReservedPartialAndNonPhotoComponents() {
        XCTAssertTrue(PhotoBridgeManifest.isSkipped(path: "/DCIM/.cache/photo.jpg"))
        XCTAssertTrue(PhotoBridgeManifest.isSkipped(path: "/.photoforge-bridge/receipts.tsv"))
        XCTAssertTrue(PhotoBridgeManifest.isSkipped(path: "/DCIM/upload.part/photo.jpg"))
        XCTAssertTrue(PhotoBridgeManifest.isSkipped(path: "/DCIM/.part"))
        XCTAssertTrue(PhotoBridgeManifest.isSkipped(path: "/DCIM/../photo.jpg"))
        XCTAssertFalse(PhotoBridgeManifest.isSkipped(path: "/DCIM/Trip/photo.jpg"))
        XCTAssertTrue(PhotoBridgeManifest.isImportablePhoto(item("/DCIM/Trip/photo.JPG")))
        XCTAssertFalse(PhotoBridgeManifest.isImportablePhoto(item("/DCIM/Trip/photo.jpg.xmp")))
        XCTAssertFalse(PhotoBridgeManifest.isImportablePhoto(item("/DCIM/Trip/movie.mp4")))
        XCTAssertFalse(PhotoBridgeManifest.shouldVisit(directory: item("/DCIM/.hidden", isDirectory: true)))
        XCTAssertTrue(PhotoBridgeManifest.shouldVisit(directory: item("/DCIM/Trip", isDirectory: true)))
    }

    func testPersistentStateIsScopedPreservesHistoryAndDetectsChanges() throws {
        let storageURL = temporaryDirectory.appendingPathComponent("receipts.json")
        let store = try PhotoBridgeReceiptStore(storageURL: storageURL)
        let installUUID = store.receiptUUID
        let server = UUID()
        let otherServer = UUID()
        let original = item("/DCIM/A.jpg", size: 10, modified: Date(timeIntervalSince1970: 12.345))
        try store.recordSuccess(original, serverID: server, root: "/")
        try store.recordSuccess(item("/Other/A.jpg", size: 20), serverID: server, root: "/")

        XCTAssertFalse(store.needsImport(original, serverID: server, root: "/"))
        XCTAssertTrue(store.needsImport(item("/DCIM/A.jpg", size: 11, modified: original.modified),
                                        serverID: server, root: "/"))
        XCTAssertTrue(store.needsImport(item("/DCIM/A.jpg", size: 10,
                                             modified: Date(timeIntervalSince1970: 12.346)),
                                        serverID: server, root: "/"))
        XCTAssertTrue(store.needsImport(original, serverID: otherServer, root: "/"))
        XCTAssertTrue(store.needsImport(original, serverID: server, root: "/AnotherRoot"))

        let reloaded = try PhotoBridgeReceiptStore(storageURL: storageURL)
        XCTAssertEqual(reloaded.receiptUUID, installUUID)
        XCTAssertEqual(Set(reloaded.records(serverID: server, root: "/").map(\.relativePath)),
                       ["DCIM/A.jpg", "Other/A.jpg"])
        let updated = item("/DCIM/A.jpg", size: 11, modified: original.modified)
        try reloaded.recordSuccess(updated, serverID: server, root: "/")
        let reloadedAgain = try PhotoBridgeReceiptStore(storageURL: storageURL)
        XCTAssertEqual(reloadedAgain.records(serverID: server, root: "/").count, 2)
        XCTAssertFalse(reloadedAgain.needsImport(updated, serverID: server, root: "/"))
    }

    func testRecursiveScanReturnsOnlyNewOrChangedPhotos() async throws {
        let provider = MockPhotoBridgeProvider()
        let unchanged = item("/DCIM/same.jpg", size: 1, modified: Date(timeIntervalSince1970: 5))
        let changed = item("/DCIM/changed.arw", size: 2, modified: Date(timeIntervalSince1970: 6))
        provider.entries["/"] = [
            item("/DCIM", isDirectory: true),
            item("/.hidden", isDirectory: true),
            item("/.photoforge-bridge", isDirectory: true),
            item("/notes.txt", size: 4)
        ]
        provider.entries["/DCIM"] = [unchanged, changed, item("/DCIM/new.png", size: 3)]
        provider.entries["/.hidden"] = [item("/.hidden/secret.jpg", size: 8)]
        provider.entries["/.photoforge-bridge"] = [item("/.photoforge-bridge/photo.jpg", size: 8)]

        let store = try PhotoBridgeReceiptStore(storageURL: temporaryDirectory.appendingPathComponent("scan.json"))
        try store.recordSuccess(unchanged, serverID: provider.serverID, root: "/")
        try store.recordSuccess(item("/DCIM/changed.arw", size: 99, modified: changed.modified),
                                serverID: provider.serverID, root: "/")
        let result = try await PhotoBridgeImporter.scan(
            provider: provider,
            from: "/",
            serverID: provider.serverID,
            store: store
        )

        XCTAssertEqual(result.photoCount, 3)
        XCTAssertEqual(result.unchangedCount, 1)
        XCTAssertEqual(result.pending.map(\.path), ["/DCIM/changed.arw", "/DCIM/new.png"])
        XCTAssertEqual(provider.listedPaths, ["/", "/DCIM"])
    }

    func testImportPreservesSameNameFilesPersistsAndUploadsZeroOffsetReceipt() async throws {
        let inbox = temporaryDirectory.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: inbox.appendingPathComponent("A.jpg"))
        let first = item("/DCIM/A.jpg", size: 5, modified: Date(timeIntervalSince1970: 10))
        let second = item("/Other/A.jpg", size: 6, modified: Date(timeIntervalSince1970: 11))
        let provider = MockPhotoBridgeProvider()
        provider.downloads[first.path] = Data("first".utf8)
        provider.downloads[second.path] = Data("second".utf8)
        let store = try PhotoBridgeReceiptStore(storageURL: temporaryDirectory.appendingPathComponent("import.json"))

        let summary = await PhotoBridgeImporter.importPhotos(
            [first, second], provider: provider, serverID: provider.serverID, store: store, inbox: inbox
        )

        XCTAssertEqual(summary.importedCount, 2)
        XCTAssertTrue(summary.failures.isEmpty)
        XCTAssertTrue(summary.receiptSynced)
        XCTAssertEqual(try Data(contentsOf: inbox.appendingPathComponent("A.jpg")), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: inbox.appendingPathComponent("A 2.jpg")), Data("first".utf8))
        XCTAssertEqual(try Data(contentsOf: inbox.appendingPathComponent("A 3.jpg")), Data("second".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inbox.path).filter { $0.hasPrefix(".") }, [])
        XCTAssertFalse(store.needsImport(first, serverID: provider.serverID, root: "/"))
        XCTAssertFalse(store.needsImport(second, serverID: provider.serverID, root: "/"))
        XCTAssertEqual(provider.createdDirectories, ["/.photoforge-bridge"])
        XCTAssertEqual(provider.uploadOffsets, [0])
        let receiptPath = PhotoBridgeManifest.remoteReceiptPath(receiptUUID: store.receiptUUID)
        let receipt = try XCTUnwrap(provider.uploads[receiptPath])
        let expected = PhotoBridgeManifest.data(records: store.records(serverID: provider.serverID, root: "/"))
        XCTAssertEqual(receipt, expected)
    }

    func testReceiptPublishesWhenExistingMetadataDirectoryIsHidden() async throws {
        let source = item("/DCIM/repeat.jpg", size: 4, modified: Date(timeIntervalSince1970: 10))
        let provider = MockPhotoBridgeProvider()
        provider.downloads[source.path] = Data("data".utf8)
        provider.createDirectoryError = RemoteError.protocolError("550 Directory exists")
        let store = try PhotoBridgeReceiptStore(storageURL: temporaryDirectory.appendingPathComponent("existing.json"))

        let summary = await PhotoBridgeImporter.importPhotos(
            [source], provider: provider, serverID: provider.serverID, store: store,
            inbox: temporaryDirectory.appendingPathComponent("Inbox")
        )

        XCTAssertEqual(summary.importedCount, 1)
        XCTAssertTrue(summary.receiptSynced)
        XCTAssertNil(summary.receiptError)
        XCTAssertEqual(provider.listedPaths, [])
        XCTAssertEqual(provider.uploadOffsets, [0])
    }

    func testSizeMismatchRemovesPartialAndDoesNotPersistOrPublish() async throws {
        let inbox = temporaryDirectory.appendingPathComponent("Inbox", isDirectory: true)
        let source = item("/DCIM/bad.dng", size: 10)
        let provider = MockPhotoBridgeProvider()
        provider.downloads[source.path] = Data("short".utf8)
        let store = try PhotoBridgeReceiptStore(storageURL: temporaryDirectory.appendingPathComponent("bad.json"))

        let summary = await PhotoBridgeImporter.importPhotos(
            [source], provider: provider, serverID: provider.serverID, store: store, inbox: inbox
        )

        XCTAssertEqual(summary.importedCount, 0)
        XCTAssertEqual(summary.failures.count, 1)
        XCTAssertTrue(summary.failures[0].contains("Size verification failed"))
        XCTAssertFalse(summary.receiptSynced)
        XCTAssertTrue(provider.uploads.isEmpty)
        XCTAssertTrue(store.needsImport(source, serverID: provider.serverID, root: "/"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inbox.path), [])
    }

    private func item(_ path: String,
                      size: Int64 = 0,
                      modified: Date? = nil,
                      isDirectory: Bool = false) -> RemoteItem {
        RemoteItem(name: RemotePath.lastComponent(path), path: path,
                   isDirectory: isDirectory, size: size, modified: modified)
    }
}

private final class MockPhotoBridgeProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .ftp
    let serverID = UUID()
    var entries: [String: [RemoteItem]] = [:]
    var downloads: [String: Data] = [:]
    var uploads: [String: Data] = [:]
    var uploadOffsets: [Int64] = []
    var createdDirectories: [String] = []
    var createDirectoryError: Error?
    var listedPaths: [String] = []

    func connect() async throws {}
    func disconnect() async {}

    func list(path: String) async throws -> [RemoteItem] {
        listedPaths.append(path)
        return entries[path] ?? []
    }

    func download(path: String, to localURL: URL,
                  progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let data = downloads[path] else { throw RemoteError.notFound(path) }
        try data.write(to: localURL)
        progress(1)
    }

    func upload(localURL: URL, to path: String,
                progress: @escaping @Sendable (Double) -> Void) async throws {
        uploads[path] = try Data(contentsOf: localURL)
        progress(1)
    }

    func uploadResuming(localURL: URL, to path: String, offset: Int64,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        uploadOffsets.append(offset)
        try await upload(localURL: localURL, to: path, progress: progress)
    }

    func createDirectory(path: String) async throws {
        if let createDirectoryError { throw createDirectoryError }
        createdDirectories.append(path)
    }

    func remove(path: String, isDirectory: Bool) async throws {}
    func move(from: String, to: String) async throws {}
    func rename(from: String, to: String) async throws {}
}
