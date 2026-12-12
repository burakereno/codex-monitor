import Foundation
import Testing
@testable import CodexMonitor

struct UpdateRegressionTests {
    @Test(arguments: ["other/project/releases/tag/v1.2.3",
                      "burakereno/codex-monitor/releases/tag/v1.2.x",
                      "burakereno/codex-monitor/releases/tag/v1.2.3-beta",
                      "burakereno/codex-monitor/releases/latest"])
    @MainActor func rejectsUnexpectedRelease(_ path: String) throws {
        let url = try #require(URL(string: "https://github.com/" + path))
        #expect(throws: UpdateError.self) { try UpdateChecker.releaseInfo(fromResolvedLatestURL: url) }
    }

    @Test @MainActor func failedAutoCheckInvalidatesOldSuccessAndStaysQuiet() async throws {
        let info = try UpdateChecker.releaseInfo(fromResolvedLatestURL: URL(string:
            "https://github.com/burakereno/codex-monitor/releases/tag/v0.0.0")!)
        var attempts = 0
        let checker = UpdateChecker {
            attempts += 1
            if attempts > 1 { throw UpdateError.badResponse }
            return info
        }
        await checker.checkForUpdates(force: true)
        #expect(checker.isUpToDate)
        await checker.checkForUpdates(force: true, reportsErrors: false)
        #expect(checker.isUpToDate == false)
        #expect(checker.lastError == nil)
        await checker.checkForUpdates(force: true)
        #expect(checker.lastError != nil)
    }

    @Test func temporaryDownloadMovesBeforeCallbackReturns() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let source = directory.appendingPathComponent("temporary")
        let staged = directory.appendingPathComponent("saved.dmg")
        let data = Data("sample".utf8)
        try data.write(to: source)
        let url = URL(string: "https://release-assets.githubusercontent.com/file")!
        let missing = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)
        #expect(throws: UpdateError.self) {
            try UpdateChecker.stageDownload(source, response: missing, destination: staged)
        }
        let success = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        try UpdateChecker.stageDownload(source, response: success, destination: staged)
        #expect(try Data(contentsOf: staged) == data)
        #expect(FileManager.default.fileExists(atPath: source.path) == false)
        #expect(UpdateRedirectPolicy.allowed(URL(string: "https://example.org/file")) == false)
    }

    @Test func lineLengthIsBounded() throws {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data("oversized\n".utf8))
        try pipe.fileHandleForWriting.close()
        var reader = AppServerLineReader(handle: pipe.fileHandleForReading, maximumLength: 6)
        #expect(throws: CocoaError.self) { try reader.readLine() }
    }

    @Test func untrustedCLIIsSkipped() throws {
        let locator = CodexBinaryLocator(
            isExecutable: { _ in true }, verify: { $0.lastPathComponent == "trusted" },
            applicationURLProvider: { nil }, fallbackPaths: ["/unverified", "/trusted"]
        )
        #expect(try locator.locate().path == "/trusted")
        #expect(CodexBinaryLocator.isTrusted(URL(fileURLWithPath: "/bin/echo")) == false)
    }
}
