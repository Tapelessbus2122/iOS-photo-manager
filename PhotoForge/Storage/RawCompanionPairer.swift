import Foundation

enum PhotoFileFormat {
    static let rawExtensions: Set<String> = [
        "ARW", "CR2", "CR3", "DNG", "NEF", "ORF", "RAF", "RW2"
    ]

    static let companionExtensions: Set<String> = [
        "JPG", "JPEG", "HEIF", "HEIC", "HIF"
    ]

    static let otherImageExtensions: Set<String> = [
        "TIF", "TIFF", "PNG"
    ]

    static let allPhotoExtensionsUpper: Set<String> = rawExtensions
        .union(companionExtensions)
        .union(otherImageExtensions)

    static let allPhotoExtensionsLower: Set<String> = Set(allPhotoExtensionsUpper.map { $0.lowercased() })

    private nonisolated static func lastPathComponent(of filename: String) -> Substring {
        var slice = filename[...]
        while slice.count > 1 && slice.last == "/" {
            slice.removeLast()
        }
        if let slash = slice.lastIndex(of: "/") {
            return slice[slice.index(after: slash)...]
        }
        return slice
    }

    nonisolated static func extensionUpper(of filename: String) -> String {
        let component = lastPathComponent(of: filename)
        guard let dot = component.lastIndex(of: "."),
              dot > component.startIndex else {
            return ""
        }
        let afterDot = component.index(after: dot)
        guard afterDot < component.endIndex else { return "" }
        return component[afterDot...].uppercased()
    }

    nonisolated static func stem(of filename: String) -> String {
        let component = lastPathComponent(of: filename)
        guard let dot = component.lastIndex(of: "."),
              dot > component.startIndex,
              component.index(after: dot) < component.endIndex else {
            return String(component)
        }
        return String(component[..<dot])
    }

    nonisolated static func isRAW(_ filename: String) -> Bool {
        rawExtensions.contains(extensionUpper(of: filename))
    }

    nonisolated static func isCompanion(_ filename: String) -> Bool {
        companionExtensions.contains(extensionUpper(of: filename))
    }

    nonisolated static func isPhoto(_ filename: String) -> Bool {
        allPhotoExtensionsUpper.contains(extensionUpper(of: filename))
    }

    nonisolated static func isSidecar(_ filename: String) -> Bool {
        extensionUpper(of: filename) == "XMP"
    }

    nonisolated static func companionLabel(for companionFilenames: [String]) -> String? {
        guard !companionFilenames.isEmpty else { return nil }
        if companionFilenames.count == 1 {
            let ext = extensionUpper(of: companionFilenames[0])
            let shortExt = ext == "JPEG" ? "JPG" : ext
            return "RAW+\(shortExt)"
        }
        return "RAW+\(companionFilenames.count)"
    }
}

@MainActor
final class PhotoPairingPreferences: ObservableObject {
    static let shared = PhotoPairingPreferences()
    static let groupPairsDefaultsKey = "photoforge.groupRawCompanionPairs"

    private let defaults: UserDefaults

