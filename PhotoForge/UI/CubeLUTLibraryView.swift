import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum CubeSamplePreviewImage {
    static let shared: UIImage = {
        let size = CGSize(width: 160, height: 112)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor(red: 0.14, green: 0.34, blue: 0.68, alpha: 1).cgColor,
                    UIColor(red: 0.92, green: 0.52, blue: 0.28, alpha: 1).cgColor,
                    UIColor(red: 0.18, green: 0.16, blue: 0.18, alpha: 1).cgColor,
                ] as CFArray,
                locations: [0.0, 0.55, 1.0]
            )
            if let gradient {
                ctx.cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }
            let swatches: [UIColor] = [
                UIColor(red: 0.85, green: 0.22, blue: 0.22, alpha: 1),
                UIColor(red: 0.16, green: 0.64, blue: 0.34, alpha: 1),
                UIColor(red: 0.18, green: 0.45, blue: 0.90, alpha: 1),
                UIColor(red: 0.92, green: 0.72, blue: 0.58, alpha: 1),
                UIColor(white: 0.92, alpha: 1),
                UIColor(white: 0.12, alpha: 1),
            ]
            let swatchW = (size.width - 20) / CGFloat(swatches.count)
            for (index, color) in swatches.enumerated() {
                color.setFill()
                ctx.fill(CGRect(x: 10 + CGFloat(index) * swatchW, y: size.height - 28, width: swatchW - 2, height: 18))
            }
            let _ = rect
        }
    }()
}

struct CubeLUTPreviewStrip: View {
    @Binding var selectedLUTID: String?
    let sampleImage: UIImage?
    let cacheKey: String
    let onOpenLibrary: () -> Void

    @ObservedObject private var library = CubeLUTLibrary.shared
    @State private var renderedThumbnails: [String: UIImage] = [:]

    private var baseThumbnail: UIImage {
        sampleImage ?? CubeSamplePreviewImage.shared
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                stripCard(
                    id: nil,
                    title: "None",
                    subtitle: "Original",
                    preview: baseThumbnail,
                    isSelected: selectedLUTID == nil,
                    isFavorite: false
                ) {
                    selectedLUTID = nil
                }

                ForEach(library.allPresets) { preset in
                    stripCard(
                        id: preset.id,
                        title: preset.name,
                        subtitle: preset.isBuiltIn ? "Built-In" : preset.packName,
                        preview: renderedThumbnails[preset.id] ?? baseThumbnail,
                        isSelected: selectedLUTID == preset.id,
                        isFavorite: preset.isFavorite
                    ) {
                        selectedLUTID = preset.id
                    }
                    .task(id: "\(cacheKey)|\(preset.id)") {
                        guard renderedThumbnails[preset.id] == nil else { return }
                        let input = baseThumbnail
                        let id = preset.id
                        let rendered = await Task.detached(priority: .utility) { () -> UIImage? in
                            guard let cube = CubeLUTRuntimeResolver.shared.preparedCube(for: id) else {
                                return nil
                            }
                            return PhotoAdjustmentRenderer.renderThumbnailStripPreview(
                                baseImage: input,
                                cube: cube,
                                intensity: 1.0,
                                maxDimension: 132
                            )
                        }.value
                        if let rendered {
                            renderedThumbnails[preset.id] = rendered
                        }
                    }
                }

                Button(action: onOpenLibrary) {
                    VStack(spacing: 4) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Theme.surfaceRaised)
                                .frame(width: 70, height: 50)
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.accent)
                        }
                        Text("Import")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                    }
                    .frame(width: 72)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 2)
        }
        .onChange(of: cacheKey) { _, _ in
            renderedThumbnails.removeAll()
        }
    }

    private func stripCard(
        id: String?,
        title: String,
        subtitle: String,
        preview: UIImage,
        isSelected: Bool,
        isFavorite: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 70, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSelected ? Theme.accent : Theme.divider, lineWidth: isSelected ? 2 : 1)
                        )
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.yellow)
                            .padding(3)
                            .background(.black.opacity(0.6), in: Circle())
                            .padding(3)
                    }
                }
                Text(title)
                    .font(.system(size: 10, weight: isSelected ? .bold : .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 8, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
    }
}

struct CubeLUTLibraryView: View {
    enum FilterScope: Hashable {
        case all
        case favorites
        case builtIn
        case imported
        case pack(String)
    }

