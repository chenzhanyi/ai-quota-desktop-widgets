import Foundation

/// Convert the Mac's existing readings to display-only rows. Never encode a provider's
/// snapshot directly: it can contain account names, query URLs and service diagnostics.
struct CapsuleRemoteQuota {
    var settings: AppSettings
    var usage: UsageAnalytics
    var codex: ProviderQuotaSnapshot
    var codexVerified: Bool?
    var localCodex: ProviderQuotaSnapshot?
    var claude: ProviderQuotaSnapshot
    var localClaude: ProviderQuotaSnapshot
    var claudeFailed: Bool
    var claudeOnline: Bool
    var antigravity: AntigravityQuotaSnapshot
    var deepSeek: DeepSeekSnapshot
    var traffic: TrafficSnapshot
    var grok: GrokBotSnapshot
    var codexDenied = false
    var claudeDenied = false

    private typealias Card = RemoteQuotaCard
    private typealias Row = RemoteQuotaRow
    private static let denied = "權限不足，請前往 Mac 取得權限"
    private static let empty = "尚無紀錄"
    private static let failed = "查詢失敗"

    func snapshot(at now: Date = Date()) -> RemoteQuotaSnapshot {
        let sources = [codexCard(now), claudeCard(now), antigravityCard(now), balanceCard()]
        let cards = sources + [trafficCard(now), grokCard(now), tokenCard(sources)]
        return .init(updatedAt: Int(now.timeIntervalSince1970), cards: cards)
    }

    private func time(_ date: Date?) -> Int? {
        date.flatMap { Int(exactly: $0.timeIntervalSince1970.rounded(.down)) }
    }

    private func stamp(_ date: Date?, _ text: String = "重置") -> String {
        guard let date, time(date) != nil else { return "" }
        return "\(text) \(Formatters.shortDateFormatter.string(from: date)) \(Formatters.timeOnlyFormatter.string(from: date))"
    }

    private func percent(_ label: String, _ value: Double, _ reset: Date?, _ now: Date) -> Row {
        if let reset, reset <= now { return Row(label: label, value: "—", detail: "已重置，等待更新") }
        let p = min(100, max(0, value))
        return Row(label: label, value: Formatters.percent(p), percent: p, detail: stamp(reset))
    }

    private func tokenTrend(_ kind: ProviderKind) -> [Double] {
        usage.weekPoints(for: kind).map { Double($0.tokens(includeCacheRead: settings.includeCacheReads)) }
    }

