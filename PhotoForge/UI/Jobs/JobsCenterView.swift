import SwiftUI

struct JobsCenterView: View {
    @ObservedObject private var jobManager = JobManager.shared
    @ObservedObject private var conditionMonitor = ConditionMonitor.shared
    @ObservedObject private var shootHealth = ShootHealthMonitor.shared
    @ObservedObject private var previewPreferences = AndroidPreviewPreferences.shared
    @Environment(\.dismiss) private var dismiss
    private let receiptStore = try? PhotoBridgeReceiptStore()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !jobManager.interruptedRecords.isEmpty {
                        interruptedBanner
                    }

                    deviceStatusStrip
                    if previewPreferences.isEnabled {
                        shootHealthCard
                    }

                    if !jobManager.activeRecords.isEmpty {
                        sectionHeader("Running & Paused", count: jobManager.activeRecords.count)
                        ForEach(jobManager.activeRecords) { record in
                            jobCard(record)
                        }
                    }

                    if !jobManager.queuedRecords.isEmpty {
                        sectionHeader("Queued", count: jobManager.queuedRecords.count)
                        ForEach(jobManager.queuedRecords) { record in
                            jobCard(record)
                        }
                    }

                    if !jobManager.attentionRecords.isEmpty {
                        sectionHeader("Needs Attention & Failed", count: jobManager.attentionRecords.count)
                        ForEach(jobManager.attentionRecords) { record in
                            jobCard(record)
                        }
                    }

                    if !jobManager.recentRecords.isEmpty {
                        HStack {
                            SectionLabel(text: "Recent (\(jobManager.recentRecords.count))")
                            Spacer()
                            Button("Clear") {
                                jobManager.clearRecent()
                            }
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                        }
                        ForEach(jobManager.recentRecords.prefix(30)) { record in
                            jobCard(record)
                        }
                    }

