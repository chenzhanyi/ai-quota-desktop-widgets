import Foundation

struct QuotaWindow: Codable, Equatable, Identifiable {
    var id: String { label }
    var label: String
    /// 0.0 ... 100.0
    var usedPercent: Double
    var windowMinutes: Int
    var resetsAt: Date?
    /// 依目前消耗速度推算的耗盡提示（例如「約 2.4 小時後用完」或「預計可撐過重置」）
    var depletionEstimate: String?

    var isDanger: Bool { usedPercent >= 85.0 }

    /// 判斷此限額視窗是否已過重置時間（過期後不應再沿用舊百分比作為當前有效消耗或耗盡推估）
    func isExpired(at now: Date = Date()) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

struct DailyTokenPoint: Identifiable, Codable, Equatable {
    var id: String { dateKey }
    var dateKey: String // yyyy-MM-dd (local)
    var date: Date
    var inputTokens: Int64
    var cacheCreationTokens: Int64
    var cacheReadTokens: Int64
    var outputTokens: Int64

    func tokens(includeCacheRead: Bool) -> Int64 {
        if includeCacheRead {
            return inputTokens + cacheCreationTokens + cacheReadTokens + outputTokens
        }
        return inputTokens + cacheCreationTokens + outputTokens
    }
}

struct ModelUsageBreakdown: Identifiable, Codable, Equatable {
    var id: String { "\(provider.rawValue)::\(model)" }
    var provider: ProviderKind
    var model: String
    var inputTokens: Int64
    var cacheCreationTokens: Int64
    var cacheReadTokens: Int64
    var outputTokens: Int64
    var requestCount: Int

    func tokens(includeCacheRead: Bool) -> Int64 {
        if includeCacheRead {
            return inputTokens + cacheCreationTokens + cacheReadTokens + outputTokens
        }
        return inputTokens + cacheCreationTokens + outputTokens
    }
}

struct TokenEventRecord: Codable, Equatable {
    var provider: ProviderKind
    var sessionId: String
    var model: String
    var timestamp: Date
    var inputTokens: Int64
    var cacheCreationTokens: Int64
    var cacheReadTokens: Int64
    var outputTokens: Int64

    func tokens(includeCacheRead: Bool) -> Int64 {
        if includeCacheRead {
            return inputTokens + cacheCreationTokens + cacheReadTokens + outputTokens
        }
        return inputTokens + cacheCreationTokens + outputTokens
    }
}

struct SessionRecord: Identifiable, Codable, Equatable {
    var id: String
    var provider: ProviderKind
    var title: String
    var workspace: String
    var primaryModel: String
    var startedAt: Date
    var lastActivityAt: Date
    var messageCount: Int
    var inputTokens: Int64
    var cacheCreationTokens: Int64
    var cacheReadTokens: Int64
    var outputTokens: Int64

    func tokens(includeCacheRead: Bool) -> Int64 {
        if includeCacheRead {
            return inputTokens + cacheCreationTokens + cacheReadTokens + outputTokens
        }
        return inputTokens + cacheCreationTokens + outputTokens
    }
}

/// 依事件時間範圍動態彙總會話（確保熱力圖、用量頁會話數與會話列表在跨日會話下 100% 一致）
enum SessionRangeAggregator {
    static func canonicalRawSessionId(provider: ProviderKind, sessionRecordId: String) -> String {
        let prefixes: [String]
        switch provider {
        case .antigravity: prefixes = ["agy-"]
        case .claude: prefixes = ["claude-"]
        case .codex: prefixes = ["codex-"]
        case .deepseek: prefixes = ["dsh-"]
        default: prefixes = []
        }
        for p in prefixes where sessionRecordId.hasPrefix(p) {
            return String(sessionRecordId.dropFirst(p.count))
        }
        return sessionRecordId
    }

