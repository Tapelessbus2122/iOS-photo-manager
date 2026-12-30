import SwiftUI
import WidgetKit

struct PhotoForgeStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: JobWidgetSnapshot
    let hasSharedData: Bool
}

struct PhotoForgeStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> PhotoForgeStatusEntry {
        PhotoForgeStatusEntry(
            date: Date(),
            snapshot: JobWidgetSnapshot(
                updatedAt: Date(),
                activeJobTitle: "Denoising Keepers",
                activeJobSubtitle: "4 of 12 files",
                activeJobProgress: 0.35,
                runningCount: 1,
                queuedCount: 2,
                interruptedCount: 0,
                lastBackupSummary: "Copied 48 files (2.1 GB)",
                lastBackupAt: Date(),
                lastSyncAt: Date()
            ),
            hasSharedData: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (PhotoForgeStatusEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        let loaded = JobWidgetSnapshotStore.read()
        completion(PhotoForgeStatusEntry(
            date: Date(),
            snapshot: loaded ?? .empty,
            hasSharedData: loaded != nil
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PhotoForgeStatusEntry>) -> Void) {
        let now = Date()
        let loaded = JobWidgetSnapshotStore.read()
        let snapshot = loaded ?? .empty
        let entry = PhotoForgeStatusEntry(
            date: now,
            snapshot: snapshot,
            hasSharedData: loaded != nil
        )
        let hasActiveWork = snapshot.runningCount > 0 || snapshot.queuedCount > 0
        let policy: TimelineReloadPolicy = hasActiveWork ? .after(now.addingTimeInterval(3600)) : .never
        completion(Timeline(entries: [entry], policy: policy))
    }
}

struct PhotoForgeStatusWidget: Widget {
    let kind: String = "PhotoForgeStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PhotoForgeStatusProvider()) { entry in
            PhotoForgeStatusWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("PhotoForge Jobs & Backup")
        .description("Shows running background jobs, interrupted queue counts, and your latest verified backup.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

private struct PhotoForgeStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PhotoForgeStatusEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                accessoryView
            case .systemMedium:
                mediumView
            default:
                smallView
            }
        }
        .widgetURL(URL(string: "photoforge://jobs"))
    }

    private var accessoryView: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let activeTitle = entry.snapshot.activeJobTitle {
                Text(activeTitle)
                    .font(.caption.bold())
                    .lineLimit(1)
                ProgressView(value: min(max(entry.snapshot.activeJobProgress, 0), 1))
                Text(entry.snapshot.activeJobSubtitle ?? "Running")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if entry.snapshot.interruptedCount > 0 {
                Text("\(entry.snapshot.interruptedCount) Interrupted")
                    .font(.caption.bold())
                Text("Tap to resume in PhotoForge")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("PhotoForge")
                    .font(.caption.bold())
                Text(entry.snapshot.lastBackupSummary ?? (entry.hasSharedData ? "All jobs idle" : "Tap to open Jobs"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "camera.aperture")
                    .foregroundStyle(.orange)
                Text("PhotoForge")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Spacer()
            }
            if let title = entry.snapshot.activeJobTitle {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                ProgressView(value: min(max(entry.snapshot.activeJobProgress, 0), 1))
                    .tint(.orange)
                Text(entry.snapshot.activeJobSubtitle ?? "")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else if entry.snapshot.interruptedCount > 0 {
                Text("\(entry.snapshot.interruptedCount) Interrupted")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.orange)
                Text("Tap to resume jobs")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.secondary)
            } else {
                Spacer()
                Text(entry.snapshot.lastBackupSummary ?? (entry.hasSharedData ? "No active jobs" : "Tap to open Jobs Center"))
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
        }
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("PhotoForge Jobs", systemImage: "gearshape.2.fill")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.orange)
                Spacer()
                if entry.snapshot.runningCount > 0 || entry.snapshot.queuedCount > 0 {
                    Text("\(entry.snapshot.runningCount) active · \(entry.snapshot.queuedCount) queued")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            if let title = entry.snapshot.activeJobTitle {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                ProgressView(value: min(max(entry.snapshot.activeJobProgress, 0), 1))
                    .tint(.orange)
                if let sub = entry.snapshot.activeJobSubtitle {
                    Text(sub)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if entry.snapshot.interruptedCount > 0 {
                Text("\(entry.snapshot.interruptedCount) job\(entry.snapshot.interruptedCount == 1 ? "" : "s") interrupted — tap to Resume All")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
            } else {
                Text(entry.hasSharedData ? "Queue is idle." : "Tap to view active jobs, backups, and sync.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let backup = entry.snapshot.lastBackupSummary {
                Text("Last backup: \(backup)")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
