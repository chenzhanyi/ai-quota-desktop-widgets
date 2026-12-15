import Foundation

@main
enum RemoteQuotaChecks {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let secret = "PRIVATE_FIXTURE"
        var settings = AppSettings()
        settings.allowOfficialQuotaFetch = true
        settings.claudeDesktopOnly = false
        settings.allowTrafficFetch = true
        settings.includeCacheReads = false
        let account = DeepSeekAccountConfig(name: secret, maskedKey: secret)
        settings.deepSeekAccounts = [account]
        let link = TrafficLinkConfig(name: secret, url: "https://example.org/?key=" + secret)
        settings.trafficLinks = [link]
        let event = TokenEventRecord(provider: .codex, sessionId: secret, model: secret, timestamp: now.addingTimeInterval(-1),
                                     inputTokens: 11, cacheCreationTokens: 2, cacheReadTokens: 9, outputTokens: 3)
        let window = QuotaWindow(label: secret, usedPercent: 25, windowMinutes: 300, resetsAt: now.addingTimeInterval(100),
                                 depletionEstimate: secret)
        let codex = ProviderQuotaSnapshot(provider: .codex, planLabel: secret, organizationId: secret, windows: [window],
                                          updatedAt: now, staleReason: secret, sourceNote: secret)
        var claude = codex
        claude.provider = .claude
        let ag = AntigravityQuotaItem(group: "Gemini", windowKind: "weekly", label: secret, remainingPercent: 78,
                                      resetsAt: nil, resetHint: secret)
        var source = CapsuleRemoteQuota(
            settings: settings, usage: UsageAnalytics(events: [event], now: now), codex: codex, codexVerified: true,
            localCodex: nil, claude: claude, localClaude: .init(provider: .claude), claudeFailed: false, claudeOnline: true,
            antigravity: .init(items: [ag], isCliInstalled: true, updatedAt: now, sourceNote: secret),
            deepSeek: .init(accountID: account.id, accountName: secret, isConfigured: true, totalBalance: 10, updatedAt: now),
            traffic: .init(linkName: secret, url: link.url, isConfigured: true, totalUsedGB: 3, totalLimitGB: 12, updatedAt: now),
            grok: .init(isInstalled: true, isAvailable: true, planName: secret, percentUsed: 33, readAt: now, statusNote: secret))
        source.traffic.details = [
            .init(region: secret, dateLabel: "2027/01/14", usageRaw: secret, usageGB: 1),
            .init(region: secret, dateLabel: "2027/01/15", usageRaw: secret, usageGB: 2)
        ]
        let snapshot = source.snapshot(at: now)
        let payload = try JSONEncoder().encode(RemoteOutboundMessage(kind: "quota", quota: snapshot))
        let text = String(decoding: payload, as: UTF8.self)
        for field in [secret, "example.org", link.id.uuidString, account.id.uuidString] { precondition(!text.contains(field)) }
        let decoded = try JSONDecoder().decode(RemoteOutboundMessage.self, from: payload)
        precondition(decoded.kind == "quota" && decoded.quota == snapshot)
        let cards = snapshot.cards
        precondition(cards.map(\.id) == ["codex", "claude", "antigravity", "deepseek", "esim", "grok", "tokens"])
        precondition(cards.allSatisfy { !$0.rows.isEmpty && $0.updatedAt == snapshot.updatedAt })
        precondition(cards[0].rows[0].label.contains("已用") && cards[0].rows[0].percent == 25)
        precondition(cards[2].rows[0].label.contains("剩餘") && cards[2].rows[0].percent == 78)
        precondition(cards[4].rows[0].percent == 25 && cards[5].rows[0].percent == 33)
        precondition(cards[4].trend == [0, 0, 0, 0, 0, 1, 2])
        precondition(cards[6].trend.count == 7 && cards[6].trend.reduce(0, +) == 16)
        precondition(cards.prefix(3).allSatisfy { $0.stats?.count == 3 })
        precondition(cards.dropFirst(3).allSatisfy { $0.stats == nil && $0.models == nil })
        precondition(cards[0].models?.isEmpty == true)

