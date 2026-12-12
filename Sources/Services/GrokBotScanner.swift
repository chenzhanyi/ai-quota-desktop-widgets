import Foundation

/// 純本機、唯讀掃描 Grok Bot 桌面版快取（不碰憑證、不發送任何網路請求）
/// 資料路徑：~/Library/Application Support/Grok Bot/sand-client-persistence/*.blob
final class GrokBotScanner {
    private let fm = FileManager.default
    private let persistenceDir: URL

    init(persistenceDir: URL? = nil) {
        if let persistenceDir {
            self.persistenceDir = persistenceDir
        } else if let envOverride = ProcessInfo.processInfo.environment["GROKBOT_PERSISTENCE_DIR"], !envOverride.isEmpty {
            self.persistenceDir = URL(fileURLWithPath: envOverride, isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: "\(NSHomeDirectory())/Library/Application Support", isDirectory: true)
            self.persistenceDir = appSupport
                .appendingPathComponent("Grok Bot", isDirectory: true)
                .appendingPathComponent("sand-client-persistence", isDirectory: true)
        }
    }

    func scan(now: Date = Date()) -> GrokBotSnapshot {
        var snap = GrokBotSnapshot()

        let appInstalled = fm.fileExists(atPath: "/Applications/Grok Bot.app")
            || fm.fileExists(atPath: "\(NSHomeDirectory())/Applications/Grok Bot.app")
            || fm.fileExists(atPath: persistenceDir.path)
        snap.isInstalled = appInstalled

        guard fm.fileExists(atPath: persistenceDir.path),
              let files = try? fm.contentsOfDirectory(at: persistenceDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            snap.statusNote = appInstalled
                ? L("尚未找到本機額度快取（請先開啟一次 Grok Bot）", "尚未找到本地额度缓存（请先打开一次 Grok Bot）", "Local quota cache not found (launch Grok Bot once)")
                : L("未偵測到 Grok Bot 應用程式", "未检测到 Grok Bot 应用程序", "Grok Bot app not detected")
            return snap
        }

        // 解碼所有 Base32 檔名，對應回 sand.client.slice.* 鍵值
        var decodedEntries: [(key: String, url: URL, modDate: Date)] = []
        for url in files where url.pathExtension == "blob" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard let decodedKey = Self.decodeBase32UTF8(stem) else { continue }
            let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            decodedEntries.append((decodedKey, url, mod))
        }

        // 1. 取得目前作用中帳號（client-meta.account-slot）
        var activeAccountEncoded: String? = nil
        if let slotEntry = decodedEntries.first(where: { $0.key.hasSuffix(".client-meta.account-slot") }),
           let json = readJSONDict(at: slotEntry.url),
           let rawAccount = json["value"] as? String, !rawAccount.isEmpty {
            // 檔案鍵中 "|" 會被編碼為 "%7C"
            activeAccountEncoded = rawAccount.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawAccount
        }

        func matchesActiveAccount(_ key: String) -> Bool {
            guard let activeAccountEncoded else { return true }
            return key.contains("account.\(activeAccountEncoded).")
        }

        // 2. 讀取每週額度快取 (*.weekly-usage.cache)
        let usageCandidates = decodedEntries
            .filter { $0.key.hasSuffix(".weekly-usage.cache") }
            .sorted { a, b in
                let aMatch = matchesActiveAccount(a.key)
                let bMatch = matchesActiveAccount(b.key)
                if aMatch != bMatch { return aMatch }
                return a.modDate > b.modDate
            }

        if let usageEntry = usageCandidates.first,
           let root = readJSONDict(at: usageEntry.url),
           let val = root["value"] as? [String: Any],
           let reading = val["reading"] as? [String: Any],
           let usage = reading["usage"] as? [String: Any] {
            snap.isAvailable = true
            snap.percentUsed = min(100.0, max(0.0, parseDouble(usage["percentUsed"]) ?? 0.0))
            if let resetMs = parseDouble(usage["nextResetMs"]), resetMs > 1e11 {
                snap.nextResetAt = Date(timeIntervalSince1970: resetMs / 1000.0)
            }
            if let readMs = parseDouble(reading["readAtMs"]), readMs > 1e11 {
                snap.readAt = Date(timeIntervalSince1970: readMs / 1000.0)
            } else {
                snap.readAt = usageEntry.modDate
            }
            if let expMs = parseDouble(val["expiresAtMs"]), expMs > 1e11 {
                snap.cacheExpiresAt = Date(timeIntervalSince1970: expMs / 1000.0)
            }
            if let unified = usage["unifiedPlanName"] as? String, !unified.isEmpty {
                snap.planName = unified
            }
            if let label = usage["grokPlanLabel"] as? String, !label.isEmpty {
                snap.planLabel = label
            }
            snap.wouldRefuseSend = (usage["wouldRefuseSend"] as? Bool) ?? false
            snap.isSandTrial = (usage["isSandTrial"] as? Bool) ?? false
            snap.prepaidBalanceCents = parseInt(usage["prepaidBalanceCents"]) ?? 0

            if let trial = usage["trialCredits"] as? [String: Any] {
                snap.trialCreditsRemainingCents = parseInt(trial["remainingCents"])
                snap.trialCreditsTotalCents = parseInt(trial["totalCents"])
                if let expMs = parseDouble(trial["expiresMs"]), expMs > 1e11 {
                    snap.trialCreditsExpiresAt = Date(timeIntervalSince1970: expMs / 1000.0)
                }
            }

            if let od = usage["onDemand"] as? [String: Any] {
                snap.onDemandUsedCents = parseInt(od["usedCents"]) ?? parseInt(od["spentCents"])
                snap.onDemandLimitCents = parseInt(od["limitCents"]) ?? parseInt(od["capCents"])
            }

            snap.depletionEstimate = Formatters.estimateDepletion(
                usedPercent: snap.percentUsed,
                windowMinutes: 10080,
                resetsAt: snap.nextResetAt,
                now: now
            )
        } else {
            snap.statusNote = L("尚未找到 Grok Bot 每週額度快取", "尚未找到 Grok Bot 每周额度缓存", "Grok Bot weekly quota cache not found")
        }

