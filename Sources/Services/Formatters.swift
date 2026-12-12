import Foundation

enum Formatters {
    static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        return f
    }()

    static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static let timeOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let isoFormatterPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static let chinaDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        return f
    }()

    static func parseISO(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        return isoFormatterWithFractional.date(from: str) ?? isoFormatterPlain.date(from: str)
    }

    static func tokens(_ value: Int64) -> String {
        let absVal = Double(abs(value))
        let sign = value < 0 ? "-" : ""
        if absVal >= 1_000_000_000 {
            return String(format: "%@%.2fB", sign, absVal / 1_000_000_000.0)
        } else if absVal >= 100_000_000 {
            return String(format: "%@%.0fM", sign, absVal / 1_000_000.0)
        } else if absVal >= 1_000_000 {
            return String(format: "%@%.1fM", sign, absVal / 1_000_000.0)
        } else if absVal >= 10_000 {
            return String(format: "%@%.1fK", sign, absVal / 1_000.0)
        } else if absVal >= 1_000 {
            return String(format: "%@%.2fK", sign, absVal / 1_000.0)
        } else {
            return "\(value)"
        }
    }

    static func percent(_ value: Double) -> String {
        if value >= 100 { return "100%" }
        if value <= 0 { return "0%" }
        if value < 10 && value != floor(value) {
            return String(format: "%.1f%%", value)
        }
        return String(format: "%.0f%%", value.rounded())
    }

    static func dataGB(_ gb: Double) -> String {
        if gb >= 100 {
            return String(format: "%.1f GB", gb)
        } else if gb >= 1.0 {
            return String(format: "%.2f GB", gb)
        } else if gb > 0 {
            return String(format: "%.0f MB", gb * 1024.0)
        } else {
            return "0 MB"
        }
    }

    static func currency(_ amount: Double, symbol: String) -> String {
        if abs(amount) >= 1000 {
            return String(format: "%@%.1f", symbol, amount)
        }
        return String(format: "%@%.2f", symbol, amount)
    }

    static let monthDayChineseFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日"
        f.locale = Locale(identifier: "zh_Hant_TW")
        return f
    }()

    static let monthDayEnglishFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func localizedMonthDay(_ date: Date) -> String {
        switch L10n.current {
        case .en: return monthDayEnglishFormatter.string(from: date)
        case .zhHant, .zhHans: return monthDayChineseFormatter.string(from: date)
        }
    }

    /// 對齊參考圖的重置文案：24 小時內顯示「34 分鐘後重置 / Resets in 34m」，超過 24 小時顯示「12月15日 重置 / Resets Dec 15」
    static func quotaResetPhrase(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return L("即將重置", "即将重置", "Resetting") }
        let mins = Int(delta / 60)
        let hours = mins / 60
        if hours < 24 {
            if hours >= 1 {
                let remM = mins % 60
                return remM > 0
                    ? L("\(hours) 小時 \(remM) 分後重置", "\(hours) 小时 \(remM) 分后重置", "Resets in \(hours)h \(remM)m")
                    : L("\(hours) 小時後重置", "\(hours) 小时后重置", "Resets in \(hours)h")
            } else {
                let m = max(1, mins)
                return L("\(m) 分鐘後重置", "\(m) 分钟后重置", "Resets in \(m)m")
            }
        } else {
            let md = localizedMonthDay(date)
            return L("\(md) 重置", "\(md) 重置", "Resets \(md)")
        }
    }

    static func resetCountdown(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return L("重置時間未知", "重置时间未知", "Reset time unknown") }
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return L("即將重置", "即将重置", "Resetting soon") }
        let mins = Int(delta / 60)
        let hours = mins / 60
        let days = hours / 24
        if days >= 1 {
            let remH = hours % 24
            return remH > 0
                ? L("\(days) 天 \(remH) 小時後重置", "\(days) 天 \(remH) 小时后重置", "Resets in \(days)d \(remH)h")
                : L("\(days) 天後重置", "\(days) 天后重置", "Resets in \(days)d")
        } else if hours >= 1 {
            let remM = mins % 60
            return remM > 0
                ? L("\(hours) 小時 \(remM) 分後重置", "\(hours) 小时 \(remM) 分后重置", "Resets in \(hours)h \(remM)m")
                : L("\(hours) 小時後重置", "\(hours) 小时后重置", "Resets in \(hours)h")
        } else {
            let m = max(1, mins)
            return L("\(m) 分鐘後重置", "\(m) 分钟后重置", "Resets in \(m)m")
        }
    }

    static func shortReset(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return L("即將重置", "即将重置", "Soon") }
        let mins = Int(delta / 60)
        let hours = mins / 60
        let days = hours / 24
        if days >= 1 {
            return "\(days)d \(hours % 24)h"
        } else if hours >= 1 {
            return "\(hours)h \(mins % 60)m"
        } else {
            return "\(max(1, mins))m"
        }
    }

    /// 依已使用百分比與視窗總長度估算耗盡時間
    static func estimateDepletion(usedPercent: Double, windowMinutes: Int, resetsAt: Date?, now: Date = Date()) -> String? {
        guard let resetsAt, usedPercent >= 5.0 else { return nil }
        if usedPercent >= 100.0 { return L("已達上限", "已达上限", "Limit reached") }
        let totalSec = Double(windowMinutes) * 60.0
        let remainingSec = resetsAt.timeIntervalSince(now)
        guard remainingSec > 60, totalSec > remainingSec else { return nil }
        let elapsedSec = totalSec - remainingSec
        guard elapsedSec > 300 else { return nil } // 至少 5 分鐘才做線性推估
        let ratePerSec = usedPercent / elapsedSec
        guard ratePerSec > 0 else { return nil }
        let secsToFull = (100.0 - usedPercent) / ratePerSec
        if secsToFull >= remainingSec {
            return L("按目前速度可撐過重置", "按当前速度可撑过重置", "On pace through reset")
        }
        let h = secsToFull / 3600.0
        if h >= 24 {
            let dStr = String(format: "%.1f", h / 24.0)
            return L("按目前速度約 \(dStr) 天用完", "按当前速度约 \(dStr) 天用完", "~\(dStr)d left at current pace")
        } else if h >= 1 {
            let hStr = String(format: "%.1f", h)
            return L("按目前速度約 \(hStr) 小時用完", "按当前速度约 \(hStr) 小时用完", "~\(hStr)h left at current pace")
        } else {
            let mStr = String(format: "%.0f", max(1, secsToFull / 60.0))
            return L("按目前速度約 \(mStr) 分鐘用完", "按当前速度约 \(mStr) 分钟用完", "~\(mStr)m left at current pace")
        }
    }

    static func relativeTime(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return L("尚未更新", "尚未更新", "Never updated") }
        let delta = Int(now.timeIntervalSince(date))
        if delta < 45 { return L("剛剛", "刚刚", "Just now") }
        if delta < 3600 {
            let m = delta / 60
            return L("\(m) 分鐘前", "\(m) 分钟前", "\(m)m ago")
        }
        if delta < 86400 {
            let h = delta / 3600
            return L("\(h) 小時前", "\(h) 小时前", "\(h)h ago")
        }
        let d = delta / 86400
        return L("\(d) 天前", "\(d) 天前", "\(d)d ago")
    }

    static func prettyModelName(_ raw: String) -> String {
        if raw.isEmpty { return L("未知模型", "未知模型", "Unknown Model") }
        return raw
    }

    static func parseUsageGB(_ raw: String) -> Double {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let numStr = s.filter { "0123456789.".contains($0) }
        guard let val = Double(numStr) else { return 0 }
        if s.contains("TB") { return val * 1024.0 }
        if s.contains("GB") || s.contains("G") { return val }
        if s.contains("MB") || s.contains("M") { return val / 1024.0 }
        if s.contains("KB") || s.contains("K") { return val / (1024.0 * 1024.0) }
        return val
    }
}
