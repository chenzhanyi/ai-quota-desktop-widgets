import CFNetwork
import Darwin
import Foundation
import Network

// MARK: - Built-in Local Knowledge Base (Zero External Third-Party Aggregator Websites)

enum ClaudeReadyKnowledgeBase {
    /// Anthropic 官方未開放／高風險受限國家地區（ISO 3166-1 alpha-2）
    static let restrictedCountries: Set<String> = [
        "CN", "HK", "MO", "RU", "BY", "KP", "IR", "SY", "CU", "AF", "MM", "VE", "SD", "SS", "LY", "YE", "SO", "CF", "ER", "ZW"
    ]

    /// 常見雲端機房／VPS／託管商 ASN 清單
    static let datacenterASNs: Set<String> = [
        "AS16509", "AS14618", "AS38895",           // Amazon AWS
        "AS15169", "AS396982", "AS19527",          // Google Cloud
        "AS8075", "AS8068",                        // Microsoft Azure
        "AS14061",                                 // DigitalOcean
        "AS20473",                                 // Vultr / Choopa
        "AS63949",                                 // Linode / Akamai Cloud
        "AS24940",                                 // Hetzner
        "AS16276",                                 // OVHcloud
        "AS31898",                                 // Oracle Cloud
        "AS45102", "AS37963",                      // Alibaba Cloud
        "AS132203", "AS45090",                     // Tencent Cloud
        "AS136907",                                // Huawei Cloud
        "AS12876",                                 // Scaleway
        "AS51167", "AS40021",                      // Contabo
        "AS53667",                                 // FranTech / BuyVM
        "AS25820",                                 // IT7 / BandwagonHost
        "AS36352",                                 // ColoCrossing / RackNerd
        "AS47583",                                 // Hostinger
        "AS60781", "AS28753", "AS16265",           // Leaseweb
        "AS36007",                                 // Kamatera
        "AS9009",                                  // M247
        "AS212238", "AS60068",                     // Datacamp / CDN77
        "AS62240",                                 // Clouvider
        "AS8100",                                  // QuadraNet
        "AS906",                                   // DMIT
        "AS21859",                                 // Zenlayer
        "AS46562",                                 // Performive
        "AS32244",                                 // Liquid Web
        "AS22612",                                 // Namecheap
        "AS398101",                                // GoDaddy
        "AS197540",                                // netcup
        "AS51852",                                 // Private Layer
        "AS62904",                                 // Eonix
        "AS14987",                                 // Rogers Hosting / Cloud
        "AS136787",                                // TEFINCOM / Nord Hosting
        "AS140292",                                // Sakura / Cloud
        "AS9370", "AS9371",                        // Sakura Internet
        "AS7506",                                  // GMO Internet
        "AS49981",                                 // WorldStream
        "AS29802",                                 // HVC / Hostwinds
        "AS174",                                   // Cogent
        "AS3257",                                  // GTT
        "AS20940",                                 // Akamai
        "AS3214", "AS9312", "AS4785",              // xTom
        "AS57695",                                 // Misaka
        "AS199524", "AS202422",                    // GCore
        "AS24115",                                 // Equinix
        "AS210644",                                // Kirino
        "AS138915",                                // Kaopu / Cloudie
        "AS35916",                                 // Multacom
        "AS63473",                                 // HostHatch
        "AS135377",                                // UCloud
        "AS137409",                                // GSL Networks
        "AS396356"                                 // Maxihost / Latitude
    ]

    /// 國際骨幹／跨國傳輸營運商 ASN（非本地家寬，亦非典型公有雲 VPS）
    static let transitCarrierASNs: Set<String> = [
        "AS58453",                                 // China Mobile International (CMI)
        "AS23764", "AS4809",                       // China Telecom Global / CN2
        "AS10099",                                 // China Unicom Global (CUG)
        "AS3491",                                  // PCCW Global
        "AS6939",                                  // Hurricane Electric
        "AS2914",                                  // NTT Global IP Network
        "AS1299",                                  // Arelion / Telia Carrier
        "AS3356",                                  // Lumen / Level3
        "AS4637",                                  // Telstra Global
        "AS6461",                                  // Zayo
        "AS9304",                                  // HGC Global Communications
        "AS9269"                                   // HKBN Enterprise
    ]

    /// 知名公共代理／VPN／WARP ASN
    static let proxyOrVPNASNs: Set<String> = [
        "AS13335", "AS209242",                     // Cloudflare WARP / Spectrum
        "AS198093",                                // Mullvad
        "AS209103",                                // Proton AG
        "AS39351",                                 // 31173 Services (Mullvad)
        "AS212238"                                 // Datacamp (NordVPN/Surfshark)
    ]

    /// 組織名稱中的機房／VPS 關鍵字
    static let datacenterKeywords: [String] = [
        "amazon", "aws", "google cloud", "google llc", "microsoft", "azure",
        "digitalocean", "vultr", "choopa", "linode", "akamai", "hetzner",
        "ovh", "oracle", "alibaba", "aliyun", "tencent", "huawei cloud",
        "scaleway", "contabo", "datacenter", "data center", "hosting",
        "cloud", "vps", "colocation", "colo", "server", "m247", "datacamp",
        "clouvider", "leaseweb", "frantech", "buyvm", "racknerd", "colocrossing",
        "bandwagon", "it7", "zenlayer", "dmit", "packethub", "cdn77",
        "quadranet", "kamatera", "hostinger", "netcup", "sakura", "gmo internet",
        "worldstream", "sharktech", "psychz", "cogent", "xtom", "misaka",
        "gcore", "equinix", "kirino", "layerstack", "krypt", "cloudie",
        "hosthatch", "ucloud", "clawcloud", "lightnode", "byteplus", "volcengine",
        "idc", "fastly", "cloudflare", "bunnyway", "dedipath", "greencloud"
    ]

    /// 國際骨幹／商業傳輸關鍵字（優先於住宅 ISP 判斷，避免將 CMI/CTG/CUG 誤判成家寬）
    static let transitCarrierKeywords: [String] = [
        "china mobile international", "cmi-int", "china telecom global", "china unicom global",
        "pccw global", "telstra global", "hurricane electric", "arelion", "telia carrier",
        "level 3", "zayo", "ntt america", "global ip network", "hgc global",
        "international", "transit", "backbone", "global communications"
    ]

