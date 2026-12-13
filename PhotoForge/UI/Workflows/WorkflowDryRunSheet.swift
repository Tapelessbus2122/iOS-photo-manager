import SwiftUI
import UniformTypeIdentifiers

struct WorkflowDryRunSheet: View {
    let workflow: WorkflowDefinition
    let initialSampleURL: URL?
    let eventID: UUID?
    let sessionID: UUID?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var motorsportLibrary = MotorsportLibrary.shared

    @State private var sampleURL: URL?
    @State private var includeDenoise: Bool = false
    @State private var isRunning: Bool = false
    @State private var result: WorkflowDryRunResult?
    @State private var showFileImporter: Bool = false
    @State private var showBeforeOriginal: Bool = false

    init(
        workflow: WorkflowDefinition,
        initialSampleURL: URL? = nil,
        eventID: UUID? = nil,
        sessionID: UUID? = nil
    ) {
        self.workflow = workflow
        self.initialSampleURL = initialSampleURL
        self.eventID = eventID
        self.sessionID = sessionID
    }

    var body: some View {
        NavigationStack {
            List {
                sampleSection
                if let result {
                    if !result.warnings.isEmpty {
                        Section("Warnings") {
                            ForEach(result.warnings, id: \.self) { warning in
                                Label(warning, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption)
                            }
                        }
                    }

                    previewVariantsSection(result)
                    stepTraceSection(result)
                }
            }
            .navigationTitle("Dry-Run Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await runPreview() }
                    } label: {
                        if isRunning {
                            ProgressView()
                        } else {
                            Label("Run", systemImage: "play.fill")
                        }
                    }
                    .disabled(sampleURL == nil || isRunning)
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image, .rawImage, .item],
                allowsMultipleSelection: false
            ) { outcome in
                if case .success(let urls) = outcome, let picked = urls.first {
                    sampleURL = picked
                    Task { await runPreview() }
                }
            }
            .task {
                if sampleURL == nil {
                    sampleURL = initialSampleURL
                        ?? motorsportLibrary.photos.first?.url
                        ?? (try? FileManager.default.contentsOfDirectory(
                            at: ImportedFileStore.inbox,
                            includingPropertiesForKeys: nil,
                            options: [.skipsHiddenFiles]
                        ).first)
                }
                if sampleURL != nil, result == nil {
                    await runPreview()
                }
            }
        }
    }

    private var sampleSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sample Photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(sampleURL?.lastPathComponent ?? "No sample photo selected")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }
                Spacer()
                Button("Choose…") {
                    showFileImporter = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Toggle(isOn: $includeDenoise) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include Full AI Denoise")
                    Text("Skipped by default for instant preview. Enable to run Core ML denoise on the sample RAW.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let result {
                HStack(spacing: 8) {
                    Image(systemName: "shield.checkered")
                        .foregroundStyle(.green)
                    Text(
                        String(
                            format: "Dry-run completed in %.2fs · Zero files written",
                            result.elapsedSeconds
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(workflow.name)
        } footer: {
            Text("Dry-Run simulates filters, conditional branches, LUTs, adjustments, watermarks, and rename tokens in memory. Save, XMP, Backup, and Notification steps are simulated without modifying Files, Photos, or NAS.")
        }
    }

    @ViewBuilder
    private func previewVariantsSection(_ result: WorkflowDryRunResult) -> some View {
        Section {
            if result.variants.isEmpty {
                Text("No output variants reached (filtered out or empty workflow).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Toggle("Show Original (Before)", isOn: $showBeforeOriginal)
                    .font(.caption)

                ForEach(result.variants) { variant in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(variant.variantLabel)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(variant.format.rawValue.uppercased())
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.15))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }

                        if let image = showBeforeOriginal ? result.originalPreview : variant.previewImage {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: 260)
                                .background(Color.black.opacity(0.9))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Label(variant.resolvedFilename, systemImage: "doc.text")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        if !variant.destinations.isEmpty {
                            Label(
                                "Would save to: \(variant.destinations.joined(separator: ", "))",
                                systemImage: "tray.and.arrow.down"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            Text("Preview Output (\(result.variants.count))")
        }
    }

    private func stepTraceSection(_ result: WorkflowDryRunResult) -> some View {
        Section("Branch & Step Trace") {
            ForEach(result.traces) { trace in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: trace.status.symbolName)
                        .foregroundStyle(color(for: trace.status))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(trace.label)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(trace.stepKind)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(trace.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func color(for status: WorkflowDryRunStepStatus) -> Color {
        switch status {
        case .executed: return .green
        case .simulated: return .blue
        case .filteredOut: return .orange
        case .skippedDisabled: return .secondary
        case .skippedFastMode: return .yellow
        case .error: return .red
        }
    }

    private func runPreview() async {
        guard let url = sampleURL else { return }
        isRunning = true
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
            isRunning = false
        }
        result = await WorkflowEngine.shared.dryRunPreview(
            workflow: workflow,
            sampleURL: url,
            eventID: eventID,
            sessionID: sessionID,
            includeDenoise: includeDenoise
        )
    }
}