    static func sessionsInRange(
        events: [TokenEventRecord],
        allSessions: [SessionRecord],
        since: Date,
        until: Date
    ) -> [SessionRecord] {
        struct Key: Hashable {
            var provider: ProviderKind
            var sessionId: String
        }

        // 建立 (provider, rawSessionId) -> SessionRecord 對照表（統一還原四家掃描器前綴：agy- / claude- / codex- / dsh-）
        var metaByKey: [Key: SessionRecord] = [:]
        for s in allSessions {
            metaByKey[Key(provider: s.provider, sessionId: s.id)] = s
            let rawId = canonicalRawSessionId(provider: s.provider, sessionRecordId: s.id)
            if rawId != s.id {
                metaByKey[Key(provider: s.provider, sessionId: rawId)] = s
            }
        }

        var grouped: [Key: [TokenEventRecord]] = [:]
        for ev in events where ev.timestamp >= since && ev.timestamp < until {
            grouped[Key(provider: ev.provider, sessionId: ev.sessionId), default: []].append(ev)
        }

        var out: [SessionRecord] = []
        for (key, evs) in grouped {
            var inp: Int64 = 0
            var cc: Int64 = 0
            var cr: Int64 = 0
            var outTok: Int64 = 0
            var firstAt = evs[0].timestamp
            var lastAt = evs[0].timestamp
            var modelTotals: [String: Int64] = [:]

            for e in evs {
                inp += e.inputTokens
                cc += e.cacheCreationTokens
                cr += e.cacheReadTokens
                outTok += e.outputTokens
                if e.timestamp < firstAt { firstAt = e.timestamp }
                if e.timestamp > lastAt { lastAt = e.timestamp }
                modelTotals[e.model, default: 0] += e.tokens(includeCacheRead: true)
            }

            let meta = metaByKey[key]
            let topModel = modelTotals.max(by: { $0.value < $1.value })?.key ?? meta?.primaryModel ?? evs[0].model
            let record = SessionRecord(
                id: meta?.id ?? "\(key.provider.rawValue)-\(key.sessionId)",
                provider: key.provider,
                title: meta?.title ?? "\(key.provider.displayName) \(key.sessionId.prefix(8))",
                workspace: meta?.workspace ?? "",
                primaryModel: topModel,
                startedAt: meta?.startedAt ?? firstAt,
                lastActivityAt: lastAt,
                messageCount: evs.count,
                inputTokens: inp,
                cacheCreationTokens: cc,
                cacheReadTokens: cr,
                outputTokens: outTok
            )
            out.append(record)
        }

        // 若示範模式或僅有 SessionRecord 而無對應時間內 events，不遺漏無事件的會話
        if out.isEmpty && events.isEmpty {
            return allSessions.filter { $0.lastActivityAt >= since && $0.lastActivityAt < until }
        }
        return out
    }
}

struct ProviderQuotaSnapshot: Codable, Equatable {
    var provider: ProviderKind
    var planLabel: String?
    var organizationId: String? = nil
    var windows: [QuotaWindow] = []
    var updatedAt: Date?
    var isStale: Bool = false
    var staleReason: String?
    var sourceNote: String = ""
}

struct AntigravityQuotaItem: Identifiable, Codable, Equatable {
    var id: String { "\(group)::\(windowKind)" }
    /// "Gemini" 或 "Claude & GPT"
    var group: String
    /// "weekly" 或 "five_hour"
    var windowKind: String
    /// 顯示名稱（例如「每週剩餘」、「5 小時剩餘」）
    var label: String
    /// 剩餘百分比 0.0 ... 100.0（與 Antigravity 原生介面一致）
    var remainingPercent: Double
    /// 重置時間（可選）
    var resetsAt: Date?
    /// 重置文案（例如「6 天 5 小時後重置」）
    var resetHint: String?

    /// 剩餘 <= 15%（即已用 >= 85%）變警示紅
    var isDanger: Bool { remainingPercent <= 15.0 }
}

struct AntigravityQuotaSnapshot: Codable, Equatable {
    var items: [AntigravityQuotaItem] = []
    var isCliInstalled: Bool = false
    var updatedAt: Date?
    var isStale: Bool = false
    var statusMessage: String?
    var sourceNote: String = "官方 Antigravity CLI（agy usage --json）"

    var geminiItems: [AntigravityQuotaItem] {
        items.filter { $0.group == "Gemini" }
    }

