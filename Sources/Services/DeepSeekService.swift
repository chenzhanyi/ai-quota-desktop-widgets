import Foundation
import Security

final class DeepSeekService {
    private static let keychainService = "com.local.aiquota.deepseek"
    private let session: URLSession
    private let isEphemeral: Bool
    private let customLedgerURL: URL?
    private let ledgerLock = NSLock()

    private struct AccountLedger: Codable {
        var lastBalance: Double?
        var peakBalance: Double = 100.0
        var currency: String = "CNY"
        var dailySpend: [String: Double] = [:]
        var dailyClosing: [String: Double] = [:]
    }

    private struct LedgerStore: Codable {
        var accounts: [String: AccountLedger] = [:]
    }

    init(ephemeral: Bool = false, ledgerURL: URL? = nil) {
        self.isEphemeral = ephemeral
        self.customLedgerURL = ledgerURL
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Keychain API Key Management (絕不寫入明文設定檔)

    static func maskKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 8 else { return "sk-••••" }
        return "\(trimmed.prefix(5))••••\(trimmed.suffix(4))"
    }

    /// 安全寫入鑰匙圈：優先 SecItemUpdate 就地更新（絕不先刪除舊值），僅在找不到項目時才 SecItemAdd
    static func saveAPIKeyWithStatus(_ key: String, for accountId: UUID) -> OSStatus {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return errSecParam }