    /// 組織名稱中的公共 VPN／代理關鍵字
    static let proxyKeywords: [String] = [
        "warp", "vpn", "proxy", "mullvad", "proton", "nordvpn", "surfshark",
        "expressvpn", "private internet access", "tor exit", "anonymizer"
    ]

    /// 組織名稱中的住宅／本地寬頻 ISP 關鍵字
    static let residentialISPKeywords: [String] = [
        "comcast", "xfinity", "verizon", "at&t", "charter", "spectrum", "cox",
        "t-mobile", "sprint", "centurylink", "lumen", "frontier", "optimum",
        "ntt", "kddi", "softbank", "ocn", "so-net", "biglobe", "j:com", "nuro",
        "singtel", "starhub", "m1 ", "myrepublic", "viewqwest",
        "chunghwa", "hinet", "taiwan mobile", "fareastone", "kbro",
        "bt ", "british telecommunications", "virgin media", "sky uk", "talktalk", "ee limited",
        "deutsche telekom", "vodafone", "o2 ", "1&1", "orange", "free sas", "sfr", "bouygues",
        "swisscom", "sunrise", "telstra", "optus", "tpg", "aussie broadband",
        "rogers", "bell canada", "telus", "shaw", "videotron",
        "kt corp", "sk broadband", "lg uplus", "dacom",
        "broadband", "fiber", "fibre", "cable", "telecom", "telecommunications",
        "mobile", "wireless", "communications", "isp", "residential", "internet service"
    ]

    /// 常見中國大陸直連公共／營運商 DNS
    static let domesticDNSServers: Set<String> = [
        "223.5.5.5", "223.6.6.6",
        "114.114.114.114", "114.114.115.115",
        "119.29.29.29", "182.254.116.116",
        "180.76.76.76", "1.2.4.8", "210.2.4.8",
        "101.226.4.6", "218.30.118.6", "123.125.81.6", "140.207.198.6"
    ]

    /// 常見國家代碼對應的預期 UTC 偏移範圍（小時，用於柔和比對本機時區與出口國家）
    static let countryUTCOffsetRange: [String: ClosedRange<Int>] = [
        "US": -10 ... -4,
        "CA": -8 ... -3,
        "MX": -8 ... -5,
        "BR": -5 ... -2,
        "GB": 0 ... 1,
        "IE": 0 ... 1,
        "PT": -1 ... 1,
        "FR": 1 ... 2,
        "DE": 1 ... 2,
        "NL": 1 ... 2,
        "CH": 1 ... 2,
        "IT": 1 ... 2,
        "ES": 0 ... 2,
        "SE": 1 ... 2,
        "NO": 1 ... 2,
        "PL": 1 ... 2,
        "FI": 2 ... 3,
        "IL": 2 ... 3,
        "AE": 4 ... 4,
        "IN": 5 ... 6,
        "TH": 7 ... 7,
        "VN": 7 ... 7,
        "SG": 8 ... 8,
        "MY": 8 ... 8,
        "TW": 8 ... 8,
        "PH": 8 ... 8,
        "HK": 8 ... 8,
        "MO": 8 ... 8,
        "CN": 8 ... 8,
        "JP": 9 ... 9,
        "KR": 9 ... 9,
        "AU": 8 ... 11,
        "NZ": 12 ... 13
    ]

    static func classifyIP(asn: String?, orgName: String?, isWarp: Bool) -> ClaudeReadyIPCategory {
        if isWarp {
            return .warpOrProxy
        }
        let normalizedASN = asn?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lowerOrg = orgName?.lowercased() ?? ""

        if !normalizedASN.isEmpty && proxyOrVPNASNs.contains(normalizedASN) {
            return .warpOrProxy
        }
        if proxyKeywords.contains(where: { lowerOrg.contains($0) }) {
            return .warpOrProxy
        }
        if !normalizedASN.isEmpty && datacenterASNs.contains(normalizedASN) {
            return .datacenter
        }
        if datacenterKeywords.contains(where: { lowerOrg.contains($0) }) {
            return .datacenter
        }
        if !normalizedASN.isEmpty && transitCarrierASNs.contains(normalizedASN) {
            return .businessOrEdu
        }
        if transitCarrierKeywords.contains(where: { lowerOrg.contains($0) }) {
            return .businessOrEdu
        }
        if residentialISPKeywords.contains(where: { lowerOrg.contains($0) }) {
            return .residentialISP
        }
        if !lowerOrg.isEmpty || !normalizedASN.isEmpty {
            return .businessOrEdu
        }
        return .unknown
    }

    static func timezoneMatches(countryCode: String, timeZone: TimeZone = .current) -> Bool {
        let cc = countryCode.uppercased()
        guard let range = countryUTCOffsetRange[cc] else { return true }
        let hours = Int(round(Double(timeZone.secondsFromGMT()) / 3600.0))
        return range.contains(hours)
    }

    /// 判斷是否為真實的 Spamhaus / DroneBL 黑名單回應（嚴格過濾 127.255.255.* 公共解析器錯誤碼，絕不誤報）
    static func isValidDNSBLHit(ipAnswer: String, zone: String) -> Bool {
        let trimmed = ipAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("127.") else { return false }
        if trimmed.hasPrefix("127.255.255.") {
            // Spamhaus 對開放公共解析器（如 1.1.1.1 / 8.8.8.8）回傳的查詢拒絕錯誤碼，非真實黑名單
            return false
        }
        let parts = trimmed.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts[0] == 127, parts[1] == 0, parts[2] == 0 else { return false }
        if zone.contains("spamhaus") {
            // 127.0.0.2–11 (SBL/XBL/PBL); 排除 127.0.0.10–11（PBL 為普通住宅家寬動態池，對 Claude 反而是好訊號！）
            return (2...9).contains(parts[3])
        }
        return parts[3] >= 2 && parts[3] <= 30
    }
}

