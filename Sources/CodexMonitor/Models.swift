import Foundation

struct RateLimitsResponse: Decodable {
    let rateLimits: RateLimitsSnapshot
    let rateLimitsByLimitId: [String: RateLimitsSnapshot]?
    let rateLimitResetCredits: RateLimitResetCreditsSummary?
}

struct RateLimitsUpdatedNotification: Decodable {
    let rateLimits: RateLimitsSnapshot
}

struct CodexAccountSnapshot {
    let rateLimits: RateLimitsSnapshot
    let rateLimitResetCredits: RateLimitResetCreditsSummary?
}

struct RateLimitsSnapshot: Decodable {
    let limitId: String?
    let limitName: String?
    let primary: RateLimitWindow?
    let secondary: RateLimitWindow?
    let credits: CreditsSnapshot?
    let planType: String?
    let rateLimitReachedType: String?
}

struct RateLimitWindow: Decodable {
    let usedPercent: Int
    let resetsAt: Int?
    let windowDurationMins: Int?
}

extension RateLimitsSnapshot {
    private static let fiveHourWindowDurationMins = 300
    private static let weeklyWindowDurationMins = 10_080

    var isCodexQuota: Bool { limitId == nil || limitId == "codex" }

    var normalizedCodexWindows: RateLimitsSnapshot {
        let windows: (primary: RateLimitWindow?, secondary: RateLimitWindow?)

        if primary?.windowDurationMins == Self.weeklyWindowDurationMins {
            if secondary?.windowDurationMins == Self.fiveHourWindowDurationMins {
                windows = (secondary, primary)
            } else if secondary == nil {
                windows = (nil, primary)
            } else {
                return self
            }
        } else if primary == nil,
                  secondary?.windowDurationMins == Self.fiveHourWindowDurationMins {
            windows = (secondary, nil)
        } else {
            return self
        }

        return RateLimitsSnapshot(
            limitId: limitId,
            limitName: limitName,
            primary: windows.primary,
            secondary: windows.secondary,
            credits: credits,
            planType: planType,
            rateLimitReachedType: rateLimitReachedType
        )
    }

    func mergingSparseUpdate(_ update: RateLimitsSnapshot) -> RateLimitsSnapshot {
        guard update.isCodexQuota else { return self }
        let normalized = update.normalizedCodexWindows
        if let planType, let updatedPlanType = normalized.planType, planType != updatedPlanType {
            return normalized
        }
        return RateLimitsSnapshot(
            limitId: normalized.limitId ?? limitId,
            limitName: normalized.limitName ?? limitName,
            primary: normalized.primary ?? primary,
            secondary: normalized.secondary ?? secondary,
            credits: normalized.credits ?? credits,
            planType: normalized.planType ?? planType,
            rateLimitReachedType: normalized.rateLimitReachedType ?? rateLimitReachedType
        )
    }
}

struct CreditsSnapshot: Decodable {
    let balance: String?
    let hasCredits: Bool
    let unlimited: Bool
}

struct RateLimitResetCreditsSummary: Decodable, Equatable {
    let availableCount: Int
    let credits: [RateLimitResetCredit]?
}

struct RateLimitResetCredit: Decodable, Equatable, Identifiable {
    let id: String
    let title: String?
    let description: String?
    let resetType: String
    let status: String
    let grantedAt: Int
    let expiresAt: Int?

    var expirationDate: Date? {
        expiresAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    func expirationText(relativeTo referenceDate: Date) -> String {
        guard let expirationDate else { return "No expiry" }
        guard expirationDate > referenceDate else { return "Expired" }
        return ResetTimeFormatting.detailedRemaining(
            until: expirationDate,
            relativeTo: referenceDate
        )
    }
}

enum CodexUsagePeriod: CaseIterable, Hashable {
    case today
    case lastFifteenDays
    case currentMonth

    var title: String {
        switch self {
        case .today: "Today"
        case .lastFifteenDays: "Last 15 days"
        case .currentMonth: "This month"
        }
    }

    func startDate(endingOn today: Date, calendar: Calendar) -> Date {
        switch self {
        case .today:
            return today
        case .lastFifteenDays:
            return calendar.date(byAdding: .day, value: -14, to: today) ?? today
        case .currentMonth:
            return calendar.dateInterval(of: .month, for: today)?.start ?? today
        }
    }

