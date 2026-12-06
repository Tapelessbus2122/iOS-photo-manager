import Foundation

enum EntryCoverageStatus: String, CaseIterable, Identifiable, Hashable, Sendable {
    case covered
    case needsKeeper
    case missing
    case withdrawn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .covered: return "Covered (4★+)"
        case .needsKeeper: return "Needs Keeper"
        case .missing: return "Missing"
        case .withdrawn: return "DNS / Withdrawn"
        }
    }
}

struct EntryCarCoverage: Identifiable, Hashable, Sendable {
    let entry: MotorsportRosterEntry
    let photoCount: Int
    let keeperCount: Int
    let bestRating: Int

    var id: UUID { entry.id }

    var status: EntryCoverageStatus {
        if entry.isWithdrawn {
            return .withdrawn
        }
        if photoCount == 0 {
            return .missing
        }
        if keeperCount == 0 {
            return .needsKeeper
        }
        return .covered
    }
}

struct EventCoverageSummary: Hashable, Sendable {
    let entries: [EntryCarCoverage]
    let unrosteredCarNumbers: [String]

    var activeEntries: [EntryCarCoverage] {
        entries.filter { !$0.entry.isWithdrawn }
    }

    var coveredCount: Int {
        activeEntries.filter { $0.status == .covered }.count
    }

    var needsKeeperCount: Int {
        activeEntries.filter { $0.status == .needsKeeper }.count
    }

    var missingCount: Int {
        activeEntries.filter { $0.status == .missing }.count
    }

    var withdrawnCount: Int {
        entries.filter { $0.status == .withdrawn }.count
    }

    var photographedActiveCount: Int {
        activeEntries.filter { $0.photoCount > 0 }.count
    }

    var coverageFraction: Double {
        guard !activeEntries.isEmpty else { return 0 }
        return Double(photographedActiveCount) / Double(activeEntries.count)
    }

    var keeperCoverageFraction: Double {
        guard !activeEntries.isEmpty else { return 0 }
        return Double(coveredCount) / Double(activeEntries.count)
    }