// MARK: - Probe Input & Pure Deterministic Evaluator (Unit-Testable)

struct ClaudeReadyProbeInput {
    var egressIP: String = ""
    var countryCode: String = ""
    var colo: String = ""
    var isWarp: Bool = false
    var claudeTraceError: String? = nil
    var claudeLatencyMs: Int? = nil

    var claudeHTTPStatus: Int? = nil
    var cfChallenged: Bool = false

    var apiReachable: Bool = false
    var apiLatencyMs: Int? = nil

    var generalEgressIP: String? = nil
    var generalCountryCode: String? = nil

    var asn: String? = nil
    var orgName: String? = nil

    var dnsblHits: [String] = []

    var ipv6Addresses: [String] = []
    var systemDNSServers: [String] = []
    var systemProxyEnabled: Bool = false
    var tunActive: Bool = false
    var shellProxyConfigured: Bool = false
    var proxySummary: String = ""
    var systemTimeZone: TimeZone = .current

    var anthropicStatusIndicator: String? = nil
    var anthropicStatusDescription: String? = nil
}

enum ClaudeReadyEvaluator {
    static func evaluate(
        input: ClaudeReadyProbeInput,
        history: [ClaudeReadyEgressRecord],
        pinnedBaseline: ClaudeReadyEgressRecord?,
        now: Date = Date()
    ) -> ClaudeReadySnapshot {
        var snap = ClaudeReadySnapshot()
        snap.checkedAt = now
        snap.egressIP = input.egressIP
        snap.countryCode = input.countryCode.uppercased()
        snap.colo = input.colo.uppercased()
        snap.isWarp = input.isWarp
        snap.claudeLatencyMs = input.claudeLatencyMs
        snap.claudeHTTPStatus = input.claudeHTTPStatus
        snap.cfChallenged = input.cfChallenged
        snap.apiReachable = input.apiReachable
        snap.apiLatencyMs = input.apiLatencyMs
        snap.generalEgressIP = input.generalEgressIP
        snap.asn = input.asn
        snap.orgName = input.orgName
        snap.dnsblHits = input.dnsblHits
        snap.dnsblListed = !input.dnsblHits.isEmpty
        snap.ipv6Addresses = input.ipv6Addresses
        snap.ipv6PublicDetected = !input.ipv6Addresses.isEmpty
        snap.systemDNSServers = input.systemDNSServers
        snap.systemProxyEnabled = input.systemProxyEnabled
        snap.tunActive = input.tunActive
        snap.shellProxyConfigured = input.shellProxyConfigured
        snap.proxySummary = input.proxySummary
        snap.systemTimezone = input.systemTimeZone.identifier
        snap.anthropicStatusIndicator = input.anthropicStatusIndicator
        snap.anthropicStatusDescription = input.anthropicStatusDescription
        snap.recentHistory = history
        snap.isBaselinePinned = pinnedBaseline != nil

        let domesticHits = input.systemDNSServers.filter { ClaudeReadyKnowledgeBase.domesticDNSServers.contains($0) }
        snap.domesticDNSDetected = !domesticHits.isEmpty

        let category = ClaudeReadyKnowledgeBase.classifyIP(asn: input.asn, orgName: input.orgName, isWarp: input.isWarp)
        snap.ipCategory = category

        // 若無法取得 claude.ai/cdn-cgi/trace，直接回報連線失敗
        guard !input.egressIP.isEmpty else {
            snap.grade = .blocked
            snap.score = 0
            snap.errorMessage = input.claudeTraceError ?? L("無法連線至 claude.ai", "无法连接至 claude.ai", "Unable to reach claude.ai")
            snap.checks = [
                ClaudeReadyCheckItem(id: "region", status: .fail, metaA: "", metaB: ""),
                ClaudeReadyCheckItem(id: "routing", status: input.apiReachable ? .warn : .fail, metaA: "")
            ]
            return snap
        }

        var score = 100
        var hardBlocked = false
        var hasCaution = false
        var checks: [ClaudeReadyCheckItem] = []

        // 1. Region compliance (一票否決)
        let cc = snap.countryCode
        let isRestricted = ClaudeReadyKnowledgeBase.restrictedCountries.contains(cc)
        if isRestricted {
            hardBlocked = true
            score = min(score, 20)
            checks.append(ClaudeReadyCheckItem(id: "region", status: .fail, metaA: cc, metaB: snap.colo))
        } else if cc.isEmpty {
            hasCaution = true
            score -= 15
            checks.append(ClaudeReadyCheckItem(id: "region", status: .warn, metaA: "?", metaB: snap.colo))
        } else {
            checks.append(ClaudeReadyCheckItem(id: "region", status: .pass, metaA: cc, metaB: snap.colo))
        }

        // 2. IP Purity / Category & DNSBL
        if !input.dnsblHits.isEmpty {
            hardBlocked = true
            score -= 40
            checks.append(ClaudeReadyCheckItem(
                id: "ipType",
                status: .fail,
                metaA: category.rawValue,
                metaB: input.dnsblHits.joined(separator: ", ")
            ))
        } else {
            switch category {
            case .residentialISP:
                checks.append(ClaudeReadyCheckItem(id: "ipType", status: .pass, metaA: category.rawValue))
            case .businessOrEdu:
                score -= 5
                checks.append(ClaudeReadyCheckItem(id: "ipType", status: .pass, metaA: category.rawValue))
            case .datacenter:
                hasCaution = true
                score -= 18
                checks.append(ClaudeReadyCheckItem(id: "ipType", status: .warn, metaA: category.rawValue))
            case .warpOrProxy:
                hasCaution = true
                score -= 28
                checks.append(ClaudeReadyCheckItem(id: "ipType", status: .warn, metaA: category.rawValue))
            case .unknown:
                score -= 6
                checks.append(ClaudeReadyCheckItem(id: "ipType", status: .info, metaA: category.rawValue))
            }
        }

        // 3. Cloudflare Shield (一票否決)
        let httpCode = input.claudeHTTPStatus ?? 0
        if input.cfChallenged || httpCode == 403 || httpCode == 429 {
            hardBlocked = true
            score -= 35
            checks.append(ClaudeReadyCheckItem(id: "cfShield", status: .fail, metaA: httpCode > 0 ? "\(httpCode)" : "CF"))
        } else if (200..<400).contains(httpCode) {
            checks.append(ClaudeReadyCheckItem(id: "cfShield", status: .pass, metaA: "\(httpCode)"))
        } else {
            hasCaution = true
            score -= 12
            checks.append(ClaudeReadyCheckItem(id: "cfShield", status: .warn, metaA: httpCode > 0 ? "\(httpCode)" : "—"))
        }

        // 4. Web / API & Split-Tunnel Routing Consistency
        let genIP = input.generalEgressIP?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let routingMatches = genIP.isEmpty || genIP == input.egressIP
        snap.routingConsistent = routingMatches && input.apiReachable
        if !input.apiReachable {
            hardBlocked = true
            score -= 30
            checks.append(ClaudeReadyCheckItem(id: "routing", status: .fail, metaA: ""))
        } else if !routingMatches {
            hasCaution = true
            score -= 12
            let note = input.generalCountryCode.map { "\(cc) ≠ \($0)" } ?? "IP ≠"
            checks.append(ClaudeReadyCheckItem(id: "routing", status: .warn, metaA: note))
        } else {
            let ms = input.apiLatencyMs ?? input.claudeLatencyMs ?? 0
            checks.append(ClaudeReadyCheckItem(id: "routing", status: .pass, metaA: "\(ms)"))
        }

        // 5. Local IPv6 & Domestic DNS Leak
        if snap.ipv6PublicDetected && snap.domesticDNSDetected {
            hasCaution = true
            score -= 12
            checks.append(ClaudeReadyCheckItem(id: "ipv6Dns", status: .warn, metaA: "both", metaB: domesticHits.first ?? ""))
        } else if snap.ipv6PublicDetected {
            hasCaution = true
            score -= 6
            checks.append(ClaudeReadyCheckItem(id: "ipv6Dns", status: .warn, metaA: "ipv6", metaB: input.ipv6Addresses.first ?? ""))
        } else if snap.domesticDNSDetected {
            hasCaution = true
            score -= 8
            checks.append(ClaudeReadyCheckItem(id: "ipv6Dns", status: .warn, metaA: "dns", metaB: domesticHits.first ?? ""))
        } else {
            checks.append(ClaudeReadyCheckItem(id: "ipv6Dns", status: .pass))
        }

        // 6. Egress History & Drift Sentinel
        let baseline = pinnedBaseline ?? history.first(where: { !ClaudeReadyKnowledgeBase.restrictedCountries.contains($0.countryCode.uppercased()) })
        snap.baselineEgress = baseline
        let last24h = history.filter { now.timeIntervalSince($0.timestamp) <= 86400 }
        let uniqueIPs24h = Set(last24h.map(\.ip) + [input.egressIP])
        let uniqueCountries24h = Set(last24h.map { $0.countryCode.uppercased() } + [cc])

        if let base = baseline {
            if !base.countryCode.isEmpty && base.countryCode.uppercased() != cc {
                snap.driftDetected = true
                hasCaution = true
                score -= 14
                checks.append(ClaudeReadyCheckItem(
                    id: "drift",
                    status: .warn,
                    metaA: "country",
                    metaB: "\(base.countryCode.uppercased()) → \(cc)"
                ))
            } else if uniqueIPs24h.count >= 4 || uniqueCountries24h.count >= 2 {
                snap.driftDetected = true
                hasCaution = true
                score -= 10
                checks.append(ClaudeReadyCheckItem(
                    id: "drift",
                    status: .warn,
                    metaA: "hop",
                    metaB: "\(uniqueIPs24h.count) IPs"
                ))
            } else if base.category == .residentialISP && (category == .datacenter || category == .warpOrProxy) {
                snap.driftDetected = true
                hasCaution = true
                score -= 10
                checks.append(ClaudeReadyCheckItem(
                    id: "drift",
                    status: .warn,
                    metaA: "cat",
                    metaB: "ISP → \(category.shortLabel)"
                ))
            } else {
                checks.append(ClaudeReadyCheckItem(
                    id: "drift",
                    status: .pass,
                    metaA: pinnedBaseline != nil ? "pinned" : "recent"
                ))
            }
        } else {
            checks.append(ClaudeReadyCheckItem(id: "drift", status: .info, metaA: "first"))
        }

        // 7. System Timezone & CLI Proxy Alignment (柔和提示，不單獨觸發紅燈)
        let tzMatches = ClaudeReadyKnowledgeBase.timezoneMatches(countryCode: cc, timeZone: input.systemTimeZone)
        snap.timezoneMatchesCountry = tzMatches
        let cliProxyGap = input.systemProxyEnabled && !input.tunActive && !input.shellProxyConfigured
        if cliProxyGap {
            score -= 4
            checks.append(ClaudeReadyCheckItem(id: "env", status: .warn, metaA: "cliProxy", metaB: cc))
        } else if !tzMatches {
            score -= 4
            checks.append(ClaudeReadyCheckItem(id: "env", status: .warn, metaA: input.systemTimeZone.identifier, metaB: cc))
        } else {
            checks.append(ClaudeReadyCheckItem(id: "env", status: .pass, metaA: input.systemTimeZone.identifier, metaB: cc))
        }

        // 8. Official Anthropic Statuspage
        if let ind = input.anthropicStatusIndicator?.lowercased() {
            switch ind {
            case "none":
                checks.append(ClaudeReadyCheckItem(id: "service", status: .pass, metaA: ind))
            case "minor":
                score -= 5
                checks.append(ClaudeReadyCheckItem(id: "service", status: .warn, metaA: input.anthropicStatusDescription ?? ind))
            case "major", "critical":
                hasCaution = true
                score -= 15
                checks.append(ClaudeReadyCheckItem(id: "service", status: .fail, metaA: input.anthropicStatusDescription ?? ind))
            default:
                checks.append(ClaudeReadyCheckItem(id: "service", status: .info, metaA: ind))
            }
        } else {
            checks.append(ClaudeReadyCheckItem(id: "service", status: .info))
        }

        snap.checks = checks
        snap.score = max(0, min(100, score))

        if hardBlocked {
            snap.grade = .blocked
            snap.score = min(snap.score, 45)
        } else if hasCaution || snap.score < 78 {
            snap.grade = .caution
        } else {
            snap.grade = .ready
        }

        return snap
    }
}