    func dates(endingOn today: Date, calendar: Calendar) -> [Date] {
        let start = startDate(endingOn: today, calendar: calendar)
        let lastOffset = max(0, calendar.dateComponents([.day], from: start, to: today).day ?? 0)
        return (0...lastOffset).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

struct CodexUsagePeriodSummary: Equatable {
    let totals: TokenUsageTotals
    let dailyUsage: [DailyTokenUsage]
    let modelBreakdown: [ModelTokenUsage]
}

struct CodexUsageSummary: Equatable {
    let today: CodexUsagePeriodSummary
    let lastFifteenDays: CodexUsagePeriodSummary
    let currentMonth: CodexUsagePeriodSummary
    var isIncomplete = false

    subscript(period: CodexUsagePeriod) -> CodexUsagePeriodSummary {
        switch period {
        case .today: today
        case .lastFifteenDays: lastFifteenDays
        case .currentMonth: currentMonth
        }
    }

    static func empty(referenceDate: Date = Date(), calendar: Calendar = .current) -> CodexUsageSummary {
        let todayStart = calendar.startOfDay(for: referenceDate)
        func emptyPeriod(_ period: CodexUsagePeriod) -> CodexUsagePeriodSummary {
            let days = period.dates(endingOn: todayStart, calendar: calendar).map {
                DailyTokenUsage(date: $0, totalTokens: 0)
            }
            return CodexUsagePeriodSummary(totals: .zero, dailyUsage: days, modelBreakdown: [])
        }

        return CodexUsageSummary(
            today: emptyPeriod(.today),
            lastFifteenDays: emptyPeriod(.lastFifteenDays),
            currentMonth: emptyPeriod(.currentMonth)
        )
    }
}

struct DailyTokenUsage: Equatable, Identifiable {
    let date: Date
    let totalTokens: Int

    var id: Date { date }
}

struct TokenUsageTotals: Equatable {
    var inputTokens: Int
    var cachedInputTokens: Int
    var outputTokens: Int
    var reasoningOutputTokens: Int
    var totalTokens: Int

    static let zero = TokenUsageTotals(
        inputTokens: 0,
        cachedInputTokens: 0,
        outputTokens: 0,
        reasoningOutputTokens: 0,
        totalTokens: 0
    )

    mutating func add(_ other: TokenUsageTotals) {
        inputTokens += other.inputTokens
        cachedInputTokens += other.cachedInputTokens
        outputTokens += other.outputTokens
        reasoningOutputTokens += other.reasoningOutputTokens
        totalTokens += other.totalTokens
    }
}

struct ModelTokenUsage: Equatable, Identifiable {
    let model: String?
    let totalTokens: Int
    let percentage: Int

    var id: String? { model }
}

extension RateLimitWindow {
    var remainingPercent: Int {
        100 - min(100, max(0, usedPercent))
    }

    var remainingColorLevel: RateLimitColorLevel {
        if remainingPercent <= 20 { return .low }
        if remainingPercent <= 50 { return .medium }
        return .high
    }

    var resetDate: Date? {
        resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    func compactResetText(relativeTo date: Date = Date()) -> String? {
        guard let resetDate else { return nil }
        guard resetDate > date else { return "now" }
        return ResetTimeFormatting.compactRemaining(
            until: resetDate,
            relativeTo: date,
            prefersDays: windowDurationMins != 300
        )
    }

    func detailedResetText(relativeTo referenceDate: Date) -> String? {
        guard let resetDate else { return nil }
        guard resetDate > referenceDate else { return "now" }
        return ResetTimeFormatting.detailedRemaining(
            until: resetDate,
            relativeTo: referenceDate
        )
    }

    var shortLabel: String? {
        guard let minutes = windowDurationMins, minutes > 0 else { return nil }
        if minutes == 10_080 { return "W" }
        if minutes % 1_440 == 0 { return "\(minutes / 1_440)d" }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }

    var displayName: String {
        guard let windowDurationMins else { return "Usage" }
        if windowDurationMins == 300 { return "5 hours" }
        if windowDurationMins == 10_080 { return "Weekly" }
        if windowDurationMins % 1_440 == 0 { return "\(windowDurationMins / 1_440)d window" }
        if windowDurationMins % 60 == 0 { return "\(windowDurationMins / 60)h window" }
        return "\(windowDurationMins)m window"
    }
}

enum ResetTimeFormatting {
    static func compactRemaining(
        until date: Date,
        relativeTo referenceDate: Date = Date(),
        prefersDays: Bool
    ) -> String {
        let seconds = remainingSeconds(until: date, relativeTo: referenceDate)
        let minutes = roundedUpMinutes(from: seconds)

        if seconds < 60 * 60 {
            return "\(minutes)m"
        }

        if !prefersDays || seconds < 24 * 60 * 60 {
            return "\(Int(ceil(Double(minutes) / 60)))h"
        }

        return "\(Int(ceil(Double(minutes) / 1_440)))d"
    }

    static func detailedRemaining(
        until date: Date,
        relativeTo referenceDate: Date = Date()
    ) -> String {
        let seconds = remainingSeconds(until: date, relativeTo: referenceDate)
        let totalMinutes = roundedUpMinutes(from: seconds)

        if seconds < 60 * 60 {
            return "\(totalMinutes)m"
        }

        if seconds < 24 * 60 * 60 {
            let hours = totalMinutes / 60
            let minutes = totalMinutes % 60
            return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
        }

        var days = totalMinutes / 1_440
        let remainingMinutes = totalMinutes % 1_440
        let roundedHours = Int(ceil(Double(remainingMinutes) / 60))

        if roundedHours == 24 {
            days += 1
            return "\(days)d"
        }

        return roundedHours == 0 ? "\(days)d" : "\(days)d \(roundedHours)h"
    }

    private static func remainingSeconds(until date: Date, relativeTo referenceDate: Date) -> TimeInterval {
        max(0, date.timeIntervalSince(referenceDate))
    }

    private static func roundedUpMinutes(from seconds: TimeInterval) -> Int {
        return max(1, Int(ceil(seconds / 60)))
    }
}

enum RateLimitColorLevel {
    case high
    case medium
    case low
}

enum MenuBarDisplayVersion: String, CaseIterable, Identifiable {
    case version1
    case version2

    static let storageKey = "menuBarDisplayVersion"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .version1:
            return "Compact"
        case .version2:
            return "Full"
        }
    }
}

enum MenuBarResetTimePreference {
    static let storageKey = "menuBarShowsResetTimes"

    static var showsResetTimes: Bool {
        UserDefaults.standard.object(forKey: storageKey) as? Bool ?? false
    }
}

enum FiveHourUsagePreference {
    // A new key keeps the temporary app-wide default off, including upgrades
    // that previously enabled the menu-bar-only preference.
    static let storageKey = "showsFiveHourUsage"

    static var showsFiveHourUsage: Bool {
        UserDefaults.standard.object(forKey: storageKey) as? Bool ?? false
    }
}
