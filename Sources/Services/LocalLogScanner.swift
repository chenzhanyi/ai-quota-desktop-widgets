import Foundation
import SQLite3

struct LocalScanResult {
    var events: [TokenEventRecord] = []
    var sessions: [SessionRecord] = []
    var claudeScanCompleted: Bool = false
    var codexLocalQuota: ProviderQuotaSnapshot?
    var grokBotSnapshot: GrokBotSnapshot = GrokBotSnapshot()
}

// The lock serializes full scans and Claude-only scans, including their per-file checkpoints.
final class LocalLogScanner: @unchecked Sendable {
    private let scanLock = NSLock()
    private var agLogs = IncrementalJSONLog<AntigravityLog>()
    private var claudeLogs = IncrementalJSONLog<ClaudeLog>()
    private var codexLogs = IncrementalJSONLog<CodexLog>()
    private let fm = FileManager.default
    private let home: String
    private let deepSeek: DeepSeekHarnessScanner
    private let grokBot: GrokBotScanner

    init(home: URL? = nil) {
        self.home = home?.path ?? NSHomeDirectory()
        deepSeek = DeepSeekHarnessScanner(home: home?.appendingPathComponent(".dsh"))
        grokBot = GrokBotScanner(persistenceDir: home?.appendingPathComponent("Library/Application Support/Grok Bot/sand-client-persistence"))
    }

    func scanAll(includeClaude: Bool, shouldContinueClaude: () -> Bool = { true }) -> LocalScanResult {
        scanLock.lock()
        defer { scanLock.unlock() }
        var result = LocalScanResult()

        let ag = scanAntigravity()
        result.events.append(contentsOf: ag.events)
        result.sessions.append(contentsOf: ag.sessions)

        if includeClaude && shouldContinueClaude() {
            let cl = scanClaude(shouldContinue: shouldContinueClaude)
            if cl.completed && shouldContinueClaude() {
                result.events.append(contentsOf: cl.events)
                result.sessions.append(contentsOf: cl.sessions)
                result.claudeScanCompleted = true
            }
        }

        let cx = scanCodex()
        result.events.append(contentsOf: cx.events)
        result.sessions.append(contentsOf: cx.sessions)
        result.codexLocalQuota = cx.localQuota

        let harness = deepSeek.scan()
        result.events.append(contentsOf: harness.events)
        result.sessions.append(contentsOf: harness.sessions)

        result.grokBotSnapshot = grokBot.scan()

        result.sessions.sort { $0.lastActivityAt > $1.lastActivityAt }
        return result
    }

    // MARK: - 1. Antigravity (~/.gemini/antigravity)

    private struct AgySummaryMeta {
        var title: String
        var workspace: String
    }

