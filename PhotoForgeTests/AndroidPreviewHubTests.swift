import Foundation
import XCTest
@testable import PhotoForge

final class AndroidPreviewHubTests: XCTestCase {
    func testParseReadyEntryMapsOriginalAndDerivativesSeparately() throws {
        let row = makeRow(
            path: "DCIM/旅行/IMG_0001.JPG",
            size: 12_345,
            modified: 1_700_000_000_123,
            capture: 1_699_999_999_000,
            trailing: ["ignored", "future-value"]
        )
        let catalog = try parse(rows: [row], revision: "42", updatedAt: 1_700_000_100_000)

        XCTAssertEqual(catalog.revision, "42")
        XCTAssertEqual(catalog.updatedAtMilliseconds, 1_700_000_100_000)
        XCTAssertEqual(catalog.entries.count, 1)
        let entry = try XCTUnwrap(catalog.entries.first)
        XCTAssertEqual(entry.id, entry.photoID)
        XCTAssertEqual(entry.status, .ready)
        XCTAssertEqual(entry.originalRelativePath, "DCIM/旅行/IMG_0001.JPG")
        XCTAssertEqual(entry.original.path, "/DCIM/旅行/IMG_0001.JPG")
        XCTAssertEqual(entry.original.name, "IMG_0001.JPG")
        XCTAssertEqual(entry.original.size, 12_345)
        XCTAssertEqual(entry.originalModifiedMilliseconds, 1_700_000_000_123)
        XCTAssertEqual(entry.captureDateMilliseconds, 1_699_999_999_000)
        XCTAssertNil(entry.failureCode)

        let thumbnail = try XCTUnwrap(entry.thumbnail)
        XCTAssertEqual(thumbnail.kind, .thumbnail)
        XCTAssertEqual(thumbnail.photoID, entry.photoID)
        XCTAssertEqual(thumbnail.item.path, "/.photoforge-bridge/thumbnails-v1/\(entry.photoID).jpg")
        XCTAssertEqual(thumbnail.size, 1_024)
        XCTAssertEqual(thumbnail.width, 320)
        XCTAssertEqual(thumbnail.height, 240)
        let review = try XCTUnwrap(entry.review)
        XCTAssertEqual(review.kind, .review)
        XCTAssertEqual(review.item.path, "/.photoforge-bridge/reviews-v1/\(entry.photoID).jpg")
        XCTAssertEqual(review.size, 4_096)
        XCTAssertEqual(review.width, 1_600)
        XCTAssertEqual(review.height, 1_200)
        XCTAssertNotEqual(entry.original.path, thumbnail.item.path)
        XCTAssertNotEqual(thumbnail.item.path, review.item.path)
    }

    func testParseProcessingAndUnavailableEntriesWithoutPreviews() throws {
        let processing = makeRow(path: "DCIM/processing.arw", status: "PROCESSING", previews: false, capture: nil)
        let unavailable = makeRow(
            path: "DCIM/unavailable.dng",
            status: "UNAVAILABLE",
            previews: false,
            capture: nil,
            failure: "DECODE_FAILED"
        )
        let catalog = try parse(rows: [processing, unavailable])

        XCTAssertEqual(catalog.entries.map(\.status), [.processing, .unavailable])
        XCTAssertTrue(catalog.entries.allSatisfy { $0.thumbnail == nil && $0.review == nil })
        XCTAssertNil(catalog.entries[0].captureDate)
        XCTAssertEqual(catalog.entries[1].failureCode, "DECODE_FAILED")
    }

    func testPhotoIDUsesExactNULTerminatedIdentityAndBase64URLHasNoPadding() {
        let path = "DCIM/未知.arw"
        let encoded = AndroidPreviewHub.encodeRelativePath(path)
        XCTAssertFalse(encoded.contains("="))
        XCTAssertFalse(encoded.contains("+"))
        XCTAssertFalse(encoded.contains("/"))
        XCTAssertEqual(
            AndroidPreviewHub.photoID(relativePath: path, size: 42, modifiedMilliseconds: 99),
            AndroidPreviewHub.photoID(relativePath: path, size: 42, modifiedMilliseconds: 99)
        )
        XCTAssertNotEqual(
            AndroidPreviewHub.photoID(relativePath: path, size: 42, modifiedMilliseconds: 99),
            AndroidPreviewHub.photoID(relativePath: path, size: 43, modifiedMilliseconds: 99)
        )
    }

