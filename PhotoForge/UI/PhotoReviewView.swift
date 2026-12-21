import MapKit
import Photos
import SwiftUI
import ImageIO
import UIKit

struct PhotoAnnotation: Codable, Equatable {
    var rating = 0
    var rejected = false
    var event = ""
    var track = ""
    var session = ""
    var carNumber = ""
    var driver = ""
    var corner = ""
    var captureDetails = ""
    var adjustments: PhotoAdjustments? = nil
    var mediaType: MediaKind = .photo
    var stableID: UUID? = nil
    var fieldTimestamps: PhotoAnnotationFieldTimestamps? = nil

    enum CodingKeys: String, CodingKey {
        case rating
        case rejected
        case event
        case track
        case session
        case carNumber
        case driver
        case corner
        case captureDetails
        case adjustments
        case mediaType
        case stableID
        case fieldTimestamps
    }

    init(rating: Int = 0,
         rejected: Bool = false,
         event: String = "",
         track: String = "",
         session: String = "",
         carNumber: String = "",
         driver: String = "",
         corner: String = "",
         captureDetails: String = "",
         adjustments: PhotoAdjustments? = nil,
         mediaType: MediaKind = .photo,
         stableID: UUID? = nil,
         fieldTimestamps: PhotoAnnotationFieldTimestamps? = nil) {
        self.rating = rating
        self.rejected = rejected
        self.event = event
        self.track = track
        self.session = session
        self.carNumber = carNumber
        self.driver = driver
        self.corner = corner
        self.captureDetails = captureDetails
        self.adjustments = adjustments
        self.mediaType = mediaType
        self.stableID = stableID
        self.fieldTimestamps = fieldTimestamps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rating = try container.decodeIfPresent(Int.self, forKey: .rating) ?? 0
        rejected = try container.decodeIfPresent(Bool.self, forKey: .rejected) ?? false
        event = try container.decodeIfPresent(String.self, forKey: .event) ?? ""
        track = try container.decodeIfPresent(String.self, forKey: .track) ?? ""
        session = try container.decodeIfPresent(String.self, forKey: .session) ?? ""
        carNumber = try container.decodeIfPresent(String.self, forKey: .carNumber) ?? ""
        driver = try container.decodeIfPresent(String.self, forKey: .driver) ?? ""
        corner = try container.decodeIfPresent(String.self, forKey: .corner) ?? ""
        captureDetails = try container.decodeIfPresent(String.self, forKey: .captureDetails) ?? ""
        adjustments = try container.decodeIfPresent(PhotoAdjustments.self, forKey: .adjustments)
        mediaType = try container.decodeIfPresent(MediaKind.self, forKey: .mediaType) ?? .photo
        stableID = try container.decodeIfPresent(UUID.self, forKey: .stableID)
        fieldTimestamps = try container.decodeIfPresent(PhotoAnnotationFieldTimestamps.self, forKey: .fieldTimestamps)
    }

    static func == (lhs: PhotoAnnotation, rhs: PhotoAnnotation) -> Bool {
        lhs.rating == rhs.rating &&
        lhs.rejected == rhs.rejected &&
        lhs.event == rhs.event &&
        lhs.track == rhs.track &&
        lhs.session == rhs.session &&
        lhs.carNumber == rhs.carNumber &&
        lhs.driver == rhs.driver &&
        lhs.corner == rhs.corner &&
        lhs.captureDetails == rhs.captureDetails &&
        lhs.adjustments == rhs.adjustments &&
        lhs.mediaType == rhs.mediaType
    }

    var searchableText: String {
        [event, track, session, carNumber, driver, corner, captureDetails]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

@MainActor
final class PhotoAnnotationObserver: ObservableObject {
    static let shared = PhotoAnnotationObserver()
    @Published private(set) var revision: Int = 0

    func notifyChanged() {
        revision += 1
    }
}

private final class AnnotationPersistenceCoordinator: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "PhotoForge.PhotoAnnotationStore.persist", qos: .utility)
    private var pendingSnapshot: [String: PhotoAnnotation]?
    private var pendingWorkItem: DispatchWorkItem?

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func enqueue(_ snapshot: [String: PhotoAnnotation]) {
        lock.lock()
        pendingSnapshot = snapshot
        pendingWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.writePendingSnapshot()
        }
        pendingWorkItem = item
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    func flush() {
        cancelPendingWorkItem()
        queue.sync {
            if let snapshot = takePendingSnapshot() {
                Self.write(snapshot, to: fileURL)
            }
        }
    }

    private func cancelPendingWorkItem() {
        lock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        lock.unlock()
    }

    private func takePendingSnapshot() -> [String: PhotoAnnotation]? {
        lock.lock()
        defer { lock.unlock() }
        pendingWorkItem = nil
        let snapshot = pendingSnapshot
        pendingSnapshot = nil
        return snapshot
    }

    private func writePendingSnapshot() {
        guard let snapshot = takePendingSnapshot() else { return }
        Self.write(snapshot, to: fileURL)
    }

    private static func write(_ snapshot: [String: PhotoAnnotation], to fileURL: URL) {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort persistence on background queue
        }
    }
}

@MainActor
enum PhotoAnnotationStore {
    private static let fileURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PhotoForge", isDirectory: true)
        .appendingPathComponent("photo-catalog.json")

    private static let persistence = AnnotationPersistenceCoordinator(fileURL: fileURL)
    private static var annotations: [String: PhotoAnnotation] = loadAll()

    static func annotation(for item: RemoteItem, in location: StorageLocation) -> PhotoAnnotation {
        annotations[key(for: item, in: location)] ?? PhotoAnnotation()
    }

    static func storedAnnotation(for item: RemoteItem, in location: StorageLocation) -> PhotoAnnotation? {
        annotations[key(for: item, in: location)]
    }

    static func searchResults(query: String, in location: StorageLocation) -> [RemoteItem] {
        guard !query.isEmpty else { return [] }
        let prefix = "\(location.id)|"
        return annotations.compactMap { storedKey, annotation in
            guard storedKey.hasPrefix(prefix),
                  annotation.searchableText.localizedCaseInsensitiveContains(query) else { return nil }
            let path = String(storedKey.dropFirst(prefix.count))
            let name = RemotePath.lastComponent(path)
            let allowed = FeatureFlags.isVideoSupportEnabled
                ? PhotoFileFormat.allMediaExtensionsUpper
                : PhotoFileFormat.allPhotoExtensionsUpper
            guard allowed.contains(URL(fileURLWithPath: name).pathExtension.uppercased()) else { return nil }
            return RemoteItem(name: name, path: path, isDirectory: false, size: 0, modified: nil)
        }
    }

    static func annotationsSnapshot() -> [String: PhotoAnnotation] {
        annotations
    }

    @discardableResult
    static func mergeSyncedAnnotations(_ incoming: [String: PhotoAnnotation]) throws -> Int {
        guard !incoming.isEmpty else { return 0 }
        var updated = annotations
        var changed = 0
        for (annotationKey, remoteValue) in incoming {
            if let existing = updated[annotationKey] {
                let merged = SyncConflictMerger.merge(local: existing, remote: remoteValue)
                if merged != existing || merged.fieldTimestamps != existing.fieldTimestamps {
                    updated[annotationKey] = merged
                    changed += 1
                }
            } else {
                updated[annotationKey] = remoteValue
                changed += 1
            }
        }
        if changed > 0 {
            annotations = updated
            persistence.enqueue(updated)
            PhotoAnnotationObserver.shared.notifyChanged()
        }
        return changed
    }

    static func save(_ annotation: PhotoAnnotation, for item: RemoteItem, in location: StorageLocation) throws {
        try save([(item: item, annotation: annotation)], in: location)
    }

    static func save(_ updates: [(item: RemoteItem, annotation: PhotoAnnotation)],
                     in location: StorageLocation) throws {
        guard !updates.isEmpty else { return }
        var updated = annotations
        let suppressSync = CatalogSyncEngine.suppressionGate.isSuppressed
        let nowHLC = CatalogSyncEngine.currentHLCNow()
        var changedKeys: [String] = []

        for update in updates {
            let k = key(for: update.item, in: location)
            if suppressSync {
                updated[k] = update.annotation
            } else {
                updated[k] = SyncConflictMerger.stampModifiedAnnotation(
                    previous: updated[k],
                    current: update.annotation,
                    clock: nowHLC
                )
                changedKeys.append(k)
            }
        }
        annotations = updated
        persistence.enqueue(updated)
        PhotoAnnotationObserver.shared.notifyChanged()

        if !suppressSync && !changedKeys.isEmpty {
            Task { @MainActor in
                for k in changedKeys {
                    CatalogSyncEngine.shared.recordLocalChange(entityKind: .photoAnnotation, entityKey: k)
                }
            }
        }
    }

    static func removeAnnotations(for items: [RemoteItem], in location: StorageLocation) throws {
        guard !items.isEmpty else { return }
        var updated = annotations
        for item in items {
            updated.removeValue(forKey: key(for: item, in: location))
        }
        guard updated.count != annotations.count else { return }
        annotations = updated
        persistence.enqueue(updated)
        PhotoAnnotationObserver.shared.notifyChanged()
    }

    static func renameAnnotations(_ paths: [(from: String, to: String)],
                                  in location: StorageLocation) throws {
        guard !paths.isEmpty else { return }
        var updated = annotations
        var moved: [String: PhotoAnnotation] = [:]
        for path in paths {
            let oldKey = "\(location.id)|\(path.from)"
            if let annotation = annotations[oldKey] {
                moved["\(location.id)|\(path.to)"] = annotation
            }
        }
        for path in paths {
            updated.removeValue(forKey: "\(location.id)|\(path.from)")
        }
        for (key, annotation) in moved {
            updated[key] = annotation
        }
        guard !moved.isEmpty else { return }
        annotations = updated
        persistence.enqueue(updated)
        PhotoAnnotationObserver.shared.notifyChanged()
    }

