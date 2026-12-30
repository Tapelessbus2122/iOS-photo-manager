import AVKit
import SwiftUI

struct VideoReviewView: View {
    let item: RemoteItem
    let location: StorageLocation
    var motorsportEventID: UUID? = nil
    var motorsportSessionID: UUID? = nil
    var onAnnotationSaved: (() -> Void)? = nil

    @ObservedObject private var motorsport = MotorsportLibrary.shared
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var localPlayableURL: URL?
    @State private var temporaryDownloadURL: URL?
    @State private var acquiredDrive: ExternalDrive?
    @State private var isLoading = true
    @State private var downloadProgress: Double = 0
    @State private var loadError: String?

    @State private var videoMetadata: VideoClipMetadata?
    @State private var companionNames: [String] = []

    @State private var isPlaying = false
    @State private var currentTime: Double = 0
    @State private var isScrubbing = false
    @State private var playbackRate: Float = 1.0
    @State private var timeObserverToken: Any?

    @State private var annotation = PhotoAnnotation()
    @State private var saveNotice: String?

    // Frame grab sheet
    @State private var showFrameGrabSheet = false
    @State private var grabFormat: PhotoExportFormat = .jpeg
    @State private var grabQuality: Double = 0.94
    @State private var isGrabbingFrame = false
    @State private var grabbedFrameURL: URL?
    @State private var showRunWorkflowOnGrab = false

