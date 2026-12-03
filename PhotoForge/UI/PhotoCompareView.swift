import SwiftUI
import ImageIO
import UIKit

struct PhotoCompareView: View {
    let items: [RemoteItem]
    let location: StorageLocation

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 8) {
                ForEach(items) { item in
                    PhotoCompareTile(item: item, location: location)
                        .frame(width: max(0, (geometry.size.width - 8) / 2))
                }
            }
            .padding(8)
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle("Compare photos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PhotoCompareTile: View {
    let item: RemoteItem
    let location: StorageLocation

    @State private var image: UIImage?
    @State private var details: [(String, String)] = []
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    } else if errorText == nil {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        Image(systemName: "photo")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 180)
                    }
                }
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(item.name)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .textSelection(.enabled)

                ForEach(details.indices, id: \.self) { index in
                    let (key, value) = details[index]
                    VStack(alignment: .leading, spacing: 2) {
                        Text(key)
                            .foregroundStyle(Theme.textSecondary)
                        Text(value)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .font(.system(size: 10, design: .rounded))
                }

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(Theme.danger)
                }
            }
            .padding(8)
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        do {
            let url: URL
            switch location {
            case .local:
                url = try LocalStore.localURL(path: item.path, in: location)
                (image, details) = try await Self.preview(url)
            case .external(let drive):
                _ = try ExternalDriveStore.shared.beginAccess(drive)
                defer { ExternalDriveStore.shared.endAccess(drive) }
                url = try LocalStore.localURL(path: item.path, in: location)
                (image, details) = try await Self.preview(url)
            case .server(let profile):
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-compare-\(UUID().uuidString)")
                    .appendingPathExtension(item.extensionLabel.lowercased())
                defer { try? FileManager.default.removeItem(at: temporary) }
                let provider = ServerStore.shared.provider(for: profile)
                try await provider.connect()
                try await provider.download(path: item.path, to: temporary) { _ in }
                (image, details) = try await Self.preview(temporary)
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private static func preview(_ url: URL) async throws -> (UIImage, [(String, String)]) {
        try await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                    source,
                    0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1400
                    ] as CFDictionary
                  ) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            var details: [(String, String)] = []
            if let value = exif[kCGImagePropertyExifDateTimeOriginal] { details.append(("Captured", "\(value)")) }
            if let value = exif[kCGImagePropertyExifExposureTime] { details.append(("Exposure", "\(value)s")) }
            if let value = exif[kCGImagePropertyExifFNumber] { details.append(("Aperture", "f/\(value)")) }
            if let value = exif[kCGImagePropertyExifISOSpeedRatings] { details.append(("ISO", "\(value)")) }
            if let value = exif[kCGImagePropertyExifFocalLength] { details.append(("Focal length", "\(value) mm")) }
            return (UIImage(cgImage: thumbnail), details)
        }.value
    }
}
