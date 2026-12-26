import AppKit
import SwiftUI

struct ProviderUsageSectionView<Accessory: View>: View {
    let snapshot: RateLimitsSnapshot?
    let message: String?
    let displayMode: LimitDisplayMode
    let showsFiveHourUsage: Bool
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let snapshot {
                Grid(horizontalSpacing: 10) {
                    GridRow {
                        if showsFiveHourUsage {
                            LimitCardView(
                                quotaName: quotaName(for: snapshot.primary, standardMinutes: 300, standardName: "5-hour quota"),
                                window: snapshot.primary,
                                displayMode: displayMode
                            )
                        }
                        LimitCardView(
                            quotaName: quotaName(for: snapshot.secondary, standardMinutes: 10_080, standardName: "Weekly quota"),
                            window: snapshot.secondary,
                            displayMode: displayMode
                        )
                    }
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
            } else {
                EmptyStatusView(message: "Codex should be installed and logged in.")
            }

            accessory()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quotaName(for window: RateLimitWindow?, standardMinutes: Int, standardName: String) -> String {
        guard let window, let duration = window.windowDurationMins, duration != standardMinutes else {
            return standardName
        }
        return "\(window.displayName) quota"
    }
}

struct UsageCreditCardsView: View {
    let credits: CreditsSnapshot?
    let resets: RateLimitResetCreditsSummary?
    @State private var showsAllResetDates = false

    private let maximumVisibleDates = 3
    private let columns = Array(
        repeating: GridItem(.flexible(minimum: 0), spacing: 6),
        count: 3
    )

    var body: some View {
        Grid(horizontalSpacing: 10) {
            GridRow {
                if let credits {
                    let balance = credits.balance.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
                    summaryCard(
                        title: "Credits",
                        value: credits.unlimited ? "Unlimited" : credits.balance ?? (credits.hasCredits ? "Available" : "0"),
                        isAvailable: credits.unlimited || (balance.map { $0 > 0 } ?? credits.hasCredits)
                    ) {
                        EmptyView()
                    }
                }
                if let resets {
                    let dates = resets.credits ?? []
                    let hint = resets.availableCount > 0 && dates.isEmpty ? "Reset details are currently unavailable" : ""
                    summaryCard(
                        title: "Usage Limit Resets",
                        value: resets.availableCount.formatted(),
                        isAvailable: resets.availableCount > 0
                    ) {
                        if !dates.isEmpty {
                            resetDates(dates)
                        }
                    }
                    .help(hint)
                    .accessibilityHint(hint)
                }
            }
        }
    }

    private func resetDates(_ dates: [RateLimitResetCredit]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                    ForEach(dates.prefix(showsAllResetDates ? dates.count : maximumVisibleDates)) { credit in
                        RateLimitResetCreditDateView(credit: credit, referenceDate: context.date)
                    }
                }
            }

            if dates.count > maximumVisibleDates {
                Button {
                    showsAllResetDates.toggle()
                } label: {
                    Text(showsAllResetDates ? "Show less" : "Show all")
                        .font(.system(size: 10, weight: .medium))
                        .underline()
                        .frame(minHeight: 22, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsAllResetDates ? "Show fewer reset dates" : "Show all \(dates.count) reset dates")
            }
        }
        .padding(.top, 3)
    }

    private func summaryCard<Details: View>(
        title: String,
        value: String,
        isAvailable: Bool,
        @ViewBuilder details: () -> Details
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: StatusSectionLayout.titleFontSize, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)

                Text(value)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isAvailable ? Color.green : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .accessibilityElement(children: .combine)

            details()
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .statJackCardBackground()
        .accessibilityElement(children: .contain)
    }
}

private struct RateLimitResetCreditDateView: View {
    let credit: RateLimitResetCredit
    let referenceDate: Date
    @State private var showsExpiryDetails = false

    var body: some View {
        let details = expiryDetails
        Text(dateText)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(0.08), in: Capsule())
            .contentShape(Rectangle())
            .onHover { showsExpiryDetails = $0 }
            .overlay(alignment: .bottomTrailing) {
                if showsExpiryDetails {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(details.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)

                        if let remaining = details.remaining {
                            Text(remaining)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(.primary.opacity(0.15), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .offset(y: -24)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .zIndex(showsExpiryDetails ? 1 : 0)
            .accessibilityLabel(details.remaining.map { "\(details.title). \($0)" } ?? details.title)
    }

    private var dateText: String {
        credit.expirationDate?.formatted(.dateTime.month(.abbreviated).day()) ?? "No expiry"
    }

    private var expiryDetails: (title: String, remaining: String?) {
        guard let expirationDate = credit.expirationDate else {
            return ("No expiration date", nil)
        }

        let date = expirationDate.formatted(date: .abbreviated, time: .shortened)
        if expirationDate <= referenceDate {
            return ("Expired \(date)", nil)
        }
        return ("Expires \(date)", "\(credit.expirationText(relativeTo: referenceDate)) remaining")
    }
}

private struct LimitCardView: View {
    let quotaName: String
    let window: RateLimitWindow?
    let displayMode: LimitDisplayMode
    private static let minimumHeight: CGFloat = 110

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(displayMode == .remaining ? "\(quotaName) left" : "\(quotaName) used")
                    .font(.system(size: StatusSectionLayout.titleFontSize, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)

                Text(percentText)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .foregroundStyle(tintColor)
                    .accessibilityLabel(window == nil ? "Usage unavailable" : "\(percentText) \(displayMode.title.lowercased())")

                if window?.remainingPercent == 0 {
                    Text("Limit reached")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tintColor)
                }
            }

            Spacer(minLength: 10)

            TimelineView(.periodic(from: .now, by: 60)) { context in
                resetDetails(relativeTo: context.date)
            }
        }
        .frame(
            minWidth: 0,
            maxWidth: .infinity,
            minHeight: Self.minimumHeight - 2 * StatusSectionLayout.contentPadding,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .statusSectionCard()
    }

    private var percentText: String {
        guard let percent = displayMode.percent(for: window) else { return "--" }
        return "\(percent)%"
    }

    private func resetDetails(relativeTo referenceDate: Date) -> some View {
        let countdown = window?.detailedResetText(relativeTo: referenceDate)
        let title = countdown.map { $0 == "now" ? "Resets now" : "Resets in \($0)" } ?? "Reset time unavailable"
        let exactTime = window?.resetDate.map { date in
            "Reset time: \(date.formatted(date: .abbreviated, time: .shortened))"
        }
        let accessibleTitle = exactTime.map { "\(title). \($0)" } ?? title

        return Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .help(exactTime ?? "")
            .accessibilityLabel(accessibleTitle)
    }

    private var tintColor: Color {
        displayMode.tint(for: window)
    }
}