    private let rateOptions: [Float] = [0.25, 0.5, 1.0, 2.0]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                playerSection
                transportControlsCard
                metadataAndCompanionsCard
                cullingAndTagsCard
            }
            .padding(16)
            .padding(.bottom, 40)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showFrameGrabSheet = true
                } label: {
                    Image(systemName: "camera.viewfinder")
                }
                .accessibilityLabel("Grab Full-Res Still Frame")
                .disabled(localPlayableURL == nil)
            }
        }
        .task {
            await loadClip()
        }
        .onDisappear {
            cleanupResources()
        }
        .sheet(isPresented: $showFrameGrabSheet) {
            frameGrabSheet
        }
        .sheet(isPresented: $showRunWorkflowOnGrab) {
            if let grabbedFrameURL {
                RunWorkflowSheet(
                    title: "Frame Grab · \(grabbedFrameURL.lastPathComponent)",
                    inputURLs: [grabbedFrameURL],
                    eventID: motorsportEventID,
                    sessionID: motorsportSessionID
                )
            }
        }
    }

    // MARK: - Player & Transport

    private var playerSection: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black)
                .frame(minHeight: 240, maxHeight: 420)

            if let player {
                VideoPlayer(player: player)
                    .frame(minHeight: 240, maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if isLoading {
                VStack(spacing: 10) {
                    ProgressView(value: downloadProgress > 0 ? downloadProgress : nil)
                        .tint(Theme.accent)
                        .frame(width: 180)
                    Text(location.isLocalFilesystem ? "Loading video…" : "Downloading clip from NAS…")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            } else if let loadError {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(Theme.danger)
                    Text(loadError)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
            }
        }
    }

    private var transportControlsCard: some View {
        let totalDuration = max(videoMetadata?.durationSeconds ?? player?.currentItem?.duration.seconds ?? 0, 0.01)
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(formatTimecode(currentTime))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                    Slider(
                        value: Binding(
                            get: { min(max(currentTime, 0), totalDuration) },
                            set: { newSec in
                                isScrubbing = true
                                currentTime = newSec
                                seek(to: newSec)
                            }
                        ),
                        in: 0...totalDuration,
                        onEditingChanged: { editing in
                            isScrubbing = editing
                        }
                    )
                    .tint(Theme.accent)
                    Text(formatTimecode(totalDuration))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                }

                HStack(spacing: 10) {
                    Button {
                        stepFrame(-1)
                    } label: {
                        Label("-1f", systemImage: "backward.frame.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Button {
                        togglePlayPause()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .frame(width: 34)
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Button {
                        stepFrame(1)
                    } label: {
                        Label("+1f", systemImage: "forward.frame.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }

                HStack(spacing: 8) {
                    Text("Speed")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(rateOptions, id: \.self) { rate in
                        let selected = abs(playbackRate - rate) < 0.01
                        Button(rate == 1 ? "1×" : String(format: "%g×", rate)) {
                            setRate(rate)
                        }
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule().fill(selected ? Theme.accent : Theme.surfaceRaised)
                        )
                        .foregroundStyle(selected ? .black : Theme.textPrimary)
                    }
                    Spacer()
                    if let meta = videoMetadata, meta.isHighFrameRate {
                        Pill(text: "\(Int(meta.nominalFrameRate.rounded()))fps Slow-Mo", tone: Theme.accent)
                    }
                }

                Button {
                    showFrameGrabSheet = true
                } label: {
                    Label("Grab Full-Res Still Frame at \(formatTimecode(currentTime))", systemImage: "camera.viewfinder")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(localPlayableURL == nil)
            }
        }
    }

    private var metadataAndCompanionsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Clip Specs & Sidecars")
                HStack(spacing: 8) {
                    if let res = videoMetadata?.resolutionBadge {
                        Pill(text: res, tone: Theme.textPrimary)
                    }
                    if let fps = videoMetadata?.frameRateBadge {
                        Pill(text: fps, tone: videoMetadata?.isHighFrameRate == true ? Theme.accent : Theme.textSecondary)
                    }
                    if let dur = videoMetadata?.formattedDuration {
                        Pill(text: dur, tone: Theme.textSecondary)
                    }
                    if let cam = videoMetadata?.cameraModel {
                        Pill(text: cam, tone: Theme.accent)
                    }
                }
                if !companionNames.isEmpty {
                    Text("Sony companions preserved: \(companionNames.joined(separator: ", "))")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.success)
                }
            }
        }
    }

    private var cullingAndTagsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Culling & Motorsport Tags")
                    Spacer()
                    if let saveNotice {
                        Text(saveNotice)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.success)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            annotation.rating = (annotation.rating == star) ? 0 : star
                            persistAnnotation()
                        } label: {
                            Image(systemName: star <= annotation.rating ? "star.fill" : "star")
                                .font(.title3)
                                .foregroundStyle(star <= annotation.rating ? Theme.accent : Theme.textSecondary)
                        }
                    }
                    Spacer()
                    Button {
                        annotation.rejected.toggle()
                        persistAnnotation()
                    } label: {
                        Label(annotation.rejected ? "Rejected" : "Keep", systemImage: annotation.rejected ? "xmark.circle.fill" : "checkmark.circle")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }

                TextField("Driver", text: $annotation.driver)
                    .textFieldStyle(.roundedBorder)
                TextField("Car #", text: $annotation.carNumber)
                    .textFieldStyle(.roundedBorder)
                TextField("Track / Corner", text: $annotation.corner)
                    .textFieldStyle(.roundedBorder)
                TextField("Notes", text: $annotation.captureDetails)
                    .textFieldStyle(.roundedBorder)

                Button("Save Video Tags") {
                    persistAnnotation()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    // MARK: - Frame Grab Sheet

    private var frameGrabSheet: some View {
        NavigationStack {
            Form {
                Section("Frame Grab Details") {
                    Text("Timestamp: \(formatTimecode(currentTime))")
                    Picker("Still Format", selection: $grabFormat) {
                        ForEach(PhotoExportFormat.allCases) { fmt in
                            Text(fmt.title).tag(fmt)
                        }
                    }
                    if grabFormat.supportsQuality {
                        VStack(alignment: .leading) {
                            Text("Quality: \(Int((grabQuality * 100).rounded()))%")
                            Slider(value: $grabQuality, in: 0.5...1.0, step: 0.05)
                        }
                    }
                }

                Section("Destination") {
                    Button {
                        Task { await performFrameGrab(destination: .filesExports, openWorkflow: false) }
                    } label: {
                        Label("Save to Files → Exports", systemImage: "folder.badge.plus")
                    }
                    .disabled(isGrabbingFrame)

                    Button {
                        Task { await performFrameGrab(destination: .photoLibrary, openWorkflow: false) }
                    } label: {
                        Label("Save to Photos Library", systemImage: "photo.badge.plus")
                    }
                    .disabled(isGrabbingFrame)

                    if motorsportSessionID != nil {
                        Button {
                            Task { await performFrameGrabToMotorsportSession() }
                        } label: {
                            Label("Add Still to Current Motorsport Session", systemImage: "flag.checkered")
                        }
                        .disabled(isGrabbingFrame)
                    }

                    if FeatureFlags.shared.workflowsEnabled {
                        Button {
                            Task { await performFrameGrab(destination: .filesExports, openWorkflow: true) }
                        } label: {
                            Label("Grab & Run Through Workflow…", systemImage: "flowchart")
                        }
                        .disabled(isGrabbingFrame)
                    }
                }
            }
            .navigationTitle("Frame Grab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { showFrameGrabSheet = false }
                }
            }
        }
    }

    // MARK: - Logic

    private func loadClip() async {
        isLoading = true
        loadError = nil

        var saved = PhotoAnnotationStore.annotation(for: item, in: location)
        saved.mediaType = .video
        annotation = saved

        do {
            let resolvedURL: URL
            switch location {
            case .local:
                resolvedURL = try LocalStore.localURL(path: item.path, in: .local)
            case .external(let drive):
                _ = try ExternalDriveStore.shared.beginAccess(drive)
                acquiredDrive = drive
                resolvedURL = try LocalStore.localURL(path: item.path, in: .external(drive))
            case .server(let profile):
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PhotoForge-Video-\(UUID().uuidString)")
                    .appendingPathExtension(URL(fileURLWithPath: item.name).pathExtension)
                let provider = ServerStore.shared.provider(for: profile)
                try await provider.connect()
                try await provider.download(path: item.path, to: tempURL) { frac in
                    Task { @MainActor in
                        downloadProgress = frac
                    }
                }
                temporaryDownloadURL = tempURL
                resolvedURL = tempURL
            }

            localPlayableURL = resolvedURL
            companionNames = VideoCompanionMatcher.companionFiles(for: resolvedURL).map(\.lastPathComponent)
            videoMetadata = await VideoToolkit.loadMetadata(url: resolvedURL)

            let avPlayer = AVPlayer(url: resolvedURL)
            player = avPlayer
            attachTimeObserver(avPlayer)
            isLoading = false
        } catch {
            loadError = error.localizedDescription
            isLoading = false
        }
    }

    private func attachTimeObserver(_ avPlayer: AVPlayer) {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            MainActor.assumeIsolated {
                if !isScrubbing && time.seconds.isFinite {
                    let next = max(0, time.seconds)
                    if abs(currentTime - next) >= 0.05 {
                        currentTime = next
                    }
                }
                let playingNow = (avPlayer.rate > 0.01)
                if isPlaying != playingNow {
                    isPlaying = playingNow
                }
            }
        }
    }

    private func cleanupResources() {
        if let player, let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        player?.pause()
        player = nil
        if let acquiredDrive {
            ExternalDriveStore.shared.endAccess(acquiredDrive)
            self.acquiredDrive = nil
        }
        if let temporaryDownloadURL {
            try? FileManager.default.removeItem(at: temporaryDownloadURL)
            self.temporaryDownloadURL = nil
        }
    }

    private func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        }
    }

    private func setRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player?.playImmediately(atRate: rate)
        }
    }

    private func stepFrame(_ delta: Int) {
        guard let player else { return }
        player.pause()
        isPlaying = false
        player.currentItem?.step(byCount: delta)
        if let now = player.currentItem?.currentTime().seconds, now.isFinite {
            currentTime = max(0, now)
        }
    }

    private func seek(to seconds: Double) {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        if isScrubbing {
            let tolerance = CMTime(seconds: 0.2, preferredTimescale: 600)
            player?.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
        } else {
            player?.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func persistAnnotation() {
        annotation.mediaType = .video
        try? PhotoAnnotationStore.save(annotation, for: item, in: location)
        if motorsportEventID != nil {
            try? motorsport.updateMetadata(for: [item.path]) { meta in
                meta.rating = annotation.rating
                meta.rejected = annotation.rejected
                meta.driver = annotation.driver
                meta.carNumber = annotation.carNumber
                meta.position = annotation.corner
                meta.mediaType = .video
            }
        }
        saveNotice = "Saved"
        onAnnotationSaved?()
    }

    private func performFrameGrab(destination: PhotoExportTarget, openWorkflow: Bool) async {
        guard let sourceURL = localPlayableURL else { return }
        isGrabbingFrame = true
        defer { isGrabbingFrame = false }

        let stem = URL(fileURLWithPath: item.name).deletingPathExtension().lastPathComponent
        let preferredName = "\(stem)_frame_\(Int(currentTime * 10)).\(grabFormat.fileExtension)"
        let tempOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoForge-Grab-\(UUID().uuidString)")
            .appendingPathExtension(grabFormat.fileExtension)

        do {
            try await VideoToolkit.extractFrame(
                from: sourceURL,
                atSeconds: currentTime,
                format: grabFormat,
                quality: grabQuality,
                to: tempOut
            )
            let delivery = try await PhotoExportDelivery.deliverFile(
                at: tempOut,
                preferredFilename: preferredName,
                to: destination
            )
            try? FileManager.default.removeItem(at: tempOut)
            showFrameGrabSheet = false
            saveNotice = delivery.summary
            if openWorkflow, let delivered = delivery.deliveredURL {
                grabbedFrameURL = delivered
                showRunWorkflowOnGrab = true
            }
        } catch {
            saveNotice = error.localizedDescription
        }
    }

    private func performFrameGrabToMotorsportSession() async {
        guard let sourceURL = localPlayableURL, let folder = motorsport.sessionFolder else { return }
        isGrabbingFrame = true
        defer { isGrabbingFrame = false }

        let stem = URL(fileURLWithPath: item.name).deletingPathExtension().lastPathComponent
        let destURL = LocalStore.unique(folder.appendingPathComponent("\(stem)_frame_\(Int(currentTime * 10)).\(grabFormat.fileExtension)"))
        do {
            try await VideoToolkit.extractFrame(
                from: sourceURL,
                atSeconds: currentTime,
                format: grabFormat,
                quality: grabQuality,
                to: destURL
            )
            try motorsport.refreshPhotos()
            showFrameGrabSheet = false
            saveNotice = "Saved \(destURL.lastPathComponent) to session"
        } catch {
            saveNotice = error.localizedDescription
        }
    }

    private func formatTimecode(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
