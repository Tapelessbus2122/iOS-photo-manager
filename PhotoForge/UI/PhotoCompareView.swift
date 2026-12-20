import ImageIO
import SwiftUI
import UIKit

struct PhotoCompareView: View {
    let items: [RemoteItem]
    let location: StorageLocation
    var title: String = "Compare photos"
    var poolItems: [RemoteItem] = []
    var annotationLookup: ((RemoteItem) -> (rating: Int, rejected: Bool))? = nil
    var onApplyRating: ((RemoteItem, Int) -> Void)? = nil
    var onApplyRejected: ((RemoteItem, Bool) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var annotationObserver = PhotoAnnotationObserver.shared
    @ObservedObject private var pairingPrefs = PhotoPairingPreferences.shared
    @ObservedObject private var cullingPrefs = PhotoCullingPreferences.shared

    @State private var queueState: PhotoCompareQueueState
    @State private var sharedScale: CGFloat = 1
    @State private var sharedLastScale: CGFloat = 1
    @State private var sharedOffset: CGSize = .zero
    @State private var sharedLastOffset: CGSize = .zero
    @State private var syncZoom = true
    @State private var fullResolution = false
    @State private var showHistogram = false
    @State private var showClipping = false
    @State private var showFocusPeaking = false
    @State private var loupeMode: FocusLoupeMode? = nil
    @State private var showDetails = true
    @State private var sideBySideOverride: Bool?
    @State private var autoSideBySide = false
    @State private var resetTrigger = 0
    @State private var jumpToSubjectTrigger = 0
    @State private var sharedLoupePoint = CGPoint(x: 0.5, y: 0.5)
    @State private var hasAutoSeededLoupe = false
    @State private var pendingWinnerItem: RemoteItem?
    @State private var errorMessage: String?

    private let itemsByID: [String: RemoteItem]

    init(
        items: [RemoteItem],
        location: StorageLocation,
        title: String = "Compare photos",
        initialLayout: PhotoCompareLayoutMode? = nil,
        poolItems: [RemoteItem] = [],
        annotationLookup: ((RemoteItem) -> (rating: Int, rejected: Bool))? = nil,
        onApplyRating: ((RemoteItem, Int) -> Void)? = nil,
        onApplyRejected: ((RemoteItem, Bool) -> Void)? = nil
    ) {
        self.items = items
        self.location = location
        self.title = title
        self.poolItems = poolItems
        self.annotationLookup = annotationLookup
        self.onApplyRating = onApplyRating
        self.onApplyRejected = onApplyRejected

        var map: [String: RemoteItem] = [:]
        for item in items where map[item.id] == nil {
            map[item.id] = item
        }
        self.itemsByID = map
        _queueState = State(initialValue: PhotoCompareQueueState(
            itemIDs: items.map(\.id),
            preferredLayout: initialLayout
        ))
    }

    private var effectiveSideBySide: Bool {
        sideBySideOverride ?? autoSideBySide
    }

    private var visibleItems: [RemoteItem] {
        queueState.activeIDs.compactMap { itemsByID[$0] }
    }

    private var availableLayouts: [PhotoCompareLayoutMode] {
        let count = queueState.totalRemainingCount
        return PhotoCompareLayoutMode.allCases.filter { mode in
            mode == .twoUp || count >= mode.rawValue || mode == queueState.layoutMode
        }
    }

    var body: some View {
        let _ = annotationObserver.revision

        GeometryReader { geometry in
            let isLandscape = geometry.size.width >= geometry.size.height

            Group {
                if visibleItems.isEmpty {
                    ContentUnavailableView(
                        "No photos to compare",
                        systemImage: "rectangle.split.2x1",
                        description: Text("Select two or more photos to compare them side by side.")
                    )
                } else {
                    compareGrid(visibleItems, isLandscape: isLandscape)
                        .padding(8)
                }
            }
            .onAppear {
                autoSideBySide = isLandscape
            }
            .onChange(of: geometry.size) { _, newSize in
                autoSideBySide = newSize.width >= newSize.height
            }
        }
        .background { AppAppearanceBackground(appearance: .shared) }
        .background { keyboardShortcuts }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .navigationTitle(navigationHeaderTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if availableLayouts.count > 1 {
                    Menu {
                        ForEach(availableLayouts) { mode in
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    queueState.setLayoutMode(mode)
                                }
                            } label: {
                                Label(
                                    mode.title,
                                    systemImage: queueState.layoutMode == mode ? "checkmark" : mode.symbol
                                )
                            }
                        }
                    } label: {
                        Image(systemName: queueState.layoutMode.symbol)
                    }
                    .accessibilityLabel("Compare grid layout")
                }

                if queueState.layoutMode == .twoUp {
                    Button {
                        sideBySideOverride = !effectiveSideBySide
                    } label: {
                        Image(systemName: effectiveSideBySide ? "rectangle.split.1x2" : "rectangle.split.2x1")
                    }
                    .accessibilityLabel("Toggle split orientation")
                }

                Button {
                    loupeMode = (loupeMode == .standard ? nil : .standard)
                } label: {
                    Image(systemName: loupeMode == .standard ? "viewfinder.circle.fill" : "viewfinder.circle")
                        .foregroundStyle(loupeMode == .standard ? Theme.accent : Theme.textSecondary)
                }
                .accessibilityLabel("Toggle 100% focus loupe")

                Button {
                    triggerJumpToSubject()
                } label: {
                    Image(systemName: "scope")
                        .foregroundStyle(Theme.textPrimary)
                }
                .accessibilityLabel("Jump to subject 1:1")

                Button {
                    syncZoom.toggle()
                } label: {
                    Image(systemName: syncZoom ? "lock.fill" : "lock.open")
                        .foregroundStyle(syncZoom ? Theme.accent : Theme.textSecondary)
                }
                .accessibilityLabel(syncZoom ? "Unlock zoom and pan" : "Sync zoom and pan")

                Button {
                    fullResolution.toggle()
                    if fullResolution && sharedScale < 1.5 {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            sharedScale = 3
                            sharedLastScale = 3
                        }
                    }
                } label: {
                    Text(fullResolution ? "1:1" : "Fit")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(fullResolution ? Theme.accent : Theme.textPrimary)
                }
                .accessibilityLabel(fullResolution ? "Full resolution 1:1 enabled" : "Switch to 1:1 full resolution")