    func testParserRejectsBadVersionsHeadersUTF8AndOversizedInput() {
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: Data("PFCAT2\t1\t0\n".utf8))) { error in
            XCTAssertEqual(error as? AndroidPreviewCatalogError, .unsupportedVersion)
        }
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: Data("PFCAT1\t1\n".utf8)))
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: Data("PFCAT1\tbad revision\t0\n".utf8)))
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: Data("PFCAT1\t0\t0\n".utf8)))
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: Data("PFCAT1\t01\t0\n".utf8)))
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: Data("PFCAT1\t1\t-1\n".utf8)))
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: Data([0xff, 0xfe, 0xfd]))) { error in
            XCTAssertEqual(error as? AndroidPreviewCatalogError, .invalidUTF8)
        }
        let oversized = Data(repeating: 0x20, count: AndroidPreviewCatalog.maximumDataBytes + 1)
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: oversized)) { error in
            XCTAssertEqual(error as? AndroidPreviewCatalogError, .inputTooLarge)
        }
        let tooManyRows = Data("PFCAT1\t1\t0\n".utf8)
            + Data(repeating: 0x0a, count: AndroidPreviewCatalog.maximumEntryCount + 1)
        XCTAssertThrowsError(try AndroidPreviewCatalog.parse(data: tooManyRows)) { error in
            XCTAssertEqual(error as? AndroidPreviewCatalogError, .tooManyEntries)
        }
    }

    func testParserRejectsTraversalNonCanonicalBase64DuplicatesAndIdentityMismatch() {
        let traversal = makeRow(encodedPath: AndroidPreviewHub.encodeRelativePath("../secret.jpg"))
        XCTAssertThrowsError(try parse(rows: [traversal]))
        let absolute = makeRow(encodedPath: AndroidPreviewHub.encodeRelativePath("/secret.jpg"))
        XCTAssertThrowsError(try parse(rows: [absolute]))
        let reserved = makeRow(encodedPath: AndroidPreviewHub.encodeRelativePath(".photoforge-bridge/secret.jpg"))
        XCTAssertThrowsError(try parse(rows: [reserved]))
        let padded = makeRow(encodedPath: AndroidPreviewHub.encodeRelativePath("DCIM/a.jpg") + "=")
        XCTAssertThrowsError(try parse(rows: [padded]))
        let row = makeRow(path: "DCIM/a.jpg")
        XCTAssertThrowsError(try parse(rows: [row, row])) { error in
            guard case .invalidEntry(_, let reason)? = error as? AndroidPreviewCatalogError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(reason.contains("duplicate"))
        }
        let mismatched = makeRow(path: "DCIM/b.jpg", photoID: String(repeating: "0", count: 64))
        XCTAssertThrowsError(try parse(rows: [mismatched]))
    }

    func testParserRejectsMalformedColumnsStatusMetadataAndDerivativePaths() {
        XCTAssertThrowsError(try parse(rows: ["too\tfew\tcolumns"]))
        XCTAssertThrowsError(try parse(rows: [makeRow(status: "UNKNOWN")]))
        XCTAssertThrowsError(try parse(rows: [makeRow(size: -1)]))
        XCTAssertThrowsError(try parse(rows: [makeRow(thumbnailPath: "DCIM/original.jpg")]))
        var missingPathFields = makeRow(status: "UNAVAILABLE", previews: false)
            .split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        missingPathFields[6] = "10"
        missingPathFields[7] = "320"
        missingPathFields[8] = "240"
        XCTAssertThrowsError(try parse(rows: [missingPathFields.joined(separator: "\t")]))
        XCTAssertThrowsError(try parse(rows: [makeRow(previews: false)]))
        XCTAssertThrowsError(try parse(rows: [makeRow(status: "PROCESSING")]))
        XCTAssertThrowsError(try parse(rows: [String(repeating: "x", count: 16_385)]))
    }

    func testLoadCatalogDownloadsOnlyCatalogAndPreflightsRemoteSize() async throws {
        let provider = MockAndroidPreviewCatalogProvider()
        let data = try catalogData(rows: [makeRow(path: "DCIM/a.jpg")])
        provider.downloads[AndroidPreviewHub.catalogPath] = data
        provider.sizes[AndroidPreviewHub.catalogPath] = Int64(data.count)

        let catalog = try await AndroidPreviewHub.loadCatalog(provider: provider)
        XCTAssertEqual(catalog.entries.count, 1)
        XCTAssertEqual(provider.downloadedPaths, [AndroidPreviewHub.catalogPath])

        let oversized = MockAndroidPreviewCatalogProvider()
        oversized.sizes[AndroidPreviewHub.catalogPath] = Int64(AndroidPreviewCatalog.maximumDataBytes + 1)
        do {
            _ = try await AndroidPreviewHub.loadCatalog(provider: oversized)
            XCTFail("Expected oversized catalog to fail")
        } catch {
            XCTAssertEqual(error as? AndroidPreviewCatalogError, .inputTooLarge)
        }
        XCTAssertTrue(oversized.downloadedPaths.isEmpty)
    }

    private func parse(rows: [String], revision: String = "1", updatedAt: Int64 = 123) throws -> AndroidPreviewCatalog {
        try AndroidPreviewCatalog.parse(data: catalogData(rows: rows, revision: revision, updatedAt: updatedAt))
    }

    private func catalogData(rows: [String], revision: String = "1", updatedAt: Int64 = 123) throws -> Data {
        Data((["PFCAT1\t\(revision)\t\(updatedAt)"] + rows).joined(separator: "\n").appending("\n").utf8)
    }

    private func makeRow(path: String = "DCIM/photo.jpg",
                         encodedPath: String? = nil,
                         size: Int64 = 10_000,
                         modified: Int64 = 1_700_000_000_000,
                         status: String = "READY",
                         previews: Bool = true,
                         capture: Int64? = 1_700_000_000_000,
                         failure: String? = nil,
                         photoID: String? = nil,
                         thumbnailPath: String? = nil,
                         trailing: [String] = []) -> String {
        let id = photoID ?? AndroidPreviewHub.photoID(relativePath: path, size: size, modifiedMilliseconds: modified)
        let original = encodedPath ?? AndroidPreviewHub.encodeRelativePath(path)
        let thumbnail = thumbnailPath ?? AndroidPreviewHub.derivativeRelativePath(photoID: id, kind: .thumbnail)
        let review = AndroidPreviewHub.derivativeRelativePath(photoID: id, kind: .review)
        var fields = [
            id,
            original,
            String(size),
            String(modified),
            status,
            previews ? AndroidPreviewHub.encodeRelativePath(thumbnail) : "",
            previews ? "1024" : "",
            previews ? "320" : "",
            previews ? "240" : "",
            previews ? AndroidPreviewHub.encodeRelativePath(review) : "",
            previews ? "4096" : "",
            previews ? "1600" : "",
            previews ? "1200" : "",
            capture.map(String.init) ?? "",
            failure ?? "",
        ]
        fields.append(contentsOf: trailing)
        return fields.joined(separator: "\t")
    }
}

