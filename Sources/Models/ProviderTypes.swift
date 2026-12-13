import Foundation
import SwiftUI

enum ProviderKind: String, CaseIterable, Codable, Identifiable {
    case antigravity
    case claude
    case claudeReady = "claudeready"
    case codex
    case deepseek
    case grokbot
    case traffic
    case overview

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claude: return "Claude"
        case .claudeReady: return "Claude Ready"
        case .codex: return "Codex"
        case .deepseek: return "DeepSeek"
        case .grokbot: return "Grok Bot"
        case .traffic: return L("流量使用", "流量使用", "Traffic")
        case .overview: return L("Token 總覽", "Token 总览", "Overview")
        }
    }

    var shortName: String {
        switch self {
        case .antigravity: return L("反重力", "反重力", "AGY")
        case .claude: return "Claude"
        case .claudeReady: return "Ready"
        case .codex: return "Codex"
        case .deepseek: return "DeepSeek"
        case .grokbot: return "Grok Bot"
        case .traffic: return L("流量", "流量", "Traffic")
        case .overview: return L("總覽", "总览", "Overview")
        }
    }

    var subtitle: String {
        switch self {
        case .antigravity: return L("四項模型剩餘額度與本機對話 Token", "四项模型剩余额度与本地对话 Token", "4 model quotas & local conversation tokens")
        case .claude: return L("5 小時／每週額度與近 7 天 Token", "5 小时／每周额度与近 7 天 Token", "5h & weekly limits with 7-day tokens")
        case .claudeReady: return L("本地網路安全體檢、IP 純淨度與分流哨兵", "本地网络安全体检、IP 纯净度与分流哨兵", "Local network safety, IP purity & routing guard")
        case .codex: return L("額度視窗、消耗速度與近 7 天 Token", "额度窗口、消耗速度与近 7 天 Token", "Quota windows, pace & 7-day tokens")
        case .deepseek: return L("帳戶餘額、充值／贈送明細與近 30 天花費趨勢", "账户余额、充值／赠送明细与近 30 天花费趋势", "Account balance, top-up/granted & 30d spend")
        case .grokbot: return L("每週共用額度、加贈餘額與近 7 天互動趨勢（純本機）", "每周共用额度、赠送余额与近 7 天互动趋势（纯本地）", "Shared weekly quota & 7d bot activity (local)")
        case .traffic: return L("自訂查詢連結（支援 BillionConnect / eSIM）", "自定义查询链接（支持 BillionConnect / eSIM）", "Custom usage link (BillionConnect / eSIM)")
        case .overview: return L("彙總 AI 近 7 天 Token 與模型占比", "汇总 AI 近 7 天 Token 与模型占比", "7-day AI tokens & model distribution")
        }
    }

    /// 品牌色：僅用於進度條、柱狀圖、方案標籤與圖示
    var brandColor: Color {
        switch self {
        case .antigravity: return Color(hex: 0x4285F4)
        case .claude: return Color(hex: 0xD97757)
        case .claudeReady: return Color(hex: 0x10B981)
        case .codex: return Color(hex: 0x10A37F)
        case .deepseek: return Color(hex: 0x4D6BFE)
        case .grokbot: return Color(hex: 0xE2E8F0)
        case .traffic: return Color(hex: 0x06B6D4)
        case .overview: return Color(hex: 0x8B5CF6)
        }
    }

    var isAIProvider: Bool {
        switch self {
        case .antigravity, .claude, .codex, .deepseek: return true
        case .claudeReady, .grokbot, .traffic, .overview: return false
        }
    }

    static let aiProviders = allCases.filter(\.isAIProvider)
}

