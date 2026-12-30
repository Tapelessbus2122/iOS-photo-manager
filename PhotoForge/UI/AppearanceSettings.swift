import CoreImage
import ImageIO
import SwiftUI
import UIKit

enum ThemePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case carbon
    case midnight
    case racingGreen
    case violet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .carbon: "Carbon"
        case .midnight: "Midnight"
        case .racingGreen: "Racing Green"
        case .violet: "Violet"
        }
    }

    var background: Color {
        switch self {
        case .carbon: Color(red: 0.043, green: 0.047, blue: 0.055)
        case .midnight: Color(red: 0.035, green: 0.055, blue: 0.09)
        case .racingGreen: Color(red: 0.035, green: 0.065, blue: 0.055)
        case .violet: Color(red: 0.065, green: 0.045, blue: 0.085)
        }
    }

    var surface: Color {
        switch self {
        case .carbon: Color(red: 0.082, green: 0.090, blue: 0.102)
        case .midnight: Color(red: 0.075, green: 0.105, blue: 0.16)
        case .racingGreen: Color(red: 0.075, green: 0.12, blue: 0.095)
        case .violet: Color(red: 0.12, green: 0.085, blue: 0.15)
        }
    }

    var surfaceRaised: Color {
        switch self {
        case .carbon: Color(red: 0.114, green: 0.125, blue: 0.141)
        case .midnight: Color(red: 0.11, green: 0.15, blue: 0.22)
        case .racingGreen: Color(red: 0.11, green: 0.17, blue: 0.13)
        case .violet: Color(red: 0.17, green: 0.12, blue: 0.21)
        }
    }

    var accent: Color {
        switch self {
        case .carbon: Color(red: 0.965, green: 0.651, blue: 0.235)
        case .midnight: Color(red: 0.31, green: 0.72, blue: 0.98)
        case .racingGreen: Color(red: 0.52, green: 0.88, blue: 0.42)
        case .violet: Color(red: 0.78, green: 0.54, blue: 0.98)
        }
    }

    var textPrimary: Color { Color(white: 0.96) }
    var textSecondary: Color { Color(white: 0.62) }
}

struct AppearancePreferencesSnapshot: Codable, Equatable, Sendable {
    var themePreset: ThemePreset
    var customAccentHex: String?
    var backgroundOpacity: Double
    var backgroundBlur: Double

    enum CodingKeys: String, CodingKey {
        case themePreset, customAccentHex, backgroundOpacity, backgroundBlur
    }

    init(
        themePreset: ThemePreset = .carbon,
        customAccentHex: String? = nil,
        backgroundOpacity: Double = 0.85,
        backgroundBlur: Double = 0
    ) {
        self.themePreset = themePreset
        self.customAccentHex = customAccentHex
        self.backgroundOpacity = backgroundOpacity
        self.backgroundBlur = backgroundBlur
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        themePreset = try container.decodeIfPresent(ThemePreset.self, forKey: .themePreset) ?? .carbon
        customAccentHex = try container.decodeIfPresent(String.self, forKey: .customAccentHex)
        backgroundOpacity = try container.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? 0.85
        backgroundBlur = try container.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? 0
    }
}

final class AppearanceSettings: ObservableObject {
    static let shared = AppearanceSettings()
    private static let blurCIContext = CIContext(options: [.useSoftwareRenderer: false])

