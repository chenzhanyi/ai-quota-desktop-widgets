import Foundation
import Security

enum QuotaFetchResult: Sendable {
    case success(ProviderQuotaSnapshot)
    case authExpired(String)
    case accessDenied(String)
    case unavailable(String)
    case rateLimited(String, retryAfter: Date?)

    var isAccessDenied: Bool {
        switch self {
        case .authExpired, .accessDenied: return true
        default: return false
        }
    }
}

/// The only persisted state is a retry deadline and backoff level, never account or token data.
struct ClaudeQuotaBackoff: Codable, Equatable, Sendable {
    var until: Date
    var level: Int

    static func retryDate(_ header: String?, now: Date = Date()) -> Date? {
        guard let value = header?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if let seconds = Int(value), seconds >= 0, seconds <= 31_536_000 {
            return now.addingTimeInterval(TimeInterval(seconds))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'"
        return formatter.date(from: value)
    }

    static func next(after previous: Self?, retryAfter: Date?, now: Date = Date()) -> Self {
        let delays: [TimeInterval] = [300, 600, 1200, 1800]
        let level: Int
        if let previous, now.timeIntervalSince(previous.until) < 3600, delays.indices.contains(previous.level) {
            level = min(previous.level + 1, delays.count - 1)
        } else {
            level = 0
        }
        let fallback = now.addingTimeInterval(delays[level])
        // Honour the server's first Retry-After. Repeated 429s still escalate, even if the
        // server keeps sending a short delay.
        let wait = retryAfter.map { level > 0 ? max($0, fallback) : $0 } ?? fallback
        return Self(until: max(now.addingTimeInterval(30), wait), level: level)
    }
}

final class QuotaFetcher: Sendable {
    private static func number(_ value: Any?) -> NSNumber? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n
    }

    private let session: URLSession
    private let claudeKeychainData: @Sendable (Bool) throws -> Data

    init(configuration: URLSessionConfiguration = .ephemeral,
         claudeKeychainData: @escaping @Sendable (Bool) throws -> Data = {
             try QuotaKeychain.read(service: "Claude Code-credentials", interactive: $0)
         }) {
        self.claudeKeychainData = claudeKeychainData
        let cfg = configuration
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Claude Official OAuth Quota (唯讀，僅在使用者同意且 Claude 桌面版執行中才呼叫)

    func fetchClaudeQuota(interactive: Bool = false, shouldContinue: @escaping @Sendable () -> Bool = { true }) async -> QuotaFetchResult {
        guard shouldContinue() else {
            return .unavailable(L("Claude 桌面版已關閉", "Claude 桌面版已关闭", "Claude Desktop closed"))
        }
        let cred: ClaudeKeychainCred
        do {
            let data = try claudeKeychainData(interactive)
            guard let parsed = Self.claudeCredential(data) else { throw QuotaKeychain.ReadError.missing }
            cred = parsed
        } catch QuotaKeychain.ReadError.needsPermission {
            return .accessDenied(L("點 ↻ 授權 Claude Code 鑰匙圈存取", "点 ↻ 授权访问 Claude Code 钥匙串", "Click ↻ to allow Claude Code Keychain access."))
        } catch QuotaKeychain.ReadError.missing {
            return .authExpired(L("尚未登入 Claude Code，可使用 Desktop 紀錄", "尚未登录 Claude Code，可使用 Desktop 记录", "Sign in to Claude Code or use Desktop history."))
        } catch {
            return .accessDenied(L("無法讀取 Claude Code 鑰匙圈項目", "无法读取 Claude Code 钥匙串项目", "Cannot read Claude Code Keychain item."))
        }
        guard shouldContinue() else {
            return .unavailable(L("Claude 桌面版已關閉", "Claude 桌面版已关闭", "Claude Desktop closed"))
        }

        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
            return .unavailable(L("無效的介面位址", "无效的接口地址", "Invalid API URL"))
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.httpMethod = "GET"
        req.setValue("Bearer \(cred.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return .unavailable(L("無法取得回應", "无法获取响应", "No server response"))
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return .authExpired(L("Claude Code 授權失效，請在 Claude Code 重新登入", "Claude Code 授权失效，请在 Claude Code 重新登录", "Claude Code authorization failed. Sign in to Claude Code again."))
            }
            if http.statusCode == 429 {
                let after = ClaudeQuotaBackoff.retryDate(http.value(forHTTPHeaderField: "Retry-After"))
                return .rateLimited(L("Claude Code 查詢受限", "Claude Code 查询受限", "Claude Code rate limit"), retryAfter: after)
            }
            guard (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .unavailable(L("Claude 額度查詢失敗（HTTP \(http.statusCode)）", "Claude 额度查询失败（HTTP \(http.statusCode)）", "Claude quota request failed (HTTP \(http.statusCode))"))
            }

            return Self.parseClaudeUsage(json, planLabel: cred.planLabel,
                                         organizationHeader: http.value(forHTTPHeaderField: "anthropic-organization-id"))
        } catch {
            return .unavailable(L("連線逾時或網路異常", "连接超时或网络异常", "Connection timed out or network error"))
        }
    }

