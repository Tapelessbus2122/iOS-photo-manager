import SwiftUI

struct WorkflowLibraryView: View {
    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var featureFlags = FeatureFlags.shared
    @EnvironmentObject private var motorsport: MotorsportLibrary

    @State private var editingWorkflow: WorkflowDefinition?

    var body: some View {
        List {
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
                    }
                } header: {
                    Text("Saved Workflows (\(store.workflows.count))")
                } footer: {
                    Text("All workflows use one shared DAG graph. Linear sequences open in Linear Steps view; branching pipelines open in the 2D Node Graph canvas.")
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
                        _ = store.mergeImported(WorkflowTemplates.builtIn())
                    } label: {
                        Label("Restore Starter Templates", systemImage: "sparkles")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Create Workflow")
            }
        }
        .sheet(item: $editingWorkflow) { draft in
            WorkflowEditorContainerView(workflow: draft)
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