    var claudeGptItems: [AntigravityQuotaItem] {
        items.filter { $0.group != "Gemini" }
    }
}

struct TrafficUsageDetail: Identifiable, Codable, Equatable {
    var id: String { "\(dateLabel)-\(region)-\(usageRaw)" }
    var region: String
    var dateLabel: String
    var usageRaw: String
    var usageGB: Double
}

struct DeepSeekDailySpendPoint: Identifiable, Codable, Equatable {
    var id: String { dateKey }
    var dateKey: String // yyyy-MM-dd
    var shortLabel: String // MM/dd
    var spend: Double
    var closingBalance: Double?
}

struct DeepSeekSnapshot: Codable, Equatable {
    var accountID: UUID?
    var accountName: String = "DeepSeek"
    var isConfigured: Bool = false
    var isAvailable: Bool = true
    var currency: String = "CNY" // "CNY" or "USD"
    var totalBalance: Double = 0.0
    var toppedUpBalance: Double = 0.0
    var grantedBalance: Double = 0.0
    /// 滿格基準金額（使用者設定或歷史峰值餘額），用於顯示餘額水位進度條
    var referenceTank: Double = 100.0
    /// 使用者是否手動指定了滿格基準金額（未指定時小號卡片不顯示硬湊的水位百分比，改顯示警示門檻）
    var hasManualReferenceTank: Bool = false
    var lowBalanceThreshold: Double = 10.0
    var todaySpend: Double = 0.0
    var spend7d: Double = 0.0
    var spend30d: Double = 0.0
    var dailySpends30d: [DeepSeekDailySpendPoint] = []
    var updatedAt: Date?
    var isStale: Bool = false
    var errorMessage: String?

    var currencySymbol: String {
        switch currency.uppercased() {
        case "USD": return "$"
        case "CNY", "RMB": return "¥"
        default: return "\(currency) "
        }
    }

    /// 剩餘水位百分比 (0 ... 100)
    var remainingTankPercent: Double {
        let denom = max(referenceTank, totalBalance, 1.0)
        return min(100.0, max(0.0, (totalBalance / denom) * 100.0))
    }

    var toppedUpShareOfTank: Double {
        let denom = max(referenceTank, totalBalance, 1.0)
        return min(100.0, max(0.0, (toppedUpBalance / denom) * 100.0))
    }

    var grantedShareOfTank: Double {
        let denom = max(referenceTank, totalBalance, 1.0)
        return min(100.0, max(0.0, (grantedBalance / denom) * 100.0))
    }

    var isDanger: Bool {
        guard isConfigured else { return false }
        return !isAvailable || totalBalance <= lowBalanceThreshold || remainingTankPercent <= 15.0
    }

    /// 依近 7 天日均消耗推估剩餘可用天數
    var estimatedDaysLeft: Int? {
        let avgDaily = spend7d / 7.0
        guard avgDaily >= 0.02, totalBalance > 0 else { return nil }
        return max(0, Int(floor(totalBalance / avgDaily)))
    }
}

struct GrokBotDailyActivityPoint: Identifiable, Codable, Equatable {
    var id: String { dateKey }
    var dateKey: String    // yyyy-MM-dd
    var shortLabel: String // dd
    var messageCount: Int
}

struct GrokBotAgentStat: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var recentMessages7d: Int
    var lastActivityAt: Date?
}

/// Grok Bot 本機快取快照（純本機唯讀解析 ~/Library/Application Support/Grok Bot/sand-client-persistence）
struct GrokBotSnapshot: Codable, Equatable {
    var isInstalled: Bool = false
    var isAvailable: Bool = false
    /// 統一方案名稱（例如 Premium）
    var planName: String = "Premium"
    /// 方案顯示標籤（例如 Grok Bot Plan）
    var planLabel: String = "Grok Bot Plan"
    /// 每週額度已用百分比 (0.0 ... 100.0)
    var percentUsed: Double = 0.0
    var nextResetAt: Date?
    var readAt: Date?
    var cacheExpiresAt: Date?
    var wouldRefuseSend: Bool = false
    var isSandTrial: Bool = false
    var prepaidBalanceCents: Int = 0
    var trialCreditsRemainingCents: Int?
    var trialCreditsTotalCents: Int?
    var trialCreditsExpiresAt: Date?
    var onDemandUsedCents: Int?
    var onDemandLimitCents: Int?
    var depletionEstimate: String?
    var totalAgentsCount: Int = 0
    var activeAgents7dCount: Int = 0
    var todayMessages: Int = 0
    var messages7d: Int = 0
    var dailyActivity7d: [GrokBotDailyActivityPoint] = []
    var topAgents: [GrokBotAgentStat] = []
    var statusNote: String?

