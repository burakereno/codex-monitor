import Foundation

protocol CodexUsageSummaryReading: Sendable {
    func readUsageSummary(referenceDate: Date) async throws -> CodexUsageSummary
}

actor CodexUsageLogReader: CodexUsageSummaryReading {
    private let rootURL: URL
    private let calendar: Calendar
    private var directories: [URL: DirectoryIndex] = [:]
    private(set) var bytesRead = 0
    private var incomplete = false
    private var readBuffer = [UInt8](repeating: 0, count: 1_048_576)
    private var fileCache: [URL: CachedFileUsage] = [:]

    init(
        rootURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex")
            .appendingPathComponent("sessions"),
        calendar: Calendar = .current
    ) {
        self.rootURL = rootURL
        self.calendar = calendar
    }

    func readUsageSummary(referenceDate: Date = Date()) async throws -> CodexUsageSummary {
        bytesRead = 0
        incomplete = false
        let files = try sessionFiles(referenceDate: referenceDate)
        guard !files.isEmpty else {
            fileCache.removeAll()
            var empty = CodexUsageSummary.empty(referenceDate: referenceDate, calendar: calendar)
            empty.isIncomplete = incomplete
            return empty
        }

        let activeFiles = Set(files.keys)
        fileCache = fileCache.filter { activeFiles.contains($0.key) }

        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? referenceDate
        let firstDay = earliestUsageDay(endingOn: todayStart)
        var usageByDay: [Date: UsageContribution] = [:]

        for (file, fingerprint) in files {
            try Task.checkCancellation()
            let usage: [Date: UsageContribution]
            do {
                if fileCache[file]?.fingerprint != fingerprint {
                    fileCache[file] = try readFile(file, fingerprint: fingerprint)
                }
                guard let cached = fileCache[file] else { continue }
                usage = cached.usageByDay
                incomplete = incomplete || cached.hasErrors
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                incomplete = true
                continue
            }

            for (day, contribution) in usage where day >= firstDay && day < tomorrowStart {
                usageByDay[day, default: UsageContribution()].merge(contribution)
            }
        }

        func summarize(_ period: CodexUsagePeriod) -> CodexUsagePeriodSummary {
            var periodUsage = UsageContribution()
            let dailyUsage = period.dates(endingOn: todayStart, calendar: calendar).map { day in
                let contribution = usageByDay[day, default: UsageContribution()]
                periodUsage.merge(contribution)
                return DailyTokenUsage(date: day, totalTokens: contribution.totals.totalTokens)
            }
            return CodexUsagePeriodSummary(
                totals: periodUsage.totals,
                dailyUsage: dailyUsage,
                modelBreakdown: modelBreakdown(from: periodUsage.modelTotals)
            )
        }

        return CodexUsageSummary(
            today: summarize(.today),
            lastFifteenDays: summarize(.lastFifteenDays),
            currentMonth: summarize(.currentMonth),
            isIncomplete: incomplete
        )
    }

    private func earliestUsageDay(endingOn today: Date) -> Date {
        min(
            CodexUsagePeriod.currentMonth.startDate(endingOn: today, calendar: calendar),
            CodexUsagePeriod.lastFifteenDays.startDate(endingOn: today, calendar: calendar)
        )
    }

    // Directory timestamps catch new or removed files. Appending to an old
    // session doesn't change its directory, so check each indexed file's stat.
    private func sessionFiles(referenceDate: Date) throws -> [URL: FileFingerprint] {
        let cutoff = earliestUsageDay(endingOn: calendar.startOfDay(for: referenceDate))
        var files: [URL: FileFingerprint] = [:]
        var visited = Set<URL>()
        var stack = [rootURL]
        while let path = stack.popLast() {
            try Task.checkCancellation()
            var info = stat()
            guard lstat(path.path, &info) == 0 else {
                if path != rootURL || errno != ENOENT { incomplete = true }
                continue
            }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                visited.insert(path)
                let stamp = FileFingerprint(info)
                if directories[path]?.stamp != stamp {
                    do {
                        let children = try FileManager.default.contentsOfDirectory(
                            at: path, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                        )
                        directories[path] = DirectoryIndex(stamp: stamp, children: children)
                    } catch {
                        incomplete = true
                        continue
                    }
                }
                stack.append(contentsOf: directories[path]?.children ?? [])
            case S_IFREG where path.pathExtension == "jsonl":
                let stamp = FileFingerprint(info)
                if stamp.modificationDate >= cutoff {
                    files[path] = stamp
                }
            case S_IFLNK:
                if path.pathExtension == "jsonl" || path == rootURL { incomplete = true }
            default: break
            }
        }
        directories = directories.filter { visited.contains($0.key) }
        return files
    }

    private func readFile(_ url: URL, fingerprint: FileFingerprint) throws -> CachedFileUsage {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              FileFingerprint(info).identity == fingerprint.identity else {
            throw CocoaError(.fileReadUnknown)
        }

        var entry = CachedFileUsage(fingerprint: fingerprint)
        if let old = fileCache[url], old.fingerprint.identity == fingerprint.identity,
           old.fingerprint.size < fingerprint.size, old.offset > 0,
           try signature(handle, at: old.offset) == old.signature {
            entry = old
            entry.fingerprint = fingerprint
        }

        try handle.seek(toOffset: entry.offset)
        var remaining = fingerprint.size - entry.offset
        let decoder = sessionLogDecoder()
        var buffer = Data()
        var skipping = false
        let maxLine = 8 * 1_048_576
        // Reuse a single buffer across files. memchr skips large message bodies
        // without walking each byte through Data's Collection subscript.
        try readBuffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            while remaining > 0 {
                try Task.checkCancellation()
                let count = Darwin.read(fd, base, min(raw.count, Int(remaining)))
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw CocoaError(.fileReadUnknown) }
                remaining -= UInt64(count)
                bytesRead += count
                autoreleasepool {
                    var start = 0
                    while start < count {
                        let ptr = base.advanced(by: start)
                        let newline = memchr(ptr, 10, count - start)
                        let end = newline.map { base.distance(to: $0) } ?? count
                        if !skipping {
                            // This view never escapes the synchronous decode.
                            let piece = Data(bytesNoCopy: ptr, count: end - start, deallocator: .none)
                            if buffer.isEmpty, end < count {
                                if !consume(piece, decoder: decoder, file: &entry) { entry.hasErrors = true }
                            } else if buffer.isEmpty, piece.prefix(128).range(of: Self.responseType) != nil {
                                skipping = true
                            } else if buffer.count + piece.count <= maxLine {
                                buffer.append(contentsOf: UnsafeRawBufferPointer(start: ptr, count: end - start))
                                if end < count, !consume(buffer, decoder: decoder, file: &entry) {
                                    entry.hasErrors = true
                                }
                            } else {
                                entry.hasErrors = true
                                skipping = true
                            }
                        }
                        if end < count {
                            entry.offset = fingerprint.size - remaining - UInt64(count - end - 1)
                            buffer.removeAll(keepingCapacity: true)
                            skipping = false
                        }
                        start = end + 1
                    }
                }
            }
        }
        // A valid final JSON object is usable without a newline. Retry partial writes.
        if !skipping, !buffer.isEmpty, consume(buffer, decoder: decoder, file: &entry) {
            entry.offset = fingerprint.size
        }
        entry.signature = try signature(handle, at: entry.offset)
        return entry
    }

    // Compare both ends of the previously parsed prefix to detect in-place rewrites.
    private func signature(_ handle: FileHandle, at offset: UInt64) throws -> Data {
        let count = Int(min(offset, 128))
        guard count > 0 else { return Data() }
        try handle.seek(toOffset: 0)
        var data = try handle.read(upToCount: count) ?? Data()
        if offset > 128 {
            try handle.seek(toOffset: offset - 128)
            data.append(try handle.read(upToCount: 128) ?? Data())
        }
        bytesRead += data.count
        return data
    }

    private static let responseType = Data(#""type":"response_item""#.utf8)

    private func consume(_ data: Data, decoder: JSONDecoder, file: inout CachedFileUsage) -> Bool {
        if data.isEmpty { return true }
        // Response content never changes the model or the counters.
        if data.last == 125, data.prefix(128).range(of: Self.responseType) != nil { return true }
        guard let entry = try? decoder.decode(CodexSessionLogEntry.self, from: data) else { return false }
        if entry.type == "session_meta", entry.payload?.forkedFromId != nil {
            file.forkDate = entry.timestamp
        }
        if let name = modelName(from: entry.payload) { file.model = name }
        guard entry.type == "event_msg", entry.payload?.type == "token_count",
              let timestamp = entry.timestamp, let info = entry.payload?.info else { return true }
        let last = info.lastTokenUsage?.totals
        let totals: TokenUsageTotals
        if let cumulative = info.totalTokenUsage?.totals {
            defer { file.cumulative = cumulative }
            if let previous = file.cumulative, cumulative.totalTokens >= previous.totalTokens {
                totals = cumulative.delta(from: previous)
            } else {
                totals = last ?? cumulative
            }
        } else {
            guard let last else { return true }
            totals = last
            file.cumulative?.add(last)
        }
        guard totals.totalTokens > 0, file.forkDate.map({ timestamp >= $0 }) ?? true else { return true }
        let day = calendar.startOfDay(for: timestamp)
        file.usageByDay[day, default: UsageContribution()].add(totals, for: file.model)
        return true
    }

    private func modelName(from payload: CodexSessionLogPayload?) -> String? {
        let directModel = payload?.model?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let directModel, !directModel.isEmpty {
            return directModel
        }

        let settingsModel = payload?.collaborationMode?.settings?.model?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let settingsModel, !settingsModel.isEmpty {
            return settingsModel
        }

        return nil
    }

    private func sessionLogDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = (try? Date(value, strategy: .iso8601.time(includingFractionalSeconds: true)))
                ?? (try? Date(value, strategy: .iso8601)) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 timestamp."
            )
        }
        return decoder
    }

    private func modelBreakdown(from totals: [String: Int]) -> [ModelTokenUsage] {
        let total = totals.values.reduce(0, +)
        guard total > 0 else { return [] }

        var rows: [(model: String?, tokens: Int)] = totals
            .sorted { lhs, rhs in
                if lhs.value == rhs.value {
                    return lhs.key < rhs.key
                }
                return lhs.value > rhs.value
            }
            .prefix(3)
            .map { ($0.key, $0.value) }
        let otherTokens = total - rows.reduce(0) { $0 + $1.tokens }
        if otherTokens > 0 {
            rows.append((model: nil, tokens: otherTokens))
        }

        // Give leftover percentage points to the largest fractional shares.
        let shares = rows.map { total.dividingFullWidth($0.tokens.multipliedFullWidth(by: 100)) }
        var percentages = shares.map(\.quotient)
        let remainderOrder = rows.indices.sorted { left, right in
            if shares[left].remainder == shares[right].remainder {
                return left < right
            }
            return shares[left].remainder > shares[right].remainder
        }
        let remainingPoints = 100 - percentages.reduce(0, +)
        for index in remainderOrder.prefix(remainingPoints) {
            percentages[index] += 1
        }

        return zip(rows, percentages).map { row, percentage in
            ModelTokenUsage(model: row.model, totalTokens: row.tokens, percentage: percentage)
        }
    }

}

