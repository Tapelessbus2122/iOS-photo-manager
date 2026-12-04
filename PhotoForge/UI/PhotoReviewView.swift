import SwiftUI
import ImageIO
import UIKit
import MapKit

struct PhotoAnnotation: Codable {
    var rating = 0
    var rejected = false
    var event = ""
    var track = ""
    var session = ""
    var carNumber = ""
    var driver = ""
    var corner = ""
    var captureDetails = ""

    var searchableText: String {
        [event, track, session, carNumber, driver, corner, captureDetails]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

@MainActor
enum PhotoAnnotationStore {
    private static let fileURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PhotoForge", isDirectory: true)
        .appendingPathComponent("photo-catalog.json")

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
            let ext = URL(fileURLWithPath: name).pathExtension.uppercased()
            guard ["DNG", "CR2", "CR3", "NEF", "ARW", "RAF", "ORF", "RW2",
                   "TIF", "TIFF", "JPG", "JPEG", "HEIC", "PNG"].contains(ext) else { return nil }
            return RemoteItem(name: name, path: path, isDirectory: false, size: 0, modified: nil)
        }
    }

    static func save(_ annotation: PhotoAnnotation, for item: RemoteItem, in location: StorageLocation) throws {
        try save([(item: item, annotation: annotation)], in: location)
    }

    static func save(_ updates: [(item: RemoteItem, annotation: PhotoAnnotation)],
                     in location: StorageLocation) throws {
        guard !updates.isEmpty else { return }
        var updated = annotations
        for update in updates {
            updated[key(for: update.item, in: location)] = update.annotation
        }
        try persist(updated)
        annotations = updated
    }

    static func removeAnnotations(for items: [RemoteItem], in location: StorageLocation) throws {
        guard !items.isEmpty else { return }
        var updated = annotations
        for item in items {
            updated.removeValue(forKey: key(for: item, in: location))
        }
        guard updated.count != annotations.count else { return }
        try persist(updated)
        annotations = updated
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
        try persist(updated)
        annotations = updated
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
        try persist(updated)
        annotations = updated
    }

    private static func persist(_ annotations: [String: PhotoAnnotation]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(annotations)
        try data.write(to: fileURL, options: .atomic)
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

    private static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }
}

struct PhotoReviewPager: View {
    let items: [RemoteItem]
    let location: StorageLocation
    let gpxEventID: UUID?
    let gpxClockOffset: TimeInterval