    private func loadAntigravitySummaries() -> [String: AgySummaryMeta] {
        var map: [String: AgySummaryMeta] = [:]
        let dbPath = "\(home)/.gemini/antigravity/conversation_summaries.db"
        guard fm.fileExists(atPath: dbPath) else { return map }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbPath, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return map
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT conversation_id, title, workspace_uris FROM conversation_summaries"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let cidPtr = sqlite3_column_text(stmt, 0) else { continue }
                let cid = String(cString: cidPtr)
                let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let wsRaw = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                let workspace = Self.cleanWorkspaceURI(wsRaw)
                map[cid] = AgySummaryMeta(title: title, workspace: workspace)
            }
        }
        return map
    }

    private static func cleanWorkspaceURI(_ raw: String) -> String {
        if raw.isEmpty { return "" }
        // workspace_uris 可能是 JSON 陣列 ["file:///..."] 或純字串
        if raw.hasPrefix("["),
           let data = raw.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
           let first = arr.first {
            return URL(string: first)?.lastPathComponent ?? first
        }
        if let url = URL(string: raw), url.isFileURL {
            return url.lastPathComponent
        }
        return (raw as NSString).lastPathComponent
    }

    private struct ConversationUsage {
        var events: [TokenEventRecord] = []
        var totals: SessionRangeAggregator.Totals?

        mutating func append(_ event: TokenEventRecord) {
            if totals == nil { totals = .init(event: event, metadata: nil) }
            totals?.add(event)
            events.append(event)
        }

        func session(id: String, title: String, workspace: String, startedAt: Date? = nil) -> SessionRecord? {
            guard var record = totals?.finish() else { return nil }
            record.id = id
            record.title = title
            record.workspace = workspace
            if let startedAt { record.startedAt = min(record.startedAt, startedAt) }
            return record
        }
    }

    private struct AntigravityLog {
        var usesFileDate = false
        var title = ""
        var usage = ConversationUsage()

        mutating func read(_ row: [String: Any], id: String, modified: Date) {
            let type = row["type"] as? String
            if type == "USER_INPUT", title.isEmpty, let content = row["content"] as? String {
                title = LocalLogScanner.trimTitle(content)
            }
            guard type == "PLANNER_RESPONSE" else { return }
            let model = (row["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini"
            let date = Formatters.parseISO(row["created_at"] as? String)
            if date == nil { usesFileDate = true }
            let event = TokenEventRecord(provider: .antigravity, sessionId: id,
                model: model, timestamp: date ?? modified,
                inputTokens: tokenCount(row["input_tokens"]), cacheCreationTokens: 0,
                cacheReadTokens: tokenCount(row["cache_read_tokens"]), outputTokens: tokenCount(row["output_tokens"]))
            if event.tokens(includeCacheRead: true) > 0 { usage.append(event) }
        }
    }

    private func scanAntigravity() -> (events: [TokenEventRecord], sessions: [SessionRecord]) {
        let root = "\(home)/.gemini/antigravity/brain"
        let ids = (try? fm.contentsOfDirectory(atPath: root).sorted()) ?? []
        let paths = ids.map { "\(root)/\($0)/.system_generated/logs/transcript.jsonl" }
        agLogs.retain(Set(paths))
        let meta = loadAntigravitySummaries()
        var events: [TokenEventRecord] = []
        var sessions: [SessionRecord] = []
        for (id, path) in zip(ids, paths) {
            guard let log = agLogs.read(path, initial: AntigravityLog(), canResume: { !$0.usesFileDate }, consume: { log, row, modified in
                log.read(row, id: id, modified: modified)
            }) else { continue }
            let fallback = log.title.isEmpty ? "Antigravity 對話 \(id.prefix(8))" : log.title
            let title = meta[id]?.title ?? ""
            if let session = log.usage.session(id: "agy-\(id)", title: title.isEmpty ? fallback : title, workspace: meta[id]?.workspace ?? "") {
                sessions.append(session)
                events.append(contentsOf: log.usage.events)
            }
        }
        return (events, sessions)
    }

    // MARK: - Claude

    private struct ClaudeLog {
        var usesFileDate = false
        var events: [TokenEventRecord] = []
        var requestIndices: [String: Int] = [:]
        var titles: [String: String] = [:]

        var sessions: [String: SessionRangeAggregator.Totals] = [:]

        mutating func finish(workspace: String) {
            sessions.removeAll(keepingCapacity: true)
            for event in events {
                let id = event.sessionId
                if sessions[id] == nil {
                    var totals = SessionRangeAggregator.Totals(event: event, metadata: nil)
                    totals.record.id = "claude-\(id)"
                    totals.record.title = titles[id] ?? (workspace.isEmpty ? "Claude 會話 \(id.prefix(8))" : workspace)
                    totals.record.workspace = workspace
                    sessions[id] = totals
                }
                sessions[id]?.add(event)
            }
        }

        mutating func read(_ row: [String: Any], fileID: String, modified: Date) {
            guard let message = row["message"] as? [String: Any] else { return }
            let sid = row["sessionId"] as? String ?? fileID
            if titles[sid] == nil, row["type"] as? String == "user" {
                let texts = message["content"] as? String
                let blocks = message["content"] as? [[String: Any]]
                let candidates = texts.map { [$0] } ?? blocks?.compactMap { $0["text"] as? String } ?? []
                titles[sid] = candidates.lazy.map(LocalLogScanner.trimTitle).first { !$0.isEmpty }
            }
            guard let usage = message["usage"] as? [String: Any] else { return }
            let model = message["model"] as? String ?? "claude"
            guard model != "<synthetic>" else { return }
            let date = Formatters.parseISO(row["timestamp"] as? String)
            if date == nil { usesFileDate = true }
            let event = TokenEventRecord(provider: .claude, sessionId: sid, model: model,
                timestamp: date ?? modified,
                inputTokens: tokenCount(usage["input_tokens"]), cacheCreationTokens: tokenCount(usage["cache_creation_input_tokens"]),
                cacheReadTokens: tokenCount(usage["cache_read_input_tokens"]), outputTokens: tokenCount(usage["output_tokens"]))
            guard event.tokens(includeCacheRead: true) > 0 else { return }
            if let key = row["requestId"] as? String ?? message["id"] as? String {
                if let index = requestIndices[key] { events[index] = event; return }
                requestIndices[key] = events.count
            }
            events.append(event)
        }
    }

    func scanClaudeOnly(shouldContinue: () -> Bool = { true }) -> (events: [TokenEventRecord], sessions: [SessionRecord], completed: Bool) {
        scanLock.withLock { scanClaude(shouldContinue: shouldContinue) }
    }

    private func scanClaude(shouldContinue: () -> Bool) -> (events: [TokenEventRecord], sessions: [SessionRecord], completed: Bool) {
        guard shouldContinue() else { return ([], [], false) }
        let paths = findFiles(under: "\(home)/.claude/projects", ext: "jsonl").sorted()
        claudeLogs.retain(Set(paths))
        var events: [TokenEventRecord] = []
        var sessions: [String: SessionRangeAggregator.Totals] = [:]
        for path in paths {
            guard shouldContinue() else { return ([], [], false) }
            let url = URL(fileURLWithPath: path)
            let fileID = url.deletingPathExtension().lastPathComponent
            let workspace = Self.cleanClaudeProjectName(url.deletingLastPathComponent().lastPathComponent)
            guard let log = claudeLogs.read(path, initial: ClaudeLog(), canResume: { !$0.usesFileDate }, shouldContinue: shouldContinue,
                finish: { $0.finish(workspace: workspace) }, consume: { log, row, modified in
                    log.read(row, fileID: fileID, modified: modified)
                }) else { continue }
            for (id, session) in log.sessions {
                if var existing = sessions[id] {
                    existing.merge(session)
                    if existing.record.title.hasPrefix("Claude 會話"), let title = log.titles[id] { existing.record.title = title }
                    sessions[id] = existing
                } else {
                    sessions[id] = session
                }
            }
            events.append(contentsOf: log.events)
        }
        guard shouldContinue() else { return ([], [], false) }
        return (events, sessions.values.map { $0.finish() }, true)
    }

    struct ClaudeQuotaContext: Sendable {
        var desktop: ProviderQuotaSnapshot?
        var activeOrgId: String?
        var codeOrgId: String?
    }

    var claudeHistoryURL: URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
    }

    // This read uses only immutable paths. It never waits for the transcript scanner's lock.
    func claudeQuotaContext(includeCode: Bool, shouldContinue: () -> Bool) -> ClaudeQuotaContext {
        let directory = claudeHistoryURL.deletingLastPathComponent()
        var context = ClaudeQuotaContext()
        guard shouldContinue() else { return context }
        if let data = try? Data(contentsOf: directory.appendingPathComponent("config.json")),
           let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            context.activeOrgId = Self.organizationID(config["lastActiveOrgUuid"] as? String)
        }
        if let active = context.activeOrgId, shouldContinue(), let data = try? Data(contentsOf: claudeHistoryURL) {
            context.desktop = Self.parseClaudeDesktopUsageHistory(data: data, activeOrg: active)
        }
        if includeCode, shouldContinue() {
            context.codeOrgId = claudeCodeOrganizationID()
        }
        return context
    }

    // This is a local display hint only. It must never be assigned to the OAuth response.
    func claudeCodeOrganizationID() -> String? {
        struct Profile: Decodable {
            struct Account: Decodable { let organizationUuid: String? }
            let oauthAccount: Account?
        }
        let url = URL(fileURLWithPath: home).appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: url),
              let profile = try? JSONDecoder().decode(Profile.self, from: data) else { return nil }
        return Self.organizationID(profile.oauthAccount?.organizationUuid)
    }

    private static func organizationID(_ value: String?) -> String? {
        guard let id = value?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return id
    }

    /// 嚴格依組織 ID 解析 Claude Desktop plan-usage-history.json（獨立純函式，便於單元測試）
    static func parseClaudeDesktopUsageHistory(data: Data, activeOrg: String?, now: Date = Date()) -> ProviderQuotaSnapshot? {
        guard let org = organizationID(activeOrg),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = root["samples"] as? [[String: Any]] else { return nil }
        // A missing timestamp must never turn a pre-reset reading into a new sample.
        let nowMs = now.timeIntervalSince1970 * 1000
        let matching = samples.lazy.filter { sample in
            guard (sample["org"] as? String)?.caseInsensitiveCompare(org) == .orderedSame,
                  let t = sample["t"] as? NSNumber, CFGetTypeID(t) != CFBooleanGetTypeID() else { return false }
            return t.doubleValue > 0 && t.doubleValue <= nowMs
        }
        guard let latest = matching.max(by: { Self.int64Value($0["t"]) < Self.int64Value($1["t"]) }),
              let u = latest["u"] as? [String: Any] else { return nil }
        let observedAt = Date(timeIntervalSince1970: Double(Self.int64Value(latest["t"])) / 1000.0)

        var windows: [QuotaWindow] = []
        if let fh = QuotaWindow.claudeUtilization(u["fh"]), fh <= 100 {
            windows.append(QuotaWindow(
                label: "5 小時限額",
                usedPercent: fh,
                windowMinutes: 300,
                resetsAt: nil,
                depletionEstimate: nil
            ))
        }
        if let sd = QuotaWindow.claudeUtilization(u["sd"]), sd <= 100 {
            windows.append(QuotaWindow(
                label: "每週限額",
                usedPercent: sd,
                windowMinutes: 10080,
                resetsAt: nil,
                depletionEstimate: nil
            ))
        }
        guard !windows.isEmpty else { return nil }

        let isStale = now.timeIntervalSince(observedAt) >= ProviderQuotaSnapshot.claudeDesktopMaxAge
        let reason = isStale ? L("桌面版紀錄（\(Formatters.relativeTime(observedAt))）", "桌面版记录（\(Formatters.relativeTime(observedAt))）", "Desktop cache (\(Formatters.relativeTime(observedAt)))") : nil

        return ProviderQuotaSnapshot(
            provider: .claude,
            planLabel: "Desktop",
            organizationId: org,
            windows: windows,
            updatedAt: observedAt,
            isStale: isStale,
            staleReason: reason,
            sourceNote: L("Claude 桌面版 plan-usage-history.json（本機唯讀）", "Claude 桌面版 plan-usage-history.json（本地只读）", "Claude Desktop Cache (Read-only)")
        )
    }

    private static func cleanClaudeProjectName(_ raw: String) -> String {
        if raw.isEmpty { return "" }
        // e.g. -Users-mac-Documents-myproj -> myproj
        let parts = raw.split(separator: "-").filter { !$0.isEmpty }
        if let last = parts.last {
            return String(last)
        }
        return raw
    }

    // MARK: - 3. Codex (~/.codex/sessions)

    private struct CodexLog {
        var usesFileDate = false
        var sessionId: String
        var workspace = ""
        var firstUserTitle = ""
        var currentModel = "codex"
        var startedAt: Date?
        var prevCumTotal: Int64 = 0
        var prevCumIn: Int64 = 0
        var prevCumCacheRead: Int64 = 0
        var prevCumCacheWrite: Int64 = 0
        var prevCumOut: Int64 = 0
        var usage = ConversationUsage()
        var latestQuotaDate: Date = .distantPast
        var rateLimits: [String: Any]?

        mutating func read(_ obj: [String: Any], modified: Date) {
            let topType = obj["type"] as? String ?? ""
            let payload = obj["payload"] as? [String: Any]

            if topType == "session_meta", let p = payload {
                if let sid = p["id"] as? String, !sid.isEmpty { sessionId = sid }
                if let cwd = p["cwd"] as? String, !cwd.isEmpty {
                    workspace = (cwd as NSString).lastPathComponent
                }
                if let st = Formatters.parseISO(p["timestamp"] as? String) {
                    startedAt = st
                }
                return
            }

            if topType == "turn_context", let p = payload {
                if let m = p["model"] as? String, !m.isEmpty {
                    currentModel = m
                }
                return
            }

            if topType == "response_item", firstUserTitle.isEmpty, let p = payload,
               (p["role"] as? String) == "user",
               let contents = p["content"] as? [[String: Any]] {
                for item in contents {
                    if let t = item["text"] as? String {
                        let trimmed = LocalLogScanner.trimTitle(t)
                        if !trimmed.isEmpty && !trimmed.hasPrefix("<") && !trimmed.hasPrefix("# AGENTS") {
                            firstUserTitle = trimmed
                            break
                        }
                    }
                }
            }

            guard topType == "event_msg", let p = payload else { return }
            let pType = p["type"] as? String ?? ""

            if pType == "user_message", firstUserTitle.isEmpty, let t = p["message"] as? String {
                let trimmed = LocalLogScanner.trimTitle(t)
                if !trimmed.isEmpty { firstUserTitle = trimmed }
            }

            guard pType == "token_count" else { return }
            let date = Formatters.parseISO(obj["timestamp"] as? String)
            if date == nil { usesFileDate = true }
            let eventDate = date ?? modified

            // 解析最新的 rate_limits（本機即時額度快照）
            if let rl = p["rate_limits"] as? [String: Any], eventDate > latestQuotaDate {
                if LocalLogScanner.parseCodexRateLimits(rl, observedAt: eventDate) != nil {
                    latestQuotaDate = eventDate
                    rateLimits = rl
                }
            }

            // 解析 token 增量
            if let info = p["info"] as? [String: Any],
               let tot = info["total_token_usage"] as? [String: Any] {
                let cumIn = LocalLogScanner.tokenCount(tot["input_tokens"])
                let cumCR = LocalLogScanner.tokenCount(tot["cached_input_tokens"])
                let cumCW = LocalLogScanner.tokenCount(tot["cache_write_input_tokens"])
                let cumOut = LocalLogScanner.tokenCount(tot["output_tokens"])
                let cumTotal = LocalLogScanner.tokenCount(tot["total_tokens"])

                // 略過完全重複的快照
                if cumTotal == prevCumTotal && cumIn == prevCumIn && cumOut == prevCumOut && cumCR == prevCumCacheRead && cumCW == prevCumCacheWrite {
                    return
                }

                let dInRaw = max(0, cumIn - prevCumIn)
                let dCR = max(0, cumCR - prevCumCacheRead)
                let dCW = max(0, cumCW - prevCumCacheWrite)
                let dOut = max(0, cumOut - prevCumOut)
                // OpenAI input_tokens 通常包含 cached_input_tokens，拆開以與 Claude/Antigravity 一致
                let dNonCachedIn = max(0, dInRaw - dCR)

                prevCumTotal = cumTotal
                prevCumIn = cumIn
                prevCumCacheRead = cumCR
                prevCumCacheWrite = cumCW
                prevCumOut = cumOut

                guard dNonCachedIn > 0 || dCR > 0 || dCW > 0 || dOut > 0 else { return }

                usage.append(TokenEventRecord(
                    provider: .codex,
                    sessionId: sessionId,
                    model: currentModel,
                    timestamp: eventDate,
                    inputTokens: dNonCachedIn,
                    cacheCreationTokens: dCW,
                    cacheReadTokens: dCR,
                    outputTokens: dOut
                ))
            }
        }

        var session: SessionRecord? {
            let fallback = workspace.isEmpty ? "Codex 會話 \(sessionId.prefix(8))" : workspace
            return usage.session(id: "codex-\(sessionId)", title: firstUserTitle.isEmpty ? fallback : firstUserTitle,
                                 workspace: workspace, startedAt: startedAt)
        }
    }

    private func scanCodex() -> (events: [TokenEventRecord], sessions: [SessionRecord], localQuota: ProviderQuotaSnapshot?) {
        let archives = findFiles(under: "\(home)/.codex/archived_sessions", ext: "jsonl").sorted()
        let active = findFiles(under: "\(home)/.codex/sessions", ext: "jsonl").sorted()
        let paths = archives + active
        codexLogs.retain(Set(paths))
        var logs: [String: CodexLog] = [:]
        var latestQuota: ProviderQuotaSnapshot?
        for path in paths {
            let fileID = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            guard let log = codexLogs.read(path, initial: CodexLog(sessionId: fileID), canResume: { !$0.usesFileDate }, consume: { log, row, modified in
                log.read(row, modified: modified)
            }) else { continue }
            if let limits = log.rateLimits, log.latestQuotaDate > (latestQuota?.updatedAt ?? .distantPast) {
                latestQuota = Self.parseCodexRateLimits(limits, observedAt: log.latestQuotaDate)
            }
            // An active transcript and its archived copy can coexist during a move.
            // Prefer the longer copy while archiving. For equal lengths keep the active transcript.
            if let previous = logs[log.sessionId], previous.usage.events.count > log.usage.events.count { continue }
            logs[log.sessionId] = log
        }
        let ordered = logs.keys.sorted().compactMap { logs[$0] }
        return (ordered.flatMap(\.usage.events), ordered.compactMap(\.session), latestQuota)
    }

    static func parseCodexRateLimits(_ rl: [String: Any], observedAt: Date) -> ProviderQuotaSnapshot? {
        var windows: [QuotaWindow] = []

        func parseWindow(_ dict: [String: Any]?, fallbackName: String) -> QuotaWindow? {
            guard let dict else { return nil }
            guard let pct = (dict["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let winMins = (dict["window_minutes"] as? NSNumber)?.intValue ?? 300
            var resetDate: Date?
            if let ts = (dict["resets_at"] as? NSNumber)?.doubleValue {
                resetDate = Date(timeIntervalSince1970: ts)
            }
            let label: String
            if winMins >= 10080 {
                label = "每週限額"
            } else if winMins >= 1440 {
                label = "\(winMins / 1440) 天限額"
            } else if winMins >= 60 {
                label = "\(winMins / 60) 小時限額"
            } else {
                label = fallbackName
            }
            let est = Formatters.estimateDepletion(usedPercent: pct, windowMinutes: winMins, resetsAt: resetDate)
            return QuotaWindow(label: label, usedPercent: pct, windowMinutes: winMins, resetsAt: resetDate, depletionEstimate: est)
        }

        if let p = parseWindow(rl["primary"] as? [String: Any], fallbackName: "主限額") {
            windows.append(p)
        }
        if let s = parseWindow(rl["secondary"] as? [String: Any], fallbackName: "次限額") {
            windows.append(s)
        }
        windows.sort { $0.windowMinutes < $1.windowMinutes }
        guard !windows.isEmpty else { return nil }

        let now = Date()
        let plan = (rl["plan_type"] as? String)?.uppercased()
        // 若最晚觀察時間超過 6 小時前，或任一時間窗已超過重置時刻且無新會話，皆標記為過期
        let ageSec = now.timeIntervalSince(observedAt)
        let anyExpired = windows.contains { $0.isExpired(at: now) }
        let isStale = ageSec > 6 * 3600 || anyExpired
        let reason: String?
        if anyExpired {
            reason = L("部分額度視窗已過重置時間，等待新會話同步", "部分额度窗口已过重置时间，等待新会话同步", "Window reset passed; awaiting new session")
        } else if isStale {
            reason = L("讀取自上次 Codex 會話紀錄（\(Formatters.relativeTime(observedAt))）", "读取自上次 Codex 会话记录（\(Formatters.relativeTime(observedAt))）", "From last Codex session (\(Formatters.relativeTime(observedAt)))")
        } else {
            reason = nil
        }

        return ProviderQuotaSnapshot(
            provider: .codex,
            planLabel: plan,
            windows: windows,
            updatedAt: observedAt,
            isStale: isStale,
            staleReason: reason,
            sourceNote: L("本機 ~/.codex/sessions 紀錄", "本地 ~/.codex/sessions 记录", "Local ~/.codex/sessions")
        )
    }

    // MARK: - Helpers

    private func findFiles(under root: String, ext: String) -> [String] {
        guard fm.fileExists(atPath: root),
              let enumerator = fm.enumerator(atPath: root) else {
            return []
        }
        var results: [String] = []
        while let item = enumerator.nextObject() as? String {
            if item.hasSuffix(".\(ext)") {
                results.append("\(root)/\(item)")
            }
        }
        return results
    }

    static func int64Value(_ any: Any?) -> Int64 {
        // Swift's numeric types also bridge to NSNumber. Check before any narrowing conversion.
        guard let number = any as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return 0 }
        if !CFNumberIsFloatType(number) { return Int64(exactly: number) ?? 0 }
        let value = number.doubleValue
        guard value.isFinite, value >= Double(Int64.min), value < Double(Int64.max) else { return 0 }
        return Int64(value)
    }

    private static func tokenCount(_ any: Any?) -> Int64 {
        max(0, int64Value(any))
    }

    static func trimTitle(_ raw: String) -> String {
        let single = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if single.count <= 60 { return single }
        return String(single.prefix(58)) + "…"
    }
}
