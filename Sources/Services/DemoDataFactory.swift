import Foundation

enum DemoDataFactory {
    struct Bundle {
        var events: [TokenEventRecord]
        var sessions: [SessionRecord]
        var antigravityQuota: AntigravityQuotaSnapshot
        var claudeQuota: ProviderQuotaSnapshot
        var claudeReady: ClaudeReadySnapshot
        var codexQuota: ProviderQuotaSnapshot
        var deepSeek: DeepSeekSnapshot
        var grokBot: GrokBotSnapshot
        var traffic: TrafficSnapshot
        var claudeDesktopRunning: Bool
    }

    static func make(now: Date = Date()) -> Bundle {
        let cal = Calendar.current
        var events: [TokenEventRecord] = []
        var sessions: [SessionRecord] = []

        // 決定性偽隨機產生 365 天逼真的多工具開發紀錄（用於熱力圖與柱狀圖）
        var seed: UInt64 = 0x5A17_2026
        func nextRand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0xFFFF) / 65535.0
        }

        let agyModels = ["gemini-4-neon-high", "gemini-4-hydrogen-high", "gemini-4-carbon-high"]
        let claudeModels = ["claude-opus-5-5", "claude-sonnet-5-5"]
        let codexModels = ["gpt-6.2-astra", "gpt-6-luna"]

        for dayOffset in stride(from: -364, through: 0, by: 1) {
            guard let dayStart = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) else { continue }
            let activityChance = dayOffset > -30 ? 0.88 : (dayOffset > -120 ? 0.72 : 0.55)
            if nextRand() > activityChance && dayOffset != 0 { continue }

            // 最近 7 天稍微豐富一點，呈現清晰的日常開發節奏
            let scale: Double = dayOffset >= -6 ? 1.5 : 1.0

            // Antigravity
            if nextRand() < 0.78 || dayOffset >= -6 {
                let m = agyModels[Int(nextRand() * Double(agyModels.count)) % agyModels.count]
                let inp = Int64((180_000 + nextRand() * 420_000) * scale)
                let out = Int64((22_000 + nextRand() * 65_000) * scale)
                let cr = Int64(Double(inp) * (4.0 + nextRand() * 4.0))
                let ts = dayStart.addingTimeInterval(3600 * (9 + nextRand() * 12))
                events.append(TokenEventRecord(
                    provider: .antigravity, sessionId: "demo-agy-\(dayOffset)", model: m,
                    timestamp: ts, inputTokens: inp, cacheCreationTokens: 0, cacheReadTokens: cr, outputTokens: out
                ))
            }

            // Claude
            if nextRand() < 0.82 || dayOffset >= -6 {
                let m = claudeModels[Int(nextRand() * Double(claudeModels.count)) % claudeModels.count]
                let inp = Int64((250_000 + nextRand() * 620_000) * scale)
                let cc = Int64((80_000 + nextRand() * 220_000) * scale)
                let out = Int64((35_000 + nextRand() * 95_000) * scale)
                let cr = Int64(Double(inp + cc) * (6.0 + nextRand() * 5.0))
                let ts = dayStart.addingTimeInterval(3600 * (10 + nextRand() * 11))
                events.append(TokenEventRecord(
                    provider: .claude, sessionId: "demo-cl-\(dayOffset)", model: m,
                    timestamp: ts, inputTokens: inp, cacheCreationTokens: cc, cacheReadTokens: cr, outputTokens: out
                ))
            }

            // Codex
            if nextRand() < 0.68 || dayOffset >= -6 {
                let m = codexModels[Int(nextRand() * Double(codexModels.count)) % codexModels.count]
                let inp = Int64((140_000 + nextRand() * 480_000) * scale)
                let out = Int64((18_000 + nextRand() * 70_000) * scale)
                let cr = Int64(Double(inp) * (5.0 + nextRand() * 6.0))
                let ts = dayStart.addingTimeInterval(3600 * (11 + nextRand() * 11))
                events.append(TokenEventRecord(
                    provider: .codex, sessionId: "demo-cx-\(dayOffset)", model: m,
                    timestamp: ts, inputTokens: inp, cacheCreationTokens: 0, cacheReadTokens: cr, outputTokens: out
                ))
            }
        }

        let sampleSessions: [(ProviderKind, String, String, String, TimeInterval, Int, Int64, Int64, Int64, Int64)] = [
            (.antigravity, L("設計 Mac 桌面小工具與磁吸對齊引擎", "设计 Mac 桌面小组件与磁吸对齐引擎", "Design macOS widget magnetic snapping engine"), "AIQuota", "gemini-4-neon-high", -900, 34, 845_000, 0, 12_400_000, 118_000),
            (.claude, L("重構 SwiftUI 用量匯總熱力圖與會話清單", "重构 SwiftUI 用量汇总热力图与会话列表", "Refactor SwiftUI heatmap & sessions dashboard"), "AIQuota", "claude-opus-5-5", -2400, 28, 1_420_000, 480_000, 38_200_000, 195_000),
            (.codex, L("實作 BillionConnect 流量 API 解析模組", "实现 BillionConnect 流量 API 解析模块", "Implement BillionConnect eSIM usage parser"), "AIQuota", "gpt-6.2-astra", -5400, 19, 920_000, 0, 24_600_000, 96_000),
            (.claude, L("排查 macOS 無邊框桌面視窗層級與點擊穿透", "排查 macOS 无边框桌面窗口层级与点击穿透", "Debug borderless desktop window level & hit-testing"), "DesktopKit", "claude-sonnet-5-5", -14400, 22, 640_000, 210_000, 15_800_000, 88_000),
            (.antigravity, L("撰寫 SQLite 唯讀查詢與 JSONL 串流解析", "编写 SQLite 只读查询与 JSONL 流式解析", "Write read-only SQLite & streaming JSONL scanner"), "LogIndexer", "gemini-4-hydrogen-high", -28800, 16, 510_000, 0, 7_300_000, 74_000),
            (.codex, L("優化編譯腳本與自動安裝至應用程式流程", "优化编译脚本与自动安装至应用程序流程", "Optimize build.sh and app bundle install pipeline"), "BuildTools", "gpt-6-luna", -86400, 12, 380_000, 0, 9_100_000, 52_000),
            (.claude, L("規劃多工作區同步與離線快取策略", "规划多工作区同步与离线缓存策略", "Plan multi-workspace sync & offline caching"), "SyncEngine", "claude-opus-5-5", -172800, 41, 2_180_000, 620_000, 52_400_000, 284_000),
            (.antigravity, L("調整深色主題對比度與數字等寬排版", "调整深色主题对比度与数字等宽排版", "Refine dark HUD contrast & tabular numerals"), "DesignSystem", "gemini-4-neon-high", -259200, 14, 430_000, 0, 5_900_000, 61_000),
        ]

        for (idx, s) in sampleSessions.enumerated() {
            let end = now.addingTimeInterval(s.4)
            sessions.append(SessionRecord(
                id: "demo-sess-\(idx)",
                provider: s.0,
                title: s.1,
                workspace: s.2,
                primaryModel: s.3,
                startedAt: end.addingTimeInterval(-3600),
                lastActivityAt: end,
                messageCount: s.5,
                inputTokens: s.6,
                cacheCreationTokens: s.7,
                cacheReadTokens: s.8,
                outputTokens: s.9
            ))
        }

        let harnessTime = now.addingTimeInterval(-3300)
        let harnessEvent = TokenEventRecord(provider: .deepseek, sessionId: "demo-harness", model: "deepseek-v4-pro",
                                           timestamp: harnessTime, inputTokens: 9800, cacheCreationTokens: 0,
                                           cacheReadTokens: 42600, outputTokens: 1850)
        events.append(harnessEvent)
        sessions.append(SessionRecord(id: "dsh-demo-harness", provider: .deepseek, title: L("檢查每日用量與快取統計", "检查每日用量与缓存统计", "Audit daily DeepSeek usage & cache stats"),
                                      workspace: "AIQuota", primaryModel: harnessEvent.model, startedAt: harnessTime,
                                      lastActivityAt: harnessTime, messageCount: 1, inputTokens: harnessEvent.inputTokens,
                                      cacheCreationTokens: 0, cacheReadTokens: harnessEvent.cacheReadTokens, outputTokens: harnessEvent.outputTokens))

        let claude5hReset = now.addingTimeInterval(34 * 60)
        let claude7dReset = now.addingTimeInterval(3.8 * 86400)
        let claudeQuota = ProviderQuotaSnapshot(
            provider: .claude,
            planLabel: "Team",
            windows: [
                QuotaWindow(
                    label: "5 小時限額",
                    usedPercent: 15.0,
                    windowMinutes: 300,
                    resetsAt: claude5hReset,
                    depletionEstimate: Formatters.estimateDepletion(usedPercent: 15.0, windowMinutes: 300, resetsAt: claude5hReset, now: now)
                ),
                QuotaWindow(
                    label: "每週限額",
                    usedPercent: 4.0,
                    windowMinutes: 10080,
                    resetsAt: claude7dReset,
                    depletionEstimate: Formatters.estimateDepletion(usedPercent: 4.0, windowMinutes: 10080, resetsAt: claude7dReset, now: now)
                ),
                QuotaWindow(
                    label: "每週限額 · Fable",
                    usedPercent: 5.0,
                    windowMinutes: 10080,
                    resetsAt: claude7dReset,
                    depletionEstimate: nil
                ),
            ],
            updatedAt: now,
            isStale: false,
            staleReason: nil,
            sourceNote: L("示範資料", "示例数据", "Demo Data")
        )

        let codex7dReset = now.addingTimeInterval(2.1 * 86400)
        let codex5hReset = now.addingTimeInterval(3.2 * 3600)
        let codexQuota = ProviderQuotaSnapshot(
            provider: .codex,
            planLabel: "PROLITE",
            windows: [
                QuotaWindow(
                    label: "5 小時限額",
                    usedPercent: 31.0,
                    windowMinutes: 300,
                    resetsAt: codex5hReset,
                    depletionEstimate: Formatters.estimateDepletion(usedPercent: 31.0, windowMinutes: 300, resetsAt: codex5hReset, now: now)
                ),
                QuotaWindow(
                    label: "每週限額",
                    usedPercent: 88.0, // > 85% 展示警示紅
                    windowMinutes: 10080,
                    resetsAt: codex7dReset,
                    depletionEstimate: Formatters.estimateDepletion(usedPercent: 88.0, windowMinutes: 10080, resetsAt: codex7dReset, now: now)
                ),
            ],
            updatedAt: now,
            isStale: false,
            staleReason: nil,
            sourceNote: L("示範資料", "示例数据", "Demo Data")
        )

        let traffic = TrafficSnapshot(
            linkName: L("漫遊 eSIM", "漫游 eSIM", "eSIM"),
            url: "https://flow-consumer-center.billionconnect.com/usageq/trip/zh-tw?token=demo",
            isConfigured: true,
            eSimStatusCode: 2,
            eSimStatusLabel: "已安裝",
            packageStatusCode: 1,
            packageStatusLabel: "使用中",
            totalUsedGB: 14.86,
            totalLimitGB: 50.0,
            activationTime: now.addingTimeInterval(-12 * 86400),
            expirationTime: now.addingTimeInterval(353 * 86400),
            installTime: now.addingTimeInterval(-12 * 86400 - 3600),
            delayClaim: L("漫遊服務商的用量數據更新存在 1 小時延遲", "漫游服务商的用量数据更新存在 1 小时延迟", "Carrier usage stats have ~1h delay"),
            details: [
                TrafficUsageDetail(region: L("中國", "中国", "China"), dateLabel: "12/11", usageRaw: "2.42GB", usageGB: 2.42),
                TrafficUsageDetail(region: L("中國", "中国", "China"), dateLabel: "12/10", usageRaw: "3.18GB", usageGB: 3.18),
                TrafficUsageDetail(region: L("中國", "中国", "China"), dateLabel: "12/09", usageRaw: "1.95GB", usageGB: 1.95),
                TrafficUsageDetail(region: L("香港", "香港", "Hong Kong"), dateLabel: "12/08", usageRaw: "4.11GB", usageGB: 4.11),
                TrafficUsageDetail(region: L("中國", "中国", "China"), dateLabel: "12/07", usageRaw: "3.20GB", usageGB: 3.20),
            ],
            updatedAt: now,
            isStale: false,
            errorMessage: nil
        )

        let agyQuota = AntigravityQuotaSnapshot(
            items: [
                AntigravityQuotaItem(
                    group: "Gemini",
                    windowKind: "weekly",
                    label: "每週剩餘",
                    remainingPercent: 87.0,
                    resetsAt: now.addingTimeInterval((6 * 24 + 5) * 3600),
                    resetHint: nil
                ),
                AntigravityQuotaItem(
                    group: "Gemini",
                    windowKind: "five_hour",
                    label: "5 小時剩餘",
                    remainingPercent: 78.0,
                    resetsAt: now.addingTimeInterval(86 * 60),
                    resetHint: nil
                ),
                AntigravityQuotaItem(
                    group: "Claude & GPT",
                    windowKind: "weekly",
                    label: "每週剩餘",
                    remainingPercent: 100.0,
                    resetsAt: nil,
                    resetHint: nil
                ),
                AntigravityQuotaItem(
                    group: "Claude & GPT",
                    windowKind: "five_hour",
                    label: "5 小時剩餘",
                    remainingPercent: 100.0,
                    resetsAt: nil,
                    resetHint: nil
                ),
            ],
            isCliInstalled: true,
            updatedAt: now,
            isStale: false,
            statusMessage: nil,
            sourceNote: L("示範資料", "示例数据", "Demo Data")
        )

        // DeepSeek 30 天逼真餘額與每日消費示範資料
        var dsSeries: [DeepSeekDailySpendPoint] = []
        var dsSpend7: Double = 0
        var dsSpend30: Double = 0
        var runningClosing: Double = 208.38
        for dayOffset in stride(from: -29, through: 0, by: 1) {
            guard let d = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) else { continue }
            let r = nextRand()
            let sp: Double
            if dayOffset == 0 {
                sp = 3.42
            } else if r < 0.18 {
                sp = 0.0
            } else if dayOffset >= -14 {
                sp = round((1.2 + nextRand() * 8.6) * 100) / 100.0
            } else {
                sp = round((0.5 + nextRand() * 4.5) * 100) / 100.0
            }
            runningClosing = max(12.0, runningClosing - sp)
            let k = Formatters.dayKeyFormatter.string(from: d)
            let sLbl = Formatters.shortDateFormatter.string(from: d)
            dsSeries.append(DeepSeekDailySpendPoint(dateKey: k, shortLabel: sLbl, spend: sp, closingBalance: runningClosing))
            dsSpend30 += sp
            if dayOffset >= -6 { dsSpend7 += sp }
        }

        let deepSeek = DeepSeekSnapshot(
            accountName: "DeepSeek",
            isConfigured: true,
            isAvailable: true,
            currency: "CNY",
            totalBalance: 99.98,
            toppedUpBalance: 84.98,
            grantedBalance: 15.00,
            referenceTank: 150.0,
            lowBalanceThreshold: 10.0,
            todaySpend: 3.42,
            spend7d: round(dsSpend7 * 100) / 100.0,
            spend30d: round(dsSpend30 * 100) / 100.0,
            dailySpends30d: dsSeries,
            updatedAt: now,
            isStale: false,
            errorMessage: nil
        )

        // Grok Bot 示範資料（每週共用額度、加贈餘額與近 7 天互動趨勢）
        let gbCounts = [32, 68, 44, 19, 56, 24, 14]
        var gbSeries: [GrokBotDailyActivityPoint] = []
        for (idx, offset) in stride(from: -6, through: 0, by: 1).enumerated() {
            guard let d = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)) else { continue }
            let k = Formatters.dayKeyFormatter.string(from: d)
            let sLbl = String(Formatters.shortDateFormatter.string(from: d).suffix(2))
            gbSeries.append(GrokBotDailyActivityPoint(dateKey: k, shortLabel: sLbl, messageCount: gbCounts[idx]))
        }
        let gbReset = now.addingTimeInterval(3.1 * 86400)
        let grokBot = GrokBotSnapshot(
            isInstalled: true,
            isAvailable: true,
            planName: "Premium",
            planLabel: "Grok Bot Plan",
            percentUsed: 13.1,
            nextResetAt: gbReset,
            readAt: now.addingTimeInterval(-1800),
            cacheExpiresAt: now.addingTimeInterval(20 * 3600),
            wouldRefuseSend: false,
            isSandTrial: false,
            prepaidBalanceCents: 0,
            trialCreditsRemainingCents: 59,
            trialCreditsTotalCents: 250,
            trialCreditsExpiresAt: now.addingTimeInterval(5.1 * 86400),
            onDemandUsedCents: nil,
            onDemandLimitCents: nil,
            depletionEstimate: Formatters.estimateDepletion(usedPercent: 13.1, windowMinutes: 10080, resetsAt: gbReset, now: now),
            totalAgentsCount: 15,
            activeAgents7dCount: 6,
            todayMessages: gbCounts.last ?? 0,
            messages7d: gbCounts.reduce(0, +),
            dailyActivity7d: gbSeries,
            topAgents: [
                GrokBotAgentStat(id: "demo-gb-1", name: L("研究助手", "研究助手", "Research Assistant"), recentMessages7d: 88, lastActivityAt: now.addingTimeInterval(-1200)),
                GrokBotAgentStat(id: "demo-gb-2", name: L("文案策劃", "文案策划", "Copywriter"), recentMessages7d: 64, lastActivityAt: now.addingTimeInterval(-5400)),
                GrokBotAgentStat(id: "demo-gb-3", name: L("程式碼審核", "代码审核", "Code Reviewer"), recentMessages7d: 52, lastActivityAt: now.addingTimeInterval(-14400)),
                GrokBotAgentStat(id: "demo-gb-4", name: L("排程自動化", "定时自动化", "Automation Bot"), recentMessages7d: 31, lastActivityAt: now.addingTimeInterval(-28800)),
            ],
            statusNote: nil
        )

        let crHistory: [ClaudeReadyEgressRecord] = [
            ClaudeReadyEgressRecord(
                timestamp: now.addingTimeInterval(-300),
                ip: "73.162.48.109",
                countryCode: "US",
                colo: "SJC",
                asn: "AS7922",
                orgName: "Comcast Cable Communications",
                category: .residentialISP
            ),
            ClaudeReadyEgressRecord(
                timestamp: now.addingTimeInterval(-6 * 3600),
                ip: "73.162.48.109",
                countryCode: "US",
                colo: "SJC",
                asn: "AS7922",
                orgName: "Comcast Cable Communications",
                category: .residentialISP
            ),
        ]
        var crInput = ClaudeReadyProbeInput()
        crInput.egressIP = "73.162.48.109"
        crInput.countryCode = "US"
        crInput.colo = "SJC"
        crInput.claudeLatencyMs = 82
        crInput.claudeHTTPStatus = 200
        crInput.cfChallenged = false
        crInput.apiReachable = true
        crInput.apiLatencyMs = 76
        crInput.generalEgressIP = "73.162.48.109"
        crInput.generalCountryCode = "US"
        crInput.asn = "AS7922"
        crInput.orgName = "Comcast Cable"
        crInput.tunActive = true
        crInput.proxySummary = "TUN"
        crInput.systemTimeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        crInput.anthropicStatusIndicator = "none"
        crInput.anthropicStatusDescription = "All Systems Operational"
        let claudeReady = ClaudeReadyEvaluator.evaluate(
            input: crInput,
            history: crHistory,
            pinnedBaseline: crHistory.first,
            now: now
        )

        return Bundle(
            events: events,
            sessions: sessions,
            antigravityQuota: agyQuota,
            claudeQuota: claudeQuota,
            claudeReady: claudeReady,
            codexQuota: codexQuota,
            deepSeek: deepSeek,
            grokBot: grokBot,
            traffic: traffic,
            claudeDesktopRunning: true
        )
    }
}
