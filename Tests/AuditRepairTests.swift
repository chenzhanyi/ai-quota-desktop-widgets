import Foundation

private final class TrafficFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let body: String
        var status = 200
        var headers: [String: String] = [:]
        switch url.host {
        case "api.anthropic.com":
            precondition(url.path == "/api/oauth/usage")
            precondition(request.cachePolicy == .reloadIgnoringLocalCacheData)
            status = 429
            headers["Retry-After"] = "120"
            body = "{}"
        case "api.deepseek.com":
            body = #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"100","topped_up_balance":"90","granted_balance":"10"},{"currency":"CNY","total_balance":"4.83","topped_up_balance":"4.83","granted_balance":"0"}]}"#
        case "zero.billionconnect.com":
            body = #"{"tradeCode":1000,"tradeData":{"packageInfoList":[{"usageDetailList":[{"usage":"0MB"}]}]}}"#
        case "partial.billionconnect.com":
            body = #"{"tradeCode":1000,"tradeData":{"packageInfoList":[{"usageDetailList":[{"usage":"3GB"},{}]}]}}"#
        case "empty.billionconnect.com": body = #"{"tradeCode":1000,"tradeData":{}}"#
        default: body = "<script>used 99 GB</script><p>方案 50 GB</p><b>已用流量</b> 2&nbsp;GB"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Lets tests deliver results on either side of a configuration or network change.
private actor ProbeGate<Result: Sendable> {
    private var waiting: CheckedContinuation<Result, Never>?
    private var arrivals = 0

    func probe() async -> Result {
        precondition(waiting == nil, "Duplicate in-flight request")
        arrivals += 1
        return await withCheckedContinuation { waiting = $0 }
    }
    func wait(for count: Int) async {
        let deadline = Date().addingTimeInterval(10)
        while arrivals < count && Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        precondition(arrivals == count && waiting != nil, "Probe did not arrive")
    }
    func finish(_ result: Result) {
        let continuation = waiting
        waiting = nil
        continuation?.resume(returning: result)
    }
}

private extension ProbeGate where Result == ClaudeReadyProbeInput {
    func finish(_ ip: String) {
        finish(ClaudeReadyProbeInput(egressIP: ip, countryCode: "US"))
    }
}

enum AuditRepairTests {
    @MainActor static func run(in tmp: URL) async throws {
        try ledgers(in: tmp)
        try logs(in: tmp)
        try ranges(in: tmp)
        await httpResponses()
        try await claudeRefresh(in: tmp.appendingPathComponent("claude-quota"))
        try await claudeDesktopFirst(in: tmp.appendingPathComponent("desktop-first"))
        try await quotaAccess(in: tmp.appendingPathComponent("quota-access"))
        try await claudeCadence(in: tmp.appendingPathComponent("claude-cadence"))
        try await refreshes(in: tmp)
    }

    private static func ledgers(in tmp: URL) throws {
        let file = tmp.appendingPathComponent("legacy.json")
        let now = Date()
        let day = Formatters.dayKeyFormatter.string(from: now)
        let old = #"{"accounts":{"abc":{"currency":"CNY","lastBalance":40,"peakBalance":50,"dailySpend":{"DAY":10},"dailyClosing":{"DAY":40}}}}"#
        try Data(old.replacingOccurrences(of: "DAY", with: day).utf8).write(to: file)
        func record(_ pairs: [(String, Double)]) throws -> [DeepSeekWallet] {
            try DeepSeekService(ledgerURL: file).recordBalances(pairs.map { DeepSeekWallet(currency: $0.0, total: $0.1) },
                accountId: "abc", manualReference: nil, lowBalanceAlert: 10, now: now)
        }
        let first = try record([("USD", 100), ("CNY", 35)])
        precondition(first.map(\.today) == [0, 15])
        let dollars = try record([("USD", 97)])
        precondition(dollars[0].days30 == 3)
        let both = try record([("CNY", 34), ("USD", 96)])
        precondition(both.map(\.days7) == [16, 4] && both[0].series30d.last?.closingBalance == 34)
        DeepSeekService(ledgerURL: file).resetBalanceBaseline(for: "abc")
        let reset = try record([("CNY", 1), ("USD", 0)])
        precondition(reset.map(\.today) == [16, 4])
        let corrupt = Data("broken ledger".utf8)
        try corrupt.write(to: file)
        do { _ = try record([("CNY", 2)]); preconditionFailure("Unreadable ledger was overwritten") }
        catch { let retained = try Data(contentsOf: file); precondition(retained == corrupt) }
        var balance = DeepSeekSnapshot(isConfigured: true, errorMessage: "offline")
        precondition(!balance.hasBalanceReading && !balance.isDanger)
        balance.updatedAt = now
        precondition(balance.hasBalanceReading && balance.isDanger)
    }

    private static func logs(in tmp: URL) throws {
        let fm = FileManager.default
        func fixture(_ relative: String, _ body: String) throws -> URL {
            let file = tmp.appendingPathComponent(relative)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: file)
            return file
        }
        func append(_ line: String, to file: URL) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        }
        let check = try fixture("checkpoint", "{\"n\":1}\n{\"n\":2}")
        var cache = IncrementalJSONLog<[Int]>()
        var reads = 0
        func read() -> [Int]? {
            cache.read(check.path, initial: []) { state, row, _ in state.append(row["n"] as! Int); reads += 1 }
        }
        precondition(read() == [1, 2] && reads == 2)
        precondition(read() == [1, 2] && reads == 2)
        try append("\n{\"n\":", to: check)
        precondition(read() == [1, 2] && reads == 3)
        try append("3}\n", to: check)
        precondition(read() == [1, 2, 3] && reads == 4)
        try Data("{\"n\":9}\n".utf8).write(to: check)
        precondition(read() == [9])
        let attrs = try fm.attributesOfItem(atPath: check.path)
        try Data("{\"n\":7}\n".utf8).write(to: check, options: .atomic)
        try fm.setAttributes([.modificationDate: attrs[.modificationDate]!], ofItemAtPath: check.path)
        precondition(read() == [7])

        let codex = try fixture(".codex/sessions/live.jsonl", """
        {"type":"session_meta","payload":{"id":"shared","cwd":"/tmp/project"}}
        {"type":"turn_context","payload":{"model":"codex-fixture"}}
        {"type":"event_msg","timestamp":"2026-01-01T12:00:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10,"cached_input_tokens":4,"output_tokens":5,"total_tokens":15}},"rate_limits":{"primary":{"used_percent":23,"window_minutes":300}}}}
        """)
        let claude = try fixture(".claude/projects/project/session.jsonl", """
        {"type":"user","sessionId":"c","message":{"content":"First title"}}
        {"sessionId":"c","timestamp":"2026-01-01T12:00:00Z","requestId":"s","message":{"model":"claude-fixture","usage":{"output_tokens":1}}}
        """)
        let ag = try fixture(".gemini/antigravity/brain/a/.system_generated/logs/transcript.jsonl", """
        {"type":"USER_INPUT","content":"A question"}
        {"type":"PLANNER_RESPONSE","created_at":"2026-01-01T12:00:00Z","input_tokens":5}
        """)
        let scanner = LocalLogScanner(home: tmp)
        let one = scanner.scanAll(includeClaude: true)
        precondition(one.events.count == 3 && one.sessions.count == 3 && one.codexLocalQuota?.windows.first?.usedPercent == 23)
        try append("\n" + #"{"type":"event_msg","timestamp":"2026-01-02T12:00:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":20,"cached_input_tokens":10,"output_tokens":10,"total_tokens":30}}}}"#, to: codex)
        try append("\n" + #"{"sessionId":"c","timestamp":"2026-01-02T12:00:00Z","requestId":"s","message":{"model":"claude-fixture","usage":{"output_tokens":19}}}"#, to: claude)
        try append("\n" + #"{"type":"PLANNER_RESPONSE","created_at":"2026-01-02T12:00:00Z","input_tokens":7}"#, to: ag)
        let two = scanner.scanAll(includeClaude: true)
        precondition(two.events.count == 5)
        let delta = two.events.last { $0.provider == .codex }
        precondition(delta?.inputTokens == 4 && delta?.cacheReadTokens == 6 && delta?.outputTokens == 5 && delta?.model == "codex-fixture")
        precondition(two.sessions.first { $0.provider == .claude }?.title == "First title" && two.events.first { $0.provider == .claude }?.outputTokens == 19)
        precondition(two.sessions.first { $0.provider == .antigravity }?.inputTokens == 12)
        let archive = tmp.appendingPathComponent(".codex/archived_sessions/backup.jsonl")
        try fm.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: codex, to: archive)
        precondition(scanner.scanAll(includeClaude: false).events.count == 4)
        let original = try String(contentsOf: archive, encoding: .utf8)
        try Data(original.replacingOccurrences(of: "codex-fixture", with: "older-model").utf8).write(to: archive, options: .atomic)
        precondition(scanner.scanAll(includeClaude: false).events.last { $0.provider == .codex }?.model == "codex-fixture")
        try Data(original.utf8).write(to: archive, options: .atomic)
        try fm.removeItem(at: codex)
        let moved = scanner.scanAll(includeClaude: true)
        precondition(moved.events == two.events && moved.codexLocalQuota == two.codexLocalQuota)
        precondition(!scanner.scanClaudeOnly(shouldContinue: { false }).completed)
        precondition(scanner.scanAll(includeClaude: false).events.allSatisfy { $0.provider != .claude })
        precondition(scanner.scanClaudeOnly().events.count == 1)
        _ = try fixture(".claude/projects/project/subagent.jsonl", #"{"sessionId":"c","timestamp":"2026-01-03T12:00:00Z","requestId":"sub","message":{"model":"second-model","usage":{"output_tokens":31}}}"#)
        let merged = scanner.scanClaudeOnly()
        precondition(merged.sessions.count == 1 && merged.sessions[0].primaryModel == "second-model")
        precondition(merged.sessions[0].outputTokens == 50 && merged.sessions[0].messageCount == 2)
    }

    private static func ranges(in tmp: URL) throws {
        let dir = tmp.appendingPathComponent(".dsh/sessions/workspace/day")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let log = """
        {"type":"session","id":"d","createdAt":100000}
        {"type":"assistant/attempt","seq":1,"time":86399000,"data":{"turn":1,"step":0,"usage":{"inputTokens":7,"cacheReadTokens":5}}}
        {"type":"assistant/attempt","seq":2,"time":86399500,"data":{"turn":2,"step":0,"usage":{"inputTokens":3}}}
        {"type":"assistant/message","seq":3,"time":86401000,"data":{"turn":1,"step":0}}
        """
        try Data(log.utf8).write(to: dir.appendingPathComponent("session.v4.jsonl"))
        let source = DeepSeekHarnessScanner(home: tmp.appendingPathComponent(".dsh")).scan()
        precondition(source.sessions.first?.messageCount == 1 && source.events.count == 3)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let legacyISO = ISO8601DateFormatter()
        legacyISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for stamp in ["2026-03-08T13:00:00.123Z", "2026-03-08T13:00:00.123999+08:00", "2026-03-08T13:00:00.9999999+0800"] {
            precondition(Formatters.parseISO(stamp) == legacyISO.date(from: stamp))
        }
        let midnight = Date(timeIntervalSince1970: 86400), end = midnight.addingTimeInterval(86400)
        let index = UsageAnalytics(events: source.events, sessions: source.sessions, now: end, calendar: calendar)
        let early = index.report(since: midnight.addingTimeInterval(-86400), until: midnight)
        let late = index.report(since: midnight, until: end)
        precondition(early.sessions.first?.messageCount == 0 && early.tokens(for: .deepseek, includeCacheRead: true) == 15)
        precondition(early.tokens(for: .deepseek, includeCacheRead: false) == 10 && late.sessions.first?.messageCount == 1)
        precondition(late.tokens(for: .deepseek, includeCacheRead: true) == 0)
        precondition(index.yearHeatmap(includeCacheRead: true)["1970-01-01"] == 15)
        let boundary = midnight.addingTimeInterval(86399)
        let rolling = index.report(since: SummaryTimeRange.hours24.cutoff(at: boundary, calendar: calendar), until: boundary)
        precondition(rolling.tokens(for: .deepseek, includeCacheRead: true) == 15 && index.nextRollingChange(after: boundary) == boundary)
        let advanced = boundary.addingTimeInterval(0.25)
        precondition(index.report(since: advanced.addingTimeInterval(-86400), until: advanced).tokens(for: .deepseek, includeCacheRead: true) == 3)
        let unchanged = UsageAnalytics.updated(from: index, events: source.events, sessions: source.sessions, now: end, calendar: calendar)
        precondition(unchanged === index)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let shifted = UsageAnalytics.updated(from: index, events: source.events, sessions: source.sessions, now: end, calendar: calendar)
        precondition(shifted !== index && shifted.yearHeatmap(includeCacheRead: true)["1970-01-02"] == nil)
        let dst = Formatters.parseISO("2026-03-09T07:00:00Z")!
        let weekStart = SummaryTimeRange.days7.cutoff(at: dst, calendar: calendar)
        precondition(dst.timeIntervalSince(weekStart) == (6 * 24 - 1) * 3600)
    }

    private static func httpResponses() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TrafficFixture.self]
        let balance = DeepSeekService(ephemeral: true, configuration: config, readKey: { _, _ in "fixture" })
        let account = DeepSeekAccountConfig(name: "Test", maskedKey: "fixture")
        let missing = DeepSeekService(ephemeral: true, configuration: config, readKey: { _, _ in nil })
        let rejected = await missing.fetchBalance(account: account)
        precondition(rejected.credentialRejected == true && !rejected.hasBalanceReading)
        let result = await balance.fetchBalance(account: account)
        precondition(result.hasBalanceReading && result.currency == "CNY" && result.totalBalance == 4.83)
        precondition(result.otherWallets?.first?.currency == "USD" && result.otherWallets?.first?.total == 100)
        let fetcher = TrafficFetcher(configuration: config)
        func fetch(_ host: String) async -> TrafficSnapshot {
            await fetcher.fetch(config: .init(name: "", url: "https://\(host)/usage?token=fixture"))
        }
        let html = await fetch("example.invalid")
        precondition(html.updatedAt != nil && html.totalUsedGB == 2)
        precondition(TrafficFetcher.usedDataInHTML("Data allowance: 50 GB") == nil)
        precondition(TrafficFetcher.usedDataInHTML("Plan 50 GB Used: —") == nil)
        precondition(TrafficFetcher.usedDataInHTML("2 GB used of 50 GB") == 2)
        for host in ["empty.billionconnect.com", "partial.billionconnect.com"] {
            let result = await fetch(host)
            precondition(result.updatedAt == nil && result.errorMessage != nil)
        }
        let insecure = await fetcher.fetch(config: .init(name: "", url: "http://zero.billionconnect.com/usage?token=fixture"))
        precondition(insecure.updatedAt == nil && insecure.errorMessage?.contains("HTTPS") == true)
        let zero = await fetch("zero.billionconnect.com")
        precondition(zero.updatedAt != nil && zero.totalUsedGB == 0)
    }

    @MainActor private static func claudeRefresh(in home: URL) async throws {
        let desktop = home.appendingPathComponent("Library/Application Support/Claude")
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let profile = home.appendingPathComponent(".claude.json")
        try Data(#"{"oauthAccount":{"organizationUuid":"org-a"}}"#.utf8).write(to: profile)
        try Data(#"{"lastActiveOrgUuid":"ORG-A"}"#.utf8).write(to: desktop.appendingPathComponent("config.json"))
        let history = #"{"samples":[{"org":"org-A","t":1700000000000,"u":{"fh":0,"sd":100}}]}"#
        try Data(history.utf8).write(to: desktop.appendingPathComponent("plan-usage-history.json"))
        let scanner = LocalLogScanner(home: home)
        precondition(scanner.claudeQuotaContext(includeCode: false, shouldContinue: { true }).codeOrgId == nil)
        let gate = ProbeGate<QuotaFetchResult>()
        let state = AppState(ephemeralShotMode: true, scanner: scanner, claudeRunning: { true },
                             requestClaude: { interactive, check in
                                 precondition(interactive && check())
                                 return await gate.probe()
                             })
        state.settings.allowOfficialQuotaFetch = true
        let request = Task { await state.refreshWidget(for: .claude) }
        await gate.wait(for: 1)
        precondition(state.isRefreshingClaudeQuota && !state.isRefreshing)
        precondition(state.claudeCardQuota.windows.last?.usedPercent == 100)
        // The API may omit the organization and report an explicit zero right after rollover.
        let stamp = "2026-12-20T04:00:00.000000+00:00"
        let boundary = Formatters.parseISO(stamp)!
        let json: [String: Any] = ["five_hour": ["utilization": 0, "resets_at": NSNull()],
                                   "seven_day": ["utilization": 0, "resets_at": stamp]]
        await gate.finish(QuotaFetcher.parseClaudeUsage(json, planLabel: "Team"))
        await request.value
        let fresh = state.claudeCardQuota
        precondition(!state.isRefreshingClaudeQuota && state.claudeLastCheckedAt != nil && state.lastRefreshAt == nil)
        precondition(state.claudeQuota.windows.last?.usedPercent == 100 && fresh.windows.map(\.usedPercent) == [0, 0])
        precondition(fresh.organizationId == nil && !state.claudeShowsSeparateCLI)
        precondition(fresh.nextWeeklyReset(after: boundary.addingTimeInterval(-1)) == boundary)
        precondition(fresh.nextWeeklyReset(after: boundary) == nil && fresh.windows[1].isExpired(at: boundary))
        for invalid in [NSNull(), false, -1] as [Any] {
            let parsed = QuotaFetcher.parseClaudeUsage(["seven_day": ["utilization": invalid]], planLabel: nil)
            guard case .unavailable = parsed else { preconditionFailure("Invalid quota interpreted as zero") }
        }
        state.applyClaudeQuotaResult(.unavailable("offline"), activeOrgId: "ORG-A", codeOrgId: "org-a")
        precondition(state.claudeQuotaError == "offline" && state.claudeCardQuota.isStale)
        precondition(state.claudeCardQuota.windows == fresh.windows)
        let other = QuotaFetcher.parseClaudeUsage(json, planLabel: nil, organizationHeader: "org-B")
        state.applyClaudeQuotaResult(other, activeOrgId: "ORG-A", codeOrgId: "org-a")
        precondition(state.claudeCardQuota == state.claudeQuota && state.claudeShowsSeparateCLI)
        state.applyClaudeQuotaResult(.authExpired("login"), activeOrgId: "ORG-A", codeOrgId: "org-a")
        precondition(state.claudeQuotaError == "login" && state.claudeOfficialQuota == nil)
        state.applyClaudeQuotaResult(.success(fresh), activeOrgId: "ORG-A")
        state.applyClaudeQuotaResult(.unavailable("offline"), activeOrgId: "ORG-C")
        precondition(state.claudeCardQuota.windows.isEmpty && state.claudeOfficialQuota == nil)

        let switching = Task { await state.refreshWidget(for: .claude) }
        await gate.wait(for: 2)
        try Data(#"{"oauthAccount":{"organizationUuid":"org-B"}}"#.utf8).write(to: profile)
        await gate.finish(.success(fresh))
        await switching.value
        precondition(state.claudeOfficialQuota == nil && state.claudeQuotaError != nil)

        let cancelling = Task { await state.refreshWidget(for: .claude) }
        await gate.wait(for: 3)
        state.settings.allowOfficialQuotaFetch = false
        state.invalidateClaudeWork()
        await gate.finish(other)
        await cancelling.value
        await state.refreshWidget(for: .claude)
        precondition(state.claudeOfficialQuota == nil && !state.isRefreshingClaudeQuota && state.claudeQuotaError == nil)
        precondition(state.claudeCardQuota.windows.last?.usedPercent == 100 && state.claudeLastCheckedAt != nil)

        let closed = AppState(ephemeralShotMode: true, scanner: scanner, claudeRunning: { false },
                              requestClaude: { _, _ in preconditionFailure("Queried quota while Desktop was closed") })
        closed.settings.allowOfficialQuotaFetch = true
        await closed.refreshWidget(for: .claude)
        precondition(closed.claudeLastCheckedAt == nil && closed.claudeCardQuota.windows.isEmpty)
    }

    @MainActor private static func claudeDesktopFirst(in home: URL) async throws {
        let desktop = home.appendingPathComponent("Library/Application Support/Claude")
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let config = desktop.appendingPathComponent("config.json")
        let history = desktop.appendingPathComponent("plan-usage-history.json")
        try Data(#"{"lastActiveOrgUuid":"A"}"#.utf8).write(to: config)
        let scanner = LocalLogScanner(home: home)
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        func record(age: Int, usage: String = #"{"fh":0,"sd":100}"#) throws -> Data {
            let t = Int(now.timeIntervalSince1970 - Double(age)) * 1000
            let raw = """
            {"samples":[{"org":"a","t":\(t),"u":\(usage)},
                        {"org":"b","t":\(t+500),"u":{"fh":10,"sd":12}},
                        {"org":"a","t":\(t-1000),"u":{"fh":30,"sd":88}}]}
            """
            let data = Data(raw.utf8)
            try data.write(to: history, options: .atomic)
            return data
        }
        let freshData = try record(age: 60)
        func parse(_ data: Data, _ org: String? = "A", at date: Date = now) -> ProviderQuotaSnapshot? {
            LocalLogScanner.parseClaudeDesktopUsageHistory(data: data, activeOrg: org, now: date)
        }
        precondition(parse(freshData, nil) == nil && parse(freshData, " ") == nil)
        for t in ["null", "0", "true", "9999999999999"] {
            precondition(parse(Data(#"{"samples":[{"org":"a","t":\#(t),"u":{"fh":0,"sd":0}}]}"#.utf8)) == nil)
        }
        let expiry = now.addingTimeInterval(1140)
        precondition(parse(freshData, at: expiry.addingTimeInterval(-1))?.coversClaudeUsage(at: now) == true)
        precondition(parse(freshData, at: expiry)?.isStale == true)

        let manual = AtomicUInt64(0)
        let local = AppState(ephemeralShotMode: true, scanner: scanner, claudeRunning: { true },
                             requestClaude: { interactive, check in
            precondition(interactive && check(), "Fresh Desktop must skip background OAuth")
            manual.increment()
            return .rateLimited("limited", retryAfter: now.addingTimeInterval(600))
        })
        local.settings.allowOfficialQuotaFetch = true
        await local.refreshClaudeOnly()
        await local.refreshClaudeOnly()
        precondition(manual.get() == 0 && local.claudeCardQuota.windows.map(\.usedPercent) == [0, 100])
        precondition(local.nextClaudeRefresh(at: now) == expiry)
        await local.refreshWidget(for: .claude)
        precondition(manual.get() == 1 && local.claudeRetryAt != nil)
        precondition(local.claudeCardNotice == nil && local.claudeSyncNotice != nil)
        precondition(local.nextClaudeRefresh(at: now) == local.claudeRetryAt)
        await local.refreshWidget(for: .claude)
        _ = try record(age: 1300)
        await local.refreshClaudeOnly()
        await local.refreshWidget(for: .claude)
        precondition(manual.get() == 1 && local.claudeDesktopOutdated && local.claudeCardNotice != nil)

        let background = AtomicUInt64(0)
        func automatic() -> AppState {
            let state = AppState(ephemeralShotMode: true, scanner: scanner, claudeRunning: { true },
                                 requestClaude: { interactive, check in
                precondition(!interactive && check())
                background.increment()
                return .unavailable("offline")
            })
            state.settings.allowOfficialQuotaFetch = true
            return state
        }
        await automatic().refreshClaudeOnly()
        precondition(background.get() == 1, "Old Desktop should fall back to Claude Code")
        for partial in [#"{"fh":0}"#, #"{"fh":false,"sd":7}"#, #"{"fh":101,"sd":7}"#] {
            _ = try record(age: 10, usage: partial)
            let state = automatic()
            await state.refreshClaudeOnly()
            precondition(state.claudeCardQuota.windows.count == 1)
        }
        precondition(background.get() == 4, "Missing or invalid windows must not suppress the fallback")

        // A pre-reset sample can be just seconds old. Only a verified reset for this org applies.
        let boundary = now.addingTimeInterval(-10)
        _ = try record(age: 12)
        for source in ["other", "a"] {
            let state = automatic()
            await state.refreshClaudeOnly()
            let window = QuotaWindow(label: "每週限額", usedPercent: 100, windowMinutes: 10080, resetsAt: boundary)
            let official = ProviderQuotaSnapshot(provider: .claude, organizationId: source, windows: [window],
                                                  updatedAt: now.addingTimeInterval(-60))
            state.applyClaudeQuotaResult(.success(official), activeOrgId: "A")
            let next = state.nextClaudeRefresh(at: boundary.addingTimeInterval(-1))
            precondition((next == boundary.addingTimeInterval(2)) == (source == "a"))
            await state.refreshClaudeOnly()
            precondition(state.claudeDesktopOutdated == (source == "a"))
        }
        precondition(background.get() == 5, "Only a matching weekly reset invalidates fresh history")
        _ = try record(age: 2, usage: #"{"fh":0,"sd":0}"#)
        let state = automatic()
        await state.refreshClaudeOnly()
        precondition(state.claudeCardQuota.windows.map(\.usedPercent) == [0, 0] && background.get() == 5)
        try FileManager.default.removeItem(at: config)
        await state.refreshClaudeOnly()
        precondition(state.claudeQuota.windows.isEmpty && background.get() == 6)
    }

    @MainActor private static func quotaAccess(in home: URL) async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        precondition(ClaudeQuotaBackoff.retryDate(" 60 ", now: now) == now.addingTimeInterval(60))
        precondition(ClaudeQuotaBackoff.retryDate("Tue, 14 Nov 2023 22:13:20 GMT") == now)
        precondition(ClaudeQuotaBackoff.retryDate("broken") == nil)
        let first = ClaudeQuotaBackoff.next(after: nil, retryAfter: nil, now: now)
        let next = ClaudeQuotaBackoff.next(after: first, retryAfter: nil, now: first.until)
        precondition(first.until.timeIntervalSince(now) == 300 && next.until.timeIntervalSince(first.until) == 600)
        let later = now.addingTimeInterval(7200)
        precondition(ClaudeQuotaBackoff.next(after: next, retryAfter: later, now: next.until).until == later)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TrafficFixture.self]
        let fetcher = QuotaFetcher(configuration: config) { interactive in
            guard interactive else { throw QuotaKeychain.ReadError.needsPermission }
            return Data(#"{"accessToken":"fixture"}"#.utf8)
        }
        let balance = DeepSeekService(ephemeral: true, configuration: config) { _, interactive in
            guard interactive else { throw QuotaKeychain.ReadError.needsPermission }
            return "fixture"
        }
        let directory = home.appendingPathComponent("Library/Application Support/Claude")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"lastActiveOrgUuid":"a"}"#.utf8).write(to: directory.appendingPathComponent("config.json"))
        let history = directory.appendingPathComponent("plan-usage-history.json")
        func record(_ weekly: Int) throws {
            let text = #"{"samples":[{"org":"a","t":1700000000000,"u":{"fh":9,"sd":\#(weekly)}}]}"#
            try Data(text.utf8).write(to: history, options: .atomic)
        }
        try record(100)
        let suite = "test-quota-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(ephemeralShotMode: true, scanner: LocalLogScanner(home: home),
                             claudeRunning: { true }, requestClaude: { interactive, check in
                                 await fetcher.fetchClaudeQuota(interactive: interactive, shouldContinue: check)
                             }, retryDefaults: defaults, deepSeekService: balance)
        state.settings.allowOfficialQuotaFetch = true
        state.settings.deepSeekAccounts = [DeepSeekAccountConfig(name: "Test", maskedKey: "fixture")]
        await state.refreshClaudeOnly()
        await state.refreshDeepSeekOnly()
        precondition(state.claudeQuotaError != nil && state.claudeRetryAt == nil && state.claudeAccessDenied)
        precondition(state.deepSeekSnapshot.needsKeychainAccess == true && !state.deepSeekSnapshot.hasBalanceReading)
        await state.refreshWidget(for: .deepseek)
        precondition(state.deepSeekSnapshot.hasBalanceReading && state.claudeRetryAt == nil && state.lastRefreshAt == nil)
        let start = Date()
        await state.refreshWidget(for: .claude)
        guard let deadline = state.claudeRetryAt else { preconditionFailure("429 must defer further queries") }
        precondition(deadline.timeIntervalSince(start) >= 120 && deadline.timeIntervalSinceNow <= 120)
        precondition(!state.claudeAccessDenied && state.claudeCardQuota.windows.last?.usedPercent == 100)

        let relaunched = AppState(ephemeralShotMode: true, scanner: LocalLogScanner(home: home),
                                  claudeRunning: { true }, requestClaude: { _, _ in
                                      preconditionFailure("Keychain/OAuth must not run in cooldown or Desktop-only mode")
                                  }, retryDefaults: defaults)
        relaunched.settings.allowOfficialQuotaFetch = true
        try record(7)
        await relaunched.refreshWidget(for: .claude)
        precondition(relaunched.claudeRetryAt == deadline && relaunched.claudeCardQuota.windows.last?.usedPercent == 7)
        relaunched.settings.claudeDesktopOnly = true
        relaunched.invalidateClaudeWork()
        try record(11)
        await relaunched.refreshWidget(for: .claude)
        precondition(relaunched.claudeRetryAt == nil && relaunched.claudeCardQuota.windows.last?.usedPercent == 11)
        state.applyClaudeQuotaResult(.success(ProviderQuotaSnapshot(provider: .claude, organizationId: "a")))
        precondition(state.claudeRetryAt == nil && state.claudeSyncNotice == nil)
        await relaunched.refreshWidget(for: .claude)
        precondition(relaunched.claudeOfficialQuota == nil)
    }

    /// Old Desktop history must not turn every timer tick into an OAuth request, a confirmed
    /// weekly reset must survive relaunch, and repeated 429s must escalate.
    @MainActor private static func claudeCadence(in home: URL) async throws {
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let desktop = home.appendingPathComponent("Library/Application Support/Claude")
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let config = desktop.appendingPathComponent("config.json")
        let history = desktop.appendingPathComponent("plan-usage-history.json")
        try Data(#"{"oauthAccount":{"organizationUuid":"a"}}"#.utf8).write(to: home.appendingPathComponent(".claude.json"))
        func record(org: String, age: Int, weekly: Int = 100) throws {
            try Data(#"{"lastActiveOrgUuid":"\#(org)"}"#.utf8).write(to: config, options: .atomic)
            let t = Int(now.timeIntervalSince1970 - Double(age)) * 1000
            let raw = #"{"samples":[{"org":"\#(org)","t":\#(t),"u":{"fh":0,"sd":\#(weekly)}}]}"#
            try Data(raw.utf8).write(to: history, options: .atomic)
        }
        func official(age: TimeInterval, weeklyReset: Date?) -> ProviderQuotaSnapshot {
            ProviderQuotaSnapshot(provider: .claude, organizationId: "a",
                                  windows: [QuotaWindow(label: "5 小時限額", usedPercent: 13, windowMinutes: 300),
                                            QuotaWindow(label: "每週限額", usedPercent: 3, windowMinutes: 10080, resetsAt: weeklyReset)],
                                  updatedAt: now.addingTimeInterval(-age))
        }
        let requests = AtomicUInt64(0)
        func makeState(_ defaults: UserDefaults? = nil) -> AppState {
            let state = AppState(ephemeralShotMode: true, scanner: LocalLogScanner(home: home), claudeRunning: { true },
                                 requestClaude: { interactive, check in
                precondition(!interactive && check())
                requests.increment()
                return .rateLimited("limited", retryAfter: Date().addingTimeInterval(600))
            }, retryDefaults: defaults)
            state.settings.allowOfficialQuotaFetch = true
            return state
        }

        // Desktop is older than 20 minutes (its own sampling paused) but the CLI reading is recent.
        try record(org: "a", age: 1300)
        let nextWeek = now.addingTimeInterval(6 * 86400)
        let recent = makeState()
        recent.applyClaudeQuotaResult(.success(official(age: 60, weeklyReset: nextWeek)), activeOrgId: "a", codeOrgId: "a")
        await recent.refreshClaudeOnly()
        await recent.refreshClaudeOnly()
        precondition(requests.get() == 0, "A recent CLI reading must suppress periodic OAuth")
        precondition(recent.claudeCardQuota.windows.map(\.usedPercent) == [13, 3])

        let expired = makeState()
        expired.applyClaudeQuotaResult(.success(official(age: ProviderQuotaSnapshot.claudeOfficialMaxAge + 1, weeklyReset: nextWeek)),
                                       activeOrgId: "a", codeOrgId: "a")
        await expired.refreshClaudeOnly()
        precondition(requests.get() == 1, "An aged CLI reading must allow one request")

        let rolled = makeState()
        rolled.applyClaudeQuotaResult(.success(official(age: 60, weeklyReset: now.addingTimeInterval(-5))), activeOrgId: "a", codeOrgId: "a")
        await rolled.refreshClaudeOnly()
        precondition(requests.get() == 2, "A window that reset after the CLI reading must be re-read")
        let sample = official(age: 60, weeklyReset: nil)
        precondition(sample.coversClaudeOfficialRequest(at: now))
        var stale = sample
        stale.isStale = true
        precondition(!stale.coversClaudeOfficialRequest(at: now))

        // A reset confirmed before relaunch still marks a pre-reset Desktop sample as old.
        let suite = "test-cadence-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let boundary = now.addingTimeInterval(-10)
        try record(org: "a", age: 12)
        makeState(defaults).applyClaudeQuotaResult(.success(official(age: 600, weeklyReset: boundary)), activeOrgId: "A", codeOrgId: "a")
        let stored = defaults.data(forKey: "ClaudeWeeklyReset.v1").flatMap { String(data: $0, encoding: .utf8) } ?? ""
        precondition(!stored.isEmpty && !stored.contains("\"a\""), "Only a digest of the organization may be stored")
        precondition(stored.contains(AppState.weeklyResetDigest(" A ")))
        let relaunched = makeState(defaults)
        await relaunched.refreshClaudeOnly()
        precondition(relaunched.claudeDesktopOutdated, "A persisted reset must apply after relaunch")
        try record(org: "b", age: 12)
        let otherOrg = makeState(defaults)
        await otherOrg.refreshClaudeOnly()
        precondition(!otherOrg.claudeDesktopOutdated, "A reset for another organization must not apply")

        // Retry-After is honoured once, then repeated 429s escalate.
        let first = ClaudeQuotaBackoff.next(after: nil, retryAfter: now.addingTimeInterval(60), now: now)
        precondition(first.until == now.addingTimeInterval(60) && first.level == 0)
        let second = ClaudeQuotaBackoff.next(after: first, retryAfter: first.until.addingTimeInterval(60), now: first.until)
        precondition(second.level == 1 && second.until == first.until.addingTimeInterval(600))

        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.date(bySettingHour: 11, minute: 59, second: 58, of: now)!
        precondition(Formatters.quotaStamp(today, now: today, calendar: calendar) == Formatters.quotaTime(today))
        let yesterday = today.addingTimeInterval(-86400)
        precondition(Formatters.quotaStamp(yesterday, now: today, calendar: calendar).hasPrefix(Formatters.shortDateFormatter.string(from: yesterday) + " "))
    }

    @MainActor private static func refreshes(in tmp: URL) async throws {
        let offline = AppUpdater(usesReleaseUpdates: false) { _ in nil }
        await offline.performUpdate(repoURL: AppUpdater.defaultRepoURL)
        guard case .failed = offline.phase, !offline.progressLog.isEmpty else { preconditionFailure("Unverified remote update") }
        let unavailable = DeepSeekService(ephemeral: true, readKey: { _, _ in throw QuotaKeychain.ReadError.needsPermission })
        let absent = DeepSeekService(ephemeral: true, readKey: { _, _ in throw QuotaKeychain.ReadError.missing })
        let absentKey = try absent.keyBeforeSaving(UUID())
        precondition(absentKey == nil)
        do { _ = try unavailable.keyBeforeSaving(UUID()); preconditionFailure("A read error must block replacement") }
        catch QuotaKeychain.ReadError.needsPermission {}
        var lookup: CheckedContinuation<RemoteCommitInfo?, Never>?
        let updater = AppUpdater { _ in await withCheckedContinuation { lookup = $0 } }
        let update = Task { await updater.performUpdate(repoURL: "https://github.com/example/old", expectedSHA: "old") }
        while lookup == nil { await Task.yield() }
        updater.invalidateIfRepoChanged("https://github.com/example/new")
        lookup?.resume(returning: RemoteCommitInfo(sha: "changed"))
        await update.value
        precondition(updater.phase == .idle && updater.lastCheckedAt == nil && updater.progressLog.isEmpty)

        let gate = ProbeGate<ClaudeReadyProbeInput>()
        let state = AppState(ephemeralShotMode: true, scanner: LocalLogScanner(home: tmp), readyProbe: { await gate.probe() })
        let errorFile = tmp.appendingPathComponent("update-error.log")
        try Data("swap failed".utf8).write(to: errorFile)
        precondition(state.updater.phase == .idle)
        state.updater.consumeLastSwapError(at: errorFile)
        precondition(state.updater.phase == .failed("swap failed") && !FileManager.default.fileExists(atPath: errorFile.path))

        state.settings.allowOfficialQuotaFetch = true
        let local = ProviderQuotaSnapshot(provider: .claude, organizationId: "desktop", windows: [QuotaWindow(label: "desktop", usedPercent: 12, windowMinutes: 300)])
        state.applyClaudeLocalQuota(local, activeOrgId: "desktop")
        var cli = ProviderQuotaSnapshot(provider: .claude, windows: [QuotaWindow(label: "CLI", usedPercent: 95, windowMinutes: 300)])
        for org in [nil, "other"] as [String?] {
            cli.organizationId = org
            state.applyClaudeQuotaResult(.success(cli), activeOrgId: "desktop")
            precondition(state.claudeCardQuota == local && state.claudeOfficialQuota?.organizationId == org)
        }
        cli.organizationId = "desktop"
        state.applyClaudeQuotaResult(.success(cli), activeOrgId: "desktop")
        precondition(state.claudeCardQuota.windows == cli.windows && state.claudeQuota == local)
        state.settings.allowOfficialQuotaFetch = false
        state.invalidateClaudeWork()
        precondition(state.claudeCardQuota == local && state.claudeOfficialQuota == nil)

        let check = Task { await state.refreshClaudeReadyOnly() }
        await gate.wait(for: 1)
        await state.refreshClaudeReadyOnly(triggeredByNetworkChange: true)
        await state.refreshClaudeReadyOnly(triggeredByNetworkChange: true)
        await gate.finish("192.0.2.1")
        await gate.wait(for: 2)
        precondition(state.claudeReadySnapshot.recentHistory.isEmpty)
        await gate.finish("192.0.2.2")
        await check.value
        precondition(state.claudeReadySnapshot.recentHistory.map(\.ip) == ["192.0.2.2"])

        state.settings.widgets = [WidgetInstance(provider: .claudeReady, size: .small)]
        let refresh = Task { await state.refreshAll() }
        await gate.wait(for: 3)
        await state.refreshAll(fromTimer: true)
        let manual = Task { await state.refreshAll() }
        await Task.yield()
        await gate.finish("192.0.2.3")
        await gate.wait(for: 4)
        precondition(state.isRefreshing && state.lastRefreshAt != nil)
        await state.refreshAll(fromTimer: true)
        await gate.finish("192.0.2.4")
        await manual.value
        await refresh.value
        precondition(!state.isRefreshing)
    }
}
