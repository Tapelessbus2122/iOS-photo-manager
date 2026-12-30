import PhotosUI
import SwiftUI
import UIKit

struct OpenClawHubView: View {
    enum HubTab: String, CaseIterable, Identifiable {
        case chat = "Chat"
        case connection = "Connection"
        case permissions = "Permissions"
        case activity = "Activity"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var openClaw = OpenClawManager.shared
    @ObservedObject private var motorsport = MotorsportLibrary.shared
    @State private var selectedTab: HubTab = .chat
    @State private var gatewayTokenDraft: String = ""
    @State private var showLocalMCPToken = false
    @State private var copiedToast: String?
    @State private var testStatusMessage: String?
    @State private var isTestingConnection = false
    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var showAllTools = false
    @State private var showSavePresetAlert = false
    @State private var presetNameDraft = ""
    @State private var renamingPreset: OpenClawConnectionPreset?
    @State private var renamePresetDraft = ""
    @FocusState private var isComposerFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $selectedTab) {
                    ForEach(HubTab.allCases) { tab in
                        if tab == .activity && openClaw.pendingApprovalCount > 0 {
                            Text("Activity (\(openClaw.pendingApprovalCount))").tag(tab)
                        } else {
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.surface)

                if let copiedToast {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(copiedToast)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 14)
                    .background(Capsule().fill(Theme.surfaceRaised))
                    .padding(.top, 6)
                    .transition(.opacity)
                }

                Group {
                    switch selectedTab {
                    case .chat:
                        chatTab
                    case .connection:
                        connectionTab
                    case .permissions:
                        permissionsTab
                    case .activity:
                        activityTab
                    }
                }
            }
            .background(AppAppearanceBackground(appearance: .shared))
            .navigationTitle("OpenClaw Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(toneColor)
                            .frame(width: 8, height: 8)
                        Text(openClaw.isAnyConnected ? "Online" : (openClaw.needsPairingApproval ? "Approve" : "Offline"))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .onAppear {
                gatewayTokenDraft = openClaw.gatewayToken
                if openClaw.pendingApprovalCount > 0 {
                    selectedTab = .activity
                }
            }
            .onChange(of: selectedPickerItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    await attachPickedPhotos(items)
                    selectedPickerItems = []
                }
            }
            .alert("Save Connection Preset", isPresented: $showSavePresetAlert) {
                TextField("Preset name (e.g. Home LAN)", text: $presetNameDraft)
                Button("Save") {
                    let saved = openClaw.saveCurrentAsPreset(name: presetNameDraft, token: gatewayTokenDraft)
                    presetNameDraft = ""
                    showCopiedToast("Saved preset \"\(saved.name)\"")
                }
                Button("Cancel", role: .cancel) {
                    presetNameDraft = ""
                }
            } message: {
                Text("Saves the current host, port, TLS, token, session key, and roles for quick switching.")
            }
            .alert("Rename Preset", isPresented: Binding(
                get: { renamingPreset != nil },
                set: { if !$0 { renamingPreset = nil } }
            )) {
                TextField("Preset name", text: $renamePresetDraft)
                Button("Rename") {
                    if let target = renamingPreset {
                        openClaw.renamePreset(id: target.id, to: renamePresetDraft)
                    }
                    renamingPreset = nil
                    renamePresetDraft = ""
                }
                Button("Cancel", role: .cancel) {
                    renamingPreset = nil
                    renamePresetDraft = ""
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
    }

    private var toneColor: Color {
        switch openClaw.statusTone {
        case .connected: return .green
        case .warning: return .orange
        case .offline: return .gray
        }
    }

    // MARK: - Chat Tab

    private var chatTab: some View {
        VStack(spacing: 0) {
            sessionBar

            if openClaw.needsPairingApproval {
                pairingBanner
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            if let err = openClaw.lastChatError, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(err)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.14))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if openClaw.messages.isEmpty {
                            emptyChatSuggestions
                        } else {
                            ForEach(openClaw.messages) { msg in
                                chatBubble(msg)
                                    .id(msg.id)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissKeyboard()
                }
                .onChange(of: openClaw.messages.count) { _, _ in
                    if let last = openClaw.messages.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: openClaw.messages.last?.text) { _, _ in
                    if let last = openClaw.messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            if !openClaw.pendingAttachments.isEmpty || openClaw.pendingContext != nil {
                pendingDraftStrip
            }

            composerBar
        }
    }

    private var sessionBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(openClaw.availableSessions) { session in
                    Button {
                        openClaw.selectSession(session.key)
                    } label: {
                        HStack {
                            Text(session.label)
                            if session.key == openClaw.activeSessionKey {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                        .font(.system(size: 12))
                    Text(openClaw.activeSessionKey)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.surfaceRaised))
            }

            Spacer()

            Button {
                Task {
                    await openClaw.refreshSessions()
                    await openClaw.loadChatHistory()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            }
            .disabled(!openClaw.operatorState.isConnected)
            .accessibilityLabel("Refresh sessions")

            if !openClaw.operatorState.isConnected {
                Button("Setup") {
                    selectedTab = .connection
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.surface)
    }

    private var pairingBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.orange)
                Text("Approve this device on your OMV NAS")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Spacer()
            }
            Text("Device ID: \(String(openClaw.identity.deviceID.prefix(16)))…")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 8) {
                Button("Copy devices list") {
                    copyText("openclaw devices list", label: "Copied command")
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                Button("Connection Tab") {
                    selectedTab = .connection
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.4), lineWidth: 1))
    }

