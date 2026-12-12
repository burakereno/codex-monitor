import AppKit
import Security
import Foundation

enum CodexAppServerError: LocalizedError {
    case codexBinaryNotFound
    case invalidBinary
    case launchFailed(String)
    case timeout
    case missingRateLimits
    case authenticationRequired
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .codexBinaryNotFound:
            return "Install Codex to see your limits."
        case .invalidBinary:
            return "Couldn’t verify the Codex CLI. Reinstall Codex or check its permissions."
        case .launchFailed(let message):
            return "Couldn’t start Codex. \(message)"
        case .timeout:
            return "Codex didn’t respond. Try refreshing."
        case .missingRateLimits:
            return "Codex didn’t return usage limits."
        case .authenticationRequired:
            return "Sign in to Codex again, then click Refresh."
        case .serverError(let message):
            return message
        }
    }

    static func fromRPCError(_ error: [String: Any]) -> CodexAppServerError {
        let message = error["message"] as? String ?? "Couldn’t read Codex limits."
        let authenticationPattern = #"(?i)\b401\b|\bunauthorized\b|\bnot logged in\b|\bnot authenticated\b"#
        if message.range(of: authenticationPattern, options: .regularExpression) != nil {
            return .authenticationRequired
        }
        return .serverError(message)
    }
}

struct CodexBinaryLocator: Sendable {
    private let isExecutable: @Sendable (String) -> Bool
    private let applicationURLProvider: @Sendable () -> URL?
    private let fallbackPaths: [String]
    private let verify: @Sendable (URL) -> Bool

    init(
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        verify: @escaping @Sendable (URL) -> Bool = Self.isTrusted,
        applicationURLProvider: @escaping @Sendable () -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
        },
        fallbackPaths: [String] = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "/usr/bin/codex"
        ]
    ) {
        self.verify = verify
        self.isExecutable = isExecutable
        self.applicationURLProvider = applicationURLProvider
        self.fallbackPaths = fallbackPaths
    }

    func locate() throws -> URL {
        var candidates: [URL] = []

        if let applicationURL = applicationURLProvider() {
            // Newer desktop releases package the CLI in its own app bundle.
            candidates.append(applicationURL.appendingPathComponent(
                "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
            ))
            candidates.append(applicationURL.appendingPathComponent("Contents/Resources/codex"))
        }

        candidates.append(contentsOf: fallbackPaths.map { URL(fileURLWithPath: $0) })

        var rejected = false
        for candidate in candidates where isExecutable(candidate.path) {
            if verify(candidate) { return candidate.resolvingSymlinksInPath() }
            rejected = true
        }
        throw rejected ? CodexAppServerError.invalidBinary : .codexBinaryNotFound
    }

    static func isTrusted(_ candidate: URL) -> Bool {
        let url = candidate.resolvingSymlinksInPath()
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return false }
        if candidate.path.contains(".app/") {
            // Validate the executable that Process will launch, including legacy bundles.
            var code: SecStaticCode?
            var requirement: SecRequirement?
            let rule = #"anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2" and identifier "codex""#
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
                  let requirement else { return false }
            return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
        }

        let roots = ["/opt/homebrew/", "/usr/local/", "/usr/bin/"]
        guard roots.contains(where: { url.path.hasPrefix($0) }) else { return false }
        for path in [candidate.deletingLastPathComponent(), url] {
            var item = path
            while item.path != "/" {
                var info = stat()
                guard stat(item.path, &info) == 0,
                      info.st_uid == 0 || info.st_uid == getuid(),
                      info.st_mode & S_IWOTH == 0,
                      info.st_mode & S_IWGRP == 0 || info.st_gid == 80 else { return false }
                item.deleteLastPathComponent()
            }
        }
        return true
    }
}

enum AccountEvent: Sendable {
    case limits(RateLimitsSnapshot)
    case accountChanged
}

protocol CodexAccountReading: Sendable {
    func stop() async
    func sourcePath() async -> String?
    func readRateLimits() async throws -> CodexAccountSnapshot
    func rateLimitUpdateEvents() async -> AsyncStream<AccountEvent>
}

extension CodexAccountReading {
    func stop() async {}
    func sourcePath() async -> String? { nil }

    func rateLimitUpdateEvents() async -> AsyncStream<AccountEvent> {
        AsyncStream { _ in }
    }
}

