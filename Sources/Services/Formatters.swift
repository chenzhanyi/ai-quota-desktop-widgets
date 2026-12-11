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

    /// 對齊參考圖的重置文案：24 小時內顯示「34 分鐘後重置 / 2 小時 17 分後重置」，超過 24 小時顯示「12月15日 重置」
    static func quotaResetPhrase(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return "即將重置" }
        let mins = Int(delta / 60)
        let hours = mins / 60
        if hours < 24 {
            if hours >= 1 {
                let remM = mins % 60
                return remM > 0 ? "\(hours) 小時 \(remM) 分後重置" : "\(hours) 小時後重置"
            } else {
                return "\(max(1, mins)) 分鐘後重置"
            }
        } else {
            return "\(monthDayChineseFormatter.string(from: date)) 重置"
        }
    }

    static func resetCountdown(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "重置時間未知" }
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return "即將重置" }
        let mins = Int(delta / 60)
        let hours = mins / 60
        let days = hours / 24
        if days >= 1 {
            let remH = hours % 24
            return remH > 0 ? "\(days) 天 \(remH) 小時後重置" : "\(days) 天後重置"
        } else if hours >= 1 {
            let remM = mins % 60
            return remM > 0 ? "\(hours) 小時 \(remM) 分後重置" : "\(hours) 小時後重置"
        } else {
            return "\(max(1, mins)) 分鐘後重置"
        }
    }

    static func shortReset(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return "即將重置" }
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
        if usedPercent >= 100.0 { return "已達上限" }
        let totalSec = Double(windowMinutes) * 60.0
        let remainingSec = resetsAt.timeIntervalSince(now)
        guard remainingSec > 60, totalSec > remainingSec else { return nil }
        let elapsedSec = totalSec - remainingSec
        guard elapsedSec > 300 else { return nil } // 至少 5 分鐘才做線性推估
        let ratePerSec = usedPercent / elapsedSec
        guard ratePerSec > 0 else { return nil }
        let secsToFull = (100.0 - usedPercent) / ratePerSec
        if secsToFull >= remainingSec {
            return "按目前速度可撐過重置"
        }
        let h = secsToFull / 3600.0
        if h >= 24 {
            return String(format: "按目前速度約 %.1f 天用完", h / 24.0)
        } else if h >= 1 {
            return String(format: "按目前速度約 %.1f 小時用完", h)
        } else {
            return String(format: "按目前速度約 %.0f 分鐘用完", max(1, secsToFull / 60.0))
        }
    }

    static func relativeTime(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "尚未更新" }
        let delta = Int(now.timeIntervalSince(date))
        if delta < 45 { return "剛剛" }
        if delta < 3600 { return "\(delta / 60) 分鐘前" }
        if delta < 86400 { return "\(delta / 3600) 小時前" }
        return "\(delta / 86400) 天前"
    }

    static func prettyModelName(_ raw: String) -> String {
        if raw.isEmpty { return "未知模型" }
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
