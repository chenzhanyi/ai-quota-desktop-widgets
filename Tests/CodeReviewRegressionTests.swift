import AppKit
import Foundation

// Run all test suites via: ./test.sh
@main
enum CodeReviewRegressionTests {
    @MainActor
    private static func checkKeychainWindowReturn() async throws {
        // No GUI is shown, no password is requested, and no Keychain entry is accessed.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:720,height:500),
                              styleMask:[.titled,.miniaturizable],backing:.buffered,defer:true)
        window.isReleasedWhenClosed = false
        var prompts = 0
        for manual in [false,true] {
            for status in [errSecSuccess, errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled, errSecItemNotFound] {
                let old = prompts
                let actual = QuotaKeychain.resolve(interactive:manual,silent:{status},prompt:{ prompts += 1; return errSecUserCanceled })
                let shouldAsk = manual && [errSecInteractionNotAllowed,errSecAuthFailed].contains(status)
                precondition(prompts == old + (shouldAsk ? 1 : 0))
                precondition(actual == (shouldAsk ? errSecUserCanceled : status))
            }
        }
        print("Silent Keychain checks, manual fallback and cancellation PASSED")
        var calls = 0
        for shouldFail in [false,true] {
            let owner = AccessWindowReturn(window:window) { restored in
                precondition(restored === window)
                calls += 1
            }
            let before = calls
            await QuotaKeychain.$didFinishInteraction.withValue({ owner.resume() }) {
                await Task {
                    _ = try? QuotaKeychain.withInteraction {
                        if shouldFail { throw CancellationError() }
                    }
                }.value
            }
            try await Task.sleep(nanoseconds:30_000_000)
            precondition(calls == before+1)
            owner.resume()
            precondition(calls == before+1,"must return only once")
        }
        for name in [NSWindow.willCloseNotification,NSWindow.willMiniaturizeNotification,NSApplication.willHideNotification] {
            let owner = AccessWindowReturn(window:window) { _ in calls += 1 }
            NotificationCenter.default.post(name:name,object:window)
            owner.resume()
        }
        let switched = AccessWindowReturn(window:window) { _ in calls += 1 }
        switched.cancel()
        switched.resume()
        precondition(calls == 2,"do not reopen after a close, minimization, hide or tab change")
        print("Keychain success, cancel, original settings window and no unsolicited reopen PASSED")
    }

    @MainActor
    private static func checkCompactStatusMenu() {
        let state = AppState(ephemeralShotMode:true)
        state.settings.taskCapsuleEnabled = true
        let coordinator = WindowCoordinator(state:state)
        let menu = NSMenu()
        func rebuild() -> [NSMenuItem] {
            coordinator.menuNeedsUpdate(menu)
            let items = menu.items
            let actions = items.compactMap { $0.action.map(NSStringFromSelector) }
            precondition(items.allSatisfy { $0.submenu == nil && $0.image == nil })
            precondition(!actions.contains("menuOpenDeepSeekSettings") && !actions.contains("menuOpenTrafficSettings"))
            precondition(actions.contains("menuOpenAccess") && actions.contains("menuOpenSettings"))
            precondition(actions.filter { $0 == "menuCheckClaudeReady" }.count == 1)
            precondition(zip(items,items.dropFirst()).allSatisfy { !$0.isSeparatorItem || !$1.isSeparatorItem })
            return items.filter { $0.action.map(NSStringFromSelector) == "menuShowPending" }
        }
        var hits = 0
        state.capsuleSettings.showPending = { hits += 1 }
        precondition(rebuild().isEmpty)
        state.capsuleSettings.pending = [.init(id:"1",title:"A",front:true),.init(id:"2",title:"B",front:false)]
        let pending = rebuild()
        precondition(pending.count == 1 && pending[0].title.contains("2"))
        menu.performActionForItem(at:menu.index(of:pending[0]))
        precondition(hits == 1)
        state.capsuleSettings.pending.removeAll()
        menu.performActionForItem(at:menu.index(of:pending[0]))
        precondition(hits == 1 && rebuild().isEmpty)
        state.settings.taskCapsuleEnabled = false
        state.capsuleSettings.pending = [.init(id:"3",title:"A",front:true)]
        precondition(rebuild().isEmpty)
        print("Compact menu, pending action, stale item and disabled capsule PASSED")
    }

    @MainActor
    static func main() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("aiquota-reg-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        // Restart with a fresh defaults instance. Capture is separate from monitoring and grants.
        let suite = "org.aiquota.test.access." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        precondition(CapsuleWatchOptions.load(from:defaults) == .off)
        for options in [CapsuleWatchOptions(history:true,grok:true,forms:true),
                        CapsuleWatchOptions(history:true,grok:false,forms:false),
                        CapsuleWatchOptions(history:false,grok:true,forms:false), .off] {
            options.save(to:defaults)
            precondition(CapsuleWatchOptions.load(from:UserDefaults(suiteName:suite)!) == options)
        }
        CapsuleWatchOptions(history:false,grok:false,forms:true).save(to:defaults)
        precondition(CapsuleWatchOptions.load(from:defaults) == .off)
        precondition(!CapsuleSettingsModel().remoteCapture && !CapsuleCapture.load(from:defaults))
        for on in [true,false] {
            CapsuleCapture.save(on,to:defaults)
            precondition(CapsuleCapture.load(from:UserDefaults(suiteName:suite)!) == on)
            precondition(CapsuleWatchOptions.load(from:defaults) == .off)
        }
        precondition(SettingsTab.allCases.map(\.index) == Array(SettingsTab.allCases.indices))
        precondition(SettingsTab(rawValue:"access") == .access)
        print("Access settings, saved watch options and private launch defaults PASSED")

        let permission = CapsuleSettingsModel()
        permission.receiver = .ready
        permission.monitoring = true
        precondition(permission.windowAlertsPaused)
        permission.updateAccessibility(true)
        precondition(!permission.windowAlertsPaused && permission.monitoring)
        permission.updateAccessibility(false)
        precondition(permission.windowAlertsPaused && permission.monitoring && permission.receiver == .ready)
        permission.monitoring = false
        precondition(!permission.windowAlertsPaused)
        precondition(AppSigning.adHoc.requirement == nil && AppSigning.invalid.requirement == nil)
        let example = #"identifier "com.local.aiquota" and certificate leaf = H"0000000000000000000000000000000000000000""#
        let pinned = AppUpdater.makeSafeSwapScript(currentPID:999_999,stagedPath:"/demo/from",targetPath:"/demo/to",
            errorLogPath:"/demo/log",requiredIdentity:example)
        precondition(pinned.contains("'-R="+example+"'") && pinned.contains("--verify --deep --strict"))
        precondition(pinned.contains("mktemp -d") && !pinned.contains(".staging.999999"))
        precondition(pinned.range(of: "EXITED=0")!.lowerBound < pinned.range(of: "--verify")!.lowerBound)
        precondition(AppUpdater.toolEnvironment["PATH"]!.hasPrefix("/usr/bin:/bin:/usr/sbin:/sbin:"))
        precondition(AppUpdater.normalizeRepoURL("HTTPS://GITHUB.COM/owner/repo/") == "https://github.com/owner/repo.git")
        for invalid in ["http://github.com/a/b", "file:///tmp/x", "ext::tool", "https://evil-github.com/a/b",
                        "https://github.com.invalid/a/b", "https://test@github.com/a/b", "https://github.com/a/b?x",
                        "https://github.com/a/../b", "https://github.com/a/b%2f..", "https://github.com:443/a/b"] {
            precondition(AppUpdater.normalizeRepoURL(invalid).isEmpty)
            let unsafe = AppUpdater(usesReleaseUpdates: false) { _ in preconditionFailure("Unexpected lookup") }
            await unsafe.checkForUpdates(repoURL: invalid)
            guard case .failed = unsafe.phase else { preconditionFailure("Invalid URL accepted") }
            await unsafe.performUpdate(repoURL: invalid, force: true)
            guard case .failed = unsafe.phase else { preconditionFailure("Forced invalid URL accepted") }
        }
        precondition(!pinned.contains("quarantine") && !pinned.contains("xattr"))
        let distribution = AppUpdater(usesReleaseUpdates: true) { _ in
            preconditionFailure("Release builds must never fetch a source update")
        }
        for force in [false, true] {
            await distribution.performUpdate(repoURL: "https://example.org/other", force: force)
            guard case .failed = distribution.phase else { preconditionFailure("Rebuild must be disabled") }
        }
        func release(_ tag: String, draft: Bool = false, prerelease: Bool = false, sourceOnly: Bool = false) -> [String: Any] {
            let suffix = sourceOnly ? "source.zip" : "arm64.dmg"
            return ["tag_name": tag, "draft": draft, "prerelease": prerelease,
                    "assets": [["name": "AIQuota-\(tag)-macOS-\(suffix)"]]]
        }
        let releases = try JSONSerialization.data(withJSONObject: [
            release("v1.11.0", draft: true), release("v1.12.0", prerelease: true),
            release("v3.0.0", sourceOnly: true), release("v2.0.0-rc.1"), release("v1.10.2"), release("v1.9.3")
        ])
        let newer = try AppUpdater.newerMacRelease(in: releases, than: "1.9.1")
        let current = try AppUpdater.newerMacRelease(in: releases, than: "1.10.2")
        precondition(newer == "1.10.2" && current == nil)
        distribution.phase = .releaseChecked(newerVersion: newer)
        precondition(distribution.hasUpdateAvailable)
        distribution.phase = .releaseChecked(newerVersion: current)
        precondition(!distribution.hasUpdateAvailable)
        print("Accessibility changes preserve monitoring. Staged updates check the current certificate requirement.")
        try await checkKeychainWindowReturn()
        checkCompactStatusMenu()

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
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": []]).isEmpty)
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY"]]]).isEmpty)
        precondition(DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY", "total_balance": "NaN"]]]).isEmpty)
        let explicitZero = DeepSeekService.parseBalancePayload(["balance_infos": [["currency": "CNY", "total_balance": "0.00", "topped_up_balance": "0", "granted_balance": "0"]]])
        precondition(explicitZero.first?.total == 0.0)

        let ledgerFile = tmp.appendingPathComponent("ds-ledger.json")
        let dsSvc = DeepSeekService(ephemeral: false, ledgerURL: ledgerFile)
        let dayNow = Date(timeIntervalSince1970: 1_797_100_000)
        func record(_ service: DeepSeekService, _ account: String, _ balance: Double, shouldPersist: () -> Bool = { true }) throws -> DeepSeekWallet {
            try service.recordBalances([DeepSeekWallet(currency: "CNY", total: balance)], accountId: account,
                                       manualReference: nil, lowBalanceAlert: 10, shouldPersist: shouldPersist, now: dayNow)[0]
        }
        _ = try record(dsSvc, "acct-1", 50.0)
        let r50 = try record(dsSvc, "acct-1", 50.0)
        precondition(abs(r50.today - 0.0) < 0.001)
        let r0 = try record(dsSvc, "acct-1", 0.0)
        precondition(abs(r0.today - 50.0) < 0.001)

        // #07: Superseded write (shouldPersist returns false inside lock) must not alter persisted ledger
        _ = try record(dsSvc, "acct-seq", 100.0, shouldPersist: { true })
        _ = try record(dsSvc, "acct-seq", 10.0, shouldPersist: { false })
        let dsSvcReload = DeepSeekService(ephemeral: false, ledgerURL: ledgerFile)
        let rSeqCheck = try record(dsSvcReload, "acct-seq", 95.0)
        precondition(abs(rSeqCheck.today - 5.0) < 0.001, "Superseded write must not have mutated lastBalance; expected 5 spend, got \(rSeqCheck.today)")

        // #22: Replacing API key resets lastBalance baseline without wiping historical dailySpend
        _ = try record(dsSvc, "acct-swap", 50.0)
        let beforeSwap = try record(dsSvc, "acct-swap", 40.0)
        precondition(abs(beforeSwap.today - 10.0) < 0.001)
        dsSvc.resetBalanceBaseline(for: "acct-swap")
        let afterSwapFirst = try record(dsSvc, "acct-swap", 5.0)
        precondition(abs(afterSwapFirst.today - 10.0) < 0.001, "Key swap must NOT count 40->5 as 35 spend; got \(afterSwapFirst.today)")
        let afterSwapSpend = try record(dsSvc, "acct-swap", 3.0)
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
        let index = UsageAnalytics(events: allEvents, sessions: allSessions, now: d3Start)
        let day1All = index.report(since: d1Start, until: d2Start).sessions
        let day2All = index.report(since: d2Start, until: d3Start).sessions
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

        for bad in [Double.nan, .infinity, -.infinity, 1e30, -1e30, Double(Int64.max)] {
            precondition(LocalLogScanner.int64Value(bad) == 0)
        }
        precondition(LocalLogScanner.int64Value(Int64.max) == Int64.max)
        precondition(LocalLogScanner.int64Value(UInt64.max) == 0)
        precondition(Int64.max.addingTokens(1) == Int64.max)
        precondition(LocalLogScanner.int64Value(33.99) == 33)
        precondition(LocalLogScanner.int64Value(true) == 0)
        precondition(Formatters.tokens(Int64.min).hasPrefix("-"))
        _ = HUDMultiSegmentedBar(segments: [(.red, .infinity), (.green, 1), (.black, .nan)]).body
        _ = HUDMultiSegmentedBar(segments: [(.red, .greatestFiniteMagnitude), (.blue, .greatestFiniteMagnitude)]).body
        let cut = SubprocessRunner.run(executable: "/usr/bin/printf", args: ["ok中"], maxBytes: 4)
        precondition(cut.stdout == "ok�")
        precondition(QuotaFetcher.parseAntigravityQuotaOutput(#"{"group":"Gemini","window":"weekly","remaining_percent":true}"#).isEmpty)
        precondition(QuotaFetcher.parseAntigravityQuotaOutput(#"{"group":"Gemini","window":"weekly","remaining_percent":1}"#).first?.remainingPercent == 1)
        let launchFailure = SubprocessRunner.run(executable: "/bin/sh", args: [], cwd: tmp.appendingPathComponent("missing").path)
        precondition(launchFailure.status == -1 && !launchFailure.timedOut)
        let sentinel = tmp.appendingPathComponent("grandchild-escaped")
        let group = SubprocessRunner.run(executable: "/bin/sh",
            args: ["-c", "(trap '' TERM; sleep 1; touch \"$1\") & wait", "test", sentinel.path], timeout: 0.2)
        precondition(group.timedOut && group.status == -1)
        try await Task.sleep(nanoseconds: 500_000_000)
        precondition(!fm.fileExists(atPath: sentinel.path), "Timed out descendants must not survive the group")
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

        try await AuditRepairTests.run(in: tmp)
        print("CodeReviewRegressionTests PASSED")
    }
}