    @State private var selectedItemID: String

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
            } else {
                TabView(selection: $selectedItemID) {
                    ForEach(items) { item in
                        PhotoReviewView(item: item,
                                        location: location,
                                        gpxEventID: gpxEventID,
                                        gpxClockOffset: gpxClockOffset,
                                        showsToolbar: selectedItemID == item.id)
                            .tag(item.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
        }
    }
}

struct PhotoReviewView: View {
    let item: RemoteItem
    let location: StorageLocation
    let gpxEventID: UUID?
    let gpxClockOffset: TimeInterval
    let showsToolbar: Bool

    @EnvironmentObject private var queue: DenoiseQueue
    @State private var image: UIImage?
    @State private var metadata: [(String, String)] = []
    @State private var annotation = PhotoAnnotation()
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
    @State private var hasDisappeared = false
    @State private var showHistogram = false
    @State private var showClipping = false
    @State private var showFocusPeaking = false
    @State private var analysis: PhotoAnalysisResult?
    @State private var isAnalyzing = false

    init(item: RemoteItem,
         location: StorageLocation,
         gpxEventID: UUID? = nil,
         gpxClockOffset: TimeInterval = 0,
         showsToolbar: Bool = true) {
        self.item = item
        self.location = location
        self.gpxEventID = gpxEventID
        self.gpxClockOffset = gpxClockOffset
        self.showsToolbar = showsToolbar
    }

    private var isRawPhoto: Bool {
        ImportedFileStore.denoisableExtensions.contains(item.extensionLabel)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Group {
                    if let image {
                        Button {
                            openZoomViewer()
                        } label: {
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
                                .frame(maxWidth: .infinity)
                                .overlay(alignment: .bottomTrailing) {
                                    Label("Zoom", systemImage: "magnifyingglass")
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(.black.opacity(0.65), in: Capsule())
                                        .foregroundStyle(.white)
                                        .padding(10)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Zoom photo")
                    } else if isLoading {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 220)
                    } else {
                        ContentUnavailableView("Preview unavailable", systemImage: "photo")
                    }
                }
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                if image != nil {
                    PhotoOverlayControlsBar(
                        showHistogram: $showHistogram,
                        showClipping: $showClipping,
                        showFocusPeaking: $showFocusPeaking,
                        isAnalyzing: isAnalyzing
                    )
                    if showHistogram, let histogram = analysis?.histogram {
                        RGBHistogramView(histogram: histogram)
                    }
                }

                cullingCard
                motorsportCard

                gpsCard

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
                Text("Ratings and tags are stored in PhotoForge on this device; photo files are not changed.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(16)
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsToolbar {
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
                }
            }
        }
        .fullScreenCover(isPresented: $showZoomViewer, onDismiss: {
            zoomImage = nil
            zoomLoadError = nil
        }) {
            if let zoomImage {
                ZoomablePhotoView(
                    image: zoomImage,
                    showHistogram: $showHistogram,
                    showClipping: $showClipping,
                    showFocusPeaking: $showFocusPeaking,
                    initialAnalysis: analysis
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
        .task {
            annotation = PhotoAnnotationStore.annotation(for: item, in: location)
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
        .onChange(of: showHistogram) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showClipping) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showFocusPeaking) { _, _ in ensureAnalysisIfNeeded() }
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
        .onDisappear {
            hasDisappeared = true
            cleanupTemporaryURLIfNeeded()
        }
    }

    private var cullingCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Cull")
                HStack(spacing: 8) {
                    ForEach(1...5, id: \.self) { rating in
                        Button {
                            annotation.rating = annotation.rating == rating ? 0 : rating
                        } label: {
                            Image(systemName: rating <= annotation.rating ? "star.fill" : "star")
                                .foregroundStyle(Theme.accent)
                                .font(.system(size: 22))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button {
                        annotation.rejected.toggle()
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
            .font(.system(size: 13, design: .rounded))
            .textInputAutocapitalization(.words)
            .padding(10)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
    }

    @MainActor
    private func ensureAnalysisIfNeeded() {
        guard showHistogram || showClipping || showFocusPeaking else { return }
        guard analysis == nil, !isAnalyzing, let previewImage = image else { return }
        isAnalyzing = true
        Task {
            let result = await PhotoImageAnalyzer.analyze(previewImage)
            guard !hasDisappeared else { return }
            analysis = result
            isAnalyzing = false
        }
    }

    @MainActor
    private func loadPreview() async {
        isLoading = true
        analysis = nil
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
                (image, metadata, captureDate, exifCoordinate) = try makePreview(url: url)
                updateGPXMatch()
                ensureAnalysisIfNeeded()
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
            (image, metadata, captureDate, exifCoordinate) = try makePreview(url: url)
            updateGPXMatch()
            ensureAnalysisIfNeeded()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func makePreview(url: URL) throws -> (UIImage, [(String, String)], Date?, CLLocationCoordinate2D?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1800
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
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
        return (UIImage(cgImage: thumbnail), rows, captureDate, coordinate)
    }

    private func updateGPXMatch() {
        guard let captureDate else {
            gpxMatch = nil
            return
        }
        gpxMatch = GPXTrackStore.nearestPoint(to: captureDate.addingTimeInterval(gpxClockOffset), in: trackPoints)
        captureCoordinate = exifCoordinate ?? gpxMatch?.point.coordinate
    }

    private static func captureDate(from value: String?, subsecond: String?) -> Date? {
        guard let value else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: value) else { return nil }
        guard let subsecond, let fraction = Double("0.\(subsecond)") else { return date }
        return date.addingTimeInterval(fraction)
    }

    private func saveAnnotation() {
        do {
            var updated = annotation
            updated.captureDetails = metadata.map { "\($0.0) \($0.1)" }.joined(separator: " ")
            try PhotoAnnotationStore.save(updated, for: item, in: location)
            annotation = updated
            saveMessage = "Saved."
            errorText = nil
        } catch {
            errorText = "Could not save photo tags: \(error.localizedDescription)"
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
                    let loadedImage = try await Self.loadZoomImage(from: sourceURL)
                    guard showZoomViewer else { return }
                    zoomImage = loadedImage
                    return
                case .server:
                    guard let temporaryURL,
                          FileManager.default.fileExists(atPath: temporaryURL.path) else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    sourceURL = temporaryURL
                }
                let loadedImage = try await Self.loadZoomImage(from: sourceURL)
                guard showZoomViewer else { return }
                zoomImage = loadedImage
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

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var savedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var savedOffset: CGSize = .zero
    @State private var analysis: PhotoAnalysisResult?
    @State private var isAnalyzing = false

    init(image: UIImage,
         showHistogram: Binding<Bool> = .constant(false),
         showClipping: Binding<Bool> = .constant(false),
         showFocusPeaking: Binding<Bool> = .constant(false),
         initialAnalysis: PhotoAnalysisResult? = nil) {
        self.image = image
        _showHistogram = showHistogram
        _showClipping = showClipping
        _showFocusPeaking = showFocusPeaking
        self.initialAnalysis = initialAnalysis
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
        }
        .statusBarHidden()
        .task { ensureAnalysisIfNeeded() }
        .onChange(of: showHistogram) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showClipping) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showFocusPeaking) { _, _ in ensureAnalysisIfNeeded() }
    }

    @MainActor
    private func ensureAnalysisIfNeeded() {
        guard showHistogram || showClipping || showFocusPeaking else { return }
        guard analysis == nil, !isAnalyzing else { return }
        isAnalyzing = true
        let sourceImage = image
        Task {
            let result = await PhotoImageAnalyzer.analyze(sourceImage)
            analysis = result
            isAnalyzing = false
        }
    }
}
