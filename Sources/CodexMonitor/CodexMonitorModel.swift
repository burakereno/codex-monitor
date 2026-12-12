import Foundation

@MainActor
final class CodexMonitorModel: ObservableObject {
    @Published private(set) var codexSnapshot: RateLimitsSnapshot?
    @Published private(set) var rateLimitResetCredits: RateLimitResetCreditsSummary?
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var codexMessage: String?
    @Published private(set) var codexUsageSummary = CodexUsageSummary.empty()
    @Published private(set) var menuBarTitle = MenuBarTitle(displayVersion: .version1, providers: [])

    @Published private(set) var cliPath: String?
    @Published private(set) var lastUsageUpdate: Date?
    @Published private(set) var usageUnavailable = false

    private let codexClient: CodexAccountReading
    private let codexUsageReader: CodexUsageSummaryReading
    private var refreshTask: Task<Void, Never>?
    private var rateLimitEventTask: Task<Void, Never>?
    private var rateRead: Task<Void, Never>?
    private var usageRead: Task<Void, Never>?
    private var usageTimer: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var accountRefresh: Task<Void, Never>?
    private var accountRevision = 0
    private var overlay: RateLimitsSnapshot?
    private var failures = 0
    private var lastAttempt: Date?
    private var lastUsageAttempt: Date?
    private var shutdown: Task<Void, Never>?

    init(
        codexClient: CodexAccountReading = CodexAppServerClient(),
        codexUsageReader: CodexUsageSummaryReading = CodexUsageLogReader()
    ) {
        self.codexClient = codexClient
        self.codexUsageReader = codexUsageReader
    }

