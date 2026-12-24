import SwiftUI
import UIKit
import MapKit

private enum MotorsportFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case keepers = "Keepers"
    case hideRejected = "Hide Rejects"
    case rejects = "Rejects"
    case unrated = "Unrated"

    var id: String { rawValue }
}

private enum MotorsportColorFilter: Hashable {
    case all
    case unlabelled
    case label(MotorsportColorLabel)
}

private enum MotorsportSettingsDimension: String, CaseIterable, Identifiable {
    case camera
    case lens
    case shutterSpeed
    case aperture
    case focalLength
    case iso

    var id: String { rawValue }

    var title: String {
        switch self {
        case .camera: return "Camera"
        case .lens: return "Lens"
        case .shutterSpeed: return "Shutter"
        case .aperture: return "Aperture"
        case .focalLength: return "Focal Length"
        case .iso: return "ISO"
        }
    }

    func value(for photo: MotorsportPhoto) -> String? {
        switch self {
        case .camera:
            return photo.camera.id == "unknown-camera" ? nil : photo.camera.displayName
        case .lens:
            guard let lens = photo.captureSettings.lens, !lens.isEmpty else { return nil }
            return lens
        case .shutterSpeed:
            guard let seconds = photo.captureSettings.shutterSpeed, seconds > 0 else { return nil }
            return seconds < 1
                ? "1/\(Int((1 / seconds).rounded())) s"
                : "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
        case .aperture:
            guard let aperture = photo.captureSettings.aperture, aperture > 0 else { return nil }
            return "f/\(aperture.formatted(.number.precision(.fractionLength(1))))"
        case .focalLength:
            guard let focalLength = photo.captureSettings.focalLength, focalLength > 0 else { return nil }
            return "\(focalLength.formatted(.number.precision(.fractionLength(0...1)))) mm"
        case .iso:
            guard let iso = photo.captureSettings.iso, iso > 0 else { return nil }
            return "ISO \(iso)"
        }
    }
}

private enum BackupDestinationSlot: String, Identifiable, Equatable {
    case first
    case second

    var id: String { rawValue }

    var title: String {
        self == .first ? "Backup Destination 1" : "Backup Destination 2"
    }
}

private enum MotorsportDeleteConfirmation {
    case event(id: UUID, name: String)
    case session(eventID: UUID, id: UUID, name: String, eventName: String)

    var title: String {
        switch self {
        case .event(_, let name):
            return "Delete \(name)?"
        case .session(_, _, let name, _):
            return "Delete \(name)?"
        }
    }

    var message: String {
        switch self {
        case .event(_, _):
            return "This permanently deletes the event, its sessions and photos, and its GPX/map/clock data from PhotoForge. Copies in external backups are not affected."
        case .session(_, _, _, let eventName):
            return "This permanently deletes the session and its photos from PhotoForge's Motorsport library for \(eventName). Copies in external backups are not affected."
        }
    }
}

struct MotorsportView: View {
    @EnvironmentObject private var library: MotorsportLibrary
    @EnvironmentObject private var denoiseQueue: DenoiseQueue
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    @EnvironmentObject private var navigation: AppNavigationState
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var pairingPrefs = PhotoPairingPreferences.shared
    @State private var showEventEditor = false
    @State private var showEditEventEditor = false
    @State private var showSessionEditor = false
    @State private var showEditSessionEditor = false
    @State private var showAutoGroupSheet = false
    @State private var deleteConfirmation: MotorsportDeleteConfirmation?
    @State private var showImporter = false
    @State private var showCardIngest = false
    @State private var showProfileImporter = false
    @State private var showProfileExporter = false
    @State private var profileExportURL: URL?
    @State private var pendingProfile: MotorsportProfile?
    @State private var showProfileImportConfirmation = false
    @State private var pendingImport: MotorsportImportPlan?
    @State private var showDuplicateImportDialog = false
    @State private var showMetadataEditor = false
    @State private var showRenameSheet = false
    @State private var showComparison = false
    @State private var showTracksideMap = false
    @State private var showBurstAssist = false
    @State private var showClockCalibration = false
    @State private var showSettingsExplorer = false
    @State private var showCarNumberSuggestions = false
    @State private var showEntryList = false
    @State private var showGridCoverage = false
    @State private var showGearStats = false
    @State private var showCleanupSheet = false
    @State private var cubeBatchPhotos: [MotorsportPhoto] = []
    @State private var showCubeBatchSheet = false
    @State private var workflowInputPhotos: [MotorsportPhoto] = []
    @State private var showRunWorkflowSheet = false
    @State private var showWorkflowLibrary = false
    @State private var denoiseQueueMessage: String?
    @State private var previewPhoto: MotorsportPhoto?
    @State private var destinationSlot: BackupDestinationSlot?
    @State private var firstDestination: MotorsportBackupTarget?
    @State private var secondDestination: MotorsportBackupTarget?
    @State private var selectionMode = false
    @State private var selectedPhotoIDs = Set<String>()
    @State private var metadataPhotoIDs = Set<String>()
    @State private var filter: MotorsportFilter = .all
    @State private var ratingFilter: Int?
    @State private var colorFilter = MotorsportColorFilter.all
    @State private var searchText = ""
    @State private var gridMode = true

