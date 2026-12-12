import Foundation
import SwiftUI

enum ClaudeReadyGrade: String, Codable, Equatable {
    case ready
    case caution
    case blocked
    case unknown

    var badgeLabel: String {
        switch self {
        case .ready: return L("安全", "安全", "Ready")
        case .caution: return L("謹慎", "谨慎", "Caution")
        case .blocked: return L("高危", "高危", "Blocked")
        case .unknown: return L("待測", "待测", "Idle")
        }
    }

    var fullLabel: String {
        switch self {
        case .ready: return L("環境安全", "环境安全", "Claude Ready")
        case .caution: return L("可用但有風險", "可用但有风险", "Use Caution")
        case .blocked: return L("不建議連線", "不建议连接", "Not Ready")
        case .unknown: return L("尚未檢測", "尚未检测", "Not Checked")
        }
    }

    var tintColor: Color {
        switch self {
        case .ready: return Color(hex: 0x22C55E)
        case .caution: return Color(hex: 0xF59E0B)
        case .blocked: return Color(hex: 0xEF4444)
        case .unknown: return Color(hex: 0x94A3B8)
        }
    }
}

enum ClaudeReadyCheckStatus: String, Codable, Equatable {
    case pass
    case warn
    case fail
    case info

    var tintColor: Color {
        switch self {
        case .pass: return Color(hex: 0x22C55E)
        case .warn: return Color(hex: 0xF59E0B)
        case .fail: return Color(hex: 0xEF4444)
        case .info: return Color(hex: 0x38BDF8)
        }
    }

    var sfSymbol: String {
        switch self {
        case .pass: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }
}

enum ClaudeReadyIPCategory: String, Codable, Equatable {
    case residentialISP
    case businessOrEdu
    case datacenter
    case warpOrProxy
    case unknown

    var shortLabel: String {
        switch self {
        case .residentialISP: return L("住宅 ISP", "住宅 ISP", "ISP")
        case .businessOrEdu: return L("商業／骨幹", "商业／骨干", "Business")
        case .datacenter: return L("機房 VPS", "机房 VPS", "Datacenter")
        case .warpOrProxy: return L("WARP/代理", "WARP/代理", "Proxy")
        case .unknown: return L("未知屬性", "未知属性", "Unknown")
        }
    }

    var fullLabel: String {
        switch self {
        case .residentialISP: return L("住宅／本地寬頻 ISP", "住宅／本地宽带 ISP", "Residential / Eyeball ISP")
        case .businessOrEdu: return L("商業／國際骨幹網路", "商业／国际骨干网络", "Business / Transit Carrier")
        case .datacenter: return L("雲端機房／VPS 出口", "云端机房／VPS 出口", "Datacenter / Cloud VPS")
        case .warpOrProxy: return L("Cloudflare WARP／共享代理", "Cloudflare WARP／共享代理", "WARP / Shared Proxy")
        case .unknown: return L("未能辨識網路屬性", "未能识别网络属性", "Unclassified Network")
        }
    }
}

struct ClaudeReadyCheckItem: Identifiable, Codable, Equatable {
    var id: String
    var status: ClaudeReadyCheckStatus
    var detail: String = ""
    /// 供三語即時切換的結構化額外參數（避免切換語言時殘留舊語系文字）
    var metaA: String = ""
    var metaB: String = ""

    /// 供中號卡片 2×3 膠囊網格顯示的精簡名稱（即時依目前語系回傳）
    var shortTitle: String {
        switch id {
        case "region": return L("地區合規", "地区合规", "Region")
        case "ipType": return L("IP 純淨", "IP 纯净", "IP Purity")
        case "cfShield": return L("無 CF 盾", "无 CF 盾", "No Shield")
        case "routing": return L("分流一致", "分流一致", "Routing")
        case "ipv6Dns": return L("IPv6/DNS", "IPv6/DNS", "IPv6/DNS")
        case "drift": return L("出口穩定", "出口稳定", "Stability")
        case "env": return L("環境一致", "环境一致", "Env Sync")
        case "service": return L("官方狀態", "官方状态", "Anthropic")
        default: return id
        }
    }

    /// 供大號卡片與彈窗顯示的完整檢項標題
    var title: String {
        switch id {
        case "region": return L("出口地區合規性", "出口地区合规性", "Egress Region")
        case "ipType": return L("IP 屬性與黑名單", "IP 属性与黑名单", "IP Purity & ASN")
        case "cfShield": return L("Cloudflare 防護盾", "Cloudflare 防护盾", "Cloudflare Shield")
        case "routing": return L("API 連通與分流比對", "API 连通与分流比对", "API & Egress Routing")
        case "ipv6Dns": return L("IPv6 與系統 DNS 防洩漏", "IPv6 与系统 DNS 防泄露", "IPv6 & DNS Leak")
        case "drift": return L("歷史出口穩定度", "历史出口稳定度", "Egress Stability")
        case "env": return L("時區與終端代理同步", "时区与终端代理同步", "Timezone & CLI Proxy")
        case "service": return L("Anthropic 官方服務", "Anthropic 官方服务", "Anthropic Status")
        default: return id
        }
    }