    @Published var themePreset: ThemePreset {
        didSet { UserDefaults.standard.set(themePreset.rawValue, forKey: Keys.themePreset) }
    }
    @Published private var customAccentHex: String? {
        didSet {
            if let customAccentHex {
                UserDefaults.standard.set(customAccentHex, forKey: Keys.customAccent)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.customAccent)
            }
        }
    }
    @Published var backgroundOpacity: Double {
        didSet { UserDefaults.standard.set(backgroundOpacity, forKey: Keys.backgroundOpacity) }
    }
    @Published var backgroundBlur: Double {
        didSet {
            let clamped = min(max(backgroundBlur, 0), 16)
            UserDefaults.standard.set(clamped, forKey: Keys.backgroundBlur)
            scheduleBlurredBackgroundRender(blur: clamped)
        }
    }
    @Published private(set) var backgroundImageURL: URL?
    @Published private(set) var backgroundImage: UIImage?
    @Published private(set) var renderedBackgroundImage: UIImage?

    private var blurRenderTask: Task<Void, Never>?

    private enum Keys {
        static let themePreset = "appearance.themePreset"
        static let customAccent = "appearance.customAccent"
        static let backgroundOpacity = "appearance.backgroundOpacity"
        static let backgroundBlur = "appearance.backgroundBlur"
    }

    private init() {
        let defaults = UserDefaults.standard
        themePreset = ThemePreset(rawValue: defaults.string(forKey: Keys.themePreset) ?? "") ?? .carbon
        customAccentHex = defaults.string(forKey: Keys.customAccent)
        backgroundOpacity = defaults.object(forKey: Keys.backgroundOpacity) == nil
            ? 0.85
            : min(max(defaults.double(forKey: Keys.backgroundOpacity), 0), 1)
        let initialBlur = min(max(defaults.double(forKey: Keys.backgroundBlur), 0), 16)
        backgroundBlur = initialBlur

        let imageURL = Self.backgroundURL
        if FileManager.default.fileExists(atPath: imageURL.path) {
            backgroundImageURL = imageURL
            Task.detached(priority: .utility) { [weak self] in
                guard let image = UIImage(contentsOfFile: imageURL.path) else { return }
                let blurred = Self.renderBlurredImage(from: image, radius: initialBlur)
                await MainActor.run {
                    guard let self, self.backgroundImageURL == imageURL else { return }
                    self.backgroundImage = image
                    self.renderedBackgroundImage = blurred
                    if self.backgroundBlur != initialBlur {
                        self.scheduleBlurredBackgroundRender(blur: self.backgroundBlur)
                    }
                }
            }
        }
    }

    init(ephemeralBackgroundImage: UIImage?, blur: Double = 0) {
        themePreset = .carbon
        customAccentHex = nil
        backgroundOpacity = 0.85
        backgroundBlur = min(max(blur, 0), 16)
        backgroundImageURL = nil
        backgroundImage = ephemeralBackgroundImage
        renderedBackgroundImage = ephemeralBackgroundImage
    }

    var hasCustomAccent: Bool { customAccentHex != nil }

    var accentColor: Color {
        customAccentHex.map(Self.color(from:)) ?? themePreset.accent
    }

    func setAccentColor(_ color: Color) {
        customAccentHex = Self.hex(from: color)
    }

    func resetAccentColor() {
        customAccentHex = nil
    }

    func makeSnapshot() -> AppearancePreferencesSnapshot {
        AppearancePreferencesSnapshot(
            themePreset: themePreset,
            customAccentHex: customAccentHex,
            backgroundOpacity: backgroundOpacity,
            backgroundBlur: backgroundBlur
        )
    }

    func applySnapshot(_ snapshot: AppearancePreferencesSnapshot) {
        themePreset = snapshot.themePreset
        customAccentHex = snapshot.customAccentHex
        backgroundOpacity = min(max(snapshot.backgroundOpacity, 0), 1)
        backgroundBlur = min(max(snapshot.backgroundBlur, 0), 16)
    }

    func setBackgroundImage(data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw BackgroundImageError.invalidImage
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw BackgroundImageError.invalidImage
        }
        let image = UIImage(cgImage: thumbnail)
        guard let jpegData = image.jpegData(compressionQuality: 0.84) else {
            throw BackgroundImageError.invalidImage
        }

        let url = Self.backgroundURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try jpegData.write(to: url, options: .atomic)
        backgroundImageURL = url
        backgroundImage = image
        let currentBlur = backgroundBlur
        renderedBackgroundImage = image
        scheduleBlurredBackgroundRender(blur: currentBlur)
    }

    func clearBackgroundImage() throws {
        blurRenderTask?.cancel()
        blurRenderTask = nil
        let url = Self.backgroundURL
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        backgroundImageURL = nil
        backgroundImage = nil
        renderedBackgroundImage = nil
    }

    private func scheduleBlurredBackgroundRender(blur: Double) {
        blurRenderTask?.cancel()
        guard let sourceImage = backgroundImage else {
            renderedBackgroundImage = nil
            return
        }
        if blur <= 0.1 {
            renderedBackgroundImage = sourceImage
            return
        }
        blurRenderTask = Task.detached(priority: .utility) { [weak self] in
            // Brief coalesce during continuous slider drags
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
            let rendered = Self.renderBlurredImage(from: sourceImage, radius: blur)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.backgroundImage === sourceImage else { return }
                self.renderedBackgroundImage = rendered
            }
        }
    }

    private static func renderBlurredImage(from image: UIImage, radius: Double) -> UIImage {
        let clampedRadius = max(0, min(16, radius))
        guard clampedRadius > 0.1, let cgImage = image.cgImage else { return image }

        // Downscale before blurring: visually identical for a soft backdrop at a fraction of memory/GPU cost
        let maxEdge: CGFloat = 1080
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let scale = min(1.0, maxEdge / max(width, height))
        let ciImage = CIImage(cgImage: cgImage)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledRadius = clampedRadius * Double(scale) * 2.0
        let extent = ciImage.extent
        let blurred = ciImage
            .clampedToExtent()
            .applyingGaussianBlur(sigma: scaledRadius)
            .cropped(to: extent)
        guard let outputCG = blurCIContext.createCGImage(blurred, from: extent) else {
            return image
        }
        return UIImage(cgImage: outputCG, scale: 1, orientation: image.imageOrientation)
    }

    private static var backgroundURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("Appearance", isDirectory: true)
            .appendingPathComponent("background.jpg")
    }

    private static func color(from hex: String) -> Color {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard let value = UInt64(digits, radix: 16) else { return .orange }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    private static func hex(from color: Color) -> String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil) else {
            return "#F6A63C"
        }
        return String(
            format: "#%02X%02X%02X",
            Int(min(max(red, 0), 1) * 255),
            Int(min(max(green, 0), 1) * 255),
            Int(min(max(blue, 0), 1) * 255)
        )
    }
}

private enum BackgroundImageError: LocalizedError {
    case invalidImage

    var errorDescription: String? {
        "The selected photo could not be used as a background."
    }
}

struct AppAppearanceBackground: View {
    @ObservedObject var appearance: AppearanceSettings

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                appearance.themePreset.background
                if let image = appearance.renderedBackgroundImage ?? appearance.backgroundImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .opacity(appearance.backgroundOpacity)
                    appearance.themePreset.background.opacity(0.48)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}