    static func parseClaudeUsage(_ json: [String: Any], planLabel: String?, organizationHeader: String? = nil) -> QuotaFetchResult {
        var windows: [QuotaWindow] = []
        var handledKeys: Set<String> = []
        func addWin(_ key: String, label: String, mins: Int) {
            guard let obj = json[key] as? [String: Any],
                  let util = QuotaWindow.claudeUtilization(obj["utilization"]) else { return }
            handledKeys.insert(key)
            let resets = Formatters.parseISO(obj["resets_at"] as? String)
            let est = Formatters.estimateDepletion(usedPercent: util, windowMinutes: mins, resetsAt: resets)
            windows.append(QuotaWindow(
                label: label,
                usedPercent: util,
                windowMinutes: mins,
                resetsAt: resets,
                depletionEstimate: est
            ))
        }

        addWin("five_hour", label: "5 小時限額", mins: 300)
        addWin("seven_day", label: "每週限額", mins: 10080)
        addWin("seven_day_opus", label: "每週限額 · Opus", mins: 10080)
        addWin("seven_day_sonnet", label: "每週限額 · Sonnet", mins: 10080)

        // 動態支援其他模型每週限額（例如 seven_day_fable 等）
        for key in json.keys.sorted() where key.hasPrefix("seven_day_") && !handledKeys.contains(key) {
            let suffix = String(key.dropFirst("seven_day_".count))
            if suffix == "oauth_apps" { continue }
            let nice = suffix.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
            addWin(key, label: "每週限額 · \(nice)", mins: 10080)
        }

        guard !windows.isEmpty else {
            return .unavailable(L("Claude 暫未回傳額度，請稍後再試", "Claude 暂未返回额度，请稍后再试", "Claude did not return quota data. Try again later."))
        }
        let org = [json["organization_uuid"] as? String, json["organization_id"] as? String, organizationHeader]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let snap = ProviderQuotaSnapshot(
            provider: .claude,
            planLabel: planLabel ?? "Claude",
            organizationId: org,
            windows: windows,
            updatedAt: Date(),
            isStale: false,
            staleReason: nil,
            sourceNote: L("Anthropic 官方 OAuth 用量介面（唯讀）", "Anthropic 官方 OAuth 用量接口（只读）", "Anthropic OAuth Usage API (Read-only)")
        )
        return .success(snap)
    }

    private struct ClaudeKeychainCred {
        var accessToken: String
        var planLabel: String?
    }