    /// 依結構化狀態與參數動態生成目前語系的簡潔結論（切換語言立即生效）
    var localizedSummary: String {
        switch id {
        case "region":
            switch status {
            case .pass: return L("支援地區（\(metaA)\(metaB.isEmpty ? "" : " · \(metaB)")）", "支持地区（\(metaA)\(metaB.isEmpty ? "" : " · \(metaB)")）", "Supported (\(metaA)\(metaB.isEmpty ? "" : " · \(metaB)"))")
            case .fail:
                if metaA.isEmpty {
                    return L("無法連線至 claude.ai", "无法连接至 claude.ai", "Cannot reach claude.ai")
                }
                return L("受限地區（\(metaA)）禁止登入", "受限地区（\(metaA)）禁止登录", "Restricted region (\(metaA))")
            default:
                return L("地區不明（\(metaA)）", "地区不明（\(metaA)）", "Unknown region (\(metaA))")
            }
        case "ipType":
            if !metaB.isEmpty && status == .fail {
                return L("命中黑名單（\(metaB)）", "命中黑名单（\(metaB)）", "DNSBL listed (\(metaB))")
            }
            if let cat = ClaudeReadyIPCategory(rawValue: metaA) {
                return cat.fullLabel
            }
            return detail.isEmpty ? L("無法判定", "无法判定", "Unknown") : detail
        case "cfShield":
            switch status {
            case .pass: return L("直通無驗證盾（HTTP \(metaA)）", "直通无验证盾（HTTP \(metaA)）", "Clear (HTTP \(metaA))")
            case .fail: return L("觸發 Cloudflare 盾／攔截（HTTP \(metaA)）", "触发 Cloudflare 盾／拦截（HTTP \(metaA)）", "Cloudflare Challenge / Block (\(metaA))")
            default: return L("回應異常（HTTP \(metaA)）", "响应异常（HTTP \(metaA)）", "Unexpected HTTP \(metaA)")
            }
        case "routing":
            switch status {
            case .pass: return L("API 可達（\(metaA)ms）· 網頁與通用出口一致", "API 可达（\(metaA)ms）· 网页与通用出口一致", "API reachable (\(metaA)ms) · Web & CF match")
            case .info: return L("API 可達（\(metaA)ms）· 通用對比端點缺值", "API 可达（\(metaA)ms）· 通用对比端点缺值", "API reachable (\(metaA)ms) · CF trace missing")
            case .warn: return L("API 可達 · 網頁與通用出口不同（\(metaA)）", "API 可达 · 网页与通用出口不同（\(metaA)）", "API OK · Web vs CF egress differ (\(metaA))")
            default: return L("API 連線失敗或逾時", "API 连接失败或超时", "api.anthropic.com unreachable")
            }
        case "ipv6Dns":
            switch status {
            case .pass: return L("無公網 IPv6 與國內直連 DNS 風險", "无公网 IPv6 与国内直连 DNS 风险", "No IPv6 or domestic DNS leak")
            case .warn:
                if metaA == "both" {
                    return L("偵測到公網 IPv6 且使用國內直連 DNS", "检测到公网 IPv6 且使用国内直连 DNS", "Public IPv6 & domestic DNS active")
                } else if metaA == "ipv6" {
                    return L("本機啟用了公網 IPv6，建議關閉防洩漏", "本机启用了公网 IPv6，建议关闭防泄露", "Public IPv6 active (disable advised)")
                } else {
                    return L("系統 DNS 含國內直連（\(metaB)）", "系统 DNS 含国内直连（\(metaB)）", "Domestic DNS detected (\(metaB))")
                }
            default: return L("檢查異常", "检查异常", "Check unavailable")
            }
        case "drift":
            switch status {
            case .pass:
                return metaA == "pinned"
                    ? L("與已鎖定基準出口完全一致", "与已锁定基准出口完全一致", "Matches pinned baseline")
                    : L("出口穩定（與近期紀錄一致）", "出口稳定（与近期记录一致）", "Stable vs recent egress")
            case .warn:
                if metaA == "country" {
                    return L("出口國家漂移（\(metaB)）", "出口国家漂移（\(metaB)）", "Country drifted (\(metaB))")
                } else if metaA == "hop" {
                    return L("24 小時內頻繁切換出口（\(metaB)）", "24 小时内频繁切换出口（\(metaB)）", "Frequent IP hops (\(metaB))")
                } else {
                    return L("出口屬性變化（\(metaB)）", "出口属性变化（\(metaB)）", "Egress changed (\(metaB))")
                }
            default:
                return L("首次紀錄，已設為參考基準", "首次记录，已设为参考基准", "First check recorded as baseline")
            }
        case "env":
            switch status {
            case .pass: return L("時區 \(metaA) 與終端代理正常", "时区 \(metaA) 与终端代理正常", "Timezone \(metaA) & CLI OK")
            case .warn:
                if metaA == "cliProxy" {
                    return L("系統代理已開但未見 TUN／終端代理變數", "系统代理已开但未见 TUN／终端代理变量", "System proxy on, no TUN/shell env")
                }
                return L("系統時區 \(metaA) 與出口 \(metaB) 不同步", "系统时区 \(metaA) 与出口 \(metaB) 不同步", "Timezone \(metaA) ≠ egress \(metaB)")
            default:
                return L("時區 \(metaA)", "时区 \(metaA)", "Timezone \(metaA)")
            }
        case "service":
            switch status {
            case .pass: return L("Anthropic 各服務運作正常", "Anthropic 各服务运行正常", "All systems operational")
            case .warn: return L("官方回報部分異常（\(metaA)）", "官方回报部分异常（\(metaA)）", "Degraded (\(metaA))")
            case .fail: return L("官方回報重大故障（\(metaA)）", "官方回报重大故障（\(metaA)）", "Major outage (\(metaA))")
            default: return L("未能取得狀態頁", "未能获取状态页", "Status page unreachable")
            }
        default:
            return detail
        }
    }
}

struct ClaudeReadyEgressRecord: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date
    var ip: String
    var countryCode: String
    var colo: String
    var asn: String?
    var orgName: String?
    var category: ClaudeReadyIPCategory

