import AppKit
import SwiftUI

private struct DailyUsageChartView: View {
    let days: [DailyTokenUsage]
    @Environment(\.calendar) private var calendar

    private var spansMonths: Bool {
        guard let first = days.first, let last = days.last else { return false }
        return !calendar.isDate(first.date, equalTo: last.date, toGranularity: .month)
    }

    private var scale: DailyUsageBarScale {
        DailyUsageBarScale(tokenCounts: days.map(\.totalTokens))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Daily trend")
                .font(.system(size: 12, weight: .semibold))

            HStack(alignment: .bottom, spacing: days.count > 15 ? 1 : 4) {
                let chartScale = scale
                let showsMonths = spansMonths
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    DailyUsageBarView(
                        day: day,
                        scale: chartScale,
                        monthLabel: showsMonths ? monthLabel(at: index) : nil,
                        isToday: day.id == days.last?.id,
                        compactLabels: days.count > 15,
                        tooltipAlignment: tooltipAlignment(at: index)
                    )
                }
            }
        }
    }

    private func monthLabel(at index: Int) -> String {
        let date = days[index].date
        guard index == 0 || !calendar.isDate(days[index - 1].date, equalTo: date, toGranularity: .month) else {
            return ""
        }
        return date.formatted(.dateTime.month(.abbreviated))
    }

    private func tooltipAlignment(at index: Int) -> HorizontalAlignment {
        let edgeCount = min(4, days.count / 2)
        if index < edgeCount { return .leading }
        if index >= days.count - edgeCount { return .trailing }
        return .center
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
    let monthLabel: String?
    let isToday: Bool
    let compactLabels: Bool
    let tooltipAlignment: HorizontalAlignment
    @State private var isHovered = false

    private var isCapped: Bool {
        scale.isCapped(day.totalTokens)
    }

    private var barHeight: CGFloat {
        DailyUsageBarMetrics.height(
            for: day.totalTokens,
            relativeTo: scale.displayMaximumTokens
        )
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
                .overlay(alignment: Alignment(horizontal: tooltipAlignment, vertical: .bottom)) {
                    if isHovered {
                        tooltip
                            .offset(y: -barHeight - 6)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }

            VStack(spacing: 1) {
                if let monthLabel {
                    Text(monthLabel)
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .frame(height: 10)
                }

                Text(day.date, format: .dateTime.day())
                    .font(.system(size: compactLabels ? 8 : 9, weight: isToday ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(height: 12)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .bottom)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .zIndex(isHovered ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(accessibilityValue)
    }

    private var tooltip: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(day.totalTokens.formatted()) tokens")
                .font(.system(size: 10, weight: .semibold))

            Text(day.date.formatted(date: .abbreviated, time: .omitted))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.primary.opacity(0.15), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
    }

    private var barColor: Color {
        day.totalTokens == 0 ? .white.opacity(0.10) : .white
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
    @Binding var period: CodexUsagePeriod
    private let modelPercentageWidth: CGFloat = 42

    var body: some View {
        let usage = summary[period]
        VStack(alignment: .leading, spacing: 14) {
            Text("Token usage on this Mac")
                .font(.system(size: StatusSectionLayout.titleFontSize, weight: .semibold))

            Picker("Usage period", selection: $period) {
                ForEach(CodexUsagePeriod.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.regular)
            .frame(maxWidth: .infinity)

            totalsView(usage.totals)

            if period != .today {
                Divider().opacity(0.35)
                DailyUsageChartView(days: usage.dailyUsage)
                    .id(period)
            }

            Divider().opacity(0.35)
            modelUsageView(usage.modelBreakdown)
        }
        .statusSectionCard()
    }

    private func totalsView(_ totals: TokenUsageTotals) -> some View {
        VStack(spacing: 7) {
            tokenMetric("Total", count: totals.totalTokens, isTotal: true)
            Divider().opacity(0.35)
            tokenMetric("Input", count: totals.inputTokens)
            tokenMetric("Cache", count: totals.cachedInputTokens)
                .help("Cached tokens included in input")
            tokenMetric("Output", count: totals.outputTokens)
        }
    }

    private func tokenMetric(_ title: String, count: Int, isTotal: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: isTotal ? .semibold : .medium))
                .foregroundStyle(isTotal ? .primary : .secondary)

            Spacer(minLength: 8)

            Text(count, format: .number)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(isTotal ? Color.white : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(count.formatted()) tokens")
    }

    private func modelUsageView(_ models: [ModelTokenUsage]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("Usage by model")
                    .font(.system(size: 12, weight: .semibold))

                if !models.isEmpty {
                    Spacer(minLength: 8)

                    Text("Tokens")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text("%")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: modelPercentageWidth, alignment: .trailing)
                        .accessibilityLabel("Percentage of tokens")
                        .help("Share of tokens used in the selected period")
                }
            }

            if models.isEmpty {
                Text("No model usage in this period")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(models) { usage in
                    let name = usage.model == "unknown" ? "Unknown model" : usage.model ?? "Other"
                    HStack(spacing: 8) {
                        Text(name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .help(name)

                        Spacer(minLength: 8)

                        Text(formattedTokenCount(usage.totalTokens))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .lineLimit(1)

                        Text("\(usage.percentage)%")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .frame(width: modelPercentageWidth, alignment: .trailing)
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(name), \(usage.totalTokens.formatted()) tokens, \(usage.percentage) percent")
                }
            }
        }
    }
}
