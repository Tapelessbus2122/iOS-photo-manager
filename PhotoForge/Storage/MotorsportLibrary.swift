import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UIKit

struct MotorsportEvent: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var track: String
    var date: Date
    var sessions: [MotorsportSession] = []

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

enum MotorsportColorLabel: String, Codable, CaseIterable, Identifiable, Equatable {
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

    var id: String { url.path }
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
    @Published private(set) var events: [MotorsportEvent] = []
    @Published private(set) var photos: [MotorsportPhoto] = []
    @Published private(set) var selectedEventID: UUID?
    @Published private(set) var selectedSessionID: UUID?
    @Published private(set) var metadataPresets: [MotorsportMetadataPreset] = []
    @Published private(set) var isBackingUp = false
    @Published private(set) var backupStatus = ""
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private let fileManager = FileManager.default
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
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
            selectedEventID = events.first?.id
            selectedSessionID = events.first?.sessions.first?.id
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

    var selectedEvent: MotorsportEvent? {
        events.first { $0.id == selectedEventID }
    }

    var selectedSession: MotorsportSession? {
        selectedEvent?.sessions.first { $0.id == selectedSessionID }
    }

    var bannerText: String? {
        isBackingUp ? backupStatus : nil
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

    func addEvent(name: String, track: String, date: Date) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MotorsportFileError.invalidTemplate("Enter an event name.")
        }
        let event = MotorsportEvent(name: trimmedName,
                                   track: track.trimmingCharacters(in: .whitespacesAndNewlines),
                                   date: date)
        let previousEventID = selectedEventID
        let previousSessionID = selectedSessionID
        events.append(event)
        selectedEventID = event.id
        selectedSessionID = nil
        do {
            try persist()
            try refreshPhotos()
        } catch {
            events.removeAll { $0.id == event.id }
            selectedEventID = previousEventID
            selectedSessionID = previousSessionID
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
                let date = Self.captureDate(at: url)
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
                                       captureDate: date)
            }
            .sorted { $0.captureDate > $1.captureDate }
    }

    func importFiles(_ urls: [URL]) async throws {
        guard let folder = sessionFolder else { throw MotorsportFileError.noEventOrSession }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        var knownDigests = Set<String>()
        let existing = try fileManager.contentsOfDirectory(at: folder,
                                                           includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles])
        for url in existing where supportedPhotoExtensions.contains(url.pathExtension.lowercased()) {
            knownDigests.insert(try await Task.detached(priority: .utility) {
                try FileDigest.sha256(url)
            }.value)
        }

        var imported = 0
        var duplicates = 0
        var ignored = 0
        for url in urls {
            guard supportedPhotoExtensions.contains(url.pathExtension.lowercased()) else {
                ignored += 1
                continue
            }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let digest = try await Task.detached(priority: .utility) {
                try FileDigest.sha256(url)
            }.value
            guard !knownDigests.contains(digest) else {
                duplicates += 1
                continue
            }
            let target = LocalStore.unique(folder.appendingPathComponent(url.lastPathComponent))
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.copyItem(at: url, to: target)
            }.value
            knownDigests.insert(digest)
            imported += 1
        }
        try refreshPhotos()
        statusMessage = "Imported \(imported) photo\(imported == 1 ? "" : "s"); skipped \(duplicates) duplicate\(duplicates == 1 ? "" : "s"); ignored \(ignored) unsupported file\(ignored == 1 ? "" : "s")."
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

    func writeXMP(photoIDs: Set<String>) throws {
        guard let event = selectedEvent, let session = selectedSession else {
            throw MotorsportFileError.noEventOrSession
        }
        let selected = photos.filter { photoIDs.contains($0.id) }
        for photo in selected {
            let metadata = photo.metadata
            let keywords = [
                event.name, event.track, session.name, metadata.driver,
                metadata.carNumber, metadata.carClass, metadata.position
            ].filter { !$0.isEmpty }
            let subject = keywords.map { "<rdf:li>\(Self.xmlEscape($0))</rdf:li>" }.joined()
            let xml = """
            <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
              <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
                <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/">
                  <dc:subject><rdf:Bag>\(subject)</rdf:Bag></dc:subject>
                  <photoshop:Instructions>\(Self.xmlEscape(metadata.position))</photoshop:Instructions>
                  <xmp:Rating xmlns:xmp="http://ns.adobe.com/xap/1.0/">\(metadata.rejected ? -1 : metadata.rating)</xmp:Rating>
                  <xmp:Label xmlns:xmp="http://ns.adobe.com/xap/1.0/">\(Self.xmlEscape(metadata.colorLabel?.title ?? ""))</xmp:Label>
                </rdf:Description>
              </rdf:RDF>
            </x:xmpmeta>
            <?xpacket end="w"?>
            """
            let sidecar = photo.url.deletingPathExtension().appendingPathExtension("xmp")
            try Data(xml.utf8).write(to: sidecar, options: .atomic)
        }
        statusMessage = "Wrote XMP sidecars for \(selected.count) photo\(selected.count == 1 ? "" : "s")."
    }

    func backupSession(to targets: [MotorsportBackupTarget]) async throws -> MotorsportBackupSummary {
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
            if entries.contains(where: { !$0.isDirectory && $0.name == ".\(source.lastPathComponent).photoforge-partial" }) {
                try await server.remove(path: partialPath, isDirectory: false)
            }
            let verificationURL = temporaryURL()
            defer { try? fileManager.removeItem(at: verificationURL) }
            do {
                try await server.upload(localURL: source, to: partialPath) { _ in }
                try await server.download(path: partialPath, to: verificationURL) { _ in }
                let copiedDigest = try await Task.detached(priority: .utility) {
                    try FileDigest.sha256(verificationURL)
                }.value
                guard copiedDigest == digest else {
                    throw RemoteError.protocolError("Checksum verification failed for \(source.lastPathComponent).")
                }
                try await server.rename(from: partialPath, to: finalPath)
                return false
            } catch {
                try? await server.remove(path: partialPath, isDirectory: false)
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

    private func createSessionFolder(eventID: UUID, sessionID: UUID) throws {
        let folder = Self.libraryRoot
            .appendingPathComponent(eventID.uuidString, isDirectory: true)
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func persist() throws {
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

    private static func xmlEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func captureDate(at url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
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
