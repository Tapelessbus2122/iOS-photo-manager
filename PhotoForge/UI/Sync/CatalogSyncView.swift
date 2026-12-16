import CoreImage.CIFilterBuiltins
import Network
import SwiftUI
import UIKit

struct CatalogSyncView: View {
    @ObservedObject private var sync = CatalogSyncEngine.shared
    @ObservedObject private var transport = PeerSyncTransport.shared
    @ObservedObject private var trash = RecentlyDeletedStore.shared
    @ObservedObject private var motorsport = MotorsportLibrary.shared
    @EnvironmentObject private var servers: ServerStore

    @State private var activePairingPayload: SyncPairingPayload?
    @State private var showAcceptPairingSheet = false
    @State private var showQRScanner = false
    @State private var pastedPairingText = ""
    @State private var pairingAlert: String?
    @State private var isCompletingPairing = false

    var body: some View {
        List {
            deviceAndStatusSection
            receiveOriginalsSection
            p2pPairingSection
            nearbyPeersSection
            pairedDevicesSection
            nasHubSection
            recentlyDeletedSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Catalog Sync")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            transport.startAdvertisingAndBrowsing()
        }
        .onDisappear {
            transport.stopBrowsing()
        }
        .onChange(of: sync.recentPairingNotice) { _, notice in
            guard let notice else { return }
            activePairingPayload = nil
            pairingAlert = notice
            sync.recentPairingNotice = nil
        }
        .sheet(item: $activePairingPayload) { payload in
            pairingCodeSheet(payload)
        }
        .sheet(isPresented: $showAcceptPairingSheet) {
            acceptPairingSheet
        }
        .sheet(isPresented: $showQRScanner) {
            PairingQRScannerSheet { scanned in
                completePairing(fromRawPayload: scanned)
            }
        }
        .alert("Device Pairing", isPresented: Binding(
            get: { pairingAlert != nil },
            set: { if !$0 { pairingAlert = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pairingAlert ?? "")
        }
    }

    // MARK: - Sections

    private var lanBadgeText: String {
        if let ip = transport.localLANIPv4Hints().first, let port = transport.listeningPort {
            return "\(ip):\(port)"
        }
        return transport.isAdvertising ? "Advertising" : "Ready"
    }

    private var deviceAndStatusSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(DeviceIdentityStore.currentDeviceName)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("Device ID: \(DeviceIdentityStore.currentDeviceID.prefix(8))… · \(lanBadgeText)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Pill(
                    text: sync.isSyncing ? "Syncing" : sync.statusText,
                    tone: sync.isSyncing ? Theme.accent : Theme.textSecondary
                )
            }

            if let lastSync = sync.lastSyncAt {
                HStack {
                    Text("Last Sync")
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(lastSync, style: .relative)
                        .foregroundStyle(Theme.textPrimary)
                }
                .font(.system(size: 13, design: .rounded))
            }

            if let transportErr = transport.lastTransportError {
                Text("Local Network: \(transportErr). Check iOS Settings → Privacy & Security → Local Network → PhotoForge.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Color.orange)
            }

            if let error = sync.lastError {
                Text(error)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.danger)
            }
        } header: {
            Text("This Device")
        } footer: {
            Text("Syncs Motorsport events, ratings, tags, pins, GPX, workflows, .cube LUTs, backup presets, Gear Locker items, custom gear/catalog entries, packing checklists, templates and battery state—including edits and deletions—plus non-secret server profiles and selected photo originals. Videos are never synced.")
        }
    }

    private enum ReceiveScopePickerChoice: String, CaseIterable, Identifiable {
        case allPhotos
        case keepers3
        case keepers4
        case selectedEvents
        case metadataOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .allPhotos: return "All Photos"
            case .keepers3: return "Keepers (3★+)"
            case .keepers4: return "Keepers (4★+)"
            case .selectedEvents: return "Selected Events"
            case .metadataOnly: return "Metadata Only"
            }
        }
    }

    private var receiveScopeSelection: Binding<ReceiveScopePickerChoice> {
        Binding(
            get: {
                switch sync.receivePolicy.scope {
                case .allPhotos: return .allPhotos
                case .metadataOnly: return .metadataOnly
                case .minRating(let r): return r >= 4 ? .keepers4 : .keepers3
                case .selectedEvents: return .selectedEvents
                }
            },
            set: { newChoice in
                switch newChoice {
                case .allPhotos:
                    sync.receivePolicy.scope = .allPhotos
                case .keepers3:
                    sync.receivePolicy.scope = .minRating(3)
                case .keepers4:
                    sync.receivePolicy.scope = .minRating(4)
                case .selectedEvents:
                    if case .selectedEvents = sync.receivePolicy.scope { return }
                    let initial = motorsport.selectedEventID.map { [$0] } ?? []
                    sync.receivePolicy.scope = .selectedEvents(initial)
                case .metadataOnly:
                    sync.receivePolicy.scope = .metadataOnly
                }
            }
        )
    }

    private var receiveOriginalsSection: some View {
        Section {
            Picker("Receive Originals", selection: receiveScopeSelection) {
                ForEach(ReceiveScopePickerChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }

            if sync.receivePolicy.scope != .metadataOnly {
                Toggle("Skip Rejected Photos", isOn: $sync.receivePolicy.excludeRejected)
            }

            if case .selectedEvents(let selectedIDs) = sync.receivePolicy.scope {
                if motorsport.events.isEmpty {
                    Text("No Motorsport events on this device yet. Sync metadata first to pick events.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(motorsport.events) { event in
                        let isIncluded = selectedIDs.contains(event.id)
                        Button {
                            var updated = selectedIDs
                            if isIncluded {
                                updated.removeAll { $0 == event.id }
                            } else {
                                updated.append(event.id)
                            }
                            sync.receivePolicy.scope = .selectedEvents(updated)
                        } label: {
                            HStack {
                                Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isIncluded ? Theme.accent : Theme.textSecondary)
                                Text(event.name)
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text(event.dateSummary)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Selective Sync (This Device Only)")
        } footer: {
            Text("\(sync.receivePolicy.scope.summary) Tightening this filter never deletes photos already stored on this device.")
        }
    }

    private var p2pPairingSection: some View {
        Section {
            Button {
                transport.startAdvertisingAndBrowsing()
                Task {
                    if transport.listeningPort == nil {
                        for _ in 0..<8 {
                            try? await Task.sleep(nanoseconds: 100_000_000)
                            if transport.listeningPort != nil { break }
                        }
                    }
                    activePairingPayload = sync.generatePairingPayload()
                }
            } label: {
                Label("Show Pairing QR & Code (Share to Other Device)", systemImage: "qrcode")
            }

            Button {
                showQRScanner = true
            } label: {
                Label("Scan Pairing QR Code with Camera", systemImage: "qrcode.viewfinder")
            }
            .disabled(isCompletingPairing)

            Button {
                pastedPairingText = ""
                showAcceptPairingSheet = true
            } label: {
                Label("Enter Pairing Code / Paste QR Payload", systemImage: "link.badge.plus")
            }
            .disabled(isCompletingPairing)
        } header: {
            Text("Direct P2P Encrypted Sync (iPhone ↔ iPad)")
        } footer: {
            Text("Uses Curve25519 + pairing-key HMAC authentication + ChaChaPoly encryption over Bonjour, Peer-to-Peer Wi-Fi, and direct local LAN.")
        }
    }

    private var nearbyPeersSection: some View {
        Section("Nearby PhotoForge Devices (\(transport.discoveredPeers.count))") {
            if transport.discoveredPeers.isEmpty {
                Text("Open Catalog Sync on your other iPhone or iPad on the same Wi-Fi/Hotspot to discover it automatically.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(transport.discoveredPeers) { discovered in
                    let paired = sync.pairedPeers.first(where: { $0.id == discovered.deviceID })
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(discovered.name)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                            Text(paired != nil ? "Paired · Ready to sync" : "Not paired yet")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(paired != nil ? Theme.success : Theme.textSecondary)
                        }
                        Spacer()
                        if let paired {
                            Button("Sync Now") {
                                sync.syncWithPeer(paired, endpoint: discovered.endpoint)
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
            }
        }
    }

    private var pairedDevicesSection: some View {
        Section {
            if sync.pairedPeers.isEmpty {
                Text("No paired devices yet.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(sync.pairedPeers) { peer in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(peer.name)
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                            Spacer()
                            if let last = peer.lastSyncAt {
                                Text(last, style: .relative)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }

                        Toggle(
                            "Sync Server Passwords & SSH Keys (Encrypted P2P Only)",
                            isOn: Binding(
                                get: { peer.syncServerCredentialsOverP2P },
                                set: { sync.updatePeerCredentialSync(peerID: peer.id, enabled: $0) }
                            )
                        )
                        .font(.system(size: 12, design: .rounded))

                        if let match = transport.discoveredPeers.first(where: { $0.deviceID == peer.id }) {
                            Button("Sync Now with \(peer.name)") {
                                sync.syncWithPeer(peer, endpoint: match.endpoint)
                            }
                            .buttonStyle(PrimaryButtonStyle())
                        } else if let host = peer.lastKnownHost,
                                  let portVal = peer.lastKnownPort,
                                  let nwPort = NWEndpoint.Port(rawValue: portVal) {
                            Button("Sync Now with \(peer.name) (\(host))") {
                                sync.syncWithPeer(
                                    peer,
                                    endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort)
                                )
                            }
                            .buttonStyle(PrimaryButtonStyle())
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions {
                        Button("Unpair", role: .destructive) {
                            sync.removePeer(peerID: peer.id)
                        }
                    }
                }
            }
        } header: {
            Text("Paired Devices (\(sync.pairedPeers.count))")
        }
    }

    private var nasHubSection: some View {
        Section {
            if servers.profiles.isEmpty {
                Text("Add an SMB, SFTP, or WebDAV server in the Servers tab to use NAS Hub sync.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Picker("NAS Server", selection: $sync.nasConfig.serverID) {
                    Text("Not Selected").tag(UUID?.none)
                    ForEach(servers.profiles) { profile in
                        Text("\(profile.displayName) (\(profile.kind.rawValue.uppercased()))").tag(UUID?.some(profile.id))
                    }
                }

                TextField("Sync Folder Path", text: $sync.nasConfig.remoteFolderPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Toggle("Sync Missing Photo Originals via NAS", isOn: $sync.nasConfig.syncOriginalPhotos)

                Button {
                    sync.syncWithNASHub()
                } label: {
                    Label("Sync Catalog via NAS Hub", systemImage: "server.rack")
                }
                .disabled(sync.nasConfig.serverID == nil || sync.isSyncing)

                if let nasStatus = sync.nasConfig.lastStatus {
                    Text(nasStatus)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        } header: {
            Text("NAS Hub Sync (Zero Secrets)")
        } footer: {
            Text("Stores append-only device changelogs and SHA-256 photo objects on your NAS so iPhone and iPad don't need to be awake at the same time. Keychain passwords and SSH keys are NEVER written to NAS.")
        }
    }

    private var recentlyDeletedSection: some View {
        Section("Deleted Photos & Sync Recovery") {
            NavigationLink {
                RecentlyDeletedView()
            } label: {
                HStack {
                    Label("Recently Deleted", systemImage: "trash")
                    Spacer()
                    Pill(
                        text: "\(trash.entries.count)",
                        tone: trash.entries.isEmpty ? Theme.textSecondary : Theme.accent
                    )
                }
            }
        }
    }

    // MARK: - Pairing Sheets

    private func pairingCodeSheet(_ payload: SyncPairingPayload) -> some View {
        let encoded = payload.encodedQRString() ?? ""
        return NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text("Pair \(payload.deviceName)")
                        .font(.title3.bold())
                    if let qr = generateQRCode(from: encoded) {
                        Image(uiImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 210, height: 210)
                            .padding(12)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                    }
                    Text("Verification Code: \(payload.code6)")
                        .font(.system(size: 20, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)

                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text("Waiting for other device to connect on Wi-Fi…")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Text("Copy this pairing token and paste it on your second device on the same Wi-Fi/Hotspot. Both devices will confirm pairing automatically.")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)

                    Button("Copy Pairing Payload") {
                        UIPasteboard.general.string = encoded
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Button("Done") {
                        activePairingPayload = nil
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Pair Device")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var acceptPairingSheet: some View {
        NavigationStack {
            Form {
                Section("Paste Pairing Payload from Other Device") {
                    TextField("photoforge-pair://v1/…", text: $pastedPairingText, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    Button {
                        completePairing(fromRawPayload: pastedPairingText)
                    } label: {
                        HStack {
                            if isCompletingPairing {
                                ProgressView().controlSize(.small)
                                Text("Confirming Pairing on Both Devices…")
                            } else {
                                Text("Pair Device")
                            }
                        }
                    }
                    .disabled(isCompletingPairing || pastedPairingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Accept Pairing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { showAcceptPairingSheet = false }
                        .disabled(isCompletingPairing)
                }
            }
        }
    }

    private func completePairing(fromRawPayload raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = SyncPairingPayload.decode(qrString: trimmed) else {
            pairingAlert = "Could not decode pairing payload. Scan or copy the complete pairing QR code from the other device."
            return
        }
        if decoded.deviceID == DeviceIdentityStore.currentDeviceID {
            pairingAlert = "That pairing payload belongs to this same device."
            return
        }
        guard let peer = sync.acceptPairing(payload: decoded) else {
            return
        }
        transport.startAdvertisingAndBrowsing()
        isCompletingPairing = true

        Task {
            defer { isCompletingPairing = false }
            let directHints = decoded.hostHints ?? []
            let hasDirectHint = !directHints.isEmpty && decoded.port != nil

            // Give Bonjour a brief window to resolve TXT records (shorter when we already have direct LAN IP:port in the QR).
            var match = transport.discoveredPeers.first(where: { $0.deviceID == decoded.deviceID })
            if match == nil {
                let maxPolls = hasDirectHint ? 6 : 18
                for _ in 0..<maxPolls {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if let found = transport.discoveredPeers.first(where: { $0.deviceID == decoded.deviceID }) {
                        match = found
                        break
                    }
                }
            }

            var confirmedOnPeer = false
            var failureDetail: String?
            do {
                let confirmedEndpoint = try await transport.performPairingConfirmation(
                    with: peer,
                    preferredEndpoint: match?.endpoint,
                    hostHints: directHints,
                    port: decoded.port
                )
                sync.updatePeerEndpoint(
                    peerID: peer.id,
                    host: confirmedEndpoint.host,
                    port: confirmedEndpoint.port
                )
                confirmedOnPeer = true
            } catch {
                failureDetail = error.localizedDescription
                AppDiagnostics.recordError("sync.p2p_pair_confirm_failed", error: error)
            }

            showAcceptPairingSheet = false
            if confirmedOnPeer {
                pairingAlert = "Paired with \(decoded.deviceName) on both devices (code \(decoded.code6))."
            } else {
                let reason = failureDetail.map { " (\($0))" } ?? ""
                pairingAlert = "Saved \(decoded.deviceName) on this device, but couldn't reach it on Wi-Fi yet\(reason). Keep Catalog Sync open on \(decoded.deviceName) on the same Wi-Fi/Hotspot, confirm Local Network permission is enabled in iOS Settings for PhotoForge on both devices, and tap Sync Now."
            }
        }
    }

    private func generateQRCode(from text: String) -> UIImage? {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 7, y: 7))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

extension SyncPairingPayload: Identifiable {
    var id: String { "\(deviceID)-\(code6)" }
}

struct RecentlyDeletedView: View {
    @ObservedObject private var trash = RecentlyDeletedStore.shared
    @State private var statusBanner: String?

    var body: some View {
        List {
            if let statusBanner {
                Section {
                    Text(statusBanner)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.success)
                }
            }

            if trash.entries.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "trash.slash")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.textSecondary)
                        Text("Recently Deleted is Empty")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                        Text("Photos removed via Catalog Sync tombstones are kept here for 30 days before permanent purge.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
            } else {
                Section {
                    ForEach(trash.entries) { entry in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.filename)
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                Text("\(entry.byteSize.byteString) · Deletes in \(entry.daysRemaining)d")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Button("Restore") {
                                do {
                                    let url = try trash.restore(entryID: entry.id)
                                    try? MotorsportLibrary.shared.refreshPhotos()
                                    statusBanner = "Restored \(url.lastPathComponent)"
                                } catch {
                                    statusBanner = error.localizedDescription
                                }
                            }
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete Now", role: .destructive) {
                                trash.deletePermanently(entryID: entry.id)
                            }
                        }
                    }
                } header: {
                    Text("30-Day Recovery Queue (\(trash.entries.count))")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Recently Deleted")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Purge Expired") {
                    let count = trash.purgeExpired()
                    statusBanner = count == 0 ? "No expired items to purge." : "Purged \(count) expired item(s)."
                }
            }
        }
    }
}
