import Foundation

// From the repository root:
// CLANG_MODULE_CACHE_PATH=/tmp/aiquota-swift-module-cache swiftc -parse-as-library -module-cache-path /tmp/aiquota-swift-module-cache Sources/Models/*.swift Sources/Services/{GrokBotScanner,Formatters,Localization}.swift Tests/GrokBotScannerTests.swift -o /tmp/check-grokbot && /tmp/check-grokbot
@main
enum GrokBotScannerTests {
    private static let base32Alphabet = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)

    private static func encodeBase32Lower(_ text: String) -> String {
        var out: [UInt8] = []
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for byte in text.utf8 {
            buffer = (buffer << 8) | UInt32(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                bitsLeft -= 5
                let idx = Int((buffer >> bitsLeft) & 0x1F)
                out.append(base32Alphabet[idx])
            }
        }
        if bitsLeft > 0 {
            let idx = Int((buffer << (5 - bitsLeft)) & 0x1F)
            out.append(base32Alphabet[idx])
        }
        return String(bytes: out, encoding: .utf8)!
    }

    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let resetMs = Int64(now.addingTimeInterval(3 * 86400).timeIntervalSince1970 * 1000)
        let expMs = Int64(now.addingTimeInterval(5 * 86400).timeIntervalSince1970 * 1000)

        func writeBlob(key: String, json: String) throws {
            let fname = encodeBase32Lower(key) + ".blob"
            try json.write(to: dir.appendingPathComponent(fname), atomically: true, encoding: .utf8)
        }

        try writeBlob(
            key: "sand.client.slice.client-meta.account-slot",
            json: #"{"schemaVersion":1,"value":"grok|user_test_123"}"#
        )
        try writeBlob(
            key: "sand.client.slice.account.grok%7Cuser_test_123.weekly-usage.cache",
            json: """
            {"schemaVersion":3,"value":{"kind":"present","reading":{"usage":{"percentUsed":24.5,"nextResetMs":\(resetMs),"isSandTrial":false,"prepaidBalanceCents":0,"wouldRefuseSend":false,"trialCredits":{"remainingCents":59,"totalCents":250,"expiresMs":\(expMs)},"grokPlanLabel":"Grok Bot Plan","unifiedPlanName":"Premium"},"readAtMs":\(nowMs - 60_000)},"expiresAtMs":\(nowMs + 86_400_000)}}
            """
        )
        try writeBlob(
            key: "sand.client.slice.account.grok%7Cuser_test_123.roster.last-roster",
            json: #"{"schemaVersion":4,"value":{"rows":[{"id":"bot-a","name":"Research Bot"},{"id":"bot-b","name":"Design Bot"}]}}"#
        )
        try writeBlob(
            key: "sand.client.slice.account.grok%7Cuser_test_123.transcript.replicas.bot-a",
            json: """
            {"schemaVersion":1,"value":{"entries":[{"kind":"message","timestampMs":\(nowMs - 10_000)},{"kind":"message","timestampMs":\(nowMs - 86_400_000)}]}}
            """
        )
        try writeBlob(
            key: "sand.client.slice.account.grok%7Cuser_test_123.transcript.replicas.bot-b",
            json: """
            {"schemaVersion":1,"value":{"entries":[{"kind":"message","timestampMs":\(nowMs - 20_000)}]}}
            """
        )

        let scanner = GrokBotScanner(persistenceDir: dir)
        let snap = scanner.scan(now: now)
        precondition(snap.isAvailable)
        precondition(abs(snap.percentUsed - 24.5) < 0.01)
        precondition(snap.planName == "Premium")
        precondition(snap.trialCreditsRemainingCents == 59 && snap.trialCreditsTotalCents == 250)
        precondition(snap.hasActiveTrialCredits(at: now))
        precondition(!snap.hasActiveTrialCredits(at: now.addingTimeInterval(6 * 86400))) // 過期後自動隱藏
        var depleted = snap
        depleted.trialCreditsRemainingCents = 0
        precondition(!depleted.hasActiveTrialCredits(at: now)) // 用完後自動隱藏
        precondition(snap.totalAgentsCount == 2 && snap.activeAgents7dCount == 2)
        precondition(snap.messages7d == 3 && snap.todayMessages == 2)
        precondition(snap.topAgents.first?.name == "Research Bot" && snap.topAgents.first?.recentMessages7d == 2)
        precondition(snap.dailyActivity7d.count == 7)

        // Review #09: Multi-account strict isolation tests
        // Case A: Active account switched to user_new_456 which has NO cache yet -> must NOT show old user_test_123 quota/roster
        try writeBlob(
            key: "sand.client.slice.client-meta.account-slot",
            json: #"{"schemaVersion":1,"value":"grok|user_new_456"}"#
        )
        let newAcctEmpty = scanner.scan(now: now)
        precondition(!newAcctEmpty.isAvailable, "New account without cache must not inherit old account quota")
        precondition(newAcctEmpty.totalAgentsCount == 0, "New account without roster must not inherit old account roster")

        // Case B: Old account has NEWER roster modDate, both accounts have caches -> must strictly pick active account user_new_456
        try writeBlob(
            key: "sand.client.slice.account.grok%7Cuser_new_456.weekly-usage.cache",
            json: """
            {"schemaVersion":1,"value":{"reading":{"readAtMs":\(nowMs),"usage":{"percentUsed":7.0,"nextResetMs":\(resetMs),"planName":"Pro","planLabel":"Grok Bot Pro"}}}}
            """
        )
        try writeBlob(
            key: "sand.client.slice.account.grok%7Cuser_new_456.roster.last-roster",
            json: #"{"schemaVersion":1,"value":{"rows":[{"id":"bot-new","name":"New Bot"}]}}"#
        )
        // Touch old account roster to have a newer modDate than new account
        try writeBlob(
            key: "sand.client.slice.account.grok%7Cuser_test_123.roster.last-roster",
            json: #"{"schemaVersion":1,"value":{"rows":[{"id":"bot-a","name":"Research Bot"},{"id":"bot-b","name":"Writer Bot"},{"id":"bot-c","name":"Extra"}]}}"#
        )
        let newAcctSnap = scanner.scan(now: now)
        precondition(newAcctSnap.isAvailable && abs(newAcctSnap.percentUsed - 7.0) < 0.01)
        precondition(newAcctSnap.totalAgentsCount == 1, "Must strictly pick active account roster even if old account roster is newer")

        // Localization runtime switching checks
        L10n.apply(.en)
        precondition(ProviderKind.traffic.displayName == "Traffic")
        precondition(L10n.localizedWindowLabel("5 小時限額") == "5h Limit")
        precondition(L10n.localizedTrafficStatus("使用中") == "Active")
        precondition(L10n.localizedSourceNote("示範資料") == "Demo Data")
        L10n.apply(.zhHans)
        precondition(ProviderKind.overview.displayName == "Token 总览")
        precondition(L10n.localizedWindowLabel("每週限額") == "每周限额")
        L10n.apply(.zhHant)
        precondition(ProviderKind.overview.displayName == "Token 總覽")
        print("GrokBotScannerTests PASSED")
    }
}
