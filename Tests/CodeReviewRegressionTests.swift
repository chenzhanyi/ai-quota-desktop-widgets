import AppKit
import Foundation

// From the repository root:
// CLANG_MODULE_CACHE_PATH=/tmp/aiquota-swift-module-cache swiftc -parse-as-library -module-cache-path /tmp/aiquota-swift-module-cache -framework AppKit -framework Security -lsqlite3 Sources/Models/*.swift Sources/Services/{AppUpdater,DeepSeekService,DeepSeekHarnessScanner,GrokBotScanner,LocalLogScanner,TrafficFetcher,SubprocessRunner,Formatters,Localization}.swift Sources/Windows/SnapEngine.swift Tests/CodeReviewRegressionTests.swift -o /tmp/check-regressions && /tmp/check-regressions
@main
enum CodeReviewRegressionTests {
    static func main() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("aiquota-reg-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        // 1. Review #01: Safe swap script preserves previous app when copy fails
        let oldApp = tmp.appendingPathComponent("AI 額度.app")
        let oldExec = oldApp.appendingPathComponent("Contents/MacOS/AIQuota")
        try fm.createDirectory(at: oldExec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "OLD_BINARY".write(to: oldExec, atomically: true, encoding: .utf8)
        let missingStaged = tmp.appendingPathComponent("nonexistent.app")
        let errLog = tmp.appendingPathComponent("swap-err.log")
        // Remove trailing '&' so we can run synchronously in test
        let script = AppUpdater.makeSafeSwapScript(
            currentPID: 999_999,
            stagedPath: missingStaged.path,
            targetPath: oldApp.path,
            errorLogPath: errLog.path,
            verifyCodesign: false
        ).replacingOccurrences(of: ") >/dev/null 2>&1 &", with: ")")
        let swapRes = SubprocessRunner.run(executable: "/bin/bash", args: ["-c", script], timeout: 5)
        precondition(swapRes.status != 0, "Swap with missing source must fail")
        precondition((try? String(contentsOf: oldExec, encoding: .utf8)) == "OLD_BINARY", "Old app must stay intact on copy failure")
        precondition(fm.fileExists(atPath: errLog.path), "Swap failure must record error log")

        // 2. Review #06: DeepSeek empty/missing payload vs explicit 0
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": []]) == nil)
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY"]]]) == nil)
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY", "total_balance": "NaN"]]]) == nil)
        let explicitZero = DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY", "total_balance": "0.00", "topped_up_balance": "0", "granted_balance": "0"]]])
        precondition(explicitZero != nil && explicitZero?.total == 0.0)

        let ledgerFile = tmp.appendingPathComponent("ds-ledger.json")
        let dsSvc = DeepSeekService(ephemeral: false, ledgerURL: ledgerFile)
        let dayNow = Date(timeIntervalSince1970: 1_797_100_000)
        _ = dsSvc.recordAndComputeLedger(accountId: "acct-1", newBalance: 50.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        // Missing response doesn't call ledger; explicit 50 again -> 0 spend
        let r50 = dsSvc.recordAndComputeLedger(accountId: "acct-1", newBalance: 50.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(r50.today - 0.0) < 0.001)
        // Explicit 0 -> 50 spend
        let r0 = dsSvc.recordAndComputeLedger(accountId: "acct-1", newBalance: 0.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(r0.today - 50.0) < 0.001)

        // 3. Review #10: Claude org switch must not fall back to org A
        let histJSON = """
        {"samples":[{"org":"org-A","t":1797100000000,"u":{"fh":42,"sd":88}}]}
        """.data(using: .utf8)!
        let orgASnap = LocalLogScanner.parseClaudeDesktopUsageHistory(data: histJSON, activeOrg: "org-A", now: dayNow)
        precondition(orgASnap?.windows.count == 2 && orgASnap?.organizationId == "org-A")
        let orgBSnap = LocalLogScanner.parseClaudeDesktopUsageHistory(data: histJSON, activeOrg: "org-B", now: dayNow)
        precondition(orgBSnap == nil, "Switching to org-B with no samples must NOT fall back to org-A")

        // 4. Review #13: Cross-day session aggregation matches per-day token totals
        let cal = Calendar.current
        let d1Start = cal.startOfDay(for: dayNow)
        let d2Start = cal.date(byAdding: .day, value: 1, to: d1Start)!
        let d3Start = cal.date(byAdding: .day, value: 2, to: d1Start)!
        let ev1 = TokenEventRecord(provider: .deepseek, sessionId: "example", model: "deepseek-flash", timestamp: d1Start.addingTimeInterval(3600), inputTokens: 12, cacheCreationTokens: 0, cacheReadTokens: 30, outputTokens: 7)
        let ev2 = TokenEventRecord(provider: .deepseek, sessionId: "example", model: "deepseek-flash", timestamp: d2Start.addingTimeInterval(3600), inputTokens: 3, cacheCreationTokens: 0, cacheReadTokens: 0, outputTokens: 2)
        let fullSess = SessionRecord(id: "dsh-example", provider: .deepseek, title: "Cross-day", workspace: "W", primaryModel: "deepseek-flash", startedAt: ev1.timestamp, lastActivityAt: ev2.timestamp, messageCount: 2, inputTokens: 15, cacheCreationTokens: 0, cacheReadTokens: 30, outputTokens: 9)

        let day1Sess = SessionRangeAggregator.sessionsInRange(events: [ev1, ev2], allSessions: [fullSess], since: d1Start, until: d2Start)
        let day2Sess = SessionRangeAggregator.sessionsInRange(events: [ev1, ev2], allSessions: [fullSess], since: d2Start, until: d3Start)
        precondition(day1Sess.count == 1 && day1Sess[0].tokens(includeCacheRead: false) == 19 && day1Sess[0].tokens(includeCacheRead: true) == 49 && day1Sess[0].title == "Cross-day")
        precondition(day2Sess.count == 1 && day2Sess[0].tokens(includeCacheRead: false) == 5 && day2Sess[0].tokens(includeCacheRead: true) == 5)

        // 5. Review #15: SubprocessRunner handles 2 MiB stdout + 2 MiB stderr concurrently without deadlock
        let bigOut = SubprocessRunner.run(
            executable: "/usr/bin/python3",
            args: ["-c", "import sys; chunk='A'*65536; [(sys.stdout.write(chunk), sys.stderr.write(chunk)) for _ in range(32)]"],
            timeout: 8
        )
        precondition(!bigOut.timedOut && bigOut.status == 0 && bigOut.stdout.count > 0 && bigOut.stderr.count > 0)

        // 6. Review #16 & #19: Sanitize extreme/non-finite numbers & preserve decimals
        precondition(AppSettings.sanitizeNonNegative(1e20, fallback: 10) == AppSettings.maxSafeConfiguredAmount)
        precondition(AppSettings.sanitizeNonNegative(Double.nan, fallback: 10) == 10)
        precondition(AppSettings.sanitizeNonNegative(-5, fallback: 10) == 0)
        precondition(Formatters.editableDecimal(1.6) == "1.6")
        precondition(Formatters.editableDecimal(0.4) == "0.4")
        precondition(Formatters.editableDecimal(50.0) == "50")

        // 7. Review #17: Generic Traffic JSON error vs explicit 0
        if case .failure = TrafficFetcher.parseGenericJSON(["error": "expired"]) {
            // expected
        } else {
            preconditionFailure("Error JSON must fail")
        }
        if case .failure = TrafficFetcher.parseGenericJSON([:]) {
            // expected
        } else {
            preconditionFailure("Empty JSON must fail")
        }
        if case .success(let used, _, _) = TrafficFetcher.parseGenericJSON(["used_gb": 0]) {
            precondition(used == 0.0)
        } else {
            preconditionFailure("Explicit used_gb: 0 must succeed")
        }

        // 8. Review #18: Expired quota window must NOT claim Limit Reached or Resetting
        let expiredWin = QuotaWindow(
            label: "5 小時限額",
            usedPercent: 100.0,
            windowMinutes: 300,
            resetsAt: dayNow.addingTimeInterval(-1500),
            depletionEstimate: "已達上限"
        )
        precondition(expiredWin.isExpired(at: dayNow))
        precondition(Formatters.estimateDepletion(usedPercent: 100, windowMinutes: 300, resetsAt: expiredWin.resetsAt, now: dayNow) == nil)
        precondition(L10n.localizedDepletion(expiredWin, now: dayNow) == nil)
        L10n.apply(.en)
        precondition(Formatters.quotaResetPhrase(expiredWin.resetsAt, now: dayNow).contains("Reset passed"))

        // 9. Review #20: Medium/Large widget straddling 2 displays restores to majority-area display
        let leftScr = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rightScr = CGRect(x: 1440, y: 0, width: 1440, height: 900)
        // Medium width = 344, left edge x = 1320 -> 120pt on left screen, 224pt on right screen (center = 1492)
        let chosen = SnapEngine.targetVisibleFrame(
            forSavedTopLeft: CGPoint(x: 1320, y: 700),
            size: CGSize(width: 344, height: 164),
            screenFrames: [leftScr, rightScr],
            visibleFrames: [leftScr, rightScr],
            fallback: leftScr
        )
        precondition(chosen == rightScr, "Widget with 224pt on right screen must restore to right screen, got \(chosen)")

        print("CodeReviewRegressionTests PASSED")
    }
}