    /// Defaults to `false` (OFF), and persists user changes across launches.
    @Published var groupRawCompanionPairs: Bool {
        didSet {
            defaults.set(groupRawCompanionPairs, forKey: Self.groupPairsDefaultsKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.groupRawCompanionPairs = defaults.bool(forKey: Self.groupPairsDefaultsKey)
    }
}

struct PairedPhotoGroup<Item: Identifiable>: Identifiable {
    let primary: Item
    let companions: [Item]
    let badgeText: String?

    var id: Item.ID { primary.id }

    var allItems: [Item] { [primary] + companions }
    var hasPairedCompanions: Bool { !companions.isEmpty }
}

private struct PhotoPairBucketKey: Hashable {
    let folder: String
    let stem: String
}

enum RawCompanionPairer {
    static func group<Item: Identifiable>(
        _ items: [Item],
        enabled: Bool,
        folderPath: (Item) -> String,
        filename: (Item) -> String,
        isDirectory: (Item) -> Bool
    ) -> [PairedPhotoGroup<Item>] {
        guard enabled else {
            return items.map { PairedPhotoGroup(primary: $0, companions: [], badgeText: nil) }
        }

        var rawItemsByKey: [PhotoPairBucketKey: [Item]] = [:]
        var companionItemsByKey: [PhotoPairBucketKey: [Item]] = [:]

        for item in items where !isDirectory(item) {
            let name = filename(item)
            let key = PhotoPairBucketKey(
                folder: folderPath(item).lowercased(),
                stem: PhotoFileFormat.stem(of: name).lowercased()
            )
            if PhotoFileFormat.isRAW(name) {
                rawItemsByKey[key, default: []].append(item)
            } else if PhotoFileFormat.isCompanion(name) {
                companionItemsByKey[key, default: []].append(item)
            }
        }

        var emittedKeys = Set<PhotoPairBucketKey>()
        var result: [PairedPhotoGroup<Item>] = []

        for item in items {
            guard !isDirectory(item) else {
                result.append(PairedPhotoGroup(primary: item, companions: [], badgeText: nil))
                continue
            }
            let name = filename(item)
            guard PhotoFileFormat.isRAW(name) || PhotoFileFormat.isCompanion(name) else {
                result.append(PairedPhotoGroup(primary: item, companions: [], badgeText: nil))
                continue
            }

            let key = PhotoPairBucketKey(
                folder: folderPath(item).lowercased(),
                stem: PhotoFileFormat.stem(of: name).lowercased()
            )
            let raws = rawItemsByKey[key] ?? []
            let comps = companionItemsByKey[key] ?? []

            guard let primaryRAW = raws.first, !comps.isEmpty else {
                result.append(PairedPhotoGroup(primary: item, companions: [], badgeText: nil))
                continue
            }

            guard emittedKeys.insert(key).inserted else {
                continue
            }

            let secondaryItems = Array(raws.dropFirst()) + comps
            let badge = PhotoFileFormat.companionLabel(for: comps.map(filename))
            result.append(PairedPhotoGroup(primary: primaryRAW, companions: secondaryItems, badgeText: badge))
        }

        return result
    }

    static func siblingItems<Item: Identifiable>(
        for targets: [Item],
        in allItems: [Item],
        enabled: Bool,
        folderPath: (Item) -> String,
        filename: (Item) -> String,
        isDirectory: (Item) -> Bool
    ) -> [Item] {
        guard enabled else { return targets }

        var siblingsByKey: [PhotoPairBucketKey: [Item]] = [:]
        var hasRawByKey = Set<PhotoPairBucketKey>()
        var hasCompanionByKey = Set<PhotoPairBucketKey>()

        for item in allItems where !isDirectory(item) {
            let name = filename(item)
            guard PhotoFileFormat.isRAW(name) || PhotoFileFormat.isCompanion(name) else { continue }
            let key = PhotoPairBucketKey(
                folder: folderPath(item).lowercased(),
                stem: PhotoFileFormat.stem(of: name).lowercased()
            )
            siblingsByKey[key, default: []].append(item)
            if PhotoFileFormat.isRAW(name) {
                hasRawByKey.insert(key)
            } else if PhotoFileFormat.isCompanion(name) {
                hasCompanionByKey.insert(key)
            }
        }

        var seenIDs = Set<Item.ID>()
        var expanded: [Item] = []

        func appendIfNew(_ item: Item) {
            if seenIDs.insert(item.id).inserted {
                expanded.append(item)
            }
        }

        for target in targets {
            guard !isDirectory(target) else {
                appendIfNew(target)
                continue
            }
            let name = filename(target)
            let key = PhotoPairBucketKey(
                folder: folderPath(target).lowercased(),
                stem: PhotoFileFormat.stem(of: name).lowercased()
            )
            if hasRawByKey.contains(key),
               hasCompanionByKey.contains(key),
               let group = siblingsByKey[key] {
                for sibling in group {
                    appendIfNew(sibling)
                }
            } else {
                appendIfNew(target)
            }
        }

        return expanded
    }
}

// MARK: - Safe Reject & Pair Cleanup Planner

enum PhotoCleanupMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case rejectedPhotos = "Rejected"
    case orphanSidecars = "Orphan XMP"
    case companionKeepRawOnly = "Keep RAW Only"

    var id: String { rawValue }

    var summaryDescription: String {
        switch self {
        case .rejectedPhotos:
            return "Deletes photos flagged as rejected (including paired files in Motorsport or Browser)."
        case .orphanSidecars:
            return "Removes .xmp sidecar files whose photo is no longer in the same folder."
        case .companionKeepRawOnly:
            return "Deletes companion JPEG / HEIF / HEIC / HIF files only when a matching RAW exists in the same folder."
        }
    }
}

struct CleanupFileEntry: Identifiable, Hashable, Sendable {
    let url: URL
    let folderPath: String
    let sizeBytes: Int64
    let isRejected: Bool

