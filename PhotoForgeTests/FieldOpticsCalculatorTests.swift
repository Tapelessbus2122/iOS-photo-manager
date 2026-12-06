import CoreLocation
import Foundation
import XCTest
@testable import PhotoForge

final class FieldOpticsCalculatorTests: XCTestCase {
    func testSensorProfilesCropMegapixelsAndPixelPitch() {
        let ff = SensorFormatProfile.resolve(from: "Full-Frame", apscCropMode: false)
        XCTAssertEqual(ff.cropFactor, 1.0, accuracy: 0.01)
        XCTAssertEqual(ff.circleOfConfusionMM, 0.030, accuracy: 0.001)
        XCTAssertTrue(ff.supportsAPSCMode)

        let ffCropped = SensorFormatProfile.resolve(from: "Full-Frame", apscCropMode: true)
        XCTAssertEqual(ffCropped.cropFactor, 1.53, accuracy: 0.02)
        XCTAssertEqual(ffCropped.circleOfConfusionMM, 0.020, accuracy: 0.001)

        let croppedMP = SensorFormatProfile.effectiveMegapixels(bodyMegapixels: 61.0, sensorFormat: "Full-Frame", apscCropMode: true)
        XCTAssertEqual(croppedMP, 25.88, accuracy: 0.5)

        let nativeApscMP = SensorFormatProfile.effectiveMegapixels(bodyMegapixels: 26.0, sensorFormat: "APS-C", apscCropMode: true)
        XCTAssertEqual(nativeApscMP, 26.0, accuracy: 0.01)

        for raw in [
            "APS-C / Super35",
            "Micro Four Thirds",
            "1-inch",
            "1/1.1-inch Square CMOS",
            "1/1.3-inch CMOS",
            "1/1.7-inch CMOS",
            "1/2.3-inch CMOS",
            "Medium Format"
        ] {
            let profile = SensorFormatProfile.resolve(from: raw)
            XCTAssertGreaterThan(profile.widthMM, 5.0)
            XCTAssertGreaterThan(profile.heightMM, 4.0)
            XCTAssertGreaterThan(profile.pixelPitchMicrons(megapixels: 24.0), 1.0)
        }
    }

    func testDepthOfFieldHyperfocalAndDiffraction() {
        let ff = SensorFormatProfile.resolve(from: "Full-Frame")

        // 50mm f/2.8 @ 5m -> H ~ 29.81m, finite far limit, near + far span consistent
        let finite = FieldOpticsCalculator.calculateDepthOfField(
            focalLengthMM: 50,
            aperture: 2.8,
            focusDistanceMeters: 5.0,
            sensor: ff,
            megapixels: 24.0
        )
        XCTAssertEqual(finite.hyperfocalMeters, 29.81, accuracy: 0.2)
        XCTAssertLessThan(finite.nearLimitMeters, 5.0)
        XCTAssertNotNil(finite.farLimitMeters)
        XCTAssertGreaterThan(finite.farLimitMeters ?? 0, 5.0)
        XCTAssertFalse(finite.isDiffractionLimited)

        // Focus past hyperfocal -> far limit is infinity (nil)
        let wide = FieldOpticsCalculator.calculateDepthOfField(
            focalLengthMM: 24,
            aperture: 11.0,
            focusDistanceMeters: 5.0,
            sensor: ff,
            megapixels: 61.0
        )
        XCTAssertNil(wide.farLimitMeters)
        XCTAssertNil(wide.totalDepthMeters)
        XCTAssertTrue(wide.isDiffractionLimited)
    }

    func testMotorsportPanningOrderingAndAngleDependence() {
        let ff = SensorFormatProfile.resolve(from: "Full-Frame")
        let broadside = FieldOpticsCalculator.calculatePanning(
            speedKPH: 180,
            distanceMeters: 40,
            approachAngleDegrees: 90,
            focalLengthMM: 200,
            sensor: ff
        )
        XCTAssertGreaterThanOrEqual(broadside.artisticPanSeconds, broadside.sweetSpotPanSeconds)
        XCTAssertGreaterThanOrEqual(broadside.sweetSpotPanSeconds, broadside.safePanSeconds)
        XCTAssertGreaterThanOrEqual(broadside.safePanSeconds, broadside.motionFreezeSeconds)
        XCTAssertGreaterThan(broadside.angularVelocityDegPerSec, 60.0)

        let angled = FieldOpticsCalculator.calculatePanning(
            speedKPH: 180,
            distanceMeters: 40,
            approachAngleDegrees: 30,
            focalLengthMM: 200,
            sensor: ff
        )
        XCTAssertLessThan(angled.angularVelocityDegPerSec, broadside.angularVelocityDegPerSec)
        XCTAssertGreaterThanOrEqual(angled.sweetSpotPanSeconds, broadside.sweetSpotPanSeconds)
    }

