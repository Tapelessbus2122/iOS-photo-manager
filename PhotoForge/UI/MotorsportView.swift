import SwiftUI
import UIKit

private enum MotorsportFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case keepers = "Keepers"
    case rejects = "Rejects"
    case unrated = "Unrated"

    var id: String { rawValue }
}

private enum BackupDestinationSlot: String, Identifiable, Equatable {
    case first
    case second

    var id: String { rawValue }

    var title: String {
        self == .first ? "Backup Destination 1" : "Backup Destination 2"
    }
}

struct MotorsportView: View {
    @EnvironmentObject private var library: MotorsportLibrary
    @State private var showEventEditor = false
    @State private var showSessionEditor = false
    @State private var showImporter = false
    @State private var showMetadataEditor = false
    @State private var showRenameSheet = false
    @State private var showComparison = false
    @State private var previewPhoto: MotorsportPhoto?
    @State private var destinationSlot: BackupDestinationSlot?
    @State private var firstDestination: MotorsportBackupTarget?
    @State private var secondDestination: MotorsportBackupTarget?
    @State private var selectionMode = false
    @State private var selectedPhotoIDs = Set<String>()
    @State private var metadataPhotoIDs = Set<String>()
    @State private var filter: MotorsportFilter = .all
    @State private var searchText = ""
    @State private var gridMode = true

    private var filteredPhotos: [MotorsportPhoto] {
        library.photos.filter { photo in
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let searchable = [
                photo.url.lastPathComponent,
                photo.metadata.driver,
                photo.metadata.carNumber,
                photo.metadata.carClass,
                photo.metadata.position
            ].joined(separator: " ")
            guard query.isEmpty || searchable.localizedCaseInsensitiveContains(query) else { return false }
            switch filter {
            case .all:
                return true
            case .keepers:
                return !photo.metadata.rejected && photo.metadata.rating >= 3
            case .rejects:
                return photo.metadata.rejected
            case .unrated:
                return photo.metadata.rating == 0 && !photo.metadata.rejected
            }
        }
    }

    private var selectedPhotos: [MotorsportPhoto] {
        library.photos.filter { selectedPhotoIDs.contains($0.id) }
    }

