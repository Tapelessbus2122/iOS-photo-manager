import CryptoKit
import Foundation
import ImageIO
import MapKit
import SwiftUI
import UIKit

struct MotorsportEvent: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var track: String
    var date: Date
    var endDate: Date? = nil
    var sessions: [MotorsportSession] = []
    var roster: [MotorsportRosterEntry] = []

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case track
        case date
        case endDate
        case sessions
        case roster
    }

    init(id: UUID = UUID(),
         name: String,
         track: String,
         date: Date,
         endDate: Date? = nil,
         sessions: [MotorsportSession] = [],
         roster: [MotorsportRosterEntry] = []) {
        self.id = id
        self.name = name
        self.track = track
        self.date = date
        self.endDate = endDate
        self.sessions = sessions
        self.roster = roster
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        track = try container.decode(String.self, forKey: .track)
        date = try container.decode(Date.self, forKey: .date)
        endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
        sessions = try container.decodeIfPresent([MotorsportSession].self, forKey: .sessions) ?? []
        roster = try container.decodeIfPresent([MotorsportRosterEntry].self, forKey: .roster) ?? []
    }

    var dateSummary: String {
        let start = date.formatted(date: .abbreviated, time: .omitted)
        guard let endDate, !Calendar.current.isDate(date, inSameDayAs: endDate) else {
            return start
        }
        return "\(start) – \(endDate.formatted(date: .abbreviated, time: .omitted))"
    }

    var isArchived: Bool {
        let lastDay = Calendar.current.startOfDay(for: endDate ?? date)
        return lastDay < Calendar.current.startOfDay(for: Date())
    }

    var folderName: String {
        "\(Self.folderComponent(name))-\(id.uuidString.prefix(8).lowercased())"
    }

    private static func folderComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let result = value.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(result).split(separator: "-").joined(separator: "-")
        return collapsed.isEmpty ? "event" : String(collapsed.prefix(48))
    }
}

struct MotorsportSession: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var annotations: [String: MotorsportPhotoMetadata] = [:]

    var folderName: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let characters = name.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let component = String(characters).split(separator: "-").joined(separator: "-")
        return "\(component.isEmpty ? "session" : String(component.prefix(48)))-\(id.uuidString.prefix(8).lowercased())"
    }
}

enum MotorsportColorLabel: String, Codable, CaseIterable, Identifiable, Equatable, Hashable {
    case red
    case orange
    case yellow
    case green
    case blue
    case purple

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        }
    }
}

struct MotorsportPhotoMetadata: Codable, Equatable {
    var rating = 0
    var colorLabel: MotorsportColorLabel?
    var rejected = false
    var driver = ""
    var carNumber = ""
    var carClass = ""
    var position = ""
}

struct MotorsportMetadataPreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var metadata: MotorsportPhotoMetadata
}

struct MotorsportPhoto: Identifiable {
    let url: URL
    let metadata: MotorsportPhotoMetadata
    let captureDate: Date
    let hasEXIFCaptureDate: Bool
    let coordinate: CLLocationCoordinate2D?
    let camera: MotorsportCameraIdentity
    let captureSettings: MotorsportCaptureSettings
    let clockOffset: Int

    var id: String { url.path }
    var correctedCaptureDate: Date { captureDate.addingTimeInterval(TimeInterval(clockOffset)) }
}

struct MotorsportCaptureSettings: Equatable {
    let iso: Int?
    let shutterSpeed: Double?
    let aperture: Double?
    let focalLength: Double?
    let lens: String?
}

struct MotorsportCameraIdentity: Identifiable, Hashable {
    let id: String
    let displayName: String
    let hasBodySerial: Bool
}

struct MotorsportPositionPin: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct MotorsportImportCandidate: Identifiable {
    let url: URL
    let digest: String
    let isDuplicate: Bool

    var id: String { url.path }
}

struct MotorsportImportPlan {
    let sessionID: UUID
    let sessionName: String
    let candidates: [MotorsportImportCandidate]
    let unsupportedNames: [String]
    let pickedFileCopies: [URL]

    var duplicateCandidates: [MotorsportImportCandidate] {
        candidates.filter(\.isDuplicate)
    }

    var duplicateSummary: String {
        let names = duplicateCandidates.prefix(5).map { $0.url.lastPathComponent }
        let remaining = duplicateCandidates.count - names.count
        let suffix = remaining > 0 ? " and \(remaining) more" : ""
        let count = duplicateCandidates.count
        let noun = count == 1 ? "photo matches" : "photos match"
        return "\(count) \(noun) content already in this Motorsport library. Import anyway?\n\n\(names.joined(separator: "\n"))\(suffix)"
    }
}

struct MotorsportRenamePreview: Identifiable {
    let sourceURL: URL
    let targetName: String
    let collision: Bool

    var id: String { sourceURL.path }
}

struct MotorsportBackupTarget: Hashable {
    let location: StorageLocation
    let path: String
}

struct MotorsportBackupSummary {
    var verifiedCopies = 0
    var alreadyVerified = 0
    var failures: [String] = []
}

struct MotorsportProfile: Codable {
    static let formatIdentifier = "com.tapelessbus.photoforge.motorsport-profile"
    static let currentVersion = 1

    let format: String
    let version: Int
    let exportedAt: Date
    let events: [MotorsportEvent]
    let tracksidePins: [String: [MotorsportPositionPin]]
    let gpxTracks: [String: [GPXTrackPoint]]
    let cameraClockOffsets: [String: [String: Int]]

    init(events: [MotorsportEvent],
         tracksidePins: [String: [MotorsportPositionPin]],
         gpxTracks: [String: [GPXTrackPoint]],
         cameraClockOffsets: [String: [String: Int]]) {
        format = Self.formatIdentifier
        version = Self.currentVersion
        exportedAt = Date()
        self.events = events
        self.tracksidePins = tracksidePins
        self.gpxTracks = gpxTracks
        self.cameraClockOffsets = cameraClockOffsets
    }

    func validate() throws {
        guard format == Self.formatIdentifier else {
            throw RemoteError.protocolError("This file is not a PhotoForge Motorsport profile.")
        }
        guard version == Self.currentVersion else {
            throw RemoteError.protocolError("This Motorsport profile version is not supported.")
        }
        guard !events.isEmpty else {
            throw RemoteError.protocolError("This Motorsport profile contains no events.")
        }

        let eventIDs = events.map(\.id)
        guard Set(eventIDs).count == eventIDs.count else {
            throw RemoteError.protocolError("This Motorsport profile contains duplicate events.")
        }
        for event in events {
            let sessionIDs = event.sessions.map(\.id)
            guard Set(sessionIDs).count == sessionIDs.count else {
                throw RemoteError.protocolError("Event “\(event.name)” contains duplicate sessions.")
            }
        }

        let allowedEventKeys = Set(eventIDs.map(\.uuidString))
        let metadataKeys = Set(tracksidePins.keys)
            .union(gpxTracks.keys)
            .union(cameraClockOffsets.keys)
        guard metadataKeys.isSubset(of: allowedEventKeys) else {
            throw RemoteError.protocolError("This Motorsport profile contains data for an unknown event.")
        }
        for pin in tracksidePins.values.flatMap({ $0 }) {
            guard pin.latitude.isFinite, (-90...90).contains(pin.latitude),
                  pin.longitude.isFinite, (-180...180).contains(pin.longitude) else {
                throw RemoteError.protocolError("This Motorsport profile contains an invalid map pin.")
            }
        }
        for points in gpxTracks.values {
            guard !points.isEmpty else {
                throw RemoteError.protocolError("This Motorsport profile contains an empty GPX route.")
            }
            for point in points {
                guard point.latitude.isFinite, (-90...90).contains(point.latitude),
                      point.longitude.isFinite, (-180...180).contains(point.longitude) else {
                    throw RemoteError.protocolError("This Motorsport profile contains an invalid GPX route.")
                }
            }
        }
        for offsets in cameraClockOffsets.values {
            guard offsets.values.allSatisfy({ (-86_400...86_400).contains($0) }) else {
                throw RemoteError.protocolError("This Motorsport profile contains an invalid camera clock offset.")
            }
        }
    }
}

struct MotorsportProfileImportSummary {
    let addedEvents: Int
    let mergedEvents: Int
    let importedPins: Int
    let importedRoutes: Int
    let importedClockOffsets: Int

    var message: String {
        let addedLabel = addedEvents == 1 ? "new event" : "new events"
        let mergedLabel = mergedEvents == 1 ? "existing event merged" : "existing events merged"
        return "Profile imported: \(addedEvents) \(addedLabel), \(mergedEvents) \(mergedLabel), "
            + "\(importedPins) map pins, \(importedRoutes) GPX routes, and "
            + "\(importedClockOffsets) camera clock offsets."
    }
}

private enum MotorsportFileError: LocalizedError {
    case noEventOrSession
    case invalidTemplate(String)
    case renameCollision(String)
    case backupConflict(String)
    case invalidBackupTargets

