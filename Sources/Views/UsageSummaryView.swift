import SwiftUI

struct UsageSummaryView: View {
    @ObservedObject var state: AppState
    @State var activeTab: SummaryTab
    @State var timeRange: SummaryTimeRange
    @State private var selectedHeatmapDay: String? = nil
    @State private var searchQuery: String = ""
    @State private var sessionSort: SessionSortOrder = .recent
    @State private var sessionProviderFilter: ProviderKind? = nil
    @State private var selectedSessionId: String? = nil

    private struct RangeSelection: Hashable {
        let snapshot: UUID
        let bounds: Range<Int>
        let day: String?
        let timeRange: SummaryTimeRange
        let metadataCutoff: Date?
    }
    @State private var asOf = Date()
    @State private var loaded: (selection: RangeSelection, report: UsageReport)?

    init(state: AppState, initialTab: SummaryTab = .usage, initialRange: SummaryTimeRange = .days30) {
        self.state = state
        _activeTab = State(initialValue: initialTab)
        _timeRange = State(initialValue: initialRange)
    }

    private var includeCache: Bool {
        state.settings.includeCacheReads
    }

    private var effectiveRangeDates: (start: Date, end: Date) {
        if let dayKey = selectedHeatmapDay, let day = Formatters.dayKeyFormatter.date(from: dayKey),
           let nextDay = state.usage.calendar.date(byAdding: .day, value: 1, to: day) {
            return (day, nextDay)
        }
        let now = max(asOf, state.usage.createdAt)
        return (timeRange.cutoff(at: now, calendar: state.usage.calendar), now)
    }

