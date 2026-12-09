import Foundation
import Photos

enum PhotoExportTarget: Equatable {
    case filesExports
    case folder(location: StorageLocation, path: String)
    case photoLibrary
    case share

    var title: String {
        switch self {
        case .filesExports:
            return "Files → Exports"
        case .folder(let location, let path):
            if location == .local && path == LocalStore.exports.path {
                return "Files → Exports"
            }
            if location == .local {
                return path == "/" ? location.title : "\(location.title) · \(URL(fileURLWithPath: path).lastPathComponent)"
            }
            return "\(location.title) · \(path == "/" ? "Root" : path)"
        case .photoLibrary:
            return "Apple Photos"
        case .share:
            return "Share Sheet"
        }
    }
}

enum PhotoExportDelivery {
    static func deliverFile(
        at localRenderedURL: URL,
        preferredFilename: String,
        to target: PhotoExportTarget
    ) async throws -> (deliveredURL: URL?, summary: String) {
        switch target {
        case .filesExports:
            LocalStore.prepare()
            let finalURL = LocalStore.unique(LocalStore.exports.appendingPathComponent(preferredFilename))
            let partialURL = LocalStore.exports.appendingPathComponent(".\(finalURL.lastPathComponent).photoforge-partial")
            try? FileManager.default.removeItem(at: partialURL)
            do {
                try FileManager.default.copyItem(at: localRenderedURL, to: partialURL)
                try FileManager.default.moveItem(at: partialURL, to: finalURL)
            } catch {
                try? FileManager.default.removeItem(at: partialURL)
                throw error
            }
            return (finalURL, "Saved \(finalURL.lastPathComponent) to Files → Exports")

        case .folder(let location, let path):
            switch location {
            case .local:
                let folderURL = try await MainActor.run {
                    try LocalStore.localURL(path: path, in: .local)
                }
                let finalURL = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                    try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                    let finalURL = LocalStore.unique(folderURL.appendingPathComponent(preferredFilename))
                    let partialURL = folderURL.appendingPathComponent(".\(finalURL.lastPathComponent).photoforge-partial")
                    try? FileManager.default.removeItem(at: partialURL)
                    do {
                        try FileManager.default.copyItem(at: localRenderedURL, to: partialURL)
                        try FileManager.default.moveItem(at: partialURL, to: finalURL)
                    } catch {
                        try? FileManager.default.removeItem(at: partialURL)
                        throw error
                    }
                    return finalURL
                }.value
                return (finalURL, "Saved \(finalURL.lastPathComponent) to \(target.title)")

            case .external(let drive):
                let folderURL = try await MainActor.run {
                    _ = try ExternalDriveStore.shared.beginAccess(drive)
                    return try LocalStore.localURL(path: path, in: .external(drive))
                }
                do {
                    let finalURL = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                        let fm = FileManager.default
                        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
                        let finalURL = LocalStore.unique(folderURL.appendingPathComponent(preferredFilename))
                        let partialURL = folderURL.appendingPathComponent(".\(finalURL.lastPathComponent).photoforge-partial")
                        try? fm.removeItem(at: partialURL)
                        do {
                            try fm.copyItem(at: localRenderedURL, to: partialURL)
                            try fm.moveItem(at: partialURL, to: finalURL)
                        } catch {
                            try? fm.removeItem(at: partialURL)
                            throw error
                        }
                        return finalURL
                    }.value
                    await MainActor.run {
                        ExternalDriveStore.shared.endAccess(drive)
                        ExternalDriveIndex.shared.invalidate(drive)
                    }
                    return (finalURL, "Saved \(finalURL.lastPathComponent) to \(drive.name)")
                } catch {
                    await MainActor.run {
                        ExternalDriveStore.shared.endAccess(drive)
                    }
                    throw error
                }

            case .server(let profile):
                let provider = await MainActor.run { ServerStore.shared.provider(for: profile) }
                try await provider.connect()
                let existingEntries = try await provider.list(path: path)
                let existingNames = Set(existingEntries.map(\.name))
                let uniqueName = Self.uniqueFilename(preferredFilename, existingNames: existingNames)
                let finalPath = RemotePath.join(path, uniqueName)
                let partialPath = RemotePath.join(path, ".\(uniqueName).photoforge-partial")
                try? await provider.remove(path: partialPath, isDirectory: false)
                do {
                    try await provider.upload(localURL: localRenderedURL, to: partialPath) { _ in }
                    try await provider.rename(from: partialPath, to: finalPath)
                } catch {
                    try? await provider.remove(path: partialPath, isDirectory: false)
                    throw error
                }
                return (nil, "Uploaded \(uniqueName) to \(profile.displayName)")
            }

        case .photoLibrary:
            try await saveToPhotoLibrary(url: localRenderedURL)
            return (nil, "Saved \(preferredFilename) to Photos")

        case .share:
            let shareCopy = FileManager.default.temporaryDirectory
                .appendingPathComponent(preferredFilename)
            let uniqueShare = LocalStore.unique(shareCopy)
            try FileManager.default.copyItem(at: localRenderedURL, to: uniqueShare)
            return (uniqueShare, "Ready to share \(uniqueShare.lastPathComponent)")
        }
    }

    static func saveToPhotoLibrary(url: URL, albumName: String? = nil) async throws {
        let trimmedAlbum = albumName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let wantsAlbum = (trimmedAlbum?.isEmpty == false)
        let status = await PHPhotoLibrary.requestAuthorization(for: wantsAlbum ? .readWrite : .addOnly)
        guard status == .authorized || status == .limited else {
            throw RemoteError.protocolError("Photo Library permission is required to save processed images to Photos.")
        }

        var placeholderID: String?
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: url, options: nil)
                placeholderID = request.placeholderForCreatedAsset?.localIdentifier
            }) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if !success {
                    continuation.resume(throwing: RemoteError.protocolError("Could not save processed photo to library."))
                } else {
                    continuation.resume()
                }
            }
        }

        if let albumTitle = trimmedAlbum, !albumTitle.isEmpty, let assetID = placeholderID {
            let fetchOptions = PHFetchOptions()
            fetchOptions.predicate = NSPredicate(format: "title = %@", albumTitle)
            let existingAlbum = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions).firstObject
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
            if assets.count > 0 {
                try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    PHPhotoLibrary.shared().performChanges({
                        if let existingAlbum {
                            PHAssetCollectionChangeRequest(for: existingAlbum)?.addAssets(assets)
                        } else {
                            let createAlbum = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumTitle)
                            createAlbum.addAssets(assets)
                        }
                    }) { _, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume()
                        }
                    }
                }
            }
        }
    }

    static func uniqueFilename(_ preferred: String, existingNames: Set<String>) -> String {
        guard existingNames.contains(preferred) else { return preferred }
        let stem = URL(fileURLWithPath: preferred).deletingPathExtension().lastPathComponent
        let ext = URL(fileURLWithPath: preferred).pathExtension
        var counter = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem)_\(counter)" : "\(stem)_\(counter).\(ext)"
            if !existingNames.contains(candidate) { return candidate }
            counter += 1
        }
    }
}
