import SwiftUI
import UIKit

private enum ServerPhotoScope: String, CaseIterable, Identifiable, Hashable {
    case currentFolder
    case currentFolderAndSubfolders

    var id: String { rawValue }
    var title: String {
        switch self {
        case .currentFolder: return "Current folder"
        case .currentFolderAndSubfolders: return "Current folder + subfolders"
        }
    }
}

struct ServerPhotoView: View {
    let profile: ServerProfile
    let path: String

    @State private var photos: [RemoteItem] = []
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var scope: ServerPhotoScope = .currentFolder

    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 3)]

    private nonisolated static var supportedExtensions: Set<String> {
        if FeatureFlags.isVideoSupportEnabled {
            return PhotoFileFormat.allMediaExtensionsUpper
        }
        return PhotoFileFormat.allPhotoExtensionsUpper
    }

    private var filteredPhotos: [RemoteItem] {
        guard !searchText.isEmpty else { return photos }
        return photos.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.path.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var filteredStillPhotos: [RemoteItem] {
        filteredPhotos.filter { !PhotoFileFormat.isVideo($0.name) }
    }

    var body: some View {
        ScrollView {
            if filteredPhotos.isEmpty && !isLoading && errorText == nil {
                ContentUnavailableView(
                    searchText.isEmpty ? "No photos found" : "No matching photos",
                    systemImage: searchText.isEmpty ? "photo.on.rectangle.angled" : "magnifyingglass",
                    description: Text(searchText.isEmpty
                                      ? "Photos and videos in this server folder will appear here."
                                      : "Try searching by file name or folder.")
                )
                .padding(.top, 48)
            } else {
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(filteredPhotos) { photo in
                        NavigationLink {
                            if PhotoFileFormat.isVideo(photo.name) {
                                VideoReviewView(item: photo, location: .server(profile))
                            } else {
                                PhotoReviewPager(items: filteredStillPhotos,
                                                 selectedItemID: photo.id,
                                                 location: .server(profile))
                            }
                        } label: {
                            ServerPhotoThumbnail(item: photo, profile: profile)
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
                ProgressView("Loading server photos…")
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
        .refreshable { await loadPhotos(forceRefreshCache: true) }
        .navigationTitle("Photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Photo scope", selection: $scope) {
                        ForEach(ServerPhotoScope.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Photo scope")
            }
        }
        .task(id: scope) {
            await loadPhotos()
        }
    }

    @MainActor
    private func loadPhotos(forceRefreshCache: Bool = false) async {
        isLoading = true
        defer { isLoading = false }
        do {
            if forceRefreshCache {
                await RemoteThumbnailCache.shared.clearCache()
            }
            let provider = ServerStore.shared.provider(for: profile)
            try await provider.connect()

            var found: [RemoteItem] = []
            var queue: [(path: String, depth: Int)] = [(path, 0)]
            var visitedFolders = 0
            let maxDepth = scope == .currentFolderAndSubfolders ? 3 : 0
            let maxFolders = 80

            while !queue.isEmpty && visitedFolders < maxFolders {
                if Task.isCancelled { return }
                let current = queue.removeFirst()
                visitedFolders += 1
                let entries = try await provider.list(path: current.path)
                for entry in entries {
                    if entry.isDirectory {
                        if current.depth < maxDepth && !entry.name.hasPrefix(".") {
                            queue.append((entry.path, current.depth + 1))
                        }
                    } else if Self.supportedExtensions.contains(entry.extensionLabel) {
                        found.append(entry)
                    }
                }
            }

            guard !Task.isCancelled else { return }
            photos = found.sorted {
                $0.path.localizedStandardCompare($1.path) == .orderedAscending
            }
            errorText = nil
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
    }
}

private struct ServerPhotoThumbnail: View {
    let item: RemoteItem
    let profile: ServerProfile

    @State private var image: UIImage?
    @State private var didAttempt = false

    private var isRaw: Bool {
        ImportedFileStore.denoisableExtensions.contains(item.extensionLabel)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle()
                .fill(Theme.surfaceRaised)

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: PhotoFileFormat.isVideo(item.name) ? "video.fill" : (isRaw ? "camera.aperture" : "photo"))
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.textSecondary)
                    if didAttempt && item.size > 120 * 1024 * 1024 {
                        Text(item.extensionLabel)
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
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
            didAttempt = false
            image = await RemoteThumbnailCache.shared.thumbnail(for: item, on: profile, maxPixel: 360)
            didAttempt = true
        }
    }
}
