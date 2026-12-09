import SwiftUI

struct LinearWorkflowEditorView: View {
    @Binding var workflow: WorkflowDefinition
    let onSwitchToGraph: () -> Void

    @EnvironmentObject private var motorsport: MotorsportLibrary
    @ObservedObject private var featureFlags = FeatureFlags.shared
    @State private var editingNodeID: UUID?

    private var exportVariants: [WorkflowExportVariant] {
        workflow.nodes.flatMap { node -> [WorkflowExportVariant] in
            if case .export(let cfg) = node.step { return cfg.variants }
            return []
        }
    }

    var body: some View {
        List {
            Section("Workflow") {
                TextField("Workflow Name", text: $workflow.name)
                TextField("Notes (optional)", text: $workflow.notes, axis: .vertical)
            }

            Section("Automatic Triggers") {
                Toggle("Run on Card / Drive Ingest", isOn: $workflow.trigger.onCardIngest)
                Toggle("Run on Camera FTP Live Ingest", isOn: $workflow.trigger.onFTPIngest)
                Toggle("Allow in Apple Shortcuts", isOn: $workflow.trigger.allowShortcuts)

                if workflow.trigger.onCardIngest || workflow.trigger.onFTPIngest {
                    Picker("Limit to Event", selection: $workflow.trigger.scopedEventID) {
                        Text("Any Event").tag(UUID?.none)
                        ForEach(motorsport.events) { event in
                            Text(event.name).tag(UUID?.some(event.id))
                        }
                    }
                }
            }

            Section {
                if workflow.nodes.isEmpty {
                    Text("No steps yet. Tap “Add Step” below to build your automation pipeline.")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(workflow.nodes.indices, id: \.self) { index in
                        let node = workflow.nodes[index]
                        Button {
                            editingNodeID = node.id
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(.black)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(node.isEnabled ? Theme.accent : Theme.textSecondary))

                                Image(systemName: node.step.kind.symbol)
                                    .foregroundStyle(node.isEnabled ? Theme.accent : Theme.textSecondary)
                                    .frame(width: 22)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(node.label)
                                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                                        .foregroundStyle(node.isEnabled ? Theme.textPrimary : Theme.textSecondary)
                                    Text(node.step.summary)
                                        .font(.system(size: 12, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .opacity(node.isEnabled ? 1 : 0.6)
                        }
                    }
                    .onMove(perform: moveNodes)
                    .onDelete(perform: deleteNodes)
                }

                Menu {
                    ForEach(WorkflowStepKind.allCases) { kind in
                        Button {
                            addStep(kind)
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                } label: {
                    Label("Add Step", systemImage: "plus.circle.fill")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                }
            } header: {
                HStack {
                    Text("Pipeline Steps (\(workflow.nodes.count))")
                    Spacer()
                    EditButton()
                        .font(.caption)
                }
            }

            if featureFlags.graphWorkflowEditorEnabled {
                Section("Visual Graph View") {
                    Button {
                        workflow.preferredEditor = .graph
                        workflow.nodes = WorkflowGraphValidator.autoLayout(nodes: workflow.nodes, edges: workflow.edges)
                        onSwitchToGraph()
                    } label: {
                        Label("Switch to Branching Graph Editor", systemImage: "point.3.connected.trianglepath.dotted")
                            .foregroundStyle(Theme.accent)
                    }
                    Text("Use the 2D Graph Editor to fork parallel branches (e.g. Archive Master DNG + Social Watermarked JPEG simultaneously).")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: Binding(
            get: { editingNodeID != nil },
            set: { if !$0 { editingNodeID = nil } }
        )) {
            if let editingNodeID,
               let index = workflow.nodes.firstIndex(where: { $0.id == editingNodeID }) {
                WorkflowStepEditorSheet(
                    node: $workflow.nodes[index],
                    availableExportVariants: exportVariants,
                    onDelete: {
                        removeNode(id: editingNodeID)
                    }
                )
            }
        }
    }

    private func addStep(_ kind: WorkflowStepKind) {
        let newNode = WorkflowNode(
            label: kind.title,
            step: kind.defaultConfig,
            positionX: 120 + Double(workflow.nodes.count) * 240,
            positionY: 160
        )
        if let prev = workflow.nodes.last {
            workflow.edges.append(WorkflowEdge(fromNodeID: prev.id, toNodeID: newNode.id))
        }
        workflow.nodes.append(newNode)
        editingNodeID = newNode.id
    }

    private func moveNodes(from offsets: IndexSet, to destination: Int) {
        workflow.nodes.move(fromOffsets: offsets, toOffset: destination)
        rebuildLinearEdges()
    }

    private func deleteNodes(at offsets: IndexSet) {
        workflow.nodes.remove(atOffsets: offsets)
        rebuildLinearEdges()
    }

    private func removeNode(id: UUID) {
        workflow.nodes.removeAll { $0.id == id }
        rebuildLinearEdges()
    }

    private func rebuildLinearEdges() {
        var newEdges: [WorkflowEdge] = []
        for idx in 0..<max(0, workflow.nodes.count - 1) {
            newEdges.append(WorkflowEdge(
                fromNodeID: workflow.nodes[idx].id,
                toNodeID: workflow.nodes[idx + 1].id
            ))
        }
        workflow.edges = newEdges
    }
}
