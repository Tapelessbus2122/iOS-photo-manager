import Foundation

/// Seeds the LUT Library with the CC0 `.cube` presets bundled in the app
/// (see `Resources/BundledLUTS-CREDITS.md` and the README "Third-party assets"
/// section). Runs at most once per install: a marker in UserDefaults records
/// which bundled filenames were already imported, so newly bundled presets are
/// picked up on app updates while user deletions of already-seeded presets
/// are not undone.
enum BundledLUTSeeder {
    private static let seededDefaultsKey = "PhotoForge.bundledLUTsSeeded"

    static let bundledPackName = "Open Source"

    struct BundledLUT {
        let filename: String
        let displayName: String
    }

    /// Filenames must match files in `Resources/BundledLUTs/`.
    static let bundledLUTs: [BundledLUT] = [
        BundledLUT(filename: "Channel Cooler.cube", displayName: "Channel Cooler"),
        BundledLUT(filename: "Channel Separator.cube", displayName: "Channel Separator"),
        BundledLUT(filename: "Cold vs Warm.cube", displayName: "Cold vs Warm"),
        BundledLUT(filename: "RED Manager V2.cube", displayName: "RED Manager V2"),
    ]

    /// Imports any bundled presets not yet seeded. Safe to call repeatedly;
    /// `CubeLUTLibrary.importCube` also deduplicates by content hash.
    @MainActor
    static func seedIfNeeded(library: CubeLUTLibrary, defaults: UserDefaults = .standard) {
        let seeded = Set(defaults.stringArray(forKey: seededDefaultsKey) ?? [])
        var newlySeeded: [String] = []

        for lut in bundledLUTs where !seeded.contains(lut.filename) {
            let resource = URL(fileURLWithPath: lut.filename).deletingPathExtension().lastPathComponent
            // XcodeGen may bundle the folder as a directory reference (keep
            // subdirectory) or copy files flat into the bundle root (no
            // subdirectory) — support both.
            let url = Bundle.main.url(forResource: resource,
                                      withExtension: "cube",
                                      subdirectory: "BundledLUTs")
                ?? Bundle.main.url(forResource: resource, withExtension: "cube")
            guard let url, let data = try? Data(contentsOf: url) else {
                continue
            }
            do {
                _ = try library.importCube(data: data,
                                           filename: lut.filename,
                                           packName: bundledPackName)
                newlySeeded.append(lut.filename)
            } catch {
                // Skip malformed/unreadable presets; do not mark them seeded so
                // a fixed bundle is picked up on the next launch.
                continue
            }
        }

        guard !newlySeeded.isEmpty else { return }
        defaults.set((seeded.union(newlySeeded)).sorted(), forKey: seededDefaultsKey)
    }
}