    private var emptyChatSuggestions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(openClaw.operatorState.isConnected ? "Ready to chat with your OpenClaw agent" : "Connect to your OpenClaw Gateway on LAN or VPN to chat and run PhotoForge tools.")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textSecondary)

            let chips = [
                "Review active session photos and suggest top keepers",
                "Check missing cars from the entry list coverage",
                "Audit my packing list and battery charge levels"
            ]
            ForEach(chips, id: \.self) { prompt in
                Button {
                    openClaw.draftText = prompt
                } label: {
                    HStack {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Theme.accent)
                        Text(prompt)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.leading)
                        Spacer()
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surfaceRaised))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 12)
    }

    private func chatBubble(_ msg: OpenClawChatMessage) -> some View {
        let isUser = msg.role == .user
        let isSystem = msg.role == .system
        return HStack {
            if isUser { Spacer(minLength: 44) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                if let title = msg.contextTitle, !title.isEmpty {
                    Label(title, systemImage: "paperclip")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                if !msg.attachmentNames.isEmpty {
                    Text(msg.attachmentNames.joined(separator: ", "))
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(msg.text.isEmpty && msg.isStreaming ? "…" : msg.text)
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(isSystem ? Color.orange : (isUser ? Color.black : Theme.textPrimary))
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(isUser ? Theme.accent : (isSystem ? Color.orange.opacity(0.16) : Theme.surfaceRaised))
                    )
                if msg.isStreaming {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini)
                        Text(msg.text.isEmpty ? "Thinking…" : "Streaming…")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            if !isUser { Spacer(minLength: 44) }
        }
    }

    private var pendingDraftStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let ctx = openClaw.pendingContext {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .foregroundStyle(Theme.accent)
                    Text(ctx.title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Spacer()
                    Button {
                        openClaw.pendingContext = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surfaceRaised))
            }

            if !openClaw.pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(openClaw.pendingAttachments) { att in
                            ZStack(alignment: .topTrailing) {
                                CachedAttachmentThumbnailView(data: att.jpegData)
                                Button {
                                    openClaw.pendingAttachments.removeAll { $0.id == att.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.white, .black.opacity(0.75))
                                }
                                .offset(x: 4, y: -4)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .background(Theme.surface)
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                PhotosPicker(selection: $selectedPickerItems, maxSelectionCount: 4, matching: .images) {
                    Label("Attach from Photo Library", systemImage: "photo.on.rectangle")
                }
                if !motorsport.photos.isEmpty {
                    Button {
                        attachLatestSessionPhoto()
                    } label: {
                        Label("Attach Active Session Photo", systemImage: "flag.checkered")
                    }
                }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.accent)
            }
            .accessibilityLabel("Attach photo")

            TextField("Message OpenClaw…", text: $openClaw.draftText, axis: .vertical)
                .lineLimit(1...5)
                .focused($isComposerFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16).fill(Theme.surfaceRaised))

            if openClaw.isStreaming {
                Button {
                    Task { await openClaw.abortActiveRun() }
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.red)
                }
                .accessibilityLabel("Stop response")
            } else {
                Button {
                    Task { await openClaw.sendDraft() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(canSendDraft ? Theme.accent : Theme.textSecondary.opacity(0.5))
                }
                .disabled(!canSendDraft)
                .accessibilityLabel("Send message")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.surface)
    }

    private var canSendDraft: Bool {
        !openClaw.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !openClaw.pendingAttachments.isEmpty
    }

    // MARK: - Connection Tab

    private var connectionTab: some View {
        Form {
            Section("Live Status") {
                statusRow(title: "Operator Chat (WS)", state: openClaw.operatorState)
                statusRow(title: "Node Tool Provider (WS)", state: openClaw.nodeState)
                if openClaw.nodeState.isConnected {
                    if let toolErr = openClaw.lastToolPublishError, !toolErr.isEmpty {
                        Text("Tool publish failed: \(toolErr)")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.orange)
                    } else if openClaw.publishedToolCount > 0 {
                        Text("\(openClaw.publishedToolCount) PhotoForge tools published to Gateway")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                HStack {
                    Text("Local MCP Server (HTTP)")
                    Spacer()
                    if openClaw.localMCPRunning, let port = openClaw.localMCPActivePort {
                        Text("Listening :\(port)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.green)
                    } else if let err = openClaw.localMCPError, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    } else {
                        Text("Stopped")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            Section {
                if openClaw.connectionPresets.isEmpty {
                    Text("No saved presets yet. Configure a Gateway below and tap Save Current as Preset.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(openClaw.connectionPresets) { preset in
                        let isActive = openClaw.activePresetID == preset.id
                        Button {
                            testStatusMessage = nil
                            openClaw.selectPreset(id: preset.id, autoReconnect: true)
                            gatewayTokenDraft = openClaw.gatewayToken
                            showCopiedToast("Switched to \"\(preset.name)\"")
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(preset.endpointSubtitle)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if isActive {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .contextMenu {
                            Button {
                                testStatusMessage = nil
                                openClaw.selectPreset(id: preset.id, autoReconnect: true)
                                gatewayTokenDraft = openClaw.gatewayToken
                            } label: {
                                Label("Use & Connect", systemImage: "bolt.horizontal.fill")
                            }
                            Button {
                                renamingPreset = preset
                                renamePresetDraft = preset.name
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                openClaw.deletePreset(id: preset.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            guard openClaw.connectionPresets.indices.contains(idx) else { continue }
                            openClaw.deletePreset(id: openClaw.connectionPresets[idx].id)
                        }
                    }
                }

                if let active = openClaw.activePreset, openClaw.activePresetHasUnsavedChanges {
                    Button {
                        openClaw.updateActivePresetFromCurrentConfig(token: gatewayTokenDraft)
                        showCopiedToast("Updated \"\(active.name)\"")
                    } label: {
                        Label("Update \"\(active.name)\"", systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                }

                Button {
                    presetNameDraft = openClaw.config.trimmedHost.isEmpty ? "" : openClaw.config.trimmedHost
                    showSavePresetAlert = true
                } label: {
                    Label("Save Current as Preset", systemImage: "plus.circle.fill")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                }
            } header: {
                Text("Connection Presets")
            } footer: {
                Text("Each preset stores its own host, port, TLS, session key, roles, and Keychain tokens so you can switch between LAN, VPN, and remote Gateways with one tap.")
            }

            Section {
                TextField("OMV NAS Host / IP (e.g. 192.168.1.50)", text: $openClaw.config.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                HStack {
                    Text("Port")
                    Spacer()
                    TextField("18789", value: $openClaw.config.port, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                Toggle("Use TLS (wss://)", isOn: $openClaw.config.useTLS)
                    .onChange(of: openClaw.config.useTLS) { _, isTLS in
                        if isTLS,
                           openClaw.config.trimmedHost.lowercased().hasSuffix(".ts.net"),
                           openClaw.config.port == OpenClawProtocolConstants.defaultGatewayPort {
                            openClaw.config.port = 443
                        }
                    }
                if let resolvedURL = openClaw.config.gatewayWebSocketURL {
                    HStack {
                        Text("Resolved URL")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text(resolvedURL.absoluteString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                SecureField("Shared Gateway Token (Keychain)", text: $gatewayTokenDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: gatewayTokenDraft) { _, newVal in
                        openClaw.gatewayToken = newVal
                    }
                TextField("Device Display Name", text: $openClaw.config.deviceDisplayName)
                TextField("Default Session Key (photoforge)", text: $openClaw.config.defaultSessionKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("Enable Operator Chat Role", isOn: $openClaw.config.enableOperatorRole)
                Toggle("Enable Node Tool Provider Role", isOn: $openClaw.config.enableNodeRole)
                Toggle("Auto-Connect on Launch", isOn: $openClaw.config.autoConnectOnLaunch)

                HStack(spacing: 12) {
                    Button(openClaw.isAnyConnected ? "Reconnect" : "Connect") {
                        openClaw.gatewayToken = gatewayTokenDraft
                        testStatusMessage = nil
                        if openClaw.isAnyConnected {
                            openClaw.reconnect()
                        } else {
                            openClaw.connect()
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    if openClaw.isAnyConnected {
                        Button("Disconnect", role: .destructive) {
                            openClaw.disconnect(userInitiated: true)
                        }
                        .buttonStyle(.bordered)
                    }

                    Spacer()

                    Button {
                        Task {
                            isTestingConnection = true
                            openClaw.gatewayToken = gatewayTokenDraft
                            testStatusMessage = await openClaw.testConnection()
                            isTestingConnection = false
                        }
                    } label: {
                        if isTestingConnection {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Test")
                        }
                    }
                }

                if let testStatusMessage {
                    Text(testStatusMessage)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            } header: {
                Text("OpenClaw Gateway (LAN / MSI AXE6600 VPN)")
            } footer: {
                Text("Connects directly over ws:// to port 18789 on your OpenMediaVault NAS Docker container (no mDNS or Tailscale required).")
            }

            Section {
                Text("Device ID: \(openClaw.identity.deviceID)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)

                copyCommandRow(title: "1. List pending devices", command: "openclaw devices list")
                copyCommandRow(title: "2. Approve this device", command: "openclaw devices approve <requestId>")
                copyCommandRow(
                    title: "3. Allow PhotoForge tool calls",
                    command: "openclaw config set gateway.nodes.commands.allow '[\"mcp.tools.call.v1\"]'"
                )

                Button("Reset Paired Device Tokens", role: .destructive) {
                    openClaw.clearDeviceTokens()
                    showCopiedToast("Cleared cached device tokens")
                }
            } header: {
                Text("One-Time OMV NAS Setup Commands")
            }

            Section {
                Picker("Max Preview Long Edge", selection: $openClaw.config.maxImageLongEdge) {
                    Text("1024 px").tag(1024)
                    Text("1600 px").tag(1600)
                    Text("2048 px").tag(2048)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("JPEG Quality: \(Int((openClaw.config.jpegQuality * 100).rounded()))%")
                        .font(.system(size: 13, design: .rounded))
                    Slider(value: $openClaw.config.jpegQuality, in: 0.50...0.95, step: 0.02)
                }
                Toggle("Strip EXIF GPS Metadata", isOn: $openClaw.config.stripGPSMetadata)

                Picker("Background Power Policy", selection: $openClaw.config.backgroundPolicy) {
                    ForEach(OpenClawBackgroundPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
            } header: {
                Text("Media Privacy & Power")
            } footer: {
                Text(openClaw.config.backgroundPolicy.subtitle)
            }

            Section {
                Toggle("Enable Local MCP Server", isOn: Binding(
                    get: { openClaw.config.enableLocalMCPServer },
                    set: { newValue in
                        openClaw.config.enableLocalMCPServer = newValue
                        openClaw.refreshLocalMCPStateFromConfig()
                    }
                ))
                HStack {
                    Text("HTTP Port")
                    Spacer()
                    TextField("18795", value: $openClaw.config.localMCPPort, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                let interfaces = OpenClawMCPServer.localReachableIPv4Addresses()
                if interfaces.isEmpty {
                    Text("No active LAN/VPN IPv4 interface detected.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(interfaces, id: \.ipAddress) { iface in
                        let endpoint = "http://\(iface.ipAddress):\(openClaw.config.effectiveLocalMCPPort)/mcp"
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(iface.interfaceName)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                Text(endpoint)
                                    .font(.system(size: 11, design: .monospaced))
                            }
                            Spacer()
                            Button("Copy") { copyText(endpoint, label: "Copied MCP URL") }
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                }

                HStack {
                    Text("Bearer Token")
                    Spacer()
                    Text(showLocalMCPToken ? openClaw.localMCPToken : "••••••••••••")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Button(showLocalMCPToken ? "Hide" : "Show") {
                        showLocalMCPToken.toggle()
                    }
                    .font(.system(size: 12))
                }
                HStack {
                    Button("Copy Token") { copyText(openClaw.localMCPToken, label: "Copied MCP token") }
                    Spacer()
                    Button("Rotate Token", role: .destructive) {
                        _ = openClaw.rotateLocalMCPToken()
                        showCopiedToast("Rotated MCP Bearer token")
                    }
                }

                let firstIP = interfaces.first?.ipAddress ?? "<device-ip>"
                let mcpSnippet = "openclaw mcp set photoforge '{\"url\":\"http://\(firstIP):\(openClaw.config.effectiveLocalMCPPort)/mcp\",\"headers\":{\"Authorization\":\"Bearer \(openClaw.localMCPToken)\"}}'"
                copyCommandRow(title: "Register Local MCP with OpenClaw", command: mcpSnippet)
            } header: {
                Text("Optional Local Streamable HTTP MCP")
            } footer: {
                Text("Outbound Gateway Node works through NAT/VPN without opening any inbound port on iOS. Enable Local MCP only if you also want direct HTTP calls to this device.")
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func statusRow(title: String, state: OpenClawConnectionState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                if case .connecting = state {
                    ProgressView().controlSize(.mini)
                }
                Text(state.shortLabel)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(state.isConnected ? Color.green : (state == .disconnected ? Theme.textSecondary : Color.orange))
            }
            if let detail = state.detailMessage, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(state.isConnected ? Theme.textSecondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private func copyCommandRow(title: String, command: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                Spacer()
                Button("Copy") {
                    copyText(command, label: "Copied command")
                }
                .font(.system(size: 12, weight: .semibold))
            }
            Text(command)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
        }
    }

    // MARK: - Permissions Tab

    private var permissionsTab: some View {
        Form {
            Section {
                Toggle("Read-Only Mode (Master Kill Switch)", isOn: $openClaw.permissions.readOnlyMode)
                    .tint(.orange)
            } footer: {
                Text("When enabled, all metadata writes and background job triggers are blocked immediately for both Gateway Node and Local MCP.")
            }

            Section("Read Access by Domain") {
                Toggle("Motorsport & Culling", isOn: $openClaw.permissions.readMotorsport)
                Toggle("Gear Planner & Power", isOn: $openClaw.permissions.readGear)
                Toggle("Workflows, Denoise & Files", isOn: $openClaw.permissions.readWorkflowsAndFiles)
                Toggle("Backups, Transfers & Sync", isOn: $openClaw.permissions.readServersAndSync)
            }

            Section("Writes & Job Triggers") {
                Toggle("Motorsport Culling & Events", isOn: $openClaw.permissions.writeMotorsportMetadata)
                    .disabled(openClaw.permissions.readOnlyMode)
                Toggle("Gear Lists & Battery Charge", isOn: $openClaw.permissions.writeGearAndPower)
                    .disabled(openClaw.permissions.readOnlyMode)
                Toggle("Run Workflows & Denoise", isOn: $openClaw.permissions.allowWorkflowAndDenoiseJobs)
                    .disabled(openClaw.permissions.readOnlyMode)
                Toggle("Run Backups & Catalog Sync", isOn: $openClaw.permissions.allowBackupAndSyncJobs)
                    .disabled(openClaw.permissions.readOnlyMode)
            }

            Section("On-Device Approval Prompts") {
                Toggle("Require Approval for Metadata Writes", isOn: $openClaw.permissions.requireApprovalForMetadataWrites)
                Toggle("Require Approval for Heavy Jobs", isOn: $openClaw.permissions.requireApprovalForHeavyJobs)
                Button {
                    openClaw.applyHandsOffPreset()
                    showCopiedToast("Hands-Off Preset enabled")
                } label: {
                    HStack {
                        Label(
                            openClaw.permissions.isHandsOffPresetActive ? "Hands-Off Preset Active" : "Enable Hands-Off Preset",
                            systemImage: openClaw.permissions.isHandsOffPresetActive ? "checkmark.shield.fill" : "bolt.shield"
                        )
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Spacer()
                        if openClaw.permissions.isHandsOffPresetActive {
                            Text("ON")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.green)
                        }
                    }
                }
            }

            Section {
                Toggle("Enable Proactive Event Pings", isOn: $openClaw.eventPings.enabled)
                    .tint(Theme.accent)
                if openClaw.eventPings.enabled {
                    Toggle("Low Battery Before Shoot", isOn: $openClaw.eventPings.lowBatteryBeforeShoot)
                    if openClaw.eventPings.lowBatteryBeforeShoot {
                        Stepper(
                            "Low Battery Threshold: \(openClaw.eventPings.clampedLowBatteryThreshold)%",
                            value: $openClaw.eventPings.lowBatteryThresholdPercent,
                            in: 10...90,
                            step: 5
                        )
                    }
                    Toggle("Missing Entry-List Car", isOn: $openClaw.eventPings.missingEntryListCar)
                    Toggle("FTP Live Ingest Complete", isOn: $openClaw.eventPings.ftpIngestComplete)
                    Toggle("Backup / Sync Finished or Failed", isOn: $openClaw.eventPings.backupOrSyncComplete)
                    Toggle("Workflow / Denoise Finished", isOn: $openClaw.eventPings.workflowOrDenoiseComplete)
                    Stepper(
                        "Cooldown: \(openClaw.eventPings.cooldownMinutes) min",
                        value: $openClaw.eventPings.cooldownMinutes,
                        in: 5...240,
                        step: 5
                    )
                    TextField("Alerts Session Key (optional override)", text: $openClaw.eventPings.alertsSessionKeyOverride)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task {
                            await openClaw.evaluateProactiveChecks()
                            showCopiedToast("Ran proactive checks")
                        }
                    } label: {
                        Label("Run Proactive Checks Now", systemImage: "bell.badge")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                    .disabled(!openClaw.operatorState.isConnected)
                }
            } header: {
                Text("Proactive Event Pings")
            } footer: {
                Text("Sends alerts to your active OpenClaw session key (or the optional override, e.g. photoforge-alerts) with cooldown deduplication so repeated checks won't spam.")
            }

            Section {
                Label(
                    "Permanent file deletion and Keychain secrets (server passwords, tokens, pairing keys) are never exposed to OpenClaw.",
                    systemImage: "lock.fill"
                )
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            } header: {
                Text("Hard Security Guarantees")
            }

            Section("Registered Tools (\(OpenClawToolRegistry.allSpecs.count))") {
                DisclosureGroup(isExpanded: $showAllTools) {
                    ForEach(OpenClawToolRegistry.allSpecs) { spec in
                        let enabled = openClaw.permissions.allows(domain: spec.domain, tier: spec.tier)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(spec.name)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                Text("\(spec.domain.title) · \(spec.tier.title)")
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text(enabled ? "ON" : "OFF")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(enabled ? Color.green : Theme.textSecondary)
                        }
                    }
                } label: {
                    let count = OpenClawToolRegistry.enabledSpecs(for: openClaw.permissions).count
                    Text("\(count) of \(OpenClawToolRegistry.allSpecs.count) tools enabled")
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Activity Tab

    private var activityTab: some View {
        List {
            if !openClaw.pendingApprovals.isEmpty {
                Section("Pending Approvals") {
                    ForEach(openClaw.pendingApprovals) { req in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(req.toolName)
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                Spacer()
                                Text(req.source.title)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Text(req.summary)
                                .font(.system(size: 13, design: .rounded))
                            Text(req.argumentsPreview)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(5)
                            HStack {
                                Text("Expires \(req.expiresAt, style: .relative)")
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button("Deny", role: .destructive) {
                                    openClaw.resolveApproval(id: req.id, approved: false)
                                }
                                .buttonStyle(.bordered)
                                Button("Approve") {
                                    openClaw.resolveApproval(id: req.id, approved: true)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section {
                if openClaw.auditLog.isEmpty {
                    Text("No OpenClaw tool invocations recorded yet.")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(openClaw.auditLog) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.toolName)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                Spacer()
                                Text(outcomeLabel(entry.outcome))
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(outcomeColor(entry.outcome))
                            }
                            Text(entry.summary)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            HStack {
                                Text("\(entry.source.title) · \(entry.tier.title)")
                                Spacer()
                                Text(entry.timestamp, style: .time)
                            }
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                HStack {
                    Text("Audit Log (\(openClaw.auditLog.count))")
                    Spacer()
                    if !openClaw.auditLog.isEmpty {
                        Button("Clear Log", role: .destructive) {
                            openClaw.clearAuditLog()
                        }
                        .font(.system(size: 11, weight: .semibold))
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func outcomeLabel(_ outcome: OpenClawAuditEntry.Outcome) -> String {
        switch outcome {
        case .succeeded: return "SUCCEEDED"
        case .deniedByPolicy: return "BLOCKED"
        case .deniedByUser: return "DENIED"
        case .timedOut: return "TIMED OUT"
        case .failed: return "FAILED"
        }
    }

    private func outcomeColor(_ outcome: OpenClawAuditEntry.Outcome) -> Color {
        switch outcome {
        case .succeeded: return .green
        case .deniedByPolicy, .deniedByUser, .timedOut: return .orange
        case .failed: return .red
        }
    }

    // MARK: - Helpers

    private func dismissKeyboard() {
        isComposerFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func copyText(_ value: String, label: String) {
        UIPasteboard.general.string = value
        showCopiedToast(label)
    }

    private func showCopiedToast(_ message: String) {
        copiedToast = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if copiedToast == message {
                copiedToast = nil
            }
        }
    }

    private func attachPickedPhotos(_ items: [PhotosPickerItem]) async {
        let media = openClaw.currentMediaConfig()
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let uiImage = UIImage(data: data),
               let encoded = OpenClawMediaHelper.prepareJPEGAttachment(
                   from: uiImage,
                   fileName: "library-photo.jpg",
                   maxLongEdge: media.maxLongEdge,
                   quality: media.jpegQuality,
                   maxDecodedBytes: media.maxDecodedBytes,
                   stripGPS: media.stripGPS
               ) {
                openClaw.pendingAttachments.append(OpenClawAttachmentDraft(
                    fileName: encoded.fileName,
                    jpegData: encoded.data,
                    width: encoded.width,
                    height: encoded.height
                ))
            }
        }
    }

    private func attachLatestSessionPhoto() {
        guard let photo = motorsport.photos.first else { return }
        let media = openClaw.currentMediaConfig()
        if let encoded = OpenClawMediaHelper.prepareJPEGAttachment(
            from: photo.url,
            maxLongEdge: media.maxLongEdge,
            quality: media.jpegQuality,
            maxDecodedBytes: media.maxDecodedBytes,
            stripGPS: media.stripGPS
        ) {
            openClaw.pendingAttachments.append(OpenClawAttachmentDraft(
                fileName: encoded.fileName,
                jpegData: encoded.data,
                width: encoded.width,
                height: encoded.height
            ))
        }
    }
}

private struct CachedAttachmentThumbnailView: View {
    let data: Data
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Theme.surfaceRaised)
                    .frame(width: 56, height: 56)
                    .overlay(Image(systemName: "photo"))
            }
        }
        .task(id: data) {
            let decoded = await Task.detached(priority: .utility) {
                UIImage(data: data)
            }.value
            if !Task.isCancelled {
                image = decoded
            }
        }
    }
}
