import CoreLocation
import Foundation
import XCTest
@testable import PhotoForge

final class SolarLunarCalculatorTests: XCTestCase {
    private func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: 0)
        return cal.date(from: comps)!
    }

    func testGeodesicsAndCardinalDirections() {
        XCTAssertEqual(SolarLunarCalculator.normalizedDegrees(-45), 315, accuracy: 0.001)
        XCTAssertEqual(SolarLunarCalculator.normalizedDegrees(405), 45, accuracy: 0.001)
        XCTAssertEqual(SolarLunarCalculator.shortestAngularDifference(350, 10), 20, accuracy: 0.001)
        XCTAssertEqual(SolarLunarCalculator.cardinalDirection(for: 0), "N")
        XCTAssertEqual(SolarLunarCalculator.cardinalDirection(for: 90), "E")
        XCTAssertEqual(SolarLunarCalculator.cardinalDirection(for: 180), "S")
        XCTAssertEqual(SolarLunarCalculator.cardinalDirection(for: 270), "W")

        let origin = CLLocationCoordinate2D(latitude: 36.5844, longitude: -121.7533)
        for bearing in [0.0, 90.0, 180.0, 270.0] {
            let dest = SolarLunarCalculator.destinationCoordinate(
                from: origin,
                bearingDegrees: bearing,
                distanceMeters: 1000
            )
            let computedBearing = SolarLunarCalculator.initialBearing(from: origin, to: dest)
            XCTAssertLessThan(SolarLunarCalculator.shortestAngularDifference(bearing, computedBearing), 0.25)

            let originLoc = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            let destLoc = CLLocation(latitude: dest.latitude, longitude: dest.longitude)
            XCTAssertEqual(originLoc.distance(from: destLoc), 1000, accuracy: 5)
        }
    }

    func testSolarPositionsEquinoxSolsticeSouthernHemisphereAndPolarExtremes() {
        // Vernal Equinox Greenwich noon
        let equinox = SolarLunarCalculator.solarPosition(
            at: utcDate(2026, 3, 20, 12, 7),
            coordinate: CLLocationCoordinate2D(latitude: 51.48, longitude: 0.0)
        )
        XCTAssertEqual(equinox.elevationDegrees, 38.5, accuracy: 1.0)
        XCTAssertEqual(equinox.azimuthDegrees, 180.0, accuracy: 2.0)

        // Summer Solstice Laguna Seca noon
        let lagunaNoon = SolarLunarCalculator.solarPosition(
            at: utcDate(2026, 6, 21, 20, 9),
            coordinate: CLLocationCoordinate2D(latitude: 36.5844, longitude: -121.7533)
        )
        XCTAssertEqual(lagunaNoon.elevationDegrees, 76.85, accuracy: 1.0)
        XCTAssertEqual(lagunaNoon.azimuthDegrees, 180.0, accuracy: 2.0)

        // Winter Solstice Spa noon
        let spaWinter = SolarLunarCalculator.solarPosition(
            at: utcDate(2026, 12, 21, 11, 34),
            coordinate: CLLocationCoordinate2D(latitude: 50.4372, longitude: 5.9714)
        )
        XCTAssertEqual(spaWinter.elevationDegrees, 16.1, accuracy: 1.0)
        XCTAssertEqual(spaWinter.azimuthDegrees, 180.0, accuracy: 2.0)

        // Southern Hemisphere Summer Melbourne noon (sun is North)
        let melbourneNoon = SolarLunarCalculator.solarPosition(
            at: utcDate(2026, 12, 21, 2, 20),
            coordinate: CLLocationCoordinate2D(latitude: -37.8497, longitude: 144.968)
        )
        XCTAssertEqual(melbourneNoon.elevationDegrees, 75.6, accuracy: 1.0)
        XCTAssertLessThan(SolarLunarCalculator.shortestAngularDifference(melbourneNoon.azimuthDegrees, 0), 5.0)

        // Polar Circle extremes (Svalbard 78.22N) must stay finite with nil sunrise/sunset during solstice
        let svalbard = CLLocationCoordinate2D(latitude: 78.2232, longitude: 15.6267)
        let tz = TimeZone(identifier: "Arctic/Longyearbyen") ?? TimeZone(secondsFromGMT: 3600)!
        let summerPolar = SolarLunarCalculator.dailySolarSchedule(for: utcDate(2026, 6, 21, 12, 0), coordinate: svalbard, timeZone: tz)
        XCTAssertTrue(summerPolar.solarNoonElevationDegrees.isFinite)
        XCTAssertNil(summerPolar.sunrise)
        XCTAssertNil(summerPolar.sunset)
        XCTAssertEqual(summerPolar.daylightDurationSeconds ?? 0, 86_400, accuracy: 1)

        let winterPolar = SolarLunarCalculator.dailySolarSchedule(for: utcDate(2026, 12, 21, 12, 0), coordinate: svalbard, timeZone: tz)
        XCTAssertTrue(winterPolar.solarNoonElevationDegrees.isFinite)
        XCTAssertLessThan(winterPolar.solarNoonElevationDegrees, 0)
        XCTAssertNil(winterPolar.sunrise)
        XCTAssertNil(winterPolar.sunset)
    }

    func testDailySolarScheduleOrderingAndLunarPhases() throws {
        let silverstone = CLLocationCoordinate2D(latitude: 52.0786, longitude: -1.0169)
        let ukTZ = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let schedule = SolarLunarCalculator.dailySolarSchedule(
            for: utcDate(2026, 6, 21, 12, 0),
            coordinate: silverstone,
            timeZone: ukTZ
        )

        let civilDawn = try XCTUnwrap(schedule.civilDawn)
        let sunrise = try XCTUnwrap(schedule.sunrise)
        let goldenAmEnd = try XCTUnwrap(schedule.morningGoldenHourEnd)
        let goldenPmStart = try XCTUnwrap(schedule.afternoonGoldenHourStart)
        let sunset = try XCTUnwrap(schedule.sunset)
        let civilDusk = try XCTUnwrap(schedule.civilDusk)

        XCTAssertLessThan(civilDawn, sunrise)
        XCTAssertLessThan(sunrise, goldenAmEnd)
        XCTAssertLessThan(goldenAmEnd, schedule.solarNoon)
        XCTAssertLessThan(schedule.solarNoon, goldenPmStart)
        XCTAssertLessThan(goldenPmStart, sunset)
        XCTAssertLessThan(sunset, civilDusk)

        let sunriseAz = try XCTUnwrap(schedule.sunriseAzimuthDegrees)
        let sunsetAz = try XCTUnwrap(schedule.sunsetAzimuthDegrees)
        XCTAssertLessThan(sunriseAz, 90)
        XCTAssertGreaterThan(sunsetAz, 270)
        XCTAssertGreaterThanOrEqual(schedule.quickJumpEvents.count, 5)

        // Lunar Full Moon & New Moon
        let laguna = CLLocationCoordinate2D(latitude: 36.5844, longitude: -121.7533)
        let ptz = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))

        let fullMoon = SolarLunarCalculator.lunarSnapshot(at: utcDate(2026, 6, 29, 23, 57), coordinate: laguna, timeZone: ptz)
        XCTAssertGreaterThan(fullMoon.illuminationFraction, 0.98)
        XCTAssertEqual(fullMoon.phaseName, "Full Moon")
        XCTAssertTrue(fullMoon.elevationDegrees.isFinite)
        XCTAssertTrue(fullMoon.azimuthDegrees.isFinite)

        let newMoon = SolarLunarCalculator.lunarSnapshot(at: utcDate(2026, 6, 15, 2, 54), coordinate: laguna, timeZone: ptz)
        XCTAssertLessThan(newMoon.illuminationFraction, 0.02)
        XCTAssertEqual(newMoon.phaseName, "New Moon")
        XCTAssertGreaterThanOrEqual(newMoon.illuminationPercent, 0)
        XCTAssertLessThanOrEqual(newMoon.illuminationPercent, 100)
    }

    func testDirectionalLightingAndSessionWindowSampling() {
        let now = Date()
        let lowSouthSun = SolarPosition(
            date: now,
            azimuthDegrees: 180,
            elevationDegrees: 15,
            shadowAzimuthDegrees: 0,
            shadowLengthFactor: 3.7,
            phase: .daylight
        )
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: lowSouthSun, aimBearingDegrees: 0).quality, .frontlit)
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: lowSouthSun, aimBearingDegrees: 45).quality, .threeQuarterFrontlit)
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: lowSouthSun, aimBearingDegrees: 90).quality, .sidelit)
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: lowSouthSun, aimBearingDegrees: 145).quality, .threeQuarterBacklit)
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: lowSouthSun, aimBearingDegrees: 180).quality, .flareRisk)

        let highSun = SolarPosition(
            date: now,
            azimuthDegrees: 180,
            elevationDegrees: 70,
            shadowAzimuthDegrees: 0,
            shadowLengthFactor: 0.36,
            phase: .harshMidday
        )
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: highSun, aimBearingDegrees: 180).quality, .overhead)

        let blueHourSun = SolarPosition(
            date: now,
            azimuthDegrees: 290,
            elevationDegrees: -3.0,
            shadowAzimuthDegrees: 110,
            shadowLengthFactor: nil,
            phase: .blueHour
        )
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: blueHourSun, aimBearingDegrees: 90).quality, .blueHour)

        let nightSun = SolarPosition(
            date: now,
            azimuthDegrees: 330,
            elevationDegrees: -15.0,
            shadowAzimuthDegrees: 150,
            shadowLengthFactor: nil,
            phase: .night
        )
        XCTAssertEqual(SolarLunarCalculator.assessLighting(sun: nightSun, aimBearingDegrees: 90).quality, .night)

        // Session window spanning afternoon golden hour into night at Le Mans
        let leMans = CLLocationCoordinate2D(latitude: 47.9378, longitude: 0.2255)
        let duskWindow = SolarLunarCalculator.assessSessionWindow(
            start: utcDate(2026, 6, 13, 17, 0),
            end: utcDate(2026, 6, 13, 22, 30),
            coordinate: leMans,
            aimBearingDegrees: 90
        )
        XCTAssertTrue(duskWindow.overlapsGoldenHour)
        XCTAssertTrue(duskWindow.overlapsTwilightOrNight)
        XCTAssertLessThan(duskWindow.minElevationDegrees, -0.833)

        let daytimeWindow = SolarLunarCalculator.assessSessionWindow(
            start: utcDate(2026, 6, 13, 10, 0),
            end: utcDate(2026, 6, 13, 14, 0),
            coordinate: leMans,
            aimBearingDegrees: 0
        )
        XCTAssertFalse(daytimeWindow.overlapsTwilightOrNight)
    }

    func testRaceCircuitDatabaseCompletenessAndMatching() {
        XCTAssertEqual(RaceCircuitDatabase.allCircuits.count, 42)
        let ids = RaceCircuitDatabase.allCircuits.map(\.id)
        XCTAssertEqual(Set(ids).count, 42)

        for circuit in RaceCircuitDatabase.allCircuits {
            XCTAssertTrue((-90...90).contains(circuit.latitude), "Bad latitude on \(circuit.id)")
            XCTAssertTrue((-180...180).contains(circuit.longitude), "Bad longitude on \(circuit.id)")
            XCTAssertNotNil(TimeZone(identifier: circuit.timeZoneIdentifier), "Invalid TZ \(circuit.timeZoneIdentifier) on \(circuit.id)")
        }

        XCTAssertEqual(RaceCircuitDatabase.match(trackName: "Spa")?.id, "spa-francorchamps")
        XCTAssertEqual(RaceCircuitDatabase.match(trackName: "WeatherTech Raceway Laguna Seca")?.id, "laguna-seca")
        XCTAssertEqual(RaceCircuitDatabase.match(trackName: "Monza")?.id, "monza")
        XCTAssertEqual(RaceCircuitDatabase.match(trackName: "Suzuka Circuit")?.id, "suzuka")
        XCTAssertEqual(RaceCircuitDatabase.match(trackName: "COTA")?.id, "cota")
        XCTAssertNil(RaceCircuitDatabase.match(trackName: "Unknown Backyard Dirt Oval 999"))
    }

    @MainActor
    func testBackwardCompatibleCodableModelsAndAppSnapshotRoundTrip() throws {
        // Legacy JSON without coordinates, schedule, or aim fields
        let legacyEventJSON = Data("""
        {
          "name": "Legacy 24h",
          "track": "Spa",
          "date": 780000000
        }
        """.utf8)
        let legacyEvent = try JSONDecoder().decode(MotorsportEvent.self, from: legacyEventJSON)
        XCTAssertNil(legacyEvent.latitude)
        XCTAssertNil(legacyEvent.longitude)
        XCTAssertNil(legacyEvent.timeZoneIdentifier)
        XCTAssertNil(legacyEvent.coordinate)

        let legacySessionJSON = Data("""
        {
          "name": "Warmup"
        }
        """.utf8)
        let legacySession = try JSONDecoder().decode(MotorsportSession.self, from: legacySessionJSON)
        XCTAssertNil(legacySession.scheduledStart)
        XCTAssertNil(legacySession.scheduledEnd)

        let legacyPinJSON = Data("""
        {
          "name": "Eau Rouge",
          "latitude": 50.4437,
          "longitude": 5.9708
        }
        """.utf8)
        let legacyPin = try JSONDecoder().decode(MotorsportPositionPin.self, from: legacyPinJSON)
        XCTAssertNil(legacyPin.aimBearingDegrees)
        XCTAssertNil(legacyPin.effectiveAimBearingDegrees)

        // Full encode/decode round-trip + AppBackupSnapshot preservation
        let sessionStart = utcDate(2026, 6, 13, 18, 30)
        let sessionEnd = utcDate(2026, 6, 13, 21, 0)
        let session = MotorsportSession(name: "Qualifying", scheduledStart: sessionStart, scheduledEnd: sessionEnd)
        let event = MotorsportEvent(
            name: "Le Mans 2026",
            track: "Circuit de la Sarthe",
            date: utcDate(2026, 6, 13, 0, 0),
            endDate: utcDate(2026, 6, 14, 0, 0),
            latitude: 47.9378,
            longitude: 0.2255,
            timeZoneIdentifier: "Europe/Paris",
            sessions: [session]
        )
        let pin = MotorsportPositionPin(
            name: "Tertre Rouge",
            latitude: 47.9571,
            longitude: 0.2194,
            aimBearingDegrees: 145,
            aimTargetLatitude: 47.954,
            aimTargetLongitude: 0.222
        )
        XCTAssertNotNil(pin.effectiveAimBearingDegrees)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("photoforge-light-snap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let gearStore = GearPlannerStore(storageURL: tmpDir.appendingPathComponent("gear.json"))
        let createdList = gearStore.createList(
            title: "Le Mans Night Stint",
            shootDate: event.date,
            location: "Le Mans",
            linkedMotorsportEventID: event.id,
            locationLatitude: 47.9378,
            locationLongitude: 0.2255,
            timeZoneIdentifier: "Europe/Paris",
            defaultAimBearingDegrees: 120
        )

        let profile = MotorsportProfile(
            events: [event],
            tracksidePins: [event.id.uuidString: [pin]],
            gpxTracks: [:],
            cameraClockOffsets: [:]
        )
        XCTAssertNoThrow(try profile.validate())

        let snapshot = PhotoForgeAppSnapshot(
            appVersion: "1.11.2",
            gearPlanner: gearStore.currentSnapshot(),
            motorsportProfile: profile,
            motorsportMetadataPresets: [],
            backupPresets: [],
            transferHistory: [],
            serverProfiles: [],
            appearance: AppearancePreferencesSnapshot(
                themePreset: .carbon,
                customAccentHex: "#E8874B",
                backgroundOpacity: 0.7,
                backgroundBlur: 0
            ),
            groupRawCompanionPairs: false
        )

        let encoded = try AppBackupSnapshotManager.encodeSnapshot(snapshot)
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        let decoded = try isoDecoder.decode(PhotoForgeAppSnapshot.self, from: encoded)

        let decodedEvent = try XCTUnwrap(decoded.motorsportProfile?.events.first)
        XCTAssertEqual(decodedEvent.latitude ?? 0, 47.9378, accuracy: 0.0001)
        XCTAssertEqual(decodedEvent.longitude ?? 0, 0.2255, accuracy: 0.0001)
        XCTAssertEqual(decodedEvent.timeZoneIdentifier, "Europe/Paris")
        XCTAssertEqual(decodedEvent.sessions.first?.scheduledStart, sessionStart)
        XCTAssertEqual(decodedEvent.sessions.first?.scheduledEnd, sessionEnd)

        let decodedPin = try XCTUnwrap(decoded.motorsportProfile?.tracksidePins[event.id.uuidString]?.first)
        XCTAssertEqual(decodedPin.aimBearingDegrees ?? -1, 145, accuracy: 0.01)
        XCTAssertEqual(decodedPin.aimTargetLatitude ?? -1, 47.954, accuracy: 0.0001)

        let decodedList = try XCTUnwrap(decoded.gearPlanner?.lists.first { $0.id == createdList.id })
        XCTAssertEqual(decodedList.locationLatitude ?? -1, 47.9378, accuracy: 0.0001)
        XCTAssertEqual(decodedList.locationLongitude ?? -1, 0.2255, accuracy: 0.0001)
        XCTAssertEqual(decodedList.timeZoneIdentifier, "Europe/Paris")
        XCTAssertEqual(decodedList.defaultAimBearingDegrees ?? -1, 120, accuracy: 0.01)
    }

    func testGearKitAnalyzerLightAdvisories() {
        let slowLens = GearChecklistEntry(
            name: "Sony FE 200-600mm f/5.6-6.3 G OSS",
            category: .lens,
            quantity: 1,
            specs: GearSpecs(mountSystem: "Sony E", sensorFormat: "Full-Frame", focalLengthMinMM: 200, focalLengthMaxMM: 600, maxApertureWide: 5.6)
        )
        let slowList = GearPackingList(title: "Day vs Night Test", entries: [slowLens])

        // Daytime emits zero light advisories
        let dayReport = GearKitAnalyzer.analyze(
            list: slowList,
            lightContext: GearKitLightContext(overlapsTwilightOrNight: false, overlapsGoldenHour: false)
        )
        XCTAssertTrue(dayReport.issues.filter { $0.id.hasPrefix("light-") }.isEmpty)

        // Twilight/night emits all 3 info-only advisories
        let nightReport = GearKitAnalyzer.analyze(
            list: slowList,
            lightContext: GearKitLightContext(overlapsTwilightOrNight: true, overlapsGoldenHour: true, minElevationDegrees: -8.0)
        )
        let lightIssues = nightReport.issues.filter { $0.id.hasPrefix("light-") }
        XCTAssertEqual(Set(lightIssues.map(\.id)), ["light-fast-glass", "light-support", "light-power"])
        XCTAssertTrue(lightIssues.allSatisfy { $0.severity == .info })
        XCTAssertEqual(nightReport.criticalCount, 0)
        XCTAssertEqual(nightReport.warningCount, 0)

        // Prepared night kit emits none
        let preparedList = GearPackingList(
            title: "Night Ready",
            entries: [
                GearChecklistEntry(
                    name: "Sony FE 70-200mm f/2.8 GM OSS II",
                    category: .lens,
                    specs: GearSpecs(mountSystem: "Sony E", sensorFormat: "Full-Frame", focalLengthMinMM: 70, focalLengthMaxMM: 200, maxApertureWide: 2.8)
                ),
                GearChecklistEntry(name: "Carbon Monopod", category: .support),
                GearChecklistEntry(name: "NP-FZ100 Battery", category: .power, quantity: 2),
            ]
        )
        let preparedReport = GearKitAnalyzer.analyze(
            list: preparedList,
            lightContext: GearKitLightContext(overlapsTwilightOrNight: true)
        )
        XCTAssertTrue(preparedReport.issues.filter { $0.id.hasPrefix("light-") }.isEmpty)
    }
}