    private var filteredPhotos: [MotorsportPhoto] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.photos.filter { photo in
            if !query.isEmpty {
                let matchesQuery = photo.url.lastPathComponent.localizedCaseInsensitiveContains(query)
                    || photo.metadata.driver.localizedCaseInsensitiveContains(query)
                    || photo.metadata.carNumber.localizedCaseInsensitiveContains(query)
                    || photo.metadata.carClass.localizedCaseInsensitiveContains(query)
                    || photo.metadata.position.localizedCaseInsensitiveContains(query)
                if !matchesQuery { return false }
            }
            guard ratingFilter == nil || photo.metadata.rating == ratingFilter else { return false }
            switch colorFilter {
            case .all:
                break
            case .unlabelled:
                guard photo.metadata.colorLabel == nil else { return false }
            case .label(let label):
                guard photo.metadata.colorLabel == label else { return false }
            }
            switch filter {
            case .all:
                return true
            case .keepers:
                return !photo.metadata.rejected && photo.metadata.rating >= 3
            case .hideRejected:
                return !photo.metadata.rejected
            case .rejects:
                return photo.metadata.rejected
            case .unrated:
                return photo.metadata.rating == 0 && !photo.metadata.rejected
            }
        }
    }

    private var displayedPhotoGroups: [PairedPhotoGroup<MotorsportPhoto>] {
        RawCompanionPairer.group(
            filteredPhotos,
            enabled: pairingPrefs.groupRawCompanionPairs,
            folderPath: { $0.url.deletingLastPathComponent().path },
            filename: { $0.url.lastPathComponent },
            isDirectory: { _ in false }
        )
    }

    private var sessionCleanupEntries: [CleanupFileEntry] {
        guard let folder = library.sessionFolder else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let rejectedStems: Set<String> = {
            var stems = Set<String>()
            for photo in library.photos where photo.metadata.rejected {
                let key = "\(photo.url.deletingLastPathComponent().path.lowercased())|\(PhotoFileFormat.stem(of: photo.url.lastPathComponent).lowercased())"
                stems.insert(key)
            }
            return stems
        }()
        let rejectedFilenames = Set(library.photos.filter { $0.metadata.rejected }.map { $0.url.lastPathComponent.lowercased() })

        return urls.compactMap { url -> CleanupFileEntry? in
            guard !url.hasDirectoryPath else { return nil }
            let name = url.lastPathComponent
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let pairKey = "\(url.deletingLastPathComponent().path.lowercased())|\(PhotoFileFormat.stem(of: name).lowercased())"
            let isRejected = rejectedFilenames.contains(name.lowercased())
                || (pairingPrefs.groupRawCompanionPairs && rejectedStems.contains(pairKey))
            return CleanupFileEntry(
                url: url,
                folderPath: url.deletingLastPathComponent().path,
                sizeBytes: size,
                isRejected: isRejected
            )
        }
    }

    private var selectedPhotos: [MotorsportPhoto] {
        library.photos.filter { selectedPhotoIDs.contains($0.id) }
    }

    private var keeperRawPhotos: [MotorsportPhoto] {
        library.photos.filter {
            !$0.metadata.rejected
                && $0.metadata.rating >= 4
                && ImportedFileStore.denoisableExtensions.contains($0.url.pathExtension.uppercased())
        }
    }

    private var keeperAllPhotos: [MotorsportPhoto] {
        library.photos.filter {
            !$0.isVideo && !$0.metadata.rejected && $0.metadata.rating >= 4
        }
    }

    private var selectedRawPhotos: [MotorsportPhoto] {
        selectedPhotos.filter {
            ImportedFileStore.denoisableExtensions.contains($0.url.pathExtension.uppercased())
        }
    }

    private var selectedRatingTitle: String {
        guard let ratingFilter else { return "Any Rating" }
        return ratingFilter == 0 ? "Unrated" : "\(ratingFilter) Stars"
    }

    private var selectedColorTitle: String {
        switch colorFilter {
        case .all:
            return "Any Color"
        case .unlabelled:
            return "No Label"
        case .label(let label):
            return label.title
        }
    }

    var body: some View {
        List {
            if let banner = library.bannerText {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(Theme.accent)
                        Text(banner)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(2)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            eventSection
            ingestSection
            profileSection
            cullingSection
            photoSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { AppAppearanceBackground(appearance: .shared) }
        .refreshable {
            guard !library.isImporting && !library.isBackingUp else { return }
            do {
                try library.refreshPhotos()
            } catch {
                library.errorMessage = error.localizedDescription
            }
        }
        .navigationTitle("Motorsport")
        .tint(appearance.accentColor)
        .toolbar {
            AppSettingsToolbar()
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showEventEditor = true
                    } label: {
                        Label("New Race Event", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        showSessionEditor = true
                    } label: {
                        Label("New Session", systemImage: "flag.checkered")
                    }
                    .disabled(library.selectedEvent == nil)
                    Button {
                        showAutoGroupSheet = true
                    } label: {
                        Label("Auto-Group Sessions", systemImage: "sparkles.rectangle.stack")
                    }
                    .disabled(library.selectedEvent == nil)
                    Button {
                        showEntryList = true
                    } label: {
                        Label("Entry List (\(library.currentRoster.count))", systemImage: "list.bullet.rectangle")
                    }
                    .disabled(library.selectedEvent == nil)
                    Button {
                        showGridCoverage = true
                    } label: {
                        Label("Grid Coverage", systemImage: "checklist.checked")
                    }
                    .disabled(library.selectedEvent == nil)
                    Button {
                        showGearStats = true
                    } label: {
                        Label("Gear Usage Stats", systemImage: "chart.bar.xaxis")
                    }
                    .disabled(library.events.isEmpty)
                    Divider()
                    Button {
                        showSettingsExplorer = true
                    } label: {
                        Label("Camera Settings Explorer", systemImage: "camera.metering.center.weighted")
                    }
                    .disabled(library.photos.isEmpty)
                    Button {
                        showCarNumberSuggestions = true
                    } label: {
                        Label("Suggest Car Numbers", systemImage: "text.viewfinder")
                    }
                    .disabled(selectedPhotos.isEmpty)
                    Button {
                        queueForDenoise(keeperRawPhotos, label: "4★+ keeper")
                    } label: {
                        Label("Denoise Keepers (4★+ RAWs)", systemImage: "wand.and.stars")
                    }
                    .disabled(keeperRawPhotos.isEmpty)
                    Button {
                        cubeBatchPhotos = keeperAllPhotos
                        showCubeBatchSheet = true
                    } label: {
                        Label("Process Keepers (4★+) with .cube…", systemImage: "camera.filters")
                    }
                    .disabled(keeperAllPhotos.isEmpty)
                    if FeatureFlags.shared.workflowsEnabled {
                        Button {
                            workflowInputPhotos = keeperAllPhotos
                            showRunWorkflowSheet = true
                        } label: {
                            Label("Run Workflow on Keepers (4★+)…", systemImage: "flowchart")
                        }
                        .disabled(keeperAllPhotos.isEmpty)
                        Button {
                            showWorkflowLibrary = true
                        } label: {
                            Label("Manage Workflows…", systemImage: "slider.horizontal.3")
                        }
                    }
                    Divider()
                    Button {
                        let eventName = library.selectedEvent?.name ?? "No Event"
                        let sessionName = library.selectedSession?.name ?? "No Session"
                        let coverage = library.entryCoverage(allSessionsInEvent: true)
                        let summary = "Event: \(eventName) · Session: \(sessionName) · \(library.photos.count) photos · Coverage: \(coverage.coveredCount)/\(coverage.activeEntries.count) covered, \(coverage.needsKeeperCount) need keeper, \(coverage.missingCount) missing."
                        OpenClawManager.shared.presentChat(
                            prompt: "Review my current Motorsport session (\(eventName) / \(sessionName)), highlight missing or weak car coverage, and suggest next culling steps.",
                            context: OpenClawContextDraft(
                                title: "\(eventName) · \(sessionName)",
                                summary: summary,
                                page: "Motorsport",
                                detail: [
                                    "event": eventName,
                                    "session": sessionName,
                                    "photoCount": "\(library.photos.count)",
                                    "covered": "\(coverage.coveredCount)",
                                    "needsKeeper": "\(coverage.needsKeeperCount)",
                                    "missing": "\(coverage.missingCount)"
                                ]
                            )
                        )
                    } label: {
                        Label("Ask OpenClaw About Session", systemImage: "sparkles")
                    }
                    Divider()
                    Toggle(isOn: $pairingPrefs.groupRawCompanionPairs) {
                        Label("Group RAW + JPEG/HEIF", systemImage: "square.stack")
                    }
                    Button {
                        showCleanupSheet = true
                    } label: {
                        Label("Clean Up Session…", systemImage: "sparkles")
                    }
                    .disabled(library.selectedSession == nil || library.photos.isEmpty)
                    Button {
                        selectionMode.toggle()
                        if !selectionMode { selectedPhotoIDs.removeAll() }
                    } label: {
                        Label(selectionMode ? "Done Selecting" : "Select Photos",
                              systemImage: "checkmark.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(library.isBackingUp || library.isImporting || pendingImport != nil)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode && !selectedPhotoIDs.isEmpty {
                selectionBar
            }
        }
        .sheet(isPresented: $showEventEditor) {
            MotorsportEventEditor { name, track, startDate, endDate, latitude, longitude, timeZoneIdentifier in
                do {
                    try library.addEvent(name: name,
                                         track: track,
                                         startDate: startDate,
                                         endDate: endDate,
                                         latitude: latitude,
                                         longitude: longitude,
                                         timeZoneIdentifier: timeZoneIdentifier)
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showEditEventEditor) {
            if let event = library.selectedEvent {
                MotorsportEventEditor(event: event) { name, track, startDate, endDate, latitude, longitude, timeZoneIdentifier in
                    do {
                        try library.updateEvent(id: event.id,
                                                name: name,
                                                track: track,
                                                startDate: startDate,
                                                endDate: endDate,
                                                latitude: latitude,
                                                longitude: longitude,
                                                timeZoneIdentifier: timeZoneIdentifier)
                    } catch {
                        library.errorMessage = error.localizedDescription
                    }
                }
            }
        }
        .sheet(isPresented: $showAutoGroupSheet) {
            MotorsportAutoGroupSheet()
        }
        .sheet(isPresented: $showSessionEditor) {
            MotorsportSessionEditor(defaultDate: library.selectedEvent?.date ?? Date()) { name, scheduledStart, scheduledEnd in
                do {
                    try library.addSession(name: name,
                                           scheduledStart: scheduledStart,
                                           scheduledEnd: scheduledEnd)
                    selectedPhotoIDs.removeAll()
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showEditSessionEditor) {
            if let session = library.selectedSession {
                MotorsportSessionEditor(session: session,
                                        defaultDate: library.selectedEvent?.date ?? Date()) { name, scheduledStart, scheduledEnd in
                    do {
                        try library.updateSession(id: session.id,
                                                  name: name,
                                                  scheduledStart: scheduledStart,
                                                  scheduledEnd: scheduledEnd)
                    } catch {
                        library.errorMessage = error.localizedDescription
                    }
                }
            }
        }
        .sheet(item: $destinationSlot) { slot in
            let current = destination(for: slot)
            DestinationPicker(initial: current?.location ?? .local,
                              initialPath: current?.path ?? "/",
                              isMove: false,
                              title: slot.title) { location, path in
                let target = MotorsportBackupTarget(location: location, path: path)
                if slot == .first {
                    firstDestination = target
                } else {
                    secondDestination = target
                }
            }
        }
        .sheet(isPresented: $showMetadataEditor) {
            let firstMetadata = library.photos.first { metadataPhotoIDs.contains($0.id) }?.metadata ?? MotorsportPhotoMetadata()
            MotorsportMetadataEditor(initial: firstMetadata,
                                     title: metadataPhotoIDs.count == 1 ? "Photo Tags" : "Tag Selected Photos") { metadata in
                do {
                    try library.applyTags(metadata,
                                          to: metadataPhotoIDs,
                                          preservingEmptyFields: metadataPhotoIDs.count > 1)
                    selectedPhotoIDs.removeAll()
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showRenameSheet, onDismiss: {
            selectedPhotoIDs.removeAll()
        }) {
            MotorsportRenameSheet(photoIDs: selectedPhotoIDs)
        }
        .sheet(isPresented: $showComparison) {
            MotorsportComparisonView(photos: selectedPhotos)
        }
        .sheet(isPresented: $showTracksideMap) {
            MotorsportTracksideMapView(photoIDs: selectedPhotoIDs)
        }
        .sheet(isPresented: $showBurstAssist) {
            MotorsportBurstAssistView(photos: library.photos.map {
                MotorsportBurstInput(id: $0.id,
                                     url: $0.url,
                                     captureDate: $0.correctedCaptureDate)
            })
        }
        .sheet(isPresented: $showClockCalibration) {
            MotorsportClockCalibrationView(photos: library.photos,
                                           storedOffsets: library.cameraClockOffsets)
        }
        .sheet(isPresented: $showSettingsExplorer) {
            MotorsportSettingsExplorerView(photos: library.photos)
        }
        .sheet(isPresented: $showCarNumberSuggestions) {
            MotorsportCarNumberSuggestionsView(photos: selectedPhotos)
        }
        .sheet(isPresented: $showEntryList) {
            MotorsportEntryListView()
        }
        .sheet(isPresented: $showGridCoverage) {
            MotorsportGridCoverageSheet { carNumber in
                searchText = carNumber
                filter = .all
            }
        }
        .sheet(isPresented: $showGearStats) {
            MotorsportGearStatsSheet()
        }
        .sheet(isPresented: $showCleanupSheet) {
            PhotoCleanupSheet(title: "Session Cleanup", entries: sessionCleanupEntries) { plan in
                let deleted = try library.deletePhotos(at: plan.candidates.map(\.url))
                selectedPhotoIDs.removeAll()
                return "Removed \(deleted) file\(deleted == 1 ? "" : "s") (\(plan.totalBytes.byteString))."
            }
        }
        .sheet(isPresented: $showCubeBatchSheet) {
            let poolItems = library.photos.map {
                RemoteItem(
                    name: $0.url.lastPathComponent,
                    path: $0.url.path,
                    isDirectory: false,
                    size: 0,
                    modified: $0.captureDate
                )
            }
            let batchItems = cubeBatchPhotos.map {
                CubeBatchSourceItem(motorsportPhoto: $0, poolItems: poolItems)
            }
            NavigationStack {
                BatchCubeProcessorSheet(initialItems: batchItems) {
                    try? library.refreshPhotos()
                }
            }
        }
        .sheet(isPresented: $showRunWorkflowSheet) {
            RunWorkflowSheet(
                title: "Motorsport Session",
                inputURLs: workflowInputPhotos.map(\.url),
                eventID: library.selectedEventID,
                sessionID: library.selectedSessionID
            )
        }
        .sheet(isPresented: $showWorkflowLibrary) {
            NavigationStack {
                WorkflowLibraryView()
            }
        }
        .sheet(item: $previewPhoto, onDismiss: refreshPhotosAfterReview) { photo in
            if photo.isVideo {
                NavigationStack {
                    VideoReviewView(
                        item: RemoteItem(
                            name: photo.url.lastPathComponent,
                            path: photo.url.path,
                            isDirectory: false,
                            size: 0,
                            modified: photo.captureDate
                        ),
                        location: .local,
                        motorsportEventID: library.selectedEventID,
                        motorsportSessionID: library.selectedSessionID,
                        onAnnotationSaved: refreshPhotosAfterReview
                    )
                }
                .presentationDetents([.large])
            } else {
                MotorsportSinglePhotoView(photoIDs: library.photos.filter { !$0.isVideo }.map(\.id),
                                           initialPhotoID: photo.id,
                                           eventID: library.selectedEventID)
                    .presentationDetents([.large])
            }
        }
        .confirmationDialog("Possible duplicate photos",
                            isPresented: $showDuplicateImportDialog,
                            titleVisibility: .visible) {
            Button("Import Duplicates Anyway") {
                finishImport(includingDuplicates: true)
            }
            Button("Skip Duplicates") {
                finishImport(includingDuplicates: false)
            }
            Button("Cancel", role: .cancel) {
                discardPendingImport()
            }
        } message: {
            Text(pendingImport?.duplicateSummary ?? "")
        }
        .onChange(of: showDuplicateImportDialog) { _, isPresented in
            if !isPresented { discardPendingImport() }
        }
        .alert("Motorsport", isPresented: Binding(get: { library.errorMessage != nil },
                                                  set: { if !$0 { library.errorMessage = nil } })) {
            Button("OK", role: .cancel) { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
        .alert("Denoise Queue", isPresented: Binding(get: { denoiseQueueMessage != nil },
                                                     set: { if !$0 { denoiseQueueMessage = nil } })) {
            Button("OK", role: .cancel) { denoiseQueueMessage = nil }
        } message: {
            Text(denoiseQueueMessage ?? "")
        }
        .confirmationDialog(deleteConfirmation?.title ?? "Delete Motorsport item?",
                            isPresented: Binding(get: { deleteConfirmation != nil },
                                                 set: { if !$0 { deleteConfirmation = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                performConfirmedDelete()
            }
            Button("Cancel", role: .cancel) {
                deleteConfirmation = nil
            }
        } message: {
            Text(deleteConfirmation?.message ?? "")
        }
    }

    private func refreshPhotosAfterReview() {
        do {
            try library.refreshPhotos()
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    private func finishImport(includingDuplicates: Bool) {
        guard let plan = pendingImport else { return }
        pendingImport = nil
        Task {
            defer { cleanupPickedFileCopies(plan.pickedFileCopies) }
            do {
                try await library.importFiles(plan, includingDuplicates: includingDuplicates)
            } catch {
                library.errorMessage = error.localizedDescription
            }
        }
    }

    private func exportMotorsportProfile() {
        do {
            profileExportURL = try library.makeProfileExportFile()
            showProfileExporter = true
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    private func finishProfileExport() {
        showProfileExporter = false
        guard let profileExportURL else { return }
        self.profileExportURL = nil
        do {
            try FileManager.default.removeItem(at: profileExportURL)
        } catch {
            library.errorMessage = "The profile was exported, but its temporary file could not be removed: \(error.localizedDescription)"
        }
    }

    private func importMotorsportProfile() {
        guard let profile = pendingProfile else { return }
        pendingProfile = nil
        do {
            let summary = try library.importProfile(profile)
            library.statusMessage = summary.message
            library.errorMessage = nil
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    private func discardPendingImport() {
        guard let plan = pendingImport else { return }
        pendingImport = nil
        cleanupPickedFileCopies(plan.pickedFileCopies)
    }

    private func cleanupPickedFileCopies(_ urls: [URL]) {
        let tempRoot = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let inboxRoot = ImportedFileStore.inbox.standardizedFileURL.path
        var failures: [String] = []
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            let standardized = url.standardizedFileURL.path
            guard standardized.hasPrefix(tempRoot) || standardized.hasPrefix(inboxRoot) else {
                continue
            }
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        guard !failures.isEmpty else { return }
        let previousError = library.errorMessage.map { "\($0)\n" } ?? ""
        library.errorMessage = "\(previousError)Could not remove temporary picker copies:\n\(failures.prefix(5).joined(separator: "\n"))"
    }

    private func eventSelectionButton(_ event: MotorsportEvent) -> some View {
        Button {
            library.selectEvent(event.id)
            selectedPhotoIDs.removeAll()
        } label: {
            if event.id == library.selectedEventID {
                Label(event.name, systemImage: "checkmark")
            } else {
                Text(event.name)
            }
        }
    }

    private func performConfirmedDelete() {
        guard let deleteConfirmation else { return }
        self.deleteConfirmation = nil
        selectedPhotoIDs.removeAll()
        do {
            switch deleteConfirmation {
            case .event(let id, _):
                try library.deleteEvent(id: id)
            case .session(let eventID, let id, _, _):
                try library.deleteSession(id: id, from: eventID)
            }
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    private var eventSection: some View {
        Section {
            if library.events.isEmpty {
                ContentUnavailableView("No race events yet",
                                       systemImage: "flag.checkered",
                                       description: Text("Create an event weekend, then add sessions such as Practice, Qualifying, or Race."))
                    .listRowBackground(Theme.surface)
            } else {
                HStack(spacing: 12) {
                    Menu {
                        let activeEvents = library.events.filter { !$0.isArchived }
                        if !activeEvents.isEmpty {
                            Section("Current & upcoming") {
                                ForEach(activeEvents) { event in
                                    eventSelectionButton(event)
                                }
                            }
                        }
                        let archivedEvents = library.events.filter(\.isArchived)
                        if !archivedEvents.isEmpty {
                            Menu {
                                ForEach(archivedEvents) { event in
                                    eventSelectionButton(event)
                                }
                            } label: {
                                Label("Archive (\(archivedEvents.count))", systemImage: "archivebox")
                            }
                        }
                        if let event = library.selectedEvent {
                            Divider()
                            Button {
                                showEditEventEditor = true
                            } label: {
                                Label("Edit Event", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deleteConfirmation = .event(id: event.id, name: event.name)
                            } label: {
                                Label("Delete Event", systemImage: "trash")
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("EVENT")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Text(library.selectedEvent.map {
                                $0.isArchived ? "\($0.name) · Archived" : $0.name
                            } ?? "Choose event")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Menu {
                        if let sessions = library.selectedEvent?.sessions {
                            ForEach(sessions) { session in
                                Button {
                                    library.selectSession(session.id)
                                    selectedPhotoIDs.removeAll()
                                } label: {
                                    if session.id == library.selectedSessionID {
                                        Label(session.name, systemImage: "checkmark")
                                    } else {
                                        Text(session.name)
                                    }
                                }
                            }
                        }
                        Button {
                            showSessionEditor = true
                        } label: {
                            Label("Add Session", systemImage: "plus")
                        }
                        if let session = library.selectedSession,
                           let event = library.selectedEvent {
                            Divider()
                            Button {
                                showEditSessionEditor = true
                            } label: {
                                Label("Edit Session", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deleteConfirmation = .session(eventID: event.id,
                                                              id: session.id,
                                                              name: session.name,
                                                              eventName: event.name)
                            } label: {
                                Label("Delete Session", systemImage: "trash")
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("SESSION")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Text(library.selectedSession?.name ?? "Choose session")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            if let session = library.selectedSession,
                               let scheduleText = session.scheduleSummary(in: library.selectedEvent?.resolvedTimeZone ?? .current) {
                                Text(scheduleText)
                                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(library.selectedEvent == nil)
                }
                if let event = library.selectedEvent {
                    HStack {
                        Label("\(event.track.isEmpty ? "Track not set" : event.track) · \(event.dateSummary)",
                              systemImage: "location")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button {
                            showTracksideMap = true
                        } label: {
                            Label("Trackside Map", systemImage: "map")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        Button {
                            showClockCalibration = true
                        } label: {
                            Label("Clock", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .disabled(library.selectedEvent == nil)
                    }
                    Button {
                        showEntryList = true
                    } label: {
                        HStack {
                            Label("Entry List", systemImage: "list.bullet.rectangle")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Pill(
                                text: event.roster.isEmpty
                                    ? "Import CSV / JSON"
                                    : "\(event.roster.count) car\(event.roster.count == 1 ? "" : "s")",
                                tone: event.roster.isEmpty ? Theme.textSecondary : Theme.accent
                            )
                        }
                    }
                    .buttonStyle(.plain)

                    let linkedChecklist = gearPlanner.list(linkedToMotorsportEventID: event.id)
                    Button {
                        let targetList: GearPackingList
                        if let existing = linkedChecklist {
                            targetList = existing
                        } else {
                            let tracksideTemplate = gearPlanner.allTemplates.first {
                                $0.id == GearKitTemplate.motorsportTracksideID
                            } ?? gearPlanner.allTemplates.first
                            let matchedCircuit = RaceCircuitDatabase.match(trackName: event.track)
                            targetList = gearPlanner.createList(
                                title: event.name,
                                shootDate: event.date,
                                location: event.track,
                                linkedMotorsportEventID: event.id,
                                fromTemplate: tracksideTemplate,
                                locationLatitude: event.latitude ?? matchedCircuit?.latitude,
                                locationLongitude: event.longitude ?? matchedCircuit?.longitude,
                                timeZoneIdentifier: event.timeZoneIdentifier ?? matchedCircuit?.timeZoneIdentifier
                            )
                        }
                        navigation.selectedGearListID = targetList.id
                        navigation.selectedTab = .gear
                    } label: {
                        HStack {
                            Label("Gear Checklist", systemImage: "checklist")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if let linkedChecklist {
                                Pill(
                                    text: "\(linkedChecklist.packedCount)/\(linkedChecklist.totalCount) packed",
                                    tone: linkedChecklist.packedCount == linkedChecklist.totalCount && linkedChecklist.totalCount > 0
                                        ? Theme.success
                                        : Theme.accent
                                )
                            } else {
                                Pill(text: "Plan Gear", tone: Theme.textSecondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            SectionLabel(text: "Race weekend")
        } footer: {
            Text("Organize by event and session, then tag images with driver, car number, class, and trackside position.")
        }
        .disabled(library.isBackingUp || library.isImporting || pendingImport != nil)
    }

    private var ingestSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                Label("Import Photos from Files or Card", systemImage: "square.and.arrow.down")
                    .foregroundStyle(Theme.accent)
            }
            .disabled(library.selectedSession == nil || library.isBackingUp || library.isImporting)
            .sheet(isPresented: $showImporter) {
                DocumentPicker(multiple: true, onPick: { urls in
                    showImporter = false
                    Task {
                        do {
                            let plan = try await library.prepareImport(urls)
                            if plan.duplicateCandidates.isEmpty {
                                defer { cleanupPickedFileCopies(plan.pickedFileCopies) }
                                try await library.importFiles(plan, includingDuplicates: false)
                            } else {
                                pendingImport = plan
                                showDuplicateImportDialog = true
                            }
                        } catch {
                            library.errorMessage = error.localizedDescription
                            cleanupPickedFileCopies(urls)
                        }
                    }
                }, onCancel: { showImporter = false })
            }
            Button {
                showCardIngest = true
            } label: {
                Label("Ingest from Mounted Drive / Card", systemImage: "sdcard")
                    .foregroundStyle(Theme.accent)
            }
            .disabled(library.selectedSession == nil || library.isBackingUp || library.isImporting)
            .sheet(isPresented: $showCardIngest) {
                MotorsportCardIngestView()
            }
            if FeatureFlags.shared.ftpLiveIngestEnabled {
                NavigationLink {
                    FTPLiveIngestView()
                } label: {
                    Label("Camera FTP Live Ingest", systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(Theme.accent)
                }
            }
            if library.selectedSession == nil {
                Text("Select or create an event session before importing photos.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }

            HStack(spacing: 10) {
                destinationButton(.first, target: firstDestination)
                destinationButton(.second, target: secondDestination)
            }
            .disabled(library.isBackingUp || library.isImporting)

            Button {
                guard let firstDestination, let secondDestination else { return }
                Task {
                    do {
                        let summary = try await library.backupSession(to: [firstDestination, secondDestination])
                        if !summary.failures.isEmpty {
                            library.errorMessage = summary.failures.prefix(5).joined(separator: "\n")
                        }
                    } catch {
                        library.errorMessage = error.localizedDescription
                    }
                }
            } label: {
                if library.isBackingUp {
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.accent)
                        Text(library.backupStatus.isEmpty ? "Verifying copies…" : library.backupStatus)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                } else {
                    Label("Verify & Back Up Session", systemImage: "checkmark.icloud")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(library.selectedSession == nil || library.photos.isEmpty
                      || firstDestination == nil || secondDestination == nil
                      || library.isBackingUp || library.isImporting)

            if !library.photos.isEmpty {
                Text("\(library.photos.count) photos · copies are SHA-256 verified; identical existing files are skipped.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            if let status = library.statusMessage {
                Text(status)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.success)
            }
        } header: {
            SectionLabel(text: "Ingest & verified backup")
        } footer: {
            Text("Imports are copy-only, checked for duplicates across the Motorsport library, and SHA-256 verified. Backups preserve originals and are written under Motorsport / Event / Session on both selected destinations.")
        }
    }

    private var profileSection: some View {
        Section {
            Button {
                exportMotorsportProfile()
            } label: {
                Label("Export Motorsport Profile", systemImage: "square.and.arrow.up")
            }
            .disabled(library.events.isEmpty || library.isBackingUp || library.isImporting)
            .sheet(isPresented: $showProfileExporter) {
                if let profileExportURL {
                    DocumentExporter(documentURL: profileExportURL, onFinish: finishProfileExport)
                }
            }

            Button {
                showProfileImporter = true
            } label: {
                Label("Import Motorsport Profile", systemImage: "square.and.arrow.down")
            }
            .disabled(library.isBackingUp || library.isImporting || pendingProfile != nil)
            .sheet(isPresented: $showProfileImporter) {
                DocumentPicker(multiple: false, onPick: { urls in
                    showProfileImporter = false
                    Task {
                        defer { cleanupPickedFileCopies(urls) }
                        guard let url = urls.first else { return }
                        do {
                            pendingProfile = try library.loadProfile(from: url)
                            showProfileImportConfirmation = true
                        } catch {
                            library.errorMessage = error.localizedDescription
                        }
                    }
                }, onCancel: { showProfileImporter = false })
            }
            .confirmationDialog("Import Motorsport profile?",
                                isPresented: $showProfileImportConfirmation,
                                titleVisibility: .visible) {
                Button("Import & Merge") { importMotorsportProfile() }
                Button("Cancel", role: .cancel) { pendingProfile = nil }
            } message: {
                Text("Imports \(pendingProfile?.events.count ?? 0) events, sessions, annotations, trackside pins, GPX routes, and camera clock offsets. Matching IDs are merged; local-only events and data are kept. Photo files are not included.")
            }

            Text("Transfer all event and map setup to another device with a profile file. Photos aren't included.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        } header: {
            SectionLabel(text: "Motorsport profile")
        }
    }

    private var cullingSection: some View {
        Section {
            TextField("Search driver, car number, class, position", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Picker("Show", selection: $filter) {
                ForEach(MotorsportFilter.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 10) {
                Menu {
                    Picker("Rating", selection: $ratingFilter) {
                        Text("Any Rating").tag(nil as Int?)
                        ForEach(0...5, id: \.self) { rating in
                            Text(rating == 0 ? "Unrated" : "\(rating) Stars").tag(Optional(rating))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    cullingFilterLabel(title: "Rating", value: selectedRatingTitle)
                }
                .frame(maxWidth: .infinity)

                Menu {
                    Picker("Color", selection: $colorFilter) {
                        Text("Any Color").tag(MotorsportColorFilter.all)
                        Text("No Label").tag(MotorsportColorFilter.unlabelled)
                        ForEach(MotorsportColorLabel.allCases) { label in
                            Text(label.title).tag(MotorsportColorFilter.label(label))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    cullingFilterLabel(title: "Color", value: selectedColorTitle)
                }
                .frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                Button {
                    gridMode.toggle()
                } label: {
                    Label {
                        Text(gridMode ? "List View" : "Contact Sheet")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } icon: {
                        Image(systemName: gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)

                Button {
                    showBurstAssist = true
                } label: {
                    Label {
                        Text("Burst Assist")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } icon: {
                        Image(systemName: "square.stack.3d.up")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .disabled(library.photos.count < 2)
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .tint(Theme.accent)
            HStack(spacing: 8) {
                Pill(text: "\(displayedPhotoGroups.count) shown")
                if selectionMode {
                    Pill(text: "\(selectedPhotoIDs.count) selected", tone: Theme.accent)
                }
                Spacer()
                if selectionMode {
                    Button("Select Visible") {
                        selectedPhotoIDs.formUnion(displayedPhotoGroups.map(\.primary.id))
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                }
            }
        } header: {
            SectionLabel(text: "Cull & review")
        } footer: {
            Text("Burst Assist weighs preview sharpness, clipping, and a center-versus-edge motion cue. This is only a suggestion; it never changes ratings or rejects.")
        }
        .disabled(library.isBackingUp || library.isImporting)
    }

    private func cullingFilterLabel(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 6) {
                Text(value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.divider.opacity(0.7), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var photoSection: some View {
        if library.selectedSession != nil {
            Section {
                if displayedPhotoGroups.isEmpty {
                    ContentUnavailableView("No photos in this session",
                                           systemImage: "camera",
                                           description: Text("Import RAW or JPEG/HEIF files to start reviewing."))
                        .listRowBackground(Theme.surface)
                } else if gridMode {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                        ForEach(displayedPhotoGroups) { group in
                            let photo = group.primary
                            MotorsportGridTile(photo: photo,
                                               pairBadge: group.badgeText,
                                               selectionMode: selectionMode,
                                               selected: selectedPhotoIDs.contains(photo.id),
                                               onSelect: {
                                                   if selectionMode {
                                                       toggleSelection(photo.id)
                                                   } else {
                                                       previewPhoto = photo
                                                   }
                                               },
                                               onRate: { rating in perform { try library.setRating(rating, for: photo.id) } },
                                               onColor: { label in perform { try library.setColorLabel(label, for: photo.id) } },
                                               onReject: { perform { try library.toggleRejected(for: photo.id) } })
                        }
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(Theme.background)
                    .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                } else {
                    ForEach(displayedPhotoGroups) { group in
                        let photo = group.primary
                        MotorsportPhotoRow(photo: photo,
                                           pairBadge: group.badgeText,
                                           selectionMode: selectionMode,
                                           selected: selectedPhotoIDs.contains(photo.id),
                                           onSelect: {
                                               if selectionMode {
                                                   toggleSelection(photo.id)
                                               } else {
                                                   previewPhoto = photo
                                               }
                                           },
                                           onRate: { rating in perform { try library.setRating(rating, for: photo.id) } },
                                           onColor: { label in perform { try library.setColorLabel(label, for: photo.id) } },
                                           onReject: { perform { try library.toggleRejected(for: photo.id) } },
                                           onTag: {
                                               metadataPhotoIDs = [photo.id]
                                               showMetadataEditor = true
                                           })
                    }
                }
            } header: {
                SectionLabel(text: library.selectedSession?.name ?? "Photos")
            }
            .disabled(library.isBackingUp || library.isImporting)
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 8) {
            Button {
                metadataPhotoIDs = selectedPhotoIDs
                showMetadataEditor = true
            } label: {
                Label("Tag", systemImage: "tag")
            }
            .buttonStyle(SecondaryButtonStyle())

            Button {
                showRenameSheet = true
            } label: {
                Label("Rename", systemImage: "textformat")
            }
            .buttonStyle(SecondaryButtonStyle())

            Menu {
                let selectedStills = selectedPhotos.filter { !$0.isVideo }
                Button {
                    cubeBatchPhotos = selectedStills
                    showCubeBatchSheet = true
                } label: {
                    Label("Apply .cube Preset…", systemImage: "camera.filters")
                }
                .disabled(selectedStills.isEmpty)
                if FeatureFlags.shared.workflowsEnabled {
                    Button {
                        workflowInputPhotos = selectedPhotos
                        showRunWorkflowSheet = true
                    } label: {
                        Label("Run Workflow…", systemImage: "flowchart")
                    }
                    .disabled(selectedPhotos.isEmpty)
                }
                Button {
                    queueForDenoise(selectedPhotos, label: "selected")
                } label: {
                    Label("Denoise Selected RAWs", systemImage: "wand.and.stars")
                }
                .disabled(selectedRawPhotos.isEmpty)
                Button {
                    perform {
                        try library.writeXMP(photoIDs: selectedPhotoIDs)
                    }
                } label: {
                    Label("Write XMP Sidecars", systemImage: "doc.badge.gearshape")
                }
                Button {
                    showTracksideMap = true
                } label: {
                    Label("Trackside Position Map", systemImage: "map")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.vertical, 11)
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceRaised))
            }

            if selectedPhotoIDs.count >= 2 {
                Button {
                    showComparison = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: selectedPhotoIDs.count >= 4 ? "square.grid.2x2" : "rectangle.split.2x1")
                        Text("\(selectedPhotoIDs.count)")
                            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    .foregroundStyle(Color.black.opacity(0.86))
                    .padding(.vertical, 11)
                    .padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial)
        .disabled(library.isBackingUp || library.isImporting)
    }

    private func destinationButton(_ slot: BackupDestinationSlot, target: MotorsportBackupTarget?) -> some View {
        Button {
            destinationSlot = slot
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(slot == .first ? "COPY 1" : "COPY 2")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Label(target?.location.title ?? "Choose destination",
                      systemImage: target?.location.symbol ?? "externaldrive.badge.plus")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(target == nil ? Theme.accent : Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let target {
                    Text(target.path == "/" ? "Top level" : target.path)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceRaised))
        }
        .buttonStyle(.plain)
    }

    private func destination(for slot: BackupDestinationSlot) -> MotorsportBackupTarget? {
        slot == .first ? firstDestination : secondDestination
    }

    private func queueForDenoise(_ photos: [MotorsportPhoto], label: String) {
        let rawPhotos = photos.filter {
            ImportedFileStore.denoisableExtensions.contains($0.url.pathExtension.uppercased())
        }
        guard !rawPhotos.isEmpty else {
            denoiseQueueMessage = "No supported RAW files found in the \(label) photos."
            return
        }

        let beforeCount = denoiseQueue.jobs.count
        var xmpByURL: [URL: Data] = [:]
        for photo in rawPhotos {
            if let data = library.xmpData(for: photo) {
                xmpByURL[photo.url] = data
            }
        }
        denoiseQueue.add(urls: rawPhotos.map(\.url), xmpByURL: xmpByURL)
        let addedCount = denoiseQueue.jobs.count - beforeCount
        let skippedNonRaw = photos.count - rawPhotos.count

        var parts: [String] = []
        if addedCount > 0 {
            parts.append("Queued \(addedCount) RAW photo\(addedCount == 1 ? "" : "s") with Motorsport XMP metadata.")
        } else {
            parts.append("All \(rawPhotos.count) matching RAW photo\(rawPhotos.count == 1 ? "" : "s") are already in the Denoise queue.")
        }
        if skippedNonRaw > 0 {
            parts.append("Skipped \(skippedNonRaw) non-RAW file\(skippedNonRaw == 1 ? "" : "s").")
        }
        parts.append("Open the Denoise tab to start the batch.")
        denoiseQueueMessage = parts.joined(separator: " ")
    }

    private func toggleSelection(_ id: String) {
        if selectedPhotoIDs.contains(id) {
            selectedPhotoIDs.remove(id)
        } else {
            selectedPhotoIDs.insert(id)
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }
}

private struct MotorsportGridTile: View {
    let photo: MotorsportPhoto
    var pairBadge: String? = nil
    let selectionMode: Bool
    let selected: Bool
    let onSelect: () -> Void
    let onRate: (Int) -> Void
    let onColor: (MotorsportColorLabel?) -> Void
    let onReject: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: onSelect) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "camera.aperture")
                                .font(.system(size: 26))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .frame(height: 100)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    if photo.isVideo {
                        Label("VIDEO", systemImage: "video.fill")
                            .font(.system(size: 8, weight: .bold, design: .rounded))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.72), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    if let pairBadge {
                        Text(pairBadge)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.68), in: Capsule())
                            .foregroundStyle(Theme.accent)
                            .padding(5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }
                    if selectionMode {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 21))
                            .foregroundStyle(selected ? Theme.accent : .white)
                            .padding(6)
                    }
                }
                .background(Theme.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)

            Text(photo.url.lastPathComponent)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(photo.metadata.rejected ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1)
            HStack(spacing: 7) {
                Menu {
                    ForEach(0...5, id: \.self) { rating in
                        Button {
                            onRate(rating)
                        } label: {
                            Label(rating == 0 ? "Unrated" : "\(rating) Stars",
                                  systemImage: rating == 0 ? "star" : "star.fill")
                        }
                    }
                } label: {
                    Label("\(photo.metadata.rating)", systemImage: photo.metadata.rating == 0 ? "star" : "star.fill")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(photo.metadata.rating == 0 ? Theme.textSecondary : Theme.accent)
                }
                Menu {
                    Button("No Color Label") { onColor(nil) }
                    ForEach(MotorsportColorLabel.allCases) { label in
                        Button(label.title) { onColor(label) }
                    }
                } label: {
                    Circle()
                        .fill(photo.metadata.colorLabel?.color ?? Theme.divider)
                        .frame(width: 10, height: 10)
                }
                Button(action: onReject) {
                    Image(systemName: photo.metadata.rejected ? "xmark.circle.fill" : "checkmark.circle")
                        .foregroundStyle(photo.metadata.rejected ? Theme.danger : Theme.success)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(selected ? Theme.accentSoft : Theme.surface))
        .task(id: photo.id) {
            let loaded = await ThumbnailDiskCache.shared.loadAsync(url: photo.url, maxPixel: 240)
            guard !Task.isCancelled else { return }
            thumbnail = loaded
        }
    }
}

private struct MotorsportPhotoRow: View {
    let photo: MotorsportPhoto
    var pairBadge: String? = nil
    let selectionMode: Bool
    let selected: Bool
    let onSelect: () -> Void
    let onRate: (Int) -> Void
    let onColor: (MotorsportColorLabel?) -> Void
    let onReject: () -> Void
    let onTag: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 10) {
            if selectionMode {
                Button(action: onSelect) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21))
                        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            Button(action: onSelect) {
                Group {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: photo.isVideo ? "video.fill" : "camera.aperture")
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .frame(width: 72, height: 64)
                .background(Theme.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if photo.isVideo {
                        Image(systemName: "video.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.72), in: Capsule())
                            .padding(4)
                    }
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(photo.url.lastPathComponent)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(photo.metadata.rejected ? Theme.textSecondary : Theme.textPrimary)
                        .lineLimit(1)
                    if photo.isVideo {
                        Pill(text: "VIDEO", tone: Theme.accent)
                    } else if let pairBadge {
                        Pill(text: pairBadge, tone: Theme.accent)
                    }
                }
                HStack(spacing: 5) {
                    Text(photo.url.pathExtension.uppercased())
                    Text("·")
                    Text(photo.captureDate, style: .time)
                    if !photo.metadata.carNumber.isEmpty {
                        Text("· #\(photo.metadata.carNumber)")
                    }
                }
                .font(.system(size: 10, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                if !photo.metadata.driver.isEmpty || !photo.metadata.position.isEmpty {
                    Text([photo.metadata.driver, photo.metadata.position].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                HStack(spacing: 7) {
                    Menu {
                        ForEach(0...5, id: \.self) { rating in
                            Button {
                                onRate(rating)
                            } label: {
                                Label(rating == 0 ? "Unrated" : "\(rating) Stars",
                                      systemImage: rating == 0 ? "star" : "star.fill")
                            }
                        }
                    } label: {
                        Label("\(photo.metadata.rating)", systemImage: photo.metadata.rating == 0 ? "star" : "star.fill")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(photo.metadata.rating == 0 ? Theme.textSecondary : Theme.accent)
                    }
                    Menu {
                        Button("No Color Label") { onColor(nil) }
                        ForEach(MotorsportColorLabel.allCases) { label in
                            Button {
                                onColor(label)
                            } label: {
                                Label(label.title, systemImage: "circle.fill")
                            }
                        }
                    } label: {
                        Circle()
                            .fill(photo.metadata.colorLabel?.color ?? Theme.divider)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().strokeBorder(Theme.textSecondary.opacity(0.5), lineWidth: 0.5))
                    }
                    Button(action: onReject) {
                        Image(systemName: photo.metadata.rejected ? "xmark.circle.fill" : "checkmark.circle")
                            .foregroundStyle(photo.metadata.rejected ? Theme.danger : Theme.success)
                    }
                    .buttonStyle(.plain)
                    Button(action: onTag) {
                        Image(systemName: "tag")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .listRowBackground(selected ? Theme.accentSoft : Theme.surface)
        .task(id: photo.id) {
            let loaded = await ThumbnailDiskCache.shared.loadAsync(url: photo.url, maxPixel: 240)
            guard !Task.isCancelled else { return }
            thumbnail = loaded
        }
    }
}

private struct MotorsportEventEditor: View {
    @Environment(\.dismiss) private var dismiss
    let event: MotorsportEvent?
    @State private var name = ""
    @State private var track = ""
    @State private var latitude: Double?
    @State private var longitude: Double?
    @State private var timeZoneIdentifier: String?
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var showTrackPicker = false
    let onSave: (String, String, Date, Date, Double?, Double?, String?) -> Void

    init(event: MotorsportEvent? = nil,
         onSave: @escaping (String, String, Date, Date, Double?, Double?, String?) -> Void) {
        self.event = event
        _name = State(initialValue: event?.name ?? "")
        _track = State(initialValue: event?.track ?? "")
        _latitude = State(initialValue: event?.latitude)
        _longitude = State(initialValue: event?.longitude)
        _timeZoneIdentifier = State(initialValue: event?.timeZoneIdentifier)
        _startDate = State(initialValue: event?.date ?? Date())
        _endDate = State(initialValue: event?.endDate ?? event?.date ?? Date())
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Event") {
                    TextField("Event name", text: $name)
                    TextField("Track / venue", text: $track)
                    Button {
                        showTrackPicker = true
                    } label: {
                        HStack {
                            Label(latitude == nil ? "Choose Race Circuit / Location" : "Change Circuit / Coordinates", systemImage: "mappin.and.ellipse")
                            Spacer()
                            if let latitude, let longitude {
                                Text(String(format: "%.3f, %.3f", latitude, longitude))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if latitude == nil,
                       let preset = RaceCircuitDatabase.match(trackName: track) {
                        Button {
                            track = preset.name
                            latitude = preset.latitude
                            longitude = preset.longitude
                            timeZoneIdentifier = preset.timeZoneIdentifier
                        } label: {
                            Label("Use circuit match: \(preset.shortName)", systemImage: "flag.checkered")
                                .font(.caption)
                        }
                    }
                    if let timeZoneIdentifier, latitude != nil {
                        HStack {
                            Text("Track Time Zone")
                            Spacer()
                            Text(timeZoneIdentifier)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button("Clear Track Coordinates", role: .destructive) {
                            latitude = nil
                            longitude = nil
                            self.timeZoneIdentifier = nil
                        }
                    }
                }
                Section("Dates") {
                    DatePicker("Start date", selection: $startDate, displayedComponents: .date)
                        .onChange(of: startDate) { _, newStartDate in
                            let calendar = Calendar.current
                            if calendar.startOfDay(for: endDate) < calendar.startOfDay(for: newStartDate) {
                                endDate = newStartDate
                            }
                        }
                    DatePicker("End date", selection: $endDate, in: startDate..., displayedComponents: .date)
                }
            }
            .navigationTitle(event == nil ? "New Race Event" : "Edit Race Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(event == nil ? "Create" : "Save") {
                        onSave(name, track, startDate, endDate, latitude, longitude, timeZoneIdentifier)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showTrackPicker) {
                ShootLocationPickerSheet(
                    title: "Choose Race Circuit / Venue",
                    initialName: track,
                    initialCoordinate: (latitude != nil && longitude != nil)
                        ? CLLocationCoordinate2D(latitude: latitude!, longitude: longitude!)
                        : nil
                ) { selection in
                    track = selection.name
                    latitude = selection.latitude
                    longitude = selection.longitude
                    timeZoneIdentifier = selection.timeZoneIdentifier
                }
            }
        }
    }
}

private struct MotorsportSessionEditor: View {
    @Environment(\.dismiss) private var dismiss
    let session: MotorsportSession?
    @State private var name = ""
    @State private var hasSchedule = false
    @State private var scheduledStart = Date()
    @State private var scheduledEnd = Date()
    let onSave: (String, Date?, Date?) -> Void

    init(session: MotorsportSession? = nil,
         defaultDate: Date = Date(),
         onSave: @escaping (String, Date?, Date?) -> Void) {
        self.session = session
        let fallbackStart = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: defaultDate) ?? defaultDate
        _name = State(initialValue: session?.name ?? "")
        _hasSchedule = State(initialValue: session?.scheduledStart != nil)
        let start = session?.scheduledStart ?? fallbackStart
        _scheduledStart = State(initialValue: start)
        _scheduledEnd = State(initialValue: session?.scheduledEnd ?? start.addingTimeInterval(3600))
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Session") {
                    TextField("Session name (e.g. Practice 1, Qualifying, Race)", text: $name)
                }
                Section("Schedule (for Light Planner)") {
                    Toggle("Schedule time window", isOn: $hasSchedule)
                    if hasSchedule {
                        DatePicker("Starts", selection: $scheduledStart, displayedComponents: [.date, .hourAndMinute])
                            .onChange(of: scheduledStart) { _, newStart in
                                if scheduledEnd < newStart {
                                    scheduledEnd = newStart.addingTimeInterval(3600)
                                }
                            }
                        DatePicker("Ends", selection: $scheduledEnd, in: scheduledStart..., displayedComponents: [.date, .hourAndMinute])
                    }
                }
            }
            .navigationTitle(session == nil ? "New Session" : "Edit Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(session == nil ? "Create" : "Save") {
                        onSave(
                            name,
                            hasSchedule ? scheduledStart : nil,
                            hasSchedule ? scheduledEnd : nil
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct MotorsportMetadataEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    @State private var metadata: MotorsportPhotoMetadata
    @State private var presetName = ""
    let title: String
    let onSave: (MotorsportPhotoMetadata) -> Void

    init(initial: MotorsportPhotoMetadata, title: String, onSave: @escaping (MotorsportPhotoMetadata) -> Void) {
        _metadata = State(initialValue: initial)
        self.title = title
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Metadata presets") {
                    if !library.metadataPresets.isEmpty {
                        Menu {
                            ForEach(library.metadataPresets) { preset in
                                Button(preset.name) {
                                    metadata = preset.metadata
                                    presetName = preset.name
                                }
                            }
                        } label: {
                            Label("Load Preset", systemImage: "square.and.arrow.down")
                        }
                    }
                    TextField("Preset name", text: $presetName)
                    Button("Save Current Tags as Preset") {
                        do {
                            try library.saveMetadataPreset(name: presetName, metadata: metadata)
                        } catch {
                            library.errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !library.currentRoster.isEmpty {
                    Section("Entry list") {
                        Menu {
                            ForEach(library.currentRoster) { entry in
                                Button("#\(entry.carNumber) · \(entry.displaySummary.isEmpty ? "No details" : entry.displaySummary)") {
                                    metadata.carNumber = entry.carNumber
                                    if !entry.driver.isEmpty { metadata.driver = entry.driver }
                                    if !entry.carClass.isEmpty { metadata.carClass = entry.carClass }
                                }
                            }
                        } label: {
                            Label("Pick Car from Entry List (\(library.currentRoster.count))",
                                  systemImage: "list.bullet.rectangle")
                        }
                    }
                }
                Section("Tags") {
                    TextField("Driver", text: $metadata.driver)
                    TextField("Car number", text: $metadata.carNumber)
                        .keyboardType(.numbersAndPunctuation)
                    if let match = library.rosterEntry(forCarNumber: metadata.carNumber),
                       (!match.driver.isEmpty && match.driver != metadata.driver)
                        || (!match.carClass.isEmpty && match.carClass != metadata.carClass) {
                        HStack(spacing: 8) {
                            Text("Entry list: #\(match.carNumber)\(match.displaySummary.isEmpty ? "" : " · \(match.displaySummary)")")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.accent)
                                .lineLimit(2)
                            Spacer()
                            Button("Fill") {
                                if !match.driver.isEmpty { metadata.driver = match.driver }
                                if !match.carClass.isEmpty { metadata.carClass = match.carClass }
                            }
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                        }
                    }
                    TextField("Class", text: $metadata.carClass)
                    TextField("Photographer position / corner", text: $metadata.position)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(metadata)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct MotorsportRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    let photoIDs: Set<String>
    @State private var template = "{event}_{session}_{car}_{timestamp}_{sequence}"

    private var previews: [MotorsportRenamePreview] {
        (try? library.renamePreview(template: template, photoIDs: photoIDs)) ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Filename template") {
                    TextField("Template", text: $template)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("{event} {track} {session} {driver} {car} {class} {position} {timestamp} {sequence}")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                }
                Section("Preview") {
                    if previews.isEmpty {
                        Text("Select photos to rename.")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(previews.prefix(30)) { preview in
                        HStack(spacing: 8) {
                            Image(systemName: preview.collision ? "exclamationmark.triangle.fill" : "arrow.right")
                                .foregroundStyle(preview.collision ? Theme.danger : Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preview.sourceURL.lastPathComponent)
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                Text(preview.targetName)
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(preview.collision ? Theme.danger : Theme.textPrimary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    if previews.count > 30 {
                        Text("And \(previews.count - 30) more")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .navigationTitle("Batch Rename")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rename") {
                        do {
                            try library.applyRename(template: template, photoIDs: photoIDs)
                            dismiss()
                        } catch {
                            library.errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(previews.isEmpty || previews.contains(where: \.collision))
                }
            }
        }
    }
}

private struct MotorsportComparisonView: View {
    @EnvironmentObject private var library: MotorsportLibrary
    let photos: [MotorsportPhoto]

    private var compareItems: [RemoteItem] {
        photos.map { photo in
            RemoteItem(name: photo.url.lastPathComponent,
                       path: photo.url.path,
                       isDirectory: false,
                       size: 0,
                       modified: photo.captureDate)
        }
    }

    var body: some View {
        NavigationStack {
            PhotoCompareView(
                items: compareItems,
                location: .local,
                title: "Compare Frames",
                annotationLookup: { item in
                    if let photo = library.photos.first(where: { $0.url.path == item.path }) {
                        return (photo.metadata.rating, photo.metadata.rejected)
                    }
                    return (0, false)
                },
                onApplyRating: { item, rating in
                    if let photo = library.photos.first(where: { $0.url.path == item.path }) {
                        try? library.setRating(rating, for: photo.id)
                    }
                },
                onApplyRejected: { item, rejected in
                    if let photo = library.photos.first(where: { $0.url.path == item.path }) {
                        try? library.setRejected(rejected, for: photo.id)
                    }
                }
            )
        }
    }
}

private struct MotorsportSinglePhotoView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    @ObservedObject private var cullingPrefs = PhotoCullingPreferences.shared
    let photoIDs: [String]
    let initialPhotoID: String
    let eventID: UUID?

    @State private var currentPhotoID: String
    @State private var showHistogram = false
    @State private var showClipping = false
    @State private var showFocusPeaking = false
    @State private var loupeMode: FocusLoupeMode? = nil
    @State private var undoToast: (message: String, photoID: String, previousRating: Int, previousRejected: Bool)?
    @State private var undoDismissTask: Task<Void, Never>?

    init(photoIDs: [String], initialPhotoID: String, eventID: UUID?) {
        self.photoIDs = photoIDs
        self.initialPhotoID = initialPhotoID
        self.eventID = eventID
        _currentPhotoID = State(initialValue: initialPhotoID)
    }

    private var currentPhoto: MotorsportPhoto? {
        library.photos.first { $0.id == currentPhotoID }
    }

    private var currentIndex: Int {
        photoIDs.firstIndex(of: currentPhotoID) ?? 0
    }

    var body: some View {
        NavigationStack {
            Group {
                if let photo = currentPhoto {
                    ScrollView {
                        VStack(spacing: 16) {
                            MotorsportPreviewTile(
                                photo: photo,
                                showHistogram: showHistogram,
                                showClipping: showClipping,
                                showFocusPeaking: showFocusPeaking,
                                showFocusLoupe: loupeMode == .standard,
                                loupeMode: loupeMode
                            )
                            .gesture(DragGesture(minimumDistance: 35).onEnded { value in
                                guard loupeMode == nil else { return }
                                if value.translation.width < -40 { move(by: 1) }
                                if value.translation.width > 40 { move(by: -1) }
                            })

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    PhotoOverlayControlsBar(
                                        showHistogram: $showHistogram,
                                        showClipping: $showClipping,
                                        showFocusPeaking: $showFocusPeaking
                                    )

                                    Button {
                                        loupeMode = (loupeMode == .standard ? nil : .standard)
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

                                    Button {
                                        let openClaw = OpenClawManager.shared
                                        let media = openClaw.currentMediaConfig()
                                        var attachments: [OpenClawAttachmentDraft] = []
                                        if let encoded = OpenClawMediaHelper.prepareJPEGAttachment(
                                            from: photo.url,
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
                                        let car = photo.metadata.carNumber.isEmpty ? "Unknown car" : "#\(photo.metadata.carNumber)"
                                        let driver = photo.metadata.driver.isEmpty ? "" : " · \(photo.metadata.driver)"
                                        openClaw.presentChat(
                                            prompt: "Review \(photo.url.lastPathComponent) (\(car)\(driver)) for panning sharpness and keeper rating.",
                                            attachments: attachments,
                                            context: OpenClawContextDraft(
                                                title: photo.url.lastPathComponent,
                                                summary: "\(car)\(driver) · \(photo.metadata.rating)★\(photo.metadata.rejected ? " · rejected" : "")",
                                                page: "Motorsport Viewer",
                                                detail: [
                                                    "file": photo.url.lastPathComponent,
                                                    "carNumber": photo.metadata.carNumber,
                                                    "driver": photo.metadata.driver,
                                                    "rating": "\(photo.metadata.rating)",
                                                    "rejected": photo.metadata.rejected ? "true" : "false"
                                                ]
                                            )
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
                                }
                            }

                            HStack {
                                Button {
                                    move(by: -1)
                                } label: {
                                    Label("Previous", systemImage: "chevron.left")
                                }
                                .keyboardShortcut(.leftArrow, modifiers: [])
                                .disabled(currentIndex == 0)
                                Spacer()
                                Text("\(currentIndex + 1) / \(photoIDs.count)")
                                    .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Button {
                                    move(by: 1)
                                } label: {
                                    Label("Next", systemImage: "chevron.right")
                                }
                                .keyboardShortcut(.rightArrow, modifiers: [])
                                .disabled(currentIndex >= photoIDs.count - 1)
                            }

                            HStack(spacing: 8) {
                                ForEach(0...5, id: \.self) { rating in
                                    Button {
                                        applyQuickRating(rating, for: photo)
                                    } label: {
                                        Image(systemName: rating == 0
                                              ? "star.slash"
                                              : (rating <= photo.metadata.rating ? "star.fill" : "star"))
                                            .font(.system(size: 22))
                                            .foregroundStyle(rating == 0 ? Theme.textSecondary : Theme.accent)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(rating == 0 ? "Clear rating" : "Rate \(rating) stars")
                                    .keyboardShortcut(ratingShortcut(rating), modifiers: [])
                                }
                            }

                            HStack(spacing: 12) {
                                Button {
                                    applyQuickRejectToggle(for: photo)
                                } label: {
                                    Label(photo.metadata.rejected ? "Rejected" : "Reject",
                                          systemImage: photo.metadata.rejected ? "xmark.circle.fill" : "xmark.circle")
                                        .foregroundStyle(photo.metadata.rejected ? Theme.danger : Theme.textPrimary)
                                }
                                .keyboardShortcut("r", modifiers: [])

                                Menu {
                                    Button("No Color Label") {
                                        perform { try library.setColorLabel(nil, for: photo.id) }
                                    }
                                    ForEach(MotorsportColorLabel.allCases) { label in
                                        Button(label.title) {
                                            perform { try library.setColorLabel(label, for: photo.id) }
                                        }
                                    }
                                } label: {
                                    Label(photo.metadata.colorLabel?.title ?? "Color Label",
                                          systemImage: "circle.fill")
                                        .foregroundStyle(photo.metadata.colorLabel?.color ?? Theme.textSecondary)
                                }
                                .keyboardShortcut("c", modifiers: [])
                            }
                            .buttonStyle(.bordered)
                            .background {
                                HStack {
                                    Button("Reject X") { applyQuickRejectToggle(for: photo) }
                                        .keyboardShortcut("x", modifiers: [])
                                    Button("Pick 4 Stars") { applyQuickRating(4, for: photo) }
                                        .keyboardShortcut("p", modifiers: [])
                                    Button("Toggle Loupe") {
                                        loupeMode = (loupeMode == .standard ? nil : .standard)
                                    }
                                    .keyboardShortcut("l", modifiers: [])
                                    Button("Toggle Pan Check") {
                                        loupeMode = (loupeMode == .panCheck ? nil : .panCheck)
                                    }
                                    .keyboardShortcut("l", modifiers: .shift)
                                    Button("Smaller Pan Box") {
                                        cullingPrefs.panCheckRegionSize = cullingPrefs.panCheckRegionSize.steppedSmaller
                                    }
                                    .keyboardShortcut("[", modifiers: [])
                                    Button("Larger Pan Box") {
                                        cullingPrefs.panCheckRegionSize = cullingPrefs.panCheckRegionSize.steppedLarger
                                    }
                                    .keyboardShortcut("]", modifiers: [])
                                    Button("Toggle Auto Advance") { cullingPrefs.autoAdvanceAfterCull.toggle() }
                                        .keyboardShortcut("u", modifiers: [])
                                }
                                .frame(width: 0, height: 0)
                                .opacity(0.001)
                                .accessibilityHidden(true)
                            }

                            NavigationLink {
                                PhotoReviewView(item: RemoteItem(name: photo.url.lastPathComponent,
                                                                 path: photo.url.path,
                                                                 isDirectory: false,
                                                                 size: 0,
                                                                 modified: nil),
                                                location: .local,
                                                gpxEventID: eventID,
                                                gpxClockOffset: TimeInterval(library.clockOffset(for: photo.camera.id)))
                                    .navigationTitle("Capture Details")
                            } label: {
                                Label("Capture details, GPS & annotations", systemImage: "info.circle")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding()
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
                                    perform {
                                        try library.setRating(undoToast.previousRating, for: undoToast.photoID)
                                        try library.setRejected(undoToast.previousRejected, for: undoToast.photoID)
                                    }
                                    currentPhotoID = undoToast.photoID
                                    undoDismissTask?.cancel()
                                    self.undoToast = nil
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
                        }
                    }
                } else {
                    ContentUnavailableView("Photo unavailable", systemImage: "photo")
                }
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(currentPhoto?.url.lastPathComponent ?? "Review Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func applyQuickRating(_ rating: Int, for photo: MotorsportPhoto) {
        let prevRating = photo.metadata.rating
        let prevRejected = photo.metadata.rejected
        perform { try library.setRating(rating, for: photo.id) }
        if cullingPrefs.autoAdvanceAfterCull {
            let label = rating == 0 ? "Cleared rating" : "Rated \(rating)★"
            advanceWithUndo(summary: label, photoID: photo.id, previousRating: prevRating, previousRejected: prevRejected)
        }
    }

    private func applyQuickRejectToggle(for photo: MotorsportPhoto) {
        let prevRating = photo.metadata.rating
        let prevRejected = photo.metadata.rejected
        perform { try library.toggleRejected(for: photo.id) }
        if cullingPrefs.autoAdvanceAfterCull {
            let label = !prevRejected ? "Rejected" : "Unrejected"
            advanceWithUndo(summary: label, photoID: photo.id, previousRating: prevRating, previousRejected: prevRejected)
        }
    }

    private func advanceWithUndo(summary: String, photoID: String, previousRating: Int, previousRejected: Bool) {
        if let idx = photoIDs.firstIndex(of: photoID), photoIDs.indices.contains(idx + 1) {
            currentPhotoID = photoIDs[idx + 1]
            prefetchNeighbors(around: idx + 1)
        }
        undoToast = (summary, photoID, previousRating, previousRejected)
        undoDismissTask?.cancel()
        undoDismissTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            undoToast = nil
        }
    }

    private func move(by offset: Int) {
        let nextIndex = currentIndex + offset
        guard photoIDs.indices.contains(nextIndex) else { return }
        currentPhotoID = photoIDs[nextIndex]
        prefetchNeighbors(around: nextIndex)
    }

    private func prefetchNeighbors(around index: Int) {
        let indices = [index - 2, index - 1, index + 1, index + 2].filter { photoIDs.indices.contains($0) }
        let neighborIDs = Set(indices.map { photoIDs[$0] })
        let urls = library.photos.filter { neighborIDs.contains($0.id) }.map(\.url)
        Thumbnails.prefetch(urls: urls, maxPixel: 1600)
    }

    private func ratingShortcut(_ rating: Int) -> KeyEquivalent {
        switch rating {
        case 0: return "0"
        case 1: return "1"
        case 2: return "2"
        case 3: return "3"
        case 4: return "4"
        default: return "5"
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }
}

private struct MotorsportTracksideMapView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    let photoIDs: Set<String>

    @State private var selectedPinID: UUID?
    @State private var pendingCoordinate: CLLocationCoordinate2D?
    @State private var pinName = ""
    @State private var showPinEditor = false
    @State private var editingPin: MotorsportPositionPin?
    @State private var isPickingAimForPinID: UUID?
    @State private var showTrackImporter = false
    @State private var showLocationPicker = false
    @State private var showFieldCalculators = false
    @State private var fieldCalcDistanceMeters: Double?
    @State private var fieldCalcTitle: String?
    @State private var coveragePin: MotorsportPositionPin?

    @State private var mapStyleOption: PlannerMapStyleOption = .hybrid
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var dayDate: Date = Date()
    @State private var minutesFromMidnight: Int = 12 * 60
    @State private var showTimetable = false
    @State private var sortByBestLight = false
    @State private var hasInitializedPlanner = false

    private var event: MotorsportEvent? {
        library.selectedEvent
    }

    private var matchedPreset: RaceCircuitPreset? {
        guard let event, !event.track.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return RaceCircuitDatabase.match(trackName: event.track)
    }

    private var referenceCoordinate: CLLocationCoordinate2D? {
        event?.coordinate
            ?? library.tracksidePins.first?.coordinate
            ?? library.trackPoints.first?.coordinate
            ?? matchedPreset?.coordinate
    }

    private var selectedPin: MotorsportPositionPin? {
        library.tracksidePins.first { $0.id == selectedPinID }
    }

    private var solarAnchorCoordinate: CLLocationCoordinate2D? {
        selectedPin?.coordinate ?? referenceCoordinate
    }

    private var resolvedTimeZone: TimeZone {
        if let tzID = event?.timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            return tz
        }
        if let ref = solarAnchorCoordinate {
            return SolarLunarCalculator.resolvedTimeZone(identifier: matchedPreset?.timeZoneIdentifier, longitude: ref.longitude)
        }
        return matchedPreset?.timeZone ?? .current
    }

    private var selectedTimestamp: Date {
        SolarLunarCalculator.date(on: dayDate, minutesFromMidnight: minutesFromMidnight, in: resolvedTimeZone)
    }

    private func photos(for pin: MotorsportPositionPin) -> [MotorsportPhoto] {
        photosInScope.filter { photo in
            if photo.metadata.position.caseInsensitiveCompare(pin.name) == .orderedSame {
                return true
            }
            guard let coordinate = photo.coordinate
                ?? GPXTrackStore.nearestPoint(to: photo.correctedCaptureDate, in: library.trackPoints)?.0.coordinate else {
                return false
            }
            let photoLocation = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let pinLocation = CLLocation(latitude: pin.latitude, longitude: pin.longitude)
            return photoLocation.distance(from: pinLocation) <= 250
        }
    }

    private var photosInScope: [MotorsportPhoto] {
        photoIDs.isEmpty ? library.photos : library.photos.filter { photoIDs.contains($0.id) }
    }

    private var suggestionCount: Int {
        photosInScope.filter { library.suggestedTracksidePosition(for: $0.id) != nil }.count
    }

    private var simplifiedTrack: [GPXTrackPoint] {
        let strideSize = max(1, library.trackPoints.count / 1200)
        return Array(library.trackPoints.enumerated().compactMap {
            $0.offset.isMultiple(of: strideSize) ? $0.element : nil
        })
    }

    private func displayedPins(sun: SolarPosition?) -> [MotorsportPositionPin] {
        guard sortByBestLight, let sun else {
            return library.tracksidePins
        }
        return library.tracksidePins.sorted { lhs, rhs in
            let leftScore = SolarLunarCalculator.assessLighting(sun: sun, aimBearingDegrees: lhs.effectiveAimBearingDegrees).quality.score
            let rightScore = SolarLunarCalculator.assessLighting(sun: sun, aimBearingDegrees: rhs.effectiveAimBearingDegrees).quality.score
            if leftScore != rightScore {
                return leftScore > rightScore
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var body: some View {
        let activeSun: SolarPosition? = solarAnchorCoordinate.map {
            SolarLunarCalculator.solarPosition(at: selectedTimestamp, coordinate: $0)
        }
        let activeSchedule: DailySolarSchedule? = solarAnchorCoordinate.map {
            SolarLunarCalculator.dailySolarSchedule(for: dayDate, coordinate: $0, timeZone: resolvedTimeZone)
        }
        let activeLunar: LunarSnapshot? = solarAnchorCoordinate.map {
            SolarLunarCalculator.lunarSnapshot(at: selectedTimestamp, coordinate: $0, timeZone: resolvedTimeZone)
        }

        return NavigationStack {
            List {
                mapSection(anchor: solarAnchorCoordinate, schedule: activeSchedule, sun: activeSun)
                lightPlannerSection(anchor: solarAnchorCoordinate, schedule: activeSchedule, sun: activeSun, lunar: activeLunar)
                savedPositionsSection(sun: activeSun)

                if !photoIDs.isEmpty {
                    selectionApplySection
                }
            }
            .navigationTitle("Trackside & Light Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showLocationPicker = true
                    } label: {
                        Label("Track", systemImage: "location.magnifyingglass")
                    }
                    .disabled(event == nil)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        fieldCalcDistanceMeters = selectedPin?.aimTargetDistanceMeters
                        fieldCalcTitle = selectedPin?.name ?? event?.track
                        showFieldCalculators = true
                    } label: {
                        Label("Optics", systemImage: "camera.aperture")
                    }
                    .accessibilityLabel("Field Calculators")

                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            initializePlannerIfNeeded()
        }
        .alert("Add Trackside Position", isPresented: $showPinEditor) {
            TextField("Position name (e.g. Turn 1)", text: $pinName)
            Button("Cancel", role: .cancel) { pendingCoordinate = nil }
            Button("Save") {
                guard let pendingCoordinate else { return }
                do {
                    try library.addTracksidePin(named: pinName, at: pendingCoordinate)
                } catch {
                    library.errorMessage = error.localizedDescription
                }
                self.pendingCoordinate = nil
            }
        } message: {
            Text("Name this photographer position for the selected race event. Use Aim / Edit later to set camera direction.")
        }
        .sheet(item: $editingPin) { pin in
            MotorsportPinEditorSheet(
                pin: pin,
                sun: activeSun,
                onTapMapToAim: {
                    editingPin = nil
                    selectedPinID = pin.id
                    isPickingAimForPinID = pin.id
                },
                onSave: { updated in
                    do {
                        try library.updateTracksidePin(updated)
                        editingPin = nil
                    } catch {
                        library.errorMessage = error.localizedDescription
                    }
                }
            )
        }
        .sheet(isPresented: $showFieldCalculators) {
            FieldCalculatorsSheet(
                checklist: event.flatMap { gearPlanner.list(linkedToMotorsportEventID: $0.id) },
                initialTab: .framing,
                initialDistanceMeters: fieldCalcDistanceMeters,
                contextTitle: fieldCalcTitle
            )
        }
        .sheet(isPresented: $showLocationPicker) {
            ShootLocationPickerSheet(
                title: "Set Track Location",
                initialName: event?.track ?? "",
                initialCoordinate: referenceCoordinate
            ) { selection in
                guard let event else { return }
                do {
                    try library.updateEventLocation(
                        id: event.id,
                        trackName: event.track.isEmpty ? selection.name : nil,
                        latitude: selection.latitude,
                        longitude: selection.longitude,
                        timeZoneIdentifier: selection.timeZoneIdentifier
                    )
                    let newTZ = SolarLunarCalculator.resolvedTimeZone(
                        identifier: selection.timeZoneIdentifier,
                        longitude: selection.longitude
                    )
                    dayDate = SolarLunarCalculator.startOfDay(for: dayDate, in: newTZ)
                    cameraPosition = .region(MKCoordinateRegion(
                        center: selection.coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
                    ))
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showTrackImporter) {
            DocumentPicker(multiple: false, onPick: { urls in
                showTrackImporter = false
                guard let url = urls.first else { return }
                do {
                    defer { try? FileManager.default.removeItem(at: url) }
                    try library.importTrack(from: url)
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }, onCancel: { showTrackImporter = false })
        }
        .sheet(item: $coveragePin) { pin in
            MotorsportPositionCoverageView(pin: pin, photos: photos(for: pin))
        }
    }

    @ViewBuilder
    private func mapSection(
        anchor: CLLocationCoordinate2D?,
        schedule: DailySolarSchedule?,
        sun: SolarPosition?
    ) -> some View {
        Section {
            if let aimPinID = isPickingAimForPinID,
               let aimPin = library.tracksidePins.first(where: { $0.id == aimPinID }) {
                HStack(spacing: 8) {
                    Label("Tap map toward subject from “\(aimPin.name)”", systemImage: "viewfinder")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                    Spacer()
                    Button("Cancel") {
                        isPickingAimForPinID = nil
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
            }

            MapReader { proxy in
                Map(position: $cameraPosition) {
                    if library.trackPoints.count > 1 {
                        MapPolyline(coordinates: simplifiedTrack.map(\.coordinate))
                            .stroke(Theme.accent, lineWidth: 3)
                    }

                    if let anchor, let schedule, let sun {
                        let rayMeters = 650.0
                        if let sunriseAz = schedule.sunriseAzimuthDegrees {
                            let tip = SolarLunarCalculator.destinationCoordinate(from: anchor, bearingDegrees: sunriseAz, distanceMeters: rayMeters)
                            MapPolyline(coordinates: [anchor, tip])
                                .stroke(.orange.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                        }
                        if let sunsetAz = schedule.sunsetAzimuthDegrees {
                            let tip = SolarLunarCalculator.destinationCoordinate(from: anchor, bearingDegrees: sunsetAz, distanceMeters: rayMeters)
                            MapPolyline(coordinates: [anchor, tip])
                                .stroke(.pink.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                        }
                        if sun.elevationDegrees > -6.0 {
                            let sunTip = SolarLunarCalculator.destinationCoordinate(from: anchor, bearingDegrees: sun.azimuthDegrees, distanceMeters: rayMeters)
                            MapPolyline(coordinates: [anchor, sunTip])
                                .stroke(.yellow, lineWidth: 3.5)
                            Annotation("Sun", coordinate: sunTip) {
                                Image(systemName: sun.phase.symbol)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.yellow)
                                    .padding(5)
                                    .background(.black.opacity(0.75), in: Circle())
                            }
                        }
                        if sun.elevationDegrees > 0.5 {
                            let shadowTip = SolarLunarCalculator.destinationCoordinate(from: anchor, bearingDegrees: sun.shadowAzimuthDegrees, distanceMeters: rayMeters * 0.6)
                            MapPolyline(coordinates: [anchor, shadowTip])
                                .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                        }
                    }

                    ForEach(library.tracksidePins) { pin in
                        if let aim = pin.effectiveAimBearingDegrees {
                            let isSelected = selectedPinID == pin.id
                            let aimTip = SolarLunarCalculator.destinationCoordinate(
                                from: pin.coordinate,
                                bearingDegrees: aim,
                                distanceMeters: isSelected ? 420 : 280
                            )
                            MapPolyline(coordinates: [pin.coordinate, aimTip])
                                .stroke(isSelected ? Theme.accent : .cyan.opacity(0.75), lineWidth: isSelected ? 3.5 : 2)
                            if isSelected {
                                Annotation("Aim", coordinate: aimTip) {
                                    Image(systemName: "camera.viewfinder")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Theme.accent)
                                        .padding(4)
                                        .background(.black.opacity(0.75), in: Circle())
                                }
                            }
                        }
                    }

                    ForEach(library.tracksidePins) { pin in
                        let coveredPhotos = photos(for: pin)
                        Annotation(pin.name, coordinate: pin.coordinate) {
                            Button {
                                selectedPinID = pin.id
                            } label: {
                                VStack(spacing: 1) {
                                    Text("\(coveredPhotos.count)")
                                        .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                                        .padding(.horizontal, 4)
                                        .background(.regularMaterial, in: Capsule())
                                    Image(systemName: selectedPinID == pin.id ? "mappin.circle.fill" : "mappin.circle")
                                        .font(.system(size: 25))
                                        .foregroundStyle(selectedPinID == pin.id ? Theme.accent : Theme.danger)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    ForEach(photosInScope.prefix(80)) { photo in
                        if let coordinate = photo.coordinate {
                            Marker(photo.url.lastPathComponent, coordinate: coordinate)
                                .tint(.orange)
                        }
                    }
                }
                .mapStyle(mapStyleOption.mapStyle)
                .mapControls {
                    MapCompass()
                    MapScaleView()
                }
                .frame(height: 340)
                .onTapGesture { point in
                    guard let coordinate = proxy.convert(point, from: .local) else { return }
                    if let aimPinID = isPickingAimForPinID,
                       var targetPin = library.tracksidePins.first(where: { $0.id == aimPinID }) {
                        targetPin.aimTargetLatitude = coordinate.latitude
                        targetPin.aimTargetLongitude = coordinate.longitude
                        targetPin.aimBearingDegrees = SolarLunarCalculator.initialBearing(from: targetPin.coordinate, to: coordinate)
                        do {
                            try library.updateTracksidePin(targetPin)
                            isPickingAimForPinID = nil
                        } catch {
                            library.errorMessage = error.localizedDescription
                        }
                    } else {
                        pendingCoordinate = coordinate
                        pinName = ""
                        showPinEditor = true
                    }
                }
            }
            .listRowInsets(EdgeInsets())

            Picker("Map Style", selection: $mapStyleOption) {
                ForEach(PlannerMapStyleOption.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                Label("\(library.trackPoints.count) GPX points", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button(library.trackPoints.isEmpty ? "Import GPX" : "Replace GPX") {
                    showTrackImporter = true
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            Text(photoIDs.isEmpty
                 ? "Tap map to add a pin, or use Aim / Edit on a saved pin to check sun angles against your lens direction."
                 : "Coverage is limited to selected photos. Counts include position tags and nearby GPS/GPX locations.")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private func lightPlannerSection(
        anchor: CLLocationCoordinate2D?,
        schedule: DailySolarSchedule?,
        sun: SolarPosition?,
        lunar: LunarSnapshot?
    ) -> some View {
        Section("Sun, Light & Moon Planner") {
            if let event, event.eventDays.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(event.eventDays, id: \.self) { day in
                            let isSelected = isSameTrackDay(day, dayDate)
                            Button {
                                dayDate = day
                            } label: {
                                Text(formatDayLabel(day))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(isSelected ? Theme.background : Theme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(isSelected ? Theme.accent : Theme.surfaceRaised, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if let event {
                let scheduledSessions = event.sessions.filter { $0.scheduledStart != nil }
                if !scheduledSessions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(scheduledSessions) { session in
                                if let start = session.scheduledStart {
                                    let isSelectedSession = library.selectedSessionID == session.id
                                    Button {
                                        dayDate = SolarLunarCalculator.startOfDay(for: start, in: resolvedTimeZone)
                                        minutesFromMidnight = SolarLunarCalculator.minutesFromMidnight(for: start, in: resolvedTimeZone)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(session.name)
                                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                            if let summary = session.scheduleSummary(in: resolvedTimeZone) {
                                                Text(summary)
                                                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                                            }
                                        }
                                        .foregroundStyle(isSelectedSession ? Theme.background : Theme.textPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(isSelectedSession ? Theme.accent : Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if let anchor, let schedule, let sun, let lunar {
                let assessment = SolarLunarCalculator.assessLighting(
                    sun: sun,
                    aimBearingDegrees: selectedPin?.effectiveAimBearingDegrees
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(selectedPin.map { "Centering light on \($0.name)" } ?? (event?.track.isEmpty == false ? event!.track : "Track Coordinate"))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Text(String(format: "%.4f, %.4f · %@", anchor.latitude, anchor.longitude, resolvedTimeZone.abbreviation(for: selectedTimestamp) ?? resolvedTimeZone.identifier))
                                .font(.system(size: 10, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Text(formatTime(selectedTimestamp))
                            .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }

                    Slider(
                        value: Binding(
                            get: { Double(minutesFromMidnight) },
                            set: { minutesFromMidnight = Int($0.rounded()) }
                        ),
                        in: 0...1439,
                        step: 5
                    )
                    .tint(Theme.accent)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(schedule.quickJumpEvents) { event in
                                Button {
                                    minutesFromMidnight = SolarLunarCalculator.minutesFromMidnight(for: event.date, in: resolvedTimeZone)
                                } label: {
                                    Label(event.shortLabel, systemImage: event.symbol)
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Theme.surfaceRaised, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: sun.phase.symbol)
                            .foregroundStyle(.yellow)
                        Text(sun.phase.title)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                        Text(String(format: "· El %.0f° · Az %d° %@", sun.elevationDegrees, Int(sun.azimuthDegrees.rounded()), sun.cardinalAzimuth))
                            .font(.system(size: 11, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Pill(text: assessment.quality.shortLabel, tone: lightingColor(for: assessment.quality))
                    }

                    Text("\(assessment.headline): \(assessment.detail)")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)

                    HStack(spacing: 8) {
                        Label("\(lunar.phaseName) (\(lunar.illuminationPercent)%)", systemImage: lunar.phaseSymbol)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(moonRiseSetText(lunar))
                            .font(.system(size: 10, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                DisclosureGroup("Full Sun & Twilight Timetable", isExpanded: $showTimetable) {
                    VStack(spacing: 5) {
                        timetableRow("Astronomical Dawn", schedule.astronomicalDawn)
                        timetableRow("Nautical Dawn", schedule.nauticalDawn)
                        timetableRow("Blue Hour AM (Civil Dawn)", schedule.civilDawn)
                        timetableRow("Sunrise", schedule.sunrise, azimuth: schedule.sunriseAzimuthDegrees)
                        timetableRow("Morning Golden Hour Ends", schedule.morningGoldenHourEnd)
                        timetableRow("Solar Noon", schedule.solarNoon, extra: String(format: "Max %.0f°", schedule.solarNoonElevationDegrees))
                        timetableRow("Evening Golden Hour Starts", schedule.afternoonGoldenHourStart)
                        timetableRow("Sunset", schedule.sunset, azimuth: schedule.sunsetAzimuthDegrees)
                        timetableRow("Blue Hour PM (Civil Dusk)", schedule.civilDusk)
                        timetableRow("Nautical Dusk", schedule.nauticalDusk)
                        timetableRow("Astronomical Dusk", schedule.astronomicalDusk)
                    }
                    .padding(.vertical, 4)
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Set this event's circuit or map coordinate to calculate sun rays, golden hour, azimuths, and moon phase.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        showLocationPicker = true
                    } label: {
                        Label("Pick Circuit Preset or Track Coordinate", systemImage: "mappin.and.ellipse")
                    }
                    .disabled(event == nil)
                }
            }
        }
    }

    @ViewBuilder
    private func savedPositionsSection(sun: SolarPosition?) -> some View {
        let pins = displayedPins(sun: sun)
        Section {
            if !library.tracksidePins.isEmpty && sun != nil {
                Toggle("Sort by Best Light", isOn: $sortByBestLight)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
            }
            if pins.isEmpty {
                Text("No named positions yet. Add one by tapping its location on the map.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            ForEach(pins) { pin in
                let coveredPhotos = photos(for: pin)
                let pinAssessment = sun.map {
                    SolarLunarCalculator.assessLighting(sun: $0, aimBearingDegrees: pin.effectiveAimBearingDegrees)
                }
                HStack(spacing: 8) {
                    Button {
                        selectedPinID = pin.id
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: selectedPinID == pin.id ? "checkmark.circle.fill" : "mappin")
                                .foregroundStyle(selectedPinID == pin.id ? Theme.accent : Theme.textSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(pin.name)
                                        .foregroundStyle(Theme.textPrimary)
                                    if let pinAssessment {
                                        Pill(
                                            text: pin.effectiveAimBearingDegrees == nil ? pinAssessment.sun.phase.title : pinAssessment.quality.shortLabel,
                                            tone: pin.effectiveAimBearingDegrees == nil ? Theme.textSecondary : lightingColor(for: pinAssessment.quality)
                                        )
                                    }
                                }
                                if let aim = pin.effectiveAimBearingDegrees {
                                    let distanceSuffix = pin.aimTargetDistanceMeters.map { " · \(Int($0.rounded())) m" } ?? ""
                                    Text("Aim \(Int(aim.rounded()))° \(SolarLunarCalculator.cardinalDirection(for: aim))\(distanceSuffix)")
                                        .font(.system(size: 10, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if let distanceMeters = pin.aimTargetDistanceMeters {
                        Button {
                            selectedPinID = pin.id
                            fieldCalcDistanceMeters = distanceMeters
                            fieldCalcTitle = pin.name
                            showFieldCalculators = true
                        } label: {
                            Image(systemName: "viewfinder")
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Open Optics Calculators for \(pin.name)")
                    }

                    Button {
                        editingPin = pin
                    } label: {
                        Image(systemName: pin.effectiveAimBearingDegrees == nil ? "safari" : "safari.fill")
                            .foregroundStyle(pin.effectiveAimBearingDegrees == nil ? Theme.textSecondary : Theme.accent)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Set camera aim or rename \(pin.name)")

                    Button {
                        coveragePin = pin
                    } label: {
                        Label("\(coveredPhotos.count)",
                              systemImage: coveredPhotos.isEmpty ? "photo" : "photo.stack")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(coveredPhotos.isEmpty ? Theme.textSecondary : Theme.accent)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(coveredPhotos.isEmpty
                                        ? "\(pin.name), uncovered"
                                        : "\(pin.name), \(coveredPhotos.count) photos")

                    Button(role: .destructive) {
                        do {
                            try library.removeTracksidePin(pin.id)
                            if selectedPinID == pin.id { selectedPinID = nil }
                        } catch {
                            library.errorMessage = error.localizedDescription
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete \(pin.name)")
                }
            }
        } header: {
            Text("Saved positions")
        }
    }

    private var selectionApplySection: some View {
        Section("Apply to selected photos") {
            Text("\(photosInScope.count) selected in \(library.selectedSession?.name ?? "this session").")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            Button {
                guard let selectedPinID else { return }
                do {
                    try library.applyTracksidePin(selectedPinID, to: Set(photosInScope.map(\.id)))
                    library.statusMessage = "Applied the selected trackside position to \(photosInScope.count) photos."
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            } label: {
                Label("Apply Selected Pin", systemImage: "tag")
            }
            .disabled(selectedPinID == nil || photosInScope.isEmpty)

            Button {
                do {
                    let applied = try library.applySuggestedTracksidePositions(to: photoIDs)
                    library.statusMessage = "Applied \(applied) GPS/GPX position suggestions."
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            } label: {
                Label("Apply GPS/GPX Suggestions (\(suggestionCount))", systemImage: "location")
            }
            .disabled(suggestionCount == 0)

            ForEach(photosInScope) { photo in
                HStack {
                    Text(photo.url.lastPathComponent)
                        .lineLimit(1)
                    Spacer()
                    if let suggestion = library.suggestedTracksidePosition(for: photo.id) {
                        Text("\(suggestion.pin.name) · \(Int(suggestion.distanceMeters.rounded())) m")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(Theme.accent)
                    } else {
                        Text("No nearby match")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }

    private func initializePlannerIfNeeded() {
        guard !hasInitializedPlanner else { return }
        hasInitializedPlanner = true
        let tz = resolvedTimeZone
        if let selectedSession = library.selectedSession, let start = selectedSession.scheduledStart {
            dayDate = SolarLunarCalculator.startOfDay(for: start, in: tz)
            minutesFromMidnight = SolarLunarCalculator.minutesFromMidnight(for: start, in: tz)
        } else if let event {
            dayDate = SolarLunarCalculator.startOfDay(for: event.date, in: tz)
            minutesFromMidnight = 14 * 60
        }
        if library.trackPoints.isEmpty && library.tracksidePins.isEmpty,
           let ref = referenceCoordinate {
            cameraPosition = .region(MKCoordinateRegion(
                center: ref,
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            ))
        }
    }

    private func isSameTrackDay(_ lhs: Date, _ rhs: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = resolvedTimeZone
        return calendar.isDate(lhs, inSameDayAs: rhs)
    }

    private static let trackFormatterLock = NSLock()
    private static let dayLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "E MMM d"
        return formatter
    }()
    private static let trackTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private func formatDayLabel(_ date: Date) -> String {
        let timeZone = resolvedTimeZone
        Self.trackFormatterLock.lock()
        defer { Self.trackFormatterLock.unlock() }
        Self.dayLabelFormatter.timeZone = timeZone
        return Self.dayLabelFormatter.string(from: date)
    }

    private func formatTime(_ date: Date) -> String {
        let timeZone = resolvedTimeZone
        Self.trackFormatterLock.lock()
        defer { Self.trackFormatterLock.unlock() }
        Self.trackTimeFormatter.timeZone = timeZone
        return Self.trackTimeFormatter.string(from: date)
    }

    private func moonRiseSetText(_ lunar: LunarSnapshot) -> String {
        var parts: [String] = []
        if let rise = lunar.moonrise { parts.append("Rise \(formatTime(rise))") }
        if let set = lunar.moonset { parts.append("Set \(formatTime(set))") }
        if parts.isEmpty {
            return String(format: "El %.0f°", lunar.elevationDegrees)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func timetableRow(_ title: String, _ date: Date?, azimuth: Double? = nil, extra: String? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            if let azimuth {
                Text("\(Int(azimuth.rounded()))° \(SolarLunarCalculator.cardinalDirection(for: azimuth))")
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            } else if let extra {
                Text(extra)
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(date.map { formatTime($0) } ?? "—")
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(date == nil ? Theme.textSecondary : Theme.accent)
        }
    }

    private func lightingColor(for quality: LightingQuality) -> Color {
        switch quality {
        case .threeQuarterFrontlit, .frontlit: return Theme.success
        case .sidelit, .blueHour: return Theme.accent
        case .threeQuarterBacklit, .overhead: return .orange
        case .backlit, .flareRisk: return Theme.danger
        case .night: return Theme.textSecondary
        }
    }
}

private struct MotorsportPinEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let pin: MotorsportPositionPin
    let sun: SolarPosition?
    let onTapMapToAim: () -> Void
    let onSave: (MotorsportPositionPin) -> Void

    @State private var name: String
    @State private var aimEnabled: Bool
    @State private var bearingDegrees: Double
    @State private var clearedTargetCoordinate = false

    init(
        pin: MotorsportPositionPin,
        sun: SolarPosition?,
        onTapMapToAim: @escaping () -> Void,
        onSave: @escaping (MotorsportPositionPin) -> Void
    ) {
        self.pin = pin
        self.sun = sun
        self.onTapMapToAim = onTapMapToAim
        self.onSave = onSave
        _name = State(initialValue: pin.name)
        _aimEnabled = State(initialValue: pin.effectiveAimBearingDegrees != nil)
        _bearingDegrees = State(initialValue: pin.effectiveAimBearingDegrees ?? 90)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Position Name") {
                    TextField("Position name", text: $name)
                }

                Section("Camera Aim Direction") {
                    Toggle("Enable Aim Bearing", isOn: $aimEnabled)
                    if aimEnabled {
                        HStack {
                            Text("Compass Bearing")
                            Spacer()
                            Text("\(Int(bearingDegrees.rounded()))° \(SolarLunarCalculator.cardinalDirection(for: bearingDegrees))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $bearingDegrees, in: 0...359, step: 1) {
                            Text("Aim Bearing")
                        } onEditingChanged: { _ in
                            clearedTargetCoordinate = true
                        }
                    }
                    Button {
                        onTapMapToAim()
                    } label: {
                        Label("Tap Map Toward Subject", systemImage: "viewfinder")
                    }
                    if pin.effectiveAimBearingDegrees != nil || aimEnabled {
                        Button("Clear Aim Direction", role: .destructive) {
                            aimEnabled = false
                            clearedTargetCoordinate = true
                        }
                    }
                }

                if let sun {
                    let assessment = SolarLunarCalculator.assessLighting(
                        sun: sun,
                        aimBearingDegrees: aimEnabled ? bearingDegrees : nil
                    )
                    Section("Lighting Preview") {
                        Text("\(assessment.quality.title) — \(assessment.headline)")
                            .font(.subheadline.weight(.semibold))
                        Text(assessment.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Edit Position")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var updated = pin
                        updated.name = name
                        if aimEnabled {
                            updated.aimBearingDegrees = bearingDegrees
                            if clearedTargetCoordinate {
                                updated.aimTargetLatitude = nil
                                updated.aimTargetLongitude = nil
                            }
                        } else {
                            updated.aimBearingDegrees = nil
                            updated.aimTargetLatitude = nil
                            updated.aimTargetLongitude = nil
                        }
                        onSave(updated)
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct MotorsportBurstCompareSelection: Identifiable {
    let id = UUID()
    let photos: [MotorsportPhoto]
}

private struct MotorsportBurstUndoState {
    let message: String
    let isPickAction: Bool
    let snapshotsByID: [String: (rating: Int, rejected: Bool)]
}

private struct MotorsportBurstAssistView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    let photos: [MotorsportBurstInput]

    @State private var groupingInterval = 1.0
    @State private var scoringProfile: BurstScoringProfile = .motorsportPanning
    @State private var groups: [MotorsportBurstGroup] = []
    @State private var isAnalyzing = false
    @State private var analysisRequest = UUID()
    @State private var regroupTask: Task<Void, Never>?
    @State private var compareSelection: MotorsportBurstCompareSelection?
    @State private var pendingRejectGroup: (index: Int, group: MotorsportBurstGroup)?
    @State private var activePickPlan: BurstPickPlan?
    @State private var plannedWinnerStars = 5
    @State private var plannedRejectNonWinners = false
    @State private var undoState: MotorsportBurstUndoState?

    var body: some View {
        let photoByID = Dictionary(library.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let undoState {
                        HStack(spacing: 10) {
                            Image(systemName: undoState.isPickAction ? "star.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(undoState.isPickAction ? Theme.accent : Theme.danger)
                            Text(undoState.message)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Button("Undo") {
                                revertUndo(undoState)
                            }
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Group consecutive frames by capture-time gap.")
                            .font(.system(size: 13, weight: .medium, design: .rounded))

                        Picker("Scoring Profile", selection: $scoringProfile) {
                            ForEach(BurstScoringProfile.allCases) { profile in
                                Text(profile.shortLabel).tag(profile)
                            }
                        }
                        .pickerStyle(.segmented)

                        Text(scoringProfile.description)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)

                        Slider(value: $groupingInterval, in: 0.2...5, step: 0.1)
                        HStack {
                            Text("Grouping interval")
                            Spacer()
                            Text("\(groupingInterval, specifier: "%.1f") sec")
                                .monospacedDigit()
                        }
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        Text("On-device Vision locates the subject or face and measures subject-versus-background sharpness. Rankings are advisory.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(14)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))

                    if isAnalyzing {
                        HStack(spacing: 10) {
                            ProgressView().tint(Theme.accent)
                            Text("Analyzing previews with Vision…")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                    } else if groups.isEmpty {
                        ContentUnavailableView("No bursts found",
                                               systemImage: "square.stack.3d.up",
                                               description: Text("Try a wider interval or review a session with closer-together frames."))
                    } else {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(groups.count) burst\(groups.count == 1 ? "" : "s") detected")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text("Profile: \(scoringProfile.label)")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Button {
                                plannedRejectNonWinners = false
                                activePickPlan = MotorsportBurstGroup.batchPickPlan(
                                    groups: groups,
                                    profile: scoringProfile,
                                    winnerStarRating: plannedWinnerStars,
                                    rejectNonWinners: false
                                )
                            } label: {
                                Label("Apply All Picks", systemImage: "star.leadinghalf.filled")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                        }
                        .padding(12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))

                        ForEach(groups.indices, id: \.self) { index in
                            let group = groups[index]
                            let burstPhotos = matchedPhotos(for: group)
                            let nonWinners = nonWinnerIDs(in: group)

                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("Burst \(index + 1)")
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    Spacer()
                                    Text("\(group.photos.count) frames")
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                if let suggested = group.suggestedPhoto {
                                    HStack(spacing: 6) {
                                        Label("Suggested keeper: \(suggested.input.url.lastPathComponent)",
                                              systemImage: "sparkles")
                                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                                            .foregroundStyle(Theme.accent)
                                            .lineLimit(1)
                                        if suggested.isAdvisorySoft {
                                            Text("Soft")
                                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(.orange.opacity(0.16), in: Capsule())
                                        }
                                    }
                                } else {
                                    Text("No frame could be ranked from its preview.")
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(alignment: .top, spacing: 8) {
                                        ForEach(group.photos) { photo in
                                            let catalogPhoto = photoByID[photo.id]
                                            MotorsportBurstScoreTile(
                                                photo: photo,
                                                rating: catalogPhoto?.metadata.rating ?? 0,
                                                rejected: catalogPhoto?.metadata.rejected ?? false,
                                                showPanningMetric: scoringProfile == .motorsportPanning
                                            )
                                        }
                                    }
                                }
                                if group.unscoredCount > 0 {
                                    Text("\(group.unscoredCount) preview\(group.unscoredCount == 1 ? "" : "s") could not be analyzed.")
                                        .font(.system(size: 10, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }

                                if !burstPhotos.isEmpty {
                                    HStack(spacing: 8) {
                                        if burstPhotos.count >= 2 {
                                            let targets = Array(burstPhotos.prefix(4))
                                            Button {
                                                compareSelection = MotorsportBurstCompareSelection(photos: targets)
                                            } label: {
                                                Label(burstPhotos.count > 4 ? "Compare Top 4" : "Compare All (\(burstPhotos.count))",
                                                      systemImage: targets.count >= 4 ? "square.grid.2x2" : "rectangle.split.2x1")
                                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                            }
                                            .buttonStyle(SecondaryButtonStyle())
                                        }

                                        if group.suggestedPhoto != nil {
                                            Button {
                                                plannedRejectNonWinners = false
                                                activePickPlan = group.pickPlan(
                                                    profile: scoringProfile,
                                                    winnerStarRating: plannedWinnerStars,
                                                    rejectNonWinners: false
                                                )
                                            } label: {
                                                Label("Apply Pick", systemImage: "star.fill")
                                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                                    .foregroundStyle(Theme.accent)
                                                    .padding(.vertical, 10)
                                                    .padding(.horizontal, 12)
                                                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                                            }
                                            .buttonStyle(.plain)
                                        }

                                        if !nonWinners.isEmpty {
                                            Button(role: .destructive) {
                                                pendingRejectGroup = (index, group)
                                            } label: {
                                                Label("Reject (\(nonWinners.count))", systemImage: "xmark.circle")
                                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                                    .foregroundStyle(Theme.danger)
                                                    .padding(.vertical, 10)
                                                    .padding(.horizontal, 12)
                                                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding()
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Burst Assist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $compareSelection) { selection in
                MotorsportComparisonView(photos: selection.photos)
            }
            .sheet(item: $activePickPlan) { plan in
                applyPicksSheet(plan: plan)
            }
            .alert(
                "Reject \(pendingRejectGroup.map { nonWinnerIDs(in: $0.group).count } ?? 0) non-winning frames?",
                isPresented: Binding(
                    get: { pendingRejectGroup != nil },
                    set: { if !$0 { pendingRejectGroup = nil } }
                )
            ) {
                Button("Reject Non-Winners", role: .destructive) {
                    if let target = pendingRejectGroup {
                        rejectRest(in: target.group, burstNumber: target.index + 1)
                    }
                    pendingRejectGroup = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingRejectGroup = nil
                }
            } message: {
                if let target = pendingRejectGroup {
                    let topName = target.group.suggestedPhoto?.input.url.lastPathComponent ?? "Rank #1"
                    Text("\(topName) stays kept in Burst \(target.index + 1). You can Undo immediately after.")
                }
            }
        }
        .task { await analyze() }
        .onChange(of: groupingInterval) { _, _ in
            scheduleAnalyze()
        }
        .onChange(of: scoringProfile) { _, _ in
            scheduleAnalyze()
        }
    }

    private func scheduleAnalyze() {
        analysisRequest = UUID()
        regroupTask?.cancel()
        regroupTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await analyze()
        }
    }

    private func applyPicksSheet(plan: BurstPickPlan) -> some View {
        NavigationStack {
            Form {
                Section("Selection Summary") {
                    LabeledContent("Scoring profile", value: plan.profile.label)
                    LabeledContent("Bursts covered", value: "\(plan.burstCount)")
                    LabeledContent("Top picks to star", value: "\(plan.winnerCount)")
                    LabeledContent("Non-winning frames", value: "\(plan.nonWinnerCount)")
                }

                Section("Winner Rating") {
                    Picker("Assign rating to winners", selection: $plannedWinnerStars) {
                        Text("4 ★ Keep").tag(4)
                        Text("5 ★ Top Pick").tag(5)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Toggle("Also reject non-winning frames", isOn: $plannedRejectNonWinners)
                    Text(plannedRejectNonWinners
                         ? "Non-winning frames (including linked RAW/companion pairs) will be flagged Rejected. You can Undo immediately after."
                         : "Recommended: leave off to keep all frames intact while starring only the top pick in each burst.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } header: {
                    Text("Non-Winners")
                }
            }
            .navigationTitle("Confirm Auto-Picks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { activePickPlan = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        applyPickPlan(
                            plan,
                            winnerStars: plannedWinnerStars,
                            rejectNonWinners: plannedRejectNonWinners
                        )
                        activePickPlan = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func matchedPhotos(for group: MotorsportBurstGroup) -> [MotorsportPhoto] {
        let byID = Dictionary(library.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return group.photos.compactMap { byID[$0.id] }
    }

    private func nonWinnerIDs(in group: MotorsportBurstGroup) -> [String] {
        let topID = group.suggestedPhoto?.id ?? group.photos.first?.id
        return group.photos.map(\.id).filter { $0 != topID }
    }

    private func applyPickPlan(_ plan: BurstPickPlan, winnerStars: Int, rejectNonWinners: Bool) {
        let winnerSet = Set(plan.winnerIDs)
        let rejectedSet = rejectNonWinners ? Set(plan.nonWinnerIDs).subtracting(winnerSet) : Set<String>()
        let allIDs = winnerSet.union(rejectedSet)
        guard !allIDs.isEmpty else { return }

        var snapshots: [String: (rating: Int, rejected: Bool)] = [:]
        for photo in library.photos where allIDs.contains(photo.id) {
            snapshots[photo.id] = (rating: photo.metadata.rating, rejected: photo.metadata.rejected)
        }

        do {
            try library.applyBurstDecision(
                winnerIDs: winnerSet,
                winnerRating: winnerStars,
                rejectedIDs: rejectedSet
            )
            let rejectSuffix = !rejectedSet.isEmpty
                ? " & rejected \(rejectedSet.count) other\(rejectedSet.count == 1 ? "" : "s")"
                : ""
            undoState = MotorsportBurstUndoState(
                message: "Applied \(winnerStars)★ to \(winnerSet.count) pick\(winnerSet.count == 1 ? "" : "s")\(rejectSuffix).",
                isPickAction: true,
                snapshotsByID: snapshots
            )
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    private func rejectRest(in group: MotorsportBurstGroup, burstNumber: Int) {
        let ids = Set(nonWinnerIDs(in: group))
        guard !ids.isEmpty else { return }
        var snapshots: [String: (rating: Int, rejected: Bool)] = [:]
        for photo in library.photos where ids.contains(photo.id) {
            snapshots[photo.id] = (rating: photo.metadata.rating, rejected: photo.metadata.rejected)
        }
        do {
            try library.setRejected(true, for: ids)
            undoState = MotorsportBurstUndoState(
                message: "Rejected \(ids.count) frame\(ids.count == 1 ? "" : "s") in Burst \(burstNumber).",
                isPickAction: false,
                snapshotsByID: snapshots
            )
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    private func revertUndo(_ state: MotorsportBurstUndoState) {
        do {
            try library.restoreBurstSnapshots(state.snapshotsByID)
            undoState = nil
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    private func analyze() async {
        let request = UUID()
        analysisRequest = request
        isAnalyzing = true
        let result = await MotorsportBurstAnalyzer.analyze(
            photos,
            groupingInterval: groupingInterval,
            profile: scoringProfile
        )
        guard analysisRequest == request else { return }
        groups = result
        isAnalyzing = false
    }
}

private struct MotorsportBurstScoreTile: View {
    let photo: MotorsportBurstPhotoScore
    let rating: Int
    let rejected: Bool
    let showPanningMetric: Bool
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Rectangle()
                            .fill(Theme.surfaceRaised)
                            .overlay(Image(systemName: "photo").foregroundStyle(Theme.textSecondary))
                    }
                }
                .frame(width: 112, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack {
                    HStack {
                        if let kind = photo.subjectTargetKind {
                            Label(kind.badgeLabel, systemImage: kind.symbolName)
                                .font(.system(size: 8, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.65), in: Capsule())
                        }
                        Spacer()
                        if rejected {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.danger)
                                .padding(3)
                                .background(.black.opacity(0.65), in: Circle())
                        } else if rating > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 8))
                                Text("\(rating)")
                                    .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                            }
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.65), in: Capsule())
                        }
                    }
                    Spacer()
                    if photo.isAdvisorySoft {
                        HStack {
                            Text("Soft")
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.75), in: Capsule())
                            Spacer()
                        }
                    }
                }
                .padding(4)
            }
            .frame(width: 112, height: 78)

            if let rank = photo.rank {
                Text(rank == 1 ? "Top suggestion" : "Rank \(rank)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(rank == 1 ? Theme.accent : Theme.textSecondary)
            } else {
                Text("Unranked")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(photo.input.url.lastPathComponent)
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(width: 112, alignment: .leading)
            if let sharpness = photo.sharpness, let exposure = photo.exposureQuality {
                Text("Sharp \(Int((sharpness * 100).rounded())) · Clear \(Int((exposure * 100).rounded()))")
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            if showPanningMetric, let panningSignal = photo.panningSignal {
                Text("Pan cue \(Int((panningSignal * 100).rounded()))%")
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .task(id: photo.id) {
            let loaded = await ThumbnailDiskCache.shared.loadAsync(url: photo.input.url, maxPixel: 180)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

private struct MotorsportClockCalibrationView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    let photos: [MotorsportPhoto]

    @State private var offsetDrafts: [String: String]
    @State private var errorText: String?

    init(photos: [MotorsportPhoto], storedOffsets: [String: Int]) {
        self.photos = photos
        let initialOffsets = Dictionary(photos.map {
            ($0.camera.id, String(storedOffsets[$0.camera.id] ?? 0))
        },
                                        uniquingKeysWith: { first, _ in first })
        _offsetDrafts = State(initialValue: initialOffsets)
    }

    private var cameras: [MotorsportCameraIdentity] {
        Dictionary(grouping: photos, by: \.camera.id)
            .compactMap { $0.value.first?.camera }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Enter how many seconds to add to this camera's EXIF capture time when matching photos to the event GPX track. Positive values move the time later. Original photos and EXIF are never changed.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                Section("Sony GPS and camera time") {
                    Text("PhotoForge cannot pair with Sony cameras directly. For supported newer bodies, Creators' App can share your phone's GPS location and automatically correct the camera clock. Some older bodies use Imaging Edge Mobile.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    if let creatorsAppURL = URL(string: "https://apps.apple.com/us/app/sony-creators-app/id1616622856") {
                        Link(destination: creatorsAppURL) {
                            Label("Open Creators' App in the App Store", systemImage: "arrow.up.right.square")
                        }
                    }
                    if let creatorsSetupURL = URL(string: "https://www.sony.com/electronics/support/articles/00345864") {
                        Link(destination: creatorsSetupURL) {
                            Label("Creators' App GPS/time setup", systemImage: "location")
                        }
                    }
                    if let imagingEdgeSetupURL = URL(string: "https://support.d-imaging.sony.co.jp/app/iemobile/en/instruction/2_3_location_ios.php") {
                        Link(destination: imagingEdgeSetupURL) {
                            Label("Imaging Edge Mobile setup (older models)", systemImage: "arrow.up.right.square")
                        }
                    }
                    Text("Enable Location Information Link and Auto Time Correction in Sony's app and on the camera. Background location permission may be needed while the phone is locked.")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                if cameras.isEmpty {
                    ContentUnavailableView("No camera data in this session",
                                           systemImage: "camera",
                                           description: Text("Import photos with EXIF camera details before calibrating a camera clock."))
                }
                ForEach(cameras) { camera in
                    Section(camera.displayName) {
                        if camera.id == "unknown-camera" {
                            Text("These photos do not include a camera make/model in EXIF. They share one fallback offset for this event.")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        } else if !camera.hasBodySerial {
                            Text("No body serial was found in EXIF; cameras of this same make and model share this event offset.")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        HStack {
                            TextField("Offset in seconds", text: offsetBinding(for: camera.id))
                                .keyboardType(.numbersAndPunctuation)
                                .textFieldStyle(.roundedBorder)
                            Button("Save") {
                                saveOffset(for: camera.id)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Text("Current: \(formattedOffset(library.clockOffset(for: camera.id)))")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        if library.trackPoints.isEmpty {
                            Text("Import a GPX track for this event to preview the corrected match.")
                                .font(.system(size: 10, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        } else if GPXTrackStore.timestampedPointCount(in: library.trackPoints) == 0 {
                            Text("This GPX has no timestamps. The route can display on the map, but camera-clock matching is unavailable.")
                                .font(.system(size: 10, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        } else if photosForCamera(camera.id).isEmpty {
                            Text("No EXIF capture timestamps are available for this camera in the selected session.")
                                .font(.system(size: 10, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        } else {
                            ForEach(photosForCamera(camera.id).prefix(3)) { photo in
                                Text(gpxMatchSummary(for: photo, cameraID: camera.id))
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Camera Clock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .alert("Clock Calibration", isPresented: Binding(get: { errorText != nil },
                                                          set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private func offsetBinding(for cameraID: String) -> Binding<String> {
        Binding(get: { offsetDrafts[cameraID] ?? "0" },
                set: { offsetDrafts[cameraID] = $0 })
    }

    private func saveOffset(for cameraID: String) {
        guard let value = Int(offsetDrafts[cameraID] ?? "") else {
            errorText = "Enter a whole number of seconds, including a minus sign for an earlier camera clock."
            return
        }
        do {
            try library.setCameraClockOffset(value, for: cameraID)
            offsetDrafts[cameraID] = String(value)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func photosForCamera(_ cameraID: String) -> [MotorsportPhoto] {
        photos.filter { $0.camera.id == cameraID && $0.hasEXIFCaptureDate }
            .sorted { $0.captureDate < $1.captureDate }
    }

    private func gpxMatchSummary(for photo: MotorsportPhoto, cameraID: String) -> String {
        let draftOffset = Int(offsetDrafts[cameraID] ?? "")
            ?? library.clockOffset(for: cameraID)
        let correctedDate = photo.captureDate.addingTimeInterval(TimeInterval(draftOffset))
        if let match = GPXTrackStore.nearestPoint(to: correctedDate, in: library.trackPoints),
           let matchTime = match.0.time {
            return "\(photo.url.lastPathComponent): GPX match within \(Int(match.1.rounded())) sec at \(matchTime.formatted(date: .omitted, time: .standard))."
        }
        return "\(photo.url.lastPathComponent): no GPX point within 10 sec at this offset."
    }

    private func formattedOffset(_ seconds: Int) -> String {
        let sign = seconds < 0 ? "−" : "+"
        let magnitude = abs(seconds)
        let hours = magnitude / 3600
        let minutes = (magnitude % 3600) / 60
        let remainder = magnitude % 60
        return "\(sign)\(String(format: "%02d:%02d:%02d", hours, minutes, remainder))"
    }
}

private struct MotorsportSettingsDistributionRow: Identifiable {
    let value: String
    let keepers: Int
    let rejects: Int
    let other: Int

    var id: String { value }
    var total: Int { keepers + rejects + other }
}

private struct MotorsportSettingsExplorerView: View {
    @Environment(\.dismiss) private var dismiss
    let photos: [MotorsportPhoto]

    @State private var dimension = MotorsportSettingsDimension.camera

    private struct Counts {
        var keepers = 0
        var rejects = 0
        var other = 0
    }

    private var rows: [MotorsportSettingsDistributionRow] {
        var grouped: [String: Counts] = [:]
        for photo in photos {
            guard let value = dimension.value(for: photo) else { continue }
            var counts = grouped[value, default: Counts()]
            if photo.metadata.rejected {
                counts.rejects += 1
            } else if photo.metadata.rating >= 3 {
                counts.keepers += 1
            } else {
                counts.other += 1
            }
            grouped[value] = counts
        }
        return grouped.map { value, counts in
            MotorsportSettingsDistributionRow(value: value,
                                              keepers: counts.keepers,
                                              rejects: counts.rejects,
                                              other: counts.other)
        }
        .sorted {
            if $0.total != $1.total { return $0.total > $1.total }
            return $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Compare by", selection: $dimension) {
                        ForEach(MotorsportSettingsDimension.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    Text("EXIF settings from \(photos.count) photos. Keepers are rated 3 stars or higher; rejects are shown separately. Originals are never modified.")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }

                if rows.isEmpty {
                    ContentUnavailableView("No \(dimension.title.lowercased()) data",
                                           systemImage: "camera.metering.unknown",
                                           description: Text("This session's photos do not contain that setting in their EXIF metadata."))
                } else {
                    Section(dimension.title) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(row.value)
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(row.total) photos")
                                        .font(.system(size: 10, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                HStack(spacing: 12) {
                                    Label("\(row.keepers)", systemImage: "star.fill")
                                        .foregroundStyle(Theme.accent)
                                    Label("\(row.rejects)", systemImage: "xmark.circle.fill")
                                        .foregroundStyle(Theme.danger)
                                    Text("Other \(row.other)")
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .font(.system(size: 10, design: .rounded).monospacedDigit())
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Camera Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MotorsportPositionCoverageView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    let pin: MotorsportPositionPin
    let photos: [MotorsportPhoto]

    @State private var previewPhoto: MotorsportPhoto?
    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if photos.isEmpty {
                    ContentUnavailableView("No photos at this position",
                                           systemImage: "mappin.slash",
                                           description: Text("Photos count when tagged with this position or when their GPS/GPX location is within 250 meters."))
                        .padding(.top, 36)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(photos) { photo in
                            Button {
                                previewPhoto = photo
                            } label: {
                                MotorsportPositionCoverageTile(photo: photo, pinName: pin.name)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(pin.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(item: $previewPhoto) { photo in
            MotorsportSinglePhotoView(photoIDs: photos.map(\.id),
                                       initialPhotoID: photo.id,
                                       eventID: library.selectedEventID)
                .presentationDetents([.large])
        }
    }
}

private struct MotorsportPositionCoverageTile: View {
    let photo: MotorsportPhoto
    let pinName: String
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(Theme.surfaceRaised)
                        .overlay(Image(systemName: "photo").foregroundStyle(Theme.textSecondary))
                }
            }
            .frame(height: 92)
            .frame(maxWidth: .infinity)
            .clipped()
            Text(photo.url.lastPathComponent)
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Text(photo.metadata.position.caseInsensitiveCompare(pinName) == .orderedSame
                 ? "Tagged position"
                 : "GPS/GPX nearby")
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(7)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .task(id: photo.id) {
            let loaded = await ThumbnailDiskCache.shared.loadAsync(url: photo.url, maxPixel: 240)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

private struct MotorsportCarNumberSuggestionsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MotorsportLibrary
    let photos: [MotorsportPhoto]

    @State private var suggestions: [MotorsportCarNumberSuggestion] = []
    @State private var drafts: [String: String] = [:]
    @State private var isAnalyzing = true
    @State private var autoFillRosterDetails = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("On-device text recognition looks for text containing numbers. Choose a suggestion or edit it, then apply it yourself. Nothing is tagged automatically.")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    if !library.currentRoster.isEmpty {
                        Toggle("Auto-fill driver & class from entry list", isOn: $autoFillRosterDetails)
                            .font(.system(size: 13, design: .rounded))
                    }
                }
                if isAnalyzing {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.accent)
                        Text("Scanning selected photos on this device…")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else if suggestions.isEmpty {
                    ContentUnavailableView("No photos to scan",
                                           systemImage: "text.viewfinder",
                                           description: Text("Select photos in the culling view before requesting car-number suggestions."))
                } else {
                    ForEach(suggestions) { suggestion in
                        if let photo = photos.first(where: { $0.id == suggestion.photoID }) {
                            Section(photo.url.lastPathComponent) {
                                if let errorMessage = suggestion.errorMessage {
                                    Text(errorMessage)
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.danger)
                                } else if suggestion.candidates.isEmpty {
                                    Text("No likely car number was found. You can still enter one manually.")
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                } else {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack {
                                            ForEach(suggestion.candidates, id: \.self) { candidate in
                                                let rosterMatch = library.rosterEntry(forCarNumber: candidate)
                                                let chipLabel = rosterMatch.flatMap {
                                                    $0.driver.isEmpty ? nil : "\(candidate) · \($0.driver)"
                                                } ?? candidate
                                                if rosterMatch != nil {
                                                    Button(chipLabel) {
                                                        drafts[suggestion.photoID] = candidate
                                                    }
                                                    .buttonStyle(.borderedProminent)
                                                    .tint(Theme.accent)
                                                } else {
                                                    Button(chipLabel) {
                                                        drafts[suggestion.photoID] = candidate
                                                    }
                                                    .buttonStyle(.bordered)
                                                }
                                            }
                                        }
                                    }
                                }
                                TextField("Confirm car number", text: numberBinding(for: suggestion, photo: photo))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                if let matchedEntry = library.rosterEntry(
                                    forCarNumber: drafts[suggestion.photoID] ?? photo.metadata.carNumber
                                ), !matchedEntry.displaySummary.isEmpty {
                                    Text("Entry list match: \(matchedEntry.displaySummary)")
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.accent)
                                }
                                Button {
                                    apply(suggestion)
                                } label: {
                                    Label("Apply Confirmed Number", systemImage: "tag")
                                }
                                .disabled((drafts[suggestion.photoID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Car Number Suggestions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await analyze() }
    }

    private func numberBinding(for suggestion: MotorsportCarNumberSuggestion,
                               photo: MotorsportPhoto) -> Binding<String> {
        Binding(get: {
            drafts[suggestion.photoID] ?? photo.metadata.carNumber
        }, set: {
            drafts[suggestion.photoID] = $0
        })
    }

    private func analyze() async {
        let inputs = photos.map { MotorsportCarNumberInput(photoID: $0.id, url: $0.url) }
        let result = await MotorsportCarNumberRecognizer.suggest(for: inputs)
        suggestions = result
        for suggestion in result where drafts[suggestion.photoID] == nil {
            let existingNumber = photos.first(where: { $0.id == suggestion.photoID })?.metadata.carNumber
            let rosterPreferred = suggestion.candidates.first {
                library.rosterEntry(forCarNumber: $0) != nil
            }
            drafts[suggestion.photoID] = existingNumber?.isEmpty == false
                ? existingNumber
                : (rosterPreferred ?? suggestion.candidates.first ?? "")
        }
        isAnalyzing = false
    }

    private func apply(_ suggestion: MotorsportCarNumberSuggestion) {
        let number = (drafts[suggestion.photoID] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedEntry = autoFillRosterDetails ? library.rosterEntry(forCarNumber: number) : nil
        let tags = MotorsportPhotoMetadata(
            driver: matchedEntry?.driver ?? "",
            carNumber: number,
            carClass: matchedEntry?.carClass ?? ""
        )
        do {
            try library.applyTags(tags,
                                  to: [suggestion.photoID],
                                  preservingEmptyFields: true)
            if let matchedEntry, !matchedEntry.driver.isEmpty {
                library.statusMessage = "Saved #\(number) · \(matchedEntry.driver)."
            } else {
                library.statusMessage = "Saved car number \(number)."
            }
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }
}

private struct MotorsportPreviewTile: View {
    let photo: MotorsportPhoto
    var showHistogram: Bool = false
    var showClipping: Bool = false
    var showFocusPeaking: Bool = false
    var showFocusLoupe: Bool = false
    var loupeMode: FocusLoupeMode? = nil

    @ObservedObject private var cullingPrefs = PhotoCullingPreferences.shared
    @State private var image: UIImage?
    @State private var isLoading = true
    @State private var analysis: PhotoAnalysisResult?
    @State private var focusResult: PhotoFocusSharpnessResult?
    @State private var sharpnessField: FocusSharpnessField?
    @State private var panCheckResult: PanCheckEvaluation?
    @State private var loupePoint = CGPoint(x: 0.5, y: 0.5)
    @State private var loupePatch: UIImage?
    @State private var isAnalyzing = false
    @State private var analysisTask: Task<Void, Never>?
    @State private var focusTask: Task<Void, Never>?

    private var effectiveLoupeMode: FocusLoupeMode? {
        loupeMode ?? (showFocusLoupe ? .standard : nil)
    }

    private var isLoupeActive: Bool {
        effectiveLoupeMode != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(photo.url.lastPathComponent)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if effectiveLoupeMode == .panCheck, let panCheckResult {
                    PanCheckHeaderPill(evaluation: panCheckResult)
                } else if let focusResult {
                    let tier = focusResult.qualityTier
                    let color: Color = switch tier {
                    case .sharp: Theme.success
                    case .acceptable: .orange
                    case .soft: Theme.danger
                    }
                    HStack(spacing: 3) {
                        Image(systemName: focusResult.targetSource.symbol)
                            .font(.system(size: 9))
                        Text("\(tier.title) \(Int(focusResult.sharpnessScore.rounded()))")
                            .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    .foregroundStyle(color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(color.opacity(0.14), in: Capsule())
                }
                if isAnalyzing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.accent)
                }
            }
            Group {
                if let image {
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
                        .overlay {
                            GeometryReader { geo in
                                Color.clear
                                    .contentShape(Rectangle())
                                    .gesture(
                                        DragGesture(minimumDistance: 0)
                                            .onChanged { value in
                                                guard isLoupeActive, geo.size.width > 4, geo.size.height > 4 else { return }
                                                let minEdge = effectiveLoupeMode == .panCheck ? 0.04 : 0.08
                                                let maxEdge = 1.0 - minEdge
                                                let nx = min(maxEdge, max(minEdge, value.location.x / geo.size.width))
                                                let ny = min(maxEdge, max(minEdge, value.location.y / geo.size.height))
                                                loupePoint = CGPoint(x: nx, y: ny)
                                                refreshLoupePatch()
                                                if effectiveLoupeMode == .panCheck {
                                                    refreshPanCheckEvaluation()
                                                }
                                            }
                                    )
                                    .allowsHitTesting(isLoupeActive)

                                if effectiveLoupeMode == .panCheck {
                                    PanCheckReticleBox(
                                        normalizedPoint: loupePoint,
                                        regionSize: cullingPrefs.panCheckRegionSize,
                                        containerRect: CGRect(origin: .zero, size: geo.size),
                                        verdict: panCheckResult?.verdict
                                    )
                                } else if effectiveLoupeMode == .standard {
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
                        .overlay(alignment: .topTrailing) {
                            if let loupePatch {
                                if effectiveLoupeMode == .panCheck {
                                    PanCheckLoupeCard(
                                        loupePatch: loupePatch,
                                        evaluation: panCheckResult,
                                        loupeSize: 100,
                                        compact: false,
                                        regionSizeBinding: $cullingPrefs.panCheckRegionSize
                                    )
                                    .padding(8)
                                } else if effectiveLoupeMode == .standard {
                                    ZStack {
                                        Image(uiImage: loupePatch)
                                            .resizable()
                                            .interpolation(.none)
                                            .frame(width: 100, height: 100)
                                        Circle()
                                            .strokeBorder(.white.opacity(0.7), lineWidth: 1)
                                            .frame(width: 14, height: 14)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Theme.accent, lineWidth: 1.5)
                                    )
                                    .padding(8)
                                    .allowsHitTesting(false)
                                }
                            }
                        }
                } else if isLoading {
                    ProgressView().tint(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    ContentUnavailableView("Preview unavailable",
                                           systemImage: "camera.aperture",
                                           description: Text(photo.url.pathExtension.uppercased()))
                        .frame(maxWidth: .infinity, minHeight: 180)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
            if showHistogram, let histogram = analysis?.histogram {
                RGBHistogramView(histogram: histogram, compact: true)
            }
            HStack {
                Label("\(photo.metadata.rating)", systemImage: "star.fill")
                if !photo.metadata.carNumber.isEmpty {
                    Text("#\(photo.metadata.carNumber)")
                }
                if !photo.metadata.position.isEmpty {
                    Text(photo.metadata.position)
                }
            }
            .font(.system(size: 11, design: .rounded))
            .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: photo.id) {
            analysisTask?.cancel()
            analysisTask = nil
            focusTask?.cancel()
            focusTask = nil
            isLoading = true
            analysis = nil
            focusResult = nil
            sharpnessField = nil
            panCheckResult = nil
            loupePatch = nil
            isAnalyzing = false
            let loadedImage = await ThumbnailDiskCache.shared.loadAsync(url: photo.url, maxPixel: 1600)
            guard !Task.isCancelled else { return }
            image = loadedImage
            isLoading = false
            isAnalyzing = false
            ensureAnalysisIfNeeded()
            if let loadedImage {
                let expectedID = photo.id
                focusTask = Task {
                    if let analyzed = await PhotoFocusSharpnessAnalyzer.analyzeWithField(loadedImage),
                       !Task.isCancelled,
                       photo.id == expectedID {
                        focusResult = analyzed.result
                        sharpnessField = analyzed.field
                        loupePoint = analyzed.result.normalizedFocusPoint
                        if isLoupeActive { refreshLoupePatch() }
                        if effectiveLoupeMode == .panCheck { refreshPanCheckEvaluation() }
                    }
                }
            }
        }
        .onChange(of: showHistogram) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showClipping) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showFocusPeaking) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: loupeMode) { _, _ in
            if isLoupeActive { refreshLoupePatch() }
            if effectiveLoupeMode == .panCheck { refreshPanCheckEvaluation() }
        }
        .onChange(of: showFocusLoupe) { _, _ in
            if isLoupeActive { refreshLoupePatch() }
        }
        .onChange(of: cullingPrefs.panCheckRegionSize) { _, _ in
            if effectiveLoupeMode == .panCheck { refreshPanCheckEvaluation() }
        }
        .onDisappear {
            analysisTask?.cancel()
            analysisTask = nil
            focusTask?.cancel()
            focusTask = nil
            sharpnessField = nil
            panCheckResult = nil
            isAnalyzing = false
        }
    }

    private func refreshLoupePatch() {
        guard let image else {
            loupePatch = nil
            return
        }
        loupePatch = PhotoFocusSharpnessAnalyzer.cropLoupePatch(
            from: image,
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
    private func ensureAnalysisIfNeeded() {
        guard showHistogram || showClipping || showFocusPeaking else { return }
        let needsClipping = showClipping && analysis?.clippingOverlay == nil
        let needsFocus = showFocusPeaking && analysis?.focusPeakingOverlay == nil
        if analysis != nil && !needsClipping && !needsFocus { return }
        guard let currentImage = image else { return }
        analysisTask?.cancel()
        isAnalyzing = true
        let expectedID = photo.id
        let includeClipping = showClipping
        let includeFocusPeaking = showFocusPeaking
        analysisTask = Task {
            let result = await PhotoImageAnalyzer.analyze(
                currentImage,
                includeClipping: includeClipping,
                includeFocusPeaking: includeFocusPeaking
            )
            guard !Task.isCancelled, photo.id == expectedID else { return }
            analysis = result
            isAnalyzing = false
        }
    }
}

// MARK: - Auto-Session Grouping

private struct MotorsportAutoGroupSheet: View {
    @EnvironmentObject private var library: MotorsportLibrary
    @Environment(\.dismiss) private var dismiss

    @State private var suggestions: [MotorsportLibrary.AutoSessionSuggestion] = []
    @State private var minuteGap: Double = 45
    @State private var isLoading = false
    @State private var isApplying = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var confirmingSuggestion: MotorsportLibrary.AutoSessionSuggestion?

    var body: some View {
        NavigationStack {
            List {
                if let event = library.selectedEvent {
                    Section {
                        Stepper(value: $minuteGap, in: 10...240, step: 5) {
                            HStack {
                                Text("Time-gap threshold")
                                Spacer()
                                Text("\(Int(minuteGap)) min")
                                    .foregroundStyle(Theme.accent)
                                    .font(.system(size: 13, design: .rounded).monospacedDigit())
                            }
                        }
                        .onChange(of: minuteGap) { _, _ in
                            reloadSuggestions()
                        }
                        Text("Photos whose captures are at least \(Int(minuteGap)) minutes apart start a new suggested session. Nothing is moved until you apply a suggestion.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    } header: {
                        SectionLabel(text: "Grouping")
                    } footer: {
                        Text("Scans all sessions in \(event.name) using EXIF capture times (camera clock offsets applied).")
                    }
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Scanning capture times…")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                } else if suggestions.isEmpty {
                    Section {
                        Text(statusMessage ?? "No time-gap clusters found. Try a smaller gap, or import photos into this event first.")
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Section {
                        ForEach(suggestions) { suggestion in
                            Button {
                                confirmingSuggestion = suggestion
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(suggestion.name)
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text("\(suggestion.photoCount) photo\(suggestion.photoCount == 1 ? "" : "s") · \(suggestion.start.shortString) – \(suggestion.end.shortString)")
                                        .font(.system(size: 11, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            .disabled(isApplying)
                        }
                    } header: {
                        SectionLabel(text: "\(suggestions.count) suggested session\(suggestions.count == 1 ? "" : "s")")
                    }
                }

                if let statusMessage, !suggestions.isEmpty {
                    Section {
                        Text(statusMessage)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.success)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.danger)
                    }
                }
            }
            .navigationTitle("Auto-Group Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: reloadSuggestions)
            .alert("Apply Suggestion",
                   isPresented: Binding(get: { confirmingSuggestion != nil },
                                        set: { if !$0 { confirmingSuggestion = nil } })) {
                Button("Create Session & Move \(confirmingSuggestion?.photoCount ?? 0) Photos", role: .destructive) {
                    apply(confirmingSuggestion)
                }
                Button("Cancel", role: .cancel) { confirmingSuggestion = nil }
            } message: {
                Text("A new session will be created on “\(library.selectedEvent?.name ?? "")” and the grouped photos will be moved into it. Existing backup copies are not affected.")
            }
        }
    }

    private func reloadSuggestions() {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        Task { @MainActor in
            // MotorsportLibrary is @MainActor-bound; the scan runs there too.
            do {
                suggestions = try library.autoSessionSuggestions(minuteGap: minuteGap)
            } catch {
                suggestions = []
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func apply(_ suggestion: MotorsportLibrary.AutoSessionSuggestion?) {
        guard let suggestion else { return }
        confirmingSuggestion = nil
        isApplying = true
        errorMessage = nil
        Task {
            do {
                let moved = try library.applyAutoSessionSuggestion(suggestion, minuteGap: minuteGap)
                statusMessage = "Created “\(suggestion.name)” and moved \(moved) photo\(moved == 1 ? "" : "s")."
                reloadSuggestions()
            } catch {
                errorMessage = error.localizedDescription
            }
            isApplying = false
        }
    }
}
