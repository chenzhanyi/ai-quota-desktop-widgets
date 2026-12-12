import Foundation

/// 使用者選擇的介面語言（可即時切換，無須重啟 App）
enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en

    var id: String { rawValue }

    /// 供設定頁分段選擇器顯示的精簡標籤（確保三語皆不換行）
    var pickerLabel: String {
        switch self {
        case .system: return L("跟隨系統", "跟随系统", "Auto")
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        }
    }

    var resolved: ResolvedLanguage {
        switch self {
        case .zhHans: return .zhHans
        case .zhHant: return .zhHant
        case .en: return .en
        case .system: return L10n.detectSystemLanguage()
        }
    }
}

enum ResolvedLanguage: String, Equatable {
    case zhHant
    case zhHans
    case en
}

enum L10n {
    private static let lock = NSLock()
    private static var _resolved: ResolvedLanguage = detectSystemLanguage()

    static var current: ResolvedLanguage {
        lock.lock()
        defer { lock.unlock() }
        return _resolved
    }

    static func apply(_ language: AppLanguage) {
        let r = language.resolved
        lock.lock()
        _resolved = r
        lock.unlock()
    }

    static func detectSystemLanguage() -> ResolvedLanguage {
        for raw in Locale.preferredLanguages {
            let lower = raw.lowercased()
            if lower.hasPrefix("zh") {
                if lower.contains("hans") || lower.contains("cn") || lower.contains("sg") {
                    return .zhHans
                }
                return .zhHant
            }
            if lower.hasPrefix("en") {
                return .en
            }
        }
        return .zhHant
    }

    /// 動態將已快取的額度視窗名稱轉為目前語言（切換語言立即生效，無須等待重刷）
    static func localizedWindowLabel(_ raw: String) -> String {
        switch raw {
        case "5 小時限額", "5 小时限额", "5h Limit":
            return L("5 小時限額", "5 小时限额", "5h Limit")
        case "每週限額", "每周限额", "Weekly Limit":
            return L("每週限額", "每周限额", "Weekly Limit")
        case "每週共用限額", "每周共用限额", "Weekly Shared Limit":
            return L("每週共用限額", "每周共用限额", "Weekly Limit")
        case "每週剩餘", "每周剩余", "Weekly Left":
            return L("每週剩餘", "每周剩余", "Weekly")
        case "5 小時剩餘", "5 小时剩余", "5h Left":
            return L("5 小時剩餘", "5 小时剩余", "5h")
        default:
            if raw.hasPrefix("每週限額 · ") || raw.hasPrefix("每周限额 · ") || raw.hasPrefix("Weekly · ") {
                let suffix = raw.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
                return L("每週限額 · \(suffix)", "每周限额 · \(suffix)", "Weekly · \(suffix)")
            }
            if raw.hasSuffix(" 天限額") || raw.hasSuffix(" 天限额") {
                let num = raw.components(separatedBy: " ").first ?? ""
                return L("\(num) 天限額", "\(num) 天限额", "\(num)d Limit")
            }
            if raw.hasSuffix(" 小時限額") || raw.hasSuffix(" 小时限额") {
                let num = raw.components(separatedBy: " ").first ?? ""
                return L("\(num) 小時限額", "\(num) 小时限额", "\(num)h Limit")
            }
            return raw
        }
    }

    /// 動態將 eSIM / 套餐狀態轉為目前語言
    static func localizedTrafficStatus(_ raw: String) -> String {
        switch raw {
        case "未下載", "未下载", "Not Downloaded": return L("未下載", "未下载", "Not Downloaded")
        case "已下載", "已下载", "Downloaded": return L("已下載", "已下载", "Downloaded")
        case "未安裝", "未安装", "Not Installed": return L("未安裝", "未安装", "Pending")
        case "已安裝", "已安装", "Installed": return L("已安裝", "已安装", "Installed")
        case "已啟用", "已启用", "Enabled": return L("已啟用", "已启用", "Enabled")
        case "已禁用", "已停用", "Disabled": return L("已停用", "已停用", "Disabled")
        case "已刪除", "已删除", "Deleted": return L("已刪除", "已删除", "Removed")
        case "未啟用", "未启用", "Inactive": return L("未啟用", "未启用", "Inactive")
        case "使用中", "Active": return L("使用中", "使用中", "Active")
        case "已用完", "Depleted": return L("已用完", "已用完", "Depleted")
        case "已過期", "已过期", "已到期", "Expired": return L("已過期", "已过期", "Expired")
        case "未設定", "未设置", "Not Set": return L("未設定", "未设置", "Not Set")
        case "未設定連結", "未设置链接", "No Link": return L("未設定連結", "未设置链接", "No Link")
        case "已連線", "已连接", "Connected": return L("已連線", "已连接", "Connected")
        case "已擷取", "已获取", "Fetched": return L("已擷取", "已获取", "Fetched")
        case "查詢成功", "查询成功", "OK": return L("查詢成功", "查询成功", "OK")
        case "有效", "Valid": return L("有效", "有效", "Active")
        case "未知", "Unknown": return L("未知", "未知", "Unknown")
        default: return raw
        }
    }

