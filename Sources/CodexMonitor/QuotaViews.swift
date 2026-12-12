import AppKit
import SwiftUI

struct ProviderUsageSectionView<Accessory: View>: View {
    let provider: TokenProvider
    let snapshot: RateLimitsSnapshot?
    let message: String?
    let statusLabel: String?
    let displayMode: LimitDisplayMode
    let showsFiveHourUsage: Bool
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ProviderIconView(provider: provider, size: 15)
                    .foregroundStyle(.primary)

                Text(provider.displayName)
                    .font(.system(size: 12, weight: .bold))

                Spacer()

                Text(statusText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            if let snapshot {
                VStack(spacing: 10) {
                    if showsFiveHourUsage {
                        LimitCardView(
                            icon: "clock",
                            title: snapshot.primary?.windowDurationMins == 300 ? "5-Hour Session" : snapshot.primary?.displayName ?? "5-Hour Session",
                            window: snapshot.primary,
                            showsWeekScale: false,
                            displayMode: displayMode
                        )
                    }
                    LimitCardView(
                        icon: "calendar",
                        title: snapshot.secondary?.windowDurationMins == 10_080 ? "Weekly Limit" : snapshot.secondary?.displayName ?? "Weekly Limit",
                        window: snapshot.secondary,
                        showsWeekScale: snapshot.secondary?.windowDurationMins == 10_080,
                        displayMode: displayMode
                    )
                }
            } else if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .statJackCardBackground()
            }

            accessory()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusText: String {
        statusLabel ?? (snapshot == nil ? "Waiting" : "Live")
    }

    private var statusColor: Color {
        switch statusText {
        case "Live":
            return .green
        case "Snapshot", "Running":
            return .orange
        default:
            return .secondary
        }
    }
}

struct RateLimitResetCreditsCardView: View {
    let summary: RateLimitResetCreditsSummary

    private let columns = Array(
        repeating: GridItem(.flexible(minimum: 0), spacing: 6),
        count: 3
    )

    private var credits: [RateLimitResetCredit] {
        summary.credits ?? []
    }

    private var availabilityText: String {
        "\(summary.availableCount) available"
    }

    private var emptyText: String {
        if summary.availableCount == 0 {
            return "No resets available"
        }
        return "Reset details are currently unavailable"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeaderView(
                icon: "arrow.counterclockwise.circle",
                title: "Usage Limit Resets",
                trailing: availabilityText
            )

            if credits.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                        ForEach(credits) { credit in
                            RateLimitResetCreditTagView(
                                credit: credit,
                                referenceDate: context.date
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .statusSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Usage limit resets")
    }
}

private struct RateLimitResetCreditTagView: View {
    let credit: RateLimitResetCredit
    let referenceDate: Date

    var body: some View {
        expirationText
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background {
                Capsule()
                    .fill(Color.green.opacity(0.09))
                    .overlay {
                        Capsule()
                            .stroke(Color.green.opacity(0.22), lineWidth: 0.5)
                    }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let expirationDate = credit.expirationDate else {
            return "No expiration date"
        }

        let date = expirationDate.formatted(.dateTime.month(.wide).day())
        let remaining = credit.expirationText(relativeTo: referenceDate)
        if remaining == "Expired" {
            return "Expired \(date)"
        }
        return "Expires \(date), \(remaining) remaining"
    }

    private var expirationText: Text {
        guard let expirationDate = credit.expirationDate else {
            return Text("No expiry")
                .foregroundColor(.secondary)
        }

        return Text(expirationDate, format: .dateTime.month(.abbreviated).day())
            .foregroundColor(.white)
        + Text(" · \(credit.expirationText(relativeTo: referenceDate))")
            .foregroundColor(.secondary)
    }
}

private struct LimitCardView: View {
    let icon: String
    let title: String
    let window: RateLimitWindow?
    let showsWeekScale: Bool
    let displayMode: LimitDisplayMode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tintColor)
                        .frame(width: 16)

                    Text(title)
                        .font(.system(size: StatusSectionLayout.titleFontSize, weight: .semibold))
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(percentText)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(tintColor)
                }
            }

            if showsWeekScale {
                SegmentedUsageBarView(value: displayMode.barValue(for: window), tint: tintColor)
            } else {
                UsageBarView(value: displayMode.barValue(for: window), tint: tintColor)
            }

            TimelineView(.periodic(from: .now, by: 60)) { context in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    resetText(relativeTo: context.date)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 8)

                    Text(paceText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tintColor)
                        .lineLimit(1)
                }
            }
        }
        .statusSectionCard()
    }

    private var percentText: String {
        guard let percent = displayMode.percent(for: window) else { return "--" }
        return "\(percent)%"
    }

    private func resetText(relativeTo referenceDate: Date) -> Text {
        guard let resetDate = window?.resetDate else {
            return Text("Resets unavailable")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
        }

        let components = resetTextComponents(
            for: resetDate,
            relativeTo: referenceDate
        )

        return Text(components.relative == "now" ? "Resets " : "Resets in ")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.secondary)
        + Text(components.relative)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
        + Text(" at ")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.secondary)
        + Text(components.absolute)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
    }

    private func resetTextComponents(
        for resetDate: Date,
        relativeTo referenceDate: Date
    ) -> (relative: String, absolute: String) {
        let relativeText = window?.detailedResetText(relativeTo: referenceDate) ?? "now"
        let timeText = resetDate.formatted(date: .omitted, time: .shortened)
        let absoluteText: String

        if window?.windowDurationMins == 300 {
            absoluteText = timeText
        } else {
            let dateText = resetDate.formatted(.dateTime.month(.abbreviated).day())
            absoluteText = "\(dateText), \(timeText)"
        }

        return (relativeText, absoluteText)
    }

    private var paceText: String {
        guard let window else { return "Waiting" }
        return "Quota: \(window.pace.title)"
    }

    private var tintColor: Color {
        displayMode.tint(for: window)
    }

}

struct UsageBarView: View {
    static func fillWidth(value: Double, width: CGFloat) -> CGFloat {
        value > 0 ? min(width, max(6, width * value)) : 0
    }

    let value: Double
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))

                Capsule()
                    .fill(tint)
                    .frame(width: Self.fillWidth(value: value, width: geometry.size.width))
            }
        }
        .frame(height: 6)
    }
}

struct SegmentedUsageBarView: View {
    let value: Double
    let tint: Color

    private let segmentCount = 7
    private let segmentHeight: CGFloat = 6

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<segmentCount, id: \.self) { index in
                GeometryReader { geometry in
                    let ratio = fillRatio(for: index)

                    Capsule()
                        .fill(ratio >= 1 ? tint : Color.primary.opacity(0.08))
                        .overlay(alignment: .leading) {
                            if ratio > 0, ratio < 1 {
                                Capsule()
                                    .fill(tint)
                                    .frame(
                                        width: min(
                                            geometry.size.width,
                                            max(segmentHeight, geometry.size.width * ratio)
                                        )
                                    )
                            }
                        }
                        .clipShape(Capsule())
                }
                .frame(height: segmentHeight)
            }
        }
        .frame(height: segmentHeight)
    }

    private func fillRatio(for index: Int) -> Double {
        let clamped = min(max(value, 0), 1)
        let segmentStart = Double(index) / Double(segmentCount)
        let segmentEnd = Double(index + 1) / Double(segmentCount)

        if clamped >= segmentEnd { return 1 }
        if clamped <= segmentStart { return 0 }
        return (clamped - segmentStart) / (segmentEnd - segmentStart)
    }
}
