import AppKit
import SwiftUI

struct DailyUsageCardView: View {
    let days: [DailyTokenUsage]

    private var scale: DailyUsageBarScale {
        DailyUsageBarScale(tokenCounts: days.map(\.totalTokens))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeaderView(
                icon: "chart.bar",
                title: "Daily Usage on This Mac",
                trailing: "15d"
            )

            HStack(alignment: .bottom, spacing: 4) {
                let chartScale = scale
                ForEach(days) { day in
                    DailyUsageBarView(
                        day: day,
                        scale: chartScale,
                        tooltipHorizontalOffset: tooltipHorizontalOffset(for: day)
                    )
                }
            }
            .frame(height: 80, alignment: .bottom)
        }
        .statusSectionCard()
    }

    private func tooltipHorizontalOffset(for day: DailyTokenUsage) -> CGFloat {
        if day.id == days.first?.id { return 24 }
        if day.id == days.last?.id { return -24 }
        return 0
    }
}

struct DailyUsageBarScale: Equatable {
    static let isolatedOutlierMultiplier = 2.5
    static let displayHeadroomMultiplier = 1.2

    let displayMaximumTokens: Int
    let hasCappedOutlier: Bool

    init(tokenCounts: [Int]) {
        let positiveCounts = tokenCounts.filter { $0 > 0 }.sorted(by: >)
        guard let actualMaximum = positiveCounts.first else {
            displayMaximumTokens = 1
            hasCappedOutlier = false
            return
        }

        guard positiveCounts.count > 1 else {
            displayMaximumTokens = actualMaximum
            hasCappedOutlier = false
            return
        }

        let secondHighest = positiveCounts[1]
        hasCappedOutlier = Double(actualMaximum) > Double(secondHighest) * Self.isolatedOutlierMultiplier

        if hasCappedOutlier {
            displayMaximumTokens = max(
                Int(ceil(Double(secondHighest) * Self.displayHeadroomMultiplier)),
                1
            )
        } else {
            displayMaximumTokens = actualMaximum
        }
    }

    func isCapped(_ tokenCount: Int) -> Bool {
        hasCappedOutlier && tokenCount > displayMaximumTokens
    }
}

enum DailyUsageBarMetrics {
    static let plotHeight: CGFloat = 58
    static let maximumHeight: CGFloat = 54
    static let minimumNonzeroHeight: CGFloat = 2
    static let zeroHeight: CGFloat = 2

    static func height(for totalTokens: Int, relativeTo maxTokens: Int) -> CGFloat {
        guard totalTokens > 0 else { return zeroHeight }
        guard maxTokens > 0 else { return minimumNonzeroHeight }

        let ratio = min(max(CGFloat(totalTokens) / CGFloat(maxTokens), 0), 1)
        return max(minimumNonzeroHeight, ratio * maximumHeight)
    }
}

private struct DailyUsageBarView: View {
    let day: DailyTokenUsage
    let scale: DailyUsageBarScale
    let tooltipHorizontalOffset: CGFloat
    @State private var isHovered = false

    private var ratio: Double {
        min(max(Double(day.totalTokens) / Double(scale.displayMaximumTokens), 0), 1)
    }

    private var isCapped: Bool {
        scale.isCapped(day.totalTokens)
    }

    private var barHeight: CGFloat {
        DailyUsageBarMetrics.height(
            for: day.totalTokens,
            relativeTo: scale.displayMaximumTokens
        )
    }

    private var isMonday: Bool {
        Calendar.current.component(.weekday, from: day.date) == 2
    }

    var body: some View {
        VStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(barColor)
                .frame(height: barHeight)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .top) {
                    if isCapped {
                        DailyUsageScaleBreakShape()
                            .stroke(
                                Color.black.opacity(0.48),
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                            )
                            .frame(width: 12, height: 7)
                            .padding(.top, 5)
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: DailyUsageBarMetrics.plotHeight, alignment: .bottom)
                .overlay(alignment: .bottom) {
                    if isHovered {
                        Text("\(day.totalTokens.formatted()) tokens")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background {
                                Capsule()
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .overlay {
                                        Capsule()
                                            .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                                    }
                                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                                }
                            .offset(x: tooltipHorizontalOffset, y: -(barHeight + 7))
                    }
                }

            Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.system(size: 9, weight: isMonday ? .bold : .medium))
                .foregroundStyle(isMonday ? Color.green : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .frame(height: 12)
        }
        .frame(maxWidth: .infinity, minHeight: 75, maxHeight: 75, alignment: .bottom)
        .overlay(alignment: .leading) {
            if isMonday {
                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(width: 0.5, height: DailyUsageBarMetrics.plotHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .offset(x: -2)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .zIndex(isHovered ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(accessibilityValue)
    }

    private var barColor: Color {
        if day.totalTokens == 0 { return Color.primary.opacity(0.10) }
        if isCapped { return .orange }
        if scale.hasCappedOutlier { return .green }
        if ratio >= 0.72 { return .orange }
        return .green
    }

    private var accessibilityValue: String {
        let value = "\(day.totalTokens.formatted()) tokens"
        return isCapped ? "\(value), exceeds chart scale" : value
    }
}

private struct DailyUsageScaleBreakShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let segmentWidth = rect.width * 0.36

        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + segmentWidth, y: rect.minY))
        path.move(to: CGPoint(x: rect.maxX - segmentWidth, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

struct TokenUsageCardView: View {
    let summary: CodexUsageSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeaderView(icon: "number", title: "Token Usage on This Mac", trailing: nil)

            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    tokenHeader("Input")
                    tokenHeader("Output")
                    tokenHeader("Cache")
                    tokenHeader("Total")
                }

                TokenUsageGridRowView(title: "Today", totals: summary.today)
                TokenUsageGridRowView(title: "This Month", totals: summary.currentMonth)
            }

            Divider()
                .opacity(0.35)

            if summary.modelBreakdown.isEmpty {
                Text("No model usage yet")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Model Usage")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)

                    ForEach(summary.modelBreakdown) { usage in
                        HStack(spacing: 8) {
                            Text(displayModelName(usage.model))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)

                            Spacer(minLength: 8)

                            Text(formattedTokenCount(usage.totalTokens))
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)

                            Text("\(usage.percentage)%")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .statusSectionCard()
    }

    private func tokenHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
    }

    private func displayModelName(_ model: String) -> String {
        model == "unknown" ? "Unknown model" : model
    }
}

private struct TokenUsageGridRowView: View {
    let title: String
    let totals: TokenUsageTotals

    var body: some View {
        GridRow {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .gridColumnAlignment(.leading)

            tokenValue(totals.inputTokens)
            tokenValue(totals.outputTokens)
            tokenValue(totals.cachedInputTokens)
            tokenValue(totals.totalTokens)
        }
    }

    private func tokenValue(_ value: Int) -> some View {
        Text(formattedTokenCount(value))
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(value == 0 ? .secondary : .primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}
