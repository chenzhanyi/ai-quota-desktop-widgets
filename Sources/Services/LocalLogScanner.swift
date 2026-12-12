import Foundation
import SQLite3

struct LocalScanResult {
    var events: [TokenEventRecord] = []
    var sessions: [SessionRecord] = []
    var claudeLocalQuota: ProviderQuotaSnapshot?
    var claudeActiveOrgId: String?
    var claudeScanCompleted: Bool = false
    var codexLocalQuota: ProviderQuotaSnapshot?
    var grokBotSnapshot: GrokBotSnapshot = GrokBotSnapshot()
}

final class LocalLogScanner {
    private let fm = FileManager.default
    private let home = NSHomeDirectory()
    private let deepSeek = DeepSeekHarnessScanner()
    private let grokBot = GrokBotScanner()

    func scanAll(includeClaude: Bool, shouldContinueClaude: () -> Bool = { true }) -> LocalScanResult {
        var result = LocalScanResult()

        let ag = scanAntigravity()
        result.events.append(contentsOf: ag.events)
        result.sessions.append(contentsOf: ag.sessions)

        if includeClaude && shouldContinueClaude() {
            let cl = scanClaude(shouldContinue: shouldContinueClaude)
            if cl.completed && shouldContinueClaude() {
                result.events.append(contentsOf: cl.events)
                result.sessions.append(contentsOf: cl.sessions)
                result.claudeLocalQuota = cl.localQuota
                result.claudeActiveOrgId = cl.activeOrgId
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

    private func scanAntigravity() -> (events: [TokenEventRecord], sessions: [SessionRecord]) {
        var events: [TokenEventRecord] = []
        var sessions: [SessionRecord] = []

        let brainDir = "\(home)/.gemini/antigravity/brain"
        guard let convDirs = try? fm.contentsOfDirectory(atPath: brainDir) else {
            return (events, sessions)
        }

        let summaryMap = loadAntigravitySummaries()

        for convId in convDirs {
            let transcriptPath = "\(brainDir)/\(convId)/.system_generated/logs/transcript.jsonl"
            guard fm.fileExists(atPath: transcriptPath),
                  let data = try? Data(contentsOf: URL(fileURLWithPath: transcriptPath)),
                  let content = String(data: data, encoding: .utf8) else {
                continue
            }

            var firstUserText = ""
            var startedAt: Date?
            var lastAt: Date?
            var msgCount = 0
            var sumIn: Int64 = 0
            var sumCacheRead: Int64 = 0
            var sumOut: Int64 = 0
            var modelCounts: [String: Int64] = [:]

            for lineSub in content.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let lineData = lineSub.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    continue
                }
                let typeStr = obj["type"] as? String ?? ""
                let ts = Formatters.parseISO(obj["created_at"] as? String)

                if typeStr == "USER_INPUT" && firstUserText.isEmpty {
                    if let c = obj["content"] as? String {
                        firstUserText = Self.trimTitle(c)
                    }
                }

                guard typeStr == "PLANNER_RESPONSE" else { continue }
                let inp = Self.int64Value(obj["input_tokens"])
                let cr = Self.int64Value(obj["cache_read_tokens"])
                let out = Self.int64Value(obj["output_tokens"])
                guard inp > 0 || cr > 0 || out > 0 else { continue }

                let model = (obj["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini"
                let eventDate = ts ?? Self.fileMtime(transcriptPath) ?? Date()

                events.append(TokenEventRecord(
                    provider: .antigravity,
                    sessionId: convId,
                    model: model,
                    timestamp: eventDate,
                    inputTokens: inp,
                    cacheCreationTokens: 0,
                    cacheReadTokens: cr,
                    outputTokens: out
                ))

                if startedAt == nil || eventDate < startedAt! { startedAt = eventDate }
                if lastAt == nil || eventDate > lastAt! { lastAt = eventDate }
                msgCount += 1
                sumIn += inp
                sumCacheRead += cr
                sumOut += out
                modelCounts[model, default: 0] += inp + out + cr
            }

            if msgCount > 0 {
                let meta = summaryMap[convId]
                let title: String
                if let t = meta?.title, !t.isEmpty {
                    title = t
                } else if !firstUserText.isEmpty {
                    title = firstUserText
                } else {
                    title = "Antigravity 對話 \(convId.prefix(8))"
                }
                let primaryModel = modelCounts.max(by: { $0.value < $1.value })?.key ?? "gemini"
                sessions.append(SessionRecord(
                    id: "agy-\(convId)",
                    provider: .antigravity,
                    title: title,
                    workspace: meta?.workspace ?? "",
                    primaryModel: primaryModel,
                    startedAt: startedAt ?? Date(),
                    lastActivityAt: lastAt ?? Date(),
                    messageCount: msgCount,
                    inputTokens: sumIn,
                    cacheCreationTokens: 0,
                    cacheReadTokens: sumCacheRead,
                    outputTokens: sumOut
                ))
            }
        }

        return (events, sessions)
    }

    // MARK: - 2. Claude (~/.claude/projects & ~/Library/Application Support/Claude/plan-usage-history.json)

    func scanClaudeOnly(shouldContinue: () -> Bool = { true }) -> (events: [TokenEventRecord], sessions: [SessionRecord], localQuota: ProviderQuotaSnapshot?, activeOrgId: String?, completed: Bool) {
        scanClaude(shouldContinue: shouldContinue)
    }

    private func scanClaude(shouldContinue: () -> Bool) -> (events: [TokenEventRecord], sessions: [SessionRecord], localQuota: ProviderQuotaSnapshot?, activeOrgId: String?, completed: Bool) {
        guard shouldContinue() else { return ([], [], nil, nil, false) }
        var events: [TokenEventRecord] = []
        var sessionsMap: [String: SessionRecord] = [:]
        var sessionModelTotals: [String: [String: Int64]] = [:]

        let projectsRoot = "\(home)/.claude/projects"
        let jsonlFiles = findFiles(under: projectsRoot, ext: "jsonl")

        for filePath in jsonlFiles {
            guard shouldContinue() else { return ([], [], nil, nil, false) }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
                  let content = String(data: data, encoding: .utf8) else {
                continue
            }

            let fileBase = URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent
            let parentName = URL(fileURLWithPath: filePath).deletingLastPathComponent().lastPathComponent
            let cleanWorkspace = Self.cleanClaudeProjectName(parentName)

            // 每個 streaming requestId / message.id 只保留最後一次（包含完整 output_tokens）
            struct PendingMsg {
                var sessionId: String
                var model: String
                var timestamp: Date
                var inp: Int64
                var cc: Int64
                var cr: Int64
                var out: Int64
            }
            var dedupOrder: [String] = []
            var dedupMap: [String: PendingMsg] = [:]
            var firstUserTitleBySession: [String: String] = [:]
            var lineIdx = 0

            for lineSub in content.split(separator: "\n", omittingEmptySubsequences: true) {
                lineIdx += 1
                guard let lineData = lineSub.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    continue
                }
                let sid = (obj["sessionId"] as? String) ?? fileBase

                if firstUserTitleBySession[sid] == nil,
                   (obj["type"] as? String) == "user",
                   let msg = obj["message"] as? [String: Any] {
                    if let text = msg["content"] as? String {
                        let cleaned = Self.trimTitle(text)
                        if !cleaned.isEmpty { firstUserTitleBySession[sid] = cleaned }
                    } else if let blocks = msg["content"] as? [[String: Any]] {
                        for b in blocks {
                            if let t = b["text"] as? String {
                                let cleaned = Self.trimTitle(t)
                                if !cleaned.isEmpty {
                                    firstUserTitleBySession[sid] = cleaned
                                    break
                                }
                            }
                        }
                    }
                }

                guard let msg = obj["message"] as? [String: Any],
                      let usage = msg["usage"] as? [String: Any] else {
                    continue
                }
                let model = (msg["model"] as? String) ?? "claude"
                if model == "<synthetic>" { continue }

                let inp = Self.int64Value(usage["input_tokens"])
                let cc = Self.int64Value(usage["cache_creation_input_tokens"])
                let cr = Self.int64Value(usage["cache_read_input_tokens"])
                let out = Self.int64Value(usage["output_tokens"])
                guard inp > 0 || cc > 0 || cr > 0 || out > 0 else { continue }

                let ts = Formatters.parseISO(obj["timestamp"] as? String) ?? Self.fileMtime(filePath) ?? Date()
                let dedupKey = (obj["requestId"] as? String) ?? (msg["id"] as? String) ?? "\(fileBase)-\(lineIdx)"

                if dedupMap[dedupKey] == nil {
                    dedupOrder.append(dedupKey)
                }
                dedupMap[dedupKey] = PendingMsg(
                    sessionId: sid,
                    model: model,
                    timestamp: ts,
                    inp: inp,
                    cc: cc,
                    cr: cr,
                    out: out
                )
            }

            for key in dedupOrder {
                guard let m = dedupMap[key] else { continue }
                events.append(TokenEventRecord(
                    provider: .claude,
                    sessionId: m.sessionId,
                    model: m.model,
                    timestamp: m.timestamp,
                    inputTokens: m.inp,
                    cacheCreationTokens: m.cc,
                    cacheReadTokens: m.cr,
                    outputTokens: m.out
                ))

                let sidKey = "claude-\(m.sessionId)"
                if var existing = sessionsMap[sidKey] {
                    if m.timestamp < existing.startedAt { existing.startedAt = m.timestamp }
                    if m.timestamp > existing.lastActivityAt { existing.lastActivityAt = m.timestamp }
                    existing.messageCount += 1
                    existing.inputTokens += m.inp
                    existing.cacheCreationTokens += m.cc
                    existing.cacheReadTokens += m.cr
                    existing.outputTokens += m.out
                    if existing.title.hasPrefix("Claude 會話"), let t = firstUserTitleBySession[m.sessionId] {
                        existing.title = t
                    }
                    sessionsMap[sidKey] = existing
                } else {
                    let title = firstUserTitleBySession[m.sessionId] ?? (cleanWorkspace.isEmpty ? "Claude 會話 \(m.sessionId.prefix(8))" : cleanWorkspace)
                    sessionsMap[sidKey] = SessionRecord(
                        id: sidKey,
                        provider: .claude,
                        title: title,
                        workspace: cleanWorkspace,
                        primaryModel: m.model,
                        startedAt: m.timestamp,
                        lastActivityAt: m.timestamp,
                        messageCount: 1,
                        inputTokens: m.inp,
                        cacheCreationTokens: m.cc,
                        cacheReadTokens: m.cr,
                        outputTokens: m.out
                    )
                }
                sessionModelTotals[sidKey, default: [:]][m.model, default: 0] += m.inp + m.cc + m.cr + m.out
            }
        }

        var sessions: [SessionRecord] = []
        for (sidKey, var sess) in sessionsMap {
            if let top = sessionModelTotals[sidKey]?.max(by: { $0.value < $1.value })?.key {
                sess.primaryModel = top
            }
            sessions.append(sess)
        }
        guard shouldContinue() else { return ([], [], nil, nil, false) }
        let (localQuota, activeOrg) = scanClaudeDesktopUsageHistory(shouldContinue: shouldContinue)
        guard shouldContinue() else { return ([], [], nil, nil, false) }
        return (events, sessions, localQuota, activeOrg, true)
    }

    /// 讀取 Claude 桌面版寫在本機的 5 小時 (fh) 與每週 (sd) 額度快照（唯讀，僅在 Claude 桌面版執行時呼叫）
    private func scanClaudeDesktopUsageHistory(shouldContinue: () -> Bool) -> (ProviderQuotaSnapshot?, String?) {
        guard shouldContinue() else { return (nil, nil) }
        let supportDir = "\(home)/Library/Application Support/Claude"
        let histPath = "\(supportDir)/plan-usage-history.json"

        // 優先對應目前啟用的組織 ID（已知組織時嚴格隔離，不回退到其他組織樣本）
        var activeOrg: String?
        let cfgPath = "\(supportDir)/config.json"
        if let cfgData = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)),
           let cfg = try? JSONSerialization.jsonObject(with: cfgData) as? [String: Any],
           let rawOrg = cfg["lastActiveOrgUuid"] as? String, !rawOrg.isEmpty {
            activeOrg = rawOrg
        }

        guard shouldContinue(),
              let data = try? Data(contentsOf: URL(fileURLWithPath: histPath)) else {
            return (nil, activeOrg)
        }
        return (Self.parseClaudeDesktopUsageHistory(data: data, activeOrg: activeOrg), activeOrg)
    }