    static func renameAnnotation(for item: RemoteItem, to newPath: String, in location: StorageLocation) throws {
        let oldKey = key(for: item, in: location)
        guard let annotation = annotations[oldKey] else { return }
        let newItem = RemoteItem(name: RemotePath.lastComponent(newPath),
                                 path: newPath,
                                 isDirectory: item.isDirectory,
                                 size: item.size,
                                 modified: item.modified)
        var updated = annotations
        updated.removeValue(forKey: oldKey)
        updated[key(for: newItem, in: location)] = annotation
        annotations = updated
        persistence.enqueue(updated)
        PhotoAnnotationObserver.shared.notifyChanged()
    }

    static func flushPendingPersistence() {
        persistence.flush()
    }

    private static func key(for item: RemoteItem, in location: StorageLocation) -> String {
        "\(location.id)|\(item.path)"
    }

    private static func loadAll() -> [String: PhotoAnnotation] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: PhotoAnnotation].self, from: data) else {
            return [:]
        }
        return decoded
    }
}

struct GPXTrackPoint: Codable {
    let time: Date?
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

@MainActor
enum GPXTrackStore {
    private static let trackRoot = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PhotoForge", isDirectory: true)

    static func load() throws -> [GPXTrackPoint] {
        try load(forEventID: nil)
    }

    static func load(forEventID eventID: UUID?) throws -> [GPXTrackPoint] {
        let trackURL = trackURL(forEventID: eventID)
        guard FileManager.default.fileExists(atPath: trackURL.path) else { return [] }
        let data = try Data(contentsOf: trackURL)
        return try JSONDecoder().decode([GPXTrackPoint].self, from: data)
    }

    static func importTrack(from url: URL) throws -> [GPXTrackPoint] {
        try importTrack(from: url, forEventID: nil)
    }

    static func importTrack(from url: URL, forEventID eventID: UUID?) throws -> [GPXTrackPoint] {
        let parserDelegate = GPXParser()
        let parser = XMLParser(contentsOf: url)
        guard let parser else { throw CocoaError(.fileReadCorruptFile) }
        parser.delegate = parserDelegate
        guard parser.parse() else {
            throw parser.parserError ?? CocoaError(.fileReadCorruptFile)
        }
        guard !parserDelegate.points.isEmpty else {
            throw RemoteError.protocolError("The GPX file contains no valid track points.")
        }
        let trackURL = trackURL(forEventID: eventID)
        let directory = trackURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(parserDelegate.points).write(to: trackURL, options: .atomic)
        return parserDelegate.points
    }

    static func save(_ points: [GPXTrackPoint], forEventID eventID: UUID) throws {
        guard !points.isEmpty else {
            throw RemoteError.protocolError("A GPX route must contain at least one track point.")
        }
        let trackURL = trackURL(forEventID: eventID)
        try FileManager.default.createDirectory(at: trackURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(points).write(to: trackURL, options: .atomic)
    }

    static func removeTrack(forEventID eventID: UUID) throws {
        let url = trackURL(forEventID: eventID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    static func timestampedPointCount(in points: [GPXTrackPoint]) -> Int {
        points.reduce(into: 0) { count, point in
            if point.time != nil { count += 1 }
        }
    }

    static func nearestPoint(to date: Date, in points: [GPXTrackPoint]) -> (GPXTrackPoint, TimeInterval)? {
        let timestampedPoints: [(point: GPXTrackPoint, time: Date)] = points.compactMap { point in
            guard let time = point.time else { return nil }
            return (point, time)
        }
        guard let nearest = timestampedPoints.min(by: {
            abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date))
        }) else { return nil }
        let delta = abs(nearest.time.timeIntervalSince(date))
        return delta <= 10 ? (nearest.point, delta) : nil
    }

    private static func trackURL(forEventID eventID: UUID?) -> URL {
        let filename = eventID.map { "motorsport-track-\($0.uuidString.lowercased()).json" }
            ?? "motorsport-track.json"
        return trackRoot.appendingPathComponent(filename)
    }
}

private final class GPXParser: NSObject, XMLParserDelegate {
    private(set) var points: [GPXTrackPoint] = []
    private var latitude: Double?
    private var longitude: Double?
    private var timeText = ""
    private var pointTime: Date?
    private var isReadingTime = false

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        if elementName == "trkpt" || elementName == "rtept" || elementName == "wpt" {
            latitude = attributeDict["lat"].flatMap(Double.init)
            longitude = attributeDict["lon"].flatMap(Double.init)
            timeText = ""
            pointTime = nil
        } else if elementName == "time", latitude != nil {
            timeText = ""
            isReadingTime = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isReadingTime {
            timeText += string
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        if elementName == "time" {
            pointTime = Self.parseDate(timeText.trimmingCharacters(in: .whitespacesAndNewlines))
            isReadingTime = false
            return
        }
        guard elementName == "trkpt" || elementName == "rtept" || elementName == "wpt" else { return }
        defer {
            latitude = nil
            longitude = nil
            pointTime = nil
            timeText = ""
        }
        guard let latitude, let longitude,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return }
        points.append(GPXTrackPoint(time: pointTime, latitude: latitude, longitude: longitude))
    }

    private static let isoFormatterLock = NSLock()
    private static let fractionalISOFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let standardISOFormatter = ISO8601DateFormatter()

    private static func parseDate(_ text: String) -> Date? {
        isoFormatterLock.lock()
        defer { isoFormatterLock.unlock() }
        if let date = fractionalISOFormatter.date(from: text) { return date }
        return standardISOFormatter.date(from: text)
    }
}

struct PhotoReviewPager: View {
    let items: [RemoteItem]
    let location: StorageLocation
    let gpxEventID: UUID?
    let gpxClockOffset: TimeInterval

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject private var pairingPrefs = PhotoPairingPreferences.shared
    @State private var selectedItemID: String
    @State private var undoToast: (message: String, targetItemID: String, previousAnnotation: PhotoAnnotation)?
    @State private var undoDismissTask: Task<Void, Never>?

    init(items: [RemoteItem],
         selectedItemID: String,
         location: StorageLocation,
         gpxEventID: UUID? = nil,
         gpxClockOffset: TimeInterval = 0) {
        self.items = items
        self.location = location
        self.gpxEventID = gpxEventID
        self.gpxClockOffset = gpxClockOffset
        _selectedItemID = State(initialValue: selectedItemID)
    }

    private var currentIndex: Int {
        items.firstIndex(where: { $0.id == selectedItemID }) ?? 0
    }

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView("No photos", systemImage: "photo")
            } else if items.count == 1, let item = items.first {
                PhotoReviewView(item: item,
                                location: location,
                                gpxEventID: gpxEventID,
                                gpxClockOffset: gpxClockOffset,
                                showsToolbar: true)
            } else if horizontalSizeClass == .regular {
                let activeItem = items.indices.contains(currentIndex) ? items[currentIndex] : items[0]
                VStack(spacing: 0) {
                    PhotoReviewView(item: activeItem,
                                    location: location,
                                    gpxEventID: gpxEventID,
                                    gpxClockOffset: gpxClockOffset,
                                    showsToolbar: true,
                                    onAutoAdvanceAfterCull: { prev, summary in
                                        handleAutoAdvance(previousAnnotation: prev, summary: summary, for: activeItem.id)
                                    })
                        .id(activeItem.id)

                    Divider().background(Theme.divider)

                    FilmstripBar(
                        items: items,
                        location: location,
                        selectedItemID: $selectedItemID
                    )
                }
                .background {
                    HStack {
                        Button("Previous") { moveSelection(by: -1) }
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Button("Next") { moveSelection(by: 1) }
                            .keyboardShortcut(.rightArrow, modifiers: [])
                    }
                    .frame(width: 0, height: 0)
                    .opacity(0.001)
                    .accessibilityHidden(true)
                }
            } else {
                TabView(selection: $selectedItemID) {
                    ForEach(items) { item in
                        PhotoReviewView(item: item,
                                        location: location,
                                        gpxEventID: gpxEventID,
                                        gpxClockOffset: gpxClockOffset,
                                        showsToolbar: selectedItemID == item.id,
                                        onAutoAdvanceAfterCull: { prev, summary in
                                            handleAutoAdvance(previousAnnotation: prev, summary: summary, for: item.id)
                                        })
                            .tag(item.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
        }
        .overlay(alignment: .top) {
            if let undoToast {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(Theme.accent)
                    Text(undoToast.message)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Button("Undo") {
                        performUndoToast()
                    }
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1))
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: undoToast != nil)
        .onAppear { prefetchNeighbors() }
        .onChange(of: selectedItemID) { _, _ in prefetchNeighbors() }
    }

    private func prefetchNeighbors() {
        guard case .local = location, !items.isEmpty else { return }
        let idx = currentIndex
        let candidateIndices = [idx - 2, idx - 1, idx + 1, idx + 2].filter { items.indices.contains($0) }
        let urls = candidateIndices.compactMap { i -> URL? in
            let item = items[i]
            guard !item.isDirectory else { return nil }
            return URL(fileURLWithPath: item.path)
        }
        Thumbnails.prefetch(urls: urls, maxPixel: 1600)
    }

    private func moveSelection(by offset: Int) {
        let next = currentIndex + offset
        guard items.indices.contains(next) else { return }
        selectedItemID = items[next].id
    }

    private func handleAutoAdvance(previousAnnotation: PhotoAnnotation, summary: String, for itemID: String) {
        if let idx = items.firstIndex(where: { $0.id == itemID }) {
            let nextIndex = idx + 1
            if items.indices.contains(nextIndex) {
                selectedItemID = items[nextIndex].id
            }
        }
        undoToast = (summary, itemID, previousAnnotation)
        undoDismissTask?.cancel()
        undoDismissTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            undoToast = nil
        }
    }

