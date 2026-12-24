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

    /// Both Desktop and OAuth encode zero as a number. JSON booleans also bridge to NSNumber.
    static func claudeUtilization(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue >= 0 else { return nil }
        return number.doubleValue
    }

    /// 判斷此限額視窗是否已過重置時間（過期後不應再沿用舊百分比作為當前有效消耗或耗盡推估）
    func isExpired(at now: Date = Date()) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

// Even valid individual counters can overflow when combining providers or sessions.
extension Int64 {
    func addingTokens(_ count: Int64) -> Int64 {
        let (total, overflow) = addingReportingOverflow(count)
        return overflow ? (count >= 0 ? .max : .min) : total
    }

    mutating func addTokens(_ count: Int64) { self = addingTokens(count) }
}

protocol TokenBuckets {
    var inputTokens: Int64 { get set }
    var cacheCreationTokens: Int64 { get set }
    var cacheReadTokens: Int64 { get set }
    var outputTokens: Int64 { get set }
}

extension TokenBuckets {
    func tokens(includeCacheRead: Bool) -> Int64 {
        inputTokens.addingTokens(cacheCreationTokens).addingTokens(outputTokens).addingTokens(includeCacheRead ? cacheReadTokens : 0)
    }

    mutating func addTokens(from other: some TokenBuckets) {
        inputTokens.addTokens(other.inputTokens)
        cacheCreationTokens.addTokens(other.cacheCreationTokens)
        cacheReadTokens.addTokens(other.cacheReadTokens)
        outputTokens.addTokens(other.outputTokens)
    }
}

struct DailyTokenPoint: TokenBuckets, Identifiable, Codable, Equatable {
    var id: String { dateKey }
    var dateKey: String // yyyy-MM-dd (local)
    var date: Date
    var inputTokens: Int64
    var cacheCreationTokens: Int64
    var cacheReadTokens: Int64
    var outputTokens: Int64
}

struct ModelUsageBreakdown: TokenBuckets, Identifiable, Codable, Equatable {
    var id: String { "\(provider.rawValue)::\(model)" }
    var provider: ProviderKind
    var model: String
    var inputTokens: Int64
    var cacheCreationTokens: Int64
    var cacheReadTokens: Int64
    var outputTokens: Int64
    var requestCount: Int
}

struct TokenEventRecord: TokenBuckets, Codable, Equatable {
    var provider: ProviderKind
    var sessionId: String
    var model: String
    var timestamp: Date
    var inputTokens: Int64
    var cacheCreationTokens: Int64
    var cacheReadTokens: Int64
    var outputTokens: Int64
    // Older records represent one completed response per token event.
    var completedResponses: Int? = nil
    var responseCount: Int { completedResponses ?? 1 }
}

struct SessionRecord: TokenBuckets, Identifiable, Codable, Equatable {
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

    struct Key: Hashable, Sendable {
        let provider: ProviderKind
        let sessionId: String
    }

    static func metadata(_ sessions: [SessionRecord]) -> [Key: SessionRecord] {
        var result: [Key: SessionRecord] = [:]
        for s in sessions {
            let raw = canonicalRawSessionId(provider: s.provider, sessionRecordId: s.id)
            result[Key(provider: s.provider, sessionId: raw)] = s
        }
        return result
    }

    struct Totals {
        var record: SessionRecord
        var models: [String: Int64] = [:]

        init(event: TokenEventRecord, metadata: SessionRecord?) {
            record = SessionRecord(id: metadata?.id ?? "\(event.provider.rawValue)-\(event.sessionId)",
                provider: event.provider, title: metadata?.title ?? "\(event.provider.displayName) \(event.sessionId.prefix(8))",
                workspace: metadata?.workspace ?? "", primaryModel: event.model,
                startedAt: metadata?.startedAt ?? event.timestamp, lastActivityAt: event.timestamp,
                messageCount: 0, inputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 0, outputTokens: 0)
        }

        mutating func add(_ event: TokenEventRecord) {
            record.addTokens(from: event)
            record.startedAt = min(record.startedAt, event.timestamp)
            record.lastActivityAt = max(record.lastActivityAt, event.timestamp)
            record.messageCount += event.responseCount
            models[event.model, default: 0].addTokens(event.tokens(includeCacheRead: true))
        }

        mutating func merge(_ other: Totals) {
            record.addTokens(from: other.record)
            record.messageCount += other.record.messageCount
            record.startedAt = min(record.startedAt, other.record.startedAt)
            record.lastActivityAt = max(record.lastActivityAt, other.record.lastActivityAt)
            for (model, tokens) in other.models { models[model, default: 0].addTokens(tokens) }
        }

        func finish() -> SessionRecord {
            var result = record
            result.primaryModel = models.max { a, b in
                a.value == b.value ? a.key > b.key : a.value < b.value
            }?.key ?? record.primaryModel
            return result
        }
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

    static let claudeDesktopMaxAge: TimeInterval = 20 * 60

    var claudeDesktopExpiry: Date? {
        guard provider == .claude, planLabel == "Desktop" else { return nil }
        return updatedAt?.addingTimeInterval(Self.claudeDesktopMaxAge)
    }

    func coversClaudeUsage(at now: Date) -> Bool {
        guard !isStale, let expiry = claudeDesktopExpiry, now < expiry,
              let updatedAt, updatedAt <= now, organizationId?.isEmpty == false else { return false }
        return windows.contains { $0.windowMinutes == 300 } && windows.contains { $0.windowMinutes == 10080 }
    }

    /// How long a successful Claude Code reading suppresses periodic OAuth requests.
    static let claudeOfficialMaxAge: TimeInterval = 15 * 60

    /// True while this successful CLI reading is recent and no window has reset since it was taken.
    /// Periodic refreshes must not repeat the OAuth request in that time, even when Desktop is old.
    func coversClaudeOfficialRequest(at now: Date) -> Bool {
        guard provider == .claude, !isStale, let updatedAt, updatedAt <= now,
              now.timeIntervalSince(updatedAt) < Self.claudeOfficialMaxAge else { return false }
        return !windows.contains { window in
            guard let reset = window.resetsAt else { return false }
            return reset > updatedAt && reset <= now
        }
    }

    func nextWeeklyReset(after now: Date = Date()) -> Date? {
        windows.compactMap { window in
            guard window.windowMinutes == 10080, let date = window.resetsAt, date > now else { return nil }
            return date
        }.min()
    }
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

struct DeepSeekWallet: Codable, Identifiable, Equatable {
    var id: String { currency }
    var currency: String
    var total: Double
    var topped: Double = 0
    var granted: Double = 0
    var today: Double = 0
    var days7: Double = 0
    var days30: Double = 0
    var referenceTank: Double = 0
    var series30d: [DeepSeekDailySpendPoint] = []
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

    var otherWallets: [DeepSeekWallet]? = nil
    var needsKeychainAccess: Bool?
    var credentialRejected: Bool? = nil

    var hasBalanceReading: Bool { isConfigured && updatedAt != nil }
    var pendingBalanceLabel: String {
        if needsKeychainAccess == true { return L("等待授權", "等待授权", "Access needed") }
        return errorMessage == nil ? L("正在查詢餘額…", "正在查询余额…", "Fetching balance…") : L("查詢失敗", "查询失败", "Balance unavailable")
    }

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
        guard hasBalanceReading else { return false }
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


    func cutoff(at now: Date, calendar: Calendar) -> Date {
        if self == .hours24 { return now.addingTimeInterval(-86400) }
        return calendar.date(byAdding: .day, value: 1 - dayCount, to: calendar.startOfDay(for: now)) ?? now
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
