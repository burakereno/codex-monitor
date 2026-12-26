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

    func percent(for window: RateLimitWindow?) -> Int? {
        switch self {
        case .remaining:
            return window?.remainingPercent
        case .used:
            return window.map { 100 - $0.remainingPercent }
        }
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

enum PanelIconStyle {
    static let foreground = Color.white.opacity(0.5)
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

struct EmptyStatusView: View {
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.badge.questionmark")
                .font(.largeTitle)
                .foregroundStyle(PanelIconStyle.foreground)
                .accessibilityHidden(true)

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
