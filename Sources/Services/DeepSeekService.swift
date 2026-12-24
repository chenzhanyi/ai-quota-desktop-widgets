import Foundation
import Security

final class DeepSeekService: Sendable {
    private static let keychainService = "com.local.aiquota.deepseek"
    private let session: URLSession
    private let readKey: @Sendable (UUID, Bool) throws -> String?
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
        var wallets: [String: [String: AccountLedger]] = [:]

        enum CodingKeys: String, CodingKey { case wallets, accounts }
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if c.contains(.wallets) {
                wallets = try c.decode([String: [String: AccountLedger]].self, forKey: .wallets)
            } else {
                let legacy = try c.decode([String: AccountLedger].self, forKey: .accounts)
                wallets = legacy.mapValues { [$0.currency.uppercased(): $0] }
            }
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(wallets, forKey: .wallets)
        }
    }

    init(ephemeral: Bool = false, ledgerURL: URL? = nil, configuration: URLSessionConfiguration = .ephemeral,
         readKey: @escaping @Sendable (UUID, Bool) throws -> String? = { try DeepSeekService.readAPIKey(for: $0, interactive: $1) }) {
        self.readKey = readKey
        self.isEphemeral = ephemeral
        self.customLedgerURL = ledgerURL
        let cfg = configuration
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
        return QuotaKeychain.write {
            let status = SecItemUpdate(searchQuery as CFDictionary, updateAttrs as CFDictionary)
            guard status == errSecItemNotFound else { return status }
            return SecItemAdd(searchQuery.merging(updateAttrs) { _, new in new } as CFDictionary, nil)
        }
    }

    static func readAPIKey(for accountId: UUID, interactive: Bool = false) throws -> String? {
        let data = try QuotaKeychain.read(service: keychainService, account: accountId.uuidString, interactive: interactive)
        return String(data: data, encoding: .utf8)
    }

    /// A missing item can be replaced. A temporarily unreadable one cannot be compared.
    func keyBeforeSaving(_ id: UUID) throws -> String? {
        do {
            guard let key = try readKey(id, false) else { throw QuotaKeychain.ReadError.failure(errSecDecode) }
            return key
        } catch QuotaKeychain.ReadError.missing {
            return nil
        }
    }

    static func deleteAPIKey(for accountId: UUID) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: accountId.uuidString
        ]
        return QuotaKeychain.write { SecItemDelete(query as CFDictionary) }
    }

    // MARK: - Official Balance API + Local Daily Spend Ledger

    func fetchBalance(
        account: DeepSeekAccountConfig,
        interactive: Bool = false,
        shouldCommitLedger: @escaping @Sendable () -> Bool = { true }
    ) async -> DeepSeekSnapshot {
        var snap = DeepSeekSnapshot()
        snap.accountID = account.id
        snap.accountName = account.name.isEmpty ? "DeepSeek" : account.name
        snap.isConfigured = true
        snap.lowBalanceThreshold = account.lowBalanceAlert

        let key: String?
        do {
            key = try readKey(account.id, interactive)
        } catch QuotaKeychain.ReadError.missing {
            key = nil
        } catch QuotaKeychain.ReadError.needsPermission {
            snap.needsKeychainAccess = true
            snap.errorMessage = L("點 ↻ 授權讀取鑰匙圈。選「永遠允許」可記住授權。", "点 ↻ 授权读取钥匙串。选「始终允许」可记住授权。", "Click ↻ for Keychain access. Choose Always Allow to remember.")
            return snap
        } catch {
            snap.credentialRejected = true
            snap.errorMessage = L("無法讀取 DeepSeek 鑰匙圈項目", "无法读取 DeepSeek 钥匙串项目", "Cannot read the DeepSeek Keychain item.")
            return snap
        }
        guard let apiKey = key, !apiKey.isEmpty else {
            snap.credentialRejected = true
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
                snap.credentialRejected = true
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
            let balances = Self.parseBalancePayload(json)
            guard !balances.isEmpty else {
                snap.errorMessage = L("官方回傳缺少有效餘額欄位", "官方返回缺少有效余额字段", "Response missing valid balance fields")
                return snap
            }
            let wallets: [DeepSeekWallet]
            do {
                wallets = try recordBalances(balances, accountId: account.id.uuidString,
                    manualReference: account.referenceTankAmount, lowBalanceAlert: account.lowBalanceAlert,
                    shouldPersist: shouldCommitLedger)
            } catch {
                snap.errorMessage = L("無法讀寫本機餘額帳本", "无法读写本地余额账本", "Could not read or save the balance ledger")
                return snap
            }
            let chosen = wallets.first(where: { $0.total > 0 }) ?? wallets[0]
            snap.currency = chosen.currency
            snap.totalBalance = chosen.total
            snap.toppedUpBalance = chosen.topped
            snap.grantedBalance = chosen.granted
            snap.otherWallets = wallets.filter { $0.currency != chosen.currency }
            snap.hasManualReferenceTank = (account.referenceTankAmount ?? 0) > 0
            snap.referenceTank = chosen.referenceTank
            snap.todaySpend = chosen.today
            snap.spend7d = chosen.days7
            snap.spend30d = chosen.days30
            snap.dailySpends30d = chosen.series30d
            snap.updatedAt = Date()
            snap.isStale = false
            snap.errorMessage = nil
            return snap
        } catch {
            snap.errorMessage = L("網路連線異常：\(error.localizedDescription)", "网络连接异常：\(error.localizedDescription)", "Network error: \(error.localizedDescription)")
            return snap
        }
    }

    static func parseBalancePayload(_ json: [String: Any]) -> [DeepSeekWallet] {
        guard let infos = json["balance_infos"] as? [[String: Any]] else { return [] }
        var wallets: [String: DeepSeekWallet] = [:]
        for item in infos {
            guard let rawCur = (item["currency"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawCur.isEmpty,
                  let tot = parseFiniteAmount(item["total_balance"]),
                  tot >= 0 else {
                continue
            }
            let top = parseFiniteAmount(item["topped_up_balance"]).flatMap { $0 >= 0 ? $0 : nil } ?? 0.0
            let grt = parseFiniteAmount(item["granted_balance"]).flatMap { $0 >= 0 ? $0 : nil } ?? 0.0
            let currency = rawCur.uppercased()
            wallets[currency] = DeepSeekWallet(currency: currency, total: tot, topped: top, granted: grt)
        }
        return wallets.values.sorted { $0.currency < $1.currency }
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
        let dir = AppVariant.supportDirectory
        return dir.appendingPathComponent("deepseek-ledger.json")
    }

    private func loadLedgerStore() throws -> LedgerStore {
        guard !isEphemeral else { return LedgerStore() }
        do {
            return try JSONDecoder().decode(LedgerStore.self, from: Data(contentsOf: effectiveLedgerURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return LedgerStore()
        }
    }

    private func saveLedgerStore(_ store: LedgerStore) throws {
        guard !isEphemeral else { return }
        let url = effectiveLedgerURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(store).write(to: url, options: .atomic)
    }

    func resetBalanceBaseline(for accountId: String) {
        ledgerLock.withLock {
            guard var store = try? loadLedgerStore(), let wallets = store.wallets[accountId] else { return }
            for currency in wallets.keys { store.wallets[accountId]?[currency]?.lastBalance = nil }
            try? saveLedgerStore(store)
        }
    }

    func recordBalances(_ balances: [DeepSeekWallet], accountId: String, manualReference: Double?,
                        lowBalanceAlert: Double, shouldPersist: () -> Bool = { true },
                        now: Date = Date()) throws -> [DeepSeekWallet] {
        try ledgerLock.withLock {
            var store = try loadLedgerStore()
            let persist = shouldPersist()
            var histories = store.wallets[accountId] ?? [:]
            let results = balances.map { balance in
                Self.updateWallet(balance, histories: &histories, manualReference: manualReference,
                                  lowBalanceAlert: lowBalanceAlert, persist: persist, now: now)
            }
            if persist {
                store.wallets[accountId] = histories
                try saveLedgerStore(store)
            }
            return results
        }
    }

    private static func updateWallet(_ balance: DeepSeekWallet, histories: inout [String: AccountLedger],
                                     manualReference: Double?, lowBalanceAlert: Double,
                                     persist: Bool, now: Date) -> DeepSeekWallet {
        let newBalance = balance.total
        let currency = balance.currency
        let autoFloor = max(lowBalanceAlert * 2.5, 20.0)
        var acct = histories[currency] ?? AccountLedger(
            lastBalance: nil,
            peakBalance: max(newBalance, autoFloor),
            currency: currency,
            dailySpend: [:],
            dailyClosing: [:]
        )

        // 自動修正舊版首次建立帳本時預設寫入的 50.0 假峰值
        if acct.dailySpend.isEmpty, abs(acct.peakBalance - 50.0) < 0.001, newBalance < 50.0 {
            acct.peakBalance = max(newBalance, autoFloor)
        }

        let todayKey = Formatters.dayKeyFormatter.string(from: now)

        if persist {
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

            histories[currency] = acct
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
        var result = balance
        result.referenceTank = ref
        result.today = todaySp
        result.days7 = sum7
        result.days30 = sum30
        result.series30d = series
        return result
    }
}
