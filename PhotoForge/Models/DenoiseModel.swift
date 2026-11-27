import Foundation

/// The four Bayer denoisers published with RawForge.
///
/// Weights: https://github.com/rymuelle/RawForge (MIT). The networks are
/// conditioned on ISO, take linear Rec.2020 RGB in 256x256 tiles and return a
/// denoised tile in the same space.
enum DenoiseModel: String, CaseIterable, Identifiable, Codable {
    case treeNet
    case treeNetLight
    case treeNetSuperLight
    case treeNetHeavy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .treeNet: return "TreeNet Denoise"
        case .treeNetLight: return "TreeNet Denoise Light"
        case .treeNetSuperLight: return "TreeNet Denoise Super Light"
        case .treeNetHeavy: return "TreeNet Denoise Heavy"
        }
    }

    /// Name of the compiled Core ML model in the app bundle.
    var resourceName: String {
        switch self {
        case .treeNet: return "TreeNetDenoise"
        case .treeNetLight: return "TreeNetDenoiseLight"
        case .treeNetSuperLight: return "TreeNetDenoiseSuperLight"
        case .treeNetHeavy: return "TreeNetDenoiseHeavy"
        }
    }

    var summary: String {
        switch self {
        case .treeNet: return "Balanced default. 4.9M parameters."
        case .treeNetLight: return "About 4x lighter, close to the default quality."
        case .treeNetSuperLight: return "Smallest and fastest. Best for quick previews and older devices."
        case .treeNetHeavy: return "Deepest network, 10.7M parameters. Slowest, best on very noisy frames."
        }
    }

    var speed: Int {
        switch self {
        case .treeNetSuperLight: return 4
        case .treeNetLight: return 3
        case .treeNet: return 2
        case .treeNetHeavy: return 1
        }
    }
}
