import Foundation

final class TrafficFetcher {
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: cfg)
    }

    func fetch(config: TrafficLinkConfig) async -> TrafficSnapshot {
        let trimmedURL = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, let parsedURL = URL(string: trimmedURL) else {
            var empty = TrafficSnapshot()
            empty.linkName = config.name.isEmpty ? "流量使用" : config.name
            empty.url = trimmedURL
            empty.isConfigured = false
            empty.errorMessage = "請在設定中填寫有效的流量查詢連結"
            return empty
        }

        if let host = parsedURL.host?.lowercased(), host.contains("billionconnect.com") {
            return await fetchBillionConnect(url: parsedURL, config: config)
        } else {
            return await fetchGenericURL(url: parsedURL, config: config)
        }
    }

    // MARK: - BillionConnect / Trip eSIM Usage API

    private func fetchBillionConnect(url: URL, config: TrafficLinkConfig) async -> TrafficSnapshot {
        var snap = TrafficSnapshot()
        snap.linkName = config.name.isEmpty ? "eSIM 流量" : config.name
        snap.url = config.url
        snap.isConfigured = true
        snap.totalLimitGB = config.totalLimitGB

        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = comps?.queryItems ?? []
        let token = queryItems.first(where: { $0.name == "token" || $0.name == "cardNoEnc" })?.value ?? ""
        let channelOrderNo = queryItems.first(where: { $0.name == "channelOrderNo" })?.value

        guard !token.isEmpty else {
            snap.errorMessage = "連結缺少 token 參數"
            return snap
        }

        let scheme = url.scheme ?? "https"
        let host = url.host ?? "flow-consumer-center.billionconnect.com"
        guard let apiURL = URL(string: "\(scheme)://\(host)/api/buyer/usage/new/trip") else {
            snap.errorMessage = "無法建構查詢介面位址"
            return snap
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        appendField("cardNoEnc", token)
        if let channelOrderNo, !channelOrderNo.isEmpty {
            appendField("channelOrderNo", channelOrderNo)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var req = URLRequest(url: apiURL)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("zh-tw", forHTTPHeaderField: "language")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                snap.errorMessage = "查詢介面回應異常"
                return snap
            }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                snap.errorMessage = "無法解析回傳資料"
                return snap
            }
            let tradeCode = "\(root["tradeCode"] ?? "")"
            guard tradeCode == "1000", let tradeData = root["tradeData"] as? [String: Any] else {
                snap.errorMessage = (root["tradeMsg"] as? String) ?? "查詢失敗（\(tradeCode)）"
                return snap
            }

            let eSimCode = (tradeData["eSimStatus"] as? NSNumber)?.intValue
            snap.eSimStatusCode = eSimCode
            snap.eSimStatusLabel = Self.eSimStatusText(eSimCode)
            snap.installTime = Self.parseChinaDate(tradeData["installTime"] as? String)

            if let pkgs = tradeData["packageInfoList"] as? [[String: Any]], let pkg = pkgs.first {
                let pkgCode = (pkg["status"] as? NSNumber)?.intValue
                snap.packageStatusCode = pkgCode
                snap.packageStatusLabel = Self.packageStatusText(pkgCode)
                snap.activationTime = Self.parseChinaDate(pkg["activationTime"] as? String)
                snap.expirationTime = Self.parseChinaDate(pkg["expirationTime"] as? String)
                snap.delayClaim = pkg["delayClaim"] as? String

                var details: [TrafficUsageDetail] = []
                var totalGB: Double = 0
                if let list = pkg["usageDetailList"] as? [[String: Any]] {
                    for item in list {
                        let region = (item["region"] as? String) ?? "漫遊地區"
                        let usageRaw = (item["usage"] as? String) ?? "0MB"
                        let gb = Formatters.parseUsageGB(usageRaw)
                        let dateRaw = (item["dateGmt8"] as? String) ?? (item["days"] as? String) ?? ""
                        let dateLabel = Self.formatDayString(dateRaw)
                        details.append(TrafficUsageDetail(
                            region: region,
                            dateLabel: dateLabel,
                            usageRaw: usageRaw,
                            usageGB: gb
                        ))
                        totalGB += gb
                    }
                }
                snap.details = details
                snap.totalUsedGB = totalGB

                // 若未自訂名稱，以地區作為友善標題
                if config.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let firstRegion = details.first?.region, !firstRegion.isEmpty {
                    snap.linkName = "\(firstRegion) eSIM"
                }
            }

            snap.updatedAt = Date()
            snap.isStale = false
            snap.errorMessage = nil
            return snap
        } catch {
            snap.errorMessage = "網路連線失敗：\(error.localizedDescription)"
            return snap
        }
    }

    // MARK: - Generic JSON / Webpage Fallback

    private func fetchGenericURL(url: URL, config: TrafficLinkConfig) async -> TrafficSnapshot {
        var snap = TrafficSnapshot()
        snap.linkName = config.name.isEmpty ? (url.host ?? "自訂流量") : config.name
        snap.url = config.url
        snap.isConfigured = true
        snap.totalLimitGB = config.totalLimitGB

        var req = URLRequest(url: url)
        req.httpMethod = "GET"

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                snap.errorMessage = "自訂連結回應異常"
                return snap
            }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let used = (json["used_gb"] as? NSNumber)?.doubleValue ?? (json["usedGB"] as? NSNumber)?.doubleValue {
                    snap.totalUsedGB = used
                } else if let usedStr = json["used"] as? String ?? json["usage"] as? String {
                    snap.totalUsedGB = Formatters.parseUsageGB(usedStr)
                }
                if snap.totalLimitGB == nil,
                   let lim = (json["total_gb"] as? NSNumber)?.doubleValue ?? (json["limit_gb"] as? NSNumber)?.doubleValue {
                    snap.totalLimitGB = lim
                }
                snap.eSimStatusLabel = (json["status"] as? String) ?? "已連線"
                snap.updatedAt = Date()
                return snap
            }
            if let html = String(data: data, encoding: .utf8) {
                let pattern = #"([0-9]+(?:\.[0-9]+)?)\s*(GB|MB|TB)"#
                if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                   let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                   let r = Range(match.range, in: html) {
                    let matched = String(html[r])
                    snap.totalUsedGB = Formatters.parseUsageGB(matched)
                    snap.eSimStatusLabel = "已擷取"
                    snap.updatedAt = Date()
                    return snap
                }
            }
            snap.errorMessage = "無法從此頁面解析流量數值（目前原生支援 BillionConnect / JSON 連結）"
            return snap
        } catch {
            snap.errorMessage = "無法連線至連結"
            return snap
        }
    }

    private static func eSimStatusText(_ code: Int?) -> String {
        switch code {
        case 0: return "未下載"
        case 1: return "已下載"
        case 2: return "已安裝"
        case 3: return "已啟用"
        case 4: return "已禁用"
        case 5: return "已刪除"
        case 6: return "已過期"
        default: return "查詢成功"
        }
    }

    private static func packageStatusText(_ code: Int?) -> String {
        switch code {
        case 0: return "未啟用"
        case 1: return "使用中"
        case 2, 3: return "已到期"
        default: return ""
        }
    }

    private static func parseChinaDate(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        return Formatters.chinaDateTimeFormatter.date(from: str)
    }

    private static func formatDayString(_ raw: String) -> String {
        let digits = raw.filter { $0.isNumber }
        if digits.count == 8 {
            let y = digits.prefix(4)
            let m = digits.dropFirst(4).prefix(2)
            let d = digits.dropFirst(6).prefix(2)
            return "\(y)/\(m)/\(d)"
        }
        return raw.isEmpty ? "累計" : raw
    }
}
