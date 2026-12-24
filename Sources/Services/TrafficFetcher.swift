import Foundation

// A redirect must never forward a form containing a card token to another endpoint.
private final class TrafficPostDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class TrafficFetcher: Sendable {
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        let cfg = configuration
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: cfg)
    }

    func fetch(config: TrafficLinkConfig) async -> TrafficSnapshot {
        let trimmedURL = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, let parsedURL = URL(string: trimmedURL) else {
            var empty = TrafficSnapshot()
            empty.linkName = config.name.isEmpty ? L("流量使用", "流量使用", "Traffic") : config.name
            empty.url = trimmedURL
            empty.isConfigured = false
            empty.errorMessage = L("請在設定中填寫有效的流量查詢連結", "请在设置中填写有效的流量查询链接", "Enter a valid usage query URL in Settings")
            return empty
        }

        if let host = parsedURL.host?.lowercased(), (host == "billionconnect.com" || host.hasSuffix(".billionconnect.com")) {
            return await fetchBillionConnect(url: parsedURL, config: config)
        } else {
            return await fetchGenericURL(url: parsedURL, config: config)
        }
    }

    // MARK: - BillionConnect / Trip eSIM Usage API

    private func fetchBillionConnect(url: URL, config: TrafficLinkConfig) async -> TrafficSnapshot {
        var snap = TrafficSnapshot()
        snap.linkName = config.name.isEmpty ? L("eSIM 流量", "eSIM 流量", "eSIM") : config.name
        snap.url = config.url
        snap.isConfigured = true
        snap.totalLimitGB = config.totalLimitGB

        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = comps?.queryItems ?? []
        let token = queryItems.first(where: { $0.name == "token" || $0.name == "cardNoEnc" })?.value ?? ""
        let channelOrderNo = queryItems.first(where: { $0.name == "channelOrderNo" })?.value

        guard !token.isEmpty else {
            snap.errorMessage = L("連結缺少 token 參數", "链接缺少 token 参数", "URL is missing token parameter")
            return snap
        }

        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil else {
            snap.errorMessage = L("請使用 BillionConnect 的 HTTPS 查詢連結。", "请使用 BillionConnect 的 HTTPS 查询链接。", "Use an HTTPS BillionConnect usage link.")
            return snap
        }
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = url.host
        endpoint.path = "/api/buyer/usage/new/trip"
        guard let apiURL = endpoint.url else {
            snap.errorMessage = L("無法建構查詢介面位址", "无法构建查询接口地址", "Could not construct query API URL")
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
        req.setValue(L("zh-tw", "zh-cn", "en"), forHTTPHeaderField: "language")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body

        do {
            let (data, resp) = try await session.data(for: req, delegate: TrafficPostDelegate())
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                snap.errorMessage = L("查詢介面回應異常", "查询接口响应异常", "Query API returned an error")
                return snap
            }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                snap.errorMessage = L("無法解析回傳資料", "无法解析返回数据", "Failed to parse response payload")
                return snap
            }
            let tradeCode = "\(root["tradeCode"] ?? "")"
            guard tradeCode == "1000", let tradeData = root["tradeData"] as? [String: Any] else {
                snap.errorMessage = (root["tradeMsg"] as? String) ?? L("查詢失敗（\(tradeCode)）", "查询失败（\(tradeCode)）", "Query failed (\(tradeCode))")
                return snap
            }

            let eSimCode = (tradeData["eSimStatus"] as? NSNumber)?.intValue
            snap.eSimStatusCode = eSimCode
            snap.eSimStatusLabel = Self.eSimStatusText(eSimCode)
            snap.installTime = Self.parseChinaDate(tradeData["installTime"] as? String)

            guard let packages = tradeData["packageInfoList"] as? [[String: Any]], let pkg = packages.first,
                  let list = pkg["usageDetailList"] as? [[String: Any]], !list.isEmpty else {
                snap.errorMessage = L("套餐尚無可判讀的用量明細", "套餐尚无可判读的用量明细", "No usage details available for this plan")
                return snap
            }
            let pkgCode = (pkg["status"] as? NSNumber)?.intValue
            snap.packageStatusCode = pkgCode
            snap.packageStatusLabel = Self.packageStatusText(pkgCode)
            snap.activationTime = Self.parseChinaDate(pkg["activationTime"] as? String)
            snap.expirationTime = Self.parseChinaDate(pkg["expirationTime"] as? String)
            snap.delayClaim = pkg["delayClaim"] as? String

            var details: [TrafficUsageDetail] = []
            var totalGB: Double = 0
            for item in list {
                let region = (item["region"] as? String) ?? L("漫遊地區", "漫游地区", "Roaming")
                guard let usageRaw = item["usage"] as? String, let gb = Formatters.parseUsageGBStrict(usageRaw), gb.isFinite else {
                    snap.errorMessage = L("套餐用量格式異常", "套餐用量格式异常", "Invalid plan usage value")
                    return snap
                }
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
            guard totalGB.isFinite else {
                snap.errorMessage = L("套餐用量格式異常", "套餐用量格式异常", "Invalid plan usage value")
                return snap
            }
            snap.details = details
            snap.totalUsedGB = totalGB

            // 若未自訂名稱，以地區作為友善標題
            if config.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let firstRegion = details.first?.region, !firstRegion.isEmpty {
                snap.linkName = "\(firstRegion) eSIM"
            }

            snap.updatedAt = Date()
            snap.isStale = false
            snap.errorMessage = nil
            return snap
        } catch {
            snap.errorMessage = L("網路連線失敗：\(error.localizedDescription)", "网络连接失败：\(error.localizedDescription)", "Network error: \(error.localizedDescription)")
            return snap
        }
    }

    // MARK: - Generic JSON / Webpage Fallback

    private func fetchGenericURL(url: URL, config: TrafficLinkConfig) async -> TrafficSnapshot {
        var snap = TrafficSnapshot()
        snap.linkName = config.name.isEmpty ? (url.host ?? L("自訂流量", "自定义流量", "Traffic")) : config.name
        snap.url = config.url
        snap.isConfigured = true
        snap.totalLimitGB = config.totalLimitGB

        var req = URLRequest(url: url)
        req.httpMethod = "GET"

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                snap.errorMessage = L("自訂連結回應異常", "自定义链接响应异常", "Custom URL returned an error")
                return snap
            }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                switch Self.parseGenericJSON(json) {
                case .success(let usedGB, let limitGB, let statusLabel):
                    snap.totalUsedGB = usedGB
                    if snap.totalLimitGB == nil, let lim = limitGB {
                        snap.totalLimitGB = lim
                    }
                    snap.eSimStatusLabel = statusLabel
                    snap.updatedAt = Date()
                    snap.errorMessage = nil
                    return snap
                case .failure(let errMsg):
                    snap.errorMessage = errMsg
                    return snap
                }
            }
            if let html = String(data: data, encoding: .utf8), let usedGB = Self.usedDataInHTML(html) {
                snap.totalUsedGB = usedGB
                snap.eSimStatusLabel = "已擷取"
                snap.updatedAt = Date()
                return snap
            }
            snap.errorMessage = L("無法從此頁面解析流量數值（目前原生支援 BillionConnect / JSON 連結）", "无法从此页面解析流量数值（当前原生支持 BillionConnect / JSON 链接）", "Could not parse usage from page (supports BillionConnect & JSON links)")
            return snap
        } catch {
            snap.errorMessage = L("無法連線至連結", "无法连接至链接", "Could not connect to URL")
            return snap
        }
    }

    static func usedDataInHTML(_ html: String) -> Double? {
        let text = html.replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<(?:br\b[^>]*|/(?:p|div|td|li|tr))>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ", options: .caseInsensitive)
        let unit = #"([0-9]+(?:\.[0-9]+)?\s*(?:TB|GB|MB|KB|B))(?![A-Za-z])"#
        let label = #"(?:已(?:使用|用|消耗)(?:流量)?|\b(?:data\s+used|used(?:\s+data)?|data\s+consumed|consumed)\b)"#
        for pattern in [label + #"[\s:：=]*"# + unit, #"(?m)(?:^|[;|；。])[ \t]*"# + unit + #"[ \t]+"# + label + #"(?!\s*[:：=])"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(m.range(at: 1), in: text),
                  let used = Formatters.parseUsageGBStrict(String(text[range])), used.isFinite else { continue }
            return used
        }
        return nil
    }

    enum GenericJSONParseResult: Equatable {
        case success(usedGB: Double, limitGB: Double?, statusLabel: String)
        case failure(String)
    }

    /// 嚴格解析自訂 JSON 流量回應：先攔截明確錯誤訊號（即便同時帶 used_gb: 0 亦判定失敗），再要求至少一個有效非負用量欄位（單獨 {"used_gb":0} 有效）
    static func parseGenericJSON(_ json: [String: Any]) -> GenericJSONParseResult {
        // 1. 先檢查契約中明確的業務錯誤訊號（不把一般成功回應中的 message 當成錯誤）
        if let errText = (json["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !errText.isEmpty {
            return .failure(L("自訂連結回傳錯誤：\(errText)", "自定义链接返回错误：\(errText)", "Custom URL error: \(errText)"))
        }
        if let errText = (json["err"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !errText.isEmpty {
            return .failure(L("自訂連結回傳錯誤：\(errText)", "自定义链接返回错误：\(errText)", "Custom URL error: \(errText)"))
        }
        if let errText = (json["error_message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !errText.isEmpty {
            return .failure(L("自訂連結回傳錯誤：\(errText)", "自定义链接返回错误：\(errText)", "Custom URL error: \(errText)"))
        }
        if let ok = json["ok"] as? Bool, !ok {
            let msg = (json["message"] as? String) ?? "ok=false"
            return .failure(L("自訂連結回傳錯誤：\(msg)", "自定义链接返回错误：\(msg)", "Custom URL error: \(msg)"))
        }
        if let success = json["success"] as? Bool, !success {
            let msg = (json["message"] as? String) ?? "success=false"
            return .failure(L("自訂連結回傳錯誤：\(msg)", "自定义链接返回错误：\(msg)", "Custom URL error: \(msg)"))
        }
        if let statusStr = (json["status"] as? String)?.lowercased(), statusStr == "error" || statusStr == "failed" {
            let msg = (json["message"] as? String) ?? statusStr
            return .failure(L("自訂連結回傳錯誤：\(msg)", "自定义链接返回错误：\(msg)", "Custom URL error: \(msg)"))
        }

        func numericDouble(_ any: Any?) -> Double? {
            if let n = any as? NSNumber {
                if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
                let v = n.doubleValue
                return (v.isFinite && v >= 0) ? v : nil
            }
            if let s = any as? String, let v = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)), v.isFinite, v >= 0 {
                return v
            }
            return nil
        }

        let usedGB: Double?
        if let n = numericDouble(json["used_gb"]) ?? numericDouble(json["usedGB"]) {
            usedGB = n
        } else if let usedStr = (json["used"] as? String) ?? (json["usage"] as? String) {
            usedGB = Formatters.parseUsageGBStrict(usedStr)
        } else {
            usedGB = nil
        }

        guard let validUsed = usedGB else {
            if let errText = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !errText.isEmpty {
                return .failure(L("自訂連結回傳錯誤：\(errText)", "自定义链接返回错误：\(errText)", "Custom URL error: \(errText)"))
            }
            return .failure(L("JSON 回傳缺少有效流量數值欄位（需含 used_gb / used / usage）", "JSON 返回缺少有效流量数值字段（需含 used_gb / used / usage）", "JSON response missing valid usage field (expected used_gb / used / usage)"))
        }

        let lim = AppSettings.sanitizeOptionalPositive(numericDouble(json["total_gb"]) ?? numericDouble(json["limit_gb"]))
        let status = (json["status"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "已連線"
        return .success(usedGB: validUsed, limitGB: lim, statusLabel: status)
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
        return raw.isEmpty ? L("累計", "累计", "Total") : raw
    }
}
