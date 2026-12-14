import AppKit
import Foundation

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    private static let session = URLSession(configuration: .ephemeral, delegate: UpdateRedirectPolicy(), delegateQueue: nil)
    private let lookup: (@MainActor () async throws -> UpdateReleaseInfo)?
    @Published private(set) var installError: String?
    @Published private(set) var lastSuccess: Date?
    private var download: URLSessionDownloadTask?
    private var installing = false

    private static let owner = "burakereno"
    private static let repo = "codex-monitor"
    static let repositoryPage = URL(string: "https://github.com/\(owner)/\(repo)")!
    static let releasesPage = repositoryPage.appendingPathComponent("releases/latest")
    private static let assetName = "CodexMonitor.dmg"
    private static let manifestName = "CodexMonitor.dmg.update.json"
    private static let productionBundleIdentifier = "dev.local.CodexMonitor"
    private static let appBundleName = "Codex Monitor.app"
    private static let executableName = "CodexMonitor"
    private static let checkInterval: TimeInterval = 2 * 60 * 60
    private static let minimumManualCheckInterval: TimeInterval = 30 * 60

    @Published private(set) var latestVersion: String?
    @Published private(set) var downloadURL: URL?
    private var manifestURL: URL?
    @Published private(set) var isChecking = false
    @Published private(set) var isDownloading = false
    @Published private(set) var downloadProgress: Double = 0
    @Published private(set) var lastError: String?
    @Published private(set) var lastCheckedAt: Date?
    @Published private(set) var lastCheckCompletedAt: Date?

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    var updateAvailable: Bool {
        guard isProductionBuild else { return false }
        guard let latestVersion else { return false }
        return Self.compare(latestVersion, isNewerThan: currentVersion)
    }

    var isUpToDate: Bool {
        guard lastSuccess != nil, lastSuccess == lastCheckCompletedAt, let latestVersion, lastError == nil else { return false }
        return !Self.compare(latestVersion, isNewerThan: currentVersion)
    }

    private var timer: Timer?
    private var progressObservation: NSKeyValueObservation?

    private var isProductionBuild: Bool {
        Bundle.main.bundleIdentifier == Self.productionBundleIdentifier
    }

    init(lookup: (@MainActor () async throws -> UpdateReleaseInfo)? = nil) {
        self.lookup = lookup
    }

    func start() {
        timer?.invalidate()
        guard isProductionBuild else { return }
        if UpdateSecurity.consumeInstallFailure() {
            installError = "The update didn’t finish. Download the latest version to try again."
        }
        Task { @MainActor in
            await UpdateChecker.shared.checkForUpdates(force: false, reportsErrors: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { _ in
            Task { @MainActor in
                await UpdateChecker.shared.checkForUpdates(force: false, reportsErrors: false)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        download?.cancel()
        download = nil
        progressObservation?.invalidate()
        progressObservation = nil
    }

    func checkForUpdates(force: Bool = false) async {
        await checkForUpdates(force: force, reportsErrors: force)
    }

    func checkForUpdates(force: Bool, reportsErrors: Bool) async {
        guard !isChecking, !isDownloading, !installing else { return }

        let now = Date()
        let started = ContinuousClock.now
        if !force,
           let lastCheckedAt,
           now.timeIntervalSince(lastCheckedAt) < Self.minimumManualCheckInterval
        {
            return
        }

        lastCheckedAt = now
        isChecking = true
        if reportsErrors {
            lastError = nil
        }

        var success = false
        do {
            let releaseInfo: UpdateReleaseInfo
            if let lookup { releaseInfo = try await lookup() }
            else { releaseInfo = try await Self.fetchLatestReleaseInfo(current: currentVersion) }
            success = true
            latestVersion = releaseInfo.version
            downloadURL = releaseInfo.downloadURL
            manifestURL = releaseInfo.manifestURL
            lastError = nil
        } catch {
            if reportsErrors {
                lastError = error.localizedDescription
            }
        }

        if lookup == nil {
            try? await Task.sleep(until: started.advanced(by: .milliseconds(500)), clock: .continuous)
        }
        let finished = Date()
        if success { lastSuccess = finished }
        lastCheckCompletedAt = finished
        isChecking = false
    }

    func downloadAndInstall() {
        guard isProductionBuild else {
            lastError = "Updates are disabled for local builds."
            return
        }

        guard !isDownloading, !installing, !isChecking else { return }
        guard let downloadURL, let manifestURL, let latestVersion, updateAvailable else {
            installError = "Update download is unavailable."
            return
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-monitor-update-\(UUID().uuidString)", isDirectory: true)
        let destination = directory.appendingPathComponent(Self.assetName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            installError = error.localizedDescription
            return
        }
        isDownloading = true
        downloadProgress = 0
        installError = nil
        let task = Self.session.downloadTask(with: downloadURL) { [weak self] tmpURL, response, error in
            // URLSession owns tmpURL only until this closure returns.
            let staged = Result {
                if let error { throw error }
                try Self.stageDownload(tmpURL, response: response, destination: destination)
            }
            Task { @MainActor in
                guard let self else {
                    try? FileManager.default.removeItem(at: directory)
                    return
                }
                self.progressObservation?.invalidate()
                self.progressObservation = nil
                self.download = nil
                defer {
                    self.isDownloading = false
                    self.downloadProgress = 0
                }
                do {
                    try staged.get()
                    let manifest = try await Self.fetchManifest(at: manifestURL)
                    let assetName = Self.assetName
                    let bundleIdentifier = Self.productionBundleIdentifier
                    try await Task.detached {
                        try UpdateSecurity.verify(
                            manifest: manifest, artifactURL: destination,
                            expectedVersion: latestVersion, expectedAsset: assetName,
                            expectedBundleIdentifier: bundleIdentifier
                        )
                    }.value
                    try self.installUpdate(dmgURL: destination, expectedVersion: latestVersion,
                                           expectedSHA256: manifest.sha256.lowercased())
                } catch {
                    try? FileManager.default.removeItem(at: directory)
                    self.installError = error.localizedDescription
                }
            }
        }
        download = task
        progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.fractionCompleted
            Task { @MainActor in
                guard let self, self.isDownloading, fraction.isFinite else { return }
                self.downloadProgress = max(0, min(1, fraction))
            }
        }
        task.resume()
    }

    nonisolated static func stageDownload(_ file: URL?, response: URLResponse?, destination: URL) throws {
        guard let file, let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200, UpdateRedirectPolicy.allowed(httpResponse.url) else {
            throw UpdateError.badResponse
        }
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private func installUpdate(dmgURL: URL, expectedVersion: String, expectedSHA256: String) throws {
        let targetBundle = Bundle.main.bundleURL
        let parent = targetBundle.deletingLastPathComponent()
        guard !targetBundle.path.contains("/AppTranslocation/"),
              try targetBundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly != true,
              FileManager.default.isWritableFile(atPath: parent.path) else {
            throw UpdateError.readOnly
        }

        try UpdateSecurity.launchInstaller(
            parentPID: ProcessInfo.processInfo.processIdentifier,
            dmgURL: dmgURL,
            targetURL: targetBundle,
            expectedBundleIdentifier: Self.productionBundleIdentifier,
            expectedVersion: expectedVersion,
            appBundleName: Self.appBundleName,
            executableName: Self.executableName,
            expectedSHA256: expectedSHA256
        )
        installing = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            NSApp.terminate(nil)
        }
    }

    static func compare(_ a: String, isNewerThan b: String) -> Bool {
        let parsedA = parse(a)
        let parsedB = parse(b)

        for index in 0..<max(parsedA.count, parsedB.count) {
            let valueA = index < parsedA.count ? parsedA[index] : 0
            let valueB = index < parsedB.count ? parsedB[index] : 0
            if valueA != valueB { return valueA > valueB }
        }

        return false
    }

    private static func fetchLatestReleaseInfo(current: String) async throws -> UpdateReleaseInfo {
        var request = URLRequest(url: releasesPage, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 12
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("CodexMonitor-UpdateChecker", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateError.badResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw UpdateError.badStatus(httpResponse.statusCode)
        }
        guard let resolvedURL = httpResponse.url else {
            throw UpdateError.missingVersion
        }

        let releaseInfo = try releaseInfo(fromResolvedLatestURL: resolvedURL)
        guard compare(releaseInfo.version, isNewerThan: current) else { return releaseInfo }
        try await validateDownloadURL(releaseInfo.downloadURL, assetName: assetName)
        try await validateDownloadURL(releaseInfo.manifestURL, assetName: manifestName)
        return releaseInfo
    }

    static func releaseInfo(fromResolvedLatestURL url: URL) throws -> UpdateReleaseInfo {
        let tag = url.lastPathComponent
        guard url.absoluteString == "https://github.com/\(owner)/\(repo)/releases/tag/\(tag)",
              tag.range(of: #"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$"#,
                        options: .regularExpression) != nil else { throw UpdateError.missingVersion }
        let version = String(tag.dropFirst())
        guard version.split(separator: ".").allSatisfy({ Int($0) != nil }) else { throw UpdateError.missingVersion }

        let downloadURL = URL(string: "https://github.com/\(owner)/\(repo)/releases/download/\(tag)/\(assetName)")!
        let manifestURL = URL(string: "https://github.com/\(owner)/\(repo)/releases/download/\(tag)/\(manifestName)")!
        return UpdateReleaseInfo(version: version, downloadURL: downloadURL, manifestURL: manifestURL)
    }

    private static func fetchManifest(at url: URL) async throws -> UpdateManifest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("CodexMonitor-UpdateChecker", forHTTPHeaderField: "User-Agent")

        let (bytes, response) = try await session.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode)
        else {
            throw UpdateError.badResponse
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 131_072 else { throw UpdateError.invalidManifest }
            data.append(byte)
        }
        do {
            return try JSONDecoder().decode(UpdateManifest.self, from: data)
        } catch {
            throw UpdateError.invalidManifest
        }
    }

    private static func validateDownloadURL(_ url: URL, assetName: String) async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 12
        request.setValue("CodexMonitor-UpdateChecker", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateError.badResponse
        }
        if httpResponse.statusCode == 404 {
            throw UpdateError.missingAsset(assetName)
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw UpdateError.badStatus(httpResponse.statusCode)
        }
    }

    private static func parse(_ value: String) -> [Int] {
        value
            .split(separator: ".")
            .map { Int($0) ?? 0 }
    }
}

enum UpdateError: LocalizedError {
    case readOnly
    case badResponse
    case badStatus(Int)
    case missingAsset(String)
    case missingVersion
    case invalidManifest

    var errorDescription: String? {
        switch self {
        case .readOnly:
            return "Move Codex Monitor to a writable Applications folder and reopen it."
        case .badResponse:
            return "GitHub returned an invalid response"
        case .badStatus(let statusCode):
            return "GitHub returned HTTP \(statusCode)"
        case .missingAsset(let assetName):
            return "GitHub release is missing \(assetName)"
        case .missingVersion:
            return "GitHub release is missing a version tag"
        case .invalidManifest:
            return "GitHub release contains an invalid update manifest"
        }
    }
}

struct UpdateReleaseInfo: Equatable {
    let version: String
    let downloadURL: URL
    let manifestURL: URL
}

final class UpdateRedirectPolicy: NSObject, URLSessionTaskDelegate {
    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
              let host = url.host else { return false }
        return ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com",
                "github-releases.githubusercontent.com"].contains(host)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(Self.allowed(request.url) ? request : nil)
    }
}