    var errorDescription: String? {
        switch self {
        case .noEventOrSession:
            return "Create or select a race event and session first."
        case .invalidTemplate(let message):
            return message
        case .renameCollision(let name):
            return "The rename would overwrite or duplicate “\(name)”. Change the template before applying it."
        case .backupConflict(let name):
            return "A different file named “\(name)” already exists at the backup destination. It was left unchanged."
        case .invalidBackupTargets:
            return "Choose two different backup destinations."
        }
    }
}

@MainActor
final class MotorsportLibrary: ObservableObject {
    static let shared = MotorsportLibrary()

    @Published private(set) var events: [MotorsportEvent] = []
    @Published private(set) var photos: [MotorsportPhoto] = []
    @Published private(set) var selectedEventID: UUID?
    @Published private(set) var selectedSessionID: UUID?
    @Published private(set) var metadataPresets: [MotorsportMetadataPreset] = []
    @Published private(set) var trackPoints: [GPXTrackPoint] = []
    @Published private(set) var tracksidePins: [MotorsportPositionPin] = []
    @Published private(set) var cameraClockOffsets: [String: Int] = [:]
    @Published private(set) var isBackingUp = false
    @Published private(set) var backupStatus = ""
    @Published private(set) var isImporting = false
    @Published private(set) var importStatus = ""
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private let fileManager = FileManager.default
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var pinsByEvent: [String: [MotorsportPositionPin]] = [:]
    private var clockOffsetsByEvent: [String: [String: Int]] = [:]
    private let supportedPhotoExtensions: Set<String> = [
        "arw", "cr2", "cr3", "dng", "heic", "jpeg", "jpg", "nef", "orf",
        "png", "raf", "rw2", "tif", "tiff"
    ]

    init() {
        do {
            try fileManager.createDirectory(at: Self.libraryRoot, withIntermediateDirectories: true)
            let data = try? Data(contentsOf: Self.catalogURL)
            if let data {
                events = try JSONDecoder().decode([MotorsportEvent].self, from: data)
            }
            if let presetData = try? Data(contentsOf: Self.presetsURL) {
                metadataPresets = try JSONDecoder().decode([MotorsportMetadataPreset].self, from: presetData)
            }
            if fileManager.fileExists(atPath: Self.tracksidePinsURL.path) {
                let pinData = try Data(contentsOf: Self.tracksidePinsURL)
                pinsByEvent = try JSONDecoder().decode([String: [MotorsportPositionPin]].self, from: pinData)
            }
            if fileManager.fileExists(atPath: Self.cameraClockOffsetsURL.path) {
                let offsetData = try Data(contentsOf: Self.cameraClockOffsetsURL)
                clockOffsetsByEvent = try JSONDecoder().decode([String: [String: Int]].self, from: offsetData)
            }
            selectedEventID = events.first?.id
            selectedSessionID = events.first?.sessions.first?.id
            cameraClockOffsets = selectedEventID.flatMap { clockOffsetsByEvent[$0.uuidString] } ?? [:]
            do {
                try loadTracksideData(for: selectedEventID)
            } catch {
                errorMessage = error.localizedDescription
            }
            try refreshPhotos()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    static var libraryRoot: URL {
        LocalStore.root.appendingPathComponent("MotorsportLibrary", isDirectory: true)
    }

    private static var catalogURL: URL {
        libraryRoot.appendingPathComponent("catalog.json")
    }

    private static var presetsURL: URL {
        libraryRoot.appendingPathComponent("metadata-presets.json")
    }

    private static var tracksidePinsURL: URL {
        libraryRoot.appendingPathComponent("trackside-positions.json")
    }

    private static var cameraClockOffsetsURL: URL {
        libraryRoot.appendingPathComponent("camera-clock-offsets.json")
    }

    var selectedEvent: MotorsportEvent? {
        events.first { $0.id == selectedEventID }
    }

    var selectedSession: MotorsportSession? {
        selectedEvent?.sessions.first { $0.id == selectedSessionID }
    }

    func makeProfileExportFile() throws -> URL {
        guard !events.isEmpty else {
            throw RemoteError.protocolError("Create a Motorsport event before exporting a profile.")
        }

        var gpxTracks: [String: [GPXTrackPoint]] = [:]
        for event in events {
            let points = try GPXTrackStore.load(forEventID: event.id)
            if !points.isEmpty {
                gpxTracks[event.id.uuidString] = points
            }
        }
        let profile = MotorsportProfile(events: events,
                                        tracksidePins: pinsByEvent,
                                        gpxTracks: gpxTracks,
                                        cameraClockOffsets: clockOffsetsByEvent)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profile)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-Motorsport-Profile-\(UUID().uuidString).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    func loadProfile(from url: URL) throws -> MotorsportProfile {
        let profile = try JSONDecoder().decode(MotorsportProfile.self, from: Data(contentsOf: url))
        try profile.validate()
        return profile
    }

    func importProfile(_ profile: MotorsportProfile) throws -> MotorsportProfileImportSummary {
        try profile.validate()
        guard !isBackingUp, !isImporting else {
            throw RemoteError.protocolError("Wait for the current Motorsport operation to finish before importing a profile.")
        }

        isImporting = true
        importStatus = "Importing Motorsport profile…"
        defer {
            isImporting = false
            importStatus = ""
        }

        var updatedEvents = events
        var addedEvents = 0
        var mergedEvents = 0
        for importedEvent in profile.events {
            if let index = updatedEvents.firstIndex(where: { $0.id == importedEvent.id }) {
                var sessions = updatedEvents[index].sessions
                for importedSession in importedEvent.sessions {
                    if let sessionIndex = sessions.firstIndex(where: { $0.id == importedSession.id }) {
                        var mergedSession = importedSession
                        mergedSession.annotations = sessions[sessionIndex].annotations
                            .merging(importedSession.annotations) { _, imported in imported }
                        sessions[sessionIndex] = mergedSession
                    } else {
                        sessions.append(importedSession)
                    }
                }
                var mergedEvent = importedEvent
                mergedEvent.sessions = sessions
                mergedEvent.roster = MotorsportEntryListParser.merge(
                    existing: updatedEvents[index].roster,
                    incoming: importedEvent.roster,
                    replaceExisting: false
                )
                updatedEvents[index] = mergedEvent
                mergedEvents += 1
            } else {
                updatedEvents.append(importedEvent)
                addedEvents += 1
            }
        }

        var updatedPins = pinsByEvent
        var importedPins = 0
        for (eventKey, importedEventPins) in profile.tracksidePins {
            var pins = updatedPins[eventKey] ?? []
            for importedPin in importedEventPins {
                if let index = pins.firstIndex(where: { $0.id == importedPin.id }) {
                    pins[index] = importedPin
                } else {
                    pins.append(importedPin)
                }
                importedPins += 1
            }
            updatedPins[eventKey] = pins
        }

        var updatedClockOffsets = clockOffsetsByEvent
        var importedClockOffsets = 0
        for (eventKey, importedOffsets) in profile.cameraClockOffsets {
            var offsets = updatedClockOffsets[eventKey] ?? [:]
            for (cameraID, offset) in importedOffsets {
                offsets[cameraID] = offset
                importedClockOffsets += 1
            }
            updatedClockOffsets[eventKey] = offsets
        }

        for (eventKey, points) in profile.gpxTracks {
            guard let eventID = UUID(uuidString: eventKey) else {
                throw RemoteError.protocolError("This Motorsport profile contains an invalid event identifier.")
            }
            try GPXTrackStore.save(points, forEventID: eventID)
        }
        try persistTracksidePins(updatedPins)
        try persistCameraClockOffsets(updatedClockOffsets)
        try persist(updatedEvents)

        events = updatedEvents
        pinsByEvent = updatedPins
        clockOffsetsByEvent = updatedClockOffsets
        if let selectedEventID,
           let selectedEvent = updatedEvents.first(where: { $0.id == selectedEventID }) {
            if !selectedEvent.sessions.contains(where: { $0.id == selectedSessionID }) {
                selectedSessionID = selectedEvent.sessions.first?.id
            }
        } else {
            selectedEventID = profile.events.first?.id ?? updatedEvents.first?.id
            selectedSessionID = updatedEvents.first(where: { $0.id == selectedEventID })?.sessions.first?.id
        }
        cameraClockOffsets = selectedEventID.flatMap { updatedClockOffsets[$0.uuidString] } ?? [:]
        try loadTracksideData(for: selectedEventID)
        try refreshPhotos()

        return MotorsportProfileImportSummary(addedEvents: addedEvents,
                                              mergedEvents: mergedEvents,
                                              importedPins: importedPins,
                                              importedRoutes: profile.gpxTracks.count,
                                              importedClockOffsets: importedClockOffsets)
    }

    var bannerText: String? {
        if isImporting { return importStatus }
        return isBackingUp ? backupStatus : nil
    }

    var sessionFolder: URL? {
        guard let event = selectedEvent, let session = selectedSession else { return nil }
        return Self.libraryRoot
            .appendingPathComponent(event.id.uuidString, isDirectory: true)
            .appendingPathComponent(session.id.uuidString, isDirectory: true)
    }

    func selectEvent(_ id: UUID) {
        guard let event = events.first(where: { $0.id == id }) else { return }
        selectedEventID = id
        selectedSessionID = event.sessions.first?.id
        cameraClockOffsets = clockOffsetsByEvent[id.uuidString] ?? [:]
        trackPoints = []
        tracksidePins = []
        do {
            try loadTracksideData(for: id)
        } catch {
            errorMessage = error.localizedDescription
        }
        do {
            try refreshPhotos()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectSession(_ id: UUID) {
        guard selectedEvent?.sessions.contains(where: { $0.id == id }) == true else { return }
        selectedSessionID = id
        do {
            try refreshPhotos()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clockOffset(for cameraID: String) -> Int {
        cameraClockOffsets[cameraID] ?? 0
    }

    func setCameraClockOffset(_ seconds: Int, for cameraID: String) throws {
        guard (-86_400...86_400).contains(seconds) else {
            throw MotorsportFileError.invalidTemplate("Camera clock offsets must be within 24 hours.")
        }
        guard let eventID = selectedEventID else { throw MotorsportFileError.noEventOrSession }
        let eventKey = eventID.uuidString
        let previousOffsets = clockOffsetsByEvent[eventKey] ?? [:]
        var updatedOffsets = previousOffsets
        if seconds == 0 {
            updatedOffsets.removeValue(forKey: cameraID)
        } else {
            updatedOffsets[cameraID] = seconds
        }
        clockOffsetsByEvent[eventKey] = updatedOffsets
        cameraClockOffsets = updatedOffsets
        do {
            try persistCameraClockOffsets()
        } catch {
            clockOffsetsByEvent[eventKey] = previousOffsets
            cameraClockOffsets = previousOffsets
            throw error
        }
        try refreshPhotos()
    }

    func importTrack(from url: URL) throws {
        guard let eventID = selectedEventID else { throw MotorsportFileError.noEventOrSession }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        trackPoints = try GPXTrackStore.importTrack(from: url, forEventID: eventID)
        let timestampedCount = GPXTrackStore.timestampedPointCount(in: trackPoints)
        statusMessage = "Imported \(trackPoints.count) GPX points (\(timestampedCount) with timestamps) for \(selectedEvent?.name ?? "this event")."
    }

    func addTracksidePin(named name: String, at coordinate: CLLocationCoordinate2D) throws {
        guard let eventID = selectedEventID else { throw MotorsportFileError.noEventOrSession }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter a name for this trackside position.")
        }
        guard (-90...90).contains(coordinate.latitude), (-180...180).contains(coordinate.longitude) else {
            throw MotorsportFileError.invalidTemplate("The selected map position is invalid.")
        }
        guard !tracksidePins.contains(where: {
            $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame
        }) else {
            throw MotorsportFileError.invalidTemplate("A trackside position with that name already exists.")
        }
        let pin = MotorsportPositionPin(name: trimmedName,
                                        latitude: coordinate.latitude,
                                        longitude: coordinate.longitude)
        let key = eventID.uuidString
        let previousPins = tracksidePins
        tracksidePins.append(pin)
        pinsByEvent[key] = tracksidePins
        do {
            try persistTracksidePins()
        } catch {
            tracksidePins = previousPins
            pinsByEvent[key] = previousPins
            throw error
        }
    }

    func removeTracksidePin(_ id: UUID) throws {
        guard let eventID = selectedEventID else { throw MotorsportFileError.noEventOrSession }
        let key = eventID.uuidString
        let previousPins = tracksidePins
        tracksidePins.removeAll { $0.id == id }
        pinsByEvent[key] = tracksidePins
        do {
            try persistTracksidePins()
        } catch {
            tracksidePins = previousPins
            pinsByEvent[key] = previousPins
            throw error
        }
    }

    func applyTracksidePin(_ id: UUID, to photoIDs: Set<String>) throws {
        guard let pin = tracksidePins.first(where: { $0.id == id }) else {
            throw MotorsportFileError.invalidTemplate("That trackside position is no longer available.")
        }
        try updateMetadata(for: photoIDs) { $0.position = pin.name }
    }

    func suggestedTracksidePosition(for photoID: String) -> (pin: MotorsportPositionPin, distanceMeters: Double)? {
        guard let photo = photos.first(where: { $0.id == photoID }),
              let coordinate = photo.coordinate
                ?? GPXTrackStore.nearestPoint(to: photo.correctedCaptureDate, in: trackPoints)?.0.coordinate,
              let nearest = tracksidePins.map({ pin in
                  (pin, Self.distanceMeters(from: coordinate, to: pin.coordinate))
              }).min(by: { $0.1 < $1.1 }),
              nearest.1 <= 250 else { return nil }
        return (nearest.0, nearest.1)
    }

    @discardableResult
    func applySuggestedTracksidePositions(to photoIDs: Set<String>) throws -> Int {
        var applied = 0
        for photoID in photoIDs {
            guard let suggestion = suggestedTracksidePosition(for: photoID) else { continue }
            try updateMetadata(for: [photoID]) { $0.position = suggestion.pin.name }
            applied += 1
        }
        return applied
    }

    func addEvent(name: String, track: String, startDate: Date, endDate: Date) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter an event name.")
        }
        let calendar = Calendar.current
        let normalizedStart = calendar.startOfDay(for: startDate)
        let normalizedEnd = calendar.startOfDay(for: endDate)
        guard normalizedEnd >= normalizedStart else {
            throw MotorsportFileError.invalidTemplate("The event end date must be on or after the start date.")
        }
        let event = MotorsportEvent(name: trimmedName,
                                   track: track.trimmingCharacters(in: .whitespacesAndNewlines),
                                   date: normalizedStart,
                                   endDate: calendar.isDate(normalizedStart, inSameDayAs: normalizedEnd)
                                    ? nil
                                    : normalizedEnd)
        let previousEventID = selectedEventID
        let previousSessionID = selectedSessionID
        let previousTrackPoints = trackPoints
        let previousTracksidePins = tracksidePins
        let previousClockOffsets = cameraClockOffsets
        events.append(event)
        selectedEventID = event.id
        selectedSessionID = nil
        cameraClockOffsets = clockOffsetsByEvent[event.id.uuidString] ?? [:]
        do {
            try loadTracksideData(for: event.id)
            try persist()
            try refreshPhotos()
        } catch {
            events.removeAll { $0.id == event.id }
            selectedEventID = previousEventID
            selectedSessionID = previousSessionID
            trackPoints = previousTrackPoints
            tracksidePins = previousTracksidePins
            cameraClockOffsets = previousClockOffsets
            throw error
        }
    }

    func addSession(name: String) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter a session name.")
        }
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let session = MotorsportSession(name: trimmedName)
        let previousSessionID = selectedSessionID
        try createSessionFolder(eventID: events[eventIndex].id, sessionID: session.id)
        events[eventIndex].sessions.append(session)
        selectedSessionID = session.id
        do {
            try persist()
            try refreshPhotos()
        } catch {
            events[eventIndex].sessions.removeAll { $0.id == session.id }
            selectedSessionID = previousSessionID
            try? fileManager.removeItem(at: Self.libraryRoot
                .appendingPathComponent(events[eventIndex].id.uuidString, isDirectory: true)
                .appendingPathComponent(session.id.uuidString, isDirectory: true))
            throw error
        }
    }

    func updateEvent(id: UUID,
                     name: String,
                     track: String,
                     startDate: Date,
                     endDate: Date) throws {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == id }) else {
            throw RemoteError.protocolError("That race event no longer exists.")
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter an event name.")
        }
        let calendar = Calendar.current
        let normalizedStart = calendar.startOfDay(for: startDate)
        let normalizedEnd = calendar.startOfDay(for: endDate)
        guard normalizedEnd >= normalizedStart else {
            throw MotorsportFileError.invalidTemplate("The event end date must be on or after the start date.")
        }