    private static func claudeCredential(_ data: Data) -> ClaudeKeychainCred? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let oauth = json["claudeAiOauth"] as? [String: Any],
           let access = oauth["accessToken"] as? String, !access.isEmpty {
            let sub = (oauth["subscriptionType"] as? String) ?? (oauth["rateLimitTier"] as? String)
            let label = Self.prettyClaudePlan(sub)
            return ClaudeKeychainCred(accessToken: access, planLabel: label)
        }
        if let access = json["accessToken"] as? String, !access.isEmpty {
            return ClaudeKeychainCred(accessToken: access, planLabel: nil)
        }
        return nil
    }

    private static func prettyClaudePlan(_ raw: String?) -> String? {
        guard let raw = raw?.lowercased(), !raw.isEmpty else { return nil }
        if raw.contains("max") { return "Max" }
        if raw.contains("team") { return "Team" }
        if raw.contains("enterprise") { return "Enterprise" }
        if raw.contains("pro") { return "Pro" }
        return raw.capitalized
    }

    // MARK: - Codex Official Usage Quota (唯讀，僅在使用者同意時呼叫)

    func fetchCodexQuota() async -> QuotaFetchResult {
        let authPath = "\(NSHomeDirectory())/.codex/auth.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: authPath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = json["tokens"] as? [String: Any],
              let accessToken = tokens["access_token"] as? String, !accessToken.isEmpty else {
            return .accessDenied(L("未找到本機 Codex 登入資訊", "未找到本地 Codex 登录信息", "Local Codex credentials not found"))
        }

        let accountId = tokens["account_id"] as? String
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return .unavailable(L("無效的介面位址", "无效的接口地址", "Invalid API URL"))
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let accountId, !accountId.isEmpty {
            req.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (respData, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return .unavailable(L("無法取得回應", "无法获取响应", "No server response"))
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return .authExpired(L("Codex 登入已過期，暫時顯示本機上次紀錄", "Codex 登录已过期，暂时显示本地上次记录", "Codex session expired. Showing cached local snapshot."))
            }
            guard (200..<300).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
                return .unavailable(L("Codex 官方額度查詢失敗（HTTP \(http.statusCode)）", "Codex 官方额度查询失败（HTTP \(http.statusCode)）", "Codex quota request failed (HTTP \(http.statusCode))"))
            }

            var windows: [QuotaWindow] = []
            let plan = (obj["plan_type"] as? String)?.uppercased()

            if let rl = obj["rate_limit"] as? [String: Any] {
                func parseWin(_ key: String, fallback: String) {
                    guard let w = rl[key] as? [String: Any],
                          let pct = Self.number(w["used_percent"])?.doubleValue else { return }
                    let secs = Self.number(w["limit_window_seconds"])?.intValue ?? 18000
                    let mins = max(1, secs / 60)
                    var resetDate: Date?
                    if let ts = Self.number(w["reset_at"])?.doubleValue {
                        resetDate = Date(timeIntervalSince1970: ts)
                    } else if let after = Self.number(w["reset_after_seconds"])?.doubleValue {
                        resetDate = Date().addingTimeInterval(after)
                    }
                    let label: String
                    if mins >= 10080 { label = "每週限額" }
                    else if mins >= 1440 { label = "\(mins / 1440) 天限額" }
                    else if mins >= 60 { label = "\(mins / 60) 小時限額" }
                    else { label = fallback }
                    let est = Formatters.estimateDepletion(usedPercent: pct, windowMinutes: mins, resetsAt: resetDate)
                    windows.append(QuotaWindow(label: label, usedPercent: pct, windowMinutes: mins, resetsAt: resetDate, depletionEstimate: est))
                }
                parseWin("primary_window", fallback: "5 小時限額")
                parseWin("secondary_window", fallback: "每週限額")
                windows.sort { $0.windowMinutes < $1.windowMinutes }
            }

            guard !windows.isEmpty else {
                return .unavailable(L("官方回傳中沒有額度欄位", "官方返回中没有额度字段", "No quota windows in API response"))
            }

            let snap = ProviderQuotaSnapshot(
                provider: .codex,
                planLabel: plan,
                windows: windows,
                updatedAt: Date(),
                isStale: false,
                staleReason: nil,
                sourceNote: L("OpenAI 官方用量介面（唯讀）", "OpenAI 官方用量接口（只读）", "OpenAI Usage API (Read-only)")
            )
            return .success(snap)
        } catch {
            return .unavailable(L("連線逾時或網路異常", "连接超时或网络异常", "Connection timed out or network error"))
        }
    }

    // MARK: - Antigravity Official CLI Quota (`agy usage --json`)

    static func locateAgyCLI() -> String? {
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "\(home)/.gemini/antigravity/bin/agy",
        ]
        let fm = FileManager.default
        for p in candidates where fm.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    func fetchAntigravityQuota() async -> AntigravityQuotaSnapshot {
        guard let agyPath = Self.locateAgyCLI() else {
            return AntigravityQuotaSnapshot(
                items: [],
                isCliInstalled: false,
                updatedAt: nil,
                isStale: false,
                statusMessage: L("尚未安裝官方 Antigravity CLI（agy）", "尚未安装官方 Antigravity CLI（agy）", "Official Antigravity CLI (agy) not installed")
            )
        }

        return await Task.detached(priority: .utility) {
            // 先呼叫官方 `agy usage --json`
            let jsonOut = Self.runProcess(executable: agyPath, args: ["usage", "--json"], timeoutSec: 12)
            if let text = jsonOut.stdout, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let parsed = Self.parseAntigravityQuotaOutput(text)
                if !parsed.isEmpty {
                    return AntigravityQuotaSnapshot(
                        items: parsed,
                        isCliInstalled: true,
                        updatedAt: Date(),
                        isStale: false,
                        statusMessage: nil,
                        sourceNote: L("官方 Antigravity CLI（agy usage --json）", "官方 Antigravity CLI（agy usage --json）", "Official CLI (agy usage --json)")
                    )
                }
            }

            // 回退呼叫文字格式 `agy usage`
            let plainOut = Self.runProcess(executable: agyPath, args: ["usage"], timeoutSec: 12)
            if let text = plainOut.stdout, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let parsed = Self.parseAntigravityQuotaOutput(text)
                if !parsed.isEmpty {
                    return AntigravityQuotaSnapshot(
                        items: parsed,
                        isCliInstalled: true,
                        updatedAt: Date(),
                        isStale: false,
                        statusMessage: nil,
                        sourceNote: L("官方 Antigravity CLI（agy usage）", "官方 Antigravity CLI（agy usage）", "Official CLI (agy usage)")
                    )
                }
            }

            let errHint = (jsonOut.stderr ?? plainOut.stderr ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return AntigravityQuotaSnapshot(
                items: [],
                isCliInstalled: true,
                updatedAt: nil,
                isStale: true,
                statusMessage: errHint.isEmpty ? L("請先在終端機執行 agy 完成登入以查詢額度", "请先在终端执行 agy 完成登录以查询额度", "Run agy in Terminal to sign in and enable quotas") : String(errHint.prefix(90))
            )
        }.value
    }

    private static func runProcess(executable: String, args: [String], timeoutSec: Double) -> (stdout: String?, stderr: String?, status: Int32) {
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        let extra = (env["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        env["PATH"] = (["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin"] + extra).joined(separator: ":")

        let res = SubprocessRunner.run(
            executable: executable,
            args: args,
            environment: env,
            timeout: timeoutSec,
            captureStderr: true
        )
        if res.timedOut {
            return (nil, L("查詢逾時", "查询超时", "Timed out"), -1)
        }
        return (res.stdout, res.stderr, res.status)
    }

    /// 彈性解析 `agy usage --json` 或 `agy usage` 文字輸出，抽取 Gemini 與 Claude/GPT 的每週與 5 小時剩餘額度
    static func parseAntigravityQuotaOutput(_ raw: String) -> [AntigravityQuotaItem] {
        var found: [String: AntigravityQuotaItem] = [:]

        func record(group: String, windowKind: String, remainingPct: Double, resetsAt: Date?, resetHint: String?) {
            let clamped = min(100.0, max(0.0, remainingPct))
            let label = (windowKind == "weekly") ? "每週剩餘" : "5 小時剩餘"
            let key = "\(group)::\(windowKind)"
            if found[key] == nil {
                found[key] = AntigravityQuotaItem(
                    group: group,
                    windowKind: windowKind,
                    label: label,
                    remainingPercent: clamped,
                    resetsAt: resetsAt,
                    resetHint: resetHint
                )
            }
        }

        func detectGroup(_ text: String) -> String? {
            let low = text.lowercased()
            if low.contains("claude") || low.contains("gpt") || low.contains("third") || low.contains("partner") || low.contains("openai") {
                return "Claude & GPT"
            }
            if low.contains("gemini") || low.contains("flash") || low.contains("pro") || low.contains("neon") || low.contains("carbon") || low.contains("hydrogen") {
                return "Gemini"
            }
            return nil
        }

        func detectWindow(_ text: String) -> String? {
            let low = text.lowercased()
            if low.contains("week") || low.contains("7d") || low.contains("7 day") || low.contains("每週") || low.contains("每周") {
                return "weekly"
            }
            if low.contains("5h") || low.contains("5-hour") || low.contains("5 hour") || low.contains("five hour") || low.contains("five_hour") || low.contains("5 小時") || low.contains("5小时") {
                return "five_hour"
            }
            return nil
        }

        func parseFractionOrPercent(_ dict: [String: Any]) -> Double? {
            for k in ["remaining_fraction", "remainingFraction"] {
                if let n = Self.number(dict[k]) {
                    return n.doubleValue * 100.0
                }
                if let s = dict[k] as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)) {
                    return d * 100.0
                }
            }
            for k in ["remaining_percent", "remainingPercent", "remaining_percentage", "remaining", "left_percent", "percent_remaining"] {
                if let n = Self.number(dict[k]) {
                    return n.doubleValue
                }
                if let s = dict[k] as? String {
                    let cleaned = s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
                    if let d = Double(cleaned) { return d }
                }
            }
            for k in ["used_fraction", "usedFraction"] {
                if let n = Self.number(dict[k]) {
                    return max(0, (1.0 - n.doubleValue) * 100.0)
                }
            }
            for k in ["used_percent", "usedPercent", "utilization", "usage_percent"] {
                if let n = Self.number(dict[k]) {
                    return max(0, 100.0 - n.doubleValue)
                }
            }
            return nil
        }

        func walkJSON(_ node: Any, inheritedGroup: String? = nil) {
            if let arr = node as? [Any] {
                for el in arr { walkJSON(el, inheritedGroup: inheritedGroup) }
                return
            }
            guard let dict = node as? [String: Any] else { return }

            // 辨識群組名稱
            var currentGroup = inheritedGroup
            for k in ["group", "model_group", "modelGroup", "category", "pool", "name", "model", "label", "title"] {
                if let s = dict[k] as? String, let g = detectGroup(s) {
                    currentGroup = g
                    break
                }
            }

            // 嘗試作為單筆限額紀錄解析
            var winKind: String?
            for k in ["window", "limit", "window_type", "windowType", "period", "type", "id", "name", "label", "title"] {
                if let s = dict[k] as? String, let w = detectWindow(s) {
                    winKind = w
                    break
                }
            }
            if winKind == nil, let mins = Self.number(dict["window_minutes"])?.intValue ?? Self.number(dict["windowMinutes"])?.intValue {
                winKind = mins >= 1440 ? "weekly" : "five_hour"
            }

            if let g = currentGroup, let w = winKind, let pct = parseFractionOrPercent(dict), pct.isFinite {
                let resetStr = (dict["reset_time"] as? String)
                    ?? (dict["resets_at"] as? String)
                    ?? (dict["resetsAt"] as? String)
                    ?? (dict["reset_at"] as? String)
                    ?? (dict["resetTime"] as? String)
                let resetDate = Formatters.parseISO(resetStr)
                let resetHint = (dict["reset_in"] as? String) ?? (dict["resets_in"] as? String) ?? (dict["refresh_in"] as? String) ?? (dict["reset"] as? String)
                record(group: g, windowKind: w, remainingPct: pct, resetsAt: resetDate, resetHint: resetDate == nil ? resetHint : nil)
            }

            // 優先遍歷結構化節點（command / data / groups / buckets），最後才回退純文字 response
            let orderedKeys = dict.keys.sorted { a, b in
                let aIsText = (a == "response" || a == "output" || a == "text")
                let bIsText = (b == "response" || b == "output" || b == "text")
                if aIsText != bIsText { return !aIsText }
                return a < b
            }
            for k in orderedKeys {
                guard let v = dict[k] else { continue }
                if let s = v as? String, (k == "response" || k == "output" || k == "text" || k == "result"), s.contains("%") {
                    for item in parseAntigravityPlainText(s) {
                        record(group: item.group, windowKind: item.windowKind, remainingPct: item.remainingPercent, resetsAt: item.resetsAt, resetHint: item.resetHint)
                    }
                } else {
                    let nextGroup = detectGroup(k) ?? currentGroup
                    walkJSON(v, inheritedGroup: nextGroup)
                }
            }
        }

        if let data = raw.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) {
            walkJSON(json)
        }

        if found.isEmpty {
            for item in parseAntigravityPlainText(raw) {
                record(group: item.group, windowKind: item.windowKind, remainingPct: item.remainingPercent, resetsAt: item.resetsAt, resetHint: item.resetHint)
            }
        }

        // 依固定順序回傳：Gemini (每週、5 小時) -> Claude & GPT (每週、5 小時)
        let order = [
            "Gemini::weekly",
            "Gemini::five_hour",
            "Claude & GPT::weekly",
            "Claude & GPT::five_hour",
        ]
        var ordered: [AntigravityQuotaItem] = []
        for k in order {
            if let item = found[k] { ordered.append(item) }
        }
        return ordered
    }

    private static func parseAntigravityPlainText(_ text: String) -> [AntigravityQuotaItem] {
        var results: [AntigravityQuotaItem] = []
        var activeGroup: String?
        let pctRegex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*%"#)

        for rawLine in text.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let low = line.lowercased()

            if low.contains("claude") || low.contains("gpt") {
                activeGroup = "Claude & GPT"
            } else if low.contains("gemini") {
                activeGroup = "Gemini"
            }

            let winKind: String?
            if low.contains("week") || low.contains("7d") || low.contains("每週") {
                winKind = "weekly"
            } else if low.contains("5h") || low.contains("5-hour") || low.contains("5 hour") || low.contains("five hour") || low.contains("5 小時") {
                winKind = "five_hour"
            } else {
                winKind = nil
            }

            if let g = activeGroup, let w = winKind,
               let regex = pctRegex,
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r = Range(match.range(at: 1), in: line),
               let pct = Double(line[r]) {
                let remaining = low.contains("used") && !low.contains("remaining") ? max(0, 100.0 - pct) : pct
                let label = (w == "weekly") ? "每週剩餘" : "5 小時剩餘"
                results.append(AntigravityQuotaItem(
                    group: g,
                    windowKind: w,
                    label: label,
                    remainingPercent: min(100, max(0, remaining)),
                    resetsAt: nil,
                    resetHint: nil
                ))
            }
        }
        return results
    }
}
