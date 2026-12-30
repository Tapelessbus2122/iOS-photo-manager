import SwiftUI

enum Theme {
    static var background: Color {
        let appearance = AppearanceSettings.shared
        return appearance.backgroundImageURL == nil
            ? appearance.themePreset.background
            : appearance.themePreset.background.opacity(0.52)
    }
    static var surface: Color { AppearanceSettings.shared.themePreset.surface }
    static var surfaceRaised: Color { AppearanceSettings.shared.themePreset.surfaceRaised }
    static var accent: Color { AppearanceSettings.shared.accentColor }
    static var accentSoft: Color { accent.opacity(0.16) }
    static var textPrimary: Color { AppearanceSettings.shared.themePreset.textPrimary }
    static var textSecondary: Color { AppearanceSettings.shared.themePreset.textSecondary }
    static let divider = Color(white: 0.22)
    static let success = Color(red: 0.42, green: 0.80, blue: 0.55)
    static let danger = Color(red: 0.94, green: 0.42, blue: 0.40)
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.05), lineWidth: 1)
                    )
            )
    }
}

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .tracking(1.4)
            .foregroundStyle(Theme.textSecondary)
    }
}

struct Pill: View {
    let text: String
    var tone: Color = Theme.textSecondary

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(tone.opacity(0.14)))
            .foregroundStyle(tone)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.black.opacity(0.86))
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tint.opacity(configuration.isPressed ? 0.75 : 1))
            )
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.textPrimary)
            .padding(.vertical, 11)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.surfaceRaised.opacity(configuration.isPressed ? 0.7 : 1))
            )
    }
}

extension Int64 {
    private static let byteFormatterLock = NSLock()
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var byteString: String {
        Self.byteFormatterLock.lock()
        defer { Self.byteFormatterLock.unlock() }
        return Self.byteFormatter.string(fromByteCount: self)
    }
}

extension Date {
    private static let shortFormatterLock = NSLock()
    private static let shortFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var shortString: String {
        Self.shortFormatterLock.lock()
        defer { Self.shortFormatterLock.unlock() }
        return Self.shortFormatter.string(from: self)
    }
}
