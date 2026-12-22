import SwiftUI
import UniformTypeIdentifiers

struct WorkflowStepEditorSheet: View {
    @Binding var node: WorkflowNode
    let availableExportVariants: [WorkflowExportVariant]
    var onDelete: (() -> Void)? = nil

    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared
    @ObservedObject private var presetStore = BackupPresetStore.shared
    @ObservedObject private var drives = ExternalDriveStore.shared
    @ObservedObject private var servers = ServerStore.shared

    @Environment(\.dismiss) private var dismiss
    @State private var showingLogoImporter = false
    @State private var availableLogos: [String] = WatermarkAssetStore.listLogos()
    @State private var logoImportError: String?
    @State private var newPhotosAlbumName = ""
    @State private var folderPathInput = "/"
    @State private var selectedFolderLocation: StorageLocationRef = .local
    @State private var keywordsText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Step Details") {
                    TextField("Step Label", text: $node.label)
                    Toggle("Step Enabled", isOn: $node.isEnabled)
                }

                stepSpecificSections

                if let onDelete {
                    Section {
                        Button("Delete Step", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(node.step.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                }
            }
            .fileImporter(
                isPresented: $showingLogoImporter,
                allowedContentTypes: [.png, .image],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                do {
                    let savedName = try WatermarkAssetStore.importLogo(from: url)
                    availableLogos = WatermarkAssetStore.listLogos()
                    if case .watermark(var cfg) = node.step {
                        cfg.logoAssetName = savedName
                        node.step = .watermark(cfg)
                    }
                } catch {
                    logoImportError = error.localizedDescription
                }
            }
            .alert("Watermark Logo", isPresented: Binding(
                get: { logoImportError != nil },
                set: { if !$0 { logoImportError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(logoImportError ?? "")
            }
            .onAppear {
                availableLogos = WatermarkAssetStore.listLogos()
                if case .writeMetadata(let cfg) = node.step {
                    keywordsText = cfg.appendKeywords.joined(separator: ", ")
                }
            }
        }
    }

    @ViewBuilder
    private var stepSpecificSections: some View {
        switch node.step {
        case .filter(let cfg):
            filterSection(cfg)
        case .denoise(let cfg):
            denoiseSection(cfg)
        case .adjustments(let cfg):
            adjustmentsSection(cfg)
        case .watermark(let cfg):
            watermarkSection(cfg)
        case .export(let cfg):
            exportSection(cfg)
        case .rename(let cfg):
            renameSection(cfg)
        case .save(let cfg):
            saveSection(cfg)
        case .writeMetadata(let cfg):
            writeMetadataSection(cfg)
        case .backup(let cfg):
            backupSection(cfg)
        case .notify(let cfg):
            notifySection(cfg)
        case .openClaw(let cfg):
            openClawSection(cfg)
        }
    }

    // MARK: - Filter

    private func filterSection(_ initial: WorkflowFilterConfig) -> some View {
        let binding = Binding(
            get: {
                if case .filter(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .filter($0) }
        )
        return Section("Filter Rules") {
            Toggle("RAW Files Only", isOn: binding.rawOnly)
            Toggle("Exclude Rejected Items", isOn: binding.excludeRejected)
            Stepper("Minimum Stars: \(binding.wrappedValue.minRating)★", value: binding.minRating, in: 0...5)
            Picker("Color Label", selection: binding.requiredColorLabel) {
                Text("Any Color").tag(MotorsportColorLabel?.none)
                ForEach(MotorsportColorLabel.allCases) { label in
                    Text(label.title).tag(MotorsportColorLabel?.some(label))
                }
            }
            HStack {
                Text("Min ISO")
                Spacer()
                TextField("0", value: binding.minISO, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
            }
            TextField("Camera model contains…", text: binding.cameraContains)
            TextField("Event name contains…", text: binding.eventContains)
            TextField("Session name contains…", text: binding.sessionContains)
        }
    }

    // MARK: - Denoise

    private func denoiseSection(_ initial: WorkflowDenoiseConfig) -> some View {
        let binding = Binding(
            get: {
                if case .denoise(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .denoise($0) }
        )
        return Section("AI Denoise -> Linear DNG") {
            Picker("Model", selection: binding.model) {
                ForEach(DenoiseModel.allCases) { model in
                    Text(model.title).tag(model)
                }
            }
            VStack(alignment: .leading) {
                Text("Strength: \(Int((binding.wrappedValue.strength * 100).rounded()))%")
                Slider(value: binding.strength, in: 0.1...1.0, step: 0.05)
            }
            Toggle("Skip non-RAW & video files", isOn: binding.skipNonRAW)
            Text("Runs on Neural Engine in foreground and switches automatically to CPU Core ML + software Core Image renderer when backgrounded.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - Adjustments / LUT

    private func adjustmentsSection(_ initial: WorkflowAdjustmentsConfig) -> some View {
        let binding = Binding(
            get: {
                if case .adjustments(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .adjustments($0) }
        )
        let allPresets = lutLibrary.builtInPresets + lutLibrary.importedPresets
        return Section("LUT & Color Adjustments") {
            Picker("3D .cube LUT", selection: Binding<String?>(
                get: { binding.wrappedValue.lutID },
                set: { newID in
                    var copy = binding.wrappedValue
                    copy.lutID = newID
                    copy.lutName = newID.flatMap { id in allPresets.first(where: { $0.id == id })?.name }
                    binding.wrappedValue = copy
                }
            )) {
                Text("None").tag(String?.none)
                ForEach(allPresets) { preset in
                    Text("\(preset.name) (\(preset.packName))").tag(String?.some(preset.id))
                }
            }

            if binding.wrappedValue.lutID != nil {
                VStack(alignment: .leading) {
                    Text("LUT Intensity: \(Int((binding.wrappedValue.lutIntensity * 100).rounded()))%")
                    Slider(value: binding.lutIntensity, in: 0...1.0, step: 0.05)
                }
            }

            Toggle("Include saved photo adjustments", isOn: binding.includeExistingItemAdjustments)

            VStack(alignment: .leading) {
                Text(String(format: "Exposure EV: %+.2f", binding.wrappedValue.adjustments.exposureEV))
                Slider(value: binding.adjustments.exposureEV, in: -2.0...2.0, step: 0.05)
            }
            VStack(alignment: .leading) {
                Text(String(format: "Contrast: %+.2f", binding.wrappedValue.adjustments.contrast))
                Slider(value: binding.adjustments.contrast, in: -0.5...0.5, step: 0.05)
            }
            VStack(alignment: .leading) {
                Text(String(format: "Saturation: %+.2f", binding.wrappedValue.adjustments.saturation))
                Slider(value: binding.adjustments.saturation, in: -1.0...1.0, step: 0.05)
            }
        }
    }

    // MARK: - Watermark

    private func watermarkSection(_ initial: WorkflowWatermarkConfig) -> some View {
        let binding = Binding(
            get: {
                if case .watermark(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .watermark($0) }
        )
        return Section("Text & PNG Logo Overlay") {
            TextField("Watermark text (optional)", text: binding.text)

            Picker("PNG Logo", selection: binding.logoAssetName) {
                Text("None").tag(String?.none)
                ForEach(availableLogos, id: \.self) { name in
                    Text(name).tag(String?.some(name))
                }
            }

            Button {
                showingLogoImporter = true
            } label: {
                Label("Import PNG Logo…", systemImage: "photo.badge.plus")
            }

            Picker("Position", selection: binding.position) {
                ForEach(WatermarkPosition.allCases) { pos in
                    Text(pos.title).tag(pos)
                }
            }

            VStack(alignment: .leading) {
                Text("Scale: \(Int(binding.wrappedValue.scalePercent.rounded()))%")
                Slider(value: binding.scalePercent, in: 6...45, step: 1)
            }
            VStack(alignment: .leading) {
                Text("Opacity: \(Int((binding.wrappedValue.opacity * 100).rounded()))%")
                Slider(value: binding.opacity, in: 0.1...1.0, step: 0.05)
            }
            Toggle("Light text", isOn: binding.useLightText)
            Toggle("Drop shadow", isOn: binding.dropShadow)
        }
    }

    // MARK: - Export Variants

    private func exportSection(_ initial: WorkflowExportConfig) -> some View {
        let binding = Binding(
            get: {
                if case .export(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .export($0) }
        )
        return Section("Export Variants") {
            ForEach(binding.wrappedValue.variants.indices, id: \.self) { index in
                let variantBinding = Binding(
                    get: { binding.wrappedValue.variants[index] },
                    set: { updated in
                        var copy = binding.wrappedValue
                        copy.variants[index] = updated
                        binding.wrappedValue = copy
                    }
                )
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("Variant Label", text: variantBinding.label)
                            .fontWeight(.semibold)
                        Spacer()
                        if binding.wrappedValue.variants.count > 1 {
                            Button(role: .destructive) {
                                var copy = binding.wrappedValue
                                copy.variants.remove(at: index)
                                binding.wrappedValue = copy
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }

                    Picker("Format", selection: variantBinding.format) {
                        ForEach(WorkflowExportFormat.allCases) { fmt in
                            Text(fmt.title).tag(fmt)
                        }
                    }

                    Picker("Max Long Edge", selection: variantBinding.maxLongEdge) {
                        Text("Full Resolution").tag(Int?.none)
                        Text("4096 px (Print/4K+)").tag(Int?.some(4096))
                        Text("3840 px (4K UHD)").tag(Int?.some(3840))
                        Text("2048 px (Social / Instagram)").tag(Int?.some(2048))
                        Text("1080 px (Web Preview)").tag(Int?.some(1080))
                    }

                    if variantBinding.wrappedValue.format == .jpeg || variantBinding.wrappedValue.format == .heif {
                        VStack(alignment: .leading) {
                            Text("Quality: \(Int((variantBinding.wrappedValue.jpegQuality * 100).rounded()))%")
                                .font(.caption)
                            Slider(value: variantBinding.jpegQuality, in: 0.4...1.0, step: 0.05)
                        }
                    }

                    Toggle("Strip GPS location", isOn: variantBinding.stripLocation)
                    Toggle("Preserve camera EXIF", isOn: variantBinding.preserveMetadata)
                }
                .padding(.vertical, 4)
            }

            Button {
                var copy = binding.wrappedValue
                copy.variants.append(WorkflowExportVariant(
                    label: "Variant \(copy.variants.count + 1)",
                    format: .jpeg,
                    maxLongEdge: 2048
                ))
                binding.wrappedValue = copy
            } label: {
                Label("Add Export Variant", systemImage: "plus.circle")
            }
        }
    }

    // MARK: - Rename

    private func renameSection(_ initial: WorkflowRenameConfig) -> some View {
        let binding = Binding(
            get: {
                if case .rename(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .rename($0) }
        )
        let tokens = ["{event}", "{session}", "{driver}", "{car}", "{class}", "{position}", "{camera}", "{date}", "{seq}", "{orig}", "{variant}"]
        let preview = WorkflowGraphValidator.resolveRenameTemplate(
            binding.wrappedValue.pattern,
            tokens: WorkflowRenameTokens(
                event: "LeMans",
                session: "Quali",
                driver: "Smith",
                carNumber: "42",
                carClass: "GT3",
                position: "P1",
                camera: "A1",
                sequence: binding.wrappedValue.sequenceStart,
                sequenceDigits: binding.wrappedValue.sequenceDigits,
                originalStem: "DSC0123",
                variantLabel: "social"
            )
        )
        return Section("Rename Template") {
            TextField("Pattern", text: binding.pattern)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Stepper("Start Seq: \(binding.wrappedValue.sequenceStart)", value: binding.sequenceStart, in: 1...9999)
            Stepper("Digits: \(binding.wrappedValue.sequenceDigits)", value: binding.sequenceDigits, in: 2...6)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tokens, id: \.self) { token in
                        Button(token) {
                            var copy = binding.wrappedValue
                            copy.pattern += copy.pattern.isEmpty || copy.pattern.hasSuffix("_") || copy.pattern.hasSuffix("-") ? token : "_\(token)"
                            binding.wrappedValue = copy
                        }
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.surfaceRaised))
                    }
                }
            }

            Text("Preview: \(preview).jpg")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.accent)
        }
    }

    // MARK: - Save Destinations

    private func saveSection(_ initial: WorkflowSaveConfig) -> some View {
        let binding = Binding(
            get: {
                if case .save(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .save($0) }
        )
        return Group {
            Section("Destinations") {
                ForEach(binding.wrappedValue.destinations.indices, id: \.self) { idx in
                    HStack {
                        Text(binding.wrappedValue.destinations[idx].title)
                        Spacer()
                        if binding.wrappedValue.destinations.count > 1 {
                            Button(role: .destructive) {
                                var copy = binding.wrappedValue
                                copy.destinations.remove(at: idx)
                                binding.wrappedValue = copy
                            } label: {
                                Image(systemName: "minus.circle.fill")
                            }
                        }
                    }
                }

                Menu("Add Save Destination") {
                    Button("Files → Exports") {
                        appendSaveDestination(.localExports, to: binding)
                    }
                    Button("Photos Library") {
                        appendSaveDestination(.photosLibrary(albumName: nil), to: binding)
                    }
                    Divider()
                    ForEach(drives.drives) { drive in
                        Button("Drive: \(drive.name)") {
                            appendSaveDestination(.folder(location: StorageLocationRef(.external(drive)), path: "/"), to: binding)
                        }
                    }
                    ForEach(servers.profiles) { profile in
                        Button("Server: \(profile.displayName)") {
                            appendSaveDestination(.folder(location: StorageLocationRef(.server(profile)), path: profile.basePath), to: binding)
                        }
                    }
                }

                HStack {
                    TextField("Photos album name…", text: $newPhotosAlbumName)
                    Button("Add Album") {
                        let cleaned = newPhotosAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                        appendSaveDestination(.photosLibrary(albumName: cleaned.isEmpty ? nil : cleaned), to: binding)
                        newPhotosAlbumName = ""
                    }
                    .disabled(newPhotosAlbumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if !availableExportVariants.isEmpty {
                Section("Export Variants to Save") {
                    Text("Leave all unchecked to save every incoming variant.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(availableExportVariants) { variant in
                        let selected = binding.wrappedValue.selectedVariantIDs.contains(variant.id)
                        Button {
                            var copy = binding.wrappedValue
                            if selected {
                                copy.selectedVariantIDs.removeAll { $0 == variant.id }
                            } else {
                                copy.selectedVariantIDs.append(variant.id)
                            }
                            binding.wrappedValue = copy
                        } label: {
                            HStack {
                                Image(systemName: selected ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                                Text(variant.summary)
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func appendSaveDestination(_ dest: WorkflowSaveDestination, to binding: Binding<WorkflowSaveConfig>) {
        var copy = binding.wrappedValue
        if !copy.destinations.contains(dest) {
            copy.destinations.append(dest)
            binding.wrappedValue = copy
        }
    }

    // MARK: - Metadata

    private func writeMetadataSection(_ initial: WorkflowMetadataConfig) -> some View {
        let binding = Binding(
            get: {
                if case .writeMetadata(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .writeMetadata($0) }
        )
        return Section("Write XMP & Annotations") {
            Toggle("Write .xmp Sidecar", isOn: binding.writeXMPSidecar)
            Picker("Set Rating", selection: binding.setRating) {
                Text("No Change").tag(Int?.none)
                ForEach(0...5, id: \.self) { stars in
                    Text("\(stars)★").tag(Int?.some(stars))
                }
            }
            Picker("Set Color Label", selection: binding.setColorLabel) {
                Text("No Change").tag(MotorsportColorLabel?.none)
                ForEach(MotorsportColorLabel.allCases) { color in
                    Text(color.title).tag(MotorsportColorLabel?.some(color))
                }
            }
            TextField("Driver override (optional)", text: binding.driverOverride)
            TextField("Car # override (optional)", text: binding.carNumberOverride)
            TextField("Append keywords (comma-separated)", text: Binding(
                get: { keywordsText },
                set: { newVal in
                    keywordsText = newVal
                    var copy = binding.wrappedValue
                    copy.appendKeywords = newVal
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    binding.wrappedValue = copy
                }
            ))
        }
    }

    // MARK: - Backup

    private func backupSection(_ initial: WorkflowBackupConfig) -> some View {
        let binding = Binding(
            get: {
                if case .backup(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .backup($0) }
        )
        let isPresetMode: Bool = {
            if case .preset = binding.wrappedValue.target { return true }
            return false
        }()

        return Section("Verified Backup") {
            Picker("Backup Kind", selection: Binding<Bool>(
                get: { isPresetMode },
                set: { usePreset in
                    var copy = binding.wrappedValue
                    if usePreset {
                        if let first = presetStore.presets.first {
                            copy.target = .preset(presetID: first.id, presetName: first.name)
                        } else {
                            copy.target = .preset(presetID: UUID(), presetName: "Select Backup Preset")
                        }
                    } else {
                        copy.target = .motorsportDual(targets: [])
                    }
                    binding.wrappedValue = copy
                }
            )) {
                Text("Transfer Preset").tag(true)
                Text("Motorsport Dual Session").tag(false)
            }

            if case .preset(let selectedID, _) = binding.wrappedValue.target {
                if presetStore.presets.isEmpty {
                    Text("No Backup Presets saved yet. Create one in the Transfer tab.")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Picker("Preset", selection: Binding<UUID>(
                        get: { selectedID },
                        set: { newID in
                            if let match = presetStore.presets.first(where: { $0.id == newID }) {
                                var copy = binding.wrappedValue
                                copy.target = .preset(presetID: match.id, presetName: match.name)
                                binding.wrappedValue = copy
                            }
                        }
                    )) {
                        ForEach(presetStore.presets) { preset in
                            Text(preset.name).tag(preset.id)
                        }
                    }
                }
            } else {
                dualTargetPickers(binding: binding)
            }

            Toggle("Abort backup if upstream verification error occurred", isOn: binding.abortOnPriorVerificationError)
            Text("Safety gate: prevents backing up corrupted or incomplete exports if an upstream step failed verification.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private func dualTargetPickers(binding: Binding<WorkflowBackupConfig>) -> some View {
        let currentRefs: [MotorsportBackupTargetRef] = {
            if case .motorsportDual(let refs) = binding.wrappedValue.target { return refs }
            return []
        }()
        let availableLocations: [(label: String, ref: StorageLocationRef, path: String)] =
            [(label: "On Device (Backups)", ref: .local, path: "/Backups")] +
            drives.drives.map { (label: "Drive: \($0.name)", ref: StorageLocationRef(.external($0)), path: "/") } +
            servers.profiles.map { (label: "Server: \($0.displayName)", ref: StorageLocationRef(.server($0)), path: $0.basePath) }

        if availableLocations.count < 2 {
            Text("Mount an external drive or add a NAS server to choose 2 distinct destinations.")
                .foregroundStyle(Theme.textSecondary)
        } else {
            let first = currentRefs.first ?? MotorsportBackupTargetRef(location: availableLocations[0].ref, path: availableLocations[0].path)
            let second = currentRefs.dropFirst().first ?? MotorsportBackupTargetRef(location: availableLocations[1].ref, path: availableLocations[1].path)

            Picker("Destination 1", selection: Binding<StorageLocationRef>(
                get: { first.location },
                set: { ref in
                    let match = availableLocations.first(where: { $0.ref == ref }) ?? availableLocations[0]
                    var copy = binding.wrappedValue
                    copy.target = .motorsportDual(targets: [
                        MotorsportBackupTargetRef(location: match.ref, path: match.path),
                        second
                    ])
                    binding.wrappedValue = copy
                }
            )) {
                ForEach(availableLocations, id: \.ref) { entry in
                    Text(entry.label).tag(entry.ref)
                }
            }

            Picker("Destination 2", selection: Binding<StorageLocationRef>(
                get: { second.location },
                set: { ref in
                    let match = availableLocations.first(where: { $0.ref == ref }) ?? availableLocations[1]
                    var copy = binding.wrappedValue
                    copy.target = .motorsportDual(targets: [
                        first,
                        MotorsportBackupTargetRef(location: match.ref, path: match.path)
                    ])
                    binding.wrappedValue = copy
                }
            )) {
                ForEach(availableLocations, id: \.ref) { entry in
                    Text(entry.label).tag(entry.ref)
                }
            }
        }
    }

    // MARK: - Notify

    private func notifySection(_ initial: WorkflowNotifyConfig) -> some View {
        let binding = Binding(
            get: {
                if case .notify(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .notify($0) }
        )
        return Section("Local Notification") {
            TextField("Notification Title", text: binding.title)
            TextField("Message Template", text: binding.messageTemplate, axis: .vertical)
            Text("Tokens: {workflow}, {count}, {errors}")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - OpenClaw Agent

    private func openClawSection(_ initial: WorkflowOpenClawConfig) -> some View {
        let binding = Binding(
            get: {
                if case .openClaw(let v) = node.step { return v }
                return initial
            },
            set: { node.step = .openClaw($0) }
        )
        return Group {
            Section("OpenClaw Agent Prompt") {
                Picker("Execution Mode", selection: binding.executionMode) {
                    ForEach(WorkflowOpenClawExecutionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                TextField("Default (photoforge)", text: binding.sessionKeyOverride)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Prompt Template", text: binding.promptTemplate, axis: .vertical)
                    .lineLimit(3...8)
                Text("Tokens: {workflow}, {event}, {session}, {count}, {errors}, {file}, {car}, {driver}, {rating}")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section("Attachments & Behavior") {
                Toggle("Attach Resized Previews", isOn: binding.attachThumbnails)
                if binding.wrappedValue.attachThumbnails {
                    Stepper(
                        "Max Attached Previews: \(binding.wrappedValue.maxAttachedThumbnails)",
                        value: binding.maxAttachedThumbnails,
                        in: 1...8
                    )
                }
                Toggle("Wait for Agent Reply", isOn: binding.waitForReply)
                if binding.wrappedValue.waitForReply {
                    Stepper(
                        "Reply Timeout: \(binding.wrappedValue.timeoutSeconds)s",
                        value: binding.timeoutSeconds,
                        in: 10...180,
                        step: 5
                    )
                }
                Toggle("Fail Workflow if Gateway Offline", isOn: binding.failWorkflowIfOffline)
            }
        }
    }
}
