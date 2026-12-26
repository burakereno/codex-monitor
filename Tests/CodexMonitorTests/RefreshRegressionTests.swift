import Foundation
import Testing
@testable import CodexMonitor

private actor PendingReader: CodexAccountReading {
    private let stream = AsyncStream.makeStream(of: Bool.self)
    private var waiting: CheckedContinuation<CodexAccountSnapshot, Never>?
    private(set) var reads = 0

    func readRateLimits() async throws -> CodexAccountSnapshot {
        reads += 1
        return await withCheckedContinuation { continuation in
            waiting = continuation
            stream.continuation.yield(true)
        }
    }

    func waitForRequest() async {
        for await _ in stream.stream { return }
    }

    func respond(_ snapshot: RateLimitsSnapshot) {
        waiting?.resume(returning: CodexAccountSnapshot(
            rateLimits: snapshot, rateLimitResetCredits: .init(availableCount: 7, credits: nil)
        ))
        waiting = nil
    }
}

private actor UsageProbe: CodexUsageSummaryReading {
    private(set) var reads = 0
    func readUsageSummary(referenceDate: Date) async throws -> CodexUsageSummary {
        reads += 1
        return .empty()
    }
}

@MainActor
struct RefreshRegressionTests {
    private func limits(plan: String = "plus", bucket: String? = "codex",
                        primary: Int? = 35, weekly: Int? = 70) -> RateLimitsSnapshot {
        RateLimitsSnapshot(
            limitId: bucket, limitName: nil,
            primary: primary.map { RateLimitWindow(usedPercent: $0, resetsAt: nil, windowDurationMins: 300) },
            secondary: weekly.map { RateLimitWindow(usedPercent: $0, resetsAt: nil, windowDurationMins: 10_080) },
            credits: nil, planType: plan, rateLimitReachedType: nil
        )
    }

    @Test(.timeLimit(.minutes(1)))
    func sparseEventsKeepOtherFieldsAndIgnoreDifferentBuckets() async {
        let reader = PendingReader()
        let model = CodexMonitorModel(codexClient: reader, codexUsageReader: UsageProbe())
        let request = Task { await model.refresh() }
        await reader.waitForRequest()
        model.receive(.limits(limits(primary: 55, weekly: nil)))
        model.receive(.limits(limits(bucket: "codex_other", primary: 92)))
        await reader.respond(limits())
        await request.value
        #expect(model.codexSnapshot?.primary?.usedPercent == 55)
        #expect(model.codexSnapshot?.secondary?.usedPercent == 70)
        #expect(model.rateLimitResetCredits?.availableCount == 7)
        model.receive(.limits(limits(plan: "pro", primary: nil)))
        #expect(model.rateLimitResetCredits == nil)
        #expect(model.codexSnapshot?.primary == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func lateReadCannotAttachPreviousPlanResets() async {
        let reader = PendingReader()
        let model = CodexMonitorModel(codexClient: reader, codexUsageReader: UsageProbe())
        let request = Task { await model.refresh() }
        await reader.waitForRequest()
        model.receive(.limits(limits(plan: "pro")))
        await reader.respond(limits())
        await request.value
        #expect(model.codexSnapshot?.planType == "pro")
        #expect(model.rateLimitResetCredits == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func overlappingRefreshesShareReadAndRecentOpenUsesCache() async {
        let reader = PendingReader()
        let usage = UsageProbe()
        let model = CodexMonitorModel(codexClient: reader, codexUsageReader: usage)
        let first = Task { await model.refresh() }
        await reader.waitForRequest()
        let second = Task { await model.refresh() }
        let release = Task {
            await Task.yield()
            await reader.respond(limits())
        }
        await second.value
        #expect(model.codexSnapshot?.primary?.usedPercent == 35)
        await first.value
        await release.value
        for _ in 0..<4 { await model.refreshIfNeeded() }
        #expect(await reader.reads == 1)
        #expect(await usage.reads == 1)
    }

    @Test func backoffIsBoundedAndCountdownStopsAtDeadline() {
        #expect([0, 1, 2, 3, 4].map(CodexMonitorModel.nextDelay) == [120, 15, 45, 120, 120])
        let window = RateLimitWindow(usedPercent: 100, resetsAt: 10, windowDurationMins: 300)
        #expect(window.compactResetText(relativeTo: Date(timeIntervalSince1970: 11)) == "now")
        #expect(LimitDisplayMode.remaining.percent(for: window) == 0)
    }
}