    var isDanger: Bool {
        wouldRefuseSend || percentUsed >= 85.0
    }

    /// 僅在「確實有加贈額度、仍有剩餘且尚未過期」時才顯示加贈區塊；過期、用完或無加贈時自動隱藏並切回常態指標
    func hasActiveTrialCredits(at now: Date = Date()) -> Bool {
        guard let rem = trialCreditsRemainingCents,
              let tot = trialCreditsTotalCents,
              tot > 0, rem > 0 else { return false }
        if let exp = trialCreditsExpiresAt, exp <= now {
            return false
        }
        return true
    }

    var hasActiveTrialCredits: Bool {
        hasActiveTrialCredits(at: Date())
    }

    var hasTrialCredits: Bool {
        hasActiveTrialCredits
    }

    var trialRemainingRatioPercent: Double {
        guard let rem = trialCreditsRemainingCents, let tot = trialCreditsTotalCents, tot > 0 else { return 0 }
        return min(100.0, max(0.0, Double(rem) / Double(tot) * 100.0))
    }

    var isCacheExpired: Bool {
        guard let exp = cacheExpiresAt else { return false }
        return exp < Date()
    }
}

struct TrafficSnapshot: Codable, Equatable {
    var linkName: String = "尚未設定流量連結"
    var url: String = ""
    var isConfigured: Bool = false
    var eSimStatusCode: Int?
    var eSimStatusLabel: String = "未設定"
    var packageStatusCode: Int?
    var packageStatusLabel: String = ""
    var totalUsedGB: Double = 0
    var totalLimitGB: Double?
    var activationTime: Date?
    var expirationTime: Date?
    var installTime: Date?
    var delayClaim: String?
    var details: [TrafficUsageDetail] = []
    var updatedAt: Date?
    var isStale: Bool = false
    var errorMessage: String?

    var usedPercent: Double? {
        guard let limit = totalLimitGB, limit > 0 else { return nil }
        return min(100.0, (totalUsedGB / limit) * 100.0)
    }

    var remainingGB: Double? {
        guard let limit = totalLimitGB, limit > 0 else { return nil }
        return max(0, limit - totalUsedGB)
    }

    var remainingDays: Int? {
        guard let exp = expirationTime else { return nil }
        let sec = exp.timeIntervalSinceNow
        return max(0, Int(ceil(sec / 86400.0)))
    }
}

enum SummaryTimeRange: String, CaseIterable, Identifiable {
    case hours24 = "24h"
    case days7 = "7d"
    case days30 = "30d"
    case days90 = "90d"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hours24: return L("24 小時", "24 小时", "24h")
        case .days7: return L("7 天", "7 天", "7d")
        case .days30: return L("30 天", "30 天", "30d")
        case .days90: return L("90 天", "90 天", "90d")
        }
    }

    var dayCount: Int {
        switch self {
        case .hours24: return 1
        case .days7: return 7
        case .days30: return 30
        case .days90: return 90
        }
    }

    var cutoffDate: Date {
        switch self {
        case .hours24: return Date().addingTimeInterval(-86400)
        case .days7: return Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        case .days30: return Calendar.current.date(byAdding: .day, value: -29, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        case .days90: return Calendar.current.date(byAdding: .day, value: -89, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        }
    }
}

enum SummaryTab: String, CaseIterable, Identifiable {
    case usage
    case sessions
    var id: String { rawValue }
    var label: String {
        switch self {
        case .usage: return L("用量", "用量", "Usage")
        case .sessions: return L("會話", "会话", "Sessions")
        }
    }
}

enum SessionSortOrder: String, CaseIterable, Identifiable {
    case recent
    case usage
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: return L("按最近", "按最近", "Recent")
        case .usage: return L("按用量", "按用量", "Usage")
        }
    }
}