                    if jobManager.records.isEmpty {
                        Card {
                            VStack(spacing: 10) {
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 32))
                                    .foregroundStyle(Theme.textSecondary)
                                Text("No Background Jobs")
                                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text("DENOISE, Transfer backups, card ingests, batch .cube exports, workflows, and catalog sync jobs appear here so you can pause-check, cancel, or resume after backgrounding.")
                                    .font(.system(size: 13, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Jobs Center")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Pill(
                        text: jobManager.concurrencyMode.title,
                        tone: Theme.accent
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Theme.accent)
                }
            }
        }
    }

    private var shootHealthCard: some View {
        let profiles = ServerStore.shared.profiles.filter {
            $0.kind == .ftp && previewPreferences.isServerEnabled($0.id)
        }
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "heart.text.square")
                        .foregroundStyle(Theme.accent)
                    Text("Shoot Health")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text("Foreground checks")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                if profiles.isEmpty {
                    Text("Open an enabled Android Preview Hub to register its server for health checks.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(profiles, id: \.id) { profile in
                        let snapshot = shootHealth.snapshot(for: profile.id)
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(profile.displayName)
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                Spacer()
                                Pill(text: healthTitle(snapshot.state), tone: snapshot.state == .healthy ? Theme.success : Theme.accent)
                            }
                            if let error = snapshot.lastError {
                                Text(error)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(.orange)
                            }
                            HStack(spacing: 10) {
                                Label("\(pendingOriginalCount(profile.id)) pending", systemImage: "arrow.down.circle")
                                Label("\(receiptStore?.records(serverID: profile.id, root: "/").count ?? 0) in Inbox", systemImage: "checkmark.circle")
                                if let verified = TransferHistoryStore.shared.lastVerifiedBackupDate {
                                    Label("Verified \(verified.formatted(date: .abbreviated, time: .shortened))", systemImage: "checkmark.shield")
                                } else {
                                    Label("No verified backup yet", systemImage: "shield")
                                }
                            }
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            HStack {
                                if let next = snapshot.nextAttemptAt {
                                    Text("Retry \(next.formatted(date: .omitted, time: .standard))")
                                        .font(.system(size: 10, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                Button(snapshot.isDismissedByUser ? "Resume" : "Pause") {
                                    shootHealth.setDismissed(!snapshot.isDismissedByUser, serverID: profile.id)
                                }
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                Button("Retry Now") {
                                    Task { await shootHealth.retryNow(profile: profile) }
                                }
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                            }
                        }
                        if profile.id != profiles.last?.id { Divider().background(Theme.divider) }
                    }
                }
                Text("Downloaded originals are not automatically backed up. Verified backup requires SHA-256 verification with zero failures.")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func healthTitle(_ state: ShootHealthState) -> String {
        switch state {
        case .disabled: return "Disabled"
        case .backgrounded: return "Backgrounded"
        case .idle: return "Idle"
        case .checking: return "Checking"
        case .healthy: return "Healthy"
        case .retryScheduled: return "Retry scheduled"
        case .needsAttention: return "Needs attention"
        case .recovering: return "Recovering"
        }
    }

    private func pendingOriginalCount(_ serverID: UUID) -> Int {
        jobManager.records.reduce(0) { count, record in
            guard record.state.isActive || record.state == .queued || record.state == .interrupted,
                  case .androidBridge(let payload) = record.payload,
                  payload.serverID == serverID else { return count }
            switch payload.operation {
            case .downloadOriginals(let references):
                return count + max(0, references.count - record.completedItems)
            case .publishReceipt:
                return count
            }
        }
    }

    private var interruptedBanner: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(jobManager.interruptedRecords.count) Interrupted Job\(jobManager.interruptedRecords.count == 1 ? "" : "s")")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Text("iOS ended these background tasks before they completed. Tap Resume All to continue from saved checkpoints.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Button("Resume All") {
                    jobManager.resumeAllInterrupted()
                }
                .buttonStyle(PrimaryButtonStyle())

                Divider().background(Theme.divider)

                ForEach(jobManager.interruptedRecords) { record in
                    HStack(spacing: 10) {
                        Image(systemName: record.kind.symbol)
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.title)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            if !record.subtitle.isEmpty {
                                Text(record.subtitle)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button("Resume") {
                            jobManager.retry(jobID: record.id)
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                        Button {
                            jobManager.dismissInterrupted(jobID: record.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .accessibilityLabel("Dismiss Interrupted Job")
                    }
                }
            }
        }
    }

    private var deviceStatusStrip: some View {
        Card(padding: 12) {
            HStack(spacing: 10) {
                thermalPill
                batteryPill
                networkPill
                Spacer()
                Text(jobManager.concurrencyMode.title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var thermalPill: some View {
        let state = conditionMonitor.snapshot.thermalState
        let label: String
        let tone: Color
        switch state {
        case .nominal:
            label = "Thermal OK"
            tone = Theme.success
        case .fair:
            label = "Warm"
            tone = Theme.accent
        case .serious:
            label = "Hot (Paused)"
            tone = Theme.danger
        case .critical:
            label = "Critical"
            tone = Theme.danger
        @unknown default:
            label = "Thermal"
            tone = Theme.textSecondary
        }
        return Pill(text: label, tone: tone)
    }

    private var batteryPill: some View {
        let level = conditionMonitor.snapshot.batteryLevel
        let text: String
        if level >= 0 {
            let pct = Int((level * 100).rounded())
            text = conditionMonitor.snapshot.isCharging ? "\(pct)% Charging" : "\(pct)%"
        } else {
            text = conditionMonitor.snapshot.isCharging ? "Charging" : "Battery"
        }
        let tone: Color = conditionMonitor.snapshot.isLowPowerMode ? .yellow : Theme.textSecondary
        return Pill(text: text, tone: tone)
    }

    private var networkPill: some View {
        if !conditionMonitor.snapshot.isNetworkSatisfied {
            return Pill(text: "Offline", tone: Theme.danger)
        }
        if conditionMonitor.snapshot.isExpensiveNetwork {
            let allowed = jobManager.guardRails.allowNetworkTransfersOnCellular
            return Pill(
                text: allowed ? "Cellular Allowed" : "Hotspot / Cell (Paused)",
                tone: allowed ? Theme.accent : .yellow
            )
        }
        return Pill(text: "Wi-Fi", tone: Theme.success)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        SectionLabel(text: "\(title) (\(count))")
            .padding(.top, 4)
    }

    private func jobCard(_ record: BackgroundJobRecord) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: record.kind.symbol)
                        .font(.system(size: 18))
                        .foregroundStyle(stateTint(record))
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(record.title)
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(2)
                            Spacer()
                            Pill(text: record.state.label, tone: stateTint(record))
                        }

                        if !record.subtitle.isEmpty {
                            Text(record.subtitle)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                }

                if record.state == .running || record.state == .paused {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: min(max(record.progress, 0), 1))
                            .tint(record.state == .paused ? .yellow : Theme.accent)

                        HStack(spacing: 8) {
                            Text("\(Int((record.progress * 100).rounded()))%")
                                .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.textPrimary)

                            if record.totalItems > 0 {
                                Text("\(record.completedItems) of \(record.totalItems)")
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }

                            if record.isBackgroundComputeFallbackActive {
                                Pill(text: "CPU Background", tone: Theme.accent)
                            }

                            if let reason = record.pauseReason {
                                Pill(text: reason.title, tone: .yellow)
                            }

                            Spacer()
                        }

                        if let reason = record.pauseReason {
                            Text(reason.detail)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }

                if let attention = record.needsAttentionMessage {
                    Text(attention)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.yellow)
                }

                if let error = record.errorMessage {
                    Text(error)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.danger)
                }

                HStack(spacing: 10) {
                    Text(record.createdAt, style: .relative)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()

                    if record.state == .running || record.state == .paused || record.state == .queued {
                        Button("Cancel", role: .destructive) {
                            jobManager.cancel(jobID: record.id)
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.danger)
                    } else if record.state == .failed || record.state == .needsAttention || record.state == .cancelled {
                        Button("Retry") {
                            jobManager.retry(jobID: record.id)
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accent)

                        Button("Remove") {
                            jobManager.removeRecord(jobID: record.id)
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    } else {
                        Button("Remove") {
                            jobManager.removeRecord(jobID: record.id)
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }

    private func stateTint(_ record: BackgroundJobRecord) -> Color {
        switch record.state {
        case .running: return Theme.accent
        case .paused, .needsAttention: return .yellow
        case .queued, .interrupted: return Theme.textSecondary
        case .finished: return Theme.success
        case .failed, .cancelled: return Theme.danger
        }
    }
}