    var body: some View {
        let index = state.usage
        let range = effectiveRangeDates
        let bounds = index.bounds(since: range.start, until: range.end)
        let selection = RangeSelection(snapshot: index.id, bounds: bounds, day: selectedHeatmapDay,
                                       timeRange: timeRange, metadataCutoff: index.hasOnlyMetadata ? range.start : nil)
        let ready = index.cached(bounds)
        let report = ready ?? (loaded?.selection == selection ? loaded?.report : nil)
        return VStack(spacing: 0) {
            topToolbar
            Divider().background(HUDTheme.subtleDivider)

            if let report {
                switch activeTab {
                case .usage: usageTabBody(report: report)
                case .sessions: sessionsTabBody(report: report)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: selection) {
            if ready == nil {
                let result = await Task.detached(priority: .userInitiated) {
                    index.report(since: range.start, until: range.end)
                }.value
                guard !Task.isCancelled else { return }
                loaded = (selection, result)
            }
            if selectedHeatmapDay == nil, timeRange == .hours24,
               let next = index.nextRollingChange(after: range.end) {
                do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.001)) }
                catch { return }
                asOf = Date()
            }
        }
        .onAppear { asOf = Date() }
        .frame(minWidth: 900, minHeight: 620)
        .background(HUDTheme.windowBackground)
        .preferredColorScheme(.dark)
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                ProviderIconView(provider: .overview, size: 22)
                Text(L("AI 用量匯總", "AI 用量汇总", "AI Usage Summary"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(HUDTheme.textPrimary)
            }

            // 用量 / 會話 分頁切換
            HStack(spacing: 2) {
                ForEach(SummaryTab.allCases) { tab in
                    let active = tab == activeTab
                    Button(action: { activeTab = tab }) {
                        Text(tab.label)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundColor(active ? .white : HUDTheme.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(active ? HUDTheme.elevatedBackground : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(HUDTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            Spacer()

            // 時間範圍 24h / 7d / 30d / 90d
            HStack(spacing: 2) {
                ForEach(SummaryTimeRange.allCases) { r in
                    let active = r == timeRange && selectedHeatmapDay == nil
                    Button(action: {
                        selectedHeatmapDay = nil
                        asOf = Date()
                        timeRange = r
                    }) {
                        Text(r.label)
                            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                            .foregroundColor(active ? .white : HUDTheme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(active ? HUDTheme.elevatedBackground : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(HUDTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            // 含 / 不含快取讀取
            Button(action: {
                state.settings.includeCacheReads.toggle()
                state.saveSettings()
            }) {
                HStack(spacing: 5) {
                    Image(systemName: includeCache ? "checkmark.square.fill" : "square")
                        .font(.system(size: 11))
                        .foregroundColor(includeCache ? ProviderKind.overview.brandColor : HUDTheme.textMuted)
                    Text(includeCache ? L("含快取讀取", "含缓存读取", "Incl. Cache") : L("不含快取讀取", "不含缓存读取", "Excl. Cache"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(HUDTheme.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            Button(action: { Task { await state.refreshAll() } }) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(HUDTheme.textPrimary)
                    .frame(width: 28, height: 28)
                    .background(HUDTheme.cardBackground)
                    .overlay(Circle().stroke(HUDTheme.hairlineBorder, lineWidth: 1))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L("重新掃描本機紀錄", "重新扫描本地记录", "Rescan local logs"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(hex: 0x131318))
    }

    // MARK: - Usage Tab

    private func usageTabBody(report: UsageReport) -> some View {
        let range = effectiveRangeDates
        let provTotals = report.providerTotals(includeCacheRead: includeCache)
        let grandTotal = provTotals.reduce(Int64(0)) { $0.addingTokens($1.1) }
        let models = report.models(includeCacheRead: includeCache)
        let divisor = selectedHeatmapDay != nil ? 1 : max(1, timeRange.dayCount)
        let dailyAvg = grandTotal / Int64(divisor)
        let topModel = models.first?.model ?? "—"

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let dayKey = selectedHeatmapDay {
                    HStack {
                        Image(systemName: "calendar")
                            .foregroundColor(ProviderKind.overview.brandColor)
                        Text(L("目前篩選單日：\(dayKey)", "当前筛选单日：\(dayKey)", "Filtered day: \(dayKey)"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Spacer()
                        Button(L("清除單日篩選", "清除单日筛选", "Clear Filter")) { selectedHeatmapDay = nil }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(HUDTheme.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                // 4 KPI Cards
                let rangeDesc = L("近 \(timeRange.label)", "近 \(timeRange.label)", "Last \(timeRange.label)")
                HStack(spacing: 12) {
                    kpiCard(title: L("總 Token", "总 Token", "Total Tokens"), value: Formatters.tokens(grandTotal), sub: includeCache ? L("包含快取讀取", "包含缓存读取", "Incl. cache read") : L("不含快取讀取", "不含缓存读取", "Excl. cache read"))
                    kpiCard(title: L("會話數", "会话数", "Sessions"), value: "\(report.sessions.count)", sub: selectedHeatmapDay ?? rangeDesc)
                    kpiCard(title: L("日均 Token", "日均 Token", "Daily Avg"), value: Formatters.tokens(dailyAvg), sub: L("平均每日消耗", "平均每日消耗", "Average per day"))
                    kpiCard(title: L("最常用模型", "最常用模型", "Top Model"), value: topModel, sub: models.first.map { Formatters.tokens($0.tokens(includeCacheRead: includeCache)) } ?? L("尚無紀錄", "暂无记录", "No records"))
                }

                if state.deepSeekSnapshot.isConfigured, state.deepSeekSnapshot.accountID == state.settings.activeDeepSeekAccount?.id {
                    deepSeekAccountCard(state.deepSeekSnapshot)
                    OtherDeepSeekWallets(snapshot: state.deepSeekSnapshot)
                }

                // 一年使用熱力圖（點某一天只看那天）
                YearHeatmapCard(
                    dailyTotals: state.usage.yearHeatmap(includeCacheRead: includeCache),
                    selectedDay: $selectedHeatmapDay
                )

                // 各家堆疊柱狀圖
                StackedUsageChartCard(
                    series: state.usage.stackedSeries(report, since: range.start, until: range.end, includeCacheRead: includeCache),
                    rangeLabel: selectedHeatmapDay ?? rangeDesc
                )

                // 各家占比 & 各模型占比
                HStack(alignment: .top, spacing: 14) {
                    providerShareCard(provTotals: provTotals, grandTotal: grandTotal)
                    modelShareCard(models: models, grandTotal: grandTotal)
                }

                // 模型排行表
                modelRankingTable(models: models, grandTotal: grandTotal)
            }
            .padding(20)
        }
    }

    private func deepSeekAccountCard(_ snapshot: DeepSeekSnapshot) -> some View {
        HStack(spacing: 14) {
            ProviderIconView(provider: .deepseek, size: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.accountName == "DeepSeek" ? L("DeepSeek 帳戶", "DeepSeek 账户", "DeepSeek Account") : "DeepSeek · \(snapshot.accountName)").font(.headline)
                if let updated = snapshot.updatedAt {
                    Text("\(snapshot.isStale ? L("上次成功查詢", "上次成功查询", "Last fetched") : L("更新於", "更新于", "Updated")) \(Formatters.dateTimeFormatter.string(from: updated))")
                        .font(.caption).foregroundColor(HUDTheme.textSecondary)
                        .help(snapshot.errorMessage ?? "")
                }
            }
            Spacer()
            if snapshot.hasBalanceReading {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(L("充值", "充值", "Top-up"))  \(Formatters.currency(snapshot.toppedUpBalance, symbol: snapshot.currencySymbol))")
                    Text("\(L("贈送", "赠送", "Granted"))  \(Formatters.currency(snapshot.grantedBalance, symbol: snapshot.currencySymbol))")
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(HUDTheme.textSecondary)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(L("可用餘額", "可用余额", "Balance"))  \(Formatters.currency(snapshot.totalBalance, symbol: snapshot.currencySymbol))")
                        .font(.headline.monospacedDigit())
                        .foregroundColor(snapshot.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                    Text("\(L("近 30 天估算花費", "近 30 天估算花费", "Est. 30d Spend"))  \(Formatters.currency(snapshot.spend30d, symbol: snapshot.currencySymbol))")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(HUDTheme.textSecondary)
                }
            } else {
                Text(snapshot.errorMessage ?? snapshot.pendingBalanceLabel).font(.caption).foregroundColor(HUDTheme.textSecondary)
            }
        }
        .padding(14)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func kpiCard(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(HUDTheme.textSecondary)
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundColor(HUDTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(sub)
                .font(.system(size: 10))
                .foregroundColor(HUDTheme.textMuted)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func providerShareCard(provTotals: [(ProviderKind, Int64)], grandTotal: Int64) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("各家占比", "各家占比", "By Provider"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(HUDTheme.textPrimary)

            HUDStackedRatioBar(
                segments: provTotals.map { ($0.0.brandColor, Double($0.1)) },
                height: 10
            )

            VStack(spacing: 8) {
                ForEach(provTotals, id: \.0) { prov, val in
                    let pct = grandTotal > 0 ? Double(val) / Double(grandTotal) * 100.0 : 0
                    HStack(spacing: 8) {
                        ProviderIconView(provider: prov, size: 18)
                        Text(prov.displayName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Spacer()
                        Text(Formatters.tokens(val))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(Formatters.percent(pct))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundColor(HUDTheme.textSecondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func modelShareCard(models: [ModelUsageBreakdown], grandTotal: Int64) -> some View {
        let top5 = Array(models.prefix(5))
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("各模型占比", "各模型占比", "By Model"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(HUDTheme.textPrimary)

            HUDStackedRatioBar(
                segments: top5.enumerated().map { idx, m in
                    let alpha = max(0.35, 1.0 - Double(idx) * 0.14)
                    return (m.provider.brandColor.opacity(alpha), Double(m.tokens(includeCacheRead: includeCache)))
                },
                height: 10
            )

            if top5.isEmpty {
                Text(L("此期間尚無模型用量紀錄", "此期间暂无模型用量记录", "No model usage in this period"))
                    .font(.system(size: 11.5))
                    .foregroundColor(HUDTheme.textMuted)
            } else {
                VStack(spacing: 8) {
                    ForEach(top5) { m in
                        let val = m.tokens(includeCacheRead: includeCache)
                        let pct = grandTotal > 0 ? Double(val) / Double(grandTotal) * 100.0 : 0
                        HStack(spacing: 7) {
                            Circle().fill(m.provider.brandColor).frame(width: 7, height: 7)
                            Text(m.model)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(HUDTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text(Formatters.tokens(val))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                            Text(Formatters.percent(pct))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func modelRankingTable(models: [ModelUsageBreakdown], grandTotal: Int64) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("模型排行", "模型排行", "Model Ranking"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(HUDTheme.textPrimary)

            if models.isEmpty {
                Text(L("此範圍內沒有 Token 紀錄", "此范围内没有 Token 记录", "No token records in this range"))
                    .font(.system(size: 12))
                    .foregroundColor(HUDTheme.textMuted)
                    .padding(.vertical, 12)
            } else {
                HStack {
                    Text(L("模型", "模型", "Model")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("來源", "来源", "Source")).frame(width: 84, alignment: .leading)
                    Text(L("輸入", "输入", "Input")).frame(width: 74, alignment: .trailing)
                    Text(L("快取讀取", "缓存读取", "Cache Read")).frame(width: 82, alignment: .trailing)
                    Text(L("輸出", "输出", "Output")).frame(width: 74, alignment: .trailing)
                    Text(L("合計", "合计", "Total")).frame(width: 82, alignment: .trailing)
                    Text(L("占比", "占比", "Share")).frame(width: 90, alignment: .trailing)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(HUDTheme.textMuted)

                Divider().background(HUDTheme.subtleDivider)

                ForEach(models) { m in
                    let tot = m.tokens(includeCacheRead: includeCache)
                    let pct = grandTotal > 0 ? Double(tot) / Double(grandTotal) * 100.0 : 0
                    HStack {
                        Text(m.model)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HUDPlanBadge(text: m.provider.shortName, color: m.provider.brandColor)
                            .frame(width: 84, alignment: .leading)
                        Text(Formatters.tokens(m.inputTokens.addingTokens(m.cacheCreationTokens)))
                            .frame(width: 74, alignment: .trailing)
                        Text(Formatters.tokens(m.cacheReadTokens))
                            .foregroundColor(HUDTheme.textMuted)
                            .frame(width: 82, alignment: .trailing)
                        Text(Formatters.tokens(m.outputTokens))
                            .frame(width: 74, alignment: .trailing)
                        Text(Formatters.tokens(tot))
                            .fontWeight(.semibold)
                            .foregroundColor(HUDTheme.textPrimary)
                            .frame(width: 82, alignment: .trailing)
                        HStack(spacing: 6) {
                            HUDProgressBar(percent: pct, brandColor: m.provider.brandColor, height: 5, useDangerThreshold: false)
                            Text(Formatters.percent(pct))
                                .frame(width: 34, alignment: .trailing)
                        }
                        .frame(width: 90)
                    }
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundColor(HUDTheme.textSecondary)
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(16)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Sessions Tab

    private func filteredSessions(_ ranged: [SessionRecord]) -> [SessionRecord] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = ranged.filter { s in
            if let pf = sessionProviderFilter, s.provider != pf { return false }
            if !q.isEmpty {
                let hay = "\(s.title) \(s.workspace) \(s.primaryModel) \(s.provider.displayName)".lowercased()
                return hay.contains(q)
            }
            return true
        }
        switch sessionSort {
        case .recent:
            return base
        case .usage:
            return base.sorted { $0.tokens(includeCacheRead: includeCache) > $1.tokens(includeCacheRead: includeCache) }
        }
    }

    private func sessionsTabBody(report: UsageReport) -> some View {
        let list = filteredSessions(report.sessions)
        let selected = list.first(where: { $0.id == selectedSessionId }) ?? list.first

        return VStack(spacing: 0) {
            // 搜尋與篩選列
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundColor(HUDTheme.textMuted)
                    TextField(L("搜尋會話標題、工作區或模型…", "搜索会话标题、工作区或模型…", "Search title, workspace, or model…"), text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(HUDTheme.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: 320)

                HStack(spacing: 4) {
                    filterChip(L("全部", "全部", "All"), active: sessionProviderFilter == nil) { sessionProviderFilter = nil }
                    ForEach(ProviderKind.aiProviders) { p in
                        filterChip(p.shortName, active: sessionProviderFilter == p, color: p.brandColor) {
                            sessionProviderFilter = p
                        }
                    }
                }

                Spacer()

                HStack(spacing: 2) {
                    ForEach(SessionSortOrder.allCases) { ord in
                        let active = ord == sessionSort
                        Button(action: { sessionSort = ord }) {
                            Text(ord.label)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .foregroundColor(active ? .white : HUDTheme.textSecondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(active ? HUDTheme.elevatedBackground : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(HUDTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider().background(HUDTheme.subtleDivider)

            HStack(spacing: 0) {
                // 左側會話清單
                ScrollView {
                    LazyVStack(spacing: 6) {
                        if list.isEmpty {
                            Text(sessionProviderFilter == .deepseek && searchQuery.isEmpty
                                 ? L("此期間沒有 DeepSeek Harness 的本機會話用量", "此期间没有 DeepSeek Harness 的本地会话用量", "No local DeepSeek Harness sessions in this period")
                                 : L("找不到符合條件的會話", "找不到符合条件的会话", "No matching sessions found"))
                                .font(.system(size: 12.5))
                                .foregroundColor(HUDTheme.textMuted)
                                .padding(.top, 40)
                        } else {
                            ForEach(list) { sess in
                                let isSel = sess.id == selected?.id
                                Button(action: { selectedSessionId = sess.id }) {
                                    HStack(spacing: 10) {
                                        ProviderIconView(provider: sess.provider, size: 22)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(sess.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(HUDTheme.textPrimary)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                Text(sess.primaryModel)
                                                    .font(.system(size: 10.5))
                                                    .foregroundColor(HUDTheme.textSecondary)
                                                    .lineLimit(1)
                                                if !sess.workspace.isEmpty {
                                                    Text("· \(sess.workspace)")
                                                        .font(.system(size: 10.5))
                                                        .foregroundColor(HUDTheme.textMuted)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text(Formatters.tokens(sess.tokens(includeCacheRead: includeCache)))
                                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                                .foregroundColor(HUDTheme.textPrimary)
                                            Text(Formatters.relativeTime(sess.lastActivityAt))
                                                .font(.system(size: 10))
                                                .foregroundColor(HUDTheme.textMuted)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(isSel ? HUDTheme.elevatedBackground : HUDTheme.cardBackground)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(isSel ? Color.white.opacity(0.20) : HUDTheme.hairlineBorder, lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                }
                .frame(minWidth: 460)

                Divider().background(HUDTheme.subtleDivider)

                // 右側會話詳情
                if let sess = selected {
                    sessionDetailPane(sess)
                } else {
                    VStack {
                        Spacer()
                        Text(L("選擇左側任一會話以檢視詳情", "选择左侧任一会话以查看详情", "Select a session to inspect details"))
                            .font(.system(size: 12.5))
                            .foregroundColor(HUDTheme.textMuted)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func sessionDetailPane(_ sess: SessionRecord) -> some View {
        let tot = sess.tokens(includeCacheRead: includeCache)
        let allWithCache = sess.tokens(includeCacheRead: true)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ProviderIconView(provider: sess.provider, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(sess.provider.displayName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(HUDTheme.textSecondary)
                            HUDPlanBadge(text: sess.primaryModel, color: sess.provider.brandColor)
                        }
                        Text(sess.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(HUDTheme.textPrimary)
                    }
                }

                Divider().background(HUDTheme.subtleDivider)

                VStack(alignment: .leading, spacing: 8) {
                    metaRow(L("工作區", "工作区", "Workspace"), sess.workspace.isEmpty ? "—" : sess.workspace)
                    metaRow(L("開始時間", "开始时间", "Started"), Formatters.dateTimeFormatter.string(from: sess.startedAt))
                    metaRow(L("最近活動", "最近活动", "Last Active"), Formatters.dateTimeFormatter.string(from: sess.lastActivityAt))
                    metaRow(L("對話輪次", "对话轮次", "Turns"), L("\(sess.messageCount) 次模型回應", "\(sess.messageCount) 次模型回复", "\(sess.messageCount) responses"))
                }

                Divider().background(HUDTheme.subtleDivider)

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Token 拆解", "Token 拆解", "Token Breakdown"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)

                    tokenRow(L("輸入（Input）", "输入（Input）", "Input"), sess.inputTokens, total: allWithCache, color: sess.provider.brandColor)
                    tokenRow(L("快取建立（Cache Write）", "缓存写入（Cache Write）", "Cache Write"), sess.cacheCreationTokens, total: allWithCache, color: sess.provider.brandColor.opacity(0.75))
                    tokenRow(L("快取讀取（Cache Read）", "缓存读取（Cache Read）", "Cache Read"), sess.cacheReadTokens, total: allWithCache, color: Color.white.opacity(0.35))
                    tokenRow(L("輸出（Output）", "输出（Output）", "Output"), sess.outputTokens, total: allWithCache, color: Color.white.opacity(0.8))

                    Divider().background(HUDTheme.subtleDivider)
                    HStack {
                        Text(includeCache ? L("總計（含快取讀取）", "总计（含缓存读取）", "Total (incl. cache)") : L("總計（不含快取讀取）", "总计（不含缓存读取）", "Total (excl. cache)"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Spacer()
                        Text(Formatters.tokens(tot))
                            .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(HUDTheme.textPrimary)
                    }
                }
                .padding(12)
                .background(HUDTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(20)
        }
        .frame(width: 360)
    }

    private func filterChip(_ title: String, active: Bool, color: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundColor(active ? .white : HUDTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? color.opacity(0.24) : HUDTheme.cardBackground)
                .overlay(Capsule().stroke(active ? color.opacity(0.5) : HUDTheme.hairlineBorder, lineWidth: 1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func metaRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundColor(HUDTheme.textMuted)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundColor(HUDTheme.textPrimary)
        }
    }

    private func tokenRow(_ label: String, _ val: Int64, total: Int64, color: Color) -> some View {
        let pct = total > 0 ? Double(val) / Double(total) * 100.0 : 0
        return VStack(spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundColor(HUDTheme.textSecondary)
                Spacer()
                Text(Formatters.tokens(val))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundColor(HUDTheme.textPrimary)
            }
            HUDProgressBar(percent: pct, brandColor: color, height: 4, useDangerThreshold: false)
        }
    }
}

// MARK: - Year Heatmap Card

private struct YearHeatmapCard: View {
    let dailyTotals: [String: Int64]
    @Binding var selectedDay: String?

    private var gridWeeks: [[Date]] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekday = cal.component(.weekday, from: today) // 1=Sun ... 7=Sat
        let endOfWeek = cal.date(byAdding: .day, value: 7 - weekday, to: today) ?? today
        var weeks: [[Date]] = []
        for w in stride(from: -52, through: 0, by: 1) {
            guard let weekEnd = cal.date(byAdding: .day, value: w * 7, to: endOfWeek) else { continue }
            var days: [Date] = []
            for d in stride(from: -6, through: 0, by: 1) {
                if let date = cal.date(byAdding: .day, value: d, to: weekEnd) {
                    days.append(date)
                }
            }
            weeks.append(days)
        }
        return weeks
    }

    private var maxDayVal: Double {
        Double(dailyTotals.values.max() ?? 1)
    }

    var body: some View {
        let weeks = gridWeeks
        let today = Calendar.current.startOfDay(for: Date())

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("近一年使用熱力圖", "近一年使用热力图", "Yearly Activity Heatmap"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HUDTheme.textPrimary)
                Text(L("點擊任一天可單獨篩選當日數據", "点击任一天可单独筛选当日数据", "Click any day to filter"))
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.textMuted)
                Spacer()
                HStack(spacing: 4) {
                    Text(L("少", "少", "Less")).font(.system(size: 9.5)).foregroundColor(HUDTheme.textMuted)
                    ForEach([0.0, 0.22, 0.45, 0.72, 1.0], id: \.self) { lv in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(cellColor(level: lv))
                            .frame(width: 10, height: 10)
                    }
                    Text(L("多", "多", "More")).font(.system(size: 9.5)).foregroundColor(HUDTheme.textMuted)
                }
            }

            HStack(alignment: .top, spacing: 3) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 3) {
                        ForEach(week, id: \.self) { day in
                            let key = Formatters.dayKeyFormatter.string(from: day)
                            let isFuture = day > today
                            let val = dailyTotals[key] ?? 0
                            let level = isFuture ? -1.0 : (val == 0 ? 0.0 : min(1.0, pow(Double(val) / max(1, maxDayVal), 0.55)))
                            let isSel = selectedDay == key

                            Button(action: {
                                guard !isFuture else { return }
                                selectedDay = (selectedDay == key) ? nil : key
                            }) {
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(isFuture ? Color.clear : cellColor(level: level))
                                    .frame(width: 12, height: 12)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 2.5)
                                            .stroke(isSel ? Color.white : Color.clear, lineWidth: 1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(isFuture ? "" : "\(key)：\(Formatters.tokens(val)) Token")
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func cellColor(level: Double) -> Color {
        if level <= 0 { return Color.white.opacity(0.06) }
        if level < 0.25 { return ProviderKind.overview.brandColor.opacity(0.30) }
        if level < 0.50 { return ProviderKind.overview.brandColor.opacity(0.52) }
        if level < 0.75 { return ProviderKind.overview.brandColor.opacity(0.76) }
        return ProviderKind.overview.brandColor
    }
}

// MARK: - Stacked Usage Chart Card

private struct StackedUsageChartCard: View {
    let series: [(dateKey: String, date: Date, byProvider: [ProviderKind: Int64])]
    let rangeLabel: String

    private var maxTotal: Double {
        let m = series.map { item in
            ProviderKind.aiProviders.reduce(Int64(0)) { $0.addingTokens(item.byProvider[$1] ?? 0) }
        }.max() ?? 0
        return max(Double(m), 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("每日各家堆疊用量（\(rangeLabel)）", "每日各家堆叠用量（\(rangeLabel)）", "Daily Stacked Usage (\(rangeLabel))"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HUDTheme.textPrimary)
                Spacer()
                HStack(spacing: 12) {
                    ForEach(ProviderKind.aiProviders) { p in
                        HStack(spacing: 5) {
                            Circle().fill(p.brandColor).frame(width: 7, height: 7)
                            Text(p.displayName)
                                .font(.system(size: 10.5))
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                    }
                }
            }

            HStack(alignment: .bottom, spacing: series.count > 35 ? 2 : 4) {
                ForEach(Array(series.enumerated()), id: \.offset) { _, item in
                    let total = ProviderKind.aiProviders.reduce(Int64(0)) { $0.addingTokens(item.byProvider[$1] ?? 0) }
                    VStack(spacing: 1) {
                        Spacer(minLength: 0)
                        if total == 0 {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(HUDTheme.trackBackground)
                                .frame(height: 2)
                        } else {
                            let h = max(4, 128.0 * CGFloat(Double(total) / maxTotal))
                            VStack(spacing: 0.5) {
                                ForEach(ProviderKind.aiProviders.reversed()) { prov in
                                    let v = Double(item.byProvider[prov] ?? 0)
                                    if v > 0 {
                                        Rectangle()
                                            .fill(prov.brandColor)
                                            .frame(height: max(1.5, h * CGFloat(v / Double(total))))
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(item.dateKey)：\(Formatters.tokens(total)) Token")
                }
            }
            .frame(height: 132)

            if let first = series.first, let last = series.last {
                HStack {
                    Text(first.dateKey)
                    Spacer()
                    if series.count > 2 {
                        Text(series[series.count / 2].dateKey)
                        Spacer()
                    }
                    if last.dateKey != first.dateKey { Text(last.dateKey) }
                }
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundColor(HUDTheme.textMuted)
            }
        }
        .padding(16)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct OtherDeepSeekWallets: View {
    let snapshot: DeepSeekSnapshot

    var body: some View {
        ForEach(snapshot.otherWallets ?? []) { wallet in
            VStack(alignment: .leading, spacing: 4) {
                Text("\(wallet.currency) · \(L("可用餘額", "可用余额", "Balance"))  \(Formatters.currency(wallet.total, symbol: ""))")
                    .font(.headline.monospacedDigit())
                HStack {
                    Text(L("充值", "充值", "Top-up") + " " + Formatters.currency(wallet.topped, symbol: ""))
                    Text(L("贈送", "赠送", "Granted") + " " + Formatters.currency(wallet.granted, symbol: ""))
                    Text(L("近 30 天花費", "近 30 天花费", "30d spend") + " " + Formatters.currency(wallet.days30, symbol: ""))
                }
                .font(.caption.monospacedDigit()).foregroundColor(HUDTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
