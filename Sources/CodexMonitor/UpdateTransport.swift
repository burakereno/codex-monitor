import Foundation

/// One session per public release channel. The session never carries user credentials.
final class UpdateNetwork: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let base = "https://github.com/burakereno/codex-monitor/releases/"
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config, delegate: UpdateNetwork(), delegateQueue: nil)
    }()

    static func tag(_ url: URL) -> String? {
        let tag = url.lastPathComponent
        let parts = tag.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        guard url.absoluteString == base + "tag/" + tag, tag.first == "v", parts.count == 3,
              parts.allSatisfy({ if let value = Int($0) { return value >= 0 && String(value) == $0 }; return false })
        else { return nil }
        return tag
    }

    static func allows(_ original: URL, _ target: URL, hop: Int) -> Bool {
        guard hop <= 5, target.scheme == "https", target.port == nil, target.user == nil,
              target.password == nil, target.fragment == nil else { return false }
        if original.absoluteString == base + "latest" { return tag(target) != nil }
        guard original.absoluteString.hasPrefix(base + "download/") else { return false }
        if target.host == "github.com" { return target == original }
        return ["release-assets.githubusercontent.com", "objects.githubusercontent.com",
                "github-releases.githubusercontent.com"].contains(target.host ?? "")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let hop = (task.taskDescription.flatMap(Int.init) ?? 0) + 1
        guard let start = task.originalRequest?.url, let next = request.url,
              Self.allows(start, next, hop: hop) else { completionHandler(nil); return }
        task.taskDescription = String(hop)
        var clean = URLRequest(url: next)
        clean.httpMethod = task.originalRequest?.httpMethod == "HEAD" ? "HEAD" : "GET"
        completionHandler(clean)
    }

    private final class Delay: @unchecked Sendable {
        private let lock = NSLock()
        private var until = Date.distantPast
        func extend(to date: Date) { lock.withLock { until = max(date, until) } }
        var active: Bool { lock.withLock { Date() < until } }
    }
    private static let delay = Delay()
    static var throttled: Bool { delay.active }

    static func observe(_ response: URLResponse?) {
        guard let http = response as? HTTPURLResponse, [403, 429, 503].contains(http.statusCode) else { return }
        let hint = http.value(forHTTPHeaderField: "Retry-After")
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss zzz"
        let seconds = hint.flatMap(UInt64.init).map(Double.init) ?? hint.flatMap(parser.date(from:))?.timeIntervalSinceNow ?? 60
        delay.extend(to: Date().addingTimeInterval(max(1, seconds)))
    }

    static func data(_ request: URLRequest, limit: Int = 131072) async throws -> (Data, URLResponse) {
        guard !throttled else { throw URLError(.resourceUnavailable) }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        observe(response)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            if http.statusCode == 404 { return (Data(), response) }
            throw URLError(.badServerResponse)
        }
        guard let original = request.url, let final = http.url, allows(original, final, hop: 0)
        else { throw URLError(.badURL) }
        if request.httpMethod == "HEAD" { return (Data(), response) }
        guard response.expectedContentLength <= limit else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return (data, response)
    }
}

/// A manual caller joining an automatic check must also see its error.
@MainActor
final class UpdateFlight {
    private var inFlight: Task<Void, Never>?
    private(set) var report = false
    func run(manual: Bool, operation: @escaping @MainActor () async -> Void) async {
        if let inFlight {
            report = report || manual
            await inFlight.value
            return
        }
        report = manual
        let task = Task { await operation() }
        inFlight = task
        await task.value
        inFlight = nil
    }
}
