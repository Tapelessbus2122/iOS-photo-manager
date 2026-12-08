import SwiftUI
import UIKit

struct ServersView: View {
    @EnvironmentObject private var servers: ServerStore
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var featureFlags = FeatureFlags.shared
    @State private var draft: ServerProfile?

    var body: some View {
        List {
            Section {
                ForEach(servers.profiles) { profile in
                    Button {
                        draft = profile
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: profile.kind.symbol)
                                .font(.system(size: 17))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 38, height: 38)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surfaceRaised))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.displayName)
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(profile.subtitle)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            servers.delete(profile)
                        } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            } footer: {
                Text("Credentials and SSH keys are stored in the iOS keychain. Plain FTP is unencrypted; use FTPS or SFTP (password or SSH key) for encrypted transfers.")
                    .font(.system(size: 11, design: .rounded))
            }

            if featureFlags.catalogSyncEnabled {
                Section("Catalog Sync") {
                    NavigationLink {
                        CatalogSyncView()
                    } label: {
                        Label("iPhone & iPad Catalog Sync", systemImage: "arrow.triangle.2.circlepath.circle")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { AppAppearanceBackground(appearance: .shared) }
        .navigationTitle("Servers")
        .tint(appearance.accentColor)
        .toolbar {
            AppSettingsToolbar()
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    var profile = ServerProfile()
                    profile.kind = .smb
                    profile.port = ServerKind.smb.defaultPort
                    draft = profile
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(item: $draft) { profile in
            ServerEditor(profile: profile)
                .environmentObject(servers)
        }
        .overlay {
            if servers.profiles.isEmpty {
                ContentUnavailableView {
                    Label("No servers", systemImage: "server.rack")
                } description: {
                    Text("Add an SMB share, an FTP or SFTP server, or a WebDAV endpoint.")
                }
            }
        }
    }
}

struct ServerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var servers: ServerStore

    @State private var profile: ServerProfile
    @State private var password: String
    @State private var sshPrivateKey: String
    @State private var showKeyImporter = false
    @State private var generatedPublicKey: String?
    @State private var keyImportError: String?
    @State private var copiedPublicKey = false
    @State private var testing = false
    @State private var testMessage: String?
    @State private var testSucceeded: Bool?
    @State private var sftpHostKeyChallenge: SFTPHostKeyChallenge?

    init(profile: ServerProfile) {
        _profile = State(initialValue: profile)
        _password = State(initialValue: Keychain.secret(for: profile.id.uuidString))
        _sshPrivateKey = State(initialValue: ServerStore.shared.sshPrivateKey(for: profile))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Name", text: $profile.name)
                    Picker("Protocol", selection: $profile.kind) {
                        ForEach(ServerKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .onChange(of: profile.kind) { _, newValue in
                        profile.port = newValue == .ftp ? profile.ftpTLSMode.defaultPort : newValue.defaultPort
                        profile.useTLS = newValue == .webdav
                    }
                    if profile.kind == .ftp {
                        Picker("Security", selection: $profile.ftpTLSMode) {
                            ForEach(FTPTLSMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .onChange(of: profile.ftpTLSMode) { oldMode, newMode in
                            if profile.port == oldMode.defaultPort {
                                profile.port = newMode.defaultPort
                            }
                        }
                    }
                    TextField("Host", text: $profile.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Port", value: $profile.port, format: .number)
                        .keyboardType(.numberPad)
                    if profile.kind == .smb {
                        TextField("Domain (optional)", text: $profile.smbDomain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                Section("Account") {
                    TextField("Username", text: $profile.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if profile.kind == .sftp {
                        Picker("Authentication", selection: $profile.sftpAuthMode) {
                            ForEach(SFTPAuthMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    if profile.kind != .sftp || profile.sftpAuthMode == .password {
                        SecureField("Password", text: $password)
                    } else {
                        if let derivedPublic = generatedPublicKey ?? SSHKeyUtility.publicKeyOpenSSH(fromPrivateKeyPEM: sshPrivateKey) {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("SSH key loaded", systemImage: "checkmark.seal.fill")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.success)
                                Text(derivedPublic)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                                Button {
                                    UIPasteboard.general.string = derivedPublic
                                    copiedPublicKey = true
                                } label: {
                                    Label(copiedPublicKey ? "Public Key Copied" : "Copy Public Key",
                                          systemImage: copiedPublicKey ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                }
                            }
                            .padding(.vertical, 4)
                        } else if !sshPrivateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Private key data present (format unrecognized)")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.danger)
                        } else {
                            Text("No SSH private key loaded.")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }

                        Button {
                            showKeyImporter = true
                        } label: {
                            Label("Import Private Key File", systemImage: "key.horizontal")
                        }

                        Button {
                            if let text = UIPasteboard.general.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                sshPrivateKey = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                generatedPublicKey = SSHKeyUtility.publicKeyOpenSSH(fromPrivateKeyPEM: sshPrivateKey)
                                copiedPublicKey = false
                                keyImportError = nil
                            } else {
                                keyImportError = "Clipboard is empty."
                            }
                        } label: {
                            Label("Paste Key from Clipboard", systemImage: "doc.on.clipboard")
                        }

                        Button {
                            let pair = SSHKeyUtility.generateEd25519KeyPair()
                            sshPrivateKey = pair.privateKeyPEM
                            generatedPublicKey = pair.publicKeyOpenSSH
                            copiedPublicKey = false
                            keyImportError = nil
                        } label: {
                            Label("Generate New Ed25519 Key", systemImage: "wand.and.stars")
                        }

                        if !sshPrivateKey.isEmpty {
                            Button("Clear SSH Key", role: .destructive) {
                                sshPrivateKey = ""
                                generatedPublicKey = nil
                                copiedPublicKey = false
                                keyImportError = nil
                            }
                        }

                        if let keyImportError {
                            Text(keyImportError)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Theme.danger)
                        }
                    }
                }

                Section("Path") {
                    TextField(profile.kind == .smb ? "/share/folder" : "/folder", text: $profile.basePath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if profile.kind == .webdav {
                        Toggle("HTTPS", isOn: $profile.useTLS)
                    }
                }

                Section {
                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            if testing { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(testing || profile.host.isEmpty)
                    if let testMessage {
                        Text(testMessage)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(testSucceeded == true ? Theme.success : Theme.danger)
                    }
                    if let challenge = sftpHostKeyChallenge {
                        Text("SSH fingerprint: \(challenge.fingerprint)")
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                        if let previousFingerprint = challenge.previousFingerprint {
                            Text("Previously trusted fingerprint: \(previousFingerprint)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.danger)
                                .textSelection(.enabled)
                        }
                        Text(challenge.previousFingerprint == nil
                             ? "Verify this fingerprint with your server administrator before trusting it."
                             : "Verify the new fingerprint with your server administrator before replacing the trusted key.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Button(challenge.previousFingerprint == nil ? "Trust SSH host key" : "Trust changed SSH host key") {
                            profile.sftpHostKey = challenge.openSSHKey
                            sftpHostKeyChallenge = nil
                            Task { await testConnection() }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(servers.profiles.contains(where: { $0.id == profile.id }) ? "Edit server" : "New server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        servers.upsert(profile, password: password, sshPrivateKey: sshPrivateKey)
                        dismiss()
                    }
                    .disabled(profile.host.isEmpty)
                }
            }
            .sheet(isPresented: $showKeyImporter) {
                DocumentPicker(multiple: false, onPick: { urls in
                    showKeyImporter = false
                    guard let url = urls.first else { return }
                    defer { try? FileManager.default.removeItem(at: url) }
                    do {
                        let contents = try String(contentsOf: url, encoding: .utf8)
                        sshPrivateKey = contents.trimmingCharacters(in: .whitespacesAndNewlines)
                        generatedPublicKey = SSHKeyUtility.publicKeyOpenSSH(fromPrivateKeyPEM: sshPrivateKey)
                        copiedPublicKey = false
                        keyImportError = nil
                    } catch {
                        keyImportError = "Could not read key file: \(error.localizedDescription)"
                    }
                }, onCancel: {
                    showKeyImporter = false
                })
            }
        }
    }

    private func testConnection() async {
        testing = true
        sftpHostKeyChallenge = nil
        defer { testing = false }
        let provider = RemoteProviderFactory.make(profile: profile,
                                                  password: password,
                                                  sshPrivateKey: sshPrivateKey)
        do {
            try await provider.connect()
            let items = try await provider.list(path: profile.basePath.isEmpty ? "/" : profile.basePath)
            testSucceeded = true
            testMessage = "Connected. \(items.count) item\(items.count == 1 ? "" : "s") found."
        } catch let challenge as SFTPHostKeyChallenge {
            testSucceeded = false
            testMessage = challenge.errorDescription
            sftpHostKeyChallenge = challenge
        } catch {
            testSucceeded = false
            testMessage = error.localizedDescription
        }
        await provider.disconnect()
    }
}
