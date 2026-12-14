import Foundation
import Testing
@testable import CodexMonitor

struct UsageRegressionTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { root.appendingPathComponent("2025/11/01/session.jsonl") }
    private var date: Date { Date(timeIntervalSince1970: 1_765_540_800) } // Dec 12, 2025, noon UTC
    private func reader() -> CodexUsageLogReader {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return CodexUsageLogReader(rootURL: root, calendar: calendar)
    }

    private func event(_ total: Int, last: Int = 100, day: String = "12") -> String {
        func tokens(_ n: Int) -> String {
            #"{"input_tokens":\#(n - 10),"output_tokens":10,"total_tokens":\#(n)}"#
        }
        return """
        {"timestamp":"2025-12-\(day)T09:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":\(tokens(last)),"total_token_usage":\(tokens(total))}}}
        """
    }

    private func write(_ contents: String, append: Bool = false) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if append {
            let h = try FileHandle(forWritingTo: file)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: Data(contents.utf8))
        } else {
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    @Test func resumedSessionCountsDeltasAndHandlesReset() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write([event(100, day: "11"), event(100), event(200), event(300), event(50, last: 50)].joined(separator: "\n"))
        let result = try await reader().readUsageSummary(referenceDate: date)
        #expect(result.today.totals.totalTokens == 250)
        #expect(result.currentMonth.totals.totalTokens == 350)
        #expect(result.lastFifteenDays.dailyUsage.last?.totalTokens == 250)
        #expect(result.currentMonth.modelBreakdown.first?.totalTokens == 350)
    }

    @Test func periodsKeepModelsAndTokenBreakdownsAlignedAcrossMonthBoundary() async throws {
        defer { try? FileManager.default.removeItem(at: root) }

        func usage(_ day: String, model: String, input: Int, cached: Int, output: Int) -> String {
            """
            {"timestamp":"\(day)T09:00:00Z","type":"event_msg","payload":{"type":"token_count","model":"\(model)","info":{"last_token_usage":{"input_tokens":\(input),"cached_input_tokens":\(cached),"output_tokens":\(output),"total_tokens":\(input + output)}}}}
            """
        }

        try write([
            usage("2025-11-27", model: "outside", input: 40, cached: 10, output: 10),
            usage("2025-11-28", model: "earlier", input: 80, cached: 30, output: 20),
            usage("2025-12-01", model: "alpha", input: 160, cached: 50, output: 40),
            usage("2025-12-12", model: "beta", input: 240, cached: 70, output: 60),
            usage("2025-12-13", model: "next", input: 320, cached: 100, output: 80)
        ].joined(separator: "\n"))
        let logs = reader()
        let result = try await logs.readUsageSummary(referenceDate: date)

        #expect(result.today.totals.totalTokens == 300)
        #expect(result.today.modelBreakdown.map(\.model) == ["beta"])
        #expect(result.today.modelBreakdown.map(\.percentage) == [100])
        #expect(result.lastFifteenDays.totals.inputTokens == 480)
        #expect(result.lastFifteenDays.totals.outputTokens == 120)
        #expect(result.lastFifteenDays.totals.cachedInputTokens == 150)
        #expect(result.lastFifteenDays.totals.totalTokens == 600)
        #expect(result.lastFifteenDays.dailyUsage.count == 15)
        #expect(result.lastFifteenDays.dailyUsage.first?.totalTokens == 100)
        #expect(result.lastFifteenDays.modelBreakdown.map(\.model) == ["beta", "alpha", "earlier"])
        #expect(result.lastFifteenDays.modelBreakdown.map(\.percentage) == [50, 33, 17])
        #expect(result.currentMonth.totals.totalTokens == 500)
        #expect(result.currentMonth.dailyUsage.count == 12)
        #expect(result.currentMonth.dailyUsage.first?.totalTokens == 200)
        #expect(result.currentMonth.modelBreakdown.map(\.percentage) == [60, 40])

        let later = try await logs.readUsageSummary(referenceDate: date.addingTimeInterval(8 * 86_400))
        #expect(later.today.totals.totalTokens == 0)
        #expect(later.lastFifteenDays.totals.totalTokens == 700)
        #expect(later.currentMonth.totals.totalTokens == 900)
        #expect(await logs.bytesRead == 0)
    }

    @Test func forkSkipsCopiedHistory() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let meta = #"{"timestamp":"2025-12-12T08:00:00.000Z","type":"session_meta","payload":{"forked_from_id":"parent"}}"#
        try write([meta, event(100, day: "11"), event(200)].joined(separator: "\n"))
        let summary = try await reader().readUsageSummary(referenceDate: date)
        #expect(summary.currentMonth.totals.totalTokens == 100)
    }

    @Test func modelPercentagesIncludeOtherAndSumToOneHundred() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let events = (1...6).map { index in
            #"{"type":"turn_context","payload":{"model":"model-\#(index)"}}"# + "\n" + event(index * 100)
        }
        try write(events.joined(separator: "\n"))
        let logs = reader()
        let summary = try await logs.readUsageSummary(referenceDate: date)
        for period in CodexUsagePeriod.allCases {
            let rows = summary[period].modelBreakdown
            #expect(rows.map(\.model) == ["model-1", "model-2", "model-3", nil])
            #expect(rows.map(\.totalTokens) == [100, 100, 100, 300])
            #expect(rows.map(\.percentage) == [17, 17, 16, 50])
        }

        try write(events.prefix(3).joined(separator: "\n"))
        let threeModels = try await logs.readUsageSummary(referenceDate: date)
        #expect(threeModels.today.modelBreakdown.map(\.model) == ["model-1", "model-2", "model-3"])
        #expect(threeModels.today.modelBreakdown.map(\.percentage) == [34, 33, 33])
    }

    @Test func appendOnlyReadsTailAndRetainsModel() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = reader()
        let meta = #"{"timestamp":"2025-12-12T08:00:00.000Z","type":"turn_context","payload":{"model":"example"}}"#
        let filler = #"{"type":"response_item","payload":{"content":"\#(String(repeating: "a", count: 887))"}}"# + "\n"
        try write(meta + "\n" + String(repeating: filler, count: 2048) + event(100) + "\n")
        let initial = try await logs.readUsageSummary(referenceDate: date)
        #expect(initial.today.totals.totalTokens == 100)
        #expect(await logs.bytesRead > 1_048_576)
        _ = try await logs.readUsageSummary(referenceDate: date)
        #expect(await logs.bytesRead == 0)
        let next = event(200)
        try write(String(next.prefix(80)), append: true)
        let partial = try await logs.readUsageSummary(referenceDate: date)
        #expect(partial == initial)
        try write(String(next.dropFirst(80)), append: true)
        let final = try await logs.readUsageSummary(referenceDate: date)
        #expect(await logs.bytesRead <= 1024)
        #expect(final.today.totals.totalTokens == 200)
        #expect(final.currentMonth.modelBreakdown.first?.model == "example")
        #expect(final == (try await reader().readUsageSummary(referenceDate: date)))
        try write(event(70, last: 70))
        let replaced = try await logs.readUsageSummary(referenceDate: date)
        #expect(replaced.today.totals.totalTokens == 70)
    }

    @Test func tokenSpanningReadBuffersIsDecodedOnce() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let prefix = #"{"type":"response_item","payload":{"content":""#
        let suffix = "\"}}\n"
        let row = prefix + String(repeating: "x", count: 1_048_576 - 50 - prefix.utf8.count - suffix.utf8.count) + suffix
        try write(row + event(100) + "\n" + event(200) + "\n")
        let result = try await reader().readUsageSummary(referenceDate: date)
        #expect(result.today.totals.totalTokens == 200)
        #expect(result.isIncomplete == false)
    }

    @Test func unreadableNeighborDoesNotEraseGoodRows() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write(event(100) + "\nmalformed\n")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.jsonl"), withDestinationURL: file)
        let logs = reader()
        let result = try await logs.readUsageSummary(referenceDate: date)
        #expect(result.today.totals.totalTokens == 100)
        #expect(result.isIncomplete)
        try FileManager.default.removeItem(at: root)
        let empty = try await logs.readUsageSummary(referenceDate: date)
        #expect(empty.today.totals.totalTokens == 0)
    }
}