    var maskedIP: String {
        if ip.contains(":") {
            let parts = ip.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count >= 4 {
                return "\(parts.prefix(3).joined(separator: ":"))::…"
            }
            return ip
        }
        let parts = ip.split(separator: ".")
        if parts.count == 4 {
            return "\(parts[0]).\(parts[1]).\(parts[2]).*"
        }
        return ip
    }
}

struct ClaudeReadySnapshot: Codable, Equatable {
    var grade: ClaudeReadyGrade = .unknown
    var score: Int = 0
    var egressIP: String = ""
    var countryCode: String = ""
    var colo: String = ""
    var asn: String? = nil
    var orgName: String? = nil
    var ipCategory: ClaudeReadyIPCategory = .unknown
    var isWarp: Bool = false
    var cfChallenged: Bool = false
    var claudeHTTPStatus: Int? = nil
    var claudeLatencyMs: Int? = nil
    var apiReachable: Bool = false
    var apiLatencyMs: Int? = nil
    var routingConsistent: Bool = true
    var generalEgressIP: String? = nil
    var ipv6PublicDetected: Bool = false
    var ipv6Addresses: [String] = []
    var systemDNSServers: [String] = []
    var domesticDNSDetected: Bool = false
    var proxySummary: String = ""
    var shellProxyConfigured: Bool = false
    var tunActive: Bool = false
    var systemProxyEnabled: Bool = false
    var systemTimezone: String = TimeZone.current.identifier
    var timezoneMatchesCountry: Bool = true
    var dnsblListed: Bool = false
    var dnsblHits: [String] = []
    var driftDetected: Bool = false
    var isBaselinePinned: Bool = false
    var baselineEgress: ClaudeReadyEgressRecord? = nil
    var anthropicStatusIndicator: String? = nil
    var anthropicStatusDescription: String? = nil
    var checks: [ClaudeReadyCheckItem] = []
    var recentHistory: [ClaudeReadyEgressRecord] = []
    var checkedAt: Date? = nil
    var isChecking: Bool = false
    var errorMessage: String? = nil

    var isAvailable: Bool {
        checkedAt != nil && !egressIP.isEmpty
    }

    /// 明確區分「未執行」與「已執行但檢測失敗（逾時／斷網）」
    var hasFailedCheck: Bool {
        checkedAt != nil && egressIP.isEmpty
    }

    var maskedEgressIP: String {
        guard !egressIP.isEmpty else { return "—" }
        return ClaudeReadyEgressRecord(
            timestamp: checkedAt ?? Date(),
            ip: egressIP,
            countryCode: countryCode,
            colo: colo,
            asn: asn,
            orgName: orgName,
            category: ipCategory
        ).maskedIP
    }

    /// 供中號卡片顯示的核心 6 檢項
    var coreChecks6: [ClaudeReadyCheckItem] {
        let wanted = ["region", "ipType", "cfShield", "routing", "ipv6Dns", "drift"]
        return wanted.compactMap { key in checks.first(where: { $0.id == key }) }
    }

    var compactOrgLine: String {
        let parts: [String] = [asn, orgName].compactMap { s in
            guard let s, !s.isEmpty else { return nil }
            return s
        }
        return parts.isEmpty ? ipCategory.shortLabel : parts.joined(separator: " ")
    }
}
