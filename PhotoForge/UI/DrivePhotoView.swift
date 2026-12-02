import SwiftUI
import UIKit

struct DrivePhotoView: View {
    let drive: ExternalDrive

    @State private var photos: [RemoteItem] = []
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var errorText: String?

    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 3)]

    private var filteredPhotos: [RemoteItem] {
        guard !searchText.isEmpty else { return photos }
        return photos.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.path.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        ScrollView {
            if filteredPhotos.isEmpty && !isLoading && errorText == nil {
                ContentUnavailableView(
                    searchText.isEmpty ? "No photos on this drive" : "No matching photos",
                    systemImage: searchText.isEmpty ? "photo.on.rectangle.angled" : "magnifyingglass",
                    description: Text(searchText.isEmpty
                                      ? "Supported photos on the drive will appear here."
                                      : "Try searching by file name or folder.")
                )
                .padding(.top, 48)
            } else {
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(filteredPhotos) { photo in
                        NavigationLink {
                            PhotoReviewView(item: photo, location: .external(drive))
                        } label: {
                            DrivePhotoThumbnail(item: photo, drive: drive)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
            }
        }
        .background(Theme.background)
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
        .task {
            await loadPhotos()
        }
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
                .aspectRatio(1, contentMode: .fit)

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .aspectRatio(1, contentMode: .fill)
                    .clipped()
            } else if errorText == nil {
                Image(systemName: "photo")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