    var id: String { url.path }
}

struct CleanupCandidate: Identifiable, Hashable, Sendable {
    let url: URL
    let filename: String
    let sizeBytes: Int64
    let reason: String

    var id: String { url.path }
}

struct CleanupPlan: Hashable, Sendable {
    let mode: PhotoCleanupMode
    let candidates: [CleanupCandidate]

    var totalBytes: Int64 {
        candidates.reduce(0) { $0 + $1.sizeBytes }
    }

    var fileCount: Int {
        candidates.count
    }
}

enum PhotoCleanupPlanner {
    static func buildPlan(mode: PhotoCleanupMode, entries: [CleanupFileEntry]) -> CleanupPlan {
        let photoKeys = Set(
            entries.compactMap { entry -> PhotoPairBucketKey? in
                let name = entry.url.lastPathComponent
                guard PhotoFileFormat.isPhoto(name) else { return nil }
                return PhotoPairBucketKey(
                    folder: entry.folderPath.lowercased(),
                    stem: PhotoFileFormat.stem(of: name).lowercased()
                )
            }
        )

        let rawKeys = Set(
            entries.compactMap { entry -> PhotoPairBucketKey? in
                let name = entry.url.lastPathComponent
                guard PhotoFileFormat.isRAW(name) else { return nil }
                return PhotoPairBucketKey(
                    folder: entry.folderPath.lowercased(),
                    stem: PhotoFileFormat.stem(of: name).lowercased()
                )
            }
        )

        var candidates: [CleanupCandidate] = []
        switch mode {
        case .rejectedPhotos:
            for entry in entries {
                let name = entry.url.lastPathComponent
                if entry.isRejected && PhotoFileFormat.isPhoto(name) {
                    candidates.append(CleanupCandidate(
                        url: entry.url,
                        filename: name,
                        sizeBytes: max(0, entry.sizeBytes),
                        reason: "Marked rejected"
                    ))
                }
            }

        case .orphanSidecars:
            for entry in entries {
                let name = entry.url.lastPathComponent
                guard PhotoFileFormat.isSidecar(name) else { continue }
                let key = PhotoPairBucketKey(
                    folder: entry.folderPath.lowercased(),
                    stem: PhotoFileFormat.stem(of: name).lowercased()
                )
                if !photoKeys.contains(key) {
                    candidates.append(CleanupCandidate(
                        url: entry.url,
                        filename: name,
                        sizeBytes: max(0, entry.sizeBytes),
                        reason: "Orphan .xmp without matching photo"
                    ))
                }
            }

        case .companionKeepRawOnly:
            for entry in entries {
                let name = entry.url.lastPathComponent
                guard PhotoFileFormat.isCompanion(name) else { continue }
                let key = PhotoPairBucketKey(
                    folder: entry.folderPath.lowercased(),
                    stem: PhotoFileFormat.stem(of: name).lowercased()
                )
                if rawKeys.contains(key) {
                    candidates.append(CleanupCandidate(
                        url: entry.url,
                        filename: name,
                        sizeBytes: max(0, entry.sizeBytes),
                        reason: "Companion \(PhotoFileFormat.extensionUpper(of: name)) with matching RAW"
                    ))
                }
            }
        }

        let sorted = candidates.sorted {
            $0.filename.localizedStandardCompare($1.filename) == .orderedAscending
        }
        return CleanupPlan(mode: mode, candidates: sorted)
    }
}