    func start() {
        guard refreshTask == nil else { return }
        rateLimitEventTask = Task { [weak self, codexClient] in
            while !Task.isCancelled {
                let events = await codexClient.rateLimitUpdateEvents()
                for await event in events {
                    guard !Task.isCancelled else { return }
                    self?.receive(event)
                }
                // Resubscribing is passive. Only reads can launch a process.
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
        }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshRateLimits()
                let delay = Self.nextDelay(failures: self?.failures ?? 0)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
        usageTimer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshUsageSummary()
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
            }
        }
        updateMenuBarTitleForDisplayModeChange()
    }

    static func nextDelay(failures: Int) -> Int {
        switch failures {
        case 1: 15
        case 2: 45
        default: 120
        }
    }

    func stop() {
        for task in [refreshTask, rateLimitEventTask, usageTimer, clockTask, rateRead, usageRead, accountRefresh] {
            task?.cancel()
        }
        refreshTask = nil
        usageTimer = nil
        rateLimitEventTask = nil
        clockTask = nil
        rateRead = nil
        usageRead = nil
        accountRefresh = nil
        isRefreshing = false
        shutdown = Task { [codexClient] in await codexClient.stop() }
    }

    func refreshIfNeeded() async {
        if rateRead != nil || lastAttempt.map({ Date().timeIntervalSince($0) < 30 }) != true {
            await refreshRateLimits()
        }
        if lastUsageAttempt.map({ Date().timeIntervalSince($0) < 30 }) != true {
            await refreshUsageSummary()
        }
    }

    func refresh() async {
        let sharing = rateRead != nil
        await refreshRateLimits()
        if !sharing, usageRead == nil { await refreshUsageSummary() }
    }

    func updateMenuBarTitleForDisplayModeChange() {
        let next = title()
        if menuBarTitle != next { menuBarTitle = next }
        if menuBarShowsResetTimes && refreshTask != nil {
            if clockTask == nil {
                clockTask = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(60)) } catch { return }
                        self?.updateMenuBarTitleForDisplayModeChange()
                    }
                }
            }
        } else {
            clockTask?.cancel()
            clockTask = nil
        }
    }

    private func title() -> MenuBarTitle {
        var providers: [MenuBarProviderTitle] = []

        if let codexSnapshot {
            providers.append(MenuBarProviderTitle(
                provider: .codex,
                primary: titleValue(for: codexSnapshot.primary),
                weekly: titleValue(for: codexSnapshot.secondary),
                primaryReset: titleResetValue(for: codexSnapshot.primary),
                weeklyReset: titleResetValue(for: codexSnapshot.secondary),
                primaryLabel: codexSnapshot.primary?.shortLabel ?? "5h",
                weeklyLabel: codexSnapshot.secondary?.shortLabel ?? "W"
            ))
        }

        if providers.isEmpty {
            providers.append(MenuBarProviderTitle(provider: .codex, primary: "--", weekly: "--"))
        }

        return MenuBarTitle(
            displayVersion: menuBarDisplayVersion,
            providers: providers,
            showsFiveHourUsage: FiveHourUsagePreference.showsFiveHourUsage
        )
    }

    private func titleValue(for window: RateLimitWindow?) -> String {
        guard let percent = displayMode.percent(for: window) else { return "--" }
        return "\(percent)%"
    }

    private func titleResetValue(for window: RateLimitWindow?) -> String? {
        guard menuBarShowsResetTimes else { return nil }
        return window?.compactResetText() ?? "--"
    }

    private var displayMode: LimitDisplayMode {
        let rawValue = UserDefaults.standard.string(forKey: LimitDisplayMode.storageKey)
        return rawValue.flatMap(LimitDisplayMode.init(rawValue:)) ?? .remaining
    }

    private var menuBarDisplayVersion: MenuBarDisplayVersion {
        let rawValue = UserDefaults.standard.string(forKey: MenuBarDisplayVersion.storageKey)
        return rawValue.flatMap(MenuBarDisplayVersion.init(rawValue:)) ?? .version1
    }

    private var menuBarShowsResetTimes: Bool {
        MenuBarResetTimePreference.showsResetTimes
    }

    private func refreshRateLimits() async {
        if let rateRead { return await rateRead.value }
        guard !Task.isCancelled else { return }
        let read = Task {
            await shutdown?.value
            guard !Task.isCancelled else { return }
            isRefreshing = true
            lastAttempt = Date()
            overlay = nil
            let revision = accountRevision
            defer {
                if !Task.isCancelled {
                    isRefreshing = false
                    rateRead = nil
                    overlay = nil
                    updateMenuBarTitleForDisplayModeChange()
                }
            }
            do {
                let next = try await readConfirmedRateLimits()
                let path = await codexClient.sourcePath()
                guard !Task.isCancelled, revision == accountRevision, let next else { return }
                cliPath = path
                let limits = next.rateLimits.normalizedCodexWindows
                guard limits.isCodexQuota else { throw CodexAppServerError.missingRateLimits }
                if let a = overlay?.planType, let b = limits.planType, a != b { return }
                codexSnapshot = overlay.map { limits.mergingSparseUpdate($0) } ?? limits
                rateLimitResetCredits = next.rateLimitResetCredits
                codexMessage = nil
                lastUpdated = Date()
                failures = 0
            } catch {
                guard !Task.isCancelled, revision == accountRevision, overlay == nil else { return }
                failures += 1
                codexSnapshot = nil
                rateLimitResetCredits = nil
                codexMessage = error.localizedDescription
                cliPath = nil
            }
        }
        rateRead = read
        await read.value
    }

    func receive(_ event: AccountEvent) {
        switch event {
        case .accountChanged:
            accountRevision &+= 1
            codexSnapshot = nil
            rateLimitResetCredits = nil
            lastUpdated = nil
            overlay = nil
            updateMenuBarTitleForDisplayModeChange()
            guard accountRefresh == nil else { return }
            accountRefresh = Task { [weak self] in
                await self?.rateRead?.value
                guard !Task.isCancelled else { return }
                await self?.refreshRateLimits()
                self?.accountRefresh = nil
            }
        case .limits(let update):
            guard update.isCodexQuota else { return }
            if let plan = codexSnapshot?.planType, let new = update.planType, plan != new {
                accountRevision &+= 1
                rateLimitResetCredits = nil
                overlay = nil
            }
            if rateRead != nil {
                overlay = overlay?.mergingSparseUpdate(update) ?? update.normalizedCodexWindows
            }
            codexSnapshot = codexSnapshot?.mergingSparseUpdate(update) ?? update.normalizedCodexWindows
            codexMessage = nil
            lastUpdated = Date()
            failures = 0
            updateMenuBarTitleForDisplayModeChange()
        }
    }

    private func readConfirmedRateLimits() async throws -> CodexAccountSnapshot? {
        let revision = accountRevision
        let candidate = try await codexClient.readRateLimits()
        guard !Task.isCancelled, revision == accountRevision else { return nil }
        if overlay != nil { return candidate }
        let current = codexSnapshot
        if let currentPlan = current?.planType,
           let candidatePlan = candidate.rateLimits.planType,
           currentPlan != candidatePlan {
            return candidate
        }
        let requiresConfirmation = if let current {
            isSuspiciousUsageRecovery(from: current, to: candidate.rateLimits)
        } else {
            isNearlyUnused(candidate.rateLimits)
        }

        guard requiresConfirmation else {
            return candidate
        }

        let confirmation: CodexAccountSnapshot
        do {
            confirmation = try await codexClient.readRateLimits()
        } catch {
            if current != nil {
                return nil
            }
            throw error
        }

        if areConsistent(candidate.rateLimits, confirmation.rateLimits) {
            return confirmation
        }

        if let current {
            guard !isSuspiciousUsageRecovery(from: current, to: confirmation.rateLimits) else {
                return nil
            }
        } else if isNearlyUnused(confirmation.rateLimits) {
            return nil
        }

        return confirmation
    }

    private func isNearlyUnused(_ snapshot: RateLimitsSnapshot) -> Bool {
        guard let primary = snapshot.primary, let secondary = snapshot.secondary else {
            return false
        }

        return primary.usedPercent <= 1 && secondary.usedPercent <= 1
    }

    private func isSuspiciousUsageRecovery(
        from current: RateLimitsSnapshot,
        to candidate: RateLimitsSnapshot,
        referenceDate: Date = Date()
    ) -> Bool {
        isSuspiciousUsageRecovery(
            from: current.primary,
            to: candidate.primary,
            referenceDate: referenceDate
        ) || isSuspiciousUsageRecovery(
            from: current.secondary,
            to: candidate.secondary,
            referenceDate: referenceDate
        )
    }

    private func isSuspiciousUsageRecovery(
        from current: RateLimitWindow?,
        to candidate: RateLimitWindow?,
        referenceDate: Date
    ) -> Bool {
        guard let current, let candidate else { return false }
        guard current.usedPercent - candidate.usedPercent > 2 else { return false }

        guard let resetDate = current.resetDate else { return true }
        return resetDate.timeIntervalSince(referenceDate) > 30
    }

    private func areConsistent(_ lhs: RateLimitsSnapshot, _ rhs: RateLimitsSnapshot) -> Bool {
        areConsistent(lhs.primary, rhs.primary) && areConsistent(lhs.secondary, rhs.secondary)
    }

    private func areConsistent(_ lhs: RateLimitWindow?, _ rhs: RateLimitWindow?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            let resetDifference: Int
            switch (lhs.resetsAt, rhs.resetsAt) {
            case (nil, nil):
                resetDifference = 0
            case let (lhsReset?, rhsReset?):
                resetDifference = abs(lhsReset - rhsReset)
            default:
                return false
            }

            return abs(lhs.usedPercent - rhs.usedPercent) <= 2
                && resetDifference <= 60
                && lhs.windowDurationMins == rhs.windowDurationMins
        default:
            return false
        }
    }

    private func refreshUsageSummary() async {
        if let usageRead { return await usageRead.value }
        guard !Task.isCancelled else { return }
        let task = Task {
            lastUsageAttempt = Date()
            defer { if !Task.isCancelled { usageRead = nil } }
            do {
                let summary = try await codexUsageReader.readUsageSummary(referenceDate: Date())
                guard !Task.isCancelled else { return }
                if summary != codexUsageSummary { codexUsageSummary = summary }
                usageUnavailable = summary.isIncomplete
                if !summary.isIncomplete { lastUsageUpdate = Date() }
            } catch {
                if !Task.isCancelled { usageUnavailable = true }
            }
        }
        usageRead = task
        await task.value
    }
}

struct MenuBarTitle: Equatable {
    let displayVersion: MenuBarDisplayVersion
    let providers: [MenuBarProviderTitle]
    let showsFiveHourUsage: Bool

    init(
        displayVersion: MenuBarDisplayVersion,
        providers: [MenuBarProviderTitle],
        showsFiveHourUsage: Bool = false
    ) {
        self.displayVersion = displayVersion
        self.providers = providers
        self.showsFiveHourUsage = showsFiveHourUsage
    }
}

struct MenuBarProviderTitle: Equatable {
    let provider: TokenProvider
    let primary: String
    let primaryReset: String?
    let weekly: String
    let weeklyReset: String?
    let primaryLabel: String
    let weeklyLabel: String

    init(
        provider: TokenProvider,
        primary: String,
        weekly: String,
        primaryReset: String? = nil,
        weeklyReset: String? = nil,
        primaryLabel: String = "5h",
        weeklyLabel: String = "W"
    ) {
        self.provider = provider
        self.primary = primary
        self.primaryReset = primaryReset
        self.weekly = weekly
        self.weeklyReset = weeklyReset
        self.primaryLabel = primaryLabel
        self.weeklyLabel = weeklyLabel
    }
}
