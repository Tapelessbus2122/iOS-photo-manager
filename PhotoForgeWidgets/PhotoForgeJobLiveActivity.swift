import ActivityKit
import SwiftUI
import WidgetKit

struct PhotoForgeJobLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PhotoForgeJobActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol(for: context.state.kindRaw))
                        .foregroundStyle(.orange)
                    Text(context.state.jobTitle)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Spacer()
                    if context.state.isPaused {
                        Text("PAUSED")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.yellow.opacity(0.25), in: Capsule())
                            .foregroundStyle(.yellow)
                    } else {
                        Text("\(Int((context.state.progress * 100).rounded()))%")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }

                ProgressView(value: min(max(context.state.progress, 0), 1))
                    .tint(context.state.isPaused ? .yellow : .orange)

                HStack {
                    Text(context.state.pauseReason ?? context.state.subtitle)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if context.state.activeCount > 1 {
                        Text("+\(context.state.activeCount - 1) more")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
            .widgetURL(URL(string: "photoforge://jobs"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: symbol(for: context.state.kindRaw))
                        .font(.title3)
                        .foregroundStyle(.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int((context.state.progress * 100).rounded()))%")
                        .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.orange)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.jobTitle)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: min(max(context.state.progress, 0), 1))
                            .tint(context.state.isPaused ? .yellow : .orange)
                        Text(context.state.pauseReason ?? context.state.subtitle)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: symbol(for: context.state.kindRaw))
                    .foregroundStyle(.orange)
            } compactTrailing: {
                Text("\(Int((context.state.progress * 100).rounded()))%")
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.orange)
            } minimal: {
                Image(systemName: symbol(for: context.state.kindRaw))
                    .foregroundStyle(.orange)
            }
            .widgetURL(URL(string: "photoforge://jobs"))
        }
    }

    private func symbol(for kindRaw: String) -> String {
        switch kindRaw {
        case "denoise": return "wand.and.stars"
        case "transferBackup", "motorsportBackup": return "externaldrive.badge.checkmark"
        case "cardIngest": return "sdcard"
        case "ftpLiveIngest": return "antenna.radiowaves.left.and.right"
        case "cubeBatch": return "camera.filters"
        case "workflowRun": return "flowchart"
        case "catalogSync": return "arrow.triangle.2.circlepath"
        default: return "gearshape.2"
        }
    }
}