// MARK: - Local Egress History & Baseline Persistence

final class ClaudeReadyHistoryStore {
    struct PersistedState: Codable {
        var pinnedBaseline: ClaudeReadyEgressRecord?
        var records: [ClaudeReadyEgressRecord] = []
    }

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("AIQuota", isDirectory: true)
            self.fileURL = dir.appendingPathComponent("claude-ready-history.json")
        }
    }

    func load() -> PersistedState {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return PersistedState()
        }
        return state
    }

    func save(_ state: PersistedState) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    @discardableResult
    func appendRecord(_ record: ClaudeReadyEgressRecord) -> PersistedState {
        var state = load()
        // 避免短時間內重複寫入完全相同的 IP 與國家
        if let latest = state.records.first,
           latest.ip == record.ip,
           latest.countryCode == record.countryCode,
           abs(record.timestamp.timeIntervalSince(latest.timestamp)) < 1800 {
            state.records[0] = record
        } else {
            state.records.insert(record, at: 0)
            if state.records.count > 30 {
                state.records = Array(state.records.prefix(30))
            }
        }
        save(state)
        return state
    }

    func pinBaseline(_ record: ClaudeReadyEgressRecord?) -> PersistedState {
        var state = load()
        state.pinnedBaseline = record
        save(state)
        return state
    }
}