@MainActor
final class AndroidPreviewPreferencesTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "AndroidPreviewPreferencesTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDefaultsAreOptedOutAndManualRefreshIsFalse() {
        let preferences = AndroidPreviewPreferences(defaults: defaults)
        XCTAssertFalse(preferences.isEnabled)
        XCTAssertFalse(preferences.manualRefreshOnly)
        XCTAssertTrue(preferences.enabledServerIDs.isEmpty)
        XCTAssertFalse(preferences.isServerEnabled(UUID()))
        XCTAssertFalse(preferences.isPreviewEnabled(for: UUID()))
    }

    func testServerSetAndFlagsPersistAcrossInstances() {
        let server = UUID()
        let other = UUID()
        let preferences = AndroidPreviewPreferences(defaults: defaults)
        preferences.isEnabled = true
        preferences.manualRefreshOnly = true
        preferences.setServerEnabled(true, server)
        preferences.setServerEnabled(true, other)
        preferences.setServerEnabled(false, other)

        XCTAssertTrue(preferences.isServerEnabled(server))
        XCTAssertFalse(preferences.isServerEnabled(other))
        XCTAssertTrue(preferences.isPreviewEnabled(for: server))
        let reloaded = AndroidPreviewPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.isEnabled)
        XCTAssertTrue(reloaded.manualRefreshOnly)
        XCTAssertEqual(reloaded.enabledServerIDs, [server])
        reloaded.isEnabled = false
        XCTAssertFalse(reloaded.isPreviewEnabled(for: server))
    }
}

private final class MockAndroidPreviewCatalogProvider: RemoteProvider, @unchecked Sendable {
    let kind: ServerKind = .ftp
    var downloads: [String: Data] = [:]
    var sizes: [String: Int64] = [:]
    var downloadedPaths: [String] = []

    func connect() async throws {}
    func disconnect() async {}
    func list(path: String) async throws -> [RemoteItem] { [] }
    func fileSize(at path: String) async throws -> Int64? { sizes[path] }

    func download(path: String, to localURL: URL,
                  progress: @escaping @Sendable (Double) -> Void) async throws {
        downloadedPaths.append(path)
        guard let data = downloads[path] else { throw RemoteError.notFound(path) }
        try data.write(to: localURL)
        progress(1)
    }

    func upload(localURL: URL, to path: String,
                progress: @escaping @Sendable (Double) -> Void) async throws {}
    func createDirectory(path: String) async throws {}
    func remove(path: String, isDirectory: Bool) async throws {}
    func move(from: String, to: String) async throws {}
    func rename(from: String, to: String) async throws {}
}