enum WidgetSize: String, CaseIterable, Codable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var label: String {
        switch self {
        case .small: return L("小", "小", "S")
        case .medium: return L("中", "中", "M")
        case .large: return L("大", "大", "L")
        }
    }

    var fullLabel: String {
        switch self {
        case .small: return L("小號", "小号", "Small")
        case .medium: return L("中號", "中号", "Medium")
        case .large: return L("大號", "大号", "Large")
        }
    }

    var fixedWidth: CGFloat {
        switch self {
        case .small: return 164
        case .medium: return 344
        case .large: return 344
        }
    }

    var fixedHeight: CGFloat? {
        switch self {
        case .small: return 164
        case .medium: return 164
        case .large: return nil // 隨內容高度自適應
        }
    }

    var defaultSize: CGSize {
        switch self {
        case .small: return CGSize(width: 164, height: 164)
        case .medium: return CGSize(width: 344, height: 164)
        case .large: return CGSize(width: 344, height: 320)
        }
    }
}

struct WidgetInstance: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var provider: ProviderKind
    var size: WidgetSize
    /// 統一全域 AppKit 座標（x = origin.x, y = frame.maxY），雙螢幕下位置精確固定不飄移
    var x: Double?
    var y: Double?
    var hasCustomPosition: Bool = false
    /// 標記使用統一全域座標格式（相容舊版遷移）
    var usesGlobalCoords: Bool = true
    /// 流量小工具可指定使用哪一筆流量連結 ID（nil 時使用目前預設連結）
    var trafficSourceId: UUID?

    enum CodingKeys: String, CodingKey {
        case id, provider, size, x, y, hasCustomPosition, usesGlobalCoords, trafficSourceId
    }

    init(
        id: UUID = UUID(),
        provider: ProviderKind,
        size: WidgetSize,
        x: Double? = nil,
        y: Double? = nil,
        hasCustomPosition: Bool = false,
        usesGlobalCoords: Bool = true,
        trafficSourceId: UUID? = nil
    ) {
        self.id = id
        self.provider = provider
        self.size = size
        self.x = x
        self.y = y
        self.hasCustomPosition = hasCustomPosition
        self.usesGlobalCoords = usesGlobalCoords
        self.trafficSourceId = trafficSourceId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        provider = try c.decode(ProviderKind.self, forKey: .provider)
        size = try c.decode(WidgetSize.self, forKey: .size)
        x = try c.decodeIfPresent(Double.self, forKey: .x)
        y = try c.decodeIfPresent(Double.self, forKey: .y)
        hasCustomPosition = try c.decodeIfPresent(Bool.self, forKey: .hasCustomPosition) ?? false
        usesGlobalCoords = try c.decodeIfPresent(Bool.self, forKey: .usesGlobalCoords) ?? false
        trafficSourceId = try c.decodeIfPresent(UUID.self, forKey: .trafficSourceId)
    }

    var savedPoint: CGPoint? {
        guard hasCustomPosition, let x, let y else { return nil }
        return CGPoint(x: x, y: y)
    }
}

struct TrafficLinkConfig: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var url: String
    /// 選填套餐總流量上限（GB），nil 或 <= 0 表示僅顯示已用量不顯示上限進度條
    var totalLimitGB: Double?

    enum CodingKeys: String, CodingKey { case id, name, url, totalLimitGB }

    init(id: UUID = UUID(), name: String, url: String, totalLimitGB: Double? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.totalLimitGB = AppSettings.sanitizeOptionalPositive(totalLimitGB)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        totalLimitGB = AppSettings.sanitizeOptionalPositive(try c.decodeIfPresent(Double.self, forKey: .totalLimitGB))
    }
}