        // 3. 讀取 Bot 名冊 (*.roster.last-roster)
        var agentNames: [String: String] = [:]
        if let rosterEntry = decodedEntries
            .filter({ $0.key.hasSuffix(".roster.last-roster") })
            .sorted(by: { matchesActiveAccount($0.key) && !matchesActiveAccount($1.key) || $0.modDate > $1.modDate })
            .first,
           let root = readJSONDict(at: rosterEntry.url),
           let val = root["value"] as? [String: Any],
           let rows = val["rows"] as? [[String: Any]] {
            snap.totalAgentsCount = rows.count
            for row in rows {
                if let id = row["id"] as? String {
                    let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = (row["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    agentNames[id] = (name?.isEmpty == false ? name! : (title?.isEmpty == false ? title! : String(id.prefix(8))))
                }
            }
        }

        // 4. 掃描對話副本 (*.transcript.replicas.<agentId>) 統計近 7 天互動趨勢與活躍 Bot
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let cutoff7d = cal.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        let todayKey = Formatters.dayKeyFormatter.string(from: now)

        var dailyCounts: [String: Int] = [:]
        var agentStats: [GrokBotAgentStat] = []

        let replicaEntries = decodedEntries.filter {
            $0.key.contains(".transcript.replicas.") && matchesActiveAccount($0.key)
        }

        for entry in replicaEntries {
            guard let agentId = entry.key.components(separatedBy: ".transcript.replicas.").last,
                  !agentId.isEmpty,
                  let root = readJSONDict(at: entry.url),
                  let val = root["value"] as? [String: Any],
                  let items = val["entries"] as? [[String: Any]] else { continue }

            var count7d = 0
            var latestAt: Date? = nil

            for item in items {
                guard let tsMs = parseDouble(item["timestampMs"]) ?? parseDouble(item["createdAtMs"]),
                      tsMs > 1e11 else { continue }
                let d = Date(timeIntervalSince1970: tsMs / 1000.0)
                if latestAt == nil || d > latestAt! {
                    latestAt = d
                }
                if d >= cutoff7d && d <= now.addingTimeInterval(3600) {
                    let dk = Formatters.dayKeyFormatter.string(from: d)
                    dailyCounts[dk, default: 0] += 1
                    count7d += 1
                }
            }

            if count7d > 0 {
                let name = agentNames[agentId] ?? "Bot \(String(agentId.prefix(6)))"
                agentStats.append(GrokBotAgentStat(id: agentId, name: name, recentMessages7d: count7d, lastActivityAt: latestAt))
            }
        }

        // 組裝近 7 天每日序列
        var series7d: [GrokBotDailyActivityPoint] = []
        var total7d = 0
        for offset in stride(from: -6, through: 0, by: 1) {
            guard let d = cal.date(byAdding: .day, value: offset, to: todayStart) else { continue }
            let dk = Formatters.dayKeyFormatter.string(from: d)
            let short = String(Formatters.shortDateFormatter.string(from: d).suffix(2))
            let c = dailyCounts[dk] ?? 0
            total7d += c
            series7d.append(GrokBotDailyActivityPoint(dateKey: dk, shortLabel: short, messageCount: c))
        }

        snap.dailyActivity7d = series7d
        snap.messages7d = total7d
        snap.todayMessages = dailyCounts[todayKey] ?? 0
        snap.activeAgents7dCount = agentStats.count
        snap.topAgents = agentStats.sorted {
            if $0.recentMessages7d != $1.recentMessages7d {
                return $0.recentMessages7d > $1.recentMessages7d
            }
            return ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast)
        }
        if snap.totalAgentsCount == 0 {
            snap.totalAgentsCount = replicaEntries.count
        }

        return snap
    }

    // MARK: - Helpers

    private func readJSONDict(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private func parseDouble(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private func parseInt(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    /// RFC 4648 Base32（忽略大小寫與填充）解碼為 UTF-8 字串
    static func decodeBase32UTF8(_ input: String) -> String? {
        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bitsLeft = 0

        for ch in input.utf8 {
            let val: UInt32
            switch ch {
            case 65...90:   val = UInt32(ch - 65)        // A-Z
            case 97...122:  val = UInt32(ch - 97)        // a-z
            case 50...55:   val = UInt32(ch - 50 + 26)   // 2-7
            case 61:        continue                     // '=' padding
            default:        return nil
            }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                bytes.append(UInt8((buffer >> bitsLeft) & 0xFF))
            }
        }
        return String(bytes: bytes, encoding: .utf8)
    }
}
