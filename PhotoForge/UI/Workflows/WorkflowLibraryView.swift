import SwiftUI
import UniformTypeIdentifiers

struct WorkflowLibraryView: View {
    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var featureFlags = FeatureFlags.shared
    @EnvironmentObject private var motorsport: MotorsportLibrary

    @State private var editingWorkflow: WorkflowDefinition?
    @State private var showWorkflowImporter = false
    @State private var exportShareURL: URL?
    @State private var statusBanner: String?

    var body: some View {
        List {
            if let statusBanner {
                Section {
                    HStack {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Theme.accent)
                        Text(statusBanner)
                            .font(.system(size: 13, design: .rounded))
                        Spacer()
                        Button {
                            self.statusBanner = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if store.workflows.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "flowchart")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.textSecondary)
                        Text("No Workflows Saved")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                        Text("Automate Denoise → LUT → Watermark → Multi-Variant Export → Save to Files/Photos/NAS or Verified Backup.")
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                        Button("Add Starter Templates") {
                            _ = store.mergeImported(WorkflowTemplates.builtIn())
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
            } else {
                Section {
                    ForEach(store.workflows) { workflow in
                        Button {
                            editingWorkflow = workflow
                        } label: {
                            workflowRow(workflow)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                store.delete(id: workflow.id)
                            }
                            Button("Duplicate") {
                                _ = store.duplicate(id: workflow.id)
                            }
                            .tint(Theme.accent)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                exportWorkflow(workflow)
                            } label: {
                                Label("Export", systemImage: "square.and.arrow.up")
                            }
                            .tint(.blue)
                        }
                        .contextMenu {
                            Button {
                                exportWorkflow(workflow)
                            } label: {
                                Label("Export .pfworkflow", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                _ = store.duplicate(id: workflow.id)
                            } label: {
                                Label("Duplicate", systemImage: "plus.square.on.square")
                            }
                            Button(role: .destructive) {
                                store.delete(id: workflow.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("Saved Workflows (\(store.workflows.count))")
                } footer: {
                    Text("All workflows use one shared DAG graph. Linear sequences open in Linear Steps view; branching pipelines open in the 2D Node Graph canvas. Swipe right or long-press any workflow to export a shareable .pfworkflow file.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Workflows")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        createNewWorkflow(mode: .linear)
                    } label: {
                        Label("New Linear Workflow", systemImage: "list.number")
                    }

                    if featureFlags.graphWorkflowEditorEnabled {
                        Button {
                            createNewWorkflow(mode: .graph)
                        } label: {
                            Label("New Branching Graph Workflow", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                    }

                    Divider()

                    Button {
                        showWorkflowImporter = true
                    } label: {
                        Label("Import .pfworkflow…", systemImage: "square.and.arrow.down")
                    }

                    if !store.workflows.isEmpty {
                        Button {
                            exportAllWorkflows()
                        } label: {
                            Label("Export All Workflows (.pfworkflow)", systemImage: "square.and.arrow.up")
                        }
                    }

                    Divider()

                    Button {
                        _ = store.mergeImported(WorkflowTemplates.builtIn())
                    } label: {
                        Label("Restore Starter Templates", systemImage: "sparkles")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Create or Import Workflow")
            }
        }
        .sheet(item: $editingWorkflow) { draft in
            WorkflowEditorContainerView(workflow: draft)
        }
        .sheet(isPresented: Binding(
            get: { exportShareURL != nil },
            set: { if !$0 { exportShareURL = nil } }
        )) {
            if let url = exportShareURL {
                ShareSheet(items: [url])
            }
        }
        .fileImporter(
            isPresented: $showWorkflowImporter,
            allowedContentTypes: [.json, .data, .item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                var totalImported = 0
                var lastError: String?
                for url in urls {
                    do {
                        totalImported += try store.importWorkflowFile(from: url)
                    } catch {
                        lastError = error.localizedDescription
                    }
                }
                if totalImported > 0 {
                    statusBanner = "Imported \(totalImported) workflow\(totalImported == 1 ? "" : "s")."
                } else if let lastError {
                    statusBanner = "Import failed: \(lastError)"
                }
            case .failure(let error):
                statusBanner = "Import cancelled: \(error.localizedDescription)"
            }
        }
    }

    private func exportWorkflow(_ workflow: WorkflowDefinition) {
        do {
            exportShareURL = try store.exportWorkflowFile(workflow)
        } catch {
            statusBanner = "Export failed: \(error.localizedDescription)"
        }
    }

    private func exportAllWorkflows() {
        do {
            exportShareURL = try store.exportWorkflowsFile(store.workflows, suggestedName: "PhotoForge-Workflows")
        } catch {
            statusBanner = "Export failed: \(error.localizedDescription)"
        }
    }

    private func workflowRow(_ workflow: WorkflowDefinition) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: workflow.effectiveEditorMode == .graph ? "point.3.connected.trianglepath.dotted" : "flowchart")
                    .foregroundStyle(Theme.accent)
                Text(workflow.name)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Pill(text: "\(workflow.nodes.count) steps", tone: Theme.textSecondary)
            }

            if !workflow.notes.isEmpty {
                Text(workflow.notes)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                Pill(
                    text: workflow.effectiveEditorMode == .graph ? "Branching Graph" : "Linear",
                    tone: workflow.effectiveEditorMode == .graph ? Theme.accent : Theme.textSecondary
                )
                if workflow.edges.contains(where: { $0.condition != nil }) {
                    Pill(text: "Conditional", tone: .orange)
                }
                if let trigger = workflow.trigger.badgeText {
                    Pill(text: "Auto: \(trigger)", tone: Theme.success)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func createNewWorkflow(mode: WorkflowEditorMode) {
        let firstStep = WorkflowNode(
            label: "LUT & Adjustments",
            step: .adjustments(WorkflowAdjustmentsConfig()),
            positionX: 140,
            positionY: 180
        )
        let secondStep = WorkflowNode(
            label: "Export JPEG",
            step: .export(WorkflowExportConfig()),
            positionX: 390,
            positionY: 180
        )
        let thirdStep = WorkflowNode(
            label: "Save to Exports",
            step: .save(WorkflowSaveConfig()),
            positionX: 640,
            positionY: 180
        )
        let draft = WorkflowDefinition(
            name: mode == .graph ? "New Graph Workflow" : "New Linear Workflow",
            preferredEditor: mode,
            nodes: [firstStep, secondStep, thirdStep],
            edges: [
                WorkflowEdge(fromNodeID: firstStep.id, toNodeID: secondStep.id),
                WorkflowEdge(fromNodeID: secondStep.id, toNodeID: thirdStep.id),
            ]
        )
        store.save(draft)
        editingWorkflow = draft
    }
}

struct WorkflowEditorContainerView: View {
    @State var workflow: WorkflowDefinition
    @State private var editorMode: WorkflowEditorMode
    @State private var showTriggerSettings = false
    @State private var showDryRun = false
    @State private var exportShareURL: URL?

    @ObservedObject private var store = WorkflowStore.shared
    @EnvironmentObject private var motorsport: MotorsportLibrary
    @Environment(\.dismiss) private var dismiss

    init(workflow: WorkflowDefinition) {
        self._workflow = State(initialValue: workflow)
        self._editorMode = State(initialValue: workflow.effectiveEditorMode)
    }

    var body: some View {
        NavigationStack {
            Group {
                if editorMode == .graph {
                    GraphWorkflowEditorView(workflow: $workflow) {
                        editorMode = .linear
                    }
                } else {
                    LinearWorkflowEditorView(workflow: $workflow) {
                        editorMode = .graph
                    }
                }
            }
            .navigationTitle(workflow.name.isEmpty ? "Workflow" : workflow.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showDryRun = true
                    } label: {
                        Image(systemName: "eye")
                    }
                    .accessibilityLabel("Dry-Run Preview")

                    if editorMode == .graph {
                        Button {
                            showTriggerSettings = true
                        } label: {
                            Image(systemName: "bolt.badge.a")
                        }
                        .accessibilityLabel("Workflow Triggers & Name")
                    }

                    Button("Save") {
                        store.save(workflow)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accent)
                }
            }
            .sheet(isPresented: $showDryRun) {
                WorkflowDryRunSheet(
                    workflow: workflow,
                    eventID: motorsport.selectedEventID,
                    sessionID: motorsport.selectedSessionID
                )
            }
            .sheet(isPresented: Binding(
                get: { exportShareURL != nil },
                set: { if !$0 { exportShareURL = nil } }
            )) {
                if let url = exportShareURL {
                    ShareSheet(items: [url])
                }
            }
            .sheet(isPresented: $showTriggerSettings) {
                NavigationStack {
                    Form {
                        Section("Workflow") {
                            TextField("Workflow Name", text: $workflow.name)
                            TextField("Notes", text: $workflow.notes, axis: .vertical)
                        }
                        Section("Automatic Triggers") {
                            Toggle("Run on Card / Drive Ingest", isOn: $workflow.trigger.onCardIngest)
                            Toggle("Run on Camera FTP Live Ingest", isOn: $workflow.trigger.onFTPIngest)
                            Toggle("Allow in Apple Shortcuts", isOn: $workflow.trigger.allowShortcuts)
                            Picker("Limit to Event", selection: $workflow.trigger.scopedEventID) {
                                Text("Any Event").tag(UUID?.none)
                                ForEach(motorsport.events) { event in
                                    Text(event.name).tag(UUID?.some(event.id))
                                }
                            }
                        }
                        Section("Share") {
                            Button {
                                showTriggerSettings = false
                                exportShareURL = try? store.exportWorkflowFile(workflow)
                            } label: {
                                Label("Export .pfworkflow File", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    .navigationTitle("Workflow Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showTriggerSettings = false }
                        }
                    }
                }
            }
        }
    }
}
