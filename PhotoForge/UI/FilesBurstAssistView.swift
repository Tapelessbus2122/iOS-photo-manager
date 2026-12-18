import ImageIO
import SwiftUI
import UIKit

private struct FilesBurstCompareSelection: Identifiable {
    let id = UUID()
    let title: String
    let items: [RemoteItem]
}

private struct FilesBurstUndoState {
    let message: String
    let isPickAction: Bool
    let snapshots: [(item: RemoteItem, previousRating: Int, previousRejected: Bool)]
}

struct FilesBurstAssistView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [RemoteItem]
    let poolItems: [RemoteItem]
    let location: StorageLocation

    @ObservedObject private var pairingPrefs = PhotoPairingPreferences.shared
    @ObservedObject private var annotationObserver = PhotoAnnotationObserver.shared

    @State private var groupingInterval = 1.0
    @State private var scoringProfile: BurstScoringProfile = .motorsportPanning
    @State private var groups: [FilesBurstGroup] = []
    @State private var isAnalyzing = false
    @State private var analysisRequest = UUID()
    @State private var regroupTask: Task<Void, Never>?
    @State private var compareSelection: FilesBurstCompareSelection?
    @State private var pendingRejectGroup: (index: Int, group: FilesBurstGroup)?
    @State private var activePickPlan: BurstPickPlan?
    @State private var plannedWinnerStars = 5
    @State private var plannedRejectNonWinners = false
    @State private var undoState: FilesBurstUndoState?
    @State private var errorMessage: String?

    var body: some View {
        let _ = annotationObserver.revision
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
                        Text("Group consecutive frames by EXIF capture interval and rank subject sharpness.")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)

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
                            .tint(Theme.accent)
                        HStack {
                            Text("Grouping interval")
                            Spacer()
                            Text("\(groupingInterval, specifier: "%.1f") sec")
                                .monospacedDigit()
                        }
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(14)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))

                    if isAnalyzing {
                        HStack(spacing: 10) {
                            ProgressView().tint(Theme.accent)
                            Text("Analyzing folder bursts with Vision…")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                    } else if groups.isEmpty {
                        ContentUnavailableView(
                            "No bursts found",
                            systemImage: "square.stack.3d.up",
                            description: Text("Try a wider grouping interval or open a folder with rapid continuous shots.")
                        )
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
                                    groups: groups.map(\.burstGroup),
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
                            burstCard(index: index, group: groups[index])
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
                NavigationStack {
                    PhotoCompareView(
                        items: selection.items,
                        location: location,
                        title: selection.title,
                        poolItems: poolItems
                    )
                }
            }
            .sheet(item: $activePickPlan) { plan in
                applyPicksSheet(plan: plan)
            }
            .alert(
                "Reject \(pendingRejectGroup?.group.nonWinnerItems.count ?? 0) non-winning frames?",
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
                    let topName = target.group.suggestedItem?.name ?? "Rank #1"
                    Text("\(topName) stays kept. Other frames in Burst \(target.index + 1) will be marked Rejected\(pairingPrefs.groupRawCompanionPairs ? " (including paired RAW/companion files)" : ""). You can Undo immediately after.")
                }
            }
            .alert(
                "Unable to update annotations",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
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

    private func burstCard(index: Int, group: FilesBurstGroup) -> some View {
        let compareTargets = Array(group.items.prefix(4))
        let compareLabel = group.items.count > 4 ? "Compare Top 4" : "Compare All (\(group.items.count))"

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Burst \(index + 1)")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("\(group.items.count) frames")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }

            if let suggested = group.suggestedItem {
                HStack(spacing: 6) {
                    Label("Suggested keeper: \(suggested.name)", systemImage: "sparkles")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                    if group.burstGroup.suggestedPhoto?.isAdvisorySoft == true {
                        Text("Soft")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.16), in: Capsule())
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(group.burstGroup.photos) { score in
                        if let item = group.items.first(where: { $0.id == score.id }) {
                            FilesBurstTile(
                                item: item,
                                score: score,
                                location: location,
                                showPanningMetric: scoringProfile == .motorsportPanning
                            )
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    compareSelection = FilesBurstCompareSelection(
                        title: "Burst \(index + 1) Compare",
                        items: compareTargets
                    )
                } label: {
                    Label(compareLabel, systemImage: compareTargets.count >= 4 ? "square.grid.2x2" : "rectangle.split.2x1")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .buttonStyle(SecondaryButtonStyle())

                if group.suggestedItem != nil {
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

                if !group.nonWinnerItems.isEmpty {
                    Button(role: .destructive) {
                        pendingRejectGroup = (index, group)
                    } label: {
                        Label("Reject (\(group.nonWinnerItems.count))", systemImage: "xmark.circle")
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
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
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
                         ? "Non-winning frames\(pairingPrefs.groupRawCompanionPairs ? " and paired RAW/companion files" : "") will be flagged Rejected. You can tap Undo immediately after."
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

    private func analyze() async {
        let request = UUID()
        analysisRequest = request
        isAnalyzing = true
        let result = await FilesBurstScanner.scan(
            items: items,
            location: location,
            groupingInterval: groupingInterval,
            profile: scoringProfile
        )
        guard analysisRequest == request else { return }
        groups = result
        isAnalyzing = false
    }

    private func expandedUniqueItems(for baseItems: [RemoteItem]) -> [RemoteItem] {
        let siblings = RawCompanionPairer.siblingItems(
            for: baseItems,
            in: poolItems,
            enabled: pairingPrefs.groupRawCompanionPairs,
            folderPath: { RemotePath.parent(of: $0.path) },
            filename: \.name,
            isDirectory: \.isDirectory
        )
        return Array(
            Dictionary((baseItems + siblings).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
        )
    }

    private func applyPickPlan(_ plan: BurstPickPlan, winnerStars: Int, rejectNonWinners: Bool) {
        let allItemsByID = Dictionary(groups.flatMap(\.items).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let baseWinners = plan.winnerIDs.compactMap { allItemsByID[$0] }
        let baseNonWinners = rejectNonWinners ? plan.nonWinnerIDs.compactMap { allItemsByID[$0] } : []

        let expandedWinners = expandedUniqueItems(for: baseWinners)
        let winnerSet = Set(expandedWinners.map(\.id))
        let expandedRejects = rejectNonWinners
            ? expandedUniqueItems(for: baseNonWinners).filter { !winnerSet.contains($0.id) }
            : []

        let allAffected = expandedWinners + expandedRejects
        guard !allAffected.isEmpty else { return }

        var snapshots: [(item: RemoteItem, previousRating: Int, previousRejected: Bool)] = []
        var updates: [(item: RemoteItem, annotation: PhotoAnnotation)] = []

        for item in allAffected {
            var current = PhotoAnnotationStore.annotation(for: item, in: location)
            snapshots.append((item, current.rating, current.rejected))
            if winnerSet.contains(item.id) {
                current.rating = winnerStars
                current.rejected = false
            } else if rejectNonWinners {
                current.rejected = true
            }
            updates.append((item: item, annotation: current))
        }

        do {
            try PhotoAnnotationStore.save(updates, in: location)
            let rejectSuffix = rejectNonWinners && !baseNonWinners.isEmpty
                ? " & rejected \(baseNonWinners.count) other\(baseNonWinners.count == 1 ? "" : "s")"
                : ""
            undoState = FilesBurstUndoState(
                message: "Applied \(winnerStars)★ to \(baseWinners.count) pick\(baseWinners.count == 1 ? "" : "s")\(rejectSuffix).",
                isPickAction: true,
                snapshots: snapshots
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rejectRest(in group: FilesBurstGroup, burstNumber: Int) {
        let baseTargets = group.nonWinnerItems
        guard !baseTargets.isEmpty else { return }
        let allTargets = expandedUniqueItems(for: baseTargets)

        var snapshots: [(item: RemoteItem, previousRating: Int, previousRejected: Bool)] = []
        var updates: [(item: RemoteItem, annotation: PhotoAnnotation)] = []
        for target in allTargets {
            var current = PhotoAnnotationStore.annotation(for: target, in: location)
            snapshots.append((target, current.rating, current.rejected))
            current.rejected = true
            updates.append((item: target, annotation: current))
        }

        do {
            try PhotoAnnotationStore.save(updates, in: location)
            undoState = FilesBurstUndoState(
                message: "Marked \(baseTargets.count) frame\(baseTargets.count == 1 ? "" : "s") Rejected in Burst \(burstNumber).",
                isPickAction: false,
                snapshots: snapshots
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func revertUndo(_ state: FilesBurstUndoState) {
        var updates: [(item: RemoteItem, annotation: PhotoAnnotation)] = []
        for entry in state.snapshots {
            var current = PhotoAnnotationStore.annotation(for: entry.item, in: location)
            current.rating = entry.previousRating
            current.rejected = entry.previousRejected
            updates.append((item: entry.item, annotation: current))
        }
        do {
            try PhotoAnnotationStore.save(updates, in: location)
            undoState = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct FilesBurstTile: View {
    let item: RemoteItem
    let score: MotorsportBurstPhotoScore
    let location: StorageLocation
    let showPanningMetric: Bool

    @State private var image: UIImage?

    var body: some View {
        let annotation = PhotoAnnotationStore.annotation(for: item, in: location)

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
                        if let kind = score.subjectTargetKind {
                            Label(kind.badgeLabel, systemImage: kind.symbolName)
                                .font(.system(size: 8, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.65), in: Capsule())
                        }
                        Spacer()
                        if annotation.rejected {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.danger)
                                .padding(3)
                                .background(.black.opacity(0.65), in: Circle())
                        } else if annotation.rating > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 8))
                                Text("\(annotation.rating)")
                                    .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                            }
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.65), in: Capsule())
                        }
                    }
                    Spacer()
                    if score.isAdvisorySoft {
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

            if let rank = score.rank {
                Text(rank == 1 ? "Top suggestion" : "Rank #\(rank)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(rank == 1 ? Theme.accent : Theme.textSecondary)
            } else {
                Text("Unranked")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }

            if let sharpness = score.sharpness {
                let panSuffix = (showPanningMetric ? score.panningSignal.map { " · Pan \(Int(($0 * 100).rounded()))%" } : nil) ?? ""
                Text("Sharp \(Int((sharpness * 100).rounded()))%\(panSuffix)")
                    .font(.system(size: 9, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            Text(item.name)
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .frame(width: 112, alignment: .leading)
        }
        .task(id: item.id) {
            await loadThumb()
        }
    }

    @MainActor
    private func loadThumb() async {
        var driveToEnd: ExternalDrive?
        if case .external(let drive) = location {
            _ = try? ExternalDriveStore.shared.beginAccess(drive)
            driveToEnd = drive
        }
        defer {
            if let driveToEnd {
                ExternalDriveStore.shared.endAccess(driveToEnd)
            }
        }
        guard let url = try? LocalStore.localURL(path: item.path, in: location) else { return }
        let thumb = await ThumbnailDiskCache.shared.loadAsync(url: url, maxPixel: 280)
        if !Task.isCancelled {
            image = thumb
        }
    }
}