private struct DirectoryIndex {
    let stamp: FileFingerprint
    let children: [URL]
}

private struct FileFingerprint: Equatable {
    struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let birth: Int
        let nanos: Int
    }
    let identity: Identity
    let size: UInt64
    let modificationDate: Date
    let nanos: Int
    let changeSeconds: Int
    let changeNanos: Int

    init(_ info: stat) {
        identity = Identity(device: info.st_dev, inode: info.st_ino, birth: info.st_birthtimespec.tv_sec,
                            nanos: info.st_birthtimespec.tv_nsec)
        size = UInt64(info.st_size)
        modificationDate = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
        nanos = info.st_mtimespec.tv_nsec
        changeSeconds = info.st_ctimespec.tv_sec
        changeNanos = info.st_ctimespec.tv_nsec
    }
}

private struct CachedFileUsage {
    var fingerprint: FileFingerprint
    var usageByDay: [Date: UsageContribution] = [:]
    var offset: UInt64 = 0
    var signature = Data()
    var model = "unknown"
    var cumulative: TokenUsageTotals?
    var forkDate: Date?
    var hasErrors = false
}

private extension TokenUsageTotals {
    func delta(from old: Self) -> Self {
        Self(inputTokens: max(0, inputTokens - old.inputTokens),
             cachedInputTokens: max(0, cachedInputTokens - old.cachedInputTokens),
             outputTokens: max(0, outputTokens - old.outputTokens),
             reasoningOutputTokens: max(0, reasoningOutputTokens - old.reasoningOutputTokens),
             totalTokens: totalTokens - old.totalTokens)
    }
}

