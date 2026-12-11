import SwiftUI

struct RunWorkflowSheet: View {
    let title: String
    let inputURLs: [URL]
    var eventID: UUID? = nil
    var sessionID: UUID? = nil

    @ObservedObject private var store = WorkflowStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var enqueuedJobID: UUID?
    @State private var startedWorkflowName: String = ""
    @State private var dryRunWorkflow: WorkflowDefinition?

    var body: some View {
        NavigationStack {
            List {
                if let jobID = enqueuedJobID {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.success)
                                Text("Queued “\(startedWorkflowName)”")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                            }
                            Text("Running on \(inputURLs.count) item\(inputURLs.count == 1 ? "" : "s") through the Background Jobs queue (ID: \(jobID.uuidString.prefix(8))).")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)

                            Button("Open Jobs Center") {
                                dismiss()
                                AppNavigationState.shared.showJobsCenter = true
                            }
                            .buttonStyle(PrimaryButtonStyle())
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section {
                    ForEach(store.workflows) { workflow in
                        HStack(spacing: 10) {
                            Button {
                                let id = WorkflowEngine.shared.enqueue(
                                    workflow: workflow,
                                    inputURLs: inputURLs,
                                    eventID: eventID,
                                    sessionID: sessionID
                                )
                                startedWorkflowName = workflow.name
                                enqueuedJobID = id
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: workflow.effectiveEditorMode == .graph ? "point.3.connected.trianglepath.dotted" : "flowchart")
                                        .foregroundStyle(Theme.accent)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(workflow.name)
                                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                                            .foregroundStyle(Theme.textPrimary)
                                        Text("\(workflow.nodes.filter(\.isEnabled).count) steps · \(workflow.effectiveEditorMode.title)")
                                            .font(.system(size: 12, design: .rounded))
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)

                            if !inputURLs.isEmpty {
                                Button {
                                    dryRunWorkflow = workflow
                                } label: {
                                    Image(systemName: "eye")
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.textSecondary)
                                        .padding(6)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Dry-Run Preview \(workflow.name)")
                            }

                            Button {
                                let id = WorkflowEngine.shared.enqueue(
                                    workflow: workflow,
                                    inputURLs: inputURLs,
                                    eventID: eventID,
                                    sessionID: sessionID
                                )
                                startedWorkflowName = workflow.name
                                enqueuedJobID = id
                            } label: {
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Run \(workflow.name)")
                        }
                    }
                } header: {
                    Text("\(title) · \(inputURLs.count) item\(inputURLs.count == 1 ? "" : "s")")
                }

                Section {
                    NavigationLink {
                        WorkflowLibraryView()
                    } label: {
                        Label("Manage & Edit Workflows", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Run Workflow")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(item: $dryRunWorkflow) { wf in
                WorkflowDryRunSheet(
                    workflow: wf,
                    initialSampleURL: inputURLs.first,
                    eventID: eventID,
                    sessionID: sessionID
                )
            }
        }
    }
}