    func testSubjectFramingVerdictsAnd70PercentFocalRecommendation() {
        let ff = SensorFormatProfile.resolve(from: "Full-Frame")
        let dims = SubjectPreset.gt3Car.dimensions(orientation: .sideProfile, customWidth: 4.5, customHeight: 1.3)

        let clipped = FieldOpticsCalculator.calculateFraming(
            focalLengthMM: 400,
            distanceMeters: 25,
            sensor: ff,
            subjectWidthMeters: dims.width,
            subjectHeightMeters: dims.height,
            frameOrientation: .landscape
        )
        XCTAssertEqual(clipped.verdict, .clipped)
        XCTAssertGreaterThan(clipped.widthFillPercent, 100.0)

        let tooWide = FieldOpticsCalculator.calculateFraming(
            focalLengthMM: 24,
            distanceMeters: 50,
            sensor: ff,
            subjectWidthMeters: dims.width,
            subjectHeightMeters: dims.height,
            frameOrientation: .landscape
        )
        XCTAssertEqual(tooWide.verdict, .tooWide)

        let idealCheck = FieldOpticsCalculator.calculateFraming(
            focalLengthMM: tooWide.recommendedFocalMMFor70Percent,
            distanceMeters: 50,
            sensor: ff,
            subjectWidthMeters: dims.width,
            subjectHeightMeters: dims.height,
            frameOrientation: .landscape
        )
        XCTAssertEqual(idealCheck.widthFillPercent, 70.0, accuracy: 1.5)
        XCTAssertEqual(idealCheck.verdict, .ideal)
    }

    func testNDExposureBulbAndHandheldAstroNPF() {
        let tenStop = FieldOpticsCalculator.calculateNDExposure(baseShutterSeconds: 1.0 / 125.0, totalStops: 10.0)
        XCTAssertEqual(tenStop.adjustedShutterSeconds, 8.0, accuracy: 0.5)
        XCTAssertFalse(tenStop.requiresBulbMode)

        let longBulb = FieldOpticsCalculator.calculateNDExposure(baseShutterSeconds: 1.0, totalStops: 10.0)
        XCTAssertEqual(longBulb.adjustedShutterSeconds, 1024.0, accuracy: 0.1)
        XCTAssertTrue(longBulb.requiresBulbMode)
        XCTAssertEqual(longBulb.formattedDuration, "17m 04s")

        let ff = SensorFormatProfile.resolve(from: "Full-Frame")
        let astro = FieldOpticsCalculator.calculateHandheldAndAstro(
            focalLengthMM: 24,
            aperture: 1.8,
            sensor: ff,
            megapixels: 33.0,
            bodyIBISStops: 5.5,
            lensHasOSS: false,
            declinationDegrees: 0.0
        )
        XCTAssertGreaterThan(astro.stabilizedHandheldSeconds, astro.reciprocalHandheldSeconds)
        XCTAssertLessThan(astro.npfPinpointSeconds, astro.npfSlightTrailSeconds)
        XCTAssertGreaterThan(astro.rule500Seconds, astro.npfPinpointSeconds)

        let higherDecl = FieldOpticsCalculator.calculateHandheldAndAstro(
            focalLengthMM: 24,
            aperture: 1.8,
            sensor: ff,
            megapixels: 33.0,
            bodyIBISStops: 5.5,
            lensHasOSS: false,
            declinationDegrees: 60.0
        )
        XCTAssertGreaterThan(higherDecl.npfPinpointSeconds, astro.npfPinpointSeconds)
    }

    @MainActor
    func testCalculatorPreferencesPersistenceUnitsAndPinDistance() throws {
        let suiteName = "photoforge.fieldcalc.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = FieldCalculatorPreferences(defaults: defaults)
        prefs.unitSystem = .imperial
        prefs.activeTab = .framing
        prefs.selectedCameraID = "cam-test"
        prefs.selectedLensID = "lens-test"
        prefs.focalLengthMM = 400
        prefs.aperture = 4.0
        prefs.teleconverter = .tc14
        prefs.apscCropMode = true

        let reloaded = FieldCalculatorPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.unitSystem, .imperial)
        XCTAssertEqual(reloaded.activeTab, .framing)
        XCTAssertEqual(reloaded.selectedCameraID, "cam-test")
        XCTAssertEqual(reloaded.selectedLensID, "lens-test")
        XCTAssertEqual(reloaded.focalLengthMM, 400, accuracy: 0.01)
        XCTAssertEqual(reloaded.aperture, 4.0, accuracy: 0.01)
        XCTAssertEqual(reloaded.teleconverter, .tc14)
        XCTAssertTrue(reloaded.apscCropMode)

        let pin = MotorsportPositionPin(
            name: "Turn 1",
            latitude: 36.5844,
            longitude: -121.7533,
            aimTargetLatitude: 36.58485,
            aimTargetLongitude: -121.7533
        )
        XCTAssertEqual(try XCTUnwrap(pin.aimTargetDistanceMeters), 50.0, accuracy: 5.0)
    }
}
