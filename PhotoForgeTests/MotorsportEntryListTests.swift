import Foundation
import XCTest
@testable import PhotoForge

final class MotorsportEntryListTests: XCTestCase {
    func testParseCSVWithBOMAndQuotedFields() throws {
        let csv = "\u{FEFF}car_number,driver,class,team\n#42,\"Doe, Jane\",GT3,Team Apex\n07,Max Speed,GT4,\"Apex, Racing\"\n,Missing Number,GT3,No Team\n"
        let result = try MotorsportEntryListParser.parse(data: Data(csv.utf8), fileExtension: "csv")

        XCTAssertEqual(result.formatLabel, "CSV")
        XCTAssertEqual(result.skippedRows, 1)
        XCTAssertEqual(result.entries.count, 2)
        XCTAssertEqual(result.entries[0].carNumber, "07")
        XCTAssertEqual(result.entries[0].driver, "Max Speed")
        XCTAssertEqual(result.entries[0].carClass, "GT4")
        XCTAssertEqual(result.entries[0].team, "Apex, Racing")
        XCTAssertEqual(result.entries[1].carNumber, "42")
        XCTAssertEqual(result.entries[1].driver, "Doe, Jane")
    }

    func testParseSemicolonAndHeaderlessCSV() throws {
        let semi = "Car;Driver;Category;Entrant\n12;Alex Morgan;LMP2;United\n"
        let semiResult = try MotorsportEntryListParser.parse(data: Data(semi.utf8), fileExtension: "csv")
        XCTAssertEqual(semiResult.entries.first?.carNumber, "12")
        XCTAssertEqual(semiResult.entries.first?.carClass, "LMP2")

        let headerless = "99,Sam Driver,GT3,Fast Team\n"
        let headerlessResult = try MotorsportEntryListParser.parse(data: Data(headerless.utf8), fileExtension: "csv")
        XCTAssertEqual(headerlessResult.entries.first?.carNumber, "99")
        XCTAssertEqual(headerlessResult.entries.first?.driver, "Sam Driver")
        XCTAssertEqual(headerlessResult.entries.first?.carClass, "GT3")
        XCTAssertEqual(headerlessResult.entries.first?.team, "Fast Team")
    }

    func testParseJSONArrayAndWrapperObject() throws {
        let jsonArray = """
        [
          {"carNumber": 24, "drivers": ["Alice", "Bob"], "class": "GTD", "team": "Northstar"}
        ]
        """
        let arrayResult = try MotorsportEntryListParser.parse(data: Data(jsonArray.utf8), fileExtension: "json")
        XCTAssertEqual(arrayResult.formatLabel, "JSON")
        XCTAssertEqual(arrayResult.entries.first?.carNumber, "24")
        XCTAssertEqual(arrayResult.entries.first?.driver, "Alice, Bob")
        XCTAssertEqual(arrayResult.entries.first?.carClass, "GTD")

        let wrapper = """
        {
          "entries": [
            {"no": "#7", "driver": "Charlie", "category": "GT3", "entrant": "Scuderia"}
          ]
        }
        """
        let wrapperResult = try MotorsportEntryListParser.parse(data: Data(wrapper.utf8), fileExtension: "")
        XCTAssertEqual(wrapperResult.formatLabel, "JSON")
        XCTAssertEqual(wrapperResult.entries.first?.carNumber, "7")
        XCTAssertEqual(wrapperResult.entries.first?.driver, "Charlie")
    }

    func testParseEmptyDataThrows() {
        XCTAssertThrowsError(try MotorsportEntryListParser.parse(data: Data(), fileExtension: "csv"))
    }

    func testMergeAndLookup() {
        let existing = [
            MotorsportRosterEntry(carNumber: "07", driver: "Old Driver", team: "Team A", carClass: "GT4"),
            MotorsportRosterEntry(carNumber: "15", driver: "Keep Me", team: "Team B", carClass: "GT3")
        ]
        let incoming = [
            MotorsportRosterEntry(carNumber: "#07", driver: "New Driver", team: "", carClass: "GT4"),
            MotorsportRosterEntry(carNumber: "42", driver: "Added", team: "Team C", carClass: "GTD")
        ]

        let merged = MotorsportEntryListParser.merge(existing: existing, incoming: incoming, replaceExisting: false)
        XCTAssertEqual(merged.count, 3)
        let entry07 = MotorsportEntryListParser.lookup(carNumber: "7", in: merged)
        XCTAssertEqual(entry07?.driver, "New Driver")
        XCTAssertEqual(entry07?.team, "Team A")
        XCTAssertNotNil(MotorsportEntryListParser.lookup(carNumber: "#42", in: merged))

        let replaced = MotorsportEntryListParser.merge(existing: existing, incoming: incoming, replaceExisting: true)
        XCTAssertEqual(replaced.count, 2)
        XCTAssertNil(MotorsportEntryListParser.lookup(carNumber: "15", in: replaced))
    }

    func testEventBackwardCompatibleDecodingAndProfileValidation() throws {
        let legacyEventJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "name": "Spa 24h",
          "track": "Spa-Francorchamps",
          "date": 0
        }
        """
        let decoded = try JSONDecoder().decode(MotorsportEvent.self, from: Data(legacyEventJSON.utf8))
        XCTAssertEqual(decoded.name, "Spa 24h")
        XCTAssertTrue(decoded.sessions.isEmpty)
        XCTAssertTrue(decoded.roster.isEmpty)

        let validProfile = MotorsportProfile(
            events: [decoded],
            tracksidePins: [decoded.id.uuidString: [MotorsportPositionPin(name: "Eau Rouge", latitude: 50.437, longitude: 5.971)]],
            gpxTracks: [:],
            cameraClockOffsets: [:]
        )
        XCTAssertNoThrow(try validProfile.validate())

        let invalidPinProfile = MotorsportProfile(
            events: [decoded],
            tracksidePins: [decoded.id.uuidString: [MotorsportPositionPin(name: "Bad", latitude: 95.0, longitude: 0.0)]],
            gpxTracks: [:],
            cameraClockOffsets: [:]
        )
        XCTAssertThrowsError(try invalidPinProfile.validate())
    }
}
