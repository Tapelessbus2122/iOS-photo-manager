import SwiftUI
import UIKit

struct AndroidPreviewHubView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: AndroidPreviewHubModel
    @ObservedObject private var refresher: AndroidPreviewAutoRefreshController
    @ObservedObject private var annotations = PhotoAnnotationObserver.shared
    @ObservedObject private var jobs = JobManager.shared
    @ObservedObject private var health = ShootHealthMonitor.shared
    @State private var editingSelection = false

    init(
        profile: ServerProfile,
        provider: RemoteProvider? = nil,
        refresher: AndroidPreviewAutoRefreshController = .shared
    ) {
        _model = StateObject(wrappedValue: AndroidPreviewHubModel(
            profile: profile,
            provider: provider,
            refresher: refresher
        ))
        self.refresher = refresher
    }

    private var revision: String {
        refresher.catalog(for: model.profile)?.revision ?? ""
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.filteredEntries.isEmpty {
                    ContentUnavailableView {
                        Label("No Android previews", systemImage: "photo.on.rectangle.angled")
                    } description: {
                        Text(model.searchText.isEmpty
                             ? "Enable preview generation in the Android companion and start its FTP server. Pull to refresh, or use Import New Photos… for the existing full-file workflow."
                             : "No previews match your search.")
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 4)], spacing: 4) {
                            ForEach(model.filteredEntries) { entry in
                                if editingSelection {
                                    Button {
                                        model.toggleSelection(for: entry)
                                    } label: {
                                        AndroidPreviewThumbnail(
                                            entry: entry,
                                            model: model,
                                            revision: revision,
                                            selected: model.selection.contains(entry.id)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    NavigationLink {
                                        AndroidPreviewReviewView(model: model, selectedID: entry.id)
                                    } label: {
                                        AndroidPreviewThumbnail(
                                            entry: entry,
                                            model: model,
                                            revision: revision,
                                            selected: false
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Android Previews")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.searchText, prompt: "Search original photos")
            .refreshable { await model.refresh() }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    HStack {
                        Label(healthTitle(health.snapshot(for: model.profile.id).state), systemImage: "heart.text.square")
                            .font(.caption.weight(.semibold))
                        Text("\(model.downloadedOriginalCount) originals in Inbox")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Shoot Health") {
                            AppNavigationState.shared.showJobsCenter = true
                        }
                        .font(.caption.weight(.semibold))
                    }
                    if model.isImporting {
                        ProgressView(value: (Double(model.completedImports) + model.importProgress) / Double(max(1, model.importTotal)))
                        Text("Originals \(model.completedImports) of \(model.importTotal)")
                            .font(.caption)
                    }
                    if model.receiptNeedsRetry {
                        Button("Retry Receipt Sync") {
                            Task { await model.retryReceiptSync() }
                        }
                        .font(.caption.weight(.semibold))
                        .disabled(model.isImporting)
                    }
                    if let statusText = model.statusText {
                        Text(statusText)
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let error = model.refreshError {
                        Text("\(error) Showing the last valid catalog when available.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let updated = model.lastUpdated {
                        Label("Catalog updated \(updated.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        Button(editingSelection ? "Done" : "Select") {
                            editingSelection.toggle()
                            if !editingSelection { model.selection.removeAll() }
                        }
                        Spacer()
                        if editingSelection {
                            Button("Download \(model.selection.count) Selected") {
                                Task { await model.downloadSelected() }
                            }
                            .disabled(model.selection.isEmpty || model.isImporting)
                        } else {
                            Button("Download \(model.keeperEntries.count) Keepers") {
                                Task { await model.downloadKeepers() }
                            }
                            .disabled(model.keeperEntries.isEmpty || model.isImporting)
                        }
                    }
                    .font(.callout.weight(.semibold))
                }
                .padding()
                .background(.regularMaterial)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        if model.isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(model.isRefreshing || model.isImporting)
                    .accessibilityLabel("Refresh previews")
                }
            }
            .task { await model.start() }
            .onReceive(refresher.$catalogs) { catalogs in
                model.apply(catalog: catalogs[model.profile.id])
            }
            .alert("Original download", isPresented: Binding(
                get: { model.summary != nil },
                set: { if !$0 { model.dismissSummary() } }
            )) {
                if model.summary?.receiptError != nil {
                    Button("Retry Receipt Sync") {
                        Task { await model.retryReceiptSync() }
                    }
                    .disabled(model.isImporting)
                }
                Button("OK", role: .cancel) { model.dismissSummary() }
            } message: {
                if let summary = model.summary {
                    Text(summaryText(summary))
                }
            }
        }
    }

    private func healthTitle(_ state: ShootHealthState) -> String {
        switch state {
        case .disabled: return "Health disabled"
        case .backgrounded: return "Health paused"
        case .idle: return "Health idle"
        case .checking: return "Checking Android"
        case .healthy: return "Android healthy"
        case .retryScheduled: return "Retry scheduled"
        case .needsAttention: return "Needs attention"
        case .recovering: return "Recovering"
        }
    }

    private func summaryText(_ summary: PhotoBridgeImportSummary) -> String {
        var parts = ["Downloaded \(summary.importedCount) original\(summary.importedCount == 1 ? "" : "s") to Inbox."]
        if !summary.failures.isEmpty {
            parts.append("\(summary.failures.count) issue\(summary.failures.count == 1 ? "" : "s"): \(summary.failures.prefix(2).joined(separator: "; "))")
        }
        if summary.receiptSynced {
            parts.append("Android receipt published.")
        } else if let receiptError = summary.receiptError {
            parts.append("Receipt sync failed: \(receiptError). Local imports are preserved. Use Retry Receipt Sync to publish matching receipts when Android is available.")
        }
        return parts.joined(separator: "\n\n")
    }
}

private struct AndroidPreviewThumbnail: View {
    let entry: AndroidPreviewEntry
    let model: AndroidPreviewHubModel
    let revision: String
    let selected: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            AndroidPreviewImage(
                derivative: entry.thumbnail,
                profile: model.profile,
                revision: revision,
                unavailableSymbol: entry.status == .processing ? "clock" : "photo"
            )
            .aspectRatio(1, contentMode: .fit)
            .clipped()

            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white, Theme.accent)
                    .padding(6)
            } else {
                VStack {
                    HStack {
                        if model.annotation(for: entry).rejected {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.red)
                        } else if model.annotation(for: entry).rating > 0 {
                            Label("\(model.annotation(for: entry).rating)", systemImage: "star.fill")
                                .foregroundStyle(.yellow)
                        }
                        Spacer()
                        if model.isImported(entry) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        }
                    }
                    .font(.caption)
                    .padding(6)
                    Spacer()
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.original.name)
                    .lineLimit(1)
                if entry.status == .unavailable {
                    Text("Original only")
                } else if entry.status == .processing {
                    Text("Preparing preview")
                }
            }
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.55))
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contextMenu {
            Button("Download Original") {
                Task { await model.downloadOriginal(entry) }
            }
            ForEach(1...5, id: \.self) { rating in
                Button("\(rating) star\(rating == 1 ? "" : "s")") {
                    model.setRating(rating, for: entry)
                }
            }
            Button(model.annotation(for: entry).rejected ? "Unreject" : "Reject") {
                model.toggleRejected(for: entry)
            }
        }
        .accessibilityLabel(entry.original.name)
    }
}