                Button {
                    showDetails.toggle()
                } label: {
                    Image(systemName: showDetails ? "info.circle.fill" : "info.circle")
                        .foregroundStyle(showDetails ? Theme.accent : Theme.textSecondary)
                }
                .accessibilityLabel("Toggle EXIF details")
            }
        }
        .confirmationDialog(
            "Pick \(pendingWinnerItem?.name ?? "photo") as Winner?",
            isPresented: Binding(
                get: { pendingWinnerItem != nil },
                set: { if !$0 { pendingWinnerItem = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let winner = pendingWinnerItem {
                let remainingLosersCount = max(0, queueState.totalRemainingCount - 1)
                if remainingLosersCount > 0 {
                    Button("Rate 4★+ & Reject Rest (\(remainingLosersCount))", role: .destructive) {
                        applyPickWinner(winner, rejectRemaining: true)
                        pendingWinnerItem = nil
                    }
                }
                Button("Rate 4★+ Only (Keep Others)") {
                    applyPickWinner(winner, rejectRemaining: false)
                    pendingWinnerItem = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingWinnerItem = nil
            }
        } message: {
            Text("Marks the selected frame at least 4★ and clears reject on it. You can undo right afterward.")
        }
        .alert(
            "Unable to save rating",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var navigationHeaderTitle: String {
        if queueState.queuedIDs.isEmpty {
            return title
        }
        return "\(title) · +\(queueState.queuedIDs.count) queued"
    }

    @ViewBuilder
    private func compareGrid(_ items: [RemoteItem], isLandscape: Bool) -> some View {
        switch items.count {
        case 1:
            pane(for: items[0], compactMode: false)
        case 2:
            if effectiveSideBySide {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        pane(for: item, compactMode: false)
                    }
                }
            } else {
                VStack(spacing: 6) {
                    ForEach(items) { item in
                        pane(for: item, compactMode: true)
                    }
                }
            }
        case 3:
            if isLandscape {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        pane(for: item, compactMode: true)
                    }
                }
            } else {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        pane(for: items[0], compactMode: true)
                        pane(for: items[1], compactMode: true)
                    }
                    pane(for: items[2], compactMode: true)
                }
            }
        default:
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    pane(for: items[0], compactMode: true)
                    if items.count > 1 {
                        pane(for: items[1], compactMode: true)
                    }
                }
                HStack(spacing: 6) {
                    if items.count > 2 {
                        pane(for: items[2], compactMode: true)
                    }
                    if items.count > 3 {
                        pane(for: items[3], compactMode: true)
                    }
                }
            }
        }
    }

    private func pane(for item: RemoteItem, compactMode: Bool) -> some View {
        let status = currentStatus(for: item)
        let canEliminateOrPick = queueState.totalRemainingCount > 1

        return PhotoComparePane(
            item: item,
            location: location,
            compactMode: compactMode,
            rating: status.rating,
            isRejected: status.rejected,
            canCutOrWin: canEliminateOrPick,
            sharedScale: $sharedScale,
            sharedLastScale: $sharedLastScale,
            sharedOffset: $sharedOffset,
            sharedLastOffset: $sharedLastOffset,
            sharedLoupePoint: $sharedLoupePoint,
            syncZoom: syncZoom,
            fullResolution: fullResolution,
            showHistogram: showHistogram,
            showClipping: showClipping,
            showFocusPeaking: showFocusPeaking,
            loupeMode: loupeMode,
            panCheckRegionSize: cullingPrefs.panCheckRegionSize,
            showDetails: showDetails,
            resetTrigger: resetTrigger,
            jumpToSubjectTrigger: jumpToSubjectTrigger,
            onFocusDetected: { point in
                if !hasAutoSeededLoupe {
                    sharedLoupePoint = point
                    hasAutoSeededLoupe = true
                }
            },
            onRate: { targetRating in
                let nextRating = status.rating == targetRating ? 0 : targetRating
                setRating(nextRating, for: item)
            },
            onCut: {
                cutItem(item, previousRejected: status.rejected)
            },
            onWinner: {
                pendingWinnerItem = item
            }
        )
        .id(item.id)
    }

    private var bottomBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                PhotoOverlayControlsBar(
                    showHistogram: $showHistogram,
                    showClipping: $showClipping,
                    showFocusPeaking: $showFocusPeaking
                )

                Button {
                    loupeMode = (loupeMode == .standard ? nil : .standard)
                } label: {
                    Label("100% Loupe", systemImage: loupeMode == .standard ? "viewfinder.circle.fill" : "viewfinder.circle")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(loupeMode == .standard ? Theme.accent : Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(loupeMode == .standard ? Theme.accentSoft : Theme.surfaceRaised)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(loupeMode == .standard ? Theme.accent.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1)
                        )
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
                        .background(
                            Capsule(style: .continuous)
                                .fill(loupeMode == .panCheck ? Theme.accentSoft : Theme.surfaceRaised)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(loupeMode == .panCheck ? Theme.accent.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                if loupeMode == .panCheck {
                    PanCheckRegionSizeControl(selection: $cullingPrefs.panCheckRegionSize, compact: false)
                }

                if let undoTitle = queueState.lastUndoTitle {
                    Button {
                        performUndo()
                    } label: {
                        Pill(text: undoTitle, tone: Theme.accent)
                    }
                    .buttonStyle(.plain)
                }

                if sharedScale > 1.05 || !syncZoom {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            sharedScale = 1
                            sharedLastScale = 1
                            sharedOffset = .zero
                            sharedLastOffset = .zero
                            resetTrigger += 1
                        }
                    } label: {
                        Pill(
                            text: sharedScale > 1.05 ? String(format: "%.1f× · Reset", sharedScale) : "Reset",
                            tone: Theme.accent
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }

    private var keyboardShortcuts: some View {
        HStack {
            Button("Loupe") { loupeMode = (loupeMode == .standard ? nil : .standard) }
                .keyboardShortcut("l", modifiers: [])
            Button("Pan Check") { loupeMode = (loupeMode == .panCheck ? nil : .panCheck) }
                .keyboardShortcut("l", modifiers: .shift)
            Button("Smaller Pan Box") { cullingPrefs.panCheckRegionSize = cullingPrefs.panCheckRegionSize.steppedSmaller }
                .keyboardShortcut("[", modifiers: [])
            Button("Larger Pan Box") { cullingPrefs.panCheckRegionSize = cullingPrefs.panCheckRegionSize.steppedLarger }
                .keyboardShortcut("]", modifiers: [])
            Button("Subject 1:1") { triggerJumpToSubject() }
                .keyboardShortcut("s", modifiers: [])
            Button("Histogram") { showHistogram.toggle() }
                .keyboardShortcut("h", modifiers: [])
            Button("Clipping") { showClipping.toggle() }
                .keyboardShortcut("c", modifiers: [])
            Button("Focus") { showFocusPeaking.toggle() }
                .keyboardShortcut("f", modifiers: [])
            if !queueState.undoStack.isEmpty {
                Button("Undo") { performUndo() }
                    .keyboardShortcut("z", modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .accessibilityHidden(true)
    }

    private func triggerJumpToSubject() {
        syncZoom = true
        fullResolution = true
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            sharedScale = 3.5
            sharedLastScale = 3.5
            jumpToSubjectTrigger += 1
        }
    }

    private func currentStatus(for item: RemoteItem) -> (rating: Int, rejected: Bool) {
        if let annotationLookup {
            return annotationLookup(item)
        }
        let ann = PhotoAnnotationStore.annotation(for: item, in: location)
        return (ann.rating, ann.rejected)
    }

    private func setRating(_ rating: Int, for item: RemoteItem) {
        if let onApplyRating {
            onApplyRating(item, rating)
            return
        }
        updateLocalAnnotation(for: item) { ann in
            ann.rating = min(5, max(0, rating))
            if rating > 0 { ann.rejected = false }
        }
    }

    private func setRejected(_ rejected: Bool, for item: RemoteItem) {
        if let onApplyRejected {
            onApplyRejected(item, rejected)
            return
        }
        updateLocalAnnotation(for: item) { ann in
            ann.rejected = rejected
        }
    }

    private func cutItem(_ item: RemoteItem, previousRejected: Bool) {
        UISelectionFeedbackGenerator().selectionChanged()
        setRejected(true, for: item)
        withAnimation(.easeInOut(duration: 0.2)) {
            _ = queueState.cut(itemID: item.id, previousRejected: previousRejected)
        }
    }

    private func applyPickWinner(_ winner: RemoteItem, rejectRemaining: Bool) {
        let winnerStatus = currentStatus(for: winner)
        var rejectedStates: [String: Bool] = [:]
        for id in (queueState.activeIDs + queueState.queuedIDs) {
            if let item = itemsByID[id] {
                rejectedStates[id] = currentStatus(for: item).rejected
            }
        }

        let result = queueState.pickWinner(
            winnerID: winner.id,
            previousWinnerRating: winnerStatus.rating,
            previousWinnerRejected: winnerStatus.rejected,
            rejectRemaining: rejectRemaining,
            currentRejectedStates: rejectedStates
        )

        setRating(result.winnerNewRating, for: winner)
        setRejected(false, for: winner)
        for loserID in result.loserIDsToReject {
            if let loser = itemsByID[loserID] {
                setRejected(true, for: loser)
            }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func performUndo() {
        guard let record = withAnimation(.easeInOut(duration: 0.2), {
            queueState.undo()
        }) else { return }

        switch record {
        case .cut(let itemID, _, let previousRejected, _):
            if let item = itemsByID[itemID] {
                setRejected(previousRejected, for: item)
            }
        case .pickWinner(let winnerID, let prevRating, let prevRejected, let losers, let rejectApplied, _, _):
            if let winner = itemsByID[winnerID] {
                setRating(prevRating, for: winner)
                setRejected(prevRejected, for: winner)
            }
            if rejectApplied {
                for loser in losers {
                    if let item = itemsByID[loser.id] {
                        setRejected(loser.previousRejected, for: item)
                    }
                }
            }
        }
    }

    private func updateLocalAnnotation(for item: RemoteItem, mutate: (inout PhotoAnnotation) -> Void) {
        var updated = PhotoAnnotationStore.annotation(for: item, in: location)
        mutate(&updated)
        let effectivePool = poolItems.isEmpty ? items : poolItems
        let siblings = RawCompanionPairer.siblingItems(
            for: [item],
            in: effectivePool,
            enabled: pairingPrefs.groupRawCompanionPairs,
            folderPath: { RemotePath.parent(of: $0.path) },
            filename: \.name,
            isDirectory: \.isDirectory
        ).filter { $0.id != item.id }

        var batch: [(item: RemoteItem, annotation: PhotoAnnotation)] = [(item: item, annotation: updated)]
        for sibling in siblings {
            var siblingAnn = PhotoAnnotationStore.annotation(for: sibling, in: location)
            mutate(&siblingAnn)
            batch.append((item: sibling, annotation: siblingAnn))
        }

        do {
            try PhotoAnnotationStore.save(batch, in: location)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct PhotoComparePane: View {
    let item: RemoteItem
    let location: StorageLocation
    let compactMode: Bool
    let rating: Int
    let isRejected: Bool
    let canCutOrWin: Bool

    @Binding var sharedScale: CGFloat
    @Binding var sharedLastScale: CGFloat
    @Binding var sharedOffset: CGSize
    @Binding var sharedLastOffset: CGSize
    @Binding var sharedLoupePoint: CGPoint

    let syncZoom: Bool
    let fullResolution: Bool
    let showHistogram: Bool
    let showClipping: Bool
    let showFocusPeaking: Bool
    let loupeMode: FocusLoupeMode?
    let panCheckRegionSize: PanCheckRegionSize
    let showDetails: Bool
    let resetTrigger: Int
    let jumpToSubjectTrigger: Int
    let onFocusDetected: (CGPoint) -> Void
    let onRate: (Int) -> Void
    let onCut: () -> Void
    let onWinner: () -> Void

    @State private var image: UIImage?
    @State private var exifSummary = ""
    @State private var errorText: String?
    @State private var isLoading = true
    @State private var cachedRemoteURL: URL?

    @State private var analysis: PhotoAnalysisResult?
    @State private var focusResult: PhotoFocusSharpnessResult?
    @State private var sharpnessField: FocusSharpnessField?
    @State private var panCheckResult: PanCheckEvaluation?
    @State private var loupePatch: UIImage?
    @State private var isAnalyzing = false
    @State private var analysisTask: Task<Void, Never>?
    @State private var focusTask: Task<Void, Never>?
    @State private var lastCanvasSize: CGSize = .zero

    @State private var localScale: CGFloat = 1
    @State private var localLastScale: CGFloat = 1
    @State private var localOffset: CGSize = .zero
    @State private var localLastOffset: CGSize = .zero
    @State private var localLoupePoint = CGPoint(x: 0.5, y: 0.5)

    private var isLoupeActive: Bool {
        loupeMode != nil
    }

    private var activeScale: CGFloat {
        syncZoom ? sharedScale : localScale
    }

    private var activeOffset: CGSize {
        syncZoom ? sharedOffset : localOffset
    }

    private var activeLoupePoint: CGPoint {
        syncZoom ? sharedLoupePoint : localLoupePoint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.name)
                    .font(.system(size: compactMode ? 10 : 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(isRejected ? Theme.danger : Theme.textPrimary)
                    .strikethrough(isRejected, color: Theme.danger)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if loupeMode == .panCheck, let panCheckResult {
                    PanCheckHeaderPill(evaluation: panCheckResult, compact: true)
                } else if let focusResult {
                    let tier = focusResult.qualityTier
                    HStack(spacing: 3) {
                        Image(systemName: focusResult.targetSource.symbol)
                            .font(.system(size: 8))
                        Text("\(tier.title) \(Int(focusResult.sharpnessScore.rounded()))")
                            .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    .foregroundStyle(sharpnessColor(tier))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(sharpnessColor(tier).opacity(0.14), in: Capsule())
                }

                if activeScale > 1.05 {
                    Text(String(format: "%.1f×", activeScale))
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
                if isAnalyzing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.accent)
                }
            }

            GeometryReader { geometry in
                let size = geometry.size
                let fittedRect = image.map { Self.aspectFitRect(imageSize: $0.size, in: size) } ?? CGRect(origin: .zero, size: size)

                ZStack {
                    Color.black.opacity(0.4)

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
                            .frame(width: size.width, height: size.height)
                            .scaleEffect(activeScale)
                            .offset(activeOffset)

                        if activeScale <= 1.05 {
                            if loupeMode == .panCheck {
                                PanCheckReticleBox(
                                    normalizedPoint: activeLoupePoint,
                                    regionSize: panCheckRegionSize,
                                    containerRect: fittedRect,
                                    verdict: panCheckResult?.verdict
                                )
                            } else if loupeMode == .standard {
                                let rx = fittedRect.minX + activeLoupePoint.x * fittedRect.width
                                let ry = fittedRect.minY + activeLoupePoint.y * fittedRect.height
                                Circle()
                                    .strokeBorder(Theme.accent, lineWidth: 1.5)
                                    .background(Circle().fill(Theme.accent.opacity(0.12)))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Image(systemName: "plus")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(Theme.accent)
                                    )
                                    .position(x: rx, y: ry)
                                    .allowsHitTesting(false)
                            }
                        }
                    } else if isLoading {
                        ProgressView().tint(Theme.accent)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(Theme.textSecondary)
                            if let errorText {
                                Text(errorText)
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(Theme.danger)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 8)
                            }
                        }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let loupePatch {
                        let loupeSize: CGFloat = compactMode ? 76 : 96
                        if loupeMode == .panCheck {
                            PanCheckLoupeCard(
                                loupePatch: loupePatch,
                                evaluation: panCheckResult,
                                loupeSize: loupeSize,
                                compact: true,
                                regionSizeBinding: nil
                            )
                            .padding(6)
                        } else if loupeMode == .standard {
                            ZStack {
                                Image(uiImage: loupePatch)
                                    .resizable()
                                    .interpolation(.none)
                                    .frame(width: loupeSize, height: loupeSize)
                                Circle()
                                    .strokeBorder(.white.opacity(0.65), lineWidth: 1)
                                    .frame(width: 14, height: 14)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Theme.accent, lineWidth: 1.5)
                            )
                            .overlay(alignment: .bottomLeading) {
                                Text("1:1")
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.65), in: Capsule())
                                    .padding(4)
                            }
                            .padding(6)
                            .allowsHitTesting(false)
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .gesture(canvasGesture(in: size, fittedRect: fittedRect))
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        toggleDoubleTapZoom()
                    }
                }
                .onAppear {
                    lastCanvasSize = size
                }
                .onChange(of: size) { _, newSize in
                    lastCanvasSize = newSize
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            cullStrip

            if showDetails && !exifSummary.isEmpty {
                Text(exifSummary)
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            if showHistogram, let histogram = analysis?.histogram {
                RGBHistogramView(histogram: histogram, compact: true)
            }
        }
        .padding(compactMode ? 6 : 8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: "\(item.id)-\(fullResolution)") {
            await load()
        }
        .onChange(of: syncZoom) { _, nowSynced in
            if !nowSynced {
                localScale = sharedScale
                localLastScale = sharedLastScale
                localOffset = sharedOffset
                localLastOffset = sharedLastOffset
                localLoupePoint = sharedLoupePoint
            }
            if loupeMode == .panCheck { refreshPanCheckEvaluation() }
        }
        .onChange(of: resetTrigger) { _, _ in
            localScale = 1
            localLastScale = 1
            localOffset = .zero
            localLastOffset = .zero
        }
        .onChange(of: jumpToSubjectTrigger) { _, _ in
            guard let image, lastCanvasSize.width > 0 else { return }
            let fitted = Self.aspectFitRect(imageSize: image.size, in: lastCanvasSize)
            let p = activeLoupePoint
            let rawOffset = CGSize(
                width: (0.5 - p.x) * fitted.width * sharedScale,
                height: (0.5 - p.y) * fitted.height * sharedScale
            )
            let clamped = clampedOffset(rawOffset, in: lastCanvasSize, scale: sharedScale)
            sharedOffset = clamped
            sharedLastOffset = clamped
        }
        .onChange(of: showHistogram) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showClipping) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: showFocusPeaking) { _, _ in ensureAnalysisIfNeeded() }
        .onChange(of: loupeMode) { _, _ in
            if isLoupeActive { refreshLoupePatch() }
            if loupeMode == .panCheck { refreshPanCheckEvaluation() }
        }
        .onChange(of: panCheckRegionSize) { _, _ in
            if loupeMode == .panCheck { refreshPanCheckEvaluation() }
        }
        .onChange(of: sharedLoupePoint) { _, _ in
            if isLoupeActive && syncZoom {
                refreshLoupePatch()
                if loupeMode == .panCheck { refreshPanCheckEvaluation() }
            }
        }
        .onChange(of: localLoupePoint) { _, _ in
            if isLoupeActive && !syncZoom {
                refreshLoupePatch()
                if loupeMode == .panCheck { refreshPanCheckEvaluation() }
            }
        }
        .onDisappear {
            analysisTask?.cancel()
            focusTask?.cancel()
            sharpnessField = nil
            panCheckResult = nil
            if let cachedRemoteURL {
                try? FileManager.default.removeItem(at: cachedRemoteURL)
                self.cachedRemoteURL = nil
            }
        }
    }

    private var cullStrip: some View {
        HStack(spacing: compactMode ? 4 : 6) {
            HStack(spacing: compactMode ? 2 : 4) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        onRate(star)
                    } label: {
                        Image(systemName: star <= rating ? "star.fill" : "star")
                            .font(.system(size: compactMode ? 11 : 13))
                            .foregroundStyle(star <= rating ? Theme.accent : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rate \(star) stars")
                }
            }

            Spacer(minLength: 2)

            if canCutOrWin {
                Button {
                    onCut()
                } label: {
                    Label(compactMode ? "Cut" : "Cut", systemImage: "xmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, compactMode ? 6 : 8)
                        .padding(.vertical, 4)
                        .background(Theme.danger.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    onWinner()
                } label: {
                    Label(compactMode ? "Win" : "Winner", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, compactMode ? 7 : 9)
                        .padding(.vertical, 4)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func canvasGesture(in size: CGSize, fittedRect: CGRect) -> some Gesture {
        let magnify = MagnificationGesture()
            .onChanged { value in
                let base = syncZoom ? sharedLastScale : localLastScale
                let nextScale = max(1, min(8, base * value))
                let currentOffset = syncZoom ? sharedOffset : localOffset
                let nextOffset = nextScale <= 1.01 ? .zero : clampedOffset(currentOffset, in: size, scale: nextScale)
                if syncZoom {
                    sharedScale = nextScale
                    sharedOffset = nextOffset
                    if nextScale <= 1.01 { sharedLastOffset = .zero }
                } else {
                    localScale = nextScale
                    localOffset = nextOffset
                    if nextScale <= 1.01 { localLastOffset = .zero }
                }
            }
            .onEnded { _ in
                if syncZoom {
                    sharedLastScale = sharedScale
                    sharedLastOffset = sharedOffset
                } else {
                    localLastScale = localScale
                    localLastOffset = localOffset
                }
            }

        let drag = DragGesture(minimumDistance: isLoupeActive ? 0 : 4)
            .onChanged { value in
                let scale = syncZoom ? sharedScale : localScale
                if isLoupeActive && scale <= 1.05, fittedRect.width > 4, fittedRect.height > 4 {
                    let minEdge = loupeMode == .panCheck ? 0.04 : 0.08
                    let maxEdge = 1.0 - minEdge
                    let nx = (value.location.x - fittedRect.minX) / fittedRect.width
                    let ny = (value.location.y - fittedRect.minY) / fittedRect.height
                    let clamped = CGPoint(x: min(maxEdge, max(minEdge, nx)), y: min(maxEdge, max(minEdge, ny)))
                    if syncZoom {
                        sharedLoupePoint = clamped
                    } else {
                        localLoupePoint = clamped
                    }
                    return
                }
                guard scale > 1.01 else { return }
                let baseOffset = syncZoom ? sharedLastOffset : localLastOffset
                let proposed = CGSize(
                    width: baseOffset.width + value.translation.width,
                    height: baseOffset.height + value.translation.height
                )
                let clamped = clampedOffset(proposed, in: size, scale: scale)
                if syncZoom {
                    sharedOffset = clamped
                } else {
                    localOffset = clamped
                }
            }
            .onEnded { _ in
                let scale = syncZoom ? sharedScale : localScale
                guard scale > 1.01 else { return }
                if syncZoom {
                    sharedLastOffset = sharedOffset
                } else {
                    localLastOffset = localOffset
                }
            }

        return magnify.simultaneously(with: drag)
    }

    private func toggleDoubleTapZoom() {
        let current = syncZoom ? sharedScale : localScale
        if current > 1.05 {
            if syncZoom {
                sharedScale = 1
                sharedLastScale = 1
                sharedOffset = .zero
                sharedLastOffset = .zero
            } else {
                localScale = 1
                localLastScale = 1
                localOffset = .zero
                localLastOffset = .zero
            }
        } else {
            if syncZoom {
                sharedScale = 3
                sharedLastScale = 3
            } else {
                localScale = 3
                localLastScale = 3
            }
        }
    }

    private func clampedOffset(_ proposed: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (size.width * (scale - 1)) / 2)
        let maxY = max(0, (size.height * (scale - 1)) / 2)
        return CGSize(
            width: max(-maxX, min(maxX, proposed.width)),
            height: max(-maxY, min(maxY, proposed.height))
        )
    }

    private func refreshLoupePatch() {
        guard let image else {
            loupePatch = nil
            return
        }
        loupePatch = PhotoFocusSharpnessAnalyzer.cropLoupePatch(
            from: image,
            normalizedCenter: activeLoupePoint,
            outputPixelSize: 180,
            magnification: fullResolution ? 1.0 : 1.5
        )
    }

    private func refreshPanCheckEvaluation() {
        panCheckResult = sharpnessField?.evaluatePanCheck(
            at: activeLoupePoint,
            regionSize: panCheckRegionSize
        )
    }

    private func sharpnessColor(_ tier: SharpnessQualityTier) -> Color {
        switch tier {
        case .sharp: return Theme.success
        case .acceptable: return .orange
        case .soft: return Theme.danger
        }
    }

    private static func aspectFitRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(
            x: (containerSize.width - width) / 2,
            y: (containerSize.height - height) / 2,
            width: width,
            height: height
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
        let includeClipping = showClipping
        let includeFocusPeaking = showFocusPeaking
        analysisTask = Task {
            let result = await PhotoImageAnalyzer.analyze(
                currentImage,
                includeClipping: includeClipping,
                includeFocusPeaking: includeFocusPeaking
            )
            guard !Task.isCancelled else { return }
            analysis = result
            isAnalyzing = false
        }
    }

    @MainActor
    private func load() async {
        analysisTask?.cancel()
        analysisTask = nil
        focusTask?.cancel()
        focusTask = nil
        sharpnessField = nil
        panCheckResult = nil
        isAnalyzing = false
        isLoading = true
        defer { isLoading = false }
        let fullRes = fullResolution
        do {
            let loaded: (UIImage, String)
            switch location {
            case .local:
                let url = try LocalStore.localURL(path: item.path, in: location)
                loaded = try await Self.preview(url, fullResolution: fullRes)
            case .external(let drive):
                _ = try ExternalDriveStore.shared.beginAccess(drive)
                defer { ExternalDriveStore.shared.endAccess(drive) }
                let url = try LocalStore.localURL(path: item.path, in: location)
                loaded = try await Self.preview(url, fullResolution: fullRes)
            case .server(let profile):
                let fileURL: URL
                if let cachedRemoteURL, FileManager.default.fileExists(atPath: cachedRemoteURL.path) {
                    fileURL = cachedRemoteURL
                } else {
                    let temporary = FileManager.default.temporaryDirectory
                        .appendingPathComponent("PhotoForge-compare-\(UUID().uuidString)")
                        .appendingPathExtension(item.extensionLabel.lowercased())
                    let provider = ServerStore.shared.provider(for: profile)
                    try await provider.connect()
                    try await provider.download(path: item.path, to: temporary) { _ in }
                    cachedRemoteURL = temporary
                    fileURL = temporary
                }
                loaded = try await Self.preview(fileURL, fullResolution: fullRes)
            }
            guard !Task.isCancelled else { return }
            image = loaded.0
            exifSummary = loaded.1
            errorText = nil
            ensureAnalysisIfNeeded()
            if isLoupeActive { refreshLoupePatch() }
            if focusResult == nil || sharpnessField == nil {
                let current = loaded.0
                focusTask?.cancel()
                focusTask = Task {
                    if let analyzed = await PhotoFocusSharpnessAnalyzer.analyzeWithField(current) {
                        guard !Task.isCancelled else { return }
                        focusResult = analyzed.result
                        sharpnessField = analyzed.field
                        localLoupePoint = analyzed.result.normalizedFocusPoint
                        onFocusDetected(analyzed.result.normalizedFocusPoint)
                        if isLoupeActive { refreshLoupePatch() }
                        if loupeMode == .panCheck { refreshPanCheckEvaluation() }
                    }
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
    }

    private static func preview(_ url: URL, fullResolution: Bool) async throws -> (UIImage, String) {
        try await Task.detached(priority: .utility) {
            let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, noCache) else {
                throw CocoaError(.fileReadCorruptFile)
            }

            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any] ?? [:]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]

            let resultImage: UIImage
            if fullResolution {
                let rawOrientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
                guard let fullCG = CGImageSourceCreateImageAtIndex(
                    source,
                    0,
                    noCache
                ) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                resultImage = UIImage(cgImage: fullCG, scale: 1, orientation: uiImageOrientation(from: rawOrientation))
            } else {
                let embeddedOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1800,
                    kCGImageSourceShouldCache: false
                ]
                var resolvedCG = CGImageSourceCreateThumbnailAtIndex(source, 0, embeddedOptions as CFDictionary)
                if let candidate = resolvedCG, max(candidate.width, candidate.height) < 1000 {
                    resolvedCG = nil
                }
                if resolvedCG == nil {
                    let fullOptions: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1800,
                        kCGImageSourceShouldCache: false
                    ]
                    resolvedCG = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOptions as CFDictionary)
                }
                guard let thumbnail = resolvedCG else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                resultImage = UIImage(cgImage: thumbnail)
            }

            var parts: [String] = []
            if let exposure = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, exposure > 0 {
                if exposure < 1 {
                    let denom = max(1, Int((1.0 / exposure).rounded()))
                    parts.append("1/\(denom)s")
                } else {
                    parts.append(String(format: "%.1fs", exposure))
                }
            }
            if let fNumber = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue, fNumber > 0 {
                parts.append(String(format: "f/%.1f", fNumber).replacingOccurrences(of: ".0", with: ""))
            }
            if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue, iso > 0 {
                parts.append("ISO \(iso)")
            }
            if let focal = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue, focal > 0 {
                parts.append("\(Int(focal.rounded()))mm")
            }

            return (resultImage, parts.joined(separator: " · "))
        }.value
    }

    nonisolated private static func uiImageOrientation(from exifOrientation: UInt32) -> UIImage.Orientation {
        switch exifOrientation {
        case 2: return .upMirrored
        case 3: return .down
        case 4: return .downMirrored
        case 5: return .leftMirrored
        case 6: return .right
        case 7: return .rightMirrored
        case 8: return .left
        default: return .up
        }
    }
}