    /// 嚴格依組織 ID 解析 Claude Desktop plan-usage-history.json（獨立純函式，便於單元測試）
    static func parseClaudeDesktopUsageHistory(data: Data, activeOrg: String?, now: Date = Date()) -> ProviderQuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = root["samples"] as? [[String: Any]],
              !samples.isEmpty else {
            return nil
        }

        let matching: [[String: Any]]
        if let org = activeOrg, !org.isEmpty {
            // 已知目前組織 ID 時嚴格只讀該組織，絕不退回其他組織的舊數值
            matching = samples.filter { ($0["org"] as? String) == org }
            guard !matching.isEmpty else { return nil }
        } else {
            matching = samples
        }

        guard let latest = matching.max(by: { Self.int64Value($0["t"]) < Self.int64Value($1["t"]) }),
              let u = latest["u"] as? [String: Any] else {
            return nil
        }

        let tsMs = Self.int64Value(latest["t"])
        let observedAt = tsMs > 0 ? Date(timeIntervalSince1970: Double(tsMs) / 1000.0) : now
        let resolvedOrg = (latest["org"] as? String) ?? activeOrg

        var windows: [QuotaWindow] = []
        if let fh = (u["fh"] as? NSNumber)?.doubleValue {
            windows.append(QuotaWindow(
                label: "5 小時限額",
                usedPercent: fh,
                windowMinutes: 300,
                resetsAt: nil,
                depletionEstimate: nil
            ))
        }
        if let sd = (u["sd"] as? NSNumber)?.doubleValue {
            windows.append(QuotaWindow(
                label: "每週限額",
                usedPercent: sd,
                windowMinutes: 10080,
                resetsAt: nil,
                depletionEstimate: nil
            ))
        }
        guard !windows.isEmpty else { return nil }