/// DeepSeek 帳號設定（實際 API Key 僅存於 macOS Keychain，此結構不保存明文金鑰）
struct DeepSeekAccountConfig: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var maskedKey: String
    /// 選填滿格參考金額（例如充值 100 元填 100；留空則自動以歷史最高餘額作為 100% 滿格基準）
    var referenceTankAmount: Double?
    /// 低餘額警示門檻（預設 10 元，低於或等於此值時轉警示紅）
    var lowBalanceAlert: Double = 10.0

    enum CodingKeys: String, CodingKey { case id, name, maskedKey, referenceTankAmount, lowBalanceAlert }

    init(
        id: UUID = UUID(),
        name: String,
        maskedKey: String,
        referenceTankAmount: Double? = nil,
        lowBalanceAlert: Double = 10.0
    ) {
        self.id = id
        self.name = name
        self.maskedKey = maskedKey
        self.referenceTankAmount = AppSettings.sanitizeOptionalPositive(referenceTankAmount)
        self.lowBalanceAlert = AppSettings.sanitizeNonNegative(lowBalanceAlert, fallback: 10.0)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        maskedKey = try c.decodeIfPresent(String.self, forKey: .maskedKey) ?? "sk-••••"
        referenceTankAmount = AppSettings.sanitizeOptionalPositive(try c.decodeIfPresent(Double.self, forKey: .referenceTankAmount))
        lowBalanceAlert = AppSettings.sanitizeNonNegative(try c.decodeIfPresent(Double.self, forKey: .lowBalanceAlert), fallback: 10.0)
    }
}

enum QuotaBarStyle: String, CaseIterable, Codable, Identifiable {
    case segmented
    case continuous

    var id: String { rawValue }
    var label: String {
        switch self {
        case .segmented: return L("分段方格", "分段方格", "Segmented")
        case .continuous: return L("連續條", "连续条", "Solid Bar")
        }
    }
}

enum WidgetMaterialStyle: String, CaseIterable, Codable, Identifiable {
    case liquidGlass
    case solidDark

    var id: String { rawValue }
    var label: String {
        switch self {
        case .liquidGlass: return L("液態玻璃", "液态玻璃", "Glass")
        case .solidDark: return L("純黑深色", "纯黑深色", "Solid")
        }
    }
}

struct AppSettings: Codable, Equatable {
    /// 介面語言（預設跟隨系統，可即時切換繁體中文／简体中文／English）
    var language: AppLanguage = .system
    /// 是否允許連線官方伺服器查詢 Claude / Codex 額度（預設關閉，需使用者明確同意）
    var allowOfficialQuotaFetch: Bool = false
    var claudeDesktopOnly: Bool = false
    /// 是否允許查詢使用者自訂的流量連結
    var allowTrafficFetch: Bool = true
    /// 自動刷新間隔（秒）
    var refreshIntervalSeconds: Int = 300
    /// Token 統計是否包含快取讀取
    var includeCacheReads: Bool = false
    /// 額度進度條顯示風格（預設：分段方格，支援切換連續條）
    var quotaBarStyle: QuotaBarStyle = .segmented
    /// 桌面小工具背景材質（預設：液態玻璃，對齊 macOS 系統原生小工具）
    var widgetMaterial: WidgetMaterialStyle = .liquidGlass
    /// 線上更新 GitHub 倉庫位址
    var updateRepoURL: String = "https://github.com/chenzhanyi/ai-quota-desktop-widgets.git"
    /// 啟動時自動檢查線上倉庫是否有新版本
    var autoCheckUpdatesOnLaunch: Bool = true
    /// 網路切換時自動執行 Claude Ready 安全體檢
    var claudeReadyAutoCheckOnNetworkChange: Bool = true
    /// Claude Ready 偵測到高危地區或出口漂移時發送 macOS 通知
    var claudeReadyNotifyOnRisk: Bool = true
    /// 流量查詢連結清單
    var trafficLinks: [TrafficLinkConfig] = []
    /// 目前預設選用的流量連結 ID
    var selectedTrafficLinkId: UUID?
    /// DeepSeek 帳號清單（API Key 本體存於系統鑰匙圈）
    var deepSeekAccounts: [DeepSeekAccountConfig] = []
    /// 目前選用的 DeepSeek 帳號 ID
    var selectedDeepSeekAccountId: UUID?
    /// 桌面上的小工具實例清單
    var widgets: [WidgetInstance] = []
    /// 任務膠囊總開關（接收器、問卷與提醒）。唯讀監看、Grok 與遠端桌面擷取每次啟動仍預設關閉。
    var taskCapsuleEnabled: Bool = true

