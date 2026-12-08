import Foundation

struct NASHubCatalogDocument: Codable, @unchecked Sendable {
    var deviceID: String
    var deviceName: String
    var updatedAt: Date
    var changes: [SyncChangeRecord]
    var annotations: [String: PhotoAnnotation]
    var motorsportProfile: MotorsportProfile?
    var motorsportPresets: [MotorsportMetadataPreset]
    var workflows: [WorkflowDefinition]
    var cubeSnapshot: CubeLUTLibrarySnapshot?
    var backupPresets: [BackupPreset]
    var gearSnapshot: GearPlannerSnapshot?
    var serverProfiles: [ServerProfile] // non-secret ServerProfile metadata ONLY
    var availablePhotoHashes: [String: String] // photo relative paths ONLY (no videos)
}

@MainActor
enum NASHubSyncTransport {
    static func sync(
        config: NASHubSyncConfig,
        server: ServerProfile,
        jobContext: JobExecutionContext?
    ) async throws -> (appliedChanges: Int, transferredPhotos: Int) {
        let provider = ServerStore.shared.provider(for: server)
        try await provider.connect()

        let base = RemotePath.normalized(config.remoteFolderPath)
        let changelogsDir = RemotePath.join(base, "changelogs")
        let objectsDir = RemotePath.join(base, "objects")

        try await ensureRemoteDirectory(base, provider: provider)
        try await ensureRemoteDirectory(changelogsDir, provider: provider)
        try await ensureRemoteDirectory(objectsDir, provider: provider)

        await jobContext?.updateProgress(0.15, 0, 1, "Reading remote catalog changelogs…", nil, nil)

        // 1. Download and merge all other devices' catalog documents (NEVER reading/writing secrets)
        let changelogEntries = (try? await provider.list(path: changelogsDir)) ?? []
        let myDeviceID = DeviceIdentityStore.currentDeviceID
        var totalApplied = 0
        var downloadedPhotos = 0
        var wantedPhotoHashes: [String: String] = [:]

        for entry in changelogEntries where !entry.isDirectory && entry.name.hasSuffix(".json") {
            let remoteDeviceID = String(entry.name.dropLast(5))
            guard remoteDeviceID != myDeviceID else { continue }
            let tempFile = FileManager.default.temporaryDirectory
                .appendingPathComponent("PhotoForge-NASSync-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: tempFile) }

            try await provider.download(path: entry.path, to: tempFile) { _ in }
            let data = try Data(contentsOf: tempFile)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let doc = try decoder.decode(NASHubCatalogDocument.self, from: data)

            // Convert NASHubCatalogDocument -> PeerSyncCatalogPayload with ZERO Keychain secrets!
            let sanitizedPayload = PeerSyncCatalogPayload(
                deviceID: doc.deviceID,
                deviceName: doc.deviceName,
                changes: doc.changes,
                annotations: doc.annotations,
                motorsportProfile: doc.motorsportProfile,
                motorsportPresets: doc.motorsportPresets,
                workflows: doc.workflows,
                cubeSnapshot: doc.cubeSnapshot,
                backupPresets: doc.backupPresets,
                gearSnapshot: doc.gearSnapshot,
                serverProfiles: doc.serverProfiles,
                keychainSecrets: nil,
                availablePhotoHashes: doc.availablePhotoHashes.filter { !PhotoFileFormat.isVideo($0.key) }
            )
            let outcome = try await CatalogSyncEngine.shared.applyIncomingPeerPayload(
                sanitizedPayload,
                trustSecretsFromPeer: false
            )
            totalApplied += outcome.appliedCount
            for relPath in outcome.missingPhotoPaths where !PhotoFileFormat.isVideo(relPath) {
                if let sha = doc.availablePhotoHashes[relPath] {
                    wantedPhotoHashes[relPath] = sha
                }
            }
        }

        // 2. Upload local non-secret catalog document
        await jobContext?.updateProgress(0.45, 0, 1, "Uploading catalog changelog…", nil, nil)
        let localDoc = try await CatalogSyncEngine.shared.buildNASDocument()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(localDoc)

        let tempUpload = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-NASSyncUp-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempUpload) }
        try encoded.write(to: tempUpload, options: .atomic)
        let myRemoteChangelogPath = RemotePath.join(changelogsDir, "\(myDeviceID).json")
        try await provider.upload(localURL: tempUpload, to: myRemoteChangelogPath) { _ in }

        // 3. Object sync for missing PHOTO originals ONLY (never videos, never secrets)
        if config.syncOriginalPhotos {
            let remoteObjects = Set(((try? await provider.list(path: objectsDir)) ?? []).map(\.name))

            for (idx, pair) in localDoc.availablePhotoHashes.sorted(by: { $0.key < $1.key }).enumerated() {
                if Task.isCancelled || jobContext?.taskHandle.isCancelled == true { break }
                try await jobContext?.waitIfPaused(true)
                let (relPath, sha) = pair
                guard !PhotoFileFormat.isVideo(relPath) else { continue }
                let objectName = "\(sha).bin"
                if !remoteObjects.contains(objectName) {
                    if let (data, verifiedSHA) = try? CatalogSyncEngine.shared.loadLocalPhotoObject(relativePath: relPath),
                       verifiedSHA == sha {
                        let tmpObj = FileManager.default.temporaryDirectory
                            .appendingPathComponent("PhotoForge-ObjUp-\(UUID().uuidString).bin")
                        defer { try? FileManager.default.removeItem(at: tmpObj) }
                        try data.write(to: tmpObj, options: .atomic)
                        try await provider.upload(localURL: tmpObj, to: RemotePath.join(objectsDir, objectName)) { _ in }
                    }
                }
                if idx % 10 == 0 {
                    await jobContext?.updateProgress(0.65, idx, localDoc.availablePhotoHashes.count, "Syncing photo objects…", nil, nil)
                }
            }

            for (relPath, sha) in wantedPhotoHashes where !PhotoFileFormat.isVideo(relPath) {
                if Task.isCancelled || jobContext?.taskHandle.isCancelled == true { break }
                try await jobContext?.waitIfPaused(true)
                let remoteObjPath = RemotePath.join(objectsDir, "\(sha).bin")
                let tmpDown = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-ObjDown-\(UUID().uuidString).bin")
                defer { try? FileManager.default.removeItem(at: tmpDown) }
                do {
                    try await provider.download(path: remoteObjPath, to: tmpDown) { _ in }
                    let data = try Data(contentsOf: tmpDown)
                    if try CatalogSyncEngine.shared.saveIncomingPhotoObject(relativePath: relPath, expectedSHA256: sha, data: data) {
                        downloadedPhotos += 1
                    }
                } catch {
                    continue
                }
            }
        }

        return (totalApplied, downloadedPhotos)
    }

    private static func ensureRemoteDirectory(_ path: String, provider: RemoteProvider) async throws {
        let components = RemotePath.normalized(path)
            .split(separator: "/")
            .map(String.init)
        var current = ""
        for comp in components {
            current += "/" + comp
            let existing = (try? await provider.list(path: RemotePath.parent(of: current))) ?? []
            if !existing.contains(where: { $0.isDirectory && $0.name == comp }) {
                try await provider.createDirectory(path: current)
            }
        }
    }
}