    /// 動態將資料來源備註轉為目前語言（切換語言立即生效）
    static func localizedSourceNote(_ raw: String) -> String {
        switch raw {
        case "示範資料", "示例数据", "Demo Data":
            return L("示範資料", "示例数据", "Demo Data")
        case "Anthropic 官方 OAuth 用量介面（唯讀）", "Anthropic 官方 OAuth 用量接口（只读）", "Anthropic OAuth Usage API (Read-only)":
            return L("Anthropic 官方 OAuth 用量介面（唯讀）", "Anthropic 官方 OAuth 用量接口（只读）", "Anthropic OAuth Usage API (Read-only)")
        case "OpenAI 官方用量介面（唯讀）", "OpenAI 官方用量接口（只读）", "OpenAI Usage API (Read-only)":
            return L("OpenAI 官方用量介面（唯讀）", "OpenAI 官方用量接口（只读）", "OpenAI Usage API (Read-only)")
        case "官方 Antigravity CLI（agy usage --json）", "Official Antigravity CLI (agy usage --json)":
            return L("官方 Antigravity CLI（agy usage --json）", "官方 Antigravity CLI（agy usage --json）", "Official CLI (agy usage --json)")
        case "官方 Antigravity CLI（agy usage）", "Official Antigravity CLI (agy usage)":
            return L("官方 Antigravity CLI（agy usage）", "官方 Antigravity CLI（agy usage）", "Official CLI (agy usage)")
        case "Claude 桌面版 plan-usage-history.json（本機唯讀）", "Claude 桌面版 plan-usage-history.json（本地只读）", "Claude Desktop Local Cache (Read-only)":
            return L("Claude 桌面版 plan-usage-history.json（本機唯讀）", "Claude 桌面版 plan-usage-history.json（本地只读）", "Claude Desktop Cache (Read-only)")
        case "本機 ~/.codex/sessions 紀錄", "本地 ~/.codex/sessions 记录", "Local ~/.codex/sessions":
            return L("本機 ~/.codex/sessions 紀錄", "本地 ~/.codex/sessions 记录", "Local ~/.codex/sessions")
        default:
            return raw
        }
    }

    /// 動態將模型耗盡推估即時以目前語言重算（切換語言立即可見；已過重置時間的視窗回傳 nil）
    static func localizedDepletion(_ win: QuotaWindow, now: Date = Date()) -> String? {
        if win.isExpired(at: now) {
            return nil
        }
        if let fresh = Formatters.estimateDepletion(
            usedPercent: win.usedPercent,
            windowMinutes: win.windowMinutes,
            resetsAt: win.resetsAt,
            now: now
        ) {
            return fresh
        }
        guard let raw = win.depletionEstimate else { return nil }
        if raw.contains("撐過重置") || raw.contains("撑过重置") || raw.contains("On pace") {
            return L("按目前速度可撐過重置", "按当前速度可撑过重置", "On pace through reset")
        }
        if raw.contains("已達上限") || raw.contains("已达上限") || raw.contains("Limit reached") {
            return L("已達上限", "已达上限", "Limit reached")
        }
        return raw
    }
}

/// 精簡三語直出函式（繁體中文、简体中文、English）
@inline(__always)
func L(_ zhHant: String, _ zhHans: String, _ en: String) -> String {
    switch L10n.current {
    case .zhHant: return zhHant
    case .zhHans: return zhHans
    case .en: return en
    }
}