        let previousEvent = events[eventIndex]
        events[eventIndex].name = trimmedName
        events[eventIndex].track = track.trimmingCharacters(in: .whitespacesAndNewlines)
        events[eventIndex].date = normalizedStart
        events[eventIndex].endDate = calendar.isDate(normalizedStart, inSameDayAs: normalizedEnd)
            ? nil
            : normalizedEnd
        do {
            try persist()
        } catch {
            events[eventIndex] = previousEvent
            throw error
        }
        do {
            try updateReviewAnnotations(for: events[eventIndex])
        } catch {
            errorMessage = "Event changes were saved, but photo search annotations could not be updated: \(error.localizedDescription)"
        }
        if selectedEventID == id {
            do {
                try refreshPhotos()
            } catch {
                errorMessage = "Event changes were saved, but the selected photos could not be refreshed: \(error.localizedDescription)"
            }
        }
    }

    func updateSession(id: UUID, name: String) throws {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }),
              let sessionIndex = events[eventIndex].sessions.firstIndex(where: { $0.id == id }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter a session name.")
        }
        let previousSession = events[eventIndex].sessions[sessionIndex]
        events[eventIndex].sessions[sessionIndex].name = trimmedName
        do {
            try persist()
        } catch {
            events[eventIndex].sessions[sessionIndex] = previousSession
            throw error
        }
        do {
            try updateReviewAnnotations(for: events[eventIndex])
        } catch {
            errorMessage = "Session changes were saved, but photo search annotations could not be updated: \(error.localizedDescription)"
        }
        if selectedSessionID == id {
            do {
                try refreshPhotos()
            } catch {
                errorMessage = "Session changes were saved, but the selected photos could not be refreshed: \(error.localizedDescription)"
            }
        }
    }

    func deleteSession(id: UUID, from eventID: UUID) throws {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == eventID }),
              let sessionIndex = events[eventIndex].sessions.firstIndex(where: { $0.id == id }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let event = events[eventIndex]
        let session = event.sessions[sessionIndex]
        let originalFolder = sessionFolderURL(eventID: eventID, sessionID: id)
        let photoItems = try localPhotoItems(in: originalFolder)
        let stagedFolder = try stageFolder(originalFolder, label: "deleted-session")
        let previousEvent = event
        let previousSelectedSessionID = selectedSessionID
        let previousPhotos = photos
        events[eventIndex].sessions.remove(at: sessionIndex)
        if selectedEventID == eventID, selectedSessionID == id {
            selectedSessionID = events[eventIndex].sessions.first?.id
        }
        do {
            try persist()
        } catch {
            events[eventIndex] = previousEvent
            selectedSessionID = previousSelectedSessionID
            photos = previousPhotos
            try restoreStagedFolder(stagedFolder, to: originalFolder, after: error)
            throw error
        }

        var cleanupFailures: [String] = []
        do {
            try PhotoAnnotationStore.removeAnnotations(for: photoItems, in: .local)
        } catch {
            cleanupFailures.append("photo annotations: \(error.localizedDescription)")
        }
        if let stagedFolder {
            do {
                try fileManager.removeItem(at: stagedFolder)
            } catch {
                cleanupFailures.append("local session files: \(error.localizedDescription)")
            }
        }
        if selectedEventID == eventID {
            do {
                try refreshPhotos()
            } catch {
                cleanupFailures.append("refreshing the selected session: \(error.localizedDescription)")
            }
        }
        reportCleanupFailures("The session was removed, but cleanup was incomplete", failures: cleanupFailures)
    }

    func deleteEvent(id: UUID) throws {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == id }) else {
            throw RemoteError.protocolError("That race event no longer exists.")
        }
        let eventFolder = Self.libraryRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        var photoItems: [RemoteItem] = []
        for session in events[eventIndex].sessions {
            photoItems.append(contentsOf: try localPhotoItems(in: sessionFolderURL(eventID: id,
                                                                                   sessionID: session.id)))
        }
        let stagedFolder = try stageFolder(eventFolder, label: "deleted-event")
        let previousEvents = events
        let previousSelectedEventID = selectedEventID
        let previousSelectedSessionID = selectedSessionID
        let previousPhotos = photos
        let previousTrackPoints = trackPoints
        let previousTracksidePins = tracksidePins
        let previousClockOffsets = cameraClockOffsets

        events.remove(at: eventIndex)
        if selectedEventID == id {
            let nextEvent = events.first(where: { !$0.isArchived }) ?? events.first
            selectedEventID = nextEvent?.id
            selectedSessionID = nextEvent?.sessions.first?.id
            cameraClockOffsets = nextEvent.flatMap { clockOffsetsByEvent[$0.id.uuidString] } ?? [:]
            trackPoints = []
            tracksidePins = []
        }
        do {
            try persist()
        } catch {
            events = previousEvents
            selectedEventID = previousSelectedEventID
            selectedSessionID = previousSelectedSessionID
            photos = previousPhotos
            trackPoints = previousTrackPoints
            tracksidePins = previousTracksidePins
            cameraClockOffsets = previousClockOffsets
            try restoreStagedFolder(stagedFolder, to: eventFolder, after: error)
            throw error
        }

        var cleanupFailures: [String] = []
        if previousSelectedEventID == id, let selectedEventID {
            do {
                try loadTracksideData(for: selectedEventID)
            } catch {
                cleanupFailures.append("loading the next event's track data: \(error.localizedDescription)")
            }
        }
        do {
            try PhotoAnnotationStore.removeAnnotations(for: photoItems, in: .local)
        } catch {
            cleanupFailures.append("photo annotations: \(error.localizedDescription)")
        }
        cleanupFailures.append(contentsOf: removeEventMetadata(for: id))
        if previousSelectedEventID == id {
            do {
                try refreshPhotos()
            } catch {
                cleanupFailures.append("refreshing the next event: \(error.localizedDescription)")
            }
        }
        if let stagedFolder {
            do {
                try fileManager.removeItem(at: stagedFolder)
            } catch {
                cleanupFailures.append("local event photos: \(error.localizedDescription)")
            }
        }
        reportCleanupFailures("The event was removed, but cleanup was incomplete", failures: cleanupFailures)
    }

    func refreshPhotos() throws {
        guard let session = selectedSession, let folder = sessionFolder else {
            photos = []
            return
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey]
        photos = try fileManager.contentsOfDirectory(at: folder,
                                                     includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles])
            .filter { supportedPhotoExtensions.contains($0.pathExtension.lowercased()) }
            .map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let captureDetails = Self.captureDetails(at: url)
                let camera = captureDetails.camera
                let date = captureDetails.date
                    ?? values?.creationDate
                    ?? values?.contentModificationDate
                    ?? Date.distantPast
                let item = RemoteItem(name: url.lastPathComponent,
                                      path: url.path,
                                      isDirectory: false,
                                      size: 0,
                                      modified: values?.contentModificationDate)
                let savedMetadata = session.annotations[url.lastPathComponent] ?? MotorsportPhotoMetadata()
                let metadata: MotorsportPhotoMetadata
                if let annotation = PhotoAnnotationStore.storedAnnotation(for: item, in: .local) {
                    metadata = MotorsportPhotoMetadata(rating: annotation.rating,
                                                       colorLabel: savedMetadata.colorLabel,
                                                       rejected: annotation.rejected,
                                                       driver: annotation.driver,
                                                       carNumber: annotation.carNumber,
                                                       carClass: savedMetadata.carClass,
                                                       position: annotation.corner)
                } else {
                    metadata = savedMetadata
                }
                return MotorsportPhoto(url: url,
                                       metadata: metadata,
                                       captureDate: date,
                                       hasEXIFCaptureDate: captureDetails.date != nil,
                                       coordinate: captureDetails.coordinate,
                                       camera: camera,
                                       captureSettings: captureDetails.settings,
                                       clockOffset: captureDetails.date == nil
                                        ? 0
                                        : (cameraClockOffsets[camera.id] ?? 0))
            }
            .sorted { $0.correctedCaptureDate > $1.correctedCaptureDate }
    }

    func prepareImport(_ urls: [URL], areTemporaryCopies: Bool = true) async throws -> MotorsportImportPlan {
        guard let session = selectedSession else { throw MotorsportFileError.noEventOrSession }
        guard !isBackingUp, !isImporting else {
            throw RemoteError.protocolError("Wait for the current Motorsport operation to finish before importing.")
        }
        isImporting = true
        defer {
            isImporting = false
            importStatus = ""
        }

        let existingPhotos = try libraryPhotoURLs()
        var knownDigests = Set<String>()
        for (index, url) in existingPhotos.enumerated() {
            importStatus = "Checking library photos \(index + 1) of \(existingPhotos.count)"
            let digest = try await Task.detached(priority: .utility) {
                try FileDigest.sha256(url)
            }.value
            knownDigests.insert(digest)
        }

        var candidates: [MotorsportImportCandidate] = []
        var unsupportedNames: [String] = []
        for (index, url) in urls.enumerated() {
            guard supportedPhotoExtensions.contains(url.pathExtension.lowercased()) else {
                unsupportedNames.append(url.lastPathComponent)
                continue
            }
            importStatus = "Checking selected photos \(index + 1) of \(urls.count)"
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let digest = try await Task.detached(priority: .utility) {
                try FileDigest.sha256(url)
            }.value
            let isDuplicate = knownDigests.contains(digest)
            candidates.append(MotorsportImportCandidate(url: url, digest: digest, isDuplicate: isDuplicate))
            knownDigests.insert(digest)
        }
        return MotorsportImportPlan(sessionID: session.id,
                                    sessionName: session.name,
                                    candidates: candidates,
                                    unsupportedNames: unsupportedNames,
                                    pickedFileCopies: areTemporaryCopies ? urls : [])
    }

    func importFiles(_ plan: MotorsportImportPlan, includingDuplicates: Bool) async throws {
        guard selectedSession?.id == plan.sessionID, let folder = sessionFolder else {
            throw RemoteError.protocolError("The selected session changed. Select the destination session and start the import again.")
        }
        guard !isBackingUp, !isImporting else {
            throw RemoteError.protocolError("Wait for the current Motorsport operation to finish before importing.")
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        isImporting = true
        defer {
            isImporting = false
            importStatus = ""
        }

        let candidates = plan.candidates.filter { includingDuplicates || !$0.isDuplicate }
        let duplicateCount = plan.duplicateCandidates.count
        var imported = 0
        var failures: [String] = []
        for (index, candidate) in candidates.enumerated() {
            importStatus = "Copying and verifying \(index + 1) of \(candidates.count): \(candidate.url.lastPathComponent)"
            let accessed = candidate.url.startAccessingSecurityScopedResource()
            defer { if accessed { candidate.url.stopAccessingSecurityScopedResource() } }
            let partial = folder.appendingPathComponent(".photoforge-import-\(UUID().uuidString).partial")
            do {
                let sourceDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(candidate.url)
                }.value
                guard sourceDigest == candidate.digest else {
                    throw RemoteError.protocolError("The source changed after duplicate scanning. Import it again.")
                }
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.copyItem(at: candidate.url, to: partial)
                }.value
                let copiedDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(partial)
                }.value
                guard copiedDigest == candidate.digest else {
                    throw RemoteError.protocolError("SHA-256 verification failed for \(candidate.url.lastPathComponent).")
                }
                let target = LocalStore.unique(folder.appendingPathComponent(candidate.url.lastPathComponent))
                try fileManager.moveItem(at: partial, to: target)
                imported += 1
            } catch {
                failures.append("\(candidate.url.lastPathComponent): \(error.localizedDescription)")
                if fileManager.fileExists(atPath: partial.path) {
                    do {
                        try fileManager.removeItem(at: partial)
                    } catch {
                        failures.append("\(candidate.url.lastPathComponent): could not remove the incomplete copy: \(error.localizedDescription)")
                    }
                }
            }
        }

        try refreshPhotos()
        let duplicateResult = includingDuplicates
            ? "included \(duplicateCount) duplicate\(duplicateCount == 1 ? "" : "s")"
            : "skipped \(duplicateCount) duplicate\(duplicateCount == 1 ? "" : "s")"
        statusMessage = "Imported and verified \(imported) photo\(imported == 1 ? "" : "s"); \(duplicateResult); ignored \(plan.unsupportedNames.count) unsupported file\(plan.unsupportedNames.count == 1 ? "" : "s")."
        if !failures.isEmpty {
            errorMessage = failures.prefix(5).joined(separator: "\n")
        }
    }

    private func libraryPhotoURLs() throws -> [URL] {
        var urls: [URL] = []
        for event in events {
            for session in event.sessions {
                let folder = Self.libraryRoot
                    .appendingPathComponent(event.id.uuidString, isDirectory: true)
                    .appendingPathComponent(session.id.uuidString, isDirectory: true)
                guard fileManager.fileExists(atPath: folder.path) else { continue }
                let contents = try fileManager.contentsOfDirectory(at: folder,
                                                                   includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])
                urls.append(contentsOf: contents.filter {
                    supportedPhotoExtensions.contains($0.pathExtension.lowercased())
                })
            }
        }
        return urls
    }

    func setRating(_ rating: Int, for photoID: String) throws {
        try updateMetadata(for: [photoID]) { $0.rating = min(5, max(0, rating)) }
    }

    func setColorLabel(_ label: MotorsportColorLabel?, for photoID: String) throws {
        try updateMetadata(for: [photoID]) { $0.colorLabel = label }
    }

    func toggleRejected(for photoID: String) throws {
        try updateMetadata(for: [photoID]) { $0.rejected.toggle() }
    }

    func applyTags(_ metadata: MotorsportPhotoMetadata,
                   to photoIDs: Set<String>,
                   preservingEmptyFields: Bool) throws {
        try updateMetadata(for: photoIDs) { current in
            if !preservingEmptyFields || !metadata.driver.isEmpty { current.driver = metadata.driver }
            if !preservingEmptyFields || !metadata.carNumber.isEmpty { current.carNumber = metadata.carNumber }
            if !preservingEmptyFields || !metadata.carClass.isEmpty { current.carClass = metadata.carClass }
            if !preservingEmptyFields || !metadata.position.isEmpty { current.position = metadata.position }
        }
    }

    func saveMetadataPreset(name: String, metadata: MotorsportPhotoMetadata) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter a name for the metadata preset.")
        }
        if let index = metadataPresets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }) {
            metadataPresets[index].metadata = metadata
        } else {
            metadataPresets.append(MotorsportMetadataPreset(name: trimmedName, metadata: metadata))
        }
        let data = try JSONEncoder().encode(metadataPresets)
        try data.write(to: Self.presetsURL, options: .atomic)
    }

    // MARK: - Entry List / Roster

    var currentRoster: [MotorsportRosterEntry] {
        selectedEvent?.roster ?? []
    }

    func rosterEntry(forCarNumber carNumber: String) -> MotorsportRosterEntry? {
        MotorsportEntryListParser.lookup(carNumber: carNumber, in: currentRoster)
    }

    @discardableResult
    func importEntryList(from url: URL, replaceExisting: Bool) throws -> (imported: Int, skipped: Int, total: Int) {
        let parsed = try MotorsportEntryListParser.parse(url: url)
        let total = try applyImportedEntryList(parsed, replaceExisting: replaceExisting)
        return (parsed.entries.count, parsed.skippedRows, total)
    }

    @discardableResult
    func applyImportedEntryList(_ result: MotorsportEntryListImportResult, replaceExisting: Bool) throws -> Int {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let previousRoster = events[eventIndex].roster
        events[eventIndex].roster = MotorsportEntryListParser.merge(
            existing: previousRoster,
            incoming: result.entries,
            replaceExisting: replaceExisting
        )
        do {
            try persist()
        } catch {
            events[eventIndex].roster = previousRoster
            throw error
        }
        let total = events[eventIndex].roster.count
        let skippedSuffix = result.skippedRows > 0
            ? " (\(result.skippedRows) skipped)"
            : ""
        statusMessage = "Imported \(result.entries.count) \(result.formatLabel) entry list row\(result.entries.count == 1 ? "" : "s")\(skippedSuffix). \(total) total car\(total == 1 ? "" : "s")."
        return total
    }

    func upsertRosterEntry(_ entry: MotorsportRosterEntry) throws {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let cleanNumber = MotorsportRosterEntry.cleanDisplayCarNumber(entry.carNumber)
        guard !cleanNumber.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter a car number for the entry list row.")
        }

        let cleaned = MotorsportRosterEntry(
            id: entry.id,
            carNumber: cleanNumber,
            driver: entry.driver,
            team: entry.team,
            carClass: entry.carClass
        )

        let previousRoster = events[eventIndex].roster
        var updated = previousRoster
        if let index = updated.firstIndex(where: { $0.id == cleaned.id || $0.normalizedCarNumber == cleaned.normalizedCarNumber }) {
            updated[index] = cleaned
        } else {
            updated.append(cleaned)
        }
        events[eventIndex].roster = updated.sorted {
            $0.carNumber.localizedStandardCompare($1.carNumber) == .orderedAscending
        }
        do {
            try persist()
        } catch {
            events[eventIndex].roster = previousRoster
            throw error
        }
        statusMessage = "Saved #\(cleanNumber) to the entry list."
    }

    func deleteRosterEntry(id: UUID) throws {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let previousRoster = events[eventIndex].roster
        events[eventIndex].roster.removeAll { $0.id == id }
        guard events[eventIndex].roster.count != previousRoster.count else { return }
        do {
            try persist()
        } catch {
            events[eventIndex].roster = previousRoster
            throw error
        }
    }

    func clearRoster() throws {
        try ensureCatalogCanChange()
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let previousRoster = events[eventIndex].roster
        guard !previousRoster.isEmpty else { return }
        events[eventIndex].roster = []
        do {
            try persist()
        } catch {
            events[eventIndex].roster = previousRoster
            throw error
        }
        statusMessage = "Cleared the entry list."
    }

    private func updateMetadata(for photoIDs: Set<String>,
                                _ update: (inout MotorsportPhotoMetadata) -> Void) throws {
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }),
              let sessionIndex = events[eventIndex].sessions.firstIndex(where: { $0.id == selectedSessionID }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let event = events[eventIndex]
        let session = event.sessions[sessionIndex]
        var reviewUpdates: [(item: RemoteItem, annotation: PhotoAnnotation)] = []
        for photoID in photoIDs {
            let name = URL(fileURLWithPath: photoID).lastPathComponent
            var metadata = events[eventIndex].sessions[sessionIndex].annotations[name] ?? MotorsportPhotoMetadata()
            let item = RemoteItem(name: name,
                                  path: photoID,
                                  isDirectory: false,
                                  size: 0,
                                  modified: nil)
            var annotation = PhotoAnnotationStore.annotation(for: item, in: .local)
            if let stored = PhotoAnnotationStore.storedAnnotation(for: item, in: .local) {
                metadata.rating = stored.rating
                metadata.rejected = stored.rejected
                metadata.driver = stored.driver
                metadata.carNumber = stored.carNumber
                metadata.position = stored.corner
                annotation = stored
            }
            update(&metadata)
            events[eventIndex].sessions[sessionIndex].annotations[name] = metadata
            annotation.rating = metadata.rating
            annotation.rejected = metadata.rejected
            annotation.event = event.name
            annotation.track = event.track
            annotation.session = session.name
            annotation.driver = metadata.driver
            annotation.carNumber = metadata.carNumber
            annotation.corner = metadata.position
            reviewUpdates.append((item: item, annotation: annotation))
        }
        try PhotoAnnotationStore.save(reviewUpdates, in: .local)
        try persist()
        try refreshPhotos()
    }

    func renamePreview(template: String, photoIDs: Set<String>) throws -> [MotorsportRenamePreview] {
        guard let event = selectedEvent, let session = selectedSession else {
            throw MotorsportFileError.noEventOrSession
        }
        let chosen = photos.filter { photoIDs.contains($0.id) }.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
        let chosenNames = Set(chosen.map { $0.url.lastPathComponent.lowercased() })
        let rendered = chosen.enumerated().map { index, photo -> (MotorsportPhoto, String) in
            let values = [
                "{event}": event.name,
                "{track}": event.track,
                "{session}": session.name,
                "{driver}": photo.metadata.driver,
                "{car}": photo.metadata.carNumber,
                "{class}": photo.metadata.carClass,
                "{position}": photo.metadata.position,
                "{timestamp}": Self.timestamp(photo.captureDate),
                "{sequence}": String(format: "%03d", index + 1)
            ]
            var base = template
            for (token, value) in values {
                base = base.replacingOccurrences(of: token, with: value)
            }
            let safeBase = Self.safeFilename(base)
            return (photo, "\(safeBase).\(photo.url.pathExtension)")
        }
        let counts = Dictionary(grouping: rendered, by: { $0.1.lowercased() })
        let existingNames = Set(photos.map { $0.url.lastPathComponent.lowercased() })
        let selectedSourceNames = Set(chosen.map { $0.url.lastPathComponent.lowercased() })
        return rendered.map { photo, targetName in
            let key = targetName.lowercased()
            let duplicateTarget = (counts[key]?.count ?? 0) > 1
            let targetExists = existingNames.contains(key) && !chosenNames.contains(key)
            let sidecar = photo.url.deletingLastPathComponent()
                .appendingPathComponent(URL(fileURLWithPath: targetName).deletingPathExtension().lastPathComponent)
                .appendingPathExtension("xmp")
            let sidecarExists = fileManager.fileExists(atPath: sidecar.path)
                && !selectedSourceNames.contains(key)
            return MotorsportRenamePreview(sourceURL: photo.url,
                                           targetName: targetName,
                                           collision: duplicateTarget || targetExists || sidecarExists)
        }
    }

    func applyRename(template: String, photoIDs: Set<String>) throws {
        guard let eventIndex = events.firstIndex(where: { $0.id == selectedEventID }),
              let sessionIndex = events[eventIndex].sessions.firstIndex(where: { $0.id == selectedSessionID }) else {
            throw MotorsportFileError.noEventOrSession
        }
        let previews = try renamePreview(template: template, photoIDs: photoIDs)
        if let collision = previews.first(where: \.collision) {
            throw MotorsportFileError.renameCollision(collision.targetName)
        }
        let changes = previews.filter { $0.sourceURL.lastPathComponent != $0.targetName }
        guard !changes.isEmpty else { return }

        let moves: [(source: URL, target: URL)] = changes.flatMap { preview in
            let target = preview.sourceURL.deletingLastPathComponent().appendingPathComponent(preview.targetName)
            var result = [(source: preview.sourceURL, target: target)]
            let sidecar = preview.sourceURL.deletingPathExtension().appendingPathExtension("xmp")
            if fileManager.fileExists(atPath: sidecar.path) {
                result.append((source: sidecar, target: target.deletingPathExtension().appendingPathExtension("xmp")))
            }
            return result
        }
        let staged = moves.map { move in
            (move.source,
             move.source.deletingLastPathComponent().appendingPathComponent(".photoforge-rename-\(UUID().uuidString)"),
             move.target)
        }
        var stagedItems: [(URL, URL, URL)] = []
        let originalAnnotations = events[eventIndex].sessions[sessionIndex].annotations
        do {
            for item in staged {
                try fileManager.moveItem(at: item.0, to: item.1)
                stagedItems.append(item)
            }
            for item in stagedItems {
                try fileManager.moveItem(at: item.1, to: item.2)
            }

            var annotations = originalAnnotations
            var movedAnnotations: [String: MotorsportPhotoMetadata] = [:]
            for preview in changes {
                let source = preview.sourceURL
                let target = source.deletingLastPathComponent().appendingPathComponent(preview.targetName)
                if let metadata = originalAnnotations[source.lastPathComponent] {
                    movedAnnotations[target.lastPathComponent] = metadata
                }
            }
            for preview in changes {
                annotations.removeValue(forKey: preview.sourceURL.lastPathComponent)
            }
            for (name, metadata) in movedAnnotations {
                annotations[name] = metadata
            }
            events[eventIndex].sessions[sessionIndex].annotations = annotations
            try persist()
            try refreshPhotos()
        } catch {
            events[eventIndex].sessions[sessionIndex].annotations = originalAnnotations
            for item in stagedItems.reversed() {
                let current = fileManager.fileExists(atPath: item.2.path) ? item.2 : item.1
                if fileManager.fileExists(atPath: current.path) {
                    try? fileManager.moveItem(at: current, to: item.0)
                }
            }
            try? persist()
            throw error
        }
        do {
            try PhotoAnnotationStore.renameAnnotations(
                changes.map { preview in
                    (from: preview.sourceURL.path,
                     to: preview.sourceURL.deletingLastPathComponent()
                        .appendingPathComponent(preview.targetName).path)
                },
                in: .local
            )
        } catch {
            throw RemoteError.protocolError(
                "Photos were renamed, but their browser photo annotations could not be moved: \(error.localizedDescription)"
            )
        }
        do {
            try refreshPhotos()
        } catch {
            throw RemoteError.protocolError(
                "Photos were renamed, but the Motorsport photo list could not be refreshed: \(error.localizedDescription)"
            )
        }
    }

    func xmpData(for photo: MotorsportPhoto) -> Data? {
        guard let event = selectedEvent, let session = selectedSession else {
            return nil
        }
        let metadata = photo.metadata
        let keywords = [
            event.name, event.track, session.name, metadata.driver,
            metadata.carNumber, metadata.carClass, metadata.position
        ].filter { !$0.isEmpty }
        let reviewItem = RemoteItem(
            name: photo.url.lastPathComponent,
            path: photo.url.path,
            isDirectory: false,
            size: 0,
            modified: nil
        )
        let adjustments = PhotoAnnotationStore.storedAnnotation(for: reviewItem, in: .local)?.adjustments
        return Self.buildXMP(
            keywords: keywords,
            position: metadata.position,
            rating: metadata.rating,
            rejected: metadata.rejected,
            colorLabel: metadata.colorLabel?.title ?? "",
            adjustments: adjustments
        )
    }

    nonisolated static func buildXMP(keywords: [String],
                                     position: String,
                                     rating: Int,
                                     rejected: Bool,
                                     colorLabel: String,
                                     adjustments: PhotoAdjustments? = nil) -> Data {
        let subject = keywords.map { "<rdf:li>\(Self.xmlEscape($0))</rdf:li>" }.joined()
        let crsAttributes = adjustments.flatMap { $0.isIdentity ? nil : $0.xmpCameraRawAttributes() }
        let crsNamespace = crsAttributes == nil ? "" : " xmlns:crs=\"http://ns.adobe.com/camera-raw-settings/1.0/\""
        let crsAttributeSuffix = crsAttributes.map { $0.isEmpty ? "" : " \($0)" } ?? ""
        let xml = """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"\(crsNamespace)\(crsAttributeSuffix)>
              <dc:subject><rdf:Bag>\(subject)</rdf:Bag></dc:subject>
              <photoshop:Instructions>\(Self.xmlEscape(position))</photoshop:Instructions>
              <xmp:Rating xmlns:xmp="http://ns.adobe.com/xap/1.0/">\(rejected ? -1 : rating)</xmp:Rating>
              <xmp:Label xmlns:xmp="http://ns.adobe.com/xap/1.0/">\(Self.xmlEscape(colorLabel))</xmp:Label>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
        return Data(xml.utf8)
    }

    func writeXMP(photoIDs: Set<String>) throws {
        guard selectedEvent != nil, selectedSession != nil else {
            throw MotorsportFileError.noEventOrSession
        }
        let selected = photos.filter { photoIDs.contains($0.id) }
        for photo in selected {
            guard let data = xmpData(for: photo) else { continue }
            let sidecar = photo.url.deletingPathExtension().appendingPathExtension("xmp")
            try data.write(to: sidecar, options: .atomic)
        }
        statusMessage = "Wrote XMP sidecars for \(selected.count) photo\(selected.count == 1 ? "" : "s")."
    }

    func backupSession(to targets: [MotorsportBackupTarget]) async throws -> MotorsportBackupSummary {
        guard !isBackingUp, !isImporting else {
            throw RemoteError.protocolError("Wait for the current Motorsport operation to finish before starting a backup.")
        }
        guard let event = selectedEvent, let session = selectedSession, let sourceFolder = sessionFolder else {
            throw MotorsportFileError.noEventOrSession
        }
        guard targets.count == 2, targetIdentity(targets[0]) != targetIdentity(targets[1]) else {
            throw MotorsportFileError.invalidBackupTargets
        }
        isBackingUp = true
        backupStatus = "Preparing verified copies…"
        beginBackgroundWork()
        defer {
            isBackingUp = false
            backupStatus = ""
            endBackgroundWork()
        }

        try writeXMP(photoIDs: Set(photos.map(\.id)))
        let files = try fileManager.contentsOfDirectory(at: sourceFolder,
                                                        includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles])
            .filter { !$0.hasDirectoryPath }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var digests: [URL: String] = [:]
        for (index, sourceURL) in files.enumerated() {
            backupStatus = "Hashing \(index + 1) of \(files.count): \(sourceURL.lastPathComponent)"
            digests[sourceURL] = try await Task.detached(priority: .utility) {
                try FileDigest.sha256(sourceURL)
            }.value
        }
        var summary = MotorsportBackupSummary()

        for (targetIndex, target) in targets.enumerated() {
            let targetName = "\(target.location.title) · Copy \(targetIndex + 1)"
            var acquiredDrive: ExternalDrive?
            if case .external(let drive) = target.location {
                _ = try ExternalDriveStore.shared.beginAccess(drive)
                acquiredDrive = drive
            }
            defer {
                if let acquiredDrive { ExternalDriveStore.shared.endAccess(acquiredDrive) }
            }
            if case .server(let profile) = target.location {
                try await ServerStore.shared.provider(for: profile).connect()
            }

            let components = ["Motorsport", event.folderName, session.folderName]
            let targetFolderPath = try await ensureDestinationFolder(components,
                                                                     basePath: target.path,
                                                                     location: target.location)
            for (index, sourceURL) in files.enumerated() {
                backupStatus = "\(targetName) · \(index + 1) of \(files.count): \(sourceURL.lastPathComponent)"
                do {
                    guard let digest = digests[sourceURL] else {
                        throw RemoteError.protocolError("Could not calculate the checksum for \(sourceURL.lastPathComponent).")
                    }
                    let alreadyPresent = try await copyVerifiedFile(sourceURL,
                                                                    digest: digest,
                                                                    to: targetFolderPath,
                                                                    location: target.location)
                    if alreadyPresent {
                        summary.alreadyVerified += 1
                    } else {
                        summary.verifiedCopies += 1
                    }
                } catch {
                    summary.failures.append("\(targetName) / \(sourceURL.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        statusMessage = "Verified \(summary.verifiedCopies) new copies; \(summary.alreadyVerified) were already verified."
        return summary
    }

    private func ensureDestinationFolder(_ components: [String],
                                         basePath: String,
                                         location: StorageLocation) async throws -> String {
        switch location {
        case .local, .external:
            var path = basePath
            for component in components {
                path = childPath(path, component: component, location: location)
            }
            let folder = try LocalStore.localURL(path: path, in: location)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            return path
        case .server(let profile):
            let server = ServerStore.shared.provider(for: profile)
            var path = basePath
            for component in components {
                let next = RemotePath.join(path, component)
                let entries = try await server.list(path: path)
                if !entries.contains(where: { $0.isDirectory && $0.name == component }) {
                    try await server.createDirectory(path: next)
                }
                path = next
            }
            return path
        }
    }

    private func copyVerifiedFile(_ source: URL,
                                  digest: String,
                                  to folderPath: String,
                                  location: StorageLocation) async throws -> Bool {
        switch location {
        case .local, .external:
            let folder = try LocalStore.localURL(path: folderPath, in: location)
            let final = folder.appendingPathComponent(source.lastPathComponent)
            let partial = folder.appendingPathComponent(".\(source.lastPathComponent).photoforge-partial")
            if fileManager.fileExists(atPath: final.path) {
                let existingDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(final)
                }.value
                guard existingDigest == digest else { throw MotorsportFileError.backupConflict(source.lastPathComponent) }
                return true
            }
            try await Task.detached(priority: .userInitiated) {
                try FileDigest.copyResuming(from: source, to: partial)
            }.value
            let copiedDigest = try await Task.detached(priority: .utility) {
                try FileDigest.sha256(partial)
            }.value
            guard copiedDigest == digest else {
                try? fileManager.removeItem(at: partial)
                throw RemoteError.protocolError("Checksum verification failed for \(source.lastPathComponent).")
            }
            try fileManager.moveItem(at: partial, to: final)
            return false
        case .server(let profile):
            let server = ServerStore.shared.provider(for: profile)
            let entries = try await server.list(path: folderPath)
            if entries.contains(where: { !$0.isDirectory && $0.name == source.lastPathComponent }) {
                let existingPath = RemotePath.join(folderPath, source.lastPathComponent)
                let temporary = temporaryURL()
                defer { try? fileManager.removeItem(at: temporary) }
                try await server.download(path: existingPath, to: temporary) { _ in }
                let existingDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(temporary)
                }.value
                guard existingDigest == digest else { throw MotorsportFileError.backupConflict(source.lastPathComponent) }
                return true
            }

            let finalPath = RemotePath.join(folderPath, source.lastPathComponent)
            let partialPath = RemotePath.join(folderPath, ".\(source.lastPathComponent).photoforge-partial")
            if !server.supportsResumableUpload,
               entries.contains(where: { !$0.isDirectory && $0.name == ".\(source.lastPathComponent).photoforge-partial" }) {
                try await server.remove(path: partialPath, isDirectory: false)
            }
            let verificationURL = temporaryURL()
            defer { try? fileManager.removeItem(at: verificationURL) }
            do {
                try await RemoteUploadResumer.uploadResumingIfPossible(
                    localURL: source,
                    to: partialPath,
                    provider: server
                ) { _ in }
                try await server.download(path: partialPath, to: verificationURL) { _ in }
                let copiedDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(verificationURL)
                }.value
                guard copiedDigest == digest else {
                    try? await server.remove(path: partialPath, isDirectory: false)
                    throw RemoteError.protocolError("Checksum verification failed for \(source.lastPathComponent).")
                }
                try await server.rename(from: partialPath, to: finalPath)
                return false
            } catch {
                if !server.supportsResumableUpload {
                    try? await server.remove(path: partialPath, isDirectory: false)
                }
                throw error
            }
        }
    }

    private func childPath(_ path: String, component: String, location: StorageLocation) -> String {
        switch location {
        case .local:
            let base = path == "/" ? LocalStore.root : URL(fileURLWithPath: path)
            return base.appendingPathComponent(component, isDirectory: true).path
        case .external:
            return RemotePath.join(path, component)
        case .server:
            return RemotePath.join(path, component)
        }
    }

    private func loadTracksideData(for eventID: UUID?) throws {
        guard let eventID else {
            trackPoints = []
            tracksidePins = []
            return
        }
        let points = try GPXTrackStore.load(forEventID: eventID)
        trackPoints = points
        tracksidePins = pinsByEvent[eventID.uuidString] ?? []
    }

    private func ensureCatalogCanChange() throws {
        guard !isBackingUp, !isImporting else {
            throw RemoteError.protocolError("Wait for the current Motorsport operation to finish before changing events or sessions.")
        }
    }

    private func sessionFolderURL(eventID: UUID, sessionID: UUID) -> URL {
        Self.libraryRoot
            .appendingPathComponent(eventID.uuidString, isDirectory: true)
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)
    }

    private func localPhotoItems(in folder: URL) throws -> [RemoteItem] {
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        return try fileManager.contentsOfDirectory(at: folder,
                                                   includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])
            .filter { !$0.hasDirectoryPath && supportedPhotoExtensions.contains($0.pathExtension.lowercased()) }
            .map { url in
                RemoteItem(name: url.lastPathComponent,
                           path: url.path,
                           isDirectory: false,
                           size: 0,
                           modified: nil)
            }
    }

    private func stageFolder(_ original: URL, label: String) throws -> URL? {
        guard fileManager.fileExists(atPath: original.path) else { return nil }
        let staged = original.deletingLastPathComponent()
            .appendingPathComponent(".\(label)-\(UUID().uuidString)", isDirectory: true)
        try fileManager.moveItem(at: original, to: staged)
        return staged
    }

    private func restoreStagedFolder(_ staged: URL?, to original: URL, after cause: Error) throws {
        guard let staged else { return }
        do {
            try fileManager.moveItem(at: staged, to: original)
        } catch {
            throw RemoteError.protocolError("\(cause.localizedDescription) The original files could not be restored: \(error.localizedDescription)")
        }
    }

    private func updateReviewAnnotations(for event: MotorsportEvent) throws {
        var updates: [(item: RemoteItem, annotation: PhotoAnnotation)] = []
        for session in event.sessions {
            let folder = sessionFolderURL(eventID: event.id, sessionID: session.id)
            for item in try localPhotoItems(in: folder) {
                guard var annotation = PhotoAnnotationStore.storedAnnotation(for: item, in: .local) else {
                    continue
                }
                annotation.event = event.name
                annotation.track = event.track
                annotation.session = session.name
                updates.append((item, annotation))
            }
        }
        try PhotoAnnotationStore.save(updates, in: .local)
    }

    private func removeEventMetadata(for eventID: UUID) -> [String] {
        let key = eventID.uuidString
        var failures: [String] = []
        if let pins = pinsByEvent.removeValue(forKey: key) {
            do {
                try persistTracksidePins()
            } catch {
                pinsByEvent[key] = pins
                failures.append("trackside pins: \(error.localizedDescription)")
            }
        }
        if let offsets = clockOffsetsByEvent.removeValue(forKey: key) {
            do {
                try persistCameraClockOffsets()
            } catch {
                clockOffsetsByEvent[key] = offsets
                failures.append("camera clock offsets: \(error.localizedDescription)")
            }
        }
        do {
            try GPXTrackStore.removeTrack(forEventID: eventID)
        } catch {
            failures.append("GPX track: \(error.localizedDescription)")
        }
        return failures
    }

    private func reportCleanupFailures(_ message: String, failures: [String]) {
        guard !failures.isEmpty else { return }
        errorMessage = "\(message):\n\(failures.joined(separator: "\n"))"
    }

    private func persistTracksidePins() throws {
        try persistTracksidePins(pinsByEvent)
    }

    private func persistTracksidePins(_ pins: [String: [MotorsportPositionPin]]) throws {
        try fileManager.createDirectory(at: Self.libraryRoot, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(pins)
        try data.write(to: Self.tracksidePinsURL, options: .atomic)
    }

    private func persistCameraClockOffsets() throws {
        try persistCameraClockOffsets(clockOffsetsByEvent)
    }

    private func persistCameraClockOffsets(_ offsets: [String: [String: Int]]) throws {
        try fileManager.createDirectory(at: Self.libraryRoot, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(offsets)
        try data.write(to: Self.cameraClockOffsetsURL, options: .atomic)
    }

    private static func distanceMeters(from first: CLLocationCoordinate2D,
                                       to second: CLLocationCoordinate2D) -> Double {
        let radians = Double.pi / 180
        let latitudeDelta = (second.latitude - first.latitude) * radians
        let longitudeDelta = (second.longitude - first.longitude) * radians
        let firstLatitude = first.latitude * radians
        let secondLatitude = second.latitude * radians
        let haversine = pow(sin(latitudeDelta / 2), 2)
            + cos(firstLatitude) * cos(secondLatitude) * pow(sin(longitudeDelta / 2), 2)
        return 6_371_000 * 2 * asin(min(1, sqrt(haversine)))
    }

    private func createSessionFolder(eventID: UUID, sessionID: UUID) throws {
        let folder = Self.libraryRoot
            .appendingPathComponent(eventID.uuidString, isDirectory: true)
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func persist() throws {
        try persist(events)
    }

    private func persist(_ events: [MotorsportEvent]) throws {
        try fileManager.createDirectory(at: Self.libraryRoot, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(events)
        try data.write(to: Self.catalogURL, options: .atomic)
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("photoforge-verify-\(UUID().uuidString)")
    }

    private func beginBackgroundWork() {
        UIApplication.shared.isIdleTimerDisabled = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "PhotoForge motorsport backup") { [weak self] in
            self?.endBackgroundWork()
        }
    }

    private func endBackgroundWork() {
        UIApplication.shared.isIdleTimerDisabled = false
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func targetIdentity(_ target: MotorsportBackupTarget) -> String {
        let path: String
        switch target.location {
        case .local:
            let url = target.path == "/" ? LocalStore.root : URL(fileURLWithPath: target.path)
            path = url.standardizedFileURL.path.lowercased()
        case .external:
            path = target.path.split(separator: "/").joined(separator: "/").lowercased()
        case .server:
            path = target.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return "\(target.location.id)|\(path)"
    }

    private static func safeFilename(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
            .union(.newlines)
            .union(.controlCharacters)
        let replaced = String(value.unicodeScalars.map { invalid.contains($0) ? "_" : Character($0) })
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return String((replaced.isEmpty ? "Photo" : replaced).prefix(120))
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    nonisolated private static func xmlEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func captureDetails(at url: URL) -> (date: Date?,
                                                         coordinate: CLLocationCoordinate2D?,
                                                         camera: MotorsportCameraIdentity,
                                                         settings: MotorsportCaptureSettings) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (nil, nil, unknownCameraIdentity, MotorsportCaptureSettings(iso: nil,
                                                                               shutterSpeed: nil,
                                                                               aperture: nil,
                                                                               focalLength: nil,
                                                                               lens: nil))
        }
        return (captureDate(from: properties),
                captureCoordinate(from: properties),
                captureCameraIdentity(from: properties),
                captureSettings(from: properties))
    }

    private static func captureSettings(from properties: [CFString: Any]) -> MotorsportCaptureSettings {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let isoValues = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber]
        return MotorsportCaptureSettings(
            iso: isoValues?.first?.intValue
                ?? (exif[kCGImagePropertyExifISOSpeedRatings] as? NSNumber)?.intValue,
            shutterSpeed: (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue,
            aperture: (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue,
            focalLength: (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue,
            lens: ((exif[kCGImagePropertyExifLensModel] as? String)
                ?? (tiff["LensModel" as CFString] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static var unknownCameraIdentity: MotorsportCameraIdentity {
        MotorsportCameraIdentity(id: "unknown-camera",
                                 displayName: "Unknown camera (no EXIF identity)",
                                 hasBodySerial: false)
    }

    private static func captureDate(from properties: [CFString: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: text) else { return nil }
        let subsecond = (exif["SubsecTimeOriginal" as CFString] as? String)
            ?? (exif["SubsecTimeOriginal" as CFString] as? NSNumber)?.stringValue
        guard let subsecond, let fraction = Double("0.\(subsecond)") else { return date }
        return date.addingTimeInterval(fraction)
    }

    private static func captureCameraIdentity(from properties: [CFString: Any]) -> MotorsportCameraIdentity {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let make = (tiff[kCGImagePropertyTIFFMake] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (tiff[kCGImagePropertyTIFFModel] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = [make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        guard !name.isEmpty else {
            return unknownCameraIdentity
        }
        if let serial = bodySerial(in: properties) {
            let id = "body:\(name.lowercased())|\(serial.lowercased())"
            return MotorsportCameraIdentity(id: id,
                                            displayName: "\(name) · camera body",
                                            hasBodySerial: true)
        }
        let id = "model:\(name.lowercased())"
        return MotorsportCameraIdentity(id: id,
                                        displayName: "\(name) · model only",
                                        hasBodySerial: false)
    }

    private static func bodySerial(in value: Any, depth: Int = 0) -> String? {
        guard depth < 6, let dictionary = value as? NSDictionary else { return nil }
        for (rawKey, rawValue) in dictionary {
            let key = String(describing: rawKey).lowercased()
            if (key.contains("bodyserial") || key.contains("camerabodyserial") || key == "serialnumber"),
               !key.contains("lens") {
                let serial = String(describing: rawValue)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !serial.isEmpty, serial != "0" { return serial }
            }
            if let nested = bodySerial(in: rawValue, depth: depth + 1) { return nested }
        }
        return nil
    }

    private static func captureCoordinate(from properties: [CFString: Any]) -> CLLocationCoordinate2D? {
        guard let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let latitude = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
              let longitude = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue else { return nil }
        let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N"
        let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
        let signedLatitude = latitudeRef == "S" ? -latitude : latitude
        let signedLongitude = longitudeRef == "W" ? -longitude : longitude
        guard (-90...90).contains(signedLatitude), (-180...180).contains(signedLongitude) else { return nil }
        return CLLocationCoordinate2D(latitude: signedLatitude, longitude: signedLongitude)
    }
}

private enum FileDigest {
    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1_048_576) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func copyResuming(from source: URL, to partial: URL) throws {
        let sourceSize = try fileSize(source)
        var offset: UInt64 = 0
        if FileManager.default.fileExists(atPath: partial.path) {
            let partialSize = try fileSize(partial)
            if partialSize <= sourceSize, try prefixMatches(source, partial, length: partialSize) {
                offset = partialSize
            } else {
                try FileManager.default.removeItem(at: partial)
            }
        }
        if !FileManager.default.fileExists(atPath: partial.path) {
            guard FileManager.default.createFile(atPath: partial.path, contents: nil) else {
                throw RemoteError.connection("Could not create a temporary backup file.")
            }
        }

        let input = try FileHandle(forReadingFrom: source)
        let output = try FileHandle(forWritingTo: partial)
        defer {
            try? input.close()
            try? output.close()
        }
        try input.seek(toOffset: offset)
        try output.seekToEnd()
        while true {
            let data = try input.read(upToCount: 1_048_576) ?? Data()
            if data.isEmpty { break }
            try output.write(contentsOf: data)
        }
        try output.synchronize()
    }

    private static func fileSize(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber else {
            throw RemoteError.protocolError("Could not read the file size for \(url.lastPathComponent).")
        }
        return size.uint64Value
    }

    private static func prefixMatches(_ source: URL, _ partial: URL, length: UInt64) throws -> Bool {
        let input = try FileHandle(forReadingFrom: source)
        let existing = try FileHandle(forReadingFrom: partial)
        defer {
            try? input.close()
            try? existing.close()
        }
        var remaining = length
        while remaining > 0 {
            let count = Int(min(remaining, 1_048_576))
            let sourceData = try input.read(upToCount: count) ?? Data()
            let partialData = try existing.read(upToCount: count) ?? Data()
            guard sourceData.count == count, partialData == sourceData else { return false }
            remaining -= UInt64(count)
        }
        return true
    }
}