    private func performUndoToast() {
        guard let toast = undoToast,
              let targetItem = items.first(where: { $0.id == toast.targetItemID }) else {
            undoToast = nil
            return
        }
        var batch: [(item: RemoteItem, annotation: PhotoAnnotation)] = [(targetItem, toast.previousAnnotation)]
        let siblings = RawCompanionPairer.siblingItems(
            for: [targetItem],
            in: items,
            enabled: pairingPrefs.groupRawCompanionPairs,
            folderPath: { RemotePath.parent(of: $0.path) },
            filename: \.name,
            isDirectory: \.isDirectory
        ).filter { $0.id != targetItem.id }
        for sibling in siblings {
            var siblingAnn = PhotoAnnotationStore.annotation(for: sibling, in: location)
            siblingAnn.rating = toast.previousAnnotation.rating
            siblingAnn.rejected = toast.previousAnnotation.rejected
            batch.append((sibling, siblingAnn))
        }
        try? PhotoAnnotationStore.save(batch, in: location)
        selectedItemID = toast.targetItemID
        undoDismissTask?.cancel()
        undoToast = nil
    }
}

private struct FilmstripBar: View {
    let items: [RemoteItem]
    let location: StorageLocation
    @Binding var selectedItemID: String

    @ObservedObject private var observer = PhotoAnnotationObserver.shared

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(items) { item in
                        FilmstripThumbnailCell(
                            item: item,
                            location: location,
                            isSelected: item.id == selectedItemID,
                            revision: observer.revision
                        )
                        .id(item.id)
                        .onTapGesture {
                            selectedItemID = item.id
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .frame(height: 84)
            .background(Theme.surface)
            .onAppear {
                proxy.scrollTo(selectedItemID, anchor: .center)
            }
            .onChange(of: selectedItemID) { _, newValue in
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }
}

private struct FilmstripThumbnailCell: View {
    let item: RemoteItem
    let location: StorageLocation
    let isSelected: Bool
    let revision: Int

    @State private var thumbnail: UIImage?

    private var annotation: PhotoAnnotation {
        _ = revision
        return PhotoAnnotationStore.annotation(for: item, in: location)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.black.opacity(0.4)
                        .overlay {
                            Image(systemName: "photo")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.textSecondary)
                        }
                }
            }
            .frame(width: 72, height: 64)
            .clipped()

            HStack(spacing: 3) {
                if annotation.rating > 0 {
                    HStack(spacing: 1) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                        Text("\(annotation.rating)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.72), in: Capsule())
                }
                Spacer(minLength: 0)
                if annotation.rejected {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.danger)
                        .background(Circle().fill(.black.opacity(0.7)))
                }
            }
            .padding(4)
        }
        .frame(width: 72, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Theme.accent : Color.white.opacity(0.12), lineWidth: isSelected ? 2.5 : 1)
        )
        .task(id: item.id) {
            await loadThumbnail()
        }
    }

    @MainActor
    private func loadThumbnail() async {
        switch location {
        case .local:
            guard let url = try? LocalStore.localURL(path: item.path, in: .local) else { return }
            let loaded = await ThumbnailDiskCache.shared.loadAsync(url: url, maxPixel: 160)
            guard !Task.isCancelled else { return }
            thumbnail = loaded
        case .external(let drive):
            guard (try? ExternalDriveStore.shared.beginAccess(drive)) != nil else { return }
            defer { ExternalDriveStore.shared.endAccess(drive) }
            guard let url = try? LocalStore.localURL(path: item.path, in: .external(drive)) else { return }
            let loaded = await ThumbnailDiskCache.shared.loadAsync(url: url, maxPixel: 160)
            guard !Task.isCancelled else { return }
            thumbnail = loaded
        case .server(let profile):
            thumbnail = await RemoteThumbnailCache.shared.thumbnail(for: item, on: profile, maxPixel: 160)
        }
    }
}

private enum ReviewInspectorTab: String, CaseIterable, Identifiable {
    case cull = "Cull & Tags"
    case adjust = "Adjust"
    case details = "EXIF & Map"

    var id: String { rawValue }
}

struct PhotoReviewView: View {
    let item: RemoteItem
    let location: StorageLocation
    let gpxEventID: UUID?
    let gpxClockOffset: TimeInterval
    let showsToolbar: Bool

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var queue: DenoiseQueue

    @State private var baseImage: UIImage?
    @State private var displayedImage: UIImage?
    @State private var metadata: [(String, String)] = []
    @State private var annotation = PhotoAnnotation()
    @State private var adjustments = PhotoAdjustments()
    @State private var isHoldingOriginal = false
    @State private var renderAdjustTask: Task<Void, Never>?
    @State private var analysisTask: Task<Void, Never>?
    @State private var focusTask: Task<Void, Never>?

    @State private var inspectorTab: ReviewInspectorTab = .cull
    @State private var showInspector = true
    @State private var showCompactAdjust = false

    @State private var isLoading = true
    @State private var errorText: String?
    @State private var saveMessage: String?
    @State private var temporaryURL: URL?
    @State private var showGPXPicker = false
    @State private var trackPoints: [GPXTrackPoint] = []
    @State private var captureDate: Date?
    @State private var captureCoordinate: CLLocationCoordinate2D?
    @State private var exifCoordinate: CLLocationCoordinate2D?
    @State private var gpxMatch: (point: GPXTrackPoint, delta: TimeInterval)?
    @State private var showZoomViewer = false
    @State private var zoomImage: UIImage?
    @State private var zoomLoadError: String?
    @State private var isAddingToDenoise = false
    @State private var isLoadingZoomImage = false
    @State private var isExportingAdjusted = false
    @State private var exportedShareURL: URL?
    @State private var hasDisappeared = false
    @State private var showHistogram = false
    @State private var showClipping = false
    @State private var showFocusPeaking = false
    @State private var loupeMode: FocusLoupeMode? = nil
    @State private var analysis: PhotoAnalysisResult?
    @State private var focusResult: PhotoFocusSharpnessResult?
    @State private var sharpnessField: FocusSharpnessField?
    @State private var panCheckResult: PanCheckEvaluation?
    @State private var loupePoint = CGPoint(x: 0.5, y: 0.5)
    @State private var loupePatch: UIImage?
    @State private var zoomTargetPoint: CGPoint?

    private var isLoupeActive: Bool {
        loupeMode != nil
    }
    @State private var isAnalyzing = false
    @FocusState private var isEditingTextField: Bool
    @ObservedObject private var cullingPrefs = PhotoCullingPreferences.shared
    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared
    @State private var showExportOptionsSheet = false

    let onAutoAdvanceAfterCull: ((PhotoAnnotation, String) -> Void)?

    init(item: RemoteItem,
         location: StorageLocation,
         gpxEventID: UUID? = nil,
         gpxClockOffset: TimeInterval = 0,
         showsToolbar: Bool = true,
         onAutoAdvanceAfterCull: ((PhotoAnnotation, String) -> Void)? = nil) {
        self.item = item
        self.location = location
        self.gpxEventID = gpxEventID
        self.gpxClockOffset = gpxClockOffset
        self.showsToolbar = showsToolbar
        self.onAutoAdvanceAfterCull = onAutoAdvanceAfterCull
    }

    private var isRawPhoto: Bool {
        ImportedFileStore.denoisableExtensions.contains(item.extensionLabel)
    }

    private var activeCanvasImage: UIImage? {
        if isHoldingOriginal {
            return baseImage
        }
        return displayedImage ?? baseImage
    }