// MARK: - Live Service (Pure Standard Protocols + Local macOS Probes)

final class ClaudeReadyService {
    private let session: URLSession
    private let historyStore: ClaudeReadyHistoryStore
    private var pathMonitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "com.local.aiquota.claudeready.nwpath", qos: .utility)
    private var debounceWorkItem: DispatchWorkItem?
    private var lastPathSignature: String = ""

    init(historyStore: ClaudeReadyHistoryStore = ClaudeReadyHistoryStore()) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 14
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: cfg)
        self.historyStore = historyStore
    }

    func startNetworkMonitor(onNetworkChanged: @escaping @Sendable () -> Void) {
        stopNetworkMonitor()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let ifaces = path.availableInterfaces.map { "\($0.name):\($0.type)" }.sorted().joined(separator: ",")
            let sig = "\(path.status)|\(ifaces)|\(path.isExpensive)"
            if self.lastPathSignature.isEmpty {
                // 首次啟動回呼不重複觸發
                self.lastPathSignature = sig
                return
            }
            guard sig != self.lastPathSignature else { return }
            self.lastPathSignature = sig
            guard path.status == .satisfied else { return }

            self.debounceWorkItem?.cancel()
            let item = DispatchWorkItem {
                onNetworkChanged()
            }
            self.debounceWorkItem = item
            self.monitorQueue.asyncAfter(deadline: .now() + 2.5, execute: item)
        }
        monitor.start(queue: monitorQueue)
        self.pathMonitor = monitor
    }

    func stopNetworkMonitor() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    func pinBaseline(from snap: ClaudeReadySnapshot) -> ClaudeReadySnapshot {
        guard !snap.egressIP.isEmpty else { return snap }
        let rec = ClaudeReadyEgressRecord(
            timestamp: snap.checkedAt ?? Date(),
            ip: snap.egressIP,
            countryCode: snap.countryCode,
            colo: snap.colo,
            asn: snap.asn,
            orgName: snap.orgName,
            category: snap.ipCategory
        )
        let saved = historyStore.pinBaseline(rec)
        var updated = snap
        updated.isBaselinePinned = true
        updated.baselineEgress = saved.pinnedBaseline
        updated.driftDetected = false
        if let idx = updated.checks.firstIndex(where: { $0.id == "drift" }) {
            updated.checks[idx] = ClaudeReadyCheckItem(id: "drift", status: .pass, metaA: "pinned")
        }
        return updated
    }

    func clearPinnedBaseline(from snap: ClaudeReadySnapshot) -> ClaudeReadySnapshot {
        _ = historyStore.pinBaseline(nil)
        var updated = snap
        updated.isBaselinePinned = false
        return updated
    }

    func runCheck() async -> ClaudeReadySnapshot {
        // 1. 並發執行核心網路直測與本機系統診斷（完全不呼叫第三方聚合檢測站）
        async let claudeTraceTask = fetchCloudflareTrace(urlString: "https://claude.ai/cdn-cgi/trace")
        async let cfTraceTask = fetchCloudflareTrace(urlString: "https://1.1.1.1/cdn-cgi/trace")
        async let shieldTask = probeClaudeShield()
        async let apiTask = probeAnthropicAPI()
        async let statusTask = fetchAnthropicStatus()
        async let localDiagTask = Task.detached(priority: .utility) { Self.collectLocalDiagnostics() }.value

        let claudeTrace = await claudeTraceTask
        let cfTrace = await cfTraceTask
        let shield = await shieldTask
        let api = await apiTask
        let status = await statusTask
        let localDiag = await localDiagTask

        var input = ClaudeReadyProbeInput()
        input.egressIP = claudeTrace.ip
        input.countryCode = claudeTrace.loc
        input.colo = claudeTrace.colo
        input.isWarp = claudeTrace.isWarp
        input.claudeLatencyMs = claudeTrace.latencyMs
        input.claudeTraceError = claudeTrace.error
        input.claudeHTTPStatus = shield.httpStatus
        input.cfChallenged = shield.cfChallenged
        input.apiReachable = api.reachable
        input.apiLatencyMs = api.latencyMs
        input.generalEgressIP = cfTrace.ip.isEmpty ? nil : cfTrace.ip
        input.generalCountryCode = cfTrace.loc.isEmpty ? nil : cfTrace.loc
        input.ipv6Addresses = localDiag.ipv6Addresses
        input.systemDNSServers = localDiag.dnsServers
        input.systemProxyEnabled = localDiag.systemProxyEnabled
        input.tunActive = localDiag.tunActive
        input.shellProxyConfigured = localDiag.shellProxyConfigured
        input.proxySummary = localDiag.proxySummary
        input.systemTimeZone = TimeZone.current
        input.anthropicStatusIndicator = status?.indicator
        input.anthropicStatusDescription = status?.description

        // 2. 取得出口 IP 後，並發執行標準協議 ASN 查詢（Team Cymru DNS + RIR RDAP 回退）與標準 DNSBL 查詢
        if !claudeTrace.ip.isEmpty {
            async let asnTask = lookupASNAndOrg(ip: claudeTrace.ip)
            async let dnsblTask = Task.detached(priority: .utility) { Self.queryDNSBL(ip: claudeTrace.ip) }.value
            let (asnRes, dnsblHits) = await (asnTask, dnsblTask)
            input.asn = asnRes.asn
            input.orgName = asnRes.orgName
            input.dnsblHits = dnsblHits
        }

        // 3. 讀取歷史基準並評估
        let persistedBefore = historyStore.load()
        let evaluated = ClaudeReadyEvaluator.evaluate(
            input: input,
            history: persistedBefore.records,
            pinnedBaseline: persistedBefore.pinnedBaseline,
            now: Date()
        )

        // 4. 寫入本機出口紀錄（僅於成功取得 IP 時）
        if !evaluated.egressIP.isEmpty {
            let record = ClaudeReadyEgressRecord(
                timestamp: evaluated.checkedAt ?? Date(),
                ip: evaluated.egressIP,
                countryCode: evaluated.countryCode,
                colo: evaluated.colo,
                asn: evaluated.asn,
                orgName: evaluated.orgName,
                category: evaluated.ipCategory
            )
            let updatedStore = historyStore.appendRecord(record)
            var out = evaluated
            out.recentHistory = updatedStore.records
            return out
        }

        return evaluated
    }

    // MARK: - Direct Standard Probes

    private struct TraceResult {
        var ip: String = ""
        var loc: String = ""
        var colo: String = ""
        var isWarp: Bool = false
        var latencyMs: Int? = nil
        var error: String? = nil
    }

    private func fetchCloudflareTrace(urlString: String) async -> TraceResult {
        guard let url = URL(string: urlString) else {
            return TraceResult(error: "Invalid URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (data, resp) = try await session.data(for: req)
            let ms = Int(round((CFAbsoluteTimeGetCurrent() - start) * 1000))
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8) else {
                return TraceResult(latencyMs: ms, error: "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
            }
            var res = TraceResult(latencyMs: ms)
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let k = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let v = String(parts[1]).trimmingCharacters(in: .whitespaces)
                switch k {
                case "ip": res.ip = v
                case "loc": res.loc = v.uppercased()
                case "colo": res.colo = v.uppercased()
                case "warp": res.isWarp = (v.lowercased() == "on" || v.lowercased() == "plus")
                default: break
                }
            }
            return res
        } catch {
            return TraceResult(error: error.localizedDescription)
        }
    }

    private func probeClaudeShield() async -> (httpStatus: Int?, cfChallenged: Bool) {
        guard let url = URL(string: "https://claude.ai/") else { return (nil, false) }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        do {
            let (_, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return (nil, false) }
            let mitigated = (http.value(forHTTPHeaderField: "cf-mitigated") ?? "").lowercased()
            let challenged = mitigated.contains("challenge") || http.statusCode == 403 || http.statusCode == 429
            return (http.statusCode, challenged)
        } catch {
            return (nil, false)
        }
    }

    private func probeAnthropicAPI() async -> (reachable: Bool, latencyMs: Int?) {
        guard let url = URL(string: "https://api.anthropic.com/") else { return (false, nil) }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (_, resp) = try await session.data(for: req)
            let ms = Int(round((CFAbsoluteTimeGetCurrent() - start) * 1000))
            guard let http = resp as? HTTPURLResponse else { return (false, ms) }
            let mitigated = (http.value(forHTTPHeaderField: "cf-mitigated") ?? "").lowercased()
            // api.anthropic.com 根路徑正常會回傳 404/405/401，只要有正常 HTTP 回應且非 CF Challenge 即代表通路可達
            let ok = !mitigated.contains("challenge") && http.statusCode != 403 && http.statusCode < 500
            return (ok, ms)
        } catch {
            return (false, nil)
        }
    }

    private func fetchAnthropicStatus() async -> (indicator: String, description: String)? {
        guard let url = URL(string: "https://status.anthropic.com/api/v2/summary.json") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let st = json["status"] as? [String: Any],
                  let ind = st["indicator"] as? String else {
                return nil
            }
            let desc = (st["description"] as? String) ?? ind
            return (ind, desc)
        } catch {
            return nil
        }
    }

    // MARK: - Standard Protocol ASN & Org Lookup (RFC 8484 DoH + Team Cymru DNS -> Official RIR RDAP Fallback)

    private func lookupASNAndOrg(ip: String) async -> (asn: String?, orgName: String?) {
        // 1. 優先透過標準 RFC 8484 DoH（走系統代理通道，零 UDP 丟包）查詢 Team Cymru ASN 與組織名
        var resolvedASN: String? = nil
        var resolvedOrg: String? = nil

        let dohRes = await queryTeamCymruViaDoH(ip: ip)
        resolvedASN = dohRes.asn
        resolvedOrg = dohRes.orgName

        // 2. 若 DoH 未取得完整資訊，回退本機 dig 標準 DNS 查詢
        if resolvedASN == nil || resolvedOrg == nil {
            let digRes = await Task.detached(priority: .utility) {
                Self.queryTeamCymruDNS(ip: ip)
            }.value
            if resolvedASN == nil { resolvedASN = digRes.asn }
            if resolvedOrg == nil { resolvedOrg = digRes.orgName }
        }

        if resolvedASN != nil && resolvedOrg != nil {
            return (resolvedASN, resolvedOrg)
        }

        // 3. 回退：官方 RIR RDAP (RFC 7480, ARIN 自動轉址至 RIPE/APNIC/LACNIC/AFRINIC)
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://rdap.arin.net/registry/ip/\(encoded)") else {
            return (resolvedASN, resolvedOrg)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/rdap+json, application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (resolvedASN, resolvedOrg)
            }
            var orgName = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let entities = json["entities"] as? [[String: Any]] {
                for ent in entities {
                    if let vcard = ent["vcardArray"] as? [Any],
                       vcard.count >= 2,
                       let fields = vcard[1] as? [[Any]] {
                        for field in fields where field.count >= 4 {
                            if let key = field[0] as? String, key == "fn",
                               let fnVal = field[3] as? String, !fnVal.isEmpty {
                                orgName = fnVal
                                break
                            }
                        }
                    }
                    if orgName != nil && orgName != (json["name"] as? String) { break }
                }
            }
            var asn: String? = nil
            if let cidrList = json["arin_originas0_originautnums"] as? [Int], let first = cidrList.first {
                asn = "AS\(first)"
            }
            return (resolvedASN ?? asn, resolvedOrg ?? orgName)
        } catch {
            return (resolvedASN, resolvedOrg)
        }
    }

    private func queryTeamCymruViaDoH(ip: String) async -> (asn: String?, orgName: String?) {
        guard let queryHost = Self.cymruOriginQueryHost(for: ip),
              let originTXT = await queryDoHTXT(name: queryHost) else {
            return (nil, nil)
        }
        let cleaned = originTXT.replacingOccurrences(of: "\"", with: "")
        let fields = cleaned.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let rawASN = fields.first?.split(separator: " ").first.map(String.init),
              !rawASN.isEmpty, Int(rawASN) != nil else {
            return (nil, nil)
        }
        let asn = "AS\(rawASN)"
        var orgName: String? = nil
        if let descTXT = await queryDoHTXT(name: "\(asn).asn.cymru.com") {
            orgName = Self.parseCymruOrgName(from: descTXT)
        }
        return (asn, orgName)
    }

    private func queryDoHTXT(name: String) async -> String? {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://cloudflare-dns.com/dns-query?name=\(encoded)&type=TXT") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let answers = json["Answer"] as? [[String: Any]] else {
                return nil
            }
            for ans in answers {
                if let txt = ans["data"] as? String, !txt.isEmpty {
                    return txt
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    static func parseCymruOrgName(from rawTXT: String) -> String? {
        let cleaned = rawTXT.replacingOccurrences(of: "\"", with: "")
        let firstLine = cleaned.split(separator: "\n").first.map(String.init) ?? ""
        let fields = firstLine.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count >= 5 else { return nil }
        var org = fields[4]
        // 清理常見格式如 "CMI-INT-HK - China Mobile International Limited, HK" -> "China Mobile International Limited"
        if let dashRange = org.range(of: " - ") {
            let suffix = String(org[dashRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !suffix.isEmpty { org = suffix }
        }
        if let commaIdx = org.lastIndex(of: ",") {
            let tail = org[org.index(after: commaIdx)...].trimmingCharacters(in: .whitespaces)
            if tail.count == 2 && tail == tail.uppercased() {
                org = String(org[..<commaIdx]).trimmingCharacters(in: .whitespaces)
            }
        }
        return org.isEmpty ? nil : org
    }

    private static func queryTeamCymruDNS(ip: String) -> (asn: String?, orgName: String?) {
        guard let queryHost = cymruOriginQueryHost(for: ip) else { return (nil, nil) }
        guard let originTXT = runDig(args: ["+short", "+time=3", "+tries=2", "TXT", queryHost]), !originTXT.isEmpty else {
            return (nil, nil)
        }
        // 格式："15169 | 8.8.8.0/24 | US | arin | 2023-12-28"
        let cleaned = originTXT.replacingOccurrences(of: "\"", with: "")
        let firstLine = cleaned.split(separator: "\n").first.map(String.init) ?? ""
        let fields = firstLine.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let rawASN = fields.first?.split(separator: " ").first.map(String.init),
              !rawASN.isEmpty, Int(rawASN) != nil else {
            return (nil, nil)
        }
        let asn = "AS\(rawASN)"
        var orgName: String? = nil
        if let descTXT = runDig(args: ["+short", "+time=3", "+tries=2", "TXT", "\(asn).asn.cymru.com"]) {
            orgName = parseCymruOrgName(from: descTXT)
        }
        return (asn, orgName)
    }

    private static func queryDNSBL(ip: String) -> [String] {
        // 僅對 IPv4 查詢標準 DNSBL（IPv6 不適用傳統 A 紀錄反轉查詢）
        guard let rev = reverseIPv4(ip) else { return [] }
        let zones: [(name: String, host: String)] = [
            ("Spamhaus", "\(rev).zen.spamhaus.org"),
            ("DroneBL", "\(rev).dnsbl.dronebl.org")
        ]
        var hits: [String] = []
        for z in zones {
            guard let ans = runDig(args: ["+short", "+time=2", "+tries=1", "A", z.host]), !ans.isEmpty else { continue }
            for line in ans.split(separator: "\n") {
                if ClaudeReadyKnowledgeBase.isValidDNSBLHit(ipAnswer: String(line), zone: z.host) {
                    hits.append(z.name)
                    break
                }
            }
        }
        return hits
    }

    static func reverseIPv4(_ ip: String) -> String? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) else {
            return nil
        }
        return parts.reversed().joined(separator: ".")
    }

    static func cymruOriginQueryHost(for ip: String) -> String? {
        if let rev4 = reverseIPv4(ip) {
            return "\(rev4).origin.asn.cymru.com"
        }
        // IPv6 nibble reverse
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, ip, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            let hexChars = bytes.flatMap { b -> [String] in
                [String(format: "%x", (b >> 4) & 0xF), String(format: "%x", b & 0xF)]
            }
            return "\(hexChars.reversed().joined(separator: ".")).origin6.asn.cymru.com"
        }
        return nil
    }

    private static func runDig(args: [String]) -> String? {
        let digPath = "/usr/bin/dig"
        guard FileManager.default.isExecutableFile(atPath: digPath) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: digPath)
        proc.arguments = args
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(4.0)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.04)
        }
        if proc.isRunning {
            proc.terminate()
            return nil
        }
        guard proc.terminationStatus == 0 else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 100% Pure Local macOS Diagnostics (Zero Network)

    private struct LocalDiagnostics {
        var ipv6Addresses: [String] = []
        var dnsServers: [String] = []
        var systemProxyEnabled: Bool = false
        var tunActive: Bool = false
        var shellProxyConfigured: Bool = false
        var proxySummary: String = ""
    }

    private static func collectLocalDiagnostics() -> LocalDiagnostics {
        var diag = LocalDiagnostics()

        // 1. POSIX getifaddrs: 檢查活躍公網 IPv6（2000::/3）與 TUN 虛擬網卡（utun*）
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr {
            defer { freeifaddrs(ifaddrPtr) }
            var cursor: UnsafeMutablePointer<ifaddrs>? = first
            while let ptr = cursor {
                let ifa = ptr.pointee
                let flags = Int32(ifa.ifa_flags)
                let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
                let isLoopback = (flags & IFF_LOOPBACK) != 0
                let name = String(cString: ifa.ifa_name)

                if isUp && !isLoopback, let addr = ifa.ifa_addr {
                    let family = addr.pointee.sa_family
                    if name.hasPrefix("utun") && (family == UInt8(AF_INET) || family == UInt8(AF_INET6)) {
                        // 僅計入已分配 IP 位址的活躍 utun（排除 macOS 內建未啟用的空介面）
                        if family == UInt8(AF_INET) {
                            diag.tunActive = true
                        }
                    }
                    if family == UInt8(AF_INET6) && !name.hasPrefix("utun") && !name.hasPrefix("awdl") && !name.hasPrefix("llw") {
                        var sin6 = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                        let firstByte = withUnsafeBytes(of: &sin6.sin6_addr) { $0[0] }
                        // 2000::/3 全球單播公網 IPv6（過濾 fe80:: link-local 與 fc00::/fd00:: ULA）
                        if (firstByte & 0xE0) == 0x20 {
                            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                            if inet_ntop(AF_INET6, &sin6.sin6_addr, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                                let ip6 = String(cString: buf)
                                if !diag.ipv6Addresses.contains(ip6) {
                                    diag.ipv6Addresses.append(ip6)
                                }
                            }
                        }
                    }
                }
                cursor = ifa.ifa_next
            }
        }

        // 2. macOS 系統代理設定（CFNetworkCopySystemProxySettings）
        var proxyParts: [String] = []
        if let raw = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] {
            if (raw[kCFNetworkProxiesHTTPEnable as String] as? Int) == 1,
               let host = raw[kCFNetworkProxiesHTTPProxy as String] as? String {
                let port = (raw[kCFNetworkProxiesHTTPPort as String] as? Int) ?? 0
                diag.systemProxyEnabled = true
                proxyParts.append("HTTP \(host):\(port)")
            }
            if (raw[kCFNetworkProxiesHTTPSEnable as String] as? Int) == 1,
               let host = raw[kCFNetworkProxiesHTTPSProxy as String] as? String {
                let port = (raw[kCFNetworkProxiesHTTPSPort as String] as? Int) ?? 0
                diag.systemProxyEnabled = true
                if !proxyParts.contains("HTTP \(host):\(port)") {
                    proxyParts.append("HTTPS \(host):\(port)")
                }
            }
            if (raw[kCFNetworkProxiesSOCKSEnable as String] as? Int) == 1,
               let host = raw[kCFNetworkProxiesSOCKSProxy as String] as? String {
                let port = (raw[kCFNetworkProxiesSOCKSPort as String] as? Int) ?? 0
                diag.systemProxyEnabled = true
                proxyParts.append("SOCKS \(host):\(port)")
            }
        }
        if diag.tunActive {
            proxyParts.append("TUN")
        }
        diag.proxySummary = proxyParts.isEmpty ? "Direct" : proxyParts.joined(separator: " · ")

        // 3. 唯讀檢查終端代理環境變數（Process env + ~/.zshrc / ~/.zprofile / ~/.bash_profile）
        let env = ProcessInfo.processInfo.environment
        if ["HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy", "HTTP_PROXY", "http_proxy"].contains(where: { !(env[$0] ?? "").isEmpty }) {
            diag.shellProxyConfigured = true
        } else {
            let home = NSHomeDirectory()
            for rc in ["\(home)/.zshrc", "\(home)/.zprofile", "\(home)/.bash_profile"] {
                guard let content = try? String(contentsOfFile: rc, encoding: .utf8) else { continue }
                for rawLine in content.split(separator: "\n") {
                    let line = rawLine.trimmingCharacters(in: .whitespaces)
                    if line.hasPrefix("#") { continue }
                    let upper = line.uppercased()
                    if upper.contains("HTTPS_PROXY=") || upper.contains("ALL_PROXY=") || upper.contains("HTTP_PROXY=") {
                        diag.shellProxyConfigured = true
                        break
                    }
                }
                if diag.shellProxyConfigured { break }
            }
        }

        // 4. 系統 DNS（scutil --dns 唯讀解析 nameserver）
        diag.dnsServers = parseSystemDNS()
        return diag
    }

    private static func parseSystemDNS() -> [String] {
        let scutil = "/usr/sbin/scutil"
        guard FileManager.default.isExecutableFile(atPath: scutil) else { return [] }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: scutil)
        proc.arguments = ["--dns"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return []
        }
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        var servers: [String] = []
        var inScoped = false
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("DNS configuration (for scoped queries)") {
                inScoped = true
                continue
            }
            if inScoped { continue }
            if line.hasPrefix("nameserver["), let colon = line.firstIndex(of: ":") {
                let ip = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if !ip.isEmpty && !servers.contains(ip) {
                    servers.append(ip)
                }
            }
        }
        return servers
    }

    // MARK: - Optional macOS Risk Notification

    static func sendRiskNotification(title: String, body: String) {
        let escapedTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
        let escapedBody = body.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "display notification \"\(escapedBody)\" with title \"\(escapedTitle)\""
        Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
        }
    }
}
