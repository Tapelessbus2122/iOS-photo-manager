import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

struct FTPLiveIngestView: View {
    @EnvironmentObject private var motorsport: MotorsportLibrary
    @ObservedObject private var manager = FTPLiveIngestManager.shared
    @ObservedObject private var workflowStore = WorkflowStore.shared

    @State private var selectedEventID: UUID?
    @State private var selectedSessionID: UUID?
    @State private var showPEMShare = false
    @State private var pemURL: URL?
    @State private var pemError: String?
    @State private var showSonyGuide = false
    @State private var copiedNotice: String?

    private var selectedEvent: MotorsportEvent? {
        if let selectedEventID,
           let match = motorsport.events.first(where: { $0.id == selectedEventID }) {
            return match
        }
        return motorsport.selectedEvent
    }

    private var selectedSession: MotorsportSession? {
        guard let event = selectedEvent else { return nil }
        if let selectedSessionID,
           let match = event.sessions.first(where: { $0.id == selectedSessionID }) {
            return match
        }
        return event.sessions.first(where: { $0.id == motorsport.selectedSessionID }) ?? event.sessions.first
    }

    private var matchingFTPPipelines: [WorkflowDefinition] {
        workflowStore.matchingOnIngest(
            source: .onFTPIngest,
            eventID: selectedEvent?.id,
            sessionID: selectedSession?.id
        )
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statusHeaderCard
                    destinationCard
                    connectionDetailsCard
                    ftpsAndWorkflowsCard
                    recentFeedCard
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .background(Theme.background.ignoresSafeArea())

            if manager.isPocketModeActive && manager.isRunning {
                pocketModeOverlay
            }
        }
        .navigationTitle("Camera FTP Live Ingest")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    manager.refreshNetworkInfo()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh Network IP")
            }
        }
        .onAppear {
            manager.refreshNetworkInfo()
            if selectedEventID == nil { selectedEventID = motorsport.selectedEventID ?? motorsport.events.first?.id }
            if selectedSessionID == nil { selectedSessionID = motorsport.selectedSessionID ?? selectedEvent?.sessions.first?.id }
        }
        .sheet(isPresented: $showPEMShare) {
            if let pemURL {
                ShareSheet(items: [pemURL])
            }
        }
        .sheet(isPresented: $showSonyGuide) {
            sonySetupGuideSheet
        }
        .alert("FTPS Certificate", isPresented: Binding(
            get: { pemError != nil },
            set: { if !$0 { pemError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pemError ?? "")
        }
    }

    // MARK: - Sections

    private var statusHeaderCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: manager.isRunning ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                        .font(.title2)
                        .foregroundStyle(manager.isRunning ? Theme.success : Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manager.isRunning ? "FTP Receiver Active" : "Ready to Receive Photos")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Text(manager.statusText)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Pill(
                        text: manager.isRunning ? "LIVE" : "IDLE",
                        tone: manager.isRunning ? Theme.success : Theme.textSecondary
                    )
                }

                if let error = manager.errorMessage {
                    Text(error)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.danger)
                }

                HStack(spacing: 10) {
                    if manager.isRunning {
                        Button("Stop Receiver") {
                            manager.stopSession()
                        }
                        .buttonStyle(SecondaryButtonStyle())

                        Button {
                            manager.setPocketMode(true)
                        } label: {
                            Label("Pocket Mode", systemImage: "moon.zzz.fill")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    } else {
                        Button("Start FTP Receiver") {
                            guard let ev = selectedEvent, let sess = selectedSession else { return }
                            manager.startSession(eventID: ev.id, sessionID: sess.id)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(selectedEvent == nil || selectedSession == nil)
                    }
                }
            }
        }
    }

    private var destinationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Destination & Duration")

                if motorsport.events.isEmpty {
                    Text("Create an Event & Session in the Motorsport tab first so incoming camera files have a verified session folder.")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Picker("Event", selection: Binding<UUID>(
                        get: { selectedEvent?.id ?? motorsport.events.first?.id ?? UUID() },
                        set: { newID in
                            selectedEventID = newID
                            selectedSessionID = motorsport.events.first(where: { $0.id == newID })?.sessions.first?.id
                        }
                    )) {
                        ForEach(motorsport.events) { event in
                            Text(event.name).tag(event.id)
                        }
                    }
                    .disabled(manager.isRunning)

                    if let event = selectedEvent, !event.sessions.isEmpty {
                        Picker("Session", selection: Binding<UUID>(
                            get: { selectedSession?.id ?? event.sessions[0].id },
                            set: { selectedSessionID = $0 }
                        )) {
                            ForEach(event.sessions) { session in
                                Text(session.name).tag(session.id)
                            }
                        }
                        .disabled(manager.isRunning)
                    }
                }

                Picker("Background Window", selection: $manager.selectedDurationMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("60 minutes").tag(60)
                    Text("2 hours").tag(120)
                }
                .disabled(manager.isRunning)
            }
        }
    }

    private var connectionDetailsCard: some View {
        let hostText = manager.activeIPAddress
        let portValue = Int(manager.isRunning ? manager.activePort : manager.config.port)
        let uriString = "ftp://\(manager.config.username):\(manager.config.password)@\(hostText):\(portValue)"

        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Camera Connection Settings")
                    Spacer()
                    Pill(
                        text: manager.isUsingHotspot ? "Hotspot Ready" : "Wi-Fi LAN",
                        tone: manager.isUsingHotspot ? Theme.success : Theme.accent
                    )
                }

                detailRow(label: "Interface", value: manager.activeInterfaceLabel)
                detailRow(label: "Host / IP", value: hostText, copyable: true)
                detailRow(label: "Port", value: "\(portValue)", copyable: true)

                if !manager.isRunning {
                    HStack {
                        Text("Port Override")
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        TextField("2121", value: Binding<Int>(
                            get: { Int(manager.config.port) },
                            set: { manager.config.port = UInt16(min(max($0, 1024), 65535)) }
                        ), format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surfaceRaised))
                    }
                }

                detailRow(label: "Username", value: manager.config.username, copyable: true)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Password")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Text(manager.config.password)
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Spacer()
                    Button("Copy") {
                        UIPasteboard.general.string = manager.config.password
                        copiedNotice = "Copied password"
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)

                    if !manager.isRunning {
                        Button("New") {
                            manager.regeneratePassword()
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    }
                }

                if !manager.isRunning {
                    Toggle("Allow Anonymous Login (Hotspot Only)", isOn: $manager.config.allowAnonymous)
                        .font(.system(size: 13, design: .rounded))
                }

                if let qr = generateQRCode(from: uriString) {
                    HStack(spacing: 12) {
                        Image(uiImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 84, height: 84)
                            .padding(6)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Quick Setup URI")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                            Text(uriString)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(3)
                            Button("Sony α Camera Setup Guide") {
                                showSonyGuide = true
                            }
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                        }
                    }
                }

                if let copiedNotice {
                    Text(copiedNotice)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.success)
                }
            }
        }
    }

    private var ftpsAndWorkflowsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Security & Post-Ingest Automation")

                Toggle("Enable FTPS (Self-Signed Certificate)", isOn: $manager.config.useFTPS)
                    .disabled(manager.isRunning)

                Button {
                    do {
                        pemURL = try FTPSIdentityManager.exportPEMFile()
                        showPEMShare = true
                    } catch {
                        pemError = error.localizedDescription
                    }
                } label: {
                    Label("Export FTPS Certificate (.pem) for Sony Camera…", systemImage: "lock.doc")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                }

                Divider().background(Theme.divider)

                if matchingFTPPipelines.isEmpty {
                    Text("No automatic workflows enabled for Camera FTP Live Ingest. Enable “Run on Camera FTP Live Ingest” on any workflow to process shots as they arrive.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(matchingFTPPipelines) { wf in
                        HStack {
                            Image(systemName: "bolt.fill")
                                .foregroundStyle(Theme.accent)
                            Text(wf.name)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                            Spacer()
                            Pill(text: "Auto-Runs (5s batch)", tone: Theme.success)
                        }
                    }
                }

                NavigationLink {
                    WorkflowLibraryView()
                } label: {
                    Label("Configure Workflows…", systemImage: "flowchart")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                }
            }
        }
    }

    private var recentFeedCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel(text: "Live Ingest Feed")
                    Spacer()
                    Text("\(manager.receivedCount) saved · \(manager.duplicateCount) skipped")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }

                if manager.recentEvents.isEmpty {
                    Text("Photos, videos, and Sony M01 XML sidecars sent by your camera appear here immediately after SHA-256 verification.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(manager.recentEvents.prefix(25)) { event in
                        HStack(spacing: 10) {
                            Image(systemName: event.wasDuplicate ? "doc.on.doc" : "checkmark.circle.fill")
                                .foregroundStyle(event.wasDuplicate ? .yellow : Theme.success)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.filename)
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(event.wasDuplicate ? "Skipped duplicate (SHA-256 match)" : "\(event.byteCount.byteString) · \(event.sha256.prefix(8))…")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text(event.receivedAt, style: .time)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Divider().background(Theme.divider)
                    }
                }
            }
        }
    }

    private var pocketModeOverlay: some View {
        ZStack {
            Color.black.opacity(0.95).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.accent.opacity(0.75))
                Text("Pocket Mode Active")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.85))
                Text("\(manager.receivedCount) files received on \(manager.activeIPAddress):\(manager.activePort)")
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.65))
                if let latest = manager.recentEvents.first {
                    Text("Last: \(latest.filename)")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.accent.opacity(0.8))
                }
                Button("Exit Pocket Mode") {
                    manager.setPocketMode(false)
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, 24)
            }
            .padding(32)
        }
    }

    private var sonySetupGuideSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Sony α Camera Setup Steps")
                        .font(.title3.bold())
                    Text("1. Turn on iPhone Personal Hotspot (Maximize Compatibility off is fine) and connect your Sony camera Wi-Fi to your iPhone's hotspot.")
                    Text("2. On the Sony camera open: Network → Transfer/Remote → FTP Transfer Func. → Server Setting → Server 1.")
                    Text("3. Set Destination Settings: Host Name = \(manager.activeIPAddress), Port = \(Int(manager.isRunning ? manager.activePort : manager.config.port)), Passive Mode = ON, User = \(manager.config.username), Password = \(manager.config.password).")
                    Text("4. For encrypted FTPS (optional), export the .pem certificate to an SD card slot and load it under Camera → FTP Root Certificate, or use standard FTP inside your private Hotspot.")
                    Text("5. Enable Auto FTP Transfer or press the custom button / rate a keeper in Playback to beam shots live trackside.")
                }
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Sony FTP Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showSonyGuide = false }
                }
            }
        }
    }

    private func detailRow(label: String, value: String, copyable: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Text(value)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
            }
            Spacer()
            if copyable {
                Button("Copy") {
                    UIPasteboard.general.string = value
                    copiedNotice = "Copied \(label)"
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.accent)
            }
        }
    }

    private func generateQRCode(from text: String) -> UIImage? {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