        func sample(_ model: String, _ tokens: Int64, provider: ProviderKind = .codex, daysAgo: Int = 0) -> TokenEventRecord {
            TokenEventRecord(provider: provider, sessionId: "\(secret)-\(daysAgo)", model: model,
                             timestamp: now.addingTimeInterval(-1 - Double(daysAgo) * 86400),
                             inputTokens: tokens, cacheCreationTokens: 0, cacheReadTokens: 1, outputTokens: 0)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let aliases = [secret, "local", "gpt-5-myname", "claude-opus-4-6-\(secret)", "gpt-5 note",
                       "gpt-5:home", "gpt-5\n", "gemini-3-pro.example", "https://example.org", "o3/abc"]
        let history = aliases.map { sample($0, 10) } + [
            sample("gpt-5.4", 40, daysAgo: 2), sample("gpt-5.3-codex", 30), sample("gpt-6.2-astra", 18),
            sample("o3-mini", 10), sample("gpt-4o", 2), sample("gpt-5", 400, daysAgo: 8),
            sample("claude-sonnet-4-20250514", 25, provider: .claude),
            sample("gemini-3.1-pro-high", 90, provider: .antigravity)
        ]
        source.usage = UsageAnalytics(events: history, now: now, calendar: calendar)
        let detailed = source.snapshot(at: now).cards
        precondition(detailed[0].stats?.map(\.value) == ["200", "160", "2"])
        precondition(detailed[0].models?.map(\.label) == ["gpt-5.4", "gpt-5.3-codex", "gpt-6.2-astra", "o3-mini"])
        precondition(detailed[0].models?.map(\.value) == ["40", "30", "18", "10"])
        precondition(detailed[0].models?.compactMap(\.percent) == [20, 15, 9, 5])
        precondition(detailed[1].models?.first?.label == "claude-sonnet-4-20250514")
        precondition(detailed[2].models?.first?.label == "gemini-3.1-pro-high")
        source.settings.includeCacheReads = true
        let cached = source.snapshot(at: now).cards[0]
        precondition(cached.stats?.first?.value == "215" && cached.models?.first?.value == "41")
        source.settings.includeCacheReads = false
        let expired = source.snapshot(at: now.addingTimeInterval(200)).cards[0]
        precondition(expired.stats == nil && expired.models == nil)

        func denied(_ card: RemoteQuotaCard) -> Bool {
            card.status == "權限不足，請前往 Mac 取得權限" && card.rows.isEmpty && card.updatedAt == nil
                && card.trend.isEmpty && card.badge.isEmpty && card.footnote.isEmpty
                && card.stats == nil && card.models == nil
        }
        // Revocation must hide prior readings even while the Mac cache is warm.
        source.settings.allowOfficialQuotaFetch = false
        source.settings.allowTrafficFetch = false
        source.deepSeek.needsKeychainAccess = true
        let revoked = source.snapshot(at: now).cards
        precondition(revoked.prefix(5).allSatisfy(denied))
        precondition(revoked[5] == cards[5] && denied(revoked[6]))
        var local = window
        local.usedPercent = 17
        source.localCodex = .init(provider: .codex, windows: [local], updatedAt: now)
        source.localClaude = .init(provider: .claude, windows: [local], updatedAt: now)
        source.settings = settings
        source.settings.trafficLinks[0].url += "new"
        source.settings.deepSeekAccounts = [.init(name: secret, maskedKey: secret)]
        source.deepSeek.needsKeychainAccess = false
        source.codexVerified = false
        source.claudeFailed = true
        source.antigravity.statusMessage = secret
        let changed = source.snapshot(at: now).cards
        precondition(changed.prefix(2).allSatisfy { $0.rows.first?.percent == 17 })
        precondition(changed[2...4].allSatisfy(denied))

        source.settings = settings
        source.codexDenied = true
        source.claudeDenied = true
        source.deepSeek.credentialRejected = true
        source.localClaude.isStale = true
        source.antigravity.statusMessage = "Please sign in"
        let rejected = source.snapshot(at: now).cards
        precondition(rejected.prefix(4).allSatisfy(denied) && denied(rejected[6]))

        var allowed = event
        allowed.provider = .antigravity
        allowed.inputTokens = 23
        source.usage = UsageAnalytics(events: [allowed, event], now: now)
        source.antigravity.statusMessage = nil
        let filtered = source.snapshot(at: now).cards[6]
        precondition(filtered.rows.count == 2 && filtered.rows.last?.label == "Antigravity")
        precondition(filtered.rows.last?.percent == 100 && filtered.trend.reduce(0, +) == 28)
        source.antigravity.statusMessage = "Timed out " + secret
        source.deepSeek.credentialRejected = false
        source.deepSeek.errorMessage = "Network error " + secret
        let failures = source.snapshot(at: now).cards
        precondition(failures[2...3].allSatisfy { $0.status == "查詢失敗" && $0.rows.isEmpty && $0.trend.isEmpty })
        source.claudeDenied = false
        source.claudeOnline = false
        source.usage = UsageAnalytics(now: now)
        let empty = source.snapshot(at: now).cards
        precondition(empty[1].status == "Desktop 離線" && empty[1].rows.isEmpty)
        precondition(empty[6].status == "尚無紀錄" && empty[6].trend.isEmpty)
        print("Remote quota checks passed")
    }
}
