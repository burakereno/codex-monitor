import AppKit
import SwiftUI

enum LimitDisplayMode: String, CaseIterable, Identifiable {
    case remaining
    case used

    static let storageKey = "limitDisplayMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .remaining:
            return "Remaining"
        case .used:
            return "Used"
        }
    }

    var description: String {
        switch self {
        case .remaining:
            return "Bars and values show remaining quota"
        case .used:
            return "Bars and values show consumed quota"
        }
    }

    func percent(for window: RateLimitWindow?) -> Int? {
        switch self {
        case .remaining:
            return window?.remainingPercent
        case .used:
            return window.map { 100 - $0.remainingPercent }
        }
    }

    func barValue(for window: RateLimitWindow?) -> Double {
        Double(percent(for: window) ?? 0) / 100
    }

    func tint(for window: RateLimitWindow?) -> Color {
        switch window?.remainingColorLevel {
        case .high:
            return .green
        case .medium:
            return .orange
        case .low:
            return .red
        case .none:
            return .secondary
        }
    }
}

private struct StatJackCardBackground: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(cardFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .stroke(cardHighlight, lineWidth: 0.5)
                    }
                    .shadow(color: cardShadow, radius: 8, y: 2)
            }
    }

    private var cardFill: Color {
        if colorScheme == .dark {
            return Color.black.opacity(0.30)
        }
        return Color.black.opacity(0.03)
    }

    private var cardHighlight: Color {
        if colorScheme == .dark {
            return Color.white.opacity(0.07)
        }
        return Color.black.opacity(0.045)
    }

    private var cardShadow: Color {
        colorScheme == .dark ? Color.black.opacity(0.32) : Color.black.opacity(0.065)
    }
}

enum StatusSectionLayout {
    static let contentPadding: CGFloat = 16
    static let titleFontSize: CGFloat = 12
}

extension View {
    func statJackCardBackground(cornerRadius: CGFloat = 10) -> some View {
        modifier(StatJackCardBackground(cornerRadius: cornerRadius))
    }

    func statusSectionCard() -> some View {
        padding(StatusSectionLayout.contentPadding)
            .statJackCardBackground()
    }
}

func formattedTokenCount(_ value: Int) -> String {
    let sign = value < 0 ? "-" : ""
    let absolute = abs(value)

    if absolute >= 1_000_000 {
        let formatted = Double(absolute) / 1_000_000
        return "\(sign)\(String(format: formatted >= 10 ? "%.0f" : "%.1f", formatted))M"
    }

    if absolute >= 1_000 {
        let formatted = Double(absolute) / 1_000
        return "\(sign)\(String(format: formatted >= 10 ? "%.0f" : "%.1f", formatted))k"
    }

    return "\(value)"
}

struct CardHeaderView: View {
    let icon: String
    let title: String
    let trailing: String?

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.green)
                .frame(width: 15)

            Text(title)
                .font(.system(size: StatusSectionLayout.titleFontSize, weight: .semibold))

            Spacer(minLength: 8)

            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background {
                        Capsule()
                            .fill(Color.green.opacity(0.12))
                    }
            }
        }
    }
}

struct LastUpdatedCardView: View {
    let text: String
    let isRefreshing: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isRefreshing ? "arrow.triangle.2.circlepath" : "clock")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14)

            Text(isRefreshing ? "Refreshing Codex" : text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .statJackCardBackground(cornerRadius: 8)
    }
}

struct EmptyStatusView: View {
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.badge.questionmark")
                .font(.largeTitle)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)

            Text("No Status Yet")
                .font(.headline)

            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
    }
}