    let sampleImage: UIImage?
    let onSelect: ((CubeLUTPreset) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = CubeLUTLibrary.shared

    @State private var searchText = ""
    @State private var filterScope: FilterScope = .all
    @State private var showFileImporter = false
    @State private var showFolderImporter = false
    @State private var showBatchSheet = false
    @State private var renamingPreset: CubeLUTPreset?
    @State private var renameText = ""
    @State private var packingPreset: CubeLUTPreset?
    @State private var packText = ""
    @State private var alertMessage: String?
    @State private var thumbnails: [String: UIImage] = [:]

    init(sampleImage: UIImage? = nil, onSelect: ((CubeLUTPreset) -> Void)? = nil) {
        self.sampleImage = sampleImage
        self.onSelect = onSelect
    }

    private var previewInput: UIImage {
        sampleImage ?? CubeSamplePreviewImage.shared
    }

    private var filteredPresets: [CubeLUTPreset] {
        library.allPresets.filter { preset in
            switch filterScope {
            case .all: break
            case .favorites:
                guard preset.isFavorite else { return false }
            case .builtIn:
                guard preset.isBuiltIn else { return false }
            case .imported:
                guard !preset.isBuiltIn else { return false }
            case .pack(let packName):
                guard preset.packName.caseInsensitiveCompare(packName) == .orderedSame else { return false }
            }

            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let matches = preset.name.localizedCaseInsensitiveContains(trimmed)
                    || preset.packName.localizedCaseInsensitiveContains(trimmed)
                    || (preset.originalFilename?.localizedCaseInsensitiveContains(trimmed) ?? false)
                if !matches { return false }
            }
            return true
        }
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip("All (\(library.allPresets.count))", scope: .all)
                        filterChip("Favorites", scope: .favorites)
                        filterChip("Built-In (6)", scope: .builtIn)
                        if !library.importedPresets.isEmpty {
                            filterChip("Imported (\(library.importedPresets.count))", scope: .imported)
                        }
                        ForEach(library.packNames, id: \.self) { pack in
                            filterChip(pack, scope: .pack(pack))
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                .listRowBackground(Color.clear)
            }

            if filteredPresets.isEmpty {
                ContentUnavailableView(
                    "No matching .cube presets",
                    systemImage: "camera.filters",
                    description: Text("Import .cube files from Apple Files, iCloud Drive, or PhotoForge's Files browser.")
                )
            } else {
                Section {
                    ForEach(filteredPresets) { preset in
                        presetRow(preset)
                    }
                } header: {
                    SectionLabel(text: "Presets")
                } footer: {
                    Text("Supports 3D (e.g., 17³, 33³, 65³) and 1D Adobe .cube LUT files with DOMAIN_MIN / DOMAIN_MAX. Imported files stay stored on this device and can optionally be included in App Backup Snapshots.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { AppAppearanceBackground(appearance: .shared) }
        .searchable(text: $searchText, prompt: "Search LUT name or pack")
        .navigationTitle(onSelect == nil ? "LUT Library (.cube)" : "Choose .cube Look")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onSelect != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Import .cube Files…", systemImage: "doc.badge.plus")
                    }
                    Button {
                        showFolderImporter = true
                    } label: {
                        Label("Import Folder of .cube Files…", systemImage: "folder.badge.plus")
                    }
                    if onSelect == nil {
                        Divider()
                        Button {
                            showBatchSheet = true
                        } label: {
                            Label("Batch Process Photos with .cube…", systemImage: "wand.and.stars.inverse")
                        }
                    }
                } label: {
                    Image(systemName: "plus.circle")
                }
                .accessibilityLabel("Import .cube presets")
            }
        }
        .sheet(isPresented: $showFileImporter) {
            DocumentPicker(multiple: true, onPick: { urls in
                showFileImporter = false
                importFiles(urls)
            }, onCancel: {
                showFileImporter = false
            })
        }
        .sheet(isPresented: $showFolderImporter) {
            CubeFolderPicker(onPick: { folderURL in
                showFolderImporter = false
                importFolder(folderURL)
            }, onCancel: {
                showFolderImporter = false
            })
        }
        .sheet(isPresented: $showBatchSheet) {
            NavigationStack {
                BatchCubeProcessorSheet()
            }
        }
        .alert("Rename Preset", isPresented: Binding(
            get: { renamingPreset != nil },
            set: { if !$0 { renamingPreset = nil } }
        )) {
            TextField("Preset name", text: $renameText)
            Button("Save") {
                if let target = renamingPreset {
                    library.rename(id: target.id, to: renameText)
                }
                renamingPreset = nil
            }
            Button("Cancel", role: .cancel) { renamingPreset = nil }
        }
        .alert("Set Pack Name", isPresented: Binding(
            get: { packingPreset != nil },
            set: { if !$0 { packingPreset = nil } }
        )) {
            TextField("Pack name", text: $packText)
            Button("Save") {
                if let target = packingPreset {
                    library.setPack(id: target.id, packName: packText)
                }
                packingPreset = nil
            }
            Button("Cancel", role: .cancel) { packingPreset = nil }
        }
        .alert("LUT Library", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func filterChip(_ title: String, scope: FilterScope) -> some View {
        let selected = filterScope == scope
        return Button(title) {
            filterScope = scope
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(selected ? Theme.accentSoft : Theme.surfaceRaised))
        .overlay(Capsule().strokeBorder(selected ? Theme.accent.opacity(0.6) : Color.white.opacity(0.06), lineWidth: 1))
        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
        .buttonStyle(.plain)
    }

    private func presetRow(_ preset: CubeLUTPreset) -> some View {
        HStack(spacing: 12) {
            Image(uiImage: thumbnails[preset.id] ?? previewInput)
                .resizable()
                .scaledToFill()
                .frame(width: 64, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.divider, lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(preset.name)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if preset.isBuiltIn {
                        Pill(text: "Starter", tone: Theme.accent)
                    }
                }
                HStack(spacing: 6) {
                    Text(preset.packName)
                    Text("·")
                    Text(preset.specBadge)
                    if preset.hasCustomDomain {
                        Text("· Domain")
                    }
                }
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                library.toggleFavorite(id: preset.id)
            } label: {
                Image(systemName: preset.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 15))
                    .foregroundStyle(preset.isFavorite ? .yellow : Theme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let onSelect {
                onSelect(preset)
                dismiss()
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !preset.isBuiltIn {
                Button(role: .destructive) {
                    library.delete(id: preset.id)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            Button {
                library.toggleFavorite(id: preset.id)
            } label: {
                Label(preset.isFavorite ? "Unfavorite" : "Favorite", systemImage: "star")
            }
            .tint(.orange)
        }
        .contextMenu {
            if let onSelect {
                Button {
                    onSelect(preset)
                    dismiss()
                } label: {
                    Label("Use This Preset", systemImage: "checkmark.circle")
                }
            }
            Button {
                library.toggleFavorite(id: preset.id)
            } label: {
                Label(preset.isFavorite ? "Remove Favorite" : "Add to Favorites", systemImage: "star")
            }
            if !preset.isBuiltIn {
                Button {
                    renameText = preset.name
                    renamingPreset = preset
                } label: {
                    Label("Rename Preset", systemImage: "pencil")
                }
                Button {
                    packText = preset.packName
                    packingPreset = preset
                } label: {
                    Label("Change Pack", systemImage: "folder")
                }
                Button(role: .destructive) {
                    library.delete(id: preset.id)
                } label: {
                    Label("Delete Preset", systemImage: "trash")
                }
            }
        }
        .task(id: preset.id) {
            guard thumbnails[preset.id] == nil else { return }
            let input = previewInput
            let id = preset.id
            let rendered = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let cube = CubeLUTRuntimeResolver.shared.preparedCube(for: id) else {
                    return nil
                }
                return PhotoAdjustmentRenderer.renderThumbnailStripPreview(
                    baseImage: input,
                    cube: cube,
                    intensity: 1.0,
                    maxDimension: 128
                )
            }.value
            if let rendered {
                thumbnails[preset.id] = rendered
            }
        }
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var imported = 0
        var failed: [String] = []
        for url in urls {
            defer { try? FileManager.default.removeItem(at: url) }
            guard url.pathExtension.caseInsensitiveCompare("cube") == .orderedSame else {
                failed.append("\(url.lastPathComponent): Not a .cube file")
                continue
            }
            do {
                _ = try library.importCube(from: url)
                imported += 1
            } catch {
                failed.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if failed.isEmpty {
            alertMessage = "Imported \(imported) .cube preset\(imported == 1 ? "" : "s")."
        } else {
            let prefix = imported > 0 ? "Imported \(imported) preset\(imported == 1 ? "" : "s").\n\n" : ""
            alertMessage = prefix + failed.prefix(4).joined(separator: "\n")
        }
    }

    private func importFolder(_ folderURL: URL) {
        do {
            let result = try library.importCubeFolder(at: folderURL)
            if result.imported == 0 && result.skipped == 0 {
                alertMessage = "No .cube files were found in “\(folderURL.lastPathComponent)”."
            } else if result.skipped == 0 {
                alertMessage = "Imported \(result.imported) .cube preset\(result.imported == 1 ? "" : "s") into pack “\(folderURL.lastPathComponent)”."
            } else {
                alertMessage = "Imported \(result.imported) preset\(result.imported == 1 ? "" : "s") (\(result.skipped) invalid or unreadable file\(result.skipped == 1 ? "" : "s") skipped)."
            }
        } catch {
            alertMessage = "Could not import folder: \(error.localizedDescription)"
        }
    }
}

struct CubeFolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: CubeFolderPicker
        init(_ parent: CubeFolderPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                parent.onPick(first)
            } else {
                parent.onCancel()
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

struct PhotoExportOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lutLibrary = CubeLUTLibrary.shared

    let allowShare: Bool
    let title: String
    let onExport: (PhotoExportOptions, PhotoExportTarget) -> Void

    @State private var options: PhotoExportOptions
    @State private var destination: PhotoExportTarget = .filesExports
    @State private var showDestinationPicker = false

    init(
        initialOptions: PhotoExportOptions? = nil,
        allowShare: Bool = true,
        title: String = "Export Options",
        onExport: @escaping (PhotoExportOptions, PhotoExportTarget) -> Void
    ) {
        _options = State(initialValue: initialOptions ?? CubeLUTLibrary.shared.defaultExportOptions)
        self.allowShare = allowShare
        self.title = title
        self.onExport = onExport
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Format & Size") {
                    Picker("Format", selection: $options.format) {
                        ForEach(PhotoExportFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }

                    if options.format.supportsQuality {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Quality")
                                Spacer()
                                Text("\(Int((options.quality * 100).rounded()))%")
                                    .foregroundStyle(Theme.accent)
                                    .monospacedDigit()
                            }
                            Slider(value: $options.quality, in: 0.5...1.0, step: 0.02)
                                .tint(Theme.accent)
                        }
                    }

                    Picker("Resize Long Edge", selection: $options.resize) {
                        ForEach(PhotoExportResizePreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }

                    Toggle("Preserve EXIF & GPS Metadata", isOn: $options.preserveMetadata)
                }

                Section("Destination") {
                    Button {
                        destination = .filesExports
                    } label: {
                        destinationRow(title: "Files → Exports", symbol: "folder.badge.plus", selected: destination == .filesExports)
                    }

                    Button {
                        showDestinationPicker = true
                    } label: {
                        let isCustom: Bool = {
                            if case .folder = destination { return true }
                            return false
                        }()
                        destinationRow(
                            title: isCustom ? destination.title : "Choose Folder, External Drive or NAS…",
                            symbol: "externaldrive.badge.plus",
                            selected: isCustom
                        )
                    }

                    Button {
                        destination = .photoLibrary
                    } label: {
                        destinationRow(title: "Save to Apple Photos", symbol: "photo.badge.plus", selected: destination == .photoLibrary)
                    }

                    if allowShare {
                        Button {
                            destination = .share
                        } label: {
                            destinationRow(title: "Share Sheet", symbol: "square.and.arrow.up", selected: destination == .share)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export") {
                        lutLibrary.defaultExportOptions = options
                        let chosenOptions = options
                        let chosenDestination = destination
                        dismiss()
                        onExport(chosenOptions, chosenDestination)
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showDestinationPicker) {
                DestinationPicker(
                    initial: .local,
                    initialPath: "/",
                    isMove: false,
                    title: "Export Destination"
                ) { location, path in
                    destination = .folder(location: location, path: path)
                }
            }
        }
    }

    private func destinationRow(title: String, symbol: String, selected: Bool) -> some View {
        HStack {
            Label(title, systemImage: symbol)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .foregroundStyle(Theme.accent)
                    .fontWeight(.semibold)
            }
        }
    }
}