    var classes: [String] {
        Array(Set(entries.map(\.entry.carClass).filter { !$0.isEmpty }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

enum MotorsportAnalyticsScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case currentSession = "Session"
    case currentEvent = "Event"
    case allEvents = "All Events"

    var id: String { rawValue }
}

struct GearAnalyticsPhotoSample: Hashable, Sendable {
    let cameraName: String
    let lensName: String
    let focalLengthMM: Double?
    let rating: Int
    let rejected: Bool

    var isKeeper: Bool {
        !rejected && rating >= 4
    }
}

struct GearUsageBucket: Identifiable, Hashable, Sendable {
    let label: String
    let totalShots: Int
    let keeperShots: Int
    let matchedLockerItemName: String?

    var id: String { label }

    var keeperRate: Double {
        guard totalShots > 0 else { return 0 }
        return Double(keeperShots) / Double(totalShots)
    }
}

struct MotorsportGearAnalytics: Hashable, Sendable {
    let totalPhotos: Int
    let cameras: [GearUsageBucket]
    let lenses: [GearUsageBucket]
    let focalLengthRanges: [GearUsageBucket]
}

enum MotorsportAnalyticsEngine {
    static let focalLengthBucketOrder: [String] = [
        "< 24mm",
        "24–50mm",
        "51–100mm",
        "101–200mm",
        "201–400mm",
        "> 400mm",
        "Unknown"
    ]

    static func computeEntryCoverage(
        roster: [MotorsportRosterEntry],
        annotations: [MotorsportPhotoMetadata]
    ) -> EventCoverageSummary {
        var countsByEntryID: [UUID: (photos: Int, keepers: Int, best: Int)] = [:]
        var unrosteredByKey: [String: String] = [:]

        for meta in annotations where !meta.rejected {
            let cleanCar = MotorsportRosterEntry.cleanDisplayCarNumber(meta.carNumber)
            guard !cleanCar.isEmpty else { continue }

            if let matched = MotorsportEntryListParser.lookup(carNumber: cleanCar, in: roster) {
                var stats = countsByEntryID[matched.id] ?? (0, 0, 0)
                stats.photos += 1
                if meta.rating >= 4 {
                    stats.keepers += 1
                }
                if meta.rating > stats.best {
                    stats.best = meta.rating
                }
                countsByEntryID[matched.id] = stats
            } else {
                let normalized = MotorsportRosterEntry.normalizeCarNumber(cleanCar)
                if unrosteredByKey[normalized] == nil {
                    unrosteredByKey[normalized] = cleanCar
                }
            }
        }

        let coverages = roster.map { entry in
            let stats = countsByEntryID[entry.id] ?? (0, 0, 0)
            return EntryCarCoverage(
                entry: entry,
                photoCount: stats.photos,
                keeperCount: stats.keepers,
                bestRating: stats.best
            )
        }

        let unrostered = unrosteredByKey.values.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }

        return EventCoverageSummary(entries: coverages, unrosteredCarNumbers: unrostered)
    }

    static func focalLengthBucketLabel(for mm: Double?) -> String {
        guard let mm, mm > 0 else { return "Unknown" }
        if mm < 24 { return "< 24mm" }
        if mm <= 50 { return "24–50mm" }
        if mm <= 100 { return "51–100mm" }
        if mm <= 200 { return "101–200mm" }
        if mm <= 400 { return "201–400mm" }
        return "> 400mm"
    }

    static func computeGearAnalytics(
        samples: [GearAnalyticsPhotoSample],
        lockerItems: [GearItem]
    ) -> MotorsportGearAnalytics {
        let cameraLockerItems = lockerItems.filter { $0.category == .cameraBody }
        let lensLockerItems = lockerItems.filter { $0.category == .lens }

        var cameraCounts: [String: (total: Int, keepers: Int)] = [:]
        var lensCounts: [String: (total: Int, keepers: Int)] = [:]
        var focalCounts: [String: (total: Int, keepers: Int)] = [:]

        for sample in samples {
            let camLabel = normalizedCameraLabel(sample.cameraName)
            var camStat = cameraCounts[camLabel] ?? (0, 0)
            camStat.total += 1
            if sample.isKeeper { camStat.keepers += 1 }
            cameraCounts[camLabel] = camStat

            let trimmedLens = sample.lensName.trimmingCharacters(in: .whitespacesAndNewlines)
            let lensLabel = trimmedLens.isEmpty ? "Unknown Lens" : trimmedLens
            var lensStat = lensCounts[lensLabel] ?? (0, 0)
            lensStat.total += 1
            if sample.isKeeper { lensStat.keepers += 1 }
            lensCounts[lensLabel] = lensStat

            let focalLabel = focalLengthBucketLabel(for: sample.focalLengthMM)
            var focalStat = focalCounts[focalLabel] ?? (0, 0)
            focalStat.total += 1
            if sample.isKeeper { focalStat.keepers += 1 }
            focalCounts[focalLabel] = focalStat
        }

        let cameras = cameraCounts.map { label, stat in
            GearUsageBucket(
                label: label,
                totalShots: stat.total,
                keeperShots: stat.keepers,
                matchedLockerItemName: label == "Unknown Camera"
                    ? nil
                    : matchingLockerItemName(for: label, in: cameraLockerItems)
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalShots != rhs.totalShots { return lhs.totalShots > rhs.totalShots }
            return lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }

        let lenses = lensCounts.map { label, stat in
            GearUsageBucket(
                label: label,
                totalShots: stat.total,
                keeperShots: stat.keepers,
                matchedLockerItemName: label == "Unknown Lens"
                    ? nil
                    : matchingLockerItemName(for: label, in: lensLockerItems)
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalShots != rhs.totalShots { return lhs.totalShots > rhs.totalShots }
            return lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }

        let focalRanges = focalLengthBucketOrder.compactMap { bucket -> GearUsageBucket? in
            guard let stat = focalCounts[bucket], stat.total > 0 else { return nil }
            return GearUsageBucket(
                label: bucket,
                totalShots: stat.total,
                keeperShots: stat.keepers,
                matchedLockerItemName: nil
            )
        }

        return MotorsportGearAnalytics(
            totalPhotos: samples.count,
            cameras: cameras,
            lenses: lenses,
            focalLengthRanges: focalRanges
        )
    }

    private static func normalizedCameraLabel(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" · camera body", " · model only"] {
            if trimmed.hasSuffix(suffix) {
                trimmed = String(trimmed.dropLast(suffix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if trimmed.isEmpty || trimmed.localizedCaseInsensitiveContains("unknown camera") {
            return "Unknown Camera"
        }
        return trimmed
    }

    static func matchingLockerItemName(for exifName: String, in items: [GearItem]) -> String? {
        let query = normalizeTokenString(exifName)
        guard !query.isEmpty else { return nil }

        // Check normalized alphanumeric equivalence or focal/model token overlap
        for item in items {
            let candidate = normalizeTokenString(item.name)
            let combinedCandidate = normalizeTokenString("\(item.brand) \(item.name)")
            if candidate == query || combinedCandidate == query {
                return item.name
            }
            if query.contains(candidate) && candidate.count >= 4 {
                return item.name
            }
            if candidate.contains(query) && query.count >= 4 {
                return item.name
            }
        }

        let queryTokens = significantTokens(exifName)
        guard !queryTokens.isEmpty else { return nil }
        for item in items {
            let itemTokens = significantTokens("\(item.brand) \(item.name)")
            let intersection = queryTokens.intersection(itemTokens)
            if intersection.count >= 2 || (queryTokens.count == 1 && intersection.count == 1) {
                return item.name
            }
        }
        return nil
    }

    private static func normalizeTokenString(_ raw: String) -> String {
        let replaced = raw.lowercased()
            .replacingOccurrences(of: "α", with: "a")
            .replacingOccurrences(of: "alpha", with: "a")
            .replacingOccurrences(of: "ilce-", with: "a")
            .replacingOccurrences(of: "ilce", with: "a")
            .replacingOccurrences(of: "fe ", with: "")
        return String(replaced.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func significantTokens(_ raw: String) -> Set<String> {
        let normalized = raw.lowercased()
            .replacingOccurrences(of: "α", with: "a")
            .replacingOccurrences(of: "ilce-", with: "a")
        let rawTokens = normalized.split { !CharacterSet.alphanumerics.contains($0) }.map(String.init)
        let stopWords: Set<String> = ["sony", "fe", "e", "oss", "gm", "g", "lens", "f", "mm", "camera", "body", "with", "di", "iii"]
        return Set(rawTokens.filter { $0.count >= 2 && !stopWords.contains($0) })
    }
}
