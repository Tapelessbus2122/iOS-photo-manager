import SwiftUI

private struct CardPhotoCandidate: Identifiable, Sendable {
    let url: URL
    let name: String
    let size: Int64
    let isRAW: Bool

    var id: String { url.path }
}

private struct CardScanSnapshot: Sendable {
    let subfolders: [RemoteItem]
    let candidates: [CardPhotoCandidate]

    var totalBytes: Int64 {
        candidates.reduce(0) { $0 + $1.size }
    }

    var rawCount: Int {
        candidates.filter(\.isRAW).count
    }

    var videoCount: Int {
        candidates.filter { PhotoFileFormat.isVideo($0.name) }.count
    }

    var jpegCount: Int {
        max(0, candidates.count - rawCount - videoCount)
    }
}

struct MotorsportCardIngestView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var drives: ExternalDriveStore
    @EnvironmentObject private var library: MotorsportLibrary

    @State private var selectedDriveID: UUID?
    @State private var currentPath: String = "/"
    @State private var includeSubfolders = true
    @State private var skipDuplicates = true
    @State private var isScanning = false
    @State private var isIngesting = false
    @State private var snapshot = CardScanSnapshot(subfolders: [], candidates: [])
    @State private var errorMessage: String?

    private static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"
    ]

    private nonisolated static var supportedExtensions: Set<String> {
        if FeatureFlags.isVideoSupportEnabled {
            return PhotoFileFormat.allMediaExtensionsLower
        }
        return [
            "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2",
            "tif", "tiff", "jpg", "jpeg", "heic", "heif", "hif", "png"
        ]
    }

    private var selectedDrive: ExternalDrive? {
        if let selectedDriveID,
           let match = drives.drives.first(where: { $0.id == selectedDriveID }) {
            return match
        }
        return drives.drives.first
    }

    var body: some View {
        NavigationStack {
            List {
                driveSection
                if selectedDrive != nil {
                    folderSection
                    summarySection
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle("Card / Drive Ingest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .disabled(isIngesting)
                }
            }
            .onAppear {
                if selectedDriveID == nil {
                    selectedDriveID = drives.drives.first?.id
                }
                if selectedDrive != nil {
                    Task { await selectDriveInitialPathAndScan() }
                }
            }
            .alert("Card Ingest",
                   isPresented: Binding(get: { errorMessage != nil },
                                        set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Sections

    private var driveSection: some View {
        Section {
            if drives.drives.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No external drives mounted")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Plug in an SD/CFexpress reader or USB-C SSD, then mount it below to ingest directly into \(library.selectedSession?.name ?? "this session").")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 4)
            } else {
                Picker("Drive / Card", selection: Binding(
                    get: { selectedDrive?.id ?? UUID() },
                    set: { newID in
                        selectedDriveID = newID
                        currentPath = "/"
                        Task { await selectDriveInitialPathAndScan() }
                    }
                )) {
                    ForEach(drives.drives) { drive in
                        Label(drive.name, systemImage: "externaldrive").tag(drive.id)
                    }
                }
                .disabled(isScanning || isIngesting)
            }

            Button {
                mountNewCard()
            } label: {
                Label("Mount Card / External Drive", systemImage: "externaldrive.badge.plus")
                    .foregroundStyle(Theme.accent)
            }
            .disabled(isScanning || isIngesting)
        } header: {
            SectionLabel(text: "Source media")
        }
    }

    private var folderSection: some View {
        Section {
            HStack {
                Label(currentPath == "/" ? "Root (/)" : currentPath, systemImage: "folder.fill")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if isScanning {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                }
            }

            if currentPath != "/" {
                Button {
                    currentPath = RemotePath.parent(of: currentPath)
                    Task { await scanSelectedFolder() }
                } label: {
                    Label("Up one level", systemImage: "arrow.up.left")
                        .foregroundStyle(Theme.accent)
                }
                .disabled(isScanning || isIngesting)
            }

            ForEach(snapshot.subfolders) { folder in
                Button {
                    currentPath = folder.path
                    Task { await scanSelectedFolder() }
                } label: {
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(Theme.accent)
                        Text(folder.name)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .disabled(isScanning || isIngesting)
            }

            Toggle("Include subfolders", isOn: $includeSubfolders)
                .font(.system(size: 13, design: .rounded))
                .disabled(isScanning || isIngesting)
                .onChange(of: includeSubfolders) { _, _ in
                    Task { await scanSelectedFolder() }
                }
        } header: {
            SectionLabel(text: "Card folder")
        }
    }

    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(snapshot.candidates.count) item\(snapshot.candidates.count == 1 ? "" : "s") found")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                if !snapshot.candidates.isEmpty {
                    let videoPart = snapshot.videoCount > 0 ? " · \(snapshot.videoCount) Video" : ""
                    Text("\(snapshot.rawCount) RAW · \(snapshot.jpegCount) JPEG/HEIF\(videoPart) · \(snapshot.totalBytes.byteString)")
                        .font(.system(size: 12, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.vertical, 4)

            Toggle("Skip duplicates already in library", isOn: $skipDuplicates)
                .font(.system(size: 13, design: .rounded))
                .disabled(isIngesting)

            Button {
                Task { await startIngest() }
            } label: {
                if isIngesting {
                    HStack(spacing: 8) {
                        ProgressView().tint(.black)
                        Text(library.importStatus.isEmpty ? "Ingesting & verifying…" : library.importStatus)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                } else {
                    Label(
                        "Ingest \(snapshot.candidates.count) Photo\(snapshot.candidates.count == 1 ? "" : "s") (SHA-256)",
                        systemImage: "square.and.arrow.down"
                    )
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(snapshot.candidates.isEmpty || isScanning || isIngesting || library.selectedSession == nil)
        } header: {
            SectionLabel(text: "Ingest to \(library.selectedSession?.name ?? "Session")")
        } footer: {
            Text("Copies files directly from the card using SHA-256 verification. Source files on the card are never modified or deleted.")
        }
    }

    // MARK: - Actions

    @MainActor
    private func mountNewCard() {
        let presented = DrivePicker.present { outcome in
            switch outcome {
            case .picked(let url):
                do {
                    try drives.register(url: url)
                    selectedDriveID = drives.drives.last?.id
                    currentPath = "/"
                    Task { await selectDriveInitialPathAndScan() }
                } catch {
                    errorMessage = error.localizedDescription
                }
            case .emptySelection:
                errorMessage = SigningIdentity.folderAccessWarning
                    ?? "iOS did not grant access to that folder. Select the card root or DCIM folder again."
            case .cancelled:
                if let warning = SigningIdentity.folderAccessWarning {
                    errorMessage = warning
                }
            }
        }
        if !presented {
            errorMessage = "PhotoForge could not open the folder picker. Try again."
        }
    }

    @MainActor
    private func selectDriveInitialPathAndScan() async {
        guard let drive = selectedDrive else { return }
        if currentPath == "/" {
            do {
                _ = try ExternalDriveStore.shared.beginAccess(drive)
                defer { ExternalDriveStore.shared.endAccess(drive) }
                let rootURL = try LocalStore.localURL(path: "/", in: .external(drive))
                let dcimURL = rootURL.appendingPathComponent("DCIM", isDirectory: true)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dcimURL.path, isDirectory: &isDir), isDir.boolValue {
                    currentPath = "/DCIM"
                }
            } catch {
                // Keep "/" if DCIM check fails; scanSelectedFolder will report any access error.
            }
        }
        await scanSelectedFolder()
    }

    @MainActor
    private func scanSelectedFolder() async {
        guard let drive = selectedDrive else { return }
        isScanning = true
        defer { isScanning = false }

        do {
            _ = try ExternalDriveStore.shared.beginAccess(drive)
            defer { ExternalDriveStore.shared.endAccess(drive) }
            let targetURL = try LocalStore.localURL(path: currentPath, in: .external(drive))
            let basePath = currentPath
            let recursive = includeSubfolders

            let result = try await Task.detached(priority: .userInitiated) { () throws -> CardScanSnapshot in
                try Self.scanFolder(at: targetURL, relativeBasePath: basePath, recursive: recursive)
            }.value
            snapshot = result
        } catch {
            snapshot = CardScanSnapshot(subfolders: [], candidates: [])
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func startIngest() async {
        guard let drive = selectedDrive, !snapshot.candidates.isEmpty else { return }
        isIngesting = true
        defer { isIngesting = false }

        do {
            let urls = snapshot.candidates.map(\.url)
            _ = try library.enqueueCardIngest(
                drive: drive,
                urls: urls,
                skipDuplicates: skipDuplicates
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private nonisolated static func scanFolder(at folderURL: URL,
                                               relativeBasePath: String,
                                               recursive: Bool) throws -> CardScanSnapshot {
        let fileManager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let immediate = try fileManager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )

        var subfolders: [RemoteItem] = []
        var candidates: [CardPhotoCandidate] = []
        var pendingDirs: [URL] = []

        for url in immediate {
            let values = try? url.resourceValues(forKeys: keys)
            if values?.isDirectory == true {
                let childPath = RemotePath.join(relativeBasePath, url.lastPathComponent)
                subfolders.append(
                    RemoteItem(name: url.lastPathComponent, path: childPath, isDirectory: true, size: 0, modified: nil)
                )
                if recursive && values?.isSymbolicLink != true {
                    pendingDirs.append(url)
                }
            } else {
                let ext = url.pathExtension.lowercased()
                if supportedExtensions.contains(ext) {
                    candidates.append(
                        CardPhotoCandidate(
                            url: url,
                            name: url.lastPathComponent,
                            size: Int64(values?.fileSize ?? 0),
                            isRAW: rawExtensions.contains(ext)
                        )
                    )
                }
            }
        }

        while let dir = pendingDirs.popLast() {
            let entries = try fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
            for entry in entries {
                let values = try? entry.resourceValues(forKeys: keys)
                if values?.isDirectory == true {
                    if values?.isSymbolicLink != true {
                        pendingDirs.append(entry)
                    }
                } else {
                    let ext = entry.pathExtension.lowercased()
                    if supportedExtensions.contains(ext) {
                        candidates.append(
                            CardPhotoCandidate(
                                url: entry,
                                name: entry.lastPathComponent,
                                size: Int64(values?.fileSize ?? 0),
                                isRAW: rawExtensions.contains(ext)
                            )
                        )
                    }
                }
            }
        }

        subfolders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        candidates.sort { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        return CardScanSnapshot(subfolders: subfolders, candidates: candidates)
    }
}
