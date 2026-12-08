import SwiftUI
import UIKit

private enum DrivePhotoScope: String, CaseIterable, Identifiable, Hashable {
    case currentFolder
    case currentFolderAndSubfolders
    case rootAndSubfolders

    var id: String { rawValue }
    var title: String {
        switch self {
        case .currentFolder: return "Current folder"
        case .currentFolderAndSubfolders: return "Current folder + subfolders"
        case .rootAndSubfolders: return "Root + subfolders"
        }
    }
}

struct DrivePhotoView: View {
    let drive: ExternalDrive
    let path: String

    @State private var photos: [RemoteItem] = []
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var scope = DrivePhotoScope.rootAndSubfolders

    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 3)]

    private var scopedPhotos: [RemoteItem] {
        let currentPath = normalizedCurrentPath
        switch scope {
        case .currentFolder:
            return photos.filter { RemotePath.parent(of: $0.path) == currentPath }
        case .currentFolderAndSubfolders:
            return photos.filter {
                RemotePath.parent(of: $0.path) == currentPath || isBelow($0.path, directory: currentPath)
            }
        case .rootAndSubfolders:
            return photos
        }
    }

    private var filteredPhotos: [RemoteItem] {
        guard !searchText.isEmpty else { return scopedPhotos }
        return scopedPhotos.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.path.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var normalizedCurrentPath: String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.isEmpty ? "/" : "/" + trimmed
    }

    var body: some View {
        ScrollView {
            if filteredPhotos.isEmpty && !isLoading && errorText == nil {
                ContentUnavailableView(
                    searchText.isEmpty ? emptyTitle : "No matching photos",
                    systemImage: searchText.isEmpty ? "photo.on.rectangle.angled" : "magnifyingglass",
                    description: Text(searchText.isEmpty
                                      ? emptyDescription
                                      : "Try searching by file name or folder.")
                )
                .padding(.top, 48)
            } else {
                LazyVGrid(columns: columns, spacing: 3) {
                    let stillPhotos = filteredPhotos.filter { !PhotoFileFormat.isVideo($0.name) }
                    ForEach(filteredPhotos) { photo in
                        NavigationLink {
                            if PhotoFileFormat.isVideo(photo.name) {
                                VideoReviewView(item: photo, location: .external(drive))
                            } else {
                                PhotoReviewPager(items: stillPhotos,
                                                 selectedItemID: photo.id,
                                                 location: .external(drive))
                            }
                        } label: {
                            DrivePhotoThumbnail(item: photo, drive: drive)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
            }
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .overlay(alignment: .top) {
            if isLoading {
                ProgressView("Indexing photos…")
                    .padding(10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .overlay(alignment: .bottom) {
            if let errorText {
                Text(errorText)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.danger)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Theme.surface)
            }
        }
        .searchable(text: $searchText, prompt: "Search photos and folders")
        .refreshable { await loadPhotos(refreshIndex: true) }
        .navigationTitle("Photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Photo scope", selection: $scope) {
                        ForEach(DrivePhotoScope.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Photo scope")
            }
        }
        .task {
            await loadPhotos()
        }
    }

    private var emptyTitle: String {
        switch scope {
        case .currentFolder: return "No photos in this folder"
        case .currentFolderAndSubfolders: return "No photos in this folder or its subfolders"
        case .rootAndSubfolders: return "No photos on this drive"
        }
    }

    private var emptyDescription: String {
        scope == .rootAndSubfolders
            ? "Supported photos on the drive will appear here."
            : "Try a different photo scope or folder."
    }

    private func isBelow(_ itemPath: String, directory: String) -> Bool {
        directory == "/" ? itemPath.hasPrefix("/") : itemPath.hasPrefix(directory + "/")
    }

    @MainActor
    private func loadPhotos(refreshIndex: Bool = false) async {
        isLoading = true
        defer { isLoading = false }
        do {
            if refreshIndex {
                ExternalDriveIndex.shared.invalidate(drive)
            }
            photos = try await ExternalDriveIndex.shared.allPhotos(on: drive)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct DrivePhotoThumbnail: View {
    let item: RemoteItem
    let drive: ExternalDrive

    @State private var image: UIImage?
    @State private var errorText: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle()
                .fill(Theme.surfaceRaised)

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if errorText == nil {
                Image(systemName: PhotoFileFormat.isVideo(item.name) ? "video.fill" : "photo")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if PhotoFileFormat.isVideo(item.name) {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "video.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(Capsule().fill(Color.black.opacity(0.65)))
                            .padding(5)
                    }
                    Spacer()
                }
            }

            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                .frame(height: 52)
            Text(item.name)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.bottom, 5)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityLabel(item.name)
        .accessibilityHint(RemotePath.parent(of: item.path))
        .task(id: item.path) {
            await loadThumbnail()
        }
    }

    @MainActor
    private func loadThumbnail() async {
        do {
            _ = try ExternalDriveStore.shared.beginAccess(drive)
            defer { ExternalDriveStore.shared.endAccess(drive) }
            let url = try LocalStore.localURL(path: item.path, in: .external(drive))
            let image = try await Task.detached(priority: .utility) {
                guard let thumbnail = Thumbnails.load(url: url, maxPixel: 360) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return thumbnail
            }.value
            guard !Task.isCancelled else { return }
            self.image = image
            errorText = nil
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
    }
}
