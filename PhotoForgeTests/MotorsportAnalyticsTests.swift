import Foundation
import XCTest
@testable import PhotoForge

final class MotorsportAnalyticsTests: XCTestCase {
    func testEntryCoverageStatusesIncludingWithdrawnAndUnrostered() {
        let car1 = MotorsportRosterEntry(carNumber: "01", driver: "Alex", team: "Team A", carClass: "GT3", isWithdrawn: false)
        let car7 = MotorsportRosterEntry(carNumber: "7", driver: "Jordan", team: "Team B", carClass: "GT3", isWithdrawn: false)
        let car24 = MotorsportRosterEntry(carNumber: "24", driver: "Sam", team: "Team C", carClass: "GTD", isWithdrawn: false)
        let car99 = MotorsportRosterEntry(carNumber: "99", driver: "DNS Car", team: "Team D", carClass: "GTD", isWithdrawn: true)

        let annotations: [MotorsportPhotoMetadata] = [
            MotorsportPhotoMetadata(rating: 5, rejected: false, driver: "Alex", carNumber: "1", carClass: "GT3", position: "T1"),
            MotorsportPhotoMetadata(rating: 2, rejected: false, driver: "Alex", carNumber: "01", carClass: "GT3", position: "T2"),
            MotorsportPhotoMetadata(rating: 3, rejected: false, driver: "Jordan", carNumber: "07", carClass: "GT3", position: "T3"),
            // Rejected photo should not count toward coverage
            MotorsportPhotoMetadata(rating: 5, rejected: true, driver: "Sam", carNumber: "24", carClass: "GTD", position: "T4"),
            // Unrostered car
            MotorsportPhotoMetadata(rating: 4, rejected: false, driver: "Guest", carNumber: "88", carClass: "GTD", position: "T5"),
        ]

        let summary = MotorsportAnalyticsEngine.computeEntryCoverage(
            roster: [car1, car7, car24, car99],
            annotations: annotations
        )

        XCTAssertEqual(summary.activeEntries.count, 3)
        XCTAssertEqual(summary.coveredCount, 1)      // #01 has 5-star keeper
        XCTAssertEqual(summary.needsKeeperCount, 1)  // #7 only has 3-star
        XCTAssertEqual(summary.missingCount, 1)      // #24 only had rejected photo
        XCTAssertEqual(summary.withdrawnCount, 1)    // #99 DNS
        XCTAssertEqual(summary.photographedActiveCount, 2)
        XCTAssertEqual(summary.unrosteredCarNumbers, ["88"])

        let byNumber = Dictionary(uniqueKeysWithValues: summary.entries.map { ($0.entry.carNumber, $0.status) })
        XCTAssertEqual(byNumber["01"], .covered)
        XCTAssertEqual(byNumber["7"], .needsKeeper)
        XCTAssertEqual(byNumber["24"], .missing)
        XCTAssertEqual(byNumber["99"], .withdrawn)
    }

    func testWithdrawnCarWithBackwardCompatibleJSONDecode() throws {
        let legacyJSON = """
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "carNumber": "42",
          "driver": "Legacy Driver",
          "team": "Legacy Team",
          "carClass": "GT3"
        }
        """
        let decoded = try JSONDecoder().decode(MotorsportRosterEntry.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.isWithdrawn)
        XCTAssertEqual(decoded.carNumber, "42")
    }

    func testGearAnalyticsAggregationAndLockerMatching() {
        let a9iii = GearItem(
            name: "Sony Alpha 9 III",
            category: .cameraBody,
            weightGrams: 702,
            isEssential: true,
            brand: "Sony"
        )
        let lens70200 = GearItem(
            name: "Sony FE 70-200mm f/2.8 GM OSS II",
            category: .lens,
            weightGrams: 1045,
            isEssential: true,
            brand: "Sony"
        )

        let samples: [GearAnalyticsPhotoSample] = [
            GearAnalyticsPhotoSample(cameraName: "ILCE-9M3 · Sony", lensName: "FE 70-200mm F2.8 GM OSS II", focalLengthMM: 200, rating: 5, rejected: false),
            GearAnalyticsPhotoSample(cameraName: "Sony Alpha 9 III · camera body", lensName: "FE 70-200mm F2.8 GM OSS II", focalLengthMM: 135, rating: 3, rejected: false),
            GearAnalyticsPhotoSample(cameraName: "Sony Alpha 9 III · camera body", lensName: "FE 70-200mm F2.8 GM OSS II", focalLengthMM: 85, rating: 5, rejected: true),
            GearAnalyticsPhotoSample(cameraName: "DJI Osmo Action 5 Pro", lensName: "", focalLengthMM: 16, rating: 4, rejected: false),
        ]

        let analytics = MotorsportAnalyticsEngine.computeGearAnalytics(
            samples: samples,
            lockerItems: [a9iii, lens70200]
        )

        XCTAssertEqual(analytics.totalPhotos, 4)
        XCTAssertEqual(analytics.lenses.first?.label, "FE 70-200mm F2.8 GM OSS II")
        XCTAssertEqual(analytics.lenses.first?.totalShots, 3)
        XCTAssertEqual(analytics.lenses.first?.keeperShots, 1) // rejected 5-star excluded
        XCTAssertEqual(analytics.lenses.first?.matchedLockerItemName, "Sony FE 70-200mm f/2.8 GM OSS II")

        let a9Bucket = analytics.cameras.first { $0.label == "Sony Alpha 9 III" }
        XCTAssertEqual(a9Bucket?.matchedLockerItemName, "Sony Alpha 9 III")

        let focalLabels = Set(analytics.focalLengthRanges.map(\.label))
        XCTAssertTrue(focalLabels.contains("< 24mm"))
        XCTAssertTrue(focalLabels.contains("51–100mm"))
        XCTAssertTrue(focalLabels.contains("101–200mm"))
    }
}
