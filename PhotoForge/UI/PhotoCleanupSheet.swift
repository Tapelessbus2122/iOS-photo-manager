import SwiftUI

struct PhotoCleanupSheet: View {
    let title: String
    let entries: [CleanupFileEntry]
    let onDelete: (CleanupPlan) async throws -> String

    @Environment(\.dismiss) private var dismiss
    @State private var mode: PhotoCleanupMode
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    init(
        title: String = "Safe Photo Cleanup",
        entries: [CleanupFileEntry],
        initialMode: PhotoCleanupMode = .rejectedPhotos,
        onDelete: @escaping (CleanupPlan) async throws -> String
    ) {
        self.title = title
        self.entries = entries
        _mode = State(initialValue: initialMode)
        self.onDelete = onDelete
    }

    private var plan: CleanupPlan {
        PhotoCleanupPlanner.buildPlan(mode: mode, entries: entries)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "Cleanup Mode")
                            Picker("Cleanup Mode", selection: $mode) {
                                ForEach(PhotoCleanupMode.allCases) { item in
                                    Text(item.rawValue).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)

                            Text(mode.summaryDescription)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }

                    Card {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Files to Remove")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                Text("\(plan.fileCount)")
                                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(plan.fileCount > 0 ? Color.orange : Theme.textPrimary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Reclaimable Space")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                Text(plan.totalBytes.byteString)
                                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                    }

                    if let resultMessage {
                        Card {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.success)
                                Text(resultMessage)
                                    .font(.system(size: 13, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        }
                    }

                    if let errorMessage {
                        Card {
                            HStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Theme.danger)
                                Text(errorMessage)
                                    .font(.system(size: 13, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        }
                    }

                    if plan.candidates.isEmpty {
                        Card {
                            ContentUnavailableView {
                                Label("Nothing to clean up", systemImage: "sparkles")
                            } description: {
                                Text("No files matched \(mode.rawValue.lowercased()) rules in this view.")
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        Card {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionLabel(text: "Preview (\(plan.candidates.count) file\(plan.candidates.count == 1 ? "" : "s"))")
                                ForEach(plan.candidates) { candidate in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(candidate.filename)
                                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                                .foregroundStyle(Theme.textPrimary)
                                                .lineLimit(1)
                                            Text(candidate.reason)
                                                .font(.system(size: 11, design: .rounded))
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                        Spacer()
                                        Text(candidate.sizeBytes.byteString)
                                            .font(.system(size: 12, design: .rounded).monospacedDigit())
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    if candidate.id != plan.candidates.last?.id {
                                        Divider().overlay(Theme.divider)
                                    }
                                }
                            }
                        }

                        Button {
                            confirmDelete = true
                        } label: {
                            HStack {
                                if isDeleting {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "trash")
                                }
                                Text(isDeleting
                                     ? "Removing Files…"
                                     : "Delete \(plan.fileCount) File\(plan.fileCount == 1 ? "" : "s") (\(plan.totalBytes.byteString))")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(isDeleting || plan.candidates.isEmpty)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete \(plan.fileCount) file\(plan.fileCount == 1 ? "" : "s")?",
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button("Delete \(plan.fileCount) File\(plan.fileCount == 1 ? "" : "s")", role: .destructive) {
                    let currentPlan = plan
                    isDeleting = true
                    errorMessage = nil
                    resultMessage = nil
                    Task {
                        defer { isDeleting = false }
                        do {
                            resultMessage = try await onDelete(currentPlan)
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes \(plan.totalBytes.byteString) across \(plan.fileCount) file\(plan.fileCount == 1 ? "" : "s"). RAW photos are preserved in Keep RAW Only mode.")
            }
        }
    }
}
