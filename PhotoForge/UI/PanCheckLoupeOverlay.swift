import SwiftUI
import UIKit

extension PanCheckVerdict {
    var tone: Color {
        switch self {
        case .panKeeper:
            return Theme.success
        case .borderlinePan:
            return .orange
        case .staticSharp:
            return Theme.accent
        case .mushyReject, .missedPanReject:
            return Theme.danger
        }
    }
}

struct PanCheckHeaderPill: View {
    let evaluation: PanCheckEvaluation
    var compact: Bool = false

    var body: some View {
        let tone = evaluation.verdict.tone
        HStack(spacing: compact ? 3 : 4) {
            Image(systemName: evaluation.verdict.symbol)
                .font(.system(size: compact ? 8 : 10))
            Text(
                compact
                    ? "\(evaluation.verdict.shortTitle) \(Int(evaluation.subjectScore.rounded()))/\(Int(evaluation.backgroundScore.rounded()))"
                    : "\(evaluation.verdict.title) · \(Int(evaluation.subjectScore.rounded()))/\(Int(evaluation.backgroundScore.rounded()))"
            )
            .font(.system(size: compact ? 9 : 11, weight: .bold, design: .rounded).monospacedDigit())
            .lineLimit(1)
        }
        .foregroundStyle(tone)
        .padding(.horizontal, compact ? 6 : 9)
        .padding(.vertical, compact ? 2 : 6)
        .background(tone.opacity(0.14), in: Capsule())
    }
}

struct PanCheckReticleBox: View {
    let normalizedPoint: CGPoint
    let regionSize: PanCheckRegionSize
    let containerRect: CGRect
    let verdict: PanCheckVerdict?

    var body: some View {
        let tone = verdict?.tone ?? Theme.accent
        let boxWidth = max(24, CGFloat(regionSize.halfSpan * 2.0) * containerRect.width)
        let boxHeight = max(24, CGFloat(regionSize.halfSpan * 2.0) * containerRect.height)
        let centerX = containerRect.minX + normalizedPoint.x * containerRect.width
        let centerY = containerRect.minY + normalizedPoint.y * containerRect.height

        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tone.opacity(0.08))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tone, lineWidth: 1.8)
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tone)
                .shadow(color: .black.opacity(0.75), radius: 1.5, x: 0, y: 0)
        }
        .frame(width: boxWidth, height: boxHeight)
        .position(x: centerX, y: centerY)
        .allowsHitTesting(false)
    }
}

struct PanCheckRegionSizeControl: View {
    @Binding var selection: PanCheckRegionSize
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 2 : 4) {
            ForEach(PanCheckRegionSize.allCases) { size in
                let isSelected = selection == size
                Button {
                    selection = size
                } label: {
                    Text(size.shortLabel)
                        .font(.system(size: compact ? 9 : 11, weight: .bold, design: .rounded))
                        .foregroundStyle(isSelected ? .black : .white.opacity(0.85))
                        .frame(minWidth: compact ? 22 : 26, minHeight: compact ? 18 : 24)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? Theme.accent : .white.opacity(0.14))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pan check box \(size.title)")
            }
        }
        .padding(compact ? 2 : 3)
        .background(.black.opacity(0.72), in: Capsule(style: .continuous))
    }
}

struct PanCheckLoupeCard: View {
    let loupePatch: UIImage
    let evaluation: PanCheckEvaluation?
    var loupeSize: CGFloat = 108
    var compact: Bool = false
    var regionSizeBinding: Binding<PanCheckRegionSize>? = nil

    var body: some View {
        let tone = evaluation?.verdict.tone ?? Theme.accent
        let cardWidth = compact ? loupeSize : max(loupeSize, 134)

        VStack(spacing: compact ? 3 : 4) {
            VStack(spacing: 0) {
                ZStack {
                    Image(uiImage: loupePatch)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFill()
                        .frame(width: cardWidth, height: loupeSize)
                        .clipped()

                    Circle()
                        .strokeBorder(.white.opacity(0.75), lineWidth: 1)
                        .frame(width: compact ? 12 : 14, height: compact ? 12 : 14)
                }
                .overlay(alignment: .topLeading) {
                    if let evaluation {
                        HStack(spacing: 2) {
                            Image(systemName: evaluation.verdict.symbol)
                                .font(.system(size: compact ? 7 : 8, weight: .bold))
                            Text(compact ? evaluation.verdict.shortTitle : evaluation.verdict.title)
                                .font(.system(size: compact ? 7 : 8.5, weight: .bold, design: .rounded))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, compact ? 4 : 6)
                        .padding(.vertical, 2)
                        .background(tone.opacity(0.92), in: Capsule())
                        .padding(4)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    if let evaluation {
                        HStack(spacing: 4) {
                            Text("Tap \(Int(evaluation.subjectScore.rounded()))")
                                .foregroundStyle(.white)
                            Text("·")
                                .foregroundStyle(.white.opacity(0.45))
                            Text("BG \(Int(evaluation.backgroundScore.rounded()))")
                                .foregroundStyle(.white.opacity(0.8))
                            Spacer(minLength: 2)
                            Text(formattedRatio(evaluation.separationRatio))
                                .foregroundStyle(tone)
                        }
                        .font(.system(size: compact ? 7.5 : 9, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)

                        if !compact {
                            HStack(spacing: 4) {
                                Text(evaluation.verdict.subtitle)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if evaluation.backgroundStreakiness >= 45 {
                                    Text("Streak \(Int(evaluation.backgroundStreakiness.rounded()))%")
                                        .foregroundStyle(Theme.accent)
                                        .monospacedDigit()
                                }
                            }
                            .font(.system(size: 7.5, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                        } else if evaluation.backgroundStreakiness >= 45 {
                            Text("Streak \(Int(evaluation.backgroundStreakiness.rounded()))%")
                                .font(.system(size: 7, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                        }
                    } else {
                        Text("Tap subject to score")
                            .font(.system(size: compact ? 7.5 : 8.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, compact ? 5 : 7)
                .padding(.vertical, compact ? 4 : 5)
                .frame(width: cardWidth, alignment: .leading)
                .background(.black.opacity(0.84))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tone, lineWidth: 1.6)
            )
            .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
            .allowsHitTesting(false)

            if let regionSizeBinding {
                PanCheckRegionSizeControl(selection: regionSizeBinding, compact: true)
            }
        }
    }

    private func formattedRatio(_ ratio: Double) -> String {
        if ratio >= 10 {
            return String(format: "%.0f×", ratio)
        }
        return String(format: "%.1f×", ratio)
    }
}