    private var imageAspectRatio: Double? {
        guard let baseImage, baseImage.size.height > 0 else { return nil }
        return Double(baseImage.size.width / baseImage.size.height)
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularWorkspace
            } else {
                compactLayout
            }
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsToolbar {
                if horizontalSizeClass == .regular {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showInspector.toggle()
                            }
                        } label: {
                            Image(systemName: "sidebar.right")
                        }
                        .accessibilityLabel(showInspector ? "Hide Inspector" : "Show Inspector")
                    }
                }
                if isRawPhoto {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            addToDenoise()
                        } label: {
                            if isAddingToDenoise {
                                ProgressView()
                            } else {
                                Image(systemName: "wand.and.stars")
                            }
                        }
                        .accessibilityLabel("Add to Denoise")
                        .disabled(isLoading || isAddingToDenoise)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { saveAnnotation() }
                        .disabled(isLoading)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
        }
        .background {
            if showsToolbar && !isEditingTextField {
                keyboardShortcutsOverlay
            }
        }
        .fullScreenCover(isPresented: $showZoomViewer, onDismiss: {
            zoomImage = nil
            zoomLoadError = nil
            zoomTargetPoint = nil
        }) {
            if let zoomImage {
                ZoomablePhotoView(
                    image: zoomImage,
                    showHistogram: $showHistogram,
                    showClipping: $showClipping,
                    showFocusPeaking: $showFocusPeaking,
                    initialAnalysis: analysis,
                    initialNormalizedFocusPoint: zoomTargetPoint
                )
            } else {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    Group {
                        if isLoadingZoomImage {
                            ProgressView("Loading full-resolution photo…")
                                .tint(.white)
                                .foregroundStyle(.white)
                        } else {
                            VStack(spacing: 12) {
                                Text(zoomLoadError ?? "Could not load the full-resolution photo.")
                                    .multilineTextAlignment(.center)
                                Button("Try Again") { openZoomViewer() }
                                    .buttonStyle(.borderedProminent)
                            }
                            .foregroundStyle(.white)
                            .padding(32)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Button {
                        showZoomViewer = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(.white.opacity(0.18), in: Circle())
                    }
                    .padding(.top, 12)
                    .padding(.trailing, 16)
                    .accessibilityLabel("Close full-resolution photo")
                }
                .preferredColorScheme(.dark)
                .statusBarHidden()
            }
        }
        .sheet(isPresented: Binding(
            get: { exportedShareURL != nil },
            set: { if !$0 {
                if let url = exportedShareURL {
                    try? FileManager.default.removeItem(at: url)
                }
                exportedShareURL = nil
            } }
        )) {
            if let exportedShareURL {
                ShareSheet(items: [exportedShareURL])
            }
        }
        .task {
            let loadedAnnotation = PhotoAnnotationStore.annotation(for: item, in: location)
            annotation = loadedAnnotation
            adjustments = loadedAnnotation.adjustments ?? PhotoAdjustments()
            do {
                trackPoints = try GPXTrackStore.load(forEventID: gpxEventID)
            } catch {
                errorText = "Could not load the saved GPX track: \(error.localizedDescription)"
            }
            await loadPreview()
        }
        .onAppear {
            hasDisappeared = false
        }
        .onChange(of: adjustments) { _, _ in
            scheduleAdjustedPreviewRender(delayNanoseconds: 100_000_000)
        }
        .onChange(of: showHistogram) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showClipping) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showFocusPeaking) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: cullingPrefs.panCheckRegionSize) { _, _ in
            if loupeMode == .panCheck { refreshPanCheckEvaluation() }
        }
        .sheet(isPresented: $showGPXPicker) {
            DocumentPicker(multiple: false, onPick: { urls in
                showGPXPicker = false
                guard let url = urls.first else { return }
                do {
                    defer { try? FileManager.default.removeItem(at: url) }
                    trackPoints = try GPXTrackStore.importTrack(from: url, forEventID: gpxEventID)
                    updateGPXMatch()
                    errorText = nil
                } catch {
                    errorText = "Could not import GPX track: \(error.localizedDescription)"
                }
            }, onCancel: { showGPXPicker = false })
        }
        .sheet(isPresented: $showExportOptionsSheet) {
            PhotoExportOptionsSheet(allowShare: true, title: "Export Processed Photo") { options, target in
                exportProcessedPhoto(options: options, target: target)
            }
        }
        .onDisappear {
            hasDisappeared = true
            renderAdjustTask?.cancel()
            analysisTask?.cancel()
            analysisTask = nil
            focusTask?.cancel()
            focusTask = nil
            sharpnessField = nil
            panCheckResult = nil
            isAnalyzing = false
            cleanupTemporaryURLIfNeeded()
        }
    }

    // MARK: - Adaptive Layouts

    private var compactLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                photoCanvas(minHeight: 220, expandToFill: false)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                if activeCanvasImage != nil {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            PhotoOverlayControlsBar(
                                showHistogram: $showHistogram,
                                showClipping: $showClipping,
                                showFocusPeaking: $showFocusPeaking,
                                isAnalyzing: isAnalyzing
                            )

                            triageOverlayControls
                        }
                    }
                    if showHistogram, let histogram = analysis?.histogram {
                        RGBHistogramView(histogram: histogram)
                    }
                }

                cullingCard

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showCompactAdjust.toggle()
                        }
                    } label: {
                        Card(padding: 12) {
                            HStack {
                                Label("Quick Adjust, .cube Look & Export", systemImage: "slider.horizontal.3")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                if let lutID = adjustments.lutID,
                                   adjustments.hasActiveLUT,
                                   let preset = lutLibrary.preset(id: lutID) {
                                    Pill(text: preset.name, tone: Theme.accent)
                                } else if !adjustments.isIdentity {
                                    Pill(text: "Edited", tone: Theme.accent)
                                }
                                Spacer()
                                Image(systemName: showCompactAdjust ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    if showCompactAdjust {
                        PhotoAdjustmentsPanel(
                            adjustments: $adjustments,
                            imageAspectRatio: imageAspectRatio,
                            previewBaseImage: baseImage,
                            cacheKey: item.id,
                            isExporting: isExportingAdjusted,
                            onExportJPEG: { destination in
                                exportAdjustedJPEG(to: destination)
                            },
                            onExportWithOptions: {
                                showExportOptionsSheet = true
                            }
                        )
                    }
                }

                motorsportCard
                gpsCard
                captureDetailsCard
                statusMessagesSection
            }
            .padding(16)
        }
    }

    private var regularWorkspace: some View {
        HStack(spacing: 0) {
            ZStack {
                Color.black.opacity(0.35)
                VStack(spacing: 10) {
                    photoCanvas(minHeight: 320, expandToFill: true)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)

                    if activeCanvasImage != nil {
                        VStack(spacing: 8) {
                            if showHistogram, let histogram = analysis?.histogram {
                                RGBHistogramView(histogram: histogram, compact: true)
                            }

                            HStack(spacing: 12) {
                                // Quick star & reject bar
                                HStack(spacing: 6) {
                                    ForEach(1...5, id: \.self) { rating in
                                        Button {
                                            setQuickRating(rating)
                                        } label: {
                                            Image(systemName: rating <= annotation.rating ? "star.fill" : "star")
                                                .foregroundStyle(Theme.accent)
                                                .font(.system(size: 16))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    Divider().frame(height: 16)
                                    Button {
                                        toggleQuickReject()
                                    } label: {
                                        Image(systemName: annotation.rejected ? "xmark.circle.fill" : "xmark.circle")
                                            .foregroundStyle(annotation.rejected ? Theme.danger : Theme.textSecondary)
                                            .font(.system(size: 17))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Theme.surface.opacity(0.92), in: Capsule())

                                PhotoOverlayControlsBar(
                                    showHistogram: $showHistogram,
                                    showClipping: $showClipping,
                                    showFocusPeaking: $showFocusPeaking,
                                    isAnalyzing: isAnalyzing
                                )

                                triageOverlayControls

                                Spacer(minLength: 0)

                                if let saveMessage {
                                    Pill(text: saveMessage, tone: Theme.success)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showInspector {
                Divider().background(Theme.divider)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("Inspector", selection: $inspectorTab) {
                            ForEach(ReviewInspectorTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)

                        switch inspectorTab {
                        case .cull:
                            cullingCard
                            motorsportCard
                            keyboardHintsCard
                        case .adjust:
                            PhotoAdjustmentsPanel(
                                adjustments: $adjustments,
                                imageAspectRatio: imageAspectRatio,
                                previewBaseImage: baseImage,
                                cacheKey: item.id,
                                isExporting: isExportingAdjusted,
                                onExportJPEG: { destination in
                                    exportAdjustedJPEG(to: destination)
                                },
                                onExportWithOptions: {
                                    showExportOptionsSheet = true
                                }
                            )
                        case .details:
                            gpsCard
                            captureDetailsCard
                        }

                        statusMessagesSection
                    }
                    .padding(14)
                }
                .frame(width: 340)
                .background(Theme.background)
            }
        }
    }

    @ViewBuilder
    private var triageOverlayControls: some View {
        HStack(spacing: 8) {
            if loupeMode == .panCheck, let panCheckResult {
                PanCheckHeaderPill(evaluation: panCheckResult)
            } else if let focusResult {
                let tier = focusResult.qualityTier
                let tone = sharpnessTierColor(tier)
                HStack(spacing: 4) {
                    Image(systemName: focusResult.targetSource.symbol)
                        .font(.system(size: 10))
                    Text("\(tier.title) \(Int(focusResult.sharpnessScore.rounded()))")
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                }
                .foregroundStyle(tone)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(tone.opacity(0.14), in: Capsule())
            }

            Button {
                loupeMode = (loupeMode == .standard ? nil : .standard)
                if isLoupeActive { refreshLoupePatch() }
            } label: {
                Label("Loupe", systemImage: loupeMode == .standard ? "viewfinder.circle.fill" : "viewfinder.circle")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(loupeMode == .standard ? Theme.accent : Theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(loupeMode == .standard ? Theme.accentSoft : Theme.surfaceRaised))
                    .overlay(Capsule().strokeBorder(loupeMode == .standard ? Theme.accent.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                loupeMode = (loupeMode == .panCheck ? nil : .panCheck)
                if isLoupeActive { refreshLoupePatch() }
                if loupeMode == .panCheck { refreshPanCheckEvaluation() }
            } label: {
                Label("Pan Check", systemImage: FocusLoupeMode.panCheck.symbol)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(loupeMode == .panCheck ? Theme.accent : Theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(loupeMode == .panCheck ? Theme.accentSoft : Theme.surfaceRaised))
                    .overlay(Capsule().strokeBorder(loupeMode == .panCheck ? Theme.accent.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                openSubjectZoom()
            } label: {
                Label("1:1 Subject", systemImage: "scope")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.surfaceRaised))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                let openClaw = OpenClawManager.shared
                let media = openClaw.currentMediaConfig()
                var attachments: [OpenClawAttachmentDraft] = []
                if let img = displayedImage ?? baseImage,
                   let encoded = OpenClawMediaHelper.prepareJPEGAttachment(
                       from: img,
                       fileName: item.name,
                       maxLongEdge: media.maxLongEdge,
                       quality: media.jpegQuality,
                       maxDecodedBytes: media.maxDecodedBytes,
                       stripGPS: media.stripGPS
                   ) {
                    attachments.append(OpenClawAttachmentDraft(
                        fileName: encoded.fileName,
                        jpegData: encoded.data,
                        width: encoded.width,
                        height: encoded.height
                    ))
                }
                var detail: [String: String] = [
                    "file": item.name,
                    "rating": "\(annotation.rating)",
                    "rejected": annotation.rejected ? "true" : "false"
                ]
                var summaryParts = ["\(item.name) (\(annotation.rating)★\(annotation.rejected ? ", rejected" : ""))"]
                if let focusResult {
                    detail["focusScore"] = String(format: "%.1f", focusResult.sharpnessScore)
                    summaryParts.append(String(format: "sharpness %.0f", focusResult.sharpnessScore))
                }
                if let panCheckResult {
                    detail["panCheckVerdict"] = panCheckResult.verdict.title
                    summaryParts.append("pan check: \(panCheckResult.verdict.title) (subject \(Int(panCheckResult.subjectScore.rounded())) vs BG \(Int(panCheckResult.backgroundScore.rounded())))")
                }
                let context = OpenClawContextDraft(
                    title: item.name,
                    summary: summaryParts.joined(separator: " · "),
                    page: "Photo Review",
                    detail: detail
                )
                openClaw.presentChat(
                    prompt: "Review \(item.name) for sharpness, panning quality, and keeper rating.",
                    attachments: attachments,
                    context: context
                )
            } label: {
                Label("Ask OpenClaw", systemImage: "sparkles")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.surfaceRaised))
                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)

            if onAutoAdvanceAfterCull != nil {
                Button {
                    cullingPrefs.autoAdvanceAfterCull.toggle()
                } label: {
                    Label("Auto-Next", systemImage: cullingPrefs.autoAdvanceAfterCull ? "forward.fill" : "forward")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(cullingPrefs.autoAdvanceAfterCull ? Theme.accent : Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(cullingPrefs.autoAdvanceAfterCull ? Theme.accentSoft : Theme.surfaceRaised))
                        .overlay(Capsule().strokeBorder(cullingPrefs.autoAdvanceAfterCull ? Theme.accent.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func photoCanvas(minHeight: CGFloat, expandToFill: Bool) -> some View {
        if let canvasImage = activeCanvasImage {
            ZStack {
                Image(uiImage: canvasImage)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if !isHoldingOriginal && showClipping, let clipping = analysis?.clippingOverlay {
                            Image(uiImage: clipping)
                                .resizable()
                                .scaledToFit()
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        if !isHoldingOriginal && showFocusPeaking, let peaking = analysis?.focusPeakingOverlay {
                            Image(uiImage: peaking)
                                .resizable()
                                .scaledToFit()
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        GeometryReader { geo in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: isLoupeActive ? 0 : 120)
                                        .onChanged { value in
                                            guard isLoupeActive, geo.size.width > 4, geo.size.height > 4 else { return }
                                            let minEdge = loupeMode == .panCheck ? 0.04 : 0.08
                                            let maxEdge = 1.0 - minEdge
                                            let nx = min(maxEdge, max(minEdge, value.location.x / geo.size.width))
                                            let ny = min(maxEdge, max(minEdge, value.location.y / geo.size.height))
                                            loupePoint = CGPoint(x: nx, y: ny)
                                            refreshLoupePatch()
                                            if loupeMode == .panCheck {
                                                refreshPanCheckEvaluation()
                                            }
                                        }
                                )
                                .onTapGesture {
                                    if !isLoupeActive {
                                        openZoomViewer()
                                    }
                                }

                            if loupeMode == .panCheck {
                                PanCheckReticleBox(
                                    normalizedPoint: loupePoint,
                                    regionSize: cullingPrefs.panCheckRegionSize,
                                    containerRect: CGRect(origin: .zero, size: geo.size),
                                    verdict: panCheckResult?.verdict
                                )
                            } else if loupeMode == .standard {
                                Circle()
                                    .strokeBorder(Theme.accent, lineWidth: 1.5)
                                    .background(Circle().fill(Theme.accent.opacity(0.12)))
                                    .frame(width: 26, height: 26)
                                    .overlay(
                                        Image(systemName: "plus")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(Theme.accent)
                                    )
                                    .position(
                                        x: loupePoint.x * geo.size.width,
                                        y: loupePoint.y * geo.size.height
                                    )
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: expandToFill ? .infinity : nil)
            }
            .overlay(alignment: .topTrailing) {
                if let loupePatch {
                    if loupeMode == .panCheck {
                        PanCheckLoupeCard(
                            loupePatch: loupePatch,
                            evaluation: panCheckResult,
                            loupeSize: 108,
                            compact: false,
                            regionSizeBinding: $cullingPrefs.panCheckRegionSize
                        )
                        .padding(10)
                    } else if loupeMode == .standard {
                        ZStack {
                            Image(uiImage: loupePatch)
                                .resizable()
                                .interpolation(.none)
                                .frame(width: 108, height: 108)
                            Circle()
                                .strokeBorder(.white.opacity(0.7), lineWidth: 1)
                                .frame(width: 14, height: 14)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Theme.accent, lineWidth: 1.5)
                        )
                        .overlay(alignment: .bottomLeading) {
                            Text(focusResult?.targetSource.title ?? "100%")
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.68), in: Capsule())
                                .padding(5)
                        }
                        .padding(10)
                        .allowsHitTesting(false)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 8) {
                    if !adjustments.isIdentity {
                        Text(isHoldingOriginal ? "Original" : "Hold Before")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.68), in: Capsule())
                            .foregroundStyle(isHoldingOriginal ? Theme.accent : .white)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { _ in isHoldingOriginal = true }
                                    .onEnded { _ in isHoldingOriginal = false }
                            )
                    }
                    Button {
                        openZoomViewer()
                    } label: {
                        Label("Zoom", systemImage: "magnifyingglass")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.65), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
            }
        } else if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: expandToFill ? .infinity : nil)
        } else {
            ContentUnavailableView("Preview unavailable", systemImage: "photo")
                .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: expandToFill ? .infinity : nil)
        }
    }

    private var keyboardShortcutsOverlay: some View {
        Group {
            Button("Rate 1") { setQuickRating(1) }.keyboardShortcut("1", modifiers: [])
            Button("Rate 2") { setQuickRating(2) }.keyboardShortcut("2", modifiers: [])
            Button("Rate 3") { setQuickRating(3) }.keyboardShortcut("3", modifiers: [])
            Button("Rate 4") { setQuickRating(4) }.keyboardShortcut("4", modifiers: [])
            Button("Rate 5") { setQuickRating(5) }.keyboardShortcut("5", modifiers: [])
            Button("Clear Rating") { clearRating() }.keyboardShortcut("0", modifiers: [])
            Button("Pick 4 Stars") { setQuickRating(4) }.keyboardShortcut("p", modifiers: [])
            Button("Toggle Reject") { toggleQuickReject() }.keyboardShortcut("x", modifiers: [])
            Button("Histogram") { showHistogram.toggle() }.keyboardShortcut("h", modifiers: [])
            Button("Clipping") { showClipping.toggle() }.keyboardShortcut("c", modifiers: [])
            Button("Focus Peaking") { showFocusPeaking.toggle() }.keyboardShortcut("f", modifiers: [])
            Button("Toggle Loupe") {
                loupeMode = (loupeMode == .standard ? nil : .standard)
                if isLoupeActive { refreshLoupePatch() }
            }.keyboardShortcut("l", modifiers: [])
            Button("Toggle Pan Check") {
                loupeMode = (loupeMode == .panCheck ? nil : .panCheck)
                if isLoupeActive { refreshLoupePatch() }
                if loupeMode == .panCheck { refreshPanCheckEvaluation() }
            }.keyboardShortcut("l", modifiers: .shift)
            Button("Smaller Pan Box") {
                cullingPrefs.panCheckRegionSize = cullingPrefs.panCheckRegionSize.steppedSmaller
            }.keyboardShortcut("[", modifiers: [])
            Button("Larger Pan Box") {
                cullingPrefs.panCheckRegionSize = cullingPrefs.panCheckRegionSize.steppedLarger
            }.keyboardShortcut("]", modifiers: [])
            Button("Toggle Auto Advance") {
                cullingPrefs.autoAdvanceAfterCull.toggle()
            }.keyboardShortcut("u", modifiers: [])
            Button("Adjust") {
                if horizontalSizeClass == .regular {
                    showInspector = true
                    inspectorTab = .adjust
                } else {
                    showCompactAdjust.toggle()
                }
            }.keyboardShortcut("a", modifiers: [])
            Button("Zoom") { openZoomViewer() }.keyboardShortcut("z", modifiers: [])
            Button("Zoom Space") { openZoomViewer() }.keyboardShortcut(.space, modifiers: [])
            if isRawPhoto {
                Button("Denoise") { addToDenoise() }.keyboardShortcut("d", modifiers: [])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .accessibilityHidden(true)
    }

    private var cullingCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Cull")
                    Spacer()
                    if onAutoAdvanceAfterCull != nil {
                        Toggle("Auto-Next", isOn: $cullingPrefs.autoAdvanceAfterCull)
                            .toggleStyle(.switch)
                            .labelsHidden()
                        Text("Auto-Next")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(1...5, id: \.self) { rating in
                        Button {
                            setQuickRating(rating)
                        } label: {
                            Image(systemName: rating <= annotation.rating ? "star.fill" : "star")
                                .foregroundStyle(Theme.accent)
                                .font(.system(size: 22))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button {
                        toggleQuickReject()
                    } label: {
                        Label(annotation.rejected ? "Rejected" : "Reject",
                              systemImage: annotation.rejected ? "xmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(annotation.rejected ? Theme.danger : Theme.textSecondary)
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var motorsportCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Shoot tags")
                catalogField("Event", text: $annotation.event)
                catalogField("Track", text: $annotation.track)
                catalogField("Session / lap", text: $annotation.session)
                HStack(spacing: 10) {
                    catalogField("Car #", text: $annotation.carNumber)
                    catalogField("Driver", text: $annotation.driver)
                }
                catalogField("Corner", text: $annotation.corner)
            }
        }
    }

    private var keyboardHintsCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(text: "Keyboard shortcuts")
                Text("←/→ Prev/Next · 1–5 Rate · 0 Clear · X Reject\nH Histogram · C Clipping · F Focus · A Adjust\nZ / Space Zoom · D Denoise · ⌘S Save")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var captureDetailsCard: some View {
        if !metadata.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    SectionLabel(text: "Capture details")
                    ForEach(metadata.indices, id: \.self) { index in
                        let (key, value) = metadata[index]
                        HStack(alignment: .firstTextBaseline) {
                            Text(key).foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text(value)
                                .foregroundStyle(Theme.textPrimary)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.system(size: 12, design: .rounded))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var statusMessagesSection: some View {
        if let errorText {
            Text(errorText)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.danger)
        }
        if let saveMessage {
            Text(saveMessage)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }
        Text("Ratings, tags, and adjustments are stored in PhotoForge on this device; source files are never changed.")
            .font(.system(size: 11, design: .rounded))
            .foregroundStyle(Theme.textSecondary)
    }

    @ViewBuilder
    private var gpsCard: some View {
        if captureCoordinate != nil || !trackPoints.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        SectionLabel(text: "Track map")
                        Spacer()
                        Button {
                            showGPXPicker = true
                        } label: {
                            Label(trackPoints.isEmpty ? "Import GPX" : "Replace GPX",
                                  systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    Map(initialPosition: .region(mapRegion)) {
                        if trackPoints.count > 1 {
                            MapPolyline(coordinates: simplifiedTrack.map(\.coordinate))
                                .stroke(Theme.accent, lineWidth: 3)
                        }
                        if let captureCoordinate {
                            Marker("Photo", coordinate: captureCoordinate)
                                .tint(Theme.success)
                        }
                        if let gpxMatch {
                            Marker("GPX match", coordinate: gpxMatch.point.coordinate)
                                .tint(Theme.accent)
                        }
                    }
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    if let gpxMatch {
                        let adjustment = gpxClockOffset == 0
                            ? ""
                            : " after applying a \(gpxClockOffset > 0 ? "+" : "")\(Int(gpxClockOffset)) second camera-clock correction"
                        Text("Matched to GPX within \(Int(gpxMatch.delta.rounded())) seconds\(adjustment).")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    } else if !trackPoints.isEmpty &&
                                GPXTrackStore.timestampedPointCount(in: trackPoints) == 0 {
                        Text("This GPX provides the route but has no timestamps, so photos cannot be matched by capture time.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    } else if captureDate != nil && !trackPoints.isEmpty {
                        let adjustment = gpxClockOffset == 0
                            ? ""
                            : " after a \(gpxClockOffset > 0 ? "+" : "")\(Int(gpxClockOffset)) second camera-clock correction"
                        Text("No GPX point was within 10 seconds of this photo's capture time\(adjustment).")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        } else {
            Card {
                HStack {
                    Text("No GPS data in this photo.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Import GPX") { showGPXPicker = true }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
            }
        }
    }

    private var simplifiedTrack: [GPXTrackPoint] {
        let strideSize = max(1, trackPoints.count / 1200)
        return Array(trackPoints.enumerated().compactMap { $0.offset.isMultiple(of: strideSize) ? $0.element : nil })
    }

    private var mapRegion: MKCoordinateRegion {
        let coordinates = trackPoints.map(\.coordinate) + [captureCoordinate, gpxMatch?.point.coordinate].compactMap { $0 }
        guard let first = coordinates.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                                      span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1))
        }
        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)
        let latitudeDelta = max(0.01, (latitudes.max() ?? first.latitude) - (latitudes.min() ?? first.latitude))
        let longitudeDelta = max(0.01, (longitudes.max() ?? first.longitude) - (longitudes.min() ?? first.longitude))
        return MKCoordinateRegion(center: first,
                                  span: MKCoordinateSpan(latitudeDelta: latitudeDelta * 1.4,
                                                         longitudeDelta: longitudeDelta * 1.4))
    }

    private func catalogField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .focused($isEditingTextField)
            .font(.system(size: 13, design: .rounded))
            .textInputAutocapitalization(.words)
            .padding(10)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
    }

    private func setQuickRating(_ rating: Int) {
        let previous = annotation
        let nextRating = annotation.rating == rating ? 0 : rating
        annotation.rating = nextRating
        if nextRating > 0 { annotation.rejected = false }
        saveAnnotation(silentMessage: true)
        if cullingPrefs.autoAdvanceAfterCull {
            let label = nextRating == 0 ? "Cleared rating" : "Rated \(nextRating)★"
            onAutoAdvanceAfterCull?(previous, label)
        }
    }

    private func clearRating() {
        let previous = annotation
        annotation.rating = 0
        saveAnnotation(silentMessage: true)
        if cullingPrefs.autoAdvanceAfterCull {
            onAutoAdvanceAfterCull?(previous, "Cleared rating")
        }
    }

    private func toggleQuickReject() {
        let previous = annotation
        annotation.rejected.toggle()
        saveAnnotation(silentMessage: true)
        if cullingPrefs.autoAdvanceAfterCull {
            onAutoAdvanceAfterCull?(previous, annotation.rejected ? "Rejected" : "Unrejected")
        }
    }

    private func openSubjectZoom() {
        zoomTargetPoint = isLoupeActive ? loupePoint : (focusResult?.normalizedFocusPoint ?? loupePoint)
        openZoomViewer()
    }

    private func sharpnessTierColor(_ tier: SharpnessQualityTier) -> Color {
        switch tier {
        case .sharp: return Theme.success
        case .acceptable: return .orange
        case .soft: return Theme.danger
        }
    }

    private func refreshLoupePatch() {
        guard let canvasImage = activeCanvasImage else {
            loupePatch = nil
            return
        }
        loupePatch = PhotoFocusSharpnessAnalyzer.cropLoupePatch(
            from: canvasImage,
            normalizedCenter: loupePoint,
            outputPixelSize: 180,
            magnification: 1.5
        )
    }

    private func refreshPanCheckEvaluation() {
        panCheckResult = sharpnessField?.evaluatePanCheck(
            at: loupePoint,
            regionSize: cullingPrefs.panCheckRegionSize
        )
    }

    @MainActor
    private func refreshFocusAnalysis(for image: UIImage) {
        let expectedID = item.id
        focusTask?.cancel()
        focusTask = Task {
            let analyzed = await PhotoFocusSharpnessAnalyzer.analyzeWithField(image)
            guard !Task.isCancelled, !hasDisappeared, item.id == expectedID else { return }
            focusResult = analyzed?.result
            sharpnessField = analyzed?.field
            if let result = analyzed?.result {
                loupePoint = result.normalizedFocusPoint
                if isLoupeActive { refreshLoupePatch() }
                if loupeMode == .panCheck { refreshPanCheckEvaluation() }
            }
        }
    }

    @MainActor
    private func scheduleAdjustedPreviewRender(delayNanoseconds: UInt64 = 100_000_000) {
        guard let baseImage else { return }
        let snapshot = adjustments
        renderAdjustTask?.cancel()
        if snapshot.isIdentity {
            analysisTask?.cancel()
            analysisTask = nil
            isAnalyzing = false
            displayedImage = baseImage
            analysis = nil
            ensureAnalysisIfNeeded()
            return
        }
        renderAdjustTask = Task {
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled else { return }
            let rendered = await Task.detached(priority: .userInitiated) {
                PhotoAdjustmentRenderer.renderPreview(snapshot, baseImage: baseImage)
            }.value
            guard !Task.isCancelled, !hasDisappeared else { return }
            if let rendered {
                analysisTask?.cancel()
                analysisTask = nil
                isAnalyzing = false
                displayedImage = rendered
                analysis = nil
                ensureAnalysisIfNeeded()
            }
        }
    }

    @MainActor
    private func ensureAnalysisIfNeeded() {
        guard showHistogram || showClipping || showFocusPeaking else { return }
        let needsClipping = showClipping && analysis?.clippingOverlay == nil
        let needsFocus = showFocusPeaking && analysis?.focusPeakingOverlay == nil
        if analysis != nil && !needsClipping && !needsFocus { return }
        guard let previewImage = activeCanvasImage else { return }
        analysisTask?.cancel()
        isAnalyzing = true
        let includeClipping = showClipping
        let includeFocusPeaking = showFocusPeaking
        analysisTask = Task {
            let result = await PhotoImageAnalyzer.analyze(
                previewImage,
                includeClipping: includeClipping,
                includeFocusPeaking: includeFocusPeaking
            )
            guard !Task.isCancelled, !hasDisappeared else { return }
            analysis = result
            isAnalyzing = false
        }
    }

    @MainActor
    private func loadPreview() async {
        renderAdjustTask?.cancel()
        analysisTask?.cancel()
        analysisTask = nil
        focusTask?.cancel()
        focusTask = nil
        isAnalyzing = false
        isLoading = true
        analysis = nil
        focusResult = nil
        sharpnessField = nil
        panCheckResult = nil
        loupePatch = nil
        defer { isLoading = false }
        do {
            let url: URL
            switch location {
            case .local:
                url = try LocalStore.localURL(path: item.path, in: location)
            case .external(let drive):
                _ = try ExternalDriveStore.shared.beginAccess(drive)
                defer { ExternalDriveStore.shared.endAccess(drive) }
                url = try LocalStore.localURL(path: item.path, in: location)
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try Self.makePreview(url: url)
                }.value
                guard !Task.isCancelled, !hasDisappeared else { return }
                baseImage = loaded.0
                displayedImage = loaded.0
                metadata = loaded.1
                captureDate = loaded.2
                exifCoordinate = loaded.3
                updateGPXMatch()
                refreshFocusAnalysis(for: loaded.0)
                if !adjustments.isIdentity {
                    scheduleAdjustedPreviewRender(delayNanoseconds: 0)
                } else {
                    ensureAnalysisIfNeeded()
                }
                return
            case .server(let profile):
                let downloaded = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-\(UUID().uuidString)")
                    .appendingPathExtension(item.extensionLabel.lowercased())
                let provider = ServerStore.shared.provider(for: profile)
                temporaryURL = downloaded
                try await provider.connect()
                try await provider.download(path: item.path, to: downloaded) { _ in }
                url = downloaded
            }
            guard !Task.isCancelled, !hasDisappeared else { return }
            let loaded = try await Task.detached(priority: .userInitiated) {
                try Self.makePreview(url: url)
            }.value
            guard !Task.isCancelled, !hasDisappeared else { return }
            baseImage = loaded.0
            displayedImage = loaded.0
            metadata = loaded.1
            captureDate = loaded.2
            exifCoordinate = loaded.3
            if let reading = loaded.4, let count = reading.shutterCount {
                _ = GearPlannerStore.shared.recordShutterCountReading(
                    cameraModel: reading.cameraModel,
                    serialNumber: reading.serialNumber,
                    shutterCount: count
                )
            }
            updateGPXMatch()
            refreshFocusAnalysis(for: loaded.0)
            if !adjustments.isIdentity {
                scheduleAdjustedPreviewRender(delayNanoseconds: 0)
            } else {
                ensureAnalysisIfNeeded()
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
    }

    nonisolated private static func makePreview(url: URL) throws -> (UIImage, [(String, String)], Date?, CLLocationCoordinate2D?, SonyShutterCountReader.Reading?) {
        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, noCache) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let embeddedOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1800,
            kCGImageSourceShouldCache: false
        ]
        var resolvedThumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, embeddedOptions as CFDictionary)
        if let candidate = resolvedThumbnail, max(candidate.width, candidate.height) < 1000 {
            resolvedThumbnail = nil
        }
        if resolvedThumbnail == nil {
            let fullOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1800,
                kCGImageSourceShouldCache: false
            ]
            resolvedThumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOptions as CFDictionary)
        }
        guard let thumbnail = resolvedThumbnail else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        let reading = SonyShutterCountReader.read(from: url)
        let captureDate = Self.captureDate(
            from: exif[kCGImagePropertyExifDateTimeOriginal] as? String,
            subsecond: exif["SubsecTimeOriginal" as CFString].map { String(describing: $0) }
        )
        var rows: [(String, String)] = []
        func add(_ title: String, _ value: Any?) {
            guard let value else { return }
            let text = String(describing: value)
            if !text.isEmpty { rows.append((title, text)) }
        }
        let make = tiff[kCGImagePropertyTIFFMake] as? String
        let model = tiff[kCGImagePropertyTIFFModel] as? String
        add("Camera", [make, model].compactMap { $0 }.joined(separator: " "))
        add("Lens", exif[kCGImagePropertyExifLensModel])
        add("Body serial", reading?.serialNumber)
        if let count = reading?.shutterCount {
            add("Shutter count", count.formatted())
        }
        add("Captured", exif[kCGImagePropertyExifDateTimeOriginal] ?? tiff[kCGImagePropertyTIFFDateTime])
        add("Exposure", exif[kCGImagePropertyExifExposureTime].map { "\($0)s" })
        add("Aperture", exif[kCGImagePropertyExifFNumber].map { "f/\($0)" })
        add("ISO", exif[kCGImagePropertyExifISOSpeedRatings])
        add("Focal length", exif[kCGImagePropertyExifFocalLength].map { "\($0) mm" })
        var coordinate: CLLocationCoordinate2D?
        if let latitude = gps[kCGImagePropertyGPSLatitude],
           let longitude = gps[kCGImagePropertyGPSLongitude] {
            let latitudeValue = (latitude as? NSNumber)?.doubleValue ?? 0
            let longitudeValue = (longitude as? NSNumber)?.doubleValue ?? 0
            let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N"
            let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
            let signedLatitude = latitudeRef == "S" ? -latitudeValue : latitudeValue
            let signedLongitude = longitudeRef == "W" ? -longitudeValue : longitudeValue
            if (-90...90).contains(signedLatitude), (-180...180).contains(signedLongitude) {
                coordinate = CLLocationCoordinate2D(latitude: signedLatitude, longitude: signedLongitude)
            }
            add("GPS", "\(signedLatitude), \(signedLongitude)")
        }
        return (UIImage(cgImage: thumbnail), rows, captureDate, coordinate, reading)
    }

    private func updateGPXMatch() {
        guard let captureDate else {
            gpxMatch = nil
            return
        }
        gpxMatch = GPXTrackStore.nearestPoint(to: captureDate.addingTimeInterval(gpxClockOffset), in: trackPoints)
        captureCoordinate = exifCoordinate ?? gpxMatch?.point.coordinate
    }

    private final class ReviewCaptureDateFormatterBox: @unchecked Sendable {
        private let lock = NSLock()
        private let formatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            return formatter
        }()

        nonisolated init() {}

        nonisolated func parse(_ value: String, timeZone: TimeZone) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            formatter.timeZone = timeZone
            return formatter.date(from: value)
        }
    }

    nonisolated private static let captureDateFormatters = ReviewCaptureDateFormatterBox()

    nonisolated private static func captureDate(from value: String?, subsecond: String?) -> Date? {
        guard let value else { return nil }
        guard let date = captureDateFormatters.parse(value, timeZone: TimeZone.current) else { return nil }
        guard let subsecond, let fraction = Double("0.\(subsecond)") else { return date }
        return date.addingTimeInterval(fraction)
    }

    private func saveAnnotation(silentMessage: Bool = false) {
        do {
            var updated = annotation
            updated.captureDetails = metadata.map { "\($0.0) \($0.1)" }.joined(separator: " ")
            updated.adjustments = adjustments.isIdentity ? nil : adjustments
            try PhotoAnnotationStore.save(updated, for: item, in: location)
            annotation = updated
            if PhotoPairingPreferences.shared.groupRawCompanionPairs,
               location.isLocalFilesystem,
               (PhotoFileFormat.isRAW(item.name) || PhotoFileFormat.isCompanion(item.name)),
               let itemURL = try? LocalStore.localURL(path: item.path, in: location) {
                let folderURL = itemURL.deletingLastPathComponent()
                let parentRemotePath = RemotePath.parent(of: item.path)
                let stemLower = PhotoFileFormat.stem(of: item.name).lowercased()
                let siblings = (try? FileManager.default.contentsOfDirectory(
                    at: folderURL,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )) ?? []
                var siblingUpdates: [(item: RemoteItem, annotation: PhotoAnnotation)] = []
                for url in siblings where !url.hasDirectoryPath {
                    let name = url.lastPathComponent
                    guard name.lowercased() != item.name.lowercased(),
                          (PhotoFileFormat.isRAW(name) || PhotoFileFormat.isCompanion(name)),
                          PhotoFileFormat.stem(of: name).lowercased() == stemLower else {
                        continue
                    }
                    let siblingPath = RemotePath.join(parentRemotePath, name)
                    let siblingItem = RemoteItem(name: name, path: siblingPath, isDirectory: false, size: 0, modified: nil)
                    var siblingAnnotation = PhotoAnnotationStore.annotation(for: siblingItem, in: location)
                    siblingAnnotation.rating = updated.rating
                    siblingAnnotation.rejected = updated.rejected
                    siblingAnnotation.driver = updated.driver
                    siblingAnnotation.carNumber = updated.carNumber
                    siblingAnnotation.corner = updated.corner
                    siblingAnnotation.adjustments = updated.adjustments
                    siblingUpdates.append((item: siblingItem, annotation: siblingAnnotation))
                }
                if !siblingUpdates.isEmpty {
                    try PhotoAnnotationStore.save(siblingUpdates, in: location)
                }
            }
            if !silentMessage {
                saveMessage = "Saved."
            }
            errorText = nil
        } catch {
            errorText = "Could not save photo tags: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func exportAdjustedJPEG(to destination: PhotoAdjustmentsPanel.AdjustedJPEGDestination) {
        let target: PhotoExportTarget
        switch destination {
        case .filesExports: target = .filesExports
        case .photoLibrary: target = .photoLibrary
        case .share: target = .share
        }
        exportProcessedPhoto(
            options: PhotoExportOptions(format: .jpeg, quality: 0.92, resize: .original, preserveMetadata: true),
            target: target
        )
    }

    @MainActor
    private func exportProcessedPhoto(options: PhotoExportOptions, target: PhotoExportTarget) {
        guard !isExportingAdjusted else { return }
        isExportingAdjusted = true
        let snapshot = adjustments
        let lutName = snapshot.lutID.flatMap { lutLibrary.preset(id: $0)?.name }
        let preparedCube = snapshot.lutID.flatMap { lutLibrary.preparedCube(for: $0) }
        Task {
            defer {
                isExportingAdjusted = false
                cleanupTemporaryURLIfNeeded()
            }
            let tempRenderURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-Export-\(UUID().uuidString)")
                .appendingPathExtension(options.format.fileExtension)
            defer {
                try? FileManager.default.removeItem(at: tempRenderURL)
            }
            do {
                let outFilename = PhotoAdjustmentRenderer.suggestedExportFilename(
                    sourceName: item.name,
                    adjustments: snapshot,
                    lutName: lutName,
                    format: options.format
                )

                switch location {
                case .local:
                    let sourceURL = try LocalStore.localURL(path: item.path, in: .local)
                    try await Task.detached(priority: .userInitiated) {
                        try PhotoAdjustmentRenderer.exportAdjustedImage(
                            from: sourceURL,
                            adjustments: snapshot,
                            options: options,
                            lutCube: preparedCube,
                            to: tempRenderURL
                        )
                    }.value
                case .external(let drive):
                    _ = try ExternalDriveStore.shared.beginAccess(drive)
                    defer { ExternalDriveStore.shared.endAccess(drive) }
                    let sourceURL = try LocalStore.localURL(path: item.path, in: .external(drive))
                    try await Task.detached(priority: .userInitiated) {
                        try PhotoAdjustmentRenderer.exportAdjustedImage(
                            from: sourceURL,
                            adjustments: snapshot,
                            options: options,
                            lutCube: preparedCube,
                            to: tempRenderURL
                        )
                    }.value
                case .server:
                    guard let temporaryURL, FileManager.default.fileExists(atPath: temporaryURL.path) else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    let tempSource = temporaryURL
                    try await Task.detached(priority: .userInitiated) {
                        try PhotoAdjustmentRenderer.exportAdjustedImage(
                            from: tempSource,
                            adjustments: snapshot,
                            options: options,
                            lutCube: preparedCube,
                            to: tempRenderURL
                        )
                    }.value
                }

                let delivered = try await PhotoExportDelivery.deliverFile(
                    at: tempRenderURL,
                    preferredFilename: outFilename,
                    to: target
                )
                if case .share = target {
                    exportedShareURL = delivered.deliveredURL
                } else {
                    saveMessage = delivered.summary
                }
                errorText = nil
            } catch {
                errorText = "Could not export \(options.format.title): \(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func addToDenoise() {
        guard isRawPhoto, !isAddingToDenoise else { return }
        isAddingToDenoise = true
        Task {
            defer {
                isAddingToDenoise = false
                cleanupTemporaryURLIfNeeded()
            }
            do {
                let copiedURL: URL
                switch location {
                case .local:
                    let sourceURL = try LocalStore.localURL(path: item.path, in: location)
                    copiedURL = try await Task.detached(priority: .userInitiated) {
                        try ImportedFileStore.copy(url: sourceURL)
                    }.value
                case .external(let drive):
                    _ = try ExternalDriveStore.shared.beginAccess(drive)
                    defer { ExternalDriveStore.shared.endAccess(drive) }
                    let sourceURL = try LocalStore.localURL(path: item.path, in: location)
                    copiedURL = try await Task.detached(priority: .userInitiated) {
                        try ImportedFileStore.copy(url: sourceURL)
                    }.value
                case .server:
                    guard let temporaryURL,
                          FileManager.default.fileExists(atPath: temporaryURL.path) else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    copiedURL = try await Task.detached(priority: .userInitiated) {
                        try ImportedFileStore.copy(url: temporaryURL)
                    }.value
                }
                queue.add(urls: [copiedURL])
                saveMessage = "Added to the Denoise queue."
                errorText = nil
            } catch {
                errorText = "Could not add photo to Denoise: \(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func openZoomViewer() {
        showZoomViewer = true
        guard !isLoadingZoomImage else { return }
        zoomLoadError = nil
        isLoadingZoomImage = true
        let snapshot = adjustments
        Task {
            defer {
                isLoadingZoomImage = false
                cleanupTemporaryURLIfNeeded()
            }
            do {
                let sourceURL: URL
                switch location {
                case .local:
                    sourceURL = try LocalStore.localURL(path: item.path, in: location)
                case .external(let drive):
                    _ = try ExternalDriveStore.shared.beginAccess(drive)
                    defer { ExternalDriveStore.shared.endAccess(drive) }
                    sourceURL = try LocalStore.localURL(path: item.path, in: location)
                    let rawZoom = try await Self.loadZoomImage(from: sourceURL)
                    let finalZoom = snapshot.isIdentity ? rawZoom : (await Task.detached(priority: .userInitiated) {
                        PhotoAdjustmentRenderer.renderPreview(snapshot, baseImage: rawZoom) ?? rawZoom
                    }.value)
                    guard showZoomViewer else { return }
                    zoomImage = finalZoom
                    return
                case .server:
                    guard let temporaryURL,
                          FileManager.default.fileExists(atPath: temporaryURL.path) else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    sourceURL = temporaryURL
                }
                let rawZoom = try await Self.loadZoomImage(from: sourceURL)
                let finalZoom = snapshot.isIdentity ? rawZoom : (await Task.detached(priority: .userInitiated) {
                    PhotoAdjustmentRenderer.renderPreview(snapshot, baseImage: rawZoom) ?? rawZoom
                }.value)
                guard showZoomViewer else { return }
                zoomImage = finalZoom
            } catch {
                let message = "Could not load the full-resolution photo: \(error.localizedDescription)"
                zoomLoadError = message
                errorText = message
            }
        }
    }

    @MainActor
    private func cleanupTemporaryURLIfNeeded() {
        guard hasDisappeared,
              !showZoomViewer,
              !isAddingToDenoise,
              !isLoadingZoomImage,
              !isExportingAdjusted,
              let temporaryURL else { return }
        try? FileManager.default.removeItem(at: temporaryURL)
        self.temporaryURL = nil
    }

    private static func loadZoomImage(from url: URL) async throws -> UIImage {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
            guard let fullImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let exifOrientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let orientation: UIImage.Orientation
            switch exifOrientation {
            case 2: orientation = .upMirrored
            case 3: orientation = .down
            case 4: orientation = .downMirrored
            case 5: orientation = .leftMirrored
            case 6: orientation = .right
            case 7: orientation = .rightMirrored
            case 8: orientation = .left
            default: orientation = .up
            }
            return UIImage(cgImage: fullImage, scale: 1, orientation: orientation)
        }
        .value
    }
}

private struct ZoomablePhotoView: View {
    let image: UIImage
    @Binding var showHistogram: Bool
    @Binding var showClipping: Bool
    @Binding var showFocusPeaking: Bool
    let initialAnalysis: PhotoAnalysisResult?
    let initialNormalizedFocusPoint: CGPoint?

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var savedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var savedOffset: CGSize = .zero
    @State private var analysis: PhotoAnalysisResult?
    @State private var isAnalyzing = false
    @State private var analysisTask: Task<Void, Never>?
    @State private var didApplyInitialFocusZoom = false

    init(image: UIImage,
         showHistogram: Binding<Bool> = .constant(false),
         showClipping: Binding<Bool> = .constant(false),
         showFocusPeaking: Binding<Bool> = .constant(false),
         initialAnalysis: PhotoAnalysisResult? = nil,
         initialNormalizedFocusPoint: CGPoint? = nil) {
        self.image = image
        _showHistogram = showHistogram
        _showClipping = showClipping
        _showFocusPeaking = showFocusPeaking
        self.initialAnalysis = initialAnalysis
        self.initialNormalizedFocusPoint = initialNormalizedFocusPoint
        _analysis = State(initialValue: initialAnalysis)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if showClipping, let clipping = analysis?.clippingOverlay {
                            Image(uiImage: clipping)
                                .resizable()
                                .scaledToFit()
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        if showFocusPeaking, let peaking = analysis?.focusPeakingOverlay {
                            Image(uiImage: peaking)
                                .resizable()
                                .scaledToFit()
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(savedScale * value, 1), 6)
                            }
                            .onEnded { _ in
                                savedScale = scale
                                if scale == 1 {
                                    offset = .zero
                                    savedOffset = .zero
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard scale > 1 else { return }
                                offset = CGSize(width: savedOffset.width + value.translation.width,
                                                height: savedOffset.height + value.translation.height)
                            }
                            .onEnded { _ in savedOffset = offset }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 24)
                            .onEnded { value in
                                let isZoomedOut = scale <= 1.01
                                let isSwipeDown = value.translation.height > 110
                                    && abs(value.translation.width) < value.translation.height * 0.6
                                if isZoomedOut && isSwipeDown {
                                    dismiss()
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            scale = scale > 1 ? 1 : 2.5
                            savedScale = scale
                            if scale == 1 {
                                offset = .zero
                                savedOffset = .zero
                            }
                        }
                    }

                HStack(spacing: 10) {
                    PhotoOverlayControlsBar(
                        showHistogram: $showHistogram,
                        showClipping: $showClipping,
                        showFocusPeaking: $showFocusPeaking,
                        isAnalyzing: isAnalyzing
                    )
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(.white.opacity(0.18), in: Circle())
                    }
                    .accessibilityLabel("Close zoomed photo")
                }
                .padding(.top, 12)
                .padding(.horizontal, 16)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 10) {
                    if showHistogram, let histogram = analysis?.histogram {
                        RGBHistogramView(histogram: histogram)
                            .padding(.horizontal, 16)
                    }
                    Text("Swipe down to close · Pinch to zoom · Double-tap to reset")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                        .allowsHitTesting(false)
                }
                .padding(.bottom, 24)
            }
            .onAppear {
                applyInitialFocusZoomIfNeeded(in: geometry.size)
            }
        }
        .statusBarHidden()
        .task { ensureAnalysisIfNeeded() }
        .onChange(of: showHistogram) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showClipping) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showFocusPeaking) { _, _ in ensureAnalysisIfNeeded() }
        .onDisappear {
            analysisTask?.cancel()
            analysisTask = nil
            isAnalyzing = false
        }
    }

    private func applyInitialFocusZoomIfNeeded(in containerSize: CGSize) {
        guard !didApplyInitialFocusZoom,
              let point = initialNormalizedFocusPoint,
              containerSize.width > 0, containerSize.height > 0,
              image.size.width > 0, image.size.height > 0 else {
            return
        }
        didApplyInitialFocusZoom = true
        let fitScale = min(containerSize.width / image.size.width, containerSize.height / image.size.height)
        let fitW = image.size.width * fitScale
        let fitH = image.size.height * fitScale
        let targetScale: CGFloat = 3.5
        let maxX = max(0, (containerSize.width * (targetScale - 1)) / 2)
        let maxY = max(0, (containerSize.height * (targetScale - 1)) / 2)
        let rawX = (0.5 - point.x) * fitW * targetScale
        let rawY = (0.5 - point.y) * fitH * targetScale
        let clamped = CGSize(
            width: max(-maxX, min(maxX, rawX)),
            height: max(-maxY, min(maxY, rawY))
        )
        scale = targetScale
        savedScale = targetScale
        offset = clamped
        savedOffset = clamped
    }

    @MainActor
    private func ensureAnalysisIfNeeded() {
        guard showHistogram || showClipping || showFocusPeaking else { return }
        let needsClipping = showClipping && analysis?.clippingOverlay == nil
        let needsFocus = showFocusPeaking && analysis?.focusPeakingOverlay == nil
        if analysis != nil && !needsClipping && !needsFocus { return }
        analysisTask?.cancel()
        isAnalyzing = true
        let sourceImage = image
        let includeClipping = showClipping
        let includeFocusPeaking = showFocusPeaking
        analysisTask = Task {
            let result = await PhotoImageAnalyzer.analyze(
                sourceImage,
                includeClipping: includeClipping,
                includeFocusPeaking: includeFocusPeaking
            )
            guard !Task.isCancelled else { return }
            analysis = result
            isAnalyzing = false
        }
    }
}