struct AndroidPreviewReviewView: View {
    let model: AndroidPreviewHubModel
    @State private var selectedID: String
    @ObservedObject private var annotations = PhotoAnnotationObserver.shared

    init(model: AndroidPreviewHubModel, selectedID: String) {
        self.model = model
        _selectedID = State(initialValue: selectedID)
    }

    private var revision: String {
        AndroidPreviewAutoRefreshController.shared.catalog(for: model.profile)?.revision ?? ""
    }

    private var currentEntry: AndroidPreviewEntry? {
        model.filteredEntries.first { $0.id == selectedID }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $selectedID) {
                ForEach(model.filteredEntries) { entry in
                    AndroidPreviewImage(
                        derivative: entry.review,
                        profile: model.profile,
                        revision: revision,
                        unavailableSymbol: "photo"
                    )
                    .tag(entry.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))
        }
        .navigationTitle(currentEntry?.original.name ?? "Preview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                if let entry = currentEntry {
                    HStack(spacing: 18) {
                        Menu {
                            ForEach(0...5, id: \.self) { rating in
                                Button(rating == 0 ? "Unrated" : "\(rating) star\(rating == 1 ? "" : "s")") {
                                    model.setRating(rating, for: entry)
                                }
                            }
                        } label: {
                            Label("\(model.annotation(for: entry).rating)★", systemImage: "star")
                        }
                        Button {
                            model.toggleRejected(for: entry)
                        } label: {
                            Image(systemName: model.annotation(for: entry).rejected ? "xmark.circle.fill" : "xmark.circle")
                        }
                        Button {
                            Task { await model.downloadOriginal(entry) }
                        } label: {
                            Label("Original", systemImage: "square.and.arrow.down")
                        }
                        .disabled(model.isImporting)
                    }
                }
            }
        }
    }
}

private struct AndroidPreviewImage: View {
    let derivative: AndroidPreviewDerivative?
    let profile: ServerProfile
    let revision: String
    let unavailableSymbol: String

    @State private var image: UIImage?
    @State private var attempted = false

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.surfaceRaised)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if attempted {
                Image(systemName: unavailableSymbol)
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: "\(derivative?.id ?? "none")|\(revision)") {
            attempted = false
            image = nil
            if let derivative {
                image = await AndroidPreviewCache.shared.image(
                    for: derivative,
                    profile: profile,
                    revision: revision
                )
            }
            attempted = true
        }
    }
}