        let ageSec = now.timeIntervalSince(observedAt)
        let isStale = ageSec > 3 * 3600
        let reason = isStale ? L("桌面版紀錄（\(Formatters.relativeTime(observedAt))）", "桌面版记录（\(Formatters.relativeTime(observedAt))）", "Desktop cache (\(Formatters.relativeTime(observedAt)))") : nil

        return ProviderQuotaSnapshot(
            provider: .claude,
            planLabel: "Desktop",
            organizationId: resolvedOrg,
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

    private func scanCodex() -> (events: [TokenEventRecord], sessions: [SessionRecord], localQuota: ProviderQuotaSnapshot?) {
        var events: [TokenEventRecord] = []
        var sessions: [SessionRecord] = []

        var files = findFiles(under: "\(home)/.codex/sessions", ext: "jsonl")
        files.append(contentsOf: findFiles(under: "\(home)/.codex/archived_sessions", ext: "jsonl"))

        var latestQuotaDate: Date = .distantPast
        var latestQuotaSnapshot: ProviderQuotaSnapshot?

        for filePath in files {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
                  let content = String(data: data, encoding: .utf8) else {
                continue
            }

            let fallbackId = URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent
            var sessionId = fallbackId
            var workspace = ""
            var firstUserTitle = ""
            var currentModel = "codex"
            var startedAt: Date?
            var lastAt: Date?
            var msgCount = 0

            // 累積差分追蹤：避免同一 cumulative total_token_usage 被重複紀錄
            var prevCumTotal: Int64 = 0
            var prevCumIn: Int64 = 0
            var prevCumCacheRead: Int64 = 0
            var prevCumCacheWrite: Int64 = 0
            var prevCumOut: Int64 = 0

            var sumNonCachedIn: Int64 = 0
            var sumCacheWrite: Int64 = 0
            var sumCacheRead: Int64 = 0
            var sumOut: Int64 = 0
            var modelTotals: [String: Int64] = [:]

            for lineSub in content.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let lineData = lineSub.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    continue
                }
                let topType = obj["type"] as? String ?? ""
                let ts = Formatters.parseISO(obj["timestamp"] as? String)
                let payload = obj["payload"] as? [String: Any]

                if topType == "session_meta", let p = payload {
                    if let sid = p["id"] as? String, !sid.isEmpty { sessionId = sid }
                    if let cwd = p["cwd"] as? String, !cwd.isEmpty {
                        workspace = (cwd as NSString).lastPathComponent
                    }
                    if let st = Formatters.parseISO(p["timestamp"] as? String) {
                        startedAt = st
                    }
                    continue
                }

                if topType == "turn_context", let p = payload {
                    if let m = p["model"] as? String, !m.isEmpty {
                        currentModel = m
                    }
                    continue
                }

                if topType == "response_item", firstUserTitle.isEmpty, let p = payload,
                   (p["role"] as? String) == "user",
                   let contents = p["content"] as? [[String: Any]] {
                    for item in contents {
                        if let t = item["text"] as? String {
                            let trimmed = Self.trimTitle(t)
                            if !trimmed.isEmpty && !trimmed.hasPrefix("<") && !trimmed.hasPrefix("# AGENTS") {
                                firstUserTitle = trimmed
                                break
                            }
                        }
                    }
                }

                guard topType == "event_msg", let p = payload else { continue }
                let pType = p["type"] as? String ?? ""

                if pType == "user_message", firstUserTitle.isEmpty, let t = p["message"] as? String {
                    let trimmed = Self.trimTitle(t)
                    if !trimmed.isEmpty { firstUserTitle = trimmed }
                }

                guard pType == "token_count" else { continue }
                let eventDate = ts ?? Self.fileMtime(filePath) ?? Date()

                // 解析最新的 rate_limits（本機即時額度快照）
                if let rl = p["rate_limits"] as? [String: Any], eventDate > latestQuotaDate {
                    if let snap = Self.parseCodexRateLimits(rl, observedAt: eventDate) {
                        latestQuotaDate = eventDate
                        latestQuotaSnapshot = snap
                    }
                }

                // 解析 token 增量
                if let info = p["info"] as? [String: Any],
                   let tot = info["total_token_usage"] as? [String: Any] {
                    let cumIn = Self.int64Value(tot["input_tokens"])
                    let cumCR = Self.int64Value(tot["cached_input_tokens"])
                    let cumCW = Self.int64Value(tot["cache_write_input_tokens"])
                    let cumOut = Self.int64Value(tot["output_tokens"])
                    let cumTotal = Self.int64Value(tot["total_tokens"])

                    // 略過完全重複的快照
                    if cumTotal == prevCumTotal && cumIn == prevCumIn && cumOut == prevCumOut {
                        continue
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

                    guard dNonCachedIn > 0 || dCR > 0 || dCW > 0 || dOut > 0 else { continue }

                    events.append(TokenEventRecord(
                        provider: .codex,
                        sessionId: sessionId,
                        model: currentModel,
                        timestamp: eventDate,
                        inputTokens: dNonCachedIn,
                        cacheCreationTokens: dCW,
                        cacheReadTokens: dCR,
                        outputTokens: dOut
                    ))

                    if startedAt == nil || eventDate < startedAt! { startedAt = eventDate }
                    if lastAt == nil || eventDate > lastAt! { lastAt = eventDate }
                    msgCount += 1
                    sumNonCachedIn += dNonCachedIn
                    sumCacheWrite += dCW
                    sumCacheRead += dCR
                    sumOut += dOut
                    modelTotals[currentModel, default: 0] += dNonCachedIn + dCW + dCR + dOut
                }
            }

            if msgCount > 0 {
                let topModel = modelTotals.max(by: { $0.value < $1.value })?.key ?? currentModel
                let title = !firstUserTitle.isEmpty ? firstUserTitle : (workspace.isEmpty ? "Codex 會話 \(sessionId.prefix(8))" : workspace)
                sessions.append(SessionRecord(
                    id: "codex-\(sessionId)",
                    provider: .codex,
                    title: title,
                    workspace: workspace,
                    primaryModel: topModel,
                    startedAt: startedAt ?? Date(),
                    lastActivityAt: lastAt ?? Date(),
                    messageCount: msgCount,
                    inputTokens: sumNonCachedIn,
                    cacheCreationTokens: sumCacheWrite,
                    cacheReadTokens: sumCacheRead,
                    outputTokens: sumOut
                ))
            }
        }

        return (events, sessions, latestQuotaSnapshot)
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

    private static func int64Value(_ any: Any?) -> Int64 {
        if let n = any as? NSNumber { return n.int64Value }
        if let i = any as? Int64 { return i }
        if let i = any as? Int { return Int64(i) }
        if let d = any as? Double { return Int64(d) }
        return 0
    }

    private static func fileMtime(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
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