    var body: some View {
        List {
            eventSection
            ingestSection
            cullingSection
            photoSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .refreshable {
            do {
                try library.refreshPhotos()
            } catch {
                library.errorMessage = error.localizedDescription
            }
        }
        .navigationTitle("Motorsport")
        .toolbar {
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
                    Divider()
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
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode && !selectedPhotoIDs.isEmpty {
                selectionBar
            }
        }
        .sheet(isPresented: $showImporter) {
            DocumentPicker(multiple: true, onPick: { urls in
                showImporter = false
                Task {
                    do {
                        try await library.importFiles(urls)
                    } catch {
                        library.errorMessage = error.localizedDescription
                    }
                }
            }, onCancel: { showImporter = false })
        }
        .sheet(isPresented: $showEventEditor) {
            MotorsportEventEditor { name, track, date in
                do {
                    try library.addEvent(name: name, track: track, date: date)
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showSessionEditor) {
            MotorsportSessionEditor { name in
                do {
                    try library.addSession(name: name)
                    selectedPhotoIDs.removeAll()
                } catch {
                    library.errorMessage = error.localizedDescription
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
            MotorsportComparisonView(photos: Array(selectedPhotos.prefix(2)))
        }
        .sheet(item: $previewPhoto, onDismiss: refreshPhotosAfterReview) { photo in
            MotorsportSinglePhotoView(photo: photo)
        }
        .alert("Motorsport", isPresented: Binding(get: { library.errorMessage != nil },
                                                  set: { if !$0 { library.errorMessage = nil } })) {
            Button("OK", role: .cancel) { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
    }

    private func refreshPhotosAfterReview() {
        do {
            try library.refreshPhotos()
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
                        ForEach(library.events) { event in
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
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("EVENT")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Text(library.selectedEvent?.name ?? "Choose event")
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
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("SESSION")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Text(library.selectedSession?.name ?? "Choose session")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(library.selectedEvent == nil)
                }
                if let event = library.selectedEvent {
                    Label("\(event.track.isEmpty ? "Track not set" : event.track) · \(event.date.formatted(date: .abbreviated, time: .omitted))",
                          systemImage: "location")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        } header: {
            SectionLabel(text: "Race weekend")
        } footer: {
            Text("Organize by event and session, then tag images with driver, car number, class, and trackside position.")
        }
        .disabled(library.isBackingUp)
    }

    private var ingestSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                Label("Import Photos from Files or Card", systemImage: "square.and.arrow.down")
                    .foregroundStyle(Theme.accent)
            }
            .disabled(library.selectedSession == nil || library.isBackingUp)

            HStack(spacing: 10) {
                destinationButton(.first, target: firstDestination)
                destinationButton(.second, target: secondDestination)
            }
            .disabled(library.isBackingUp)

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
                      || firstDestination == nil || secondDestination == nil || library.isBackingUp)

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
            Text("Imports are deduplicated by content hash. Backups preserve originals and are written under Motorsport / Event / Session on both selected destinations.")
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
            HStack {
                Button {
                    gridMode.toggle()
                } label: {
                    Label(gridMode ? "List View" : "Contact Sheet",
                          systemImage: gridMode ? "list.bullet" : "square.grid.2x2")
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.accent)
                Spacer()
            }
            HStack(spacing: 8) {
                Pill(text: "\(filteredPhotos.count) shown")
                if selectionMode {
                    Pill(text: "\(selectedPhotoIDs.count) selected", tone: Theme.accent)
                }
                Spacer()
                if selectionMode {
                    Button("Select Visible") {
                        selectedPhotoIDs.formUnion(filteredPhotos.map(\.id))
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                }
            }
        } header: {
            SectionLabel(text: "Cull & review")
        } footer: {
            Text("Rate keepers, flag rejects, compare two frames, and apply color labels to sort a burst quickly.")
        }
        .disabled(library.isBackingUp)
    }

    @ViewBuilder
    private var photoSection: some View {
        if library.selectedSession != nil {
            Section {
                if filteredPhotos.isEmpty {
                    ContentUnavailableView("No photos in this session",
                                           systemImage: "camera",
                                           description: Text("Import RAW or JPEG files to start reviewing."))
                        .listRowBackground(Theme.surface)
                } else if gridMode {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                        ForEach(filteredPhotos) { photo in
                            MotorsportGridTile(photo: photo,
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
                    ForEach(filteredPhotos) { photo in
                        MotorsportPhotoRow(photo: photo,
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
            .disabled(library.isBackingUp)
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
                Button {
                    perform {
                        try library.writeXMP(photoIDs: selectedPhotoIDs)
                    }
                } label: {
                    Label("Write XMP Sidecars", systemImage: "doc.badge.gearshape")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.vertical, 11)
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceRaised))
            }

            if selectedPhotoIDs.count == 2 {
                Button {
                    showComparison = true
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .foregroundStyle(Color.black.opacity(0.86))
                        .padding(.vertical, 11)
                        .padding(.horizontal, 14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial)
        .disabled(library.isBackingUp)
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
            thumbnail = await Task.detached(priority: .utility) {
                Thumbnails.load(url: photo.url, maxPixel: 240)
            }.value
        }
    }
}

private struct MotorsportPhotoRow: View {
    let photo: MotorsportPhoto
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
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .frame(width: 72, height: 64)
                .background(Theme.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                Text(photo.url.lastPathComponent)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(photo.metadata.rejected ? Theme.textSecondary : Theme.textPrimary)
                    .lineLimit(1)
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
            thumbnail = await Task.detached(priority: .utility) {
                Thumbnails.load(url: photo.url, maxPixel: 240)
            }.value
        }
    }
}

private struct MotorsportEventEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var track = ""
    @State private var date = Date()
    let onSave: (String, String, Date) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Event name", text: $name)
                TextField("Track / venue", text: $track)
                DatePicker("Date", selection: $date, displayedComponents: .date)
            }
            .navigationTitle("New Race Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        onSave(name, track, date)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct MotorsportSessionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    let onSave: (String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Session name (e.g. Practice 1, Qualifying, Race)", text: $name)
            }
            .navigationTitle("New Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        onSave(name)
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
                TextField("Driver", text: $metadata.driver)
                TextField("Car number", text: $metadata.carNumber)
                    .keyboardType(.numberPad)
                TextField("Class", text: $metadata.carClass)
                TextField("Photographer position / corner", text: $metadata.position)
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
    @Environment(\.dismiss) private var dismiss
    let photos: [MotorsportPhoto]

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                Group {
                    if geometry.size.width >= 700 {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(photos) { photo in
                                MotorsportPreviewTile(photo: photo)
                            }
                        }
                    } else {
                        VStack(spacing: 12) {
                            ForEach(photos) { photo in
                                MotorsportPreviewTile(photo: photo)
                            }
                        }
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Compare Frames")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MotorsportSinglePhotoView: View {
    @Environment(\.dismiss) private var dismiss
    let photo: MotorsportPhoto

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                MotorsportPreviewTile(photo: photo)
                NavigationLink {
                    PhotoReviewView(item: RemoteItem(name: photo.url.lastPathComponent,
                                                     path: photo.url.path,
                                                     isDirectory: false,
                                                     size: 0,
                                                     modified: nil),
                                    location: .local)
                        .navigationTitle("Capture Details")
                } label: {
                    Label("Capture details, GPS & annotations", systemImage: "info.circle")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .background(Theme.background)
            .navigationTitle("Review Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MotorsportPreviewTile: View {
    let photo: MotorsportPhoto
    @State private var image: UIImage?
    @State private var isLoading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(photo.url.lastPathComponent)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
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
            image = await Task.detached(priority: .utility) {
                Thumbnails.load(url: photo.url, maxPixel: 1600)
            }.value
            isLoading = false
        }
    }
}