    // Model names can be arbitrary local aliases. Only export complete, recognised IDs.
    private static let modelID = #"""
    (?x)\A(?:
        gpt-(?:[3-6](?:\.[0-9]{1,2}|o)?(?:-codex)?(?:-mini|-max|-nano|-pro|-spark|-astra|-luna)?|oss-(?:20|120)b(?:-medium)?)
      | o[134](?:-mini|-pro)?
      | claude-(?:(?:opus|sonnet|haiku|fable)-[3-6](?:[.-][0-9])?|3(?:-[57])?-(?:opus|sonnet|haiku))(?:-thinking)?
      | gemini-[1-4](?:\.[0-9])?-(?:pro|flash(?:-lite)?|neon|hydrogen|carbon)(?:-high|-medium|-low|-preview)?
    )(?:-20[2-3][0-9]-?(?:0[1-9]|1[012])-?(?:0[1-9]|[12][0-9]|3[01]))?\z
    """#

    private func attachTokens(_ kind: ProviderKind, to card: inout Card) {
        guard card.rows.contains(where: { $0.percent != nil }) else { return }
        let include = settings.includeCacheReads
        let total = usage.week.tokens(for: kind, includeCacheRead: include)
        let today = usage.todayTokens(for: kind, includeCacheRead: include)
        card.stats = [
            Row(label: "近 7 天 Token", value: Formatters.tokens(total)),
            Row(label: "今日 Token", value: Formatters.tokens(today)),
            Row(label: "活躍會話", value: String(usage.week.sessionCount(for: kind)))
        ]
        guard total > 0 else { return }
        card.trend = tokenTrend(kind)
        card.footnote = "Token · 今日 \(Formatters.tokens(today)) · 近 7 天 \(Formatters.tokens(total))"
        card.models = usage.week.models(for: kind, includeCacheRead: include).lazy.filter {
            $0.tokens(includeCacheRead: include) > 0 && $0.model.utf8.count <= 48
                && $0.model.range(of: Self.modelID, options: .regularExpression) != nil
        }.prefix(4).map {
            let count = $0.tokens(includeCacheRead: include)
            return Row(label: $0.model, value: Formatters.tokens(count), percent: min(100, Double(count) / Double(total) * 100))
        }
    }

    private func windows(_ reading: ProviderQuotaSnapshot, _ now: Date) -> Card {
        let kind = reading.provider
        var card = Card(id: kind.rawValue, title: kind.displayName)
        // Only known plan and model names are eligible for export.
        let plan = reading.planLabel?.replacingOccurrences(of: "CLI · ", with: "").uppercased()
        if let plan, ["FREE", "GO", "PLUS", "PRO", "PROLITE", "TEAM", "MAX", "BUSINESS", "ENTERPRISE", "DESKTOP"].contains(plan) {
            card.badge = plan
        }
        card.updatedAt = time(reading.updatedAt)
        let oldDesktop = reading.claudeDesktopExpiry.map { $0 <= now } == true
        if reading.isStale || oldDesktop { card.status = "舊紀錄" }
        for window in reading.windows.prefix(12) where window.usedPercent.isFinite {
            let minutes = window.windowMinutes
            var label = minutes == 10080 ? "每週" : minutes % 60 == 0 ? "\(minutes / 60) 小時" : "\(minutes) 分鐘"
            if let model = ["Opus", "Sonnet", "Fable", "Haiku"].first(where: { window.label.hasSuffix("· " + $0) }) {
                label += " " + model
            }
            label += "已用"
            if oldDesktop {
                card.rows.append(Row(label: label, value: "—", detail: "等待 Desktop 更新"))
            } else {
                card.rows.append(percent(label, window.usedPercent, window.resetsAt, now))
            }
        }
        if card.rows.isEmpty { card.status = Self.empty }
        attachTokens(kind, to: &card)
        return card
    }

    private func codexCard(_ now: Date) -> Card {
        if settings.allowOfficialQuotaFetch && codexDenied { return Card(id: "codex", title: "Codex", status: Self.denied) }
        if settings.allowOfficialQuotaFetch && codexVerified == true { return windows(codex, now) }
        if let localCodex, !localCodex.windows.isEmpty { return windows(localCodex, now) }
        let status = settings.allowOfficialQuotaFetch ? (codexVerified == nil ? Self.empty : Self.failed) : Self.denied
        return Card(id: "codex", title: "Codex", status: status)
    }

    private func claudeCard(_ now: Date) -> Card {
        let cli = settings.allowOfficialQuotaFetch && !settings.claudeDesktopOnly
        if (cli && claudeDenied) || (!cli && localClaude.windows.isEmpty) {
            return Card(id: "claude", title: "Claude", status: Self.denied)
        }
        guard claudeOnline else { return Card(id: "claude", title: "Claude", status: "Desktop 離線") }
        if cli && claudeFailed && localClaude.windows.isEmpty { return Card(id: "claude", title: "Claude", status: Self.failed) }
        return windows(cli && !claudeFailed ? claude : localClaude, now)
    }

    private func antigravityCard(_ now: Date) -> Card {
        let q = antigravity
        var card = Card(id: "antigravity", title: "Antigravity", status: Self.denied)
        guard settings.allowOfficialQuotaFetch else { return card }
        if let message = q.statusMessage?.lowercased() {
            // agy reports failures on stderr. Never export its text or stale figures.
            let transient = ["timeout", "timed out", "network", "connection", "429", "503", "逾時", "超时", "網路", "网络"]
            if q.isCliInstalled && transient.contains(where: message.contains) { card.status = Self.failed }
            return card
        }
        card.updatedAt = time(q.updatedAt)
        card.status = q.isStale ? "舊紀錄" : ""
        for item in q.items.prefix(4) where item.remainingPercent.isFinite {
            guard ["Gemini", "Claude & GPT"].contains(item.group), ["weekly","five_hour"].contains(item.windowKind) else { continue }
            let window = item.windowKind == "weekly" ? "每週" : "5 小時"
            card.rows.append(percent("\(item.group) \(window)剩餘", item.remainingPercent, item.resetsAt, now))
        }
        if card.rows.isEmpty { card.status = Self.empty }
        attachTokens(.antigravity, to: &card)
        return card
    }

    private func balanceCard() -> Card {
        let ds = deepSeek
        var card = Card(id: "deepseek", title: "DeepSeek", status: Self.denied)
        guard let account = settings.activeDeepSeekAccount, account.id == ds.accountID,
              ds.needsKeychainAccess != true, ds.credentialRejected != true else { return card }
        if ds.errorMessage != nil { card.status = Self.failed; return card }
        card.status = Self.empty
        guard ds.hasBalanceReading, ds.totalBalance.isFinite, ["CNY", "RMB", "USD"].contains(ds.currency.uppercased()) else { return card }
        let unit = ds.currency.uppercased() == "USD" ? "USD" : "CNY"
        func amount(_ value: Double) -> String {
            value.isFinite ? Formatters.currency(value, symbol: unit + " ") : "—"
        }
        card.updatedAt = time(ds.updatedAt)
        card.status = ds.isStale ? "舊紀錄" : ds.isDanger ? "餘額偏低" : ""
        card.rows = [
            Row(label: "可用餘額", value: amount(ds.totalBalance),
                percent: ds.hasManualReferenceTank ? ds.remainingTankPercent : nil,
                detail: "充值 \(amount(ds.toppedUpBalance)) · 贈送 \(amount(ds.grantedBalance))"),
            Row(label: "今日花費", value: amount(ds.todaySpend)),
            Row(label: "近 7 天花費", value: amount(ds.spend7d)),
            Row(label: "近 30 天花費", value: amount(ds.spend30d))
        ]
        for wallet in (ds.otherWallets ?? []).prefix(2) where wallet.total.isFinite {
            let currency = wallet.currency.uppercased()
            guard ["CNY", "USD"].contains(currency), currency != unit else { continue }
            card.rows.append(Row(label: "\(currency) 餘額", value: Formatters.currency(wallet.total, symbol: currency + " ")))
        }
        card.trend = ds.dailySpends30d.suffix(7).map(\.spend).filter(\.isFinite)
        if !card.trend.isEmpty { card.footnote = "近 7 天每日花費 · " + unit }
        return card
    }

    private func trafficCard(_ now: Date) -> Card {
        let t = traffic
        var card = Card(id: "esim", title: "eSIM 流量", status: Self.denied)
        guard settings.allowTrafficFetch, let link = settings.activeTrafficLink,
              !t.url.isEmpty, link.url.trimmingCharacters(in: .whitespacesAndNewlines) == t.url,
              t.isConfigured else { return card }
        if t.errorMessage != nil { card.status = Self.failed; return card }
        card.status = Self.empty
        guard let updated = time(t.updatedAt), t.totalUsedGB.isFinite else { return card }
        card.status = t.isStale ? "舊紀錄" : ""
        card.updatedAt = updated
        if let expiry = t.expirationTime, expiry <= now { card.status = "已到期" }
        card.rows = [Row(label: "已用", value: Formatters.dataGB(t.totalUsedGB), percent: t.usedPercent.map { max(0, $0) })]
        if let total = t.totalLimitGB, total > 0, total.isFinite, let left = t.remainingGB {
            card.rows.append(Row(label: "剩餘", value: Formatters.dataGB(left), detail: "共 " + Formatters.dataGB(total)))
        }
        card.footnote = stamp(t.expirationTime, "到期")
        if !t.details.isEmpty, let date = t.updatedAt {
            // The eSIM provider groups usage by GMT+8 calendar day, sometimes by multiple regions.
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
            day.dateFormat = "yyyy/MM/dd"
            let labels = (-6...0).map { day.string(from: date.addingTimeInterval(Double($0) * 86400)) }
            var totals: [String: Double] = [:]
            for d in t.details where d.usageGB.isFinite && labels.contains(d.dateLabel) {
                totals[d.dateLabel, default: 0] += d.usageGB
            }
            if !totals.isEmpty && totals.values.allSatisfy(\.isFinite) {
                card.trend = labels.map { totals[$0] ?? 0 }
                card.footnote = ["近 7 天用量 · GB", card.footnote].filter { !$0.isEmpty }.joined(separator: " · ")
            }
        }
        return card
    }

    private func grokCard(_ now: Date) -> Card {
        let g = grok
        var card = Card(id: "grok", title: "Grok Bot", status: Self.empty)
        guard g.isAvailable, g.percentUsed.isFinite else { return card }
        card.updatedAt = time(g.readAt)
        card.status = g.cacheExpiresAt.map { $0 <= now } == true ? "舊紀錄" : ""
        card.rows = [percent("每週已用", g.percentUsed, g.nextResetAt, now)]
        if g.hasActiveTrialCredits(at: now), let cents = g.trialCreditsRemainingCents {
            card.rows.append(Row(label: "加贈剩餘", value: Formatters.currency(Double(cents) / 100, symbol: "USD "),
                                 percent: g.trialRemainingRatioPercent, detail: stamp(g.trialCreditsExpiresAt, "到期")))
        }
        card.trend = g.dailyActivity7d.suffix(7).map { Double($0.messageCount) }
        card.footnote = "互動 · 今日 \(g.todayMessages) 次 · 近 7 天 \(g.messages7d) 次"
        return card
    }

    private func tokenCard(_ sources: [Card]) -> Card {
        var card = Card(id: "tokens", title: "Token 總覽", status: Self.empty)
        if sources.allSatisfy({ $0.status == Self.denied }) { card.status = Self.denied; return card }
        // Never count a hidden source in the total, chart or share denominator.
        let readable = sources.filter { !$0.rows.isEmpty }.map(\.id)
        let totals = usage.week.providerTotals(includeCacheRead: settings.includeCacheReads)
            .filter { readable.contains($0.0.rawValue) && $0.1 > 0 }
        let sum = totals.reduce(Int64(0)) { $0.addingTokens($1.1) }
        guard sum > 0 else { return card }
        card.status = ""
        card.updatedAt = time(usage.createdAt)
        card.rows = [Row(label: "近 7 天合計", value: Formatters.tokens(sum))]
        card.trend = Array(repeating: 0, count: 7)
        for (provider, count) in totals {
            let share = min(100, max(0, Double(count) / Double(sum) * 100))
            card.rows.append(Row(label: provider.displayName, value: Formatters.tokens(count), percent: share, detail: "佔 " + Formatters.percent(share)))
            for (i, amount) in tokenTrend(provider).prefix(card.trend.count).enumerated() { card.trend[i] += amount }
        }
        card.footnote = settings.includeCacheReads ? "包含快取讀取" : "不含快取讀取"
        return card
    }
}