        let searchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: accountId.uuidString
        ]
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(searchQuery as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return errSecSuccess
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = searchQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(addQuery as CFDictionary, nil)
        }
        return updateStatus
    }

    static func saveAPIKey(_ key: String, for accountId: UUID) -> Bool {
        saveAPIKeyWithStatus(key, for: accountId) == errSecSuccess
    }

    static func readAPIKey(for accountId: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: accountId.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8), !str.isEmpty else {
            return nil
        }
        return str
    }

    static func deleteAPIKey(for accountId: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: accountId.uuidString
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Official Balance API + Local Daily Spend Ledger

    func fetchBalance(
        account: DeepSeekAccountConfig,
        shouldCommitLedger: @escaping () -> Bool = { true }
    ) async -> DeepSeekSnapshot {
        var snap = DeepSeekSnapshot()
        snap.accountID = account.id
        snap.accountName = account.name.isEmpty ? "DeepSeek" : account.name
        snap.isConfigured = true
        snap.lowBalanceThreshold = account.lowBalanceAlert

        guard let apiKey = Self.readAPIKey(for: account.id), !apiKey.isEmpty else {
            snap.errorMessage = L("在系統鑰匙圈找不到此帳號的 API Key，請重新貼上儲存", "在系统钥匙串找不到此账号的 API Key，请重新粘贴保存", "API Key not found in Keychain. Please paste and save again.")
            return snap
        }

        guard let url = URL(string: "https://api.deepseek.com/user/balance") else {
            snap.errorMessage = L("無效的 DeepSeek 介面位址", "无效的 DeepSeek 接口地址", "Invalid DeepSeek API URL")
            return snap
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                snap.errorMessage = L("無法取得伺服器回應", "无法获取服务器响应", "No server response")
                return snap
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                snap.errorMessage = L("DeepSeek API Key 無效或已失效（HTTP \(http.statusCode)）", "DeepSeek API Key 无效或已失效（HTTP \(http.statusCode)）", "Invalid or expired DeepSeek API Key (HTTP \(http.statusCode))")
                return snap
            }
            guard (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                snap.errorMessage = L("餘額查詢失敗（HTTP \(http.statusCode)）", "余额查询失败（HTTP \(http.statusCode)）", "Balance query failed (HTTP \(http.statusCode))")
                return snap
            }

            snap.isAvailable = (json["is_available"] as? Bool) ?? true

            // 嚴格解析餘額：區分明確的 0 與缺失/空陣列/非有限值；資料不完整時絕不寫入帳本製造虛假花費
            guard let chosen = Self.parseBalancePayload(json) else {
                snap.errorMessage = L("官方回傳缺少有效餘額欄位，已保留上次紀錄", "官方返回缺少有效余额字段，已保留上次记录", "Response missing valid balance fields; previous record preserved")
                return snap
            }

            snap.currency = chosen.currency
            snap.totalBalance = chosen.total
            snap.toppedUpBalance = chosen.topped
            snap.grantedBalance = chosen.granted

            // 將序號有效性檢查與帳本讀改寫放在同一個 ledgerLock 內原子執行（消除鎖前檢查到入鎖間的競爭視窗）
            let hasManualTank = (account.referenceTankAmount ?? 0) > 0
            let ledgerStats = recordAndComputeLedger(
                accountId: account.id.uuidString,
                newBalance: snap.totalBalance,
                currency: snap.currency,
                manualReference: account.referenceTankAmount,
                lowBalanceAlert: account.lowBalanceAlert,
                shouldPersist: shouldCommitLedger
            )
            snap.hasManualReferenceTank = hasManualTank
            snap.referenceTank = ledgerStats.referenceTank
            snap.todaySpend = ledgerStats.today
            snap.spend7d = ledgerStats.days7
            snap.spend30d = ledgerStats.days30
            snap.dailySpends30d = ledgerStats.series30d
            snap.updatedAt = Date()
            snap.isStale = false
            snap.errorMessage = nil
            return snap
        } catch {
            snap.errorMessage = L("網路連線異常：\(error.localizedDescription)", "网络连接异常：\(error.localizedDescription)", "Network error: \(error.localizedDescription)")
            return snap
        }
    }

    /// 嚴格解析 DeepSeek /user/balance 回傳；空陣列、缺 total_balance 或非有限數值皆回傳 nil
    static func parseBalancePayload(_ json: [String: Any]) -> (currency: String, total: Double, topped: Double, granted: Double)? {
        guard let infos = json["balance_infos"] as? [[String: Any]], !infos.isEmpty else {
            return nil
        }
        var parsed: [(currency: String, total: Double, topped: Double, granted: Double)] = []
        for item in infos {
            guard let rawCur = (item["currency"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawCur.isEmpty,
                  let tot = parseFiniteAmount(item["total_balance"]),
                  tot >= 0 else {
                continue
            }
            let top = parseFiniteAmount(item["topped_up_balance"]).flatMap { $0 >= 0 ? $0 : nil } ?? 0.0
            let grt = parseFiniteAmount(item["granted_balance"]).flatMap { $0 >= 0 ? $0 : nil } ?? 0.0
            parsed.append((rawCur, tot, top, grt))
        }
        guard !parsed.isEmpty else { return nil }
        return parsed.max { a, b in
            if a.total != b.total { return a.total < b.total }
            return a.currency.uppercased() != "CNY" && b.currency.uppercased() == "CNY"
        } ?? parsed[0]
    }

    static func parseFiniteAmount(_ any: Any?) -> Double? {
        let value: Double?
        if let s = any as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            value = trimmed.isEmpty ? nil : Double(trimmed)
        } else if let n = any as? NSNumber {
            // 排除 Bool 被橋接為 NSNumber
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                value = nil
            } else {
                value = n.doubleValue
            }
        } else {
            value = nil
        }
        guard let v = value, v.isFinite else { return nil }
        return v
    }

    // MARK: - Local Ledger Persistence

    private var effectiveLedgerURL: URL {
        if let customLedgerURL { return customLedgerURL }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("AIQuota", isDirectory: true)
        return dir.appendingPathComponent("deepseek-ledger.json")
    }

    private func loadLedgerStore() -> LedgerStore {
        let url = effectiveLedgerURL
        guard !isEphemeral,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LedgerStore.self, from: data) else {
            return LedgerStore()
        }
        return decoded
    }

    private func saveLedgerStore(_ store: LedgerStore) {
        guard !isEphemeral else { return }
        let url = effectiveLedgerURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(store)
            try data.write(to: url, options: .atomic)
        } catch {}
    }

    /// 當同一設定項目改綁為另一把不同的 API Key 時，僅重置上次餘額基準（保留歷史花費紀錄），避免跨帳號首查產生虛假差額花費
    func resetBalanceBaseline(for accountId: String) {
        ledgerLock.lock()
        defer { ledgerLock.unlock() }
        var store = loadLedgerStore()
        guard var acct = store.accounts[accountId] else { return }
        acct.lastBalance = nil
        store.accounts[accountId] = acct
        saveLedgerStore(store)
    }

    func recordAndComputeLedger(
        accountId: String,
        newBalance: Double,
        currency: String,
        manualReference: Double?,
        lowBalanceAlert: Double,
        persist: Bool = true,
        shouldPersist: (() -> Bool)? = nil,
        now: Date = Date()
    ) -> (referenceTank: Double, today: Double, days7: Double, days30: Double, series30d: [DeepSeekDailySpendPoint]) {
        ledgerLock.lock()
        defer { ledgerLock.unlock() }

        let allowPersist = persist && (shouldPersist?() ?? true)

        var store = loadLedgerStore()
        let autoFloor = max(lowBalanceAlert * 2.5, 20.0)
        var acct = store.accounts[accountId] ?? AccountLedger(
            lastBalance: nil,
            peakBalance: max(newBalance, autoFloor),
            currency: currency,
            dailySpend: [:],
            dailyClosing: [:]
        )

        // 若幣別改變則重置帳本基準
        if acct.currency != currency {
            acct = AccountLedger(lastBalance: nil, peakBalance: max(newBalance, autoFloor), currency: currency)
        }

        // 自動修正舊版首次建立帳本時預設寫入的 50.0 假峰值
        if acct.dailySpend.isEmpty, abs(acct.peakBalance - 50.0) < 0.001, newBalance < 50.0 {
            acct.peakBalance = max(newBalance, autoFloor)
        }

        let todayKey = Formatters.dayKeyFormatter.string(from: now)

        if allowPersist {
            if let prev = acct.lastBalance {
                let diff = prev - newBalance
                if diff > 0.0001 {
                    // 餘額減少 -> 計入今日花費
                    acct.dailySpend[todayKey, default: 0.0] += diff
                } else if newBalance > acct.peakBalance {
                    // 充值後餘額創新高 -> 更新滿格峰值
                    acct.peakBalance = newBalance
                }
            } else {
                acct.peakBalance = max(acct.peakBalance, newBalance, autoFloor)
            }

            acct.lastBalance = newBalance
            acct.dailyClosing[todayKey] = newBalance

            // 清理超過 120 天的歷史紀錄
            let cal = Calendar.current
            if let oldCutoff = cal.date(byAdding: .day, value: -120, to: cal.startOfDay(for: now)) {
                let cutoffKey = Formatters.dayKeyFormatter.string(from: oldCutoff)
                acct.dailySpend = acct.dailySpend.filter { $0.key >= cutoffKey }
                acct.dailyClosing = acct.dailyClosing.filter { $0.key >= cutoffKey }
            }

            store.accounts[accountId] = acct
            saveLedgerStore(store)
        }

        let cal = Calendar.current

        // 組裝近 30 天序列
        let todayStart = cal.startOfDay(for: now)
        var series: [DeepSeekDailySpendPoint] = []
        var sum7 = 0.0
        var sum30 = 0.0

        for offset in stride(from: -29, through: 0, by: 1) {
            guard let d = cal.date(byAdding: .day, value: offset, to: todayStart) else { continue }
            let k = Formatters.dayKeyFormatter.string(from: d)
            let short = Formatters.shortDateFormatter.string(from: d)
            let sp = acct.dailySpend[k] ?? 0.0
            let closing = acct.dailyClosing[k]
            series.append(DeepSeekDailySpendPoint(dateKey: k, shortLabel: short, spend: sp, closingBalance: closing))
            sum30 += sp
            if offset >= -6 {
                sum7 += sp
            }
        }

        let ref: Double
        if let m = manualReference, m > 0 {
            ref = max(m, newBalance)
        } else {
            ref = max(acct.peakBalance, newBalance, 10.0)
        }
        let todaySp = acct.dailySpend[todayKey] ?? 0.0
        return (ref, todaySp, sum7, sum30, series)
    }
}