private struct UsageContribution {
    var totals = TokenUsageTotals.zero
    var modelTotals: [String: Int] = [:]

    mutating func add(_ tokens: TokenUsageTotals, for model: String) {
        totals.add(tokens)
        modelTotals[model, default: 0] += tokens.totalTokens
    }

    mutating func merge(_ other: Self) {
        totals.add(other.totals)
        modelTotals.merge(other.modelTotals, uniquingKeysWith: +)
    }
}

private struct CodexSessionLogEntry: Decodable {
    let timestamp: Date?
    let type: String
    let payload: CodexSessionLogPayload?
}

private struct CodexSessionLogPayload: Decodable {
    let type: String?
    let model: String?
    let forkedFromId: String?
    let collaborationMode: CodexSessionCollaborationMode?
    let info: CodexSessionTokenInfo?
}

private struct CodexSessionCollaborationMode: Decodable {
    let settings: CodexSessionCollaborationSettings?
}

private struct CodexSessionCollaborationSettings: Decodable {
    let model: String?
}

private struct CodexSessionTokenInfo: Decodable {
    let totalTokenUsage: CodexSessionTokenUsage?
    let lastTokenUsage: CodexSessionTokenUsage?
}

private struct CodexSessionTokenUsage: Decodable {
    let inputTokens: Int
    let cachedInputTokens: Int?
    let outputTokens: Int
    let reasoningOutputTokens: Int?
    let totalTokens: Int

    var totals: TokenUsageTotals {
        TokenUsageTotals(
            inputTokens: inputTokens,
            cachedInputTokens: cachedInputTokens ?? 0,
            outputTokens: outputTokens,
            reasoningOutputTokens: reasoningOutputTokens ?? 0,
            totalTokens: totalTokens
        )
    }
}