private actor CodexAppServerConnection {
    private enum State {
        case stopped
        case starting
        case ready
    }

    private struct PendingRequest {
        let continuation: CheckedContinuation<[String: Any], Error>
        let timeoutTask: Task<Void, Never>
    }

    private let binaryLocator: CodexBinaryLocator
    private let appVersion: String
    private let decoder = JSONDecoder()

    private var state = State.stopped
    private var connectionID: UUID?
    private var process: Process?
    private var inputHandle: FileHandle?
    private var readerTask: Task<Void, Never>?
    private var nextRequestID = 1
    private var pendingRequests: [Int: PendingRequest] = [:]
    private var startupWaiters: [CheckedContinuation<Void, Error>] = []
    private var eventContinuations: [UUID: AsyncStream<AccountEvent>.Continuation] = [:]

    init(binaryLocator: CodexBinaryLocator, appVersion: String) {
        self.binaryLocator = binaryLocator
        self.appVersion = appVersion
    }

    func readRateLimits() async throws -> CodexAccountSnapshot {
        try await ensureStarted()
        let readingConnectionID = connectionID
        do {
            return try await readRateLimitsOnCurrentConnection()
        } catch CodexAppServerError.authenticationRequired {
            // Reload the CLI's saved login after a plan/account change. Only
            // the failed connection is replaced; each read retries at most once.
            if connectionID == readingConnectionID {
                failConnection(with: CodexAppServerError.authenticationRequired)
            }
            try await ensureStarted()
            return try await readRateLimitsOnCurrentConnection()
        }
    }

    private func readRateLimitsOnCurrentConnection() async throws -> CodexAccountSnapshot {
        let response = try await sendRequest(
            method: "account/rateLimits/read",
            params: NSNull()
        )

        if let error = response["error"] as? [String: Any] {
            throw CodexAppServerError.fromRPCError(error)
        }

        guard let result = response["result"] as? [String: Any] else {
            throw CodexAppServerError.missingRateLimits
        }

        let data = try JSONSerialization.data(withJSONObject: result)
        let decoded = try decoder.decode(RateLimitsResponse.self, from: data)
        let rateLimits = (decoded.rateLimitsByLimitId?["codex"] ?? decoded.rateLimits)
            .normalizedCodexWindows
        guard rateLimits.isCodexQuota else { throw CodexAppServerError.missingRateLimits }
        return CodexAccountSnapshot(
            rateLimits: rateLimits,
            rateLimitResetCredits: decoded.rateLimitResetCredits
        )
    }

    func rateLimitUpdateEvents() async -> AsyncStream<AccountEvent> {
        let identifier = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: AccountEvent.self,
            bufferingPolicy: .bufferingOldest(32)
        )
        eventContinuations[identifier] = continuation
        continuation.onTermination = { [weak self] _ in
            Task {
                await self?.removeEventContinuation(identifier)
            }
        }

        return stream
    }

    func sourcePath() -> String? { process?.executableURL?.path }

    func stop() {
        failConnection(with: CancellationError())
    }

    private func ensureStarted() async throws {
        switch state {
        case .ready:
            return
        case .starting:
            try await withCheckedThrowingContinuation { continuation in
                startupWaiters.append(continuation)
            }
        case .stopped:
            state = .starting
            let startingConnectionID = UUID()
            connectionID = startingConnectionID
            do {
                try startProcess(connectionID: startingConnectionID)
                let response = try await sendRequest(
                    method: "initialize",
                    params: [
                        "clientInfo": [
                            "name": "codex-monitor",
                            "title": "Codex Monitor",
                            "version": appVersion
                        ],
                        "capabilities": [
                            "experimentalApi": true,
                            "optOutNotificationMethods": [
                                "thread/started",
                                "thread/status/changed",
                                "thread/tokenUsage/updated"
                            ]
                        ]
                    ]
                )
                if let error = response["error"] as? [String: Any] {
                    throw CodexAppServerError.fromRPCError(error)
                }
                guard connectionID == startingConnectionID else { throw CancellationError() }
                try sendNotification(method: "initialized")
                state = .ready
                let waiters = startupWaiters
                startupWaiters.removeAll()
                waiters.forEach { $0.resume() }
            } catch {
                if connectionID == startingConnectionID {
                    failConnection(with: error)
                }
                throw error
            }
        }
    }

    private func startProcess(connectionID: UUID) throws {
        let codexURL = try binaryLocator.locate()
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()

        process.executableURL = codexURL
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw CodexAppServerError.launchFailed(error.localizedDescription)
        }

        self.process = process
        inputHandle = stdin.fileHandleForWriting
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        nextRequestID = 1

        let (lines, lineContinuation) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingOldest(16))
        let outputHandle = stdout.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            defer {
                try? outputHandle.close()
                lineContinuation.finish()
            }
            var reader = AppServerLineReader(handle: outputHandle)
            // EOF and read errors both end the stream; readerFinished() fails
            // outstanding requests and resets the connection.
            while let line = try? reader.readLine() {
                guard case .enqueued = lineContinuation.yield(line) else { break }
            }
        }

        readerTask = Task { [weak self] in
            for await line in lines {
                guard !Task.isCancelled else { return }
                await self?.receive(line, connectionID: connectionID)
            }
            await self?.readerFinished(connectionID: connectionID)
        }
    }

    private func sendRequest(method: String, params: Any) async throws -> [String: Any] {
        guard process?.isRunning == true, let inputHandle, let connectionID else {
            throw CodexAppServerError.launchFailed("Connection is not running.")
        }

        let requestID = nextRequestID
        nextRequestID += 1
        var data = try JSONSerialization.data(withJSONObject: [
            "id": requestID,
            "method": method,
            "params": params
        ])

        return try await withCheckedThrowingContinuation { continuation in
            let timeoutTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(8))
                } catch {
                    return
                }
                await self?.requestTimedOut(requestID, connectionID: connectionID)
            }
            pendingRequests[requestID] = PendingRequest(
                continuation: continuation,
                timeoutTask: timeoutTask
            )
            do {
                data.append(0x0a)
                try inputHandle.write(contentsOf: data)
            } catch {
                failConnection(with: error)
            }
        }
    }

    private func sendNotification(method: String) throws {
        guard process?.isRunning == true, let inputHandle else {
            throw CodexAppServerError.launchFailed("Connection is not running.")
        }
        var data = try JSONSerialization.data(withJSONObject: ["method": method])
        data.append(0x0a)
        try inputHandle.write(contentsOf: data)
    }

    private func receive(_ line: Data, connectionID: UUID) {
        guard self.connectionID == connectionID else { return }
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            return
        }

        if object["method"] == nil, let requestID = object["id"] as? Int,
           let request = pendingRequests.removeValue(forKey: requestID) {
            request.timeoutTask.cancel()
            request.continuation.resume(returning: object)
            return
        }

        if object["method"] as? String == "account/updated" {
            broadcast(.accountChanged)
            return
        }

        guard
            object["method"] as? String == "account/rateLimits/updated",
            let params = object["params"],
            JSONSerialization.isValidJSONObject(params),
            let data = try? JSONSerialization.data(withJSONObject: params),
            let update = try? decoder.decode(RateLimitsUpdatedNotification.self, from: data)
        else {
            return
        }

        let snapshot = update.rateLimits.normalizedCodexWindows
        guard snapshot.isCodexQuota else { return }
        broadcast(.limits(snapshot))
    }

    private func broadcast(_ event: AccountEvent) {
        for subscriber in eventContinuations.values {
            if case .dropped = subscriber.yield(event) {
                subscriber.finish()
            }
        }
    }

    private func requestTimedOut(_ requestID: Int, connectionID: UUID) {
        guard self.connectionID == connectionID else { return }
        guard pendingRequests[requestID] != nil else { return }
        failConnection(with: CodexAppServerError.timeout)
    }

    private func readerFinished(connectionID: UUID) {
        guard self.connectionID == connectionID, state != .stopped else { return }
        failConnection(with: CodexAppServerError.missingRateLimits)
    }

    private func removeEventContinuation(_ identifier: UUID) {
        eventContinuations.removeValue(forKey: identifier)
    }

    private func failConnection(with error: Error) {
        state = .stopped
        connectionID = nil

        readerTask?.cancel()
        readerTask = nil

        if process?.isRunning == true {
            process?.terminate()
        }
        process = nil
        try? inputHandle?.close()
        inputHandle = nil

        let requests = pendingRequests.values
        pendingRequests.removeAll()
        for request in requests {
            request.timeoutTask.cancel()
            request.continuation.resume(throwing: error)
        }

        let waiters = startupWaiters
        startupWaiters.removeAll()
        waiters.forEach { $0.resume(throwing: error) }

        let continuations = eventContinuations.values
        eventContinuations.removeAll()
        continuations.forEach { $0.finish() }
    }
}

final class CodexAppServerClient: CodexAccountReading, Sendable {
    private let connection: CodexAppServerConnection

    init(binaryLocator: CodexBinaryLocator = CodexBinaryLocator()) {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        connection = CodexAppServerConnection(
            binaryLocator: binaryLocator,
            appVersion: appVersion
        )
    }

    func stop() async { await connection.stop() }
    func sourcePath() async -> String? { await connection.sourcePath() }

    deinit {
        let connection = connection
        Task {
            await connection.stop()
        }
    }

    func readRateLimits() async throws -> CodexAccountSnapshot {
        try await connection.readRateLimits()
    }

    func rateLimitUpdateEvents() async -> AsyncStream<AccountEvent> {
        await connection.rateLimitUpdateEvents()
    }
}
