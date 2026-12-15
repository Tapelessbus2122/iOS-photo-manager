import Foundation
import XCTest
@testable import PhotoForge

final class AndroidPreviewAutoRefreshTests: XCTestCase {
    @MainActor
    func testManualModeRefreshesOnlyOnDemand() async throws {
        let preferences = try makePreferences()
        let profile = makeProfile()
        preferences.isEnabled = true
        preferences.manualRefreshOnly = true
        preferences.setServerEnabled(true, profile.id)
        let loader = PreviewLoaderStub()
        let controller = AndroidPreviewAutoRefreshController(
            preferences: preferences,
            automaticInterval: 0.01,
            profilesProvider: { [profile] },
            loader: { profile in try await loader.load(profile: profile) }
        )

        controller.setApplicationActive(true)
        try await Task.sleep(nanoseconds: 50_000_000)
        let automaticCount = await loader.count
        XCTAssertEqual(automaticCount, 0)

        await controller.refresh(profile: profile, manual: true)
        let manualCount = await loader.count
        XCTAssertEqual(manualCount, 1)
        XCTAssertEqual(controller.catalog(for: profile)?.revision, "1")
        controller.setApplicationActive(false)
    }

    @MainActor
    func testAutomaticModeStopsInBackgroundAndDoesNotOverlap() async throws {
        let preferences = try makePreferences()
        let profile = makeProfile()
        preferences.isEnabled = true
        preferences.setServerEnabled(true, profile.id)
        let loader = PreviewLoaderStub(delayNanoseconds: 30_000_000)
        let controller = AndroidPreviewAutoRefreshController(
            preferences: preferences,
            automaticInterval: 0.005,
            profilesProvider: { [profile] },
            loader: { profile in try await loader.load(profile: profile) }
        )

        controller.setApplicationActive(true)
        for _ in 0..<100 {
            if await loader.count >= 2 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let activeCount = await loader.count
        let maximumActive = await loader.maximumActive
        XCTAssertGreaterThanOrEqual(activeCount, 2)
        XCTAssertEqual(maximumActive, 1)

        controller.setApplicationActive(false)
        try await Task.sleep(nanoseconds: 50_000_000)
        let stoppedCount = await loader.count
        try await Task.sleep(nanoseconds: 50_000_000)
        let backgroundCount = await loader.count
        XCTAssertEqual(backgroundCount, stoppedCount)

        controller.setApplicationActive(true)
        for _ in 0..<100 {
            if await loader.count > stoppedCount { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let resumedCount = await loader.count
        XCTAssertGreaterThan(resumedCount, stoppedCount, "Foreground resume should trigger catch-up")
        controller.setApplicationActive(false)
    }

    @MainActor
    func testErrorsPreserveLastGoodCatalogAndImportsSuspendRefresh() async throws {
        let preferences = try makePreferences()
        let profile = makeProfile()
        let loader = PreviewLoaderStub()
        let controller = AndroidPreviewAutoRefreshController(
            preferences: preferences,
            profilesProvider: { [profile] },
            loader: { profile in try await loader.load(profile: profile) }
        )

        await controller.refresh(profile: profile)
        let goodCatalog = controller.catalog(for: profile)
        await loader.setShouldFail(true)
        await controller.refresh(profile: profile)
        XCTAssertEqual(controller.catalog(for: profile), goodCatalog)
        XCTAssertNotNil(controller.errors[profile.id])

        await loader.setShouldFail(false)
        let previousCount = await loader.count
        controller.setImporting(true, for: profile.id)
        await controller.refresh(profile: profile)
        let suspendedCount = await loader.count
        XCTAssertEqual(suspendedCount, previousCount)
        controller.setImporting(false, for: profile.id)
        await controller.refresh(profile: profile)
        let resumedCount = await loader.count
        XCTAssertEqual(resumedCount, previousCount + 1)
    }

    @MainActor
    private func makePreferences() throws -> AndroidPreviewPreferences {
        let suiteName = "AndroidPreviewAutoRefreshTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return AndroidPreviewPreferences(defaults: defaults)
    }

    private func makeProfile() -> ServerProfile {
        ServerProfile(name: "Android", kind: .ftp, host: "127.0.0.1", port: 2121)
    }
}

private actor PreviewLoaderStub {
    private(set) var count = 0
    private(set) var maximumActive = 0
    private var active = 0
    private var shouldFail = false
    private let delayNanoseconds: UInt64

    init(delayNanoseconds: UInt64 = 0) {
        self.delayNanoseconds = delayNanoseconds
    }

    func setShouldFail(_ value: Bool) {
        shouldFail = value
    }

    func load(profile: ServerProfile) async throws -> AndroidPreviewCatalog {
        active += 1
        maximumActive = max(maximumActive, active)
        defer { active -= 1 }
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        if shouldFail {
            throw RemoteError.connection("Test connection failure")
        }
        count += 1
        let original = RemoteItem(
            name: "DSC00001.ARW",
            path: "/DCIM/DSC00001.ARW",
            isDirectory: false,
            size: 42,
            modified: Date(timeIntervalSince1970: 1)
        )
        let entry = AndroidPreviewEntry(
            photoID: AndroidPreviewHub.photoID(
                relativePath: "DCIM/DSC00001.ARW",
                size: 42,
                modifiedMilliseconds: 1_000
            ),
            original: original,
            originalModifiedMilliseconds: 1_000,
            status: .unavailable,
            thumbnail: nil,
            review: nil,
            captureDateMilliseconds: nil,
            failureCode: "noEmbeddedPreview"
        )
        return AndroidPreviewCatalog(
            revision: String(count),
            updatedAtMilliseconds: Int64(count) * 1_000,
            entries: [entry]
        )
    }
}
