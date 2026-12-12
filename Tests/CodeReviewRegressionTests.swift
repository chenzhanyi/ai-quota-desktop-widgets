import AppKit
import Foundation

// Run all test suites via: ./test.sh
@main
enum CodeReviewRegressionTests {
    @MainActor
    static func main() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("aiquota-reg-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        // 1. Review #01: Safe swap script preserves previous app when copy fails + build.sh checks process exit timeout
        let oldApp = tmp.appendingPathComponent("AI 額度.app")
        let oldExec = oldApp.appendingPathComponent("Contents/MacOS/AIQuota")
        try fm.createDirectory(at: oldExec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "OLD_BINARY".write(to: oldExec, atomically: true, encoding: .utf8)
        let missingStaged = tmp.appendingPathComponent("nonexistent.app")
        let errLog = tmp.appendingPathComponent("swap-err.log")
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

        let buildScriptPath = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build.sh").path
        if let buildSrc = try? String(contentsOfFile: buildScriptPath, encoding: .utf8) {
            precondition(buildSrc.contains("EXITED=0") && buildSrc.contains("EXITED\" -ne 1"), "build.sh --install must abort if old process does not exit in time")
        }

        // 2. Review #06, #07 & #22: DeepSeek empty/missing payload vs explicit 0, in-lock shouldPersist, and key-swap baseline reset
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": []]) == nil)
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY"]]]) == nil)
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY", "total_balance": "NaN"]]]) == nil)
        let explicitZero = DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY", "total_balance": "0.00", "topped_up_balance": "0", "granted_balance": "0"]]])
        precondition(explicitZero != nil && explicitZero?.total == 0.0)

        let ledgerFile = tmp.appendingPathComponent("ds-ledger.json")
        let dsSvc = DeepSeekService(ephemeral: false, ledgerURL: ledgerFile)
        let dayNow = Date(timeIntervalSince1970: 1_797_100_000)
        _ = dsSvc.recordAndComputeLedger(accountId: "acct-1", newBalance: 50.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        let r50 = dsSvc.recordAndComputeLedger(accountId: "acct-1", newBalance: 50.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(r50.today - 0.0) < 0.001)
        let r0 = dsSvc.recordAndComputeLedger(accountId: "acct-1", newBalance: 0.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(r0.today - 50.0) < 0.001)

        // #07: Superseded write (shouldPersist returns false inside lock) must not alter persisted ledger
        _ = dsSvc.recordAndComputeLedger(accountId: "acct-seq", newBalance: 100.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, shouldPersist: { true }, now: dayNow)
        _ = dsSvc.recordAndComputeLedger(accountId: "acct-seq", newBalance: 10.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, shouldPersist: { false }, now: dayNow)
        let dsSvcReload = DeepSeekService(ephemeral: false, ledgerURL: ledgerFile)
        let rSeqCheck = dsSvcReload.recordAndComputeLedger(accountId: "acct-seq", newBalance: 95.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(rSeqCheck.today - 5.0) < 0.001, "Superseded write must not have mutated lastBalance; expected 5 spend, got \(rSeqCheck.today)")

        // #22: Replacing API key resets lastBalance baseline without wiping historical dailySpend
        _ = dsSvc.recordAndComputeLedger(accountId: "acct-swap", newBalance: 50.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        let beforeSwap = dsSvc.recordAndComputeLedger(accountId: "acct-swap", newBalance: 40.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(beforeSwap.today - 10.0) < 0.001)
        dsSvc.resetBalanceBaseline(for: "acct-swap")
        let afterSwapFirst = dsSvc.recordAndComputeLedger(accountId: "acct-swap", newBalance: 5.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(afterSwapFirst.today - 10.0) < 0.001, "Key swap must NOT count 40->5 as 35 spend; got \(afterSwapFirst.today)")
        let afterSwapSpend = dsSvc.recordAndComputeLedger(accountId: "acct-swap", newBalance: 3.0, currency: "CNY", manualReference: nil, lowBalanceAlert: 10, persist: true, now: dayNow)
        precondition(abs(afterSwapSpend.today - 12.0) < 0.001, "Subsequent spend on new key must still accumulate; got \(afterSwapSpend.today)")

        // 3. Review #10: Claude org switch must clear org-A snapshot even when official sync is ON
        let histJSON = """
        {"samples":[{"org":"org-A","t":1797100000000,"u":{"fh":42,"sd":88}}]}
        """.data(using: .utf8)!
        let orgASnap = LocalLogScanner.parseClaudeDesktopUsageHistory(data: histJSON, activeOrg: "org-A", now: dayNow)
        precondition(orgASnap?.windows.count == 2 && orgASnap?.organizationId == "org-A")
        let orgBSnap = LocalLogScanner.parseClaudeDesktopUsageHistory(data: histJSON, activeOrg: "org-B", now: dayNow)
        precondition(orgBSnap == nil, "Switching to org-B with no samples must NOT fall back to org-A")

        let appState = AppState(ephemeralShotMode: true)
        appState.settings.allowOfficialQuotaFetch = true
        appState.claudeQuota = orgASnap!
        appState.applyClaudeLocalQuota(nil, activeOrgId: "org-B")
        precondition(appState.claudeQuota.windows.isEmpty && appState.claudeQuota.organizationId == "org-B", "Org switch with official sync ON must clear org-A windows immediately")
        appState.applyClaudeQuotaResult(.unavailable("timeout"), activeOrgId: "org-B")
        precondition(appState.claudeQuota.windows.isEmpty && appState.claudeQuota.organizationId == "org-B", "Unavailable official response after org switch must keep org-B empty")
        appState.applyClaudeQuotaResult(.authExpired("expired"), activeOrgId: "org-B")
        precondition(appState.claudeQuota.windows.isEmpty && appState.claudeQuota.organizationId == "org-B", "Auth-expired official response after org switch must keep org-B empty")
        // Also verify direct applyClaudeQuotaResult rejects cross-org fallback
        appState.claudeQuota = orgASnap!
        appState.applyClaudeQuotaResult(.unavailable("timeout"), activeOrgId: "org-C")
        precondition(appState.claudeQuota.windows.isEmpty && appState.claudeQuota.organizationId == "org-C", "Direct cross-org failure must not retain org-A windows")

        // 4. Review #11: Claude Ready routing pill short title reflects egress comparison
        L10n.apply(.zhHant)
        let routingItem = ClaudeReadyCheckItem(id: "routing", status: .pass, detail: "y")
        precondition(routingItem.shortTitle == "出口比對", "Expected 出口比對, got \(routingItem.shortTitle)")
        L10n.apply(.en)
        precondition(routingItem.shortTitle == "Egress", "Expected Egress, got \(routingItem.shortTitle)")

        // 5. Review #13: Cross-day session aggregation across all 4 providers & cross-provider same raw ID isolation
        let cal = Calendar.current
        let d1Start = cal.startOfDay(for: dayNow)
        let d2Start = cal.date(byAdding: .day, value: 1, to: d1Start)!
        let d3Start = cal.date(byAdding: .day, value: 2, to: d1Start)!

        let providerPrefixes: [(ProviderKind, String)] = [
            (.antigravity, "agy-"),
            (.claude, "claude-"),
            (.codex, "codex-"),
            (.deepseek, "dsh-"),
        ]
        var allEvents: [TokenEventRecord] = []
        var allSessions: [SessionRecord] = []
        for (prov, prefix) in providerPrefixes {
            let e1 = TokenEventRecord(provider: prov, sessionId: "shared-raw-id", model: "\(prov.rawValue)-m", timestamp: d1Start.addingTimeInterval(3600), inputTokens: 12, cacheCreationTokens: 0, cacheReadTokens: 30, outputTokens: 7)
            let e2 = TokenEventRecord(provider: prov, sessionId: "shared-raw-id", model: "\(prov.rawValue)-m", timestamp: d2Start.addingTimeInterval(3600), inputTokens: 3, cacheCreationTokens: 0, cacheReadTokens: 0, outputTokens: 2)
            let s = SessionRecord(id: "\(prefix)shared-raw-id", provider: prov, title: "Title-\(prov.rawValue)", workspace: "WS-\(prov.rawValue)", primaryModel: "\(prov.rawValue)-m", startedAt: e1.timestamp, lastActivityAt: e2.timestamp, messageCount: 2, inputTokens: 15, cacheCreationTokens: 0, cacheReadTokens: 30, outputTokens: 9)
            allEvents.append(contentsOf: [e1, e2])
            allSessions.append(s)
        }
        let day1All = SessionRangeAggregator.sessionsInRange(events: allEvents, allSessions: allSessions, since: d1Start, until: d2Start)
        let day2All = SessionRangeAggregator.sessionsInRange(events: allEvents, allSessions: allSessions, since: d2Start, until: d3Start)
        precondition(day1All.count == 4 && day2All.count == 4, "All 4 providers sharing raw ID must remain isolated (got \(day1All.count) / \(day2All.count))")
        for (prov, _) in providerPrefixes {
            let s1 = day1All.first { $0.provider == prov }
            let s2 = day2All.first { $0.provider == prov }
            precondition(s1?.title == "Title-\(prov.rawValue)" && s1?.workspace == "WS-\(prov.rawValue)" && s1?.tokens(includeCacheRead: false) == 19 && s1?.tokens(includeCacheRead: true) == 49)
            precondition(s2?.title == "Title-\(prov.rawValue)" && s2?.tokens(includeCacheRead: false) == 5 && s2?.tokens(includeCacheRead: true) == 5)
        }

        // 6. Review #14: AppUpdater repo URL change invalidates active check state
        let updater = AppUpdater()
        updater.phase = .checking
        updater.invalidateIfRepoChanged("https://github.com/example/other-repo.git")
        precondition(updater.phase == .idle, "Switching repo URL during .checking must reset phase to .idle")

        // 7. Review #15: SubprocessRunner handles 2 MiB stdout + 2 MiB stderr AND lingering background child holding pipes
        let bigOut = SubprocessRunner.run(
            executable: "/usr/bin/python3",
            args: ["-c", "import sys; chunk='A'*65536; [(sys.stdout.write(chunk), sys.stderr.write(chunk)) for _ in range(32)]"],
            timeout: 8
        )
        precondition(!bigOut.timedOut && bigOut.status == 0 && bigOut.stdout.count > 0 && bigOut.stderr.count > 0)

        let lingerStart = Date()
        let lingerRes = SubprocessRunner.run(
            executable: "/bin/bash",
            args: ["-c", "sleep 2 &"],
            timeout: 0.25
        )
        let lingerElapsed = Date().timeIntervalSince(lingerStart)
        precondition(lingerElapsed < 1.0, "SubprocessRunner must not block 2s on lingering grandchild pipe FD (elapsed \(lingerElapsed)s, status \(lingerRes.status))")

        // 8. Review #16 & #19: Sanitize extreme/non-finite numbers & preserve high-precision decimals
        precondition(AppSettings.sanitizeNonNegative(1e20, fallback: 10) == AppSettings.maxSafeConfiguredAmount)
        precondition(AppSettings.sanitizeNonNegative(Double.nan, fallback: 10) == 10)
        precondition(AppSettings.sanitizeNonNegative(-5, fallback: 10) == 0)
        precondition(Formatters.editableDecimal(1.6) == "1.6")
        precondition(Formatters.editableDecimal(0.4) == "0.4")
        precondition(Formatters.editableDecimal(50.0) == "50")
        precondition(Formatters.editableDecimal(1.23456) == "1.23456")
        precondition(Formatters.editableDecimal(0.00004) == "0.00004")

        // 9. Review #17: Generic Traffic JSON error (even with used_gb: 0) vs valid explicit 0
        for badPayload: [String: Any] in [
            ["error": "expired"],
            ["error": "expired", "used_gb": 0],
            ["ok": false, "used_gb": 0],
            ["success": false, "used_gb": 1.2],
            ["status": "failed", "used_gb": 0],
            [:],
        ] {
            if case .failure = TrafficFetcher.parseGenericJSON(badPayload) {
                // expected
            } else {
                preconditionFailure("Error/empty JSON \(badPayload) must fail")
            }
        }
        if case .success(let used, _, _) = TrafficFetcher.parseGenericJSON(["used_gb": 0, "message": "ok"]) {
            precondition(used == 0.0)
        } else {
            preconditionFailure("Explicit used_gb: 0 with informational message must succeed")
        }

        // 10. Review #18: Expired quota window must NOT claim Limit Reached or Resetting, evaluated per window
        let expiredWin = QuotaWindow(
            label: "5 小時限額",
            usedPercent: 100.0,
            windowMinutes: 300,
            resetsAt: dayNow.addingTimeInterval(-1500),
            depletionEstimate: "已達上限"
        )
        let activeWin = QuotaWindow(
            label: "每週限額",
            usedPercent: 65.0,
            windowMinutes: 10080,
            resetsAt: dayNow.addingTimeInterval(3600 * 48),
            depletionEstimate: nil
        )
        precondition(expiredWin.isExpired(at: dayNow) && !activeWin.isExpired(at: dayNow))
        precondition(Formatters.estimateDepletion(usedPercent: 100, windowMinutes: 300, resetsAt: expiredWin.resetsAt, now: dayNow) == nil)
        precondition(L10n.localizedDepletion(expiredWin, now: dayNow) == nil)
        L10n.apply(.en)
        precondition(Formatters.quotaResetPhrase(expiredWin.resetsAt, now: dayNow).contains("Reset passed"))

        // 11. Review #20: Medium/Large widget straddling 2 displays restores to majority-area display
        let leftScr = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rightScr = CGRect(x: 1440, y: 0, width: 1440, height: 900)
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
