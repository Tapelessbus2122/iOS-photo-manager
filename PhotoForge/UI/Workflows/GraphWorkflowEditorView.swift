import SwiftUI

struct GraphWorkflowEditorView: View {
    @Binding var workflow: WorkflowDefinition
    let onSwitchToLinear: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selectedNodeID: UUID?
    @State private var inspectorSheetNodeID: UUID?
    @State private var connectingFromNodeID: UUID?
    @State private var selectedEdgeID: UUID?
    @State private var cycleAlertVisible = false

    @State private var canvasOffset: CGSize = .zero
    @State private var dragCanvasTranslation: CGSize = .zero
    @State private var canvasScale: CGFloat = 1.0
    @State private var pinchDelta: CGFloat = 1.0
    @State private var activeNodeDrag: [UUID: CGSize] = [:]

    private let nodeWidth: CGFloat = 196
    private let nodeHeight: CGFloat = 86

    private var exportVariants: [WorkflowExportVariant] {
        workflow.nodes.flatMap { node -> [WorkflowExportVariant] in
            if case .export(let cfg) = node.step { return cfg.variants }
            return []
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            canvasArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if sizeClass == .regular, let selectedNodeID,
               let index = workflow.nodes.firstIndex(where: { $0.id == selectedNodeID }) {
                Divider().background(Theme.divider)
                WorkflowStepEditorSheet(
                    node: $workflow.nodes[index],
                    availableExportVariants: exportVariants,
                    onDelete: { deleteNode(id: selectedNodeID) }
                )
                .frame(width: 340)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Menu {
                    ForEach(WorkflowStepKind.allCases) { kind in
                        Button {
                            addNode(kind)
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                } label: {
                    Label("Add Node", systemImage: "plus.circle.fill")
                }

                Button {
                    workflow.nodes = WorkflowGraphValidator.autoLayout(nodes: workflow.nodes, edges: workflow.edges)
                } label: {
                    Label("Auto-Layout", systemImage: "square.grid.2x2")
                }

                Spacer()

                if workflow.isLinearRepresentable {
                    Button {
                        workflow.preferredEditor = .linear
                        onSwitchToLinear()
                    } label: {
                        Label("Linear View", systemImage: "list.number")
                    }
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { inspectorSheetNodeID != nil },
            set: { if !$0 { inspectorSheetNodeID = nil } }
        )) {
            if let sheetID = inspectorSheetNodeID,
               let idx = workflow.nodes.firstIndex(where: { $0.id == sheetID }) {
                WorkflowStepEditorSheet(
                    node: $workflow.nodes[idx],
                    availableExportVariants: exportVariants,
                    onDelete: { deleteNode(id: sheetID) }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { selectedEdgeID != nil },
            set: { if !$0 { selectedEdgeID = nil } }
        )) {
            if let edgeID = selectedEdgeID,
               let edgeIdx = workflow.edges.firstIndex(where: { $0.id == edgeID }) {
                edgeEditorSheet(edgeIndex: edgeIdx)
            }
        }
        .alert("Cycle Blocked", isPresented: $cycleAlertVisible) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Workflow connections must flow forward without loops so jobs can execute deterministically.")
        }
    }

    private var canvasArea: some View {
        ZStack(alignment: .topLeading) {
            // Subtle grid backdrop
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        connectingFromNodeID = nil
                        selectedNodeID = nil
                    }
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                dragCanvasTranslation = value.translation
                            }
                            .onEnded { value in
                                canvasOffset.width += value.translation.width
                                canvasOffset.height += value.translation.height
                                dragCanvasTranslation = .zero
                            }
                    )
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { value in pinchDelta = value }
                            .onEnded { value in
                                canvasScale = min(max(canvasScale * value, 0.45), 1.8)
                                pinchDelta = 1.0
                            }
                    )

                let totalOffset = CGSize(
                    width: canvasOffset.width + dragCanvasTranslation.width,
                    height: canvasOffset.height + dragCanvasTranslation.height
                )
                let activeScale = min(max(canvasScale * pinchDelta, 0.45), 1.8)

                ZStack(alignment: .topLeading) {
                    // Edges
                    ForEach(workflow.edges) { edge in
                        edgeConnectorView(edge)
                    }

                    // Nodes
                    ForEach(workflow.nodes) { node in
                        nodeCardView(node)
                    }
                }
                .scaleEffect(activeScale, anchor: .topLeading)
                .offset(totalOffset)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
            .clipped()

            if let fromID = connectingFromNodeID,
               let fromNode = workflow.nodes.first(where: { $0.id == fromID }) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.branch")
                        .foregroundStyle(Theme.accent)
                    Text("Connecting from “\(fromNode.label)” — tap a node's left input port")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Button("Cancel") {
                        connectingFromNodeID = nil
                    }
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(Theme.surfaceRaised))
                .padding(12)
            }
        }
    }

    private func nodePosition(_ node: WorkflowNode) -> CGPoint {
        let delta = activeNodeDrag[node.id] ?? .zero
        return CGPoint(
            x: node.positionX + delta.width,
            y: node.positionY + delta.height
        )
    }

    @ViewBuilder
    private func edgeConnectorView(_ edge: WorkflowEdge) -> some View {
        if let from = workflow.nodes.first(where: { $0.id == edge.fromNodeID }),
           let to = workflow.nodes.first(where: { $0.id == edge.toNodeID }) {
            let fromCenter = nodePosition(from)
            let toCenter = nodePosition(to)
            let start = CGPoint(x: fromCenter.x + nodeWidth / 2, y: fromCenter.y)
            let end = CGPoint(x: toCenter.x - nodeWidth / 2, y: toCenter.y)
            let dx = max(45, abs(end.x - start.x) * 0.5)
            let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)

            let hasCondition = edge.condition != nil
            let filterName = edge.variantFilterID.flatMap { vid in
                exportVariants.first(where: { $0.id == vid })?.label
            }
            let badgeParts = [edge.conditionBadge, filterName].compactMap { $0 }
            let pillText = badgeParts.isEmpty ? "Link" : badgeParts.joined(separator: " · ")
            let edgeColor: Color = hasCondition ? .orange : (edge.variantFilterID != nil ? Theme.accent : Theme.textSecondary.opacity(0.65))

            ZStack {
                Path { path in
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + dx, y: start.y),
                        control2: CGPoint(x: end.x - dx, y: end.y)
                    )
                }
                .stroke(
                    edgeColor,
                    style: StrokeStyle(
                        lineWidth: hasCondition ? 3.0 : 2.5,
                        lineCap: .round,
                        dash: hasCondition ? [7, 4] : []
                    )
                )

                Button {
                    selectedEdgeID = edge.id
                } label: {
                    HStack(spacing: 3) {
                        if hasCondition {
                            Image(systemName: "line.3.horizontal.decrease")
                                .font(.system(size: 8, weight: .bold))
                        }
                        Text(pillText)
                    }
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.surfaceRaised))
                    .overlay(
                        Capsule()
                            .strokeBorder(hasCondition ? Color.orange.opacity(0.7) : Color.clear, lineWidth: 1)
                    )
                    .foregroundStyle(hasCondition ? Color.orange : (edge.variantFilterID != nil ? Theme.accent : Theme.textSecondary))
                }
                .position(mid)
            }
        }
    }

    private func nodeCardView(_ node: WorkflowNode) -> some View {
        let pos = nodePosition(node)
        let isSelected = selectedNodeID == node.id

        return HStack(spacing: 0) {
            // Left Input Port
            Button {
                handleInputPortTap(node.id)
            } label: {
                Circle()
                    .fill(connectingFromNodeID != nil && connectingFromNodeID != node.id ? Theme.accent : Theme.surfaceRaised)
                    .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
                    .frame(width: 18, height: 18)
            }
            .offset(x: -9)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: node.step.kind.symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.accent)
                    Text(node.label)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                }
                Text(node.step.summary)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // Right Output Port
            Button {
                connectingFromNodeID = (connectingFromNodeID == node.id) ? nil : node.id
            } label: {
                Circle()
                    .fill(connectingFromNodeID == node.id ? Theme.accent : Theme.surfaceRaised)
                    .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
                    .frame(width: 18, height: 18)
            }
            .offset(x: 9)
        }
        .frame(width: nodeWidth, height: nodeHeight)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isSelected ? Theme.accent : Color.white.opacity(0.08), lineWidth: isSelected ? 2 : 1)
                )
        )
        .opacity(node.isEnabled ? 1 : 0.55)
        .position(pos)
        .onTapGesture {
            selectedNodeID = node.id
            if sizeClass != .regular {
                inspectorSheetNodeID = node.id
            }
        }
        .gesture(
            DragGesture()
                .onChanged { value in
                    activeNodeDrag[node.id] = CGSize(
                        width: value.translation.width / max(0.3, canvasScale),
                        height: value.translation.height / max(0.3, canvasScale)
                    )
                }
                .onEnded { value in
                    let dx = value.translation.width / max(0.3, canvasScale)
                    let dy = value.translation.height / max(0.3, canvasScale)
                    activeNodeDrag.removeValue(forKey: node.id)
                    if let idx = workflow.nodes.firstIndex(where: { $0.id == node.id }) {
                        workflow.nodes[idx].positionX += dx
                        workflow.nodes[idx].positionY += dy
                    }
                }
        )
    }

    private func handleInputPortTap(_ targetNodeID: UUID) {
        guard let fromID = connectingFromNodeID else { return }
        connectingFromNodeID = nil
        if workflow.edges.contains(where: { $0.fromNodeID == fromID && $0.toNodeID == targetNodeID }) {
            return
        }
        if WorkflowGraphValidator.wouldCreateCycle(
            addingFrom: fromID,
            to: targetNodeID,
            nodes: workflow.nodes,
            edges: workflow.edges
        ) {
            cycleAlertVisible = true
            return
        }
        workflow.edges.append(WorkflowEdge(fromNodeID: fromID, toNodeID: targetNodeID))
    }

    private func addNode(_ kind: WorkflowStepKind) {
        let count = workflow.nodes.count
        let newNode = WorkflowNode(
            label: kind.title,
            step: kind.defaultConfig,
            positionX: 140 + Double(count % 4) * 230,
            positionY: 160 + Double(count / 4) * 140
        )
        workflow.nodes.append(newNode)
        selectedNodeID = newNode.id
        if sizeClass != .regular {
            inspectorSheetNodeID = newNode.id
        }
    }

    private func deleteNode(id: UUID) {
        workflow.nodes.removeAll { $0.id == id }
        workflow.edges.removeAll { $0.fromNodeID == id || $0.toNodeID == id }
        if selectedNodeID == id { selectedNodeID = nil }
        if inspectorSheetNodeID == id { inspectorSheetNodeID = nil }
    }

    private func edgeEditorSheet(edgeIndex: Int) -> some View {
        let conditionEnabled = Binding<Bool>(
            get: { workflow.edges[edgeIndex].condition != nil },
            set: { enabled in
                if enabled {
                    if workflow.edges[edgeIndex].condition == nil {
                        workflow.edges[edgeIndex].condition = WorkflowFilterConfig(minRating: 4)
                    }
                } else {
                    workflow.edges[edgeIndex].condition = nil
                    workflow.edges[edgeIndex].conditionLabel = nil
                }
            }
        )

        return NavigationStack {
            Form {
                Section {
                    Toggle("Conditional Branch", isOn: conditionEnabled)
                    if workflow.edges[edgeIndex].condition != nil {
                        TextField(
                            "Branch Label (optional)",
                            text: Binding(
                                get: { workflow.edges[edgeIndex].conditionLabel ?? "" },
                                set: { workflow.edges[edgeIndex].conditionLabel = $0.isEmpty ? nil : $0 }
                            )
                        )
                        Stepper(
                            "Min Rating: \(workflow.edges[edgeIndex].condition?.minRating ?? 0)★",
                            value: Binding(
                                get: { workflow.edges[edgeIndex].condition?.minRating ?? 0 },
                                set: { workflow.edges[edgeIndex].condition?.minRating = $0 }
                            ),
                            in: 0...5
                        )
                        Toggle(
                            "RAW Files Only",
                            isOn: Binding(
                                get: { workflow.edges[edgeIndex].condition?.rawOnly ?? false },
                                set: { workflow.edges[edgeIndex].condition?.rawOnly = $0 }
                            )
                        )
                        Toggle(
                            "Exclude Rejected",
                            isOn: Binding(
                                get: { workflow.edges[edgeIndex].condition?.excludeRejected ?? true },
                                set: { workflow.edges[edgeIndex].condition?.excludeRejected = $0 }
                            )
                        )
                        Picker(
                            "Min ISO",
                            selection: Binding(
                                get: { Int(workflow.edges[edgeIndex].condition?.minISO ?? 0) },
                                set: { workflow.edges[edgeIndex].condition?.minISO = Double($0) }
                            )
                        ) {
                            Text("Any ISO").tag(0)
                            Text("ISO 800+").tag(800)
                            Text("ISO 1600+").tag(1600)
                            Text("ISO 3200+").tag(3200)
                            Text("ISO 6400+").tag(6400)
                            Text("ISO 12800+").tag(12800)
                        }
                    }
                } header: {
                    Text("Branch Condition")
                } footer: {
                    Text("When enabled, only photos matching these criteria travel down this branch.")
                }

                if !exportVariants.isEmpty {
                    Section("Export Variant Routing") {
                        Picker("Route Export Variant", selection: $workflow.edges[edgeIndex].variantFilterID) {
                            Text("All Variants").tag(UUID?.none)
                            ForEach(exportVariants) { variant in
                                Text(variant.summary).tag(UUID?.some(variant.id))
                            }
                        }
                    }
                }

                Section {
                    Button("Delete Connection", role: .destructive) {
                        workflow.edges.remove(at: edgeIndex)
                        selectedEdgeID = nil
                    }
                }
            }
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { selectedEdgeID = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