    enum CodingKeys: String, CodingKey {
        case language, allowOfficialQuotaFetch, claudeDesktopOnly, allowTrafficFetch, refreshIntervalSeconds, includeCacheReads, quotaBarStyle, widgetMaterial, updateRepoURL, autoCheckUpdatesOnLaunch, claudeReadyAutoCheckOnNetworkChange, claudeReadyNotifyOnRisk, trafficLinks, selectedTrafficLinkId, deepSeekAccounts, selectedDeepSeekAccountId, widgets, taskCapsuleEnabled
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        claudeDesktopOnly = try c.decodeIfPresent(Bool.self, forKey: .claudeDesktopOnly) ?? false
        allowOfficialQuotaFetch = try c.decodeIfPresent(Bool.self, forKey: .allowOfficialQuotaFetch) ?? false
        allowTrafficFetch = try c.decodeIfPresent(Bool.self, forKey: .allowTrafficFetch) ?? true
        refreshIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 300
        includeCacheReads = try c.decodeIfPresent(Bool.self, forKey: .includeCacheReads) ?? false
        quotaBarStyle = try c.decodeIfPresent(QuotaBarStyle.self, forKey: .quotaBarStyle) ?? .segmented
        widgetMaterial = try c.decodeIfPresent(WidgetMaterialStyle.self, forKey: .widgetMaterial) ?? .liquidGlass
        updateRepoURL = try c.decodeIfPresent(String.self, forKey: .updateRepoURL) ?? "https://github.com/chenzhanyi/ai-quota-desktop-widgets.git"
        autoCheckUpdatesOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdatesOnLaunch) ?? true
        claudeReadyAutoCheckOnNetworkChange = try c.decodeIfPresent(Bool.self, forKey: .claudeReadyAutoCheckOnNetworkChange) ?? true
        claudeReadyNotifyOnRisk = try c.decodeIfPresent(Bool.self, forKey: .claudeReadyNotifyOnRisk) ?? true
        trafficLinks = try c.decodeIfPresent([TrafficLinkConfig].self, forKey: .trafficLinks) ?? []
        selectedTrafficLinkId = try c.decodeIfPresent(UUID.self, forKey: .selectedTrafficLinkId)
        deepSeekAccounts = try c.decodeIfPresent([DeepSeekAccountConfig].self, forKey: .deepSeekAccounts) ?? []
        selectedDeepSeekAccountId = try c.decodeIfPresent(UUID.self, forKey: .selectedDeepSeekAccountId)
        widgets = try c.decodeIfPresent([WidgetInstance].self, forKey: .widgets) ?? []
        taskCapsuleEnabled = try c.decodeIfPresent(Bool.self, forKey: .taskCapsuleEnabled) ?? true
    }

    var activeTrafficLink: TrafficLinkConfig? {
        if let id = selectedTrafficLinkId, let found = trafficLinks.first(where: { $0.id == id }) {
            return found
        }
        return trafficLinks.first
    }

    var activeDeepSeekAccount: DeepSeekAccountConfig? {
        if let id = selectedDeepSeekAccountId, let found = deepSeekAccounts.first(where: { $0.id == id }) {
            return found
        }
        return deepSeekAccounts.first
    }

    static let maxSafeConfiguredAmount: Double = 1_000_000.0

    static func sanitizeNonNegative(_ value: Double?, fallback: Double, maxValue: Double = maxSafeConfiguredAmount) -> Double {
        guard let v = value, v.isFinite else { return fallback }
        return min(maxValue, max(0.0, v))
    }

    static func sanitizeOptionalPositive(_ value: Double?, maxValue: Double = maxSafeConfiguredAmount) -> Double? {
        guard let v = value, v.isFinite, v > 0 else { return nil }
        return min(maxValue, v)
    }

    static func defaultInitial() -> AppSettings {
        var settings = AppSettings()
        settings.widgets = [
            WidgetInstance(provider: .claude, size: .medium),
            WidgetInstance(provider: .codex, size: .small),
            WidgetInstance(provider: .antigravity, size: .small),
            WidgetInstance(provider: .traffic, size: .small),
            WidgetInstance(provider: .overview, size: .medium),
        ]
        return settings
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
