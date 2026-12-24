import SwiftUI

struct WidgetCardView: View {
    @ObservedObject var state: AppState
    let instance: WidgetInstance
    var isPreview: Bool = false
    var onIconClick: (() -> Void)?
    var onRemove: (() -> Void)?
    var onResize: ((WidgetSize) -> Void)?

    @State private var selectedDeepSeekDayKey: String? = nil

    private let cardPadding: CGFloat = 15

    private var isClaudePaused: Bool {
        instance.provider == .claude && !state.isClaudeDesktopRunning
    }

    private var isGlass: Bool {
        state.settings.widgetMaterial == .liquidGlass
    }

    private var innerBlockFill: Color {
        isGlass ? Color.white.opacity(0.07) : HUDTheme.elevatedBackground
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 桌面實時毛玻璃模式下不可對外層加 SwiftUI .clipShape，確保底層 AppKit CABackdropLayer 完整取樣桌布
            cardContent
                .opacity(isClaudePaused ? 0.52 : 1.0)
                .frame(width: instance.size.fixedWidth)
                .frame(height: instance.size.fixedHeight, alignment: .top)
                .background(
                    HUDWidgetSurface(
                        material: state.settings.widgetMaterial,
                        isPreview: isPreview,
                        isEditMode: state.isEditMode,
                        isOffscreenShot: state.isEphemeralShotMode
                    )
                )

            if state.isEditMode && !isPreview {
                editModeOverlay
            }
        }
        .padding(.top, state.isEditMode && !isPreview ? 9 : 0)
        .padding(.horizontal, state.isEditMode && !isPreview ? 9 : 0)
        .padding(.bottom, state.isEditMode && !isPreview ? 15 : 0)
    }

    // MARK: - Edit Mode Overlay

    private var editModeOverlay: some View {
        ZStack {
            VStack {
                HStack {
                    Button(action: { onRemove?() }) {
                        ZStack {
                            Circle()
                                .fill(Color(hex: 0x2C2C34))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                            Image(systemName: "minus")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .offset(x: -7, y: -7)
                    Spacer()
                }
                Spacer()
            }

            VStack {
                Spacer()
                HStack(spacing: 2) {
                    ForEach(WidgetSize.allCases) { sz in
                        let active = sz == instance.size
                        Button(action: { onResize?(sz) }) {
                            Text(sz.label)
                                .font(.system(size: 10, weight: active ? .bold : .medium))
                                .foregroundColor(active ? .black : .white.opacity(0.85))
                                .frame(width: 24, height: 18)
                                .background(active ? Color.white : Color.clear)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(Color(hex: 0x22222A))
                .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                .clipShape(Capsule())
                .offset(y: 13)
            }
        }
        .frame(width: instance.size.fixedWidth)
        .frame(height: instance.size.fixedHeight)
    }

    // MARK: - Card Dispatch

    @ViewBuilder
    private var cardContent: some View {
        switch instance.provider {
        case .antigravity:
            antigravityBody
        case .claude:
            claudeBody
        case .claudeReady:
            claudeReadyBody
        case .codex:
            codexBody
        case .deepseek:
            deepseekBody
        case .grokbot:
            grokbotBody
        case .traffic:
            trafficBody
        case .overview:
            overviewBody
        }
    }

    // MARK: - Unified Header & Footer

    private func cardHeader(
        title: String,
        badge: String? = nil,
        badgeColor: Color? = nil,
        trailingText: String? = nil,
        showRefresh: Bool = false
    ) -> some View {
        let hasTrailing = (trailingText?.isEmpty == false) || showRefresh
        return HStack(spacing: 6) {
            if isPreview {
                ProviderIconView(provider: instance.provider, size: 20)
            } else {
                Button(action: { onIconClick?() }) {
                    ProviderIconView(provider: instance.provider, size: 20)
                }
                .buttonStyle(.plain)
                .help(instance.provider == .overview ? L("開啟用量匯總視窗", "打开用量汇总窗口", "Open Usage Summary") : L("檢視詳細資訊", "查看详细信息", "View Details"))
            }

            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(HUDTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.88)
                .layoutPriority(2)

            if let badge, !badge.isEmpty {
                HUDPlanBadge(text: badge, color: badgeColor ?? instance.provider.brandColor)
            }

            Spacer(minLength: hasTrailing ? 4 : 0)

            if let trailingText, !trailingText.isEmpty {
                Text(trailingText)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundColor(HUDTheme.textMuted)
                    .lineLimit(1)
            }

            if showRefresh {
                if isPreview {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(HUDTheme.textMuted)
                } else {
                    let isClaude = instance.provider == .claude
                    let refreshing = state.isRefreshingWidget(instance.provider)
                    Button {
                        Task { await state.refreshWidget(for: instance.provider) }
                    } label: {
                        Group {
                            if refreshing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundColor(HUDTheme.textMuted)
                            }
                        }
                        .frame(width: isClaude ? 20 : nil, height: isClaude ? 20 : nil)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(refreshing || isClaudePaused)
                    .accessibilityLabel(L("立即重新整理", "立即刷新", "Refresh Now"))
                    .help(refreshHelp)
                }
            }
        }
        .frame(height: 20)
    }

    private var refreshHelp: String {
        if isClaudePaused {
            return L("開啟 Claude 桌面版後自動恢復", "打开 Claude 桌面版后自动恢复", "Resumes when Claude Desktop opens")
        }
        if instance.provider == .claude, let error = state.claudeSyncNotice { return error }
        return L("立即重新整理", "立即刷新", "Refresh Now")
    }

    private func cardFooter(left: String, right: String) -> some View {
        HStack(spacing: 6) {
            Text(left)
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(HUDTheme.textMuted)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(right)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundColor(HUDTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(height: 13)
    }

    private func headerTimeString(_ date: Date?) -> String {
        guard let d = date ?? state.lastRefreshAt else { return "" }
        return Formatters.timeOnlyFormatter.string(from: d)
    }

    // MARK: - 1. Antigravity (統一分段方格風格，支援四項剩餘額度)

    @ViewBuilder
    private var antigravityBody: some View {
        let pts = state.usage.weekPoints(for: .antigravity)
        let inc = state.settings.includeCacheReads
        let tok7d = state.usage.week.tokens(for: .antigravity, includeCacheRead: inc)
        let tokToday = state.usage.todayTokens(for: .antigravity, includeCacheRead: inc)
        let sessCount = state.usage.week.sessionCount(for: .antigravity)
        let vals = pts.map { Double($0.tokens(includeCacheRead: inc)) }
        let labels = pts.map { String(Formatters.shortDateFormatter.string(from: $0.date).suffix(2)) }
        let models = state.usage.week.models(for: .antigravity, includeCacheRead: inc)
        let agQuota = state.antigravityQuota
        let hasQuotas = !agQuota.items.isEmpty
        let brand = ProviderKind.antigravity.brandColor

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: "Antigravity")
                Spacer(minLength: 4)
                if hasQuotas {
                    VStack(spacing: 6) {
                        ForEach(agQuota.items.prefix(4)) { item in
                            let barColor = item.isDanger ? HUDTheme.dangerRed : brand
                            HStack(spacing: 5) {
                                Text(item.group == "Gemini" ? "Gemini" : "C/GPT")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .frame(width: 38, alignment: .leading)
                                Text(item.windowKind == "weekly" ? L("週", "周", "7d") : "5h")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(HUDTheme.textMuted)
                                    .frame(width: 15, alignment: .leading)
                                HUDSegmentedProgressBar(
                                    percent: item.remainingPercent,
                                    brandColor: barColor,
                                    segments: 6,
                                    height: 5.5,
                                    spacing: 2,
                                    useDangerThreshold: false
                                )
                                Text(Formatters.percent(item.remainingPercent))
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundColor(item.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                                    .frame(width: 31, alignment: .trailing)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    cardFooter(left: L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "1d \(Formatters.tokens(tokToday))"), right: "7d \(Formatters.tokens(tok7d))")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("近 7 天 Token", "近 7 天 Token", "7d Tokens"))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                        Text(Formatters.tokens(tok7d))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(HUDTheme.textPrimary)
                    }
                    Spacer(minLength: 6)
                    HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 26)
                    Spacer(minLength: 6)
                    cardFooter(left: L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "1d \(Formatters.tokens(tokToday))"), right: L("\(sessCount) 會話", "\(sessCount) 会话", "\(sessCount) chats"))
                }
            }
            .padding(cardPadding)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: "Antigravity",
                    badge: hasQuotas ? L("剩餘額度", "剩余额度", "Quotas") : L("本機", "本地", "Local"),
                    trailingText: headerTimeString(agQuota.updatedAt),
                    showRefresh: true
                )
                Spacer(minLength: 8)
                if hasQuotas {
                    // 2×2 對稱分段方格排版，與 Claude / Codex / eSIM 雙列基準線完全統一
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 11) {
                            ForEach(agQuota.geminiItems.prefix(2)) { item in
                                antigravityCompactQuotaCell(prefix: "Gemini", item: item, brand: brand)
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 11) {
                            ForEach(agQuota.claudeGptItems.prefix(2)) { item in
                                antigravityCompactQuotaCell(prefix: "C/GPT", item: item, brand: brand)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    Spacer(minLength: 8)
                    cardFooter(
                        left: L("近 7 天 \(Formatters.tokens(tok7d)) · 今日 \(Formatters.tokens(tokToday))", "近 7 天 \(Formatters.tokens(tok7d)) · 今日 \(Formatters.tokens(tokToday))", "7d \(Formatters.tokens(tok7d)) · Today \(Formatters.tokens(tokToday))"),
                        right: L("\(sessCount) 會話", "\(sessCount) 会话", "\(sessCount) chats")
                    )
                } else {
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("近 7 天 Token", "近 7 天 Token", "7d Tokens"))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textMuted)
                            Text(Formatters.tokens(tok7d))
                                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                            Text(L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "Today \(Formatters.tokens(tokToday))"))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                        .frame(width: 118, alignment: .leading)

                        HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 52, showLabels: true)
                    }
                    Spacer(minLength: 8)
                    let topName = models.first?.model ?? "—"
                    cardFooter(left: L("主力 \(topName)", "主力 \(topName)", "Top \(topName)"), right: L("\(sessCount) 會話", "\(sessCount) 会话", "\(sessCount) chats"))
                }
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: "Antigravity",
                    badge: hasQuotas ? L("剩餘額度", "剩余额度", "Quotas") : L("本機統計", "本地统计", "Local"),
                    trailingText: headerTimeString(agQuota.updatedAt),
                    showRefresh: true
                )

                if hasQuotas {
                    VStack(spacing: 9) {
                        ForEach(agQuota.items) { item in
                            antigravityFullQuotaRow(item: item, brand: brand)
                        }
                    }
                    Divider().background(HUDTheme.subtleDivider)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10.5))
                            .foregroundColor(brand)
                        Text(agQuota.isCliInstalled
                             ? (agQuota.statusMessage ?? L("於設定開啟官方額度授權即可顯示四項剩餘限額", "在设置开启官方额度授权即可显示四项剩余限额", "Enable official sync in Settings to display 4 quotas"))
                             : L("點左上角圖示安裝官方 agy CLI，即可顯示 Gemini / Claude・GPT 四項剩餘額度", "点左上角图标安装官方 agy CLI，即可显示 Gemini / Claude・GPT 四项剩余额度", "Click the top-left icon to install agy CLI for 4 model quotas"))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(innerBlockFill)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                HStack(spacing: 10) {
                    statMiniBlock(label: L("近 7 天 Token", "近 7 天 Token", "7d Tokens"), value: Formatters.tokens(tok7d))
                    statMiniBlock(label: L("今日 Token", "今日 Token", "Today"), value: Formatters.tokens(tokToday))
                    statMiniBlock(label: L("活躍會話", "活跃会话", "Sessions"), value: "\(sessCount)")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(L("每日 Token 趨勢", "每日 Token 趋势", "Daily Token Trend"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(HUDTheme.textSecondary)
                    HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 54, showLabels: true)
                }

                if !models.isEmpty {
                    Divider().background(HUDTheme.subtleDivider)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(L("模型分布（近 7 天）", "模型分布（近 7 天）", "Model Distribution (7d)"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(HUDTheme.textSecondary)
                        ForEach(models.prefix(4)) { m in
                            let mTok = m.tokens(includeCacheRead: inc)
                            let pct = tok7d > 0 ? Double(mTok) / Double(tok7d) * 100.0 : 0
                            VStack(spacing: 3) {
                                HStack {
                                    Text(m.model)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(HUDTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(Formatters.tokens(mTok)) · \(Formatters.percent(pct))")
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundColor(HUDTheme.textSecondary)
                                }
                                HUDProgressBar(percent: pct, brandColor: brand, height: 4, useDangerThreshold: false)
                            }
                        }
                    }
                }
            }
            .padding(cardPadding)
        }
    }

    private func antigravityResetShort(_ item: AntigravityQuotaItem) -> String {
        if let reset = item.resetsAt {
            let delta = reset.timeIntervalSinceNow
            if delta <= 0 { return L("即將重置", "即将重置", "Soon") }
            let hours = Int(delta / 3600)
            if hours < 24 {
                let mins = max(1, Int(delta / 60))
                return hours >= 1 ? "\(hours)h \(mins % 60)m" : "\(mins)m"
            } else {
                return Formatters.localizedMonthDay(reset)
            }
        }
        if let hint = item.resetHint, !hint.isEmpty {
            return hint
        }
        return item.remainingPercent >= 99.5 ? L("未消耗", "未消耗", "Full") : ""
    }

    private func antigravityCompactQuotaCell(prefix: String, item: AntigravityQuotaItem, brand: Color) -> some View {
        let shortWin = item.windowKind == "weekly" ? L("週", "周", "7d") : "5h"
        let resetTxt = antigravityResetShort(item)
        let barColor = item.isDanger ? HUDTheme.dangerRed : brand

        return VStack(alignment: .leading, spacing: 4.5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(prefix) \(shortWin)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(HUDTheme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if !resetTxt.isEmpty {
                    Text(resetTxt)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundColor(Color.white.opacity(0.54))
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Text(Formatters.percent(item.remainingPercent))
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundColor(item.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
            }
            if state.settings.quotaBarStyle == .segmented {
                HUDSegmentedProgressBar(
                    percent: item.remainingPercent,
                    brandColor: barColor,
                    segments: 13,
                    height: 6,
                    spacing: 2.3,
                    useDangerThreshold: false
                )
            } else {
                HUDProgressBar(percent: item.remainingPercent, brandColor: barColor, height: 5.5, useDangerThreshold: false)
            }
        }
    }

    private func antigravityFullQuotaRow(item: AntigravityQuotaItem, brand: Color) -> some View {
        let barColor = item.isDanger ? HUDTheme.dangerRed : brand
        let resetStr = item.resetsAt.map { Formatters.quotaResetPhrase($0) } ?? (item.resetHint ?? (item.remainingPercent >= 99.5 ? L("未消耗", "未消耗", "Full") : ""))
        return VStack(alignment: .leading, spacing: 4.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(item.group) · \(L10n.localizedWindowLabel(item.label))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.textPrimary)
                    .lineLimit(1)
                if !resetStr.isEmpty {
                    Text(resetStr)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundColor(HUDTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(Formatters.percent(item.remainingPercent))
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundColor(item.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
            }
            if state.settings.quotaBarStyle == .segmented {
                HUDSegmentedProgressBar(
                    percent: item.remainingPercent,
                    brandColor: barColor,
                    segments: 28,
                    height: 7,
                    spacing: 3,
                    useDangerThreshold: false
                )
            } else {
                HUDProgressBar(percent: item.remainingPercent, brandColor: barColor, height: 6, useDangerThreshold: false)
            }
        }
    }

    // MARK: - 2. Claude & 3. Codex (統一額度＋Token 複合版面，單列時自動補齊 7 天趨勢不留黑洞)

    private func quotaHeaderTime(_ quota: ProviderQuotaSnapshot) -> String {
        guard quota.provider == .claude else { return headerTimeString(quota.updatedAt) }
        if state.isRefreshingClaudeQuota { return L("更新中…", "更新中…", "Refreshing…") }
        if quota.planLabel == "Desktop", let recorded = quota.updatedAt {
            let prefix = quota.isStale ? L("舊紀錄 ", "旧记录 ", "Cached ") : L("紀錄 ", "记录 ", "Recorded ")
            return prefix + Formatters.quotaStamp(recorded)
        }
        if state.claudeRetryAt != nil { return L("查詢受限", "查询受限", "Rate limited") }
        if state.claudeQuotaError != nil {
            let time = quota.updatedAt.map { " · " + Formatters.timeOnlyFormatter.string(from: $0) } ?? ""
            return L("同步失敗", "同步失败", "Sync failed") + time
        }
        if state.claudeShowsSeparateCLI {
            return L("CLI 額度見詳情", "CLI 额度见详情", "CLI in details")
        }
        if !state.usesClaudeCode, let check = state.claudeLastCheckedAt {
            return L("已檢查 ", "已检查 ", "Checked ") + Formatters.quotaTime(check)
        }
        return quota.updatedAt.map(Formatters.quotaTime) ?? ""
    }

    private var compactClaudeStatus: String? {
        guard instance.provider == .claude else { return nil }
        if isClaudePaused { return L("已凍結", "已冻结", "Frozen") }
        if state.isRefreshingClaudeQuota { return L("更新中…", "更新中…", "Refreshing…") }
        if state.claudeCardQuota.coversClaudeUsage(at: Date()) { return nil }
        if let retry = state.claudeRetryAt {
            return L("限流至 ", "限流至 ", "Until ") + Formatters.timeOnlyFormatter.string(from: retry)
        }
        if state.claudeDesktopOutdated {
            return L("舊紀錄", "旧记录", "Cached")
        }
        if state.claudeQuotaError != nil { return L("同步失敗", "同步失败", "Sync failed") }
        if state.claudeShowsSeparateCLI { return L("CLI 見詳情", "CLI 见详情", "CLI in details") }
        return nil
    }

    @ViewBuilder
    private var claudeBody: some View {
        let quota = state.claudeCardQuota
        let plan = instance.size == .small ? (quota == state.claudeOfficialQuota ? "CLI" : nil) : quota.planLabel
        let badge = isClaudePaused ? L("已暫停", "已暂停", "Paused") : plan
        let badgeCol = isClaudePaused ? HUDTheme.textSecondary : ProviderKind.claude.brandColor
        aiQuotaProviderBody(
            kind: .claude,
            title: "Claude",
            quota: quota,
            badge: badge,
            badgeColor: badgeCol,
            pausedMessage: isClaudePaused ? L("Claude 桌面版已關閉，暫停更新", "Claude 桌面版已关闭，暂停更新", "Claude Desktop closed · paused") : nil
        )
    }

    @ViewBuilder
    private var codexBody: some View {
        aiQuotaProviderBody(
            kind: .codex,
            title: "Codex",
            quota: state.codexQuota,
            badge: state.codexQuota.planLabel,
            badgeColor: ProviderKind.codex.brandColor,
            pausedMessage: nil
        )
    }

    @ViewBuilder
    private func aiQuotaProviderBody(
        kind: ProviderKind,
        title: String,
        quota: ProviderQuotaSnapshot,
        badge: String?,
        badgeColor: Color,
        pausedMessage: String?
    ) -> some View {
        let brand = kind.brandColor
        let statusMessage = pausedMessage ?? (kind == .claude ? state.claudeCardNotice : nil)
        let inc = state.settings.includeCacheReads
        let pts = state.usage.weekPoints(for: kind)
        let tok7d = state.usage.week.tokens(for: kind, includeCacheRead: inc)
        let tokToday = state.usage.todayTokens(for: kind, includeCacheRead: inc)
        let vals = pts.map { Double($0.tokens(includeCacheRead: inc)) }
        let labels = pts.map { String(Formatters.shortDateFormatter.string(from: $0.date).suffix(2)) }

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: title, badge: badge, badgeColor: badgeColor, showRefresh: kind == .claude && !isClaudePaused)
                if let first = quota.windows.first {
                    let firstExpired = first.isExpired() || (kind == .claude && state.claudeDesktopOutdated)
                    Spacer(minLength: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.localizedWindowLabel(first.label))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(kind == .claude && firstExpired ? "—" : Formatters.percent(first.usedPercent))
                                .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(firstExpired ? HUDTheme.textMuted : (first.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary))
                            Text(firstExpired ? L("待刷新", "待刷新", "stale") : L("已用", "已用", "used"))
                                .font(.system(size: 9.5))
                                .foregroundColor(firstExpired ? Color(hex: 0xF59E0B) : HUDTheme.textMuted)
                        }
                    }
                    Spacer(minLength: 6)
                    HUDQuotaBar(
                        percent: kind == .claude && firstExpired ? 0 : first.usedPercent,
                        brandColor: firstExpired ? HUDTheme.textMuted : brand,
                        style: state.settings.quotaBarStyle,
                        segments: 14,
                        height: 6
                    )
                    .opacity(firstExpired ? 0.55 : 1.0)
                    Spacer(minLength: 6)
                    if let second = quota.windows.dropFirst().first {
                        let secondExpired = second.isExpired() || (kind == .claude && state.claudeDesktopOutdated)
                        HStack(spacing: 4) {
                            Text(L10n.localizedWindowLabel(second.label))
                                .font(.system(size: 10))
                                .foregroundColor(secondExpired ? HUDTheme.textMuted : HUDTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if secondExpired {
                                Text(L("待刷新", "待刷新", "Stale"))
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundColor(Color(hex: 0xF59E0B))
                            }
                            Text(kind == .claude && secondExpired ? "—" : Formatters.percent(second.usedPercent))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(secondExpired ? HUDTheme.textMuted : (second.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary))
                        }
                        .frame(height: 13)
                        Spacer(minLength: 3)
                    }
                    let anyExpired = quota.windows.prefix(2).contains { $0.isExpired() }
                    cardFooter(
                        left: compactClaudeStatus ?? (first.resetsAt != nil
                               ? Formatters.shortReset(first.resetsAt)
                               : (anyExpired ? L("待刷新", "待刷新", "Stale") : L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "1d \(Formatters.tokens(tokToday))"))),
                        right: "7d \(Formatters.tokens(tok7d))"
                    )
                } else {
                    Spacer(minLength: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("近 7 天 Token", "近 7 天 Token", "7d Tokens"))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                        Text(Formatters.tokens(tok7d))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(HUDTheme.textPrimary)
                    }
                    Spacer(minLength: 6)
                    HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 26)
                    Spacer(minLength: 6)
                    cardFooter(left: compactClaudeStatus ?? L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "1d \(Formatters.tokens(tokToday))"), right: L("\(state.usage.week.sessionCount(for: kind)) 會話", "\(state.usage.week.sessionCount(for: kind)) 会话", "\(state.usage.week.sessionCount(for: kind)) chats"))
                }
            }
            .padding(cardPadding)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: title,
                    badge: badge,
                    badgeColor: badgeColor,
                    trailingText: pausedMessage != nil ? L("已暫停", "已暂停", "Paused") : quotaHeaderTime(quota),
                    showRefresh: true
                )

                if quota.windows.count >= 3 {
                    Spacer(minLength: 7)
                    VStack(spacing: 7.5) {
                        ForEach(quota.windows.prefix(3)) { win in
                            quotaWindowRow(win, brand: brand, compact: true)
                        }
                    }
                    Spacer(minLength: 2)
                } else if quota.windows.count == 2 {
                    // 兩列限額：均勻垂直分佈＋乾淨底欄
                    Spacer(minLength: 9)
                    VStack(spacing: 11) {
                        ForEach(quota.windows.prefix(2)) { win in
                            quotaWindowRow(win, brand: brand, compact: true)
                        }
                    }
                    Spacer(minLength: 9)
                    let leftFoot = statusMessage
                        ?? quota.windows.first.flatMap { L10n.localizedDepletion($0) }
                        ?? (quota.isStale ? (quota.staleReason ?? L("本機上次紀錄", "本地上次记录", "Last local record")) : L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "Today \(Formatters.tokens(tokToday))"))
                    cardFooter(left: leftFoot, right: L("近 7 天 \(Formatters.tokens(tok7d))", "近 7 天 \(Formatters.tokens(tok7d))", "7d \(Formatters.tokens(tok7d))"))
                } else if let only = quota.windows.first {
                    // 單一限額（如 Codex 僅回傳每週限額）：維持與雙列中號卡片完全一致的三段式結構（Header -> 中段兩列 -> 統一底欄 cardFooter）
                    Spacer(minLength: 8)
                    quotaWindowRow(only, brand: brand, compact: true)
                    Spacer(minLength: 9)
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(L("近 7 天 Token 趨勢", "近 7 天 Token 趋势", "7d Token Trend"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                            Text(L("今日 \(Formatters.tokens(tokToday)) · \(state.usage.week.sessionCount(for: kind)) 會話", "今日 \(Formatters.tokens(tokToday)) · \(state.usage.week.sessionCount(for: kind)) 会话", "Today \(Formatters.tokens(tokToday)) · \(state.usage.week.sessionCount(for: kind)) chats"))
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 22, showLabels: false)
                            .frame(width: 124)
                    }
                    Spacer(minLength: 8)
                    let leftFoot = statusMessage
                        ?? L10n.localizedDepletion(only)
                        ?? (quota.isStale ? (quota.staleReason ?? L("本機上次紀錄", "本地上次记录", "Last local record")) : L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "Today \(Formatters.tokens(tokToday))"))
                    cardFooter(left: leftFoot, right: L("近 7 天 \(Formatters.tokens(tok7d))", "近 7 天 \(Formatters.tokens(tok7d))", "7d \(Formatters.tokens(tok7d))"))
                } else {
                    Spacer(minLength: 8)
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("近 7 天 Token", "近 7 天 Token", "7d Tokens"))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textMuted)
                            Text(Formatters.tokens(tok7d))
                                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                            Text(L("今日 \(Formatters.tokens(tokToday))", "今日 \(Formatters.tokens(tokToday))", "Today \(Formatters.tokens(tokToday))"))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                        .frame(width: 132, alignment: .leading)
                        HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 52, showLabels: true)
                    }
                    Spacer(minLength: 8)
                    let hint = statusMessage ?? (state.settings.allowOfficialQuotaFetch ? (quota.staleReason ?? L("尚無額度資料", "暂无额度数据", "No quota data")) : L("於設定開啟官方額度可顯示 5h／週限額", "在设置开启官方额度可显示 5h／周限额", "Enable official sync in Settings for 5h/weekly limits"))
                    cardFooter(left: hint, right: L("\(state.usage.week.sessionCount(for: kind)) 會話", "\(state.usage.week.sessionCount(for: kind)) 会话", "\(state.usage.week.sessionCount(for: kind)) chats"))
                }
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: title,
                    badge: badge,
                    badgeColor: badgeColor,
                    trailingText: pausedMessage != nil ? L("已凍結", "已冻结", "Frozen") : quotaHeaderTime(quota),
                    showRefresh: true
                )

                if let pausedMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "pause.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textSecondary)
                        Text(pausedMessage)
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(innerBlockFill)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                if !quota.windows.isEmpty {
                    if kind == .claude, pausedMessage == nil, let notice = state.claudeCardNotice {
                        Text(notice).font(.caption).foregroundColor(HUDTheme.textSecondary).lineLimit(2)
                    }
                    VStack(spacing: 9) {
                        ForEach(quota.windows.prefix(4)) { win in
                            quotaWindowRow(win, brand: brand, compact: false)
                        }
                    }
                } else {
                    Text(statusMessage ?? (state.settings.allowOfficialQuotaFetch ? (quota.staleReason ?? L("尚無官方額度資料", "暂无官方额度数据", "No official quota data")) : L("官方額度查詢尚未開啟，僅統計本機 Token（可於設定開啟）", "官方额度查询尚未开启，仅统计本地 Token（可在设置开启）", "Official sync is off. Enable it in Settings for quota data.")))
                        .font(.system(size: 10.5))
                        .foregroundColor(HUDTheme.textSecondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(innerBlockFill)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                Divider().background(HUDTheme.subtleDivider)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("近 7 天 Token", "近 7 天 Token", "7d Tokens"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(HUDTheme.textSecondary)
                        Spacer()
                        Text(Formatters.tokens(tok7d))
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundColor(HUDTheme.textPrimary)
                    }
                    HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 54, showLabels: true)
                }
            }
            .padding(cardPadding)
        }
    }

    // MARK: - 3.5 DeepSeek (帳戶餘額、充值／贈送雙色水位條與近 30 天花費趨勢)

    private func cleanThresholdString(_ amount: Double, symbol: String) -> String {
        guard amount.isFinite else { return "\(symbol)0" }
        if abs(amount.rounded() - amount) < 0.01 && abs(amount) <= 999_999_999 {
            return "\(symbol)\(Formatters.editableDecimal(amount.rounded()))"
        }
        return Formatters.currency(amount, symbol: symbol)
    }

    private func deepSeekStatusText(_ ds: DeepSeekSnapshot, compact: Bool) -> String {
        if ds.needsKeychainAccess == true { return L("點 ↻ 授權", "点 ↻ 授权", "Click ↻ to allow") }
        if ds.isStale, let updated = ds.updatedAt {
            let time = Formatters.dateTimeFormatter.string(from: updated)
            return L("上次成功 \(time)", "上次成功 \(time)", "Last fetched \(time)")
        }
        if let err = ds.errorMessage, !err.isEmpty {
            return compact ? L("連線異常", "连接异常", "Error") : err
        }
        if !ds.isAvailable || ds.totalBalance <= 0.001 {
            return compact ? L("請充值", "请充值", "Top up") : L("已耗盡 · 請充值", "已耗尽 · 请充值", "Empty · Top up")
        }
        if ds.isDanger {
            if let days = ds.estimatedDaysLeft {
                return compact ? L("約 \(days) 天", "约 \(days) 天", "~\(days)d") : L("偏低 · 約可用 \(days) 天", "偏低 · 约可用 \(days) 天", "Low · ~\(days)d left")
            }
            return compact ? L("建議充值", "建议充值", "Top up") : L("餘額偏低 · 建議充值", "余额偏低 · 建议充值", "Low · Top up")
        }
        if let days = ds.estimatedDaysLeft {
            return compact ? L("約 \(days) 天", "约 \(days) 天", "~\(days)d") : L("預估可用 \(days) 天", "预估可用 \(days) 天", "~\(days)d left")
        }
        return compact ? L("餘額正常", "余额正常", "Healthy") : L("餘額充足", "余额充足", "Healthy")
    }

    @ViewBuilder
    private var deepseekBody: some View {
        let ds = state.deepSeekSnapshot
        if ds.isConfigured && !ds.hasBalanceReading {
            VStack(alignment: .leading, spacing: 8) {
                cardHeader(title: ds.accountName, showRefresh: true)
                Spacer(minLength: 4)
                Text(ds.pendingBalanceLabel).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                if let message = ds.errorMessage {
                    Text(message).font(.caption).foregroundColor(HUDTheme.textSecondary).lineLimit(3)
                }
                Spacer(minLength: 4)
            }
            .padding(cardPadding)
        } else {
            deepSeekCard(ds)
        }
    }

    @ViewBuilder
    private func deepSeekCard(_ ds: DeepSeekSnapshot) -> some View {
        let sym = ds.currencySymbol
        let brand = ProviderKind.deepseek.brandColor
        let grantedAccent = Color(hex: 0x38BDF8)
        let hasRecordedSpend = ds.spend30d > 0.001 || ds.dailySpends30d.contains(where: { $0.spend > 0.001 })
        let thresholdStr = cleanThresholdString(ds.lowBalanceThreshold, symbol: sym)

        // 小號卡片使用精簡徽章，確保「DeepSeek」完整顯示絕不截斷
        let smallBadgeText: String? = {
            guard ds.hasBalanceReading else { return nil }
            if !ds.isAvailable || ds.totalBalance <= 0.001 { return L("耗盡", "耗尽", "Empty") }
            if ds.isDanger { return L("偏低", "偏低", "Low") }
            return ds.currency.uppercased()
        }()
        let fullBadgeText: String? = {
            guard ds.hasBalanceReading else { return nil }
            if !ds.isAvailable || ds.totalBalance <= 0.001 { return L("已耗盡", "已耗尽", "Empty") }
            if ds.isDanger { return L("餘額偏低", "余额偏低", "Low Balance") }
            return ds.currency.uppercased()
        }()
        let badgeCol = ds.isDanger ? HUDTheme.dangerRed : brand

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: ds.isConfigured ? ds.accountName : "DeepSeek",
                    badge: smallBadgeText,
                    badgeColor: badgeCol
                )
                if ds.isConfigured {
                    Spacer(minLength: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ds.todaySpend > 0.001
                             ? L("餘額 · 今日 \(Formatters.currency(ds.todaySpend, symbol: sym))", "余额 · 今日 \(Formatters.currency(ds.todaySpend, symbol: sym))", "Bal · 1d \(Formatters.currency(ds.todaySpend, symbol: sym))")
                             : L("帳戶可用餘額", "账户可用余额", "Available Balance"))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                        Text(Formatters.currency(ds.totalBalance, symbol: sym))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            .minimumScaleFactor(0.75)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    HUDDualTankSegmentedBar(
                        toppedUpPercent: ds.toppedUpShareOfTank,
                        grantedPercent: ds.grantedShareOfTank,
                        isDanger: ds.isDanger,
                        style: state.settings.quotaBarStyle,
                        segments: 14,
                        height: 6
                    )
                    Spacer(minLength: 6)

                    if ds.grantedBalance > 0.001 {
                        HStack(spacing: 3) {
                            Circle().fill(brand).frame(width: 5, height: 5)
                            Text(L("充 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "充 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "Top \(Formatters.currency(ds.toppedUpBalance, symbol: sym))"))
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Circle().fill(grantedAccent).frame(width: 5, height: 5)
                            Text(L("贈 \(Formatters.currency(ds.grantedBalance, symbol: sym))", "赠 \(Formatters.currency(ds.grantedBalance, symbol: sym))", "Gift \(Formatters.currency(ds.grantedBalance, symbol: sym))"))
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(height: 13)
                    } else {
                        HStack {
                            Text(L("充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "Top \(Formatters.currency(ds.toppedUpBalance, symbol: sym))"))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if ds.hasManualReferenceTank {
                                Text(Formatters.percent(ds.remainingTankPercent))
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            } else {
                                Text(L("警示 ≤\(thresholdStr)", "预警 ≤\(thresholdStr)", "Alert ≤\(thresholdStr)"))
                                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textMuted)
                            }
                        }
                        .frame(height: 13)
                    }
                    Spacer(minLength: 3)
                    cardFooter(
                        left: ds.spend7d > 0.001
                            ? "7d \(Formatters.currency(ds.spend7d, symbol: sym))"
                            : L("今日 \(Formatters.currency(ds.todaySpend, symbol: sym))", "今日 \(Formatters.currency(ds.todaySpend, symbol: sym))", "1d \(Formatters.currency(ds.todaySpend, symbol: sym))"),
                        right: deepSeekStatusText(ds, compact: true)
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("尚未設定金鑰", "尚未设置密钥", "No API Key"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("點左上角圖示填入 API Key 即可顯示餘額", "点左上角图标填入 API Key 即可显示余额", "Click the top-left icon to add your API Key"))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: ds.isConfigured ? ds.accountName : "DeepSeek",
                    badge: fullBadgeText,
                    badgeColor: badgeCol,
                    trailingText: headerTimeString(ds.updatedAt),
                    showRefresh: true
                )
                if ds.isConfigured {
                    if hasRecordedSpend {
                        // 已有每日消費紀錄：左欄大字餘額＋30天累計，右欄 30 天花費柱狀圖＋雙色水位條
                        Spacer(minLength: 8)
                        HStack(alignment: .bottom, spacing: 14) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L("帳戶可用餘額", "账户可用余额", "Available Balance"))
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textMuted)
                                Text(Formatters.currency(ds.totalBalance, symbol: sym))
                                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                                Text(L("近 30 天 \(Formatters.currency(ds.spend30d, symbol: sym))", "近 30 天 \(Formatters.currency(ds.spend30d, symbol: sym))", "30d \(Formatters.currency(ds.spend30d, symbol: sym))"))
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 124, alignment: .leading)

                            VStack(alignment: .leading, spacing: 6) {
                                HUDDeepSeek30DayChart(points: ds.dailySpends30d, height: 36, interactive: false)
                                HUDDualTankSegmentedBar(
                                    toppedUpPercent: ds.toppedUpShareOfTank,
                                    grantedPercent: ds.grantedShareOfTank,
                                    isDanger: ds.isDanger,
                                    style: state.settings.quotaBarStyle,
                                    segments: 16,
                                    height: 5.5
                                )
                                HStack(spacing: 8) {
                                    HStack(spacing: 4) {
                                        Circle().fill(ds.isDanger ? HUDTheme.dangerRed : brand).frame(width: 5, height: 5)
                                        Text(L("充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "Top-up \(Formatters.currency(ds.toppedUpBalance, symbol: sym))"))
                                            .font(.system(size: 9.5).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                    if ds.grantedBalance > 0.001 {
                                        HStack(spacing: 4) {
                                            Circle().fill(grantedAccent).frame(width: 5, height: 5)
                                            Text(L("贈送 \(Formatters.currency(ds.grantedBalance, symbol: sym))", "赠送 \(Formatters.currency(ds.grantedBalance, symbol: sym))", "Gift \(Formatters.currency(ds.grantedBalance, symbol: sym))"))
                                                .font(.system(size: 9.5).monospacedDigit())
                                                .foregroundColor(HUDTheme.textSecondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        cardFooter(
                            left: L("今日 \(Formatters.currency(ds.todaySpend, symbol: sym)) · 近 7 天 \(Formatters.currency(ds.spend7d, symbol: sym))", "今日 \(Formatters.currency(ds.todaySpend, symbol: sym)) · 近 7 天 \(Formatters.currency(ds.spend7d, symbol: sym))", "Today \(Formatters.currency(ds.todaySpend, symbol: sym)) · 7d \(Formatters.currency(ds.spend7d, symbol: sym))"),
                            right: deepSeekStatusText(ds, compact: false)
                        )
                    } else {
                        // 初次綁定／尚無扣費變動：緊湊雙欄帳戶構成版面，避免空白 30 點虛線與重複 ¥0.00
                        Spacer(minLength: 8)
                        HStack(alignment: .center, spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L("帳戶可用餘額", "账户可用余额", "Available Balance"))
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textMuted)
                                Text(Formatters.currency(ds.totalBalance, symbol: sym))
                                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                                Text(!ds.isAvailable || ds.totalBalance <= 0.001
                                     ? L("帳戶已無可用餘額", "账户已无可用余额", "Balance depleted")
                                     : (ds.isDanger ? L("低於警示線 \(thresholdStr)", "低于预警线 \(thresholdStr)", "Below alert \(thresholdStr)") : L("API 可用 · 即時同步", "API 可用 · 实时同步", "API active · Live")))
                                    .font(.system(size: 10))
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed.opacity(0.9) : HUDTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 124, alignment: .leading)

                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    HStack(spacing: 5) {
                                        Circle().fill(ds.isDanger ? HUDTheme.dangerRed : brand).frame(width: 5.5, height: 5.5)
                                        Text(L("充值餘額", "充值余额", "Topped-up"))
                                            .font(.system(size: 10))
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                    Spacer()
                                    Text(Formatters.currency(ds.toppedUpBalance, symbol: sym))
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .foregroundColor(HUDTheme.textPrimary)
                                }

                                HUDDualTankSegmentedBar(
                                    toppedUpPercent: ds.toppedUpShareOfTank,
                                    grantedPercent: ds.grantedShareOfTank,
                                    isDanger: ds.isDanger,
                                    style: state.settings.quotaBarStyle,
                                    segments: 16,
                                    height: 6
                                )

                                HStack {
                                    if ds.grantedBalance > 0.001 {
                                        HStack(spacing: 5) {
                                            Circle().fill(grantedAccent).frame(width: 5.5, height: 5.5)
                                            Text(L("贈送餘額", "赠送余额", "Granted"))
                                                .font(.system(size: 10))
                                                .foregroundColor(HUDTheme.textSecondary)
                                        }
                                        Spacer()
                                        Text(Formatters.currency(ds.grantedBalance, symbol: sym))
                                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    } else {
                                        Text(L("低餘額警示門檻", "低余额预警门槛", "Low-balance alert"))
                                            .font(.system(size: 10))
                                            .foregroundColor(HUDTheme.textMuted)
                                        Spacer()
                                        Text("≤ \(thresholdStr)")
                                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                                            .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textSecondary)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        cardFooter(
                            left: L("餘額變動後自動繪製 30 天花費趨勢", "余额变动后自动绘制 30 天花费趋势", "30d spend chart starts once balance changes"),
                            right: deepSeekStatusText(ds, compact: false)
                        )
                    }
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("尚未設定 DeepSeek API Key", "尚未设置 DeepSeek API Key", "DeepSeek API Key Not Set"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("點左上角圖示或到「偏好設定 → DeepSeek」貼上金鑰（安全儲存於系統鑰匙圈）", "点左上角图标或到「偏好设置 → DeepSeek」粘贴密钥（安全存储于系统钥匙串）", "Click the top-left icon or open Settings → DeepSeek to save your key in Keychain."))
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: ds.isConfigured ? ds.accountName : "DeepSeek",
                    badge: fullBadgeText,
                    badgeColor: badgeCol,
                    trailingText: headerTimeString(ds.updatedAt),
                    showRefresh: true
                )

                if ds.isConfigured {
                    // 頂部大字餘額與雙色分段水位
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("帳戶可用總餘額", "账户可用总余额", "Total Available Balance"))
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textMuted)
                                Text(Formatters.currency(ds.totalBalance, symbol: sym))
                                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 3) {
                                HStack(spacing: 5) {
                                    Circle().fill(ds.isDanger ? HUDTheme.dangerRed : brand).frame(width: 5.5, height: 5.5)
                                    Text(L("充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))", "Top-up \(Formatters.currency(ds.toppedUpBalance, symbol: sym))"))
                                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                        .foregroundColor(HUDTheme.textPrimary)
                                }
                                if ds.grantedBalance > 0.001 {
                                    HStack(spacing: 5) {
                                        Circle().fill(grantedAccent).frame(width: 5.5, height: 5.5)
                                        Text(L("贈送 \(Formatters.currency(ds.grantedBalance, symbol: sym))", "赠送 \(Formatters.currency(ds.grantedBalance, symbol: sym))", "Granted \(Formatters.currency(ds.grantedBalance, symbol: sym))"))
                                            .font(.system(size: 10.5).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                } else {
                                    Text(L("警示門檻 ≤ \(thresholdStr)", "预警门槛 ≤ \(thresholdStr)", "Alert ≤ \(thresholdStr)"))
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundColor(ds.isDanger ? HUDTheme.dangerRed.opacity(0.9) : HUDTheme.textMuted)
                                }
                            }
                        }

                        HUDDualTankSegmentedBar(
                            toppedUpPercent: ds.toppedUpShareOfTank,
                            grantedPercent: ds.grantedShareOfTank,
                            isDanger: ds.isDanger,
                            style: state.settings.quotaBarStyle,
                            segments: 28,
                            height: 7
                        )
                    }

                    // 三欄花費統計卡：今日 / 近 7 天 / 近 30 天
                    HStack(spacing: 10) {
                        statMiniBlock(label: L("今日花費", "今日花费", "Today"), value: Formatters.currency(ds.todaySpend, symbol: sym))
                        statMiniBlock(label: L("近 7 天", "近 7 天", "7d Spend"), value: Formatters.currency(ds.spend7d, symbol: sym))
                        statMiniBlock(label: L("近 30 天", "近 30 天", "30d Spend"), value: Formatters.currency(ds.spend30d, symbol: sym))
                    }

                    Divider().background(HUDTheme.subtleDivider)

                    if hasRecordedSpend {
                        // 互動式近 30 天花費柱狀圖（點選任一天可看當日花費與結餘）
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if let selKey = selectedDeepSeekDayKey,
                                   let pt = ds.dailySpends30d.first(where: { $0.dateKey == selKey }) {
                                    Text(L("\(pt.dateKey) · 花費 \(Formatters.currency(pt.spend, symbol: sym))", "\(pt.dateKey) · 花费 \(Formatters.currency(pt.spend, symbol: sym))", "\(pt.dateKey) · Spent \(Formatters.currency(pt.spend, symbol: sym))"))
                                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                        .foregroundColor(HUDTheme.textPrimary)
                                    Spacer()
                                    if let closing = pt.closingBalance {
                                        Text(L("結餘 \(Formatters.currency(closing, symbol: sym))", "结余 \(Formatters.currency(closing, symbol: sym))", "End \(Formatters.currency(closing, symbol: sym))"))
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                } else {
                                    Text(L("近 30 天每日花費趨勢", "近 30 天每日花费趋势", "Daily Spend Trend (30d)"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(HUDTheme.textSecondary)
                                    Spacer()
                                    Text(L("點柱子看單日", "点柱子看单日", "Click bar"))
                                        .font(.system(size: 9.5))
                                        .foregroundColor(HUDTheme.textMuted)
                                }
                            }

                            HUDDeepSeek30DayChart(
                                points: ds.dailySpends30d,
                                height: 56,
                                interactive: !isPreview,
                                selectedDateKey: selectedDeepSeekDayKey,
                                onSelectDay: { newKey in
                                    selectedDeepSeekDayKey = newKey
                                }
                            )

                            if let first = ds.dailySpends30d.first, let last = ds.dailySpends30d.last {
                                HStack {
                                    Text(first.shortLabel)
                                    Spacer()
                                    if ds.dailySpends30d.count > 14 {
                                        Text(ds.dailySpends30d[ds.dailySpends30d.count / 2].shortLabel)
                                        Spacer()
                                    }
                                    Text(last.shortLabel)
                                }
                                .font(.system(size: 8.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textMuted)
                            }
                        }
                    } else {
                        // 尚無扣費變動時不留高大空白區，改以精巧提示條呈現
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L("近 30 天每日花費趨勢", "近 30 天每日花费趋势", "Daily Spend Trend (30d)"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                            HStack(spacing: 7) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(brand)
                                Text(L("尚無扣費紀錄 · 餘額減少時將自動累積並繪製每日柱狀圖", "暂无扣费记录 · 余额减少时将自动累计并绘制每日柱状图", "No spend yet · Bars appear once balance decreases"))
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.88)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(innerBlockFill)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.white.opacity(0.06), lineWidth: 0.6)
                            )
                        }
                    }

                    Divider().background(HUDTheme.subtleDivider)
                    cardFooter(
                        left: ds.spend7d > 0.001
                            ? L("近 7 日均消 \(Formatters.currency(ds.spend7d / 7.0, symbol: sym)) / 天", "近 7 日均消 \(Formatters.currency(ds.spend7d / 7.0, symbol: sym)) / 天", "7d Avg \(Formatters.currency(ds.spend7d / 7.0, symbol: sym))/d")
                            : L("本機自動記錄每日餘額變化", "本地自动记录每日余额变化", "Auto-tracks local balance deltas"),
                        right: deepSeekStatusText(ds, compact: false)
                    )
                } else {
                    Text(L("點左上角圖示或前往「偏好設定 → DeepSeek」貼上 DeepSeek API Key（儲存於 macOS 鑰匙圈），即可即時追蹤帳戶餘額、充值／贈送構成與近 30 天每日消費趨勢。", "点左上角图标或前往「偏好设置 → DeepSeek」粘贴 DeepSeek API Key（存储于 macOS 钥匙串），即可实时追踪账户余额、充值／赠送构成与近 30 天每日消费趋势。", "Click the top-left icon or open Settings → DeepSeek to store your API Key in macOS Keychain and track balance & 30-day spend."))
                        .font(.system(size: 11))
                        .foregroundColor(HUDTheme.textSecondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(innerBlockFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(cardPadding)
        }
    }

    // MARK: - 3.8 Grok Bot (純本機唯讀：每週共用額度、加贈餘額與近 7 天互動趨勢)

    private func usdCents(_ cents: Int) -> String {
        Formatters.currency(Double(cents) / 100.0, symbol: "$")
    }

    @ViewBuilder
    private var grokbotBody: some View {
        let g = state.grokBotSnapshot
        let brand = ProviderKind.grokbot.brandColor
        let creditAccent = Color(hex: 0x38BDF8)
        let vals7d = g.dailyActivity7d.map { Double($0.messageCount) }
        let labels7d = g.dailyActivity7d.map(\.shortLabel)

        switch instance.size {
        case .small:
            let smallBadge: String? = {
                guard g.isAvailable else { return nil }
                if g.wouldRefuseSend { return L("上限", "上限", "Limit") }
                if g.isDanger { return L("偏高", "偏高", "High") }
                return nil
            }()
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: "Grok Bot",
                    badge: smallBadge,
                    badgeColor: g.isDanger ? HUDTheme.dangerRed : brand
                )
                if g.isAvailable {
                    Spacer(minLength: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("每週限額 · \(g.planName)", "每周限额 · \(g.planName)", "Weekly · \(g.planName)"))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(Formatters.percent(g.percentUsed))
                                .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(g.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            Text(L("已用", "已用", "used"))
                                .font(.system(size: 9.5))
                                .foregroundColor(HUDTheme.textMuted)
                        }
                    }
                    Spacer(minLength: 6)
                    HUDQuotaBar(
                        percent: g.percentUsed,
                        brandColor: brand,
                        style: state.settings.quotaBarStyle,
                        segments: 14,
                        height: 6
                    )
                    Spacer(minLength: 6)
                    HStack {
                        if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents {
                            Text(L("加贈餘額", "赠送余额", "Bonus"))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text(usdCents(rem))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        } else if g.prepaidBalanceCents > 0 {
                            Text(L("預付餘額", "预付余额", "Prepaid"))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text(usdCents(g.prepaidBalanceCents))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        } else if g.totalAgentsCount > 0 {
                            Text(L("活躍 Bot", "活跃 Bot", "Active Bots"))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text("\(g.activeAgents7dCount) / \(g.totalAgentsCount)")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        } else {
                            Text(L("今日互動", "今日互动", "Today"))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text(L("\(g.todayMessages) 則", "\(g.todayMessages) 条", "\(g.todayMessages)"))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        }
                    }
                    .frame(height: 13)
                    Spacer(minLength: 3)
                    cardFooter(
                        left: g.nextResetAt != nil ? Formatters.shortReset(g.nextResetAt) : L("本機快取", "本地缓存", "Local"),
                        right: L("7d \(g.messages7d) 則", "7d \(g.messages7d) 条", "7d \(g.messages7d)")
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("尚無額度快取", "暂无额度缓存", "No Cache"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(g.statusNote ?? L("開啟一次 Grok Bot 即可自動讀取本機週額度", "打开一次 Grok Bot 即可自动读取本地周额度", "Launch Grok Bot once to populate local quota cache"))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .medium:
            let medBadge = g.isAvailable ? (g.wouldRefuseSend ? L("已達上限", "已达上限", "Limit Hit") : g.planName) : nil
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: "Grok Bot",
                    badge: medBadge,
                    badgeColor: g.isDanger ? HUDTheme.dangerRed : brand,
                    trailingText: headerTimeString(g.readAt),
                    showRefresh: true
                )
                if g.isAvailable {
                    Spacer(minLength: 8)
                    let liveEst = Formatters.estimateDepletion(usedPercent: g.percentUsed, windowMinutes: 10080, resetsAt: g.nextResetAt) ?? g.depletionEstimate
                    let weeklyWin = QuotaWindow(
                        label: L("每週限額", "每周限额", "Weekly Limit"),
                        usedPercent: g.percentUsed,
                        windowMinutes: 10080,
                        resetsAt: g.nextResetAt,
                        depletionEstimate: liveEst
                    )
                    quotaWindowRow(weeklyWin, brand: brand, compact: true)
                    Spacer(minLength: 9)
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents, let tot = g.trialCreditsTotalCents {
                                Text(L("加贈餘額 \(usdCents(rem)) / \(usdCents(tot))", "赠送余额 \(usdCents(rem)) / \(usdCents(tot))", "Bonus \(usdCents(rem)) / \(usdCents(tot))"))
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                Text(L("近 7 天 \(g.messages7d) 則 · \(g.activeAgents7dCount) 活躍 Bot", "近 7 天 \(g.messages7d) 条 · \(g.activeAgents7dCount) 活跃 Bot", "7d \(g.messages7d) msgs · \(g.activeAgents7dCount) active bots"))
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                                    .lineLimit(1)
                            } else if g.prepaidBalanceCents > 0 {
                                Text(L("預付餘額 \(usdCents(g.prepaidBalanceCents))", "预付余额 \(usdCents(g.prepaidBalanceCents))", "Prepaid \(usdCents(g.prepaidBalanceCents))"))
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                Text(L("近 7 天 \(g.messages7d) 則 · \(g.activeAgents7dCount) 活躍 Bot", "近 7 天 \(g.messages7d) 条 · \(g.activeAgents7dCount) 活跃 Bot", "7d \(g.messages7d) msgs · \(g.activeAgents7dCount) active bots"))
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                                    .lineLimit(1)
                            } else {
                                Text(L("近 7 天互動趨勢", "近 7 天互动趋势", "7d Activity Trend"))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                Text(L("今日 \(g.todayMessages) 則 · \(g.activeAgents7dCount) 活躍 Bot", "今日 \(g.todayMessages) 条 · \(g.activeAgents7dCount) 活跃 Bot", "Today \(g.todayMessages) · \(g.activeAgents7dCount) active bots"))
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        HUDMiniBarChart(values: vals7d, labels: labels7d, color: brand, height: 22, showLabels: false)
                            .frame(width: 124)
                    }
                    Spacer(minLength: 8)
                    let leftFoot = g.wouldRefuseSend
                        ? L("已達限額 · 暫停發送", "已达限额 · 暂停发送", "Limit hit · sending paused")
                        : (liveEst ?? L("純本機唯讀快取", "纯本地只读缓存", "Local cache (offline)"))
                    let rightFoot: String = {
                        if g.hasActiveTrialCredits, let exp = g.trialCreditsExpiresAt {
                            let md = Formatters.localizedMonthDay(exp)
                            return L("加贈 \(md) 到期", "赠送 \(md) 到期", "Bonus exp. \(md)")
                        }
                        return L("近 7 天 \(g.messages7d) 則", "近 7 天 \(g.messages7d) 条", "7d \(g.messages7d) msgs")
                    }()
                    cardFooter(left: leftFoot, right: rightFoot)
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("尚未偵測到 Grok Bot 額度快取", "尚未检测到 Grok Bot 额度缓存", "Grok Bot Cache Not Found"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(g.statusNote ?? L("請先開啟 Grok Bot 桌面版登入一次，小工具將自動純本機唯讀顯示每週共用額度。", "请先打开 Grok Bot 桌面版登录一次，小组件将自动纯本地只读显示每周共用额度。", "Launch and sign into Grok Bot once; this widget reads your local cache offline."))
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .large:
            let lgBadge = g.isAvailable ? (g.wouldRefuseSend ? L("已達上限", "已达上限", "Limit Hit") : g.planName) : nil
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: "Grok Bot",
                    badge: lgBadge,
                    badgeColor: g.isDanger ? HUDTheme.dangerRed : brand,
                    trailingText: headerTimeString(g.readAt),
                    showRefresh: true
                )

                if g.isAvailable {
                    let liveEst = Formatters.estimateDepletion(usedPercent: g.percentUsed, windowMinutes: 10080, resetsAt: g.nextResetAt) ?? g.depletionEstimate
                    let weeklyWin = QuotaWindow(
                        label: L("每週共用限額", "每周共用限额", "Weekly Shared Limit"),
                        usedPercent: g.percentUsed,
                        windowMinutes: 10080,
                        resetsAt: g.nextResetAt,
                        depletionEstimate: liveEst
                    )
                    quotaWindowRow(weeklyWin, brand: brand, compact: false)

                    HStack(spacing: 10) {
                        if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents {
                            statMiniBlock(label: L("加贈剩餘", "赠送剩余", "Bonus Left"), value: usdCents(rem))
                        } else if g.prepaidBalanceCents > 0 {
                            statMiniBlock(label: L("預付餘額", "预付余额", "Prepaid"), value: usdCents(g.prepaidBalanceCents))
                        } else {
                            statMiniBlock(label: L("今日互動", "今日互动", "Today"), value: L("\(g.todayMessages) 則", "\(g.todayMessages) 条", "\(g.todayMessages)"))
                        }
                        statMiniBlock(label: L("近 7 天互動", "近 7 天互动", "7d Msgs"), value: L("\(g.messages7d) 則", "\(g.messages7d) 条", "\(g.messages7d)"))
                        statMiniBlock(label: L("活躍 Bot", "活跃 Bot", "Active Bots"), value: "\(g.activeAgents7dCount) / \(g.totalAgentsCount)")
                    }

                    if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents, let tot = g.trialCreditsTotalCents {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                let expNote = g.trialCreditsExpiresAt.map {
                                    let md = Formatters.localizedMonthDay($0)
                                    return L(" · \(md) 到期", " · \(md) 到期", " · Exp. \(md)")
                                } ?? ""
                                Text("\(L("加贈試用額度", "赠送试用额度", "Bonus Credits"))\(expNote)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(HUDTheme.textSecondary)
                                Spacer()
                                Text("\(usdCents(rem)) / \(usdCents(tot))")
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundColor(HUDTheme.textPrimary)
                            }
                            HUDProgressBar(percent: g.trialRemainingRatioPercent, brandColor: creditAccent, height: 4.5, useDangerThreshold: false)
                        }
                    }

                    Divider().background(HUDTheme.subtleDivider)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("近 7 天每日互動趨勢", "近 7 天每日互动趋势", "Daily Activity (7d)"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text(L("今日 \(g.todayMessages) 則", "今日 \(g.todayMessages) 条", "Today \(g.todayMessages)"))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textMuted)
                        }
                        HUDMiniBarChart(values: vals7d, labels: labels7d, color: brand, height: 50, showLabels: true)
                    }

                    if !g.topAgents.isEmpty {
                        Divider().background(HUDTheme.subtleDivider)
                        VStack(alignment: .leading, spacing: 7) {
                            Text(L("活躍 Bot 排行（近 7 天）", "活跃 Bot 排行（近 7 天）", "Top Active Bots (7d)"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                            let maxCount = max(g.topAgents.first?.recentMessages7d ?? 1, 1)
                            ForEach(g.topAgents.prefix(4)) { bot in
                                let pct = Double(bot.recentMessages7d) / Double(maxCount) * 100.0
                                VStack(spacing: 3) {
                                    HStack {
                                        Text(bot.name)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(HUDTheme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(L("\(bot.recentMessages7d) 則", "\(bot.recentMessages7d) 条", "\(bot.recentMessages7d)"))
                                            .font(.system(size: 10.5).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                    HUDProgressBar(percent: pct, brandColor: brand, height: 4, useDangerThreshold: false)
                                }
                            }
                        }
                    }

                    Divider().background(HUDTheme.subtleDivider)
                    cardFooter(
                        left: L("Grok Bot 本機快取（免聯網）", "Grok Bot 本地缓存（免联网）", "Grok Bot Local Cache (Offline)"),
                        right: g.isCacheExpired ? L("等待 App 刷新", "等待 App 刷新", "Awaiting refresh") : L("共用 \(g.planName) 額度", "共用 \(g.planName) 额度", "Shared \(g.planName)")
                    )
                } else {
                    Text(g.statusNote ?? L("請先開啟 Grok Bot 桌面版登入一次，系統寫入本機週額度快取後即可零風險顯示每週共用額度、加贈餘額與互動趨勢。", "请先打开 Grok Bot 桌面版登录一次，系统写入本地周额度缓存后即可零风险显示每周共用额度、赠送余额与互动趋势。", "Launch Grok Bot and sign in once so its local weekly quota cache can be read offline."))
                        .font(.system(size: 11))
                        .foregroundColor(HUDTheme.textSecondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(innerBlockFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(cardPadding)
        }
    }

    // MARK: - 4. Traffic (流量使用：與 Token 總覽小號卡片四區基準線嚴格對齊)

    @ViewBuilder
    private var trafficBody: some View {
        let t = state.trafficSnapshot
        if t.isConfigured, t.updatedAt == nil, let error = t.errorMessage {
            VStack(alignment: .leading, spacing: 8) {
                cardHeader(title: t.linkName, showRefresh: true)
                Text(error).font(.caption).foregroundColor(HUDTheme.textSecondary)
            }
            .padding(cardPadding)
        } else {
            trafficCard(t)
        }
    }

    @ViewBuilder
    private func trafficCard(_ t: TrafficSnapshot) -> some View {
        let rawBadge = !t.packageStatusLabel.isEmpty ? t.packageStatusLabel : t.eSimStatusLabel
        let statusBadge = t.isStale ? L("上次紀錄", "上次记录", "Last reading") : L10n.localizedTrafficStatus(rawBadge)
        let esimStatus = L10n.localizedTrafficStatus(t.eSimStatusLabel)
        let pct = t.usedPercent
        let isDanger = (pct ?? 0) >= 85.0
        let brand = ProviderKind.traffic.brandColor

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: t.isConfigured ? t.linkName : L("流量使用", "流量使用", "Traffic"), badge: t.isConfigured ? statusBadge : nil)
                if t.isConfigured {
                    Spacer(minLength: 5)
                    let regionNote = t.details.first.map { " · \($0.region)" } ?? ""
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(L("已用流量", "已用流量", "Used"))\(regionNote)")
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                        Text(Formatters.dataGB(t.totalUsedGB))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            .minimumScaleFactor(0.75)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if let limit = t.totalLimitGB, limit > 0, let pct {
                        HUDQuotaBar(percent: pct, brandColor: brand, style: state.settings.quotaBarStyle, segments: 14, height: 6)
                        Spacer(minLength: 6)
                        HStack {
                            Text(L("共 \(Formatters.dataGB(limit))", "共 \(Formatters.dataGB(limit))", "of \(Formatters.dataGB(limit))"))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text(Formatters.percent(pct))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                        }
                        Spacer(minLength: 3)
                    } else {
                        HUDQuotaBar(percent: min(100, t.totalUsedGB * 2), brandColor: brand, style: state.settings.quotaBarStyle, segments: 14, height: 6)
                        Spacer(minLength: 6)
                    }
                    cardFooter(
                        left: t.remainingDays.map { L("剩餘 \($0) 天", "剩余 \($0) 天", "\($0)d left") } ?? (t.errorMessage ?? L("有效", "有效", "Active")),
                        right: esimStatus
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("尚未設定連結", "尚未设置链接", "No Link"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("點左上角圖示貼上流量查詢網址", "点左上角图标粘贴流量查询网址", "Click the top-left icon to paste your URL"))
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: t.isConfigured ? t.linkName : L("流量使用", "流量使用", "Traffic"),
                    badge: t.isConfigured ? statusBadge : nil,
                    trailingText: headerTimeString(t.updatedAt),
                    showRefresh: true
                )
                if t.isConfigured {
                    Spacer(minLength: 8)
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("已用流量", "已用流量", "Data Used"))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textMuted)
                            Text(Formatters.dataGB(t.totalUsedGB))
                                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            if let rem = t.remainingGB {
                                Text(L("剩餘 \(Formatters.dataGB(rem))", "剩余 \(Formatters.dataGB(rem))", "Left \(Formatters.dataGB(rem))"))
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                            } else {
                                Text("eSIM: \(esimStatus)")
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textSecondary)
                            }
                        }
                        .frame(width: 132, alignment: .leading)

                        VStack(alignment: .leading, spacing: 6) {
                            if let pct, let limit = t.totalLimitGB, limit > 0 {
                                HStack {
                                    Text(L("上限 \(Formatters.dataGB(limit))", "上限 \(Formatters.dataGB(limit))", "Cap \(Formatters.dataGB(limit))"))
                                        .font(.system(size: 10))
                                        .foregroundColor(HUDTheme.textSecondary)
                                    Spacer()
                                    Text(Formatters.percent(pct))
                                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                                        .foregroundColor(isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                                }
                                HUDQuotaBar(percent: pct, brandColor: brand, style: state.settings.quotaBarStyle, segments: 16, height: 6)
                            }
                            if let first = t.details.first {
                                HStack {
                                    Text(L("地區", "地区", "Region"))
                                        .font(.system(size: 10))
                                        .foregroundColor(HUDTheme.textMuted)
                                    Spacer()
                                    Text("\(first.region) · \(first.usageRaw)")
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundColor(HUDTheme.textPrimary)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    cardFooter(
                        left: t.delayClaim ?? (t.expirationTime.map { L("到期 \(Formatters.dateTimeFormatter.string(from: $0).prefix(10))", "到期 \(Formatters.dateTimeFormatter.string(from: $0).prefix(10))", "Exp \(Formatters.dateTimeFormatter.string(from: $0).prefix(10))") } ?? ""),
                        right: t.remainingDays.map { L("剩餘 \($0) 天", "剩余 \($0) 天", "\($0)d left") } ?? esimStatus
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("尚未設定流量查詢連結", "尚未设置流量查询链接", "Traffic Query Link Not Set"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("點左上角圖示或到「設定」貼上 BillionConnect / eSIM 查詢網址", "点左上角图标或到「设置」粘贴 BillionConnect / eSIM 查询网址", "Click the top-left icon or open Settings to paste your eSIM / BillionConnect URL."))
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: t.isConfigured ? t.linkName : L("流量使用", "流量使用", "Traffic"),
                    badge: t.isConfigured ? statusBadge : nil,
                    trailingText: headerTimeString(t.updatedAt),
                    showRefresh: true
                )

                if t.isConfigured {
                    HStack(spacing: 10) {
                        statMiniBlock(label: L("已用流量", "已用流量", "Data Used"), value: Formatters.dataGB(t.totalUsedGB))
                        statMiniBlock(label: L("eSIM 狀態", "eSIM 状态", "eSIM"), value: esimStatus)
                        statMiniBlock(label: L("剩餘效期", "剩余有效期", "Validity"), value: t.remainingDays.map { L("\($0) 天", "\($0) 天", "\($0)d") } ?? "—")
                    }

                    if let pct, let limit = t.totalLimitGB, limit > 0 {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(L("套餐上限 \(Formatters.dataGB(limit))", "套餐上限 \(Formatters.dataGB(limit))", "Plan Cap \(Formatters.dataGB(limit))"))
                                    .font(.system(size: 10.5))
                                    .foregroundColor(HUDTheme.textSecondary)
                                Spacer()
                                Text(Formatters.percent(pct))
                                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                                    .foregroundColor(isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            }
                            HUDQuotaBar(percent: pct, brandColor: brand, style: state.settings.quotaBarStyle, segments: 28, height: 7)
                        }
                    }

                    if !t.details.isEmpty {
                        Divider().background(HUDTheme.subtleDivider)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("用量明細", "用量明细", "Usage Breakdown"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                            if t.details.count > 1 {
                                let barVals = t.details.prefix(7).reversed().map { $0.usageGB }
                                let barLbls = t.details.prefix(7).reversed().map { String($0.dateLabel.suffix(5)) }
                                HUDMiniBarChart(values: barVals, labels: barLbls, color: brand, height: 48, showLabels: true)
                            }
                            ForEach(t.details.prefix(5)) { row in
                                HStack {
                                    Text(row.dateLabel)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundColor(HUDTheme.textMuted)
                                        .frame(width: 72, alignment: .leading)
                                    Text(row.region)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(HUDTheme.textPrimary)
                                    Spacer()
                                    Text(row.usageRaw)
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .foregroundColor(HUDTheme.textPrimary)
                                }
                            }
                        }
                    }

                    if let act = t.activationTime, let exp = t.expirationTime {
                        Divider().background(HUDTheme.subtleDivider)
                        cardFooter(
                            left: L("啟用 \(Formatters.dateTimeFormatter.string(from: act).prefix(10))", "启用 \(Formatters.dateTimeFormatter.string(from: act).prefix(10))", "Start \(Formatters.dateTimeFormatter.string(from: act).prefix(10))"),
                            right: L("到期 \(Formatters.dateTimeFormatter.string(from: exp).prefix(10))", "到期 \(Formatters.dateTimeFormatter.string(from: exp).prefix(10))", "Exp \(Formatters.dateTimeFormatter.string(from: exp).prefix(10))")
                        )
                    }
                } else {
                    Text(L("點左上角圖示或前往「設定 → 流量查詢連結」貼上網址，即可自動追蹤 eSIM／漫遊流量。", "点左上角图标或前往「设置 → 流量查询链接」粘贴网址，即可自动追踪 eSIM／漫游流量。", "Click the top-left icon or open Settings → Traffic to paste your eSIM / roaming usage URL."))
                        .font(.system(size: 11))
                        .foregroundColor(HUDTheme.textSecondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(innerBlockFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(cardPadding)
        }
    }

    // MARK: - 5. Token Overview (Token 用量總覽：與 eSIM 小號嚴格水平對齊＋統一多色分段格點)

    @ViewBuilder
    private var overviewBody: some View {
        let inc = state.settings.includeCacheReads
        let cutoff = SummaryTimeRange.days7.cutoff(at: state.usage.createdAt, calendar: state.usage.calendar)
        let provTotals = state.usage.week.providerTotals(includeCacheRead: inc)
        let grandTotal = provTotals.reduce(Int64(0)) { $0.addingTokens($1.1) }
        let stacked = state.usage.stackedSeries(state.usage.week, since: cutoff, until: state.usage.createdAt, includeCacheRead: inc)
        let topModels = state.usage.week.models(includeCacheRead: inc)
        let sessCount = state.usage.week.sessionCount(for: nil)

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: L("Token 總覽", "Token 总览", "Overview"))
                Spacer(minLength: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("近 7 天合計 · \(sessCount) 會話", "近 7 天合计 · \(sessCount) 会话", "7d Total · \(sessCount) chats"))
                        .font(.system(size: 10))
                        .foregroundColor(HUDTheme.textMuted)
                        .lineLimit(1)
                    Text(Formatters.tokens(grandTotal))
                        .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundColor(HUDTheme.textPrimary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if state.settings.quotaBarStyle == .segmented {
                    HUDMultiSegmentedBar(
                        segments: provTotals.map { ($0.0.brandColor, Double($0.1)) },
                        totalCells: 14,
                        height: 6
                    )
                } else {
                    HUDStackedRatioBar(
                        segments: provTotals.map { ($0.0.brandColor, Double($0.1)) },
                        height: 6
                    )
                }
                Spacer(minLength: 6)
                let pctOf: (Int64) -> String = { v in
                    guard grandTotal > 0 else { return "0%" }
                    return "\(Int(round(Double(v) / Double(grandTotal) * 100.0)))%"
                }
                let agVal = provTotals.first(where: { $0.0 == .antigravity })?.1 ?? 0
                let clVal = provTotals.first(where: { $0.0 == .claude })?.1 ?? 0
                let cxVal = provTotals.first(where: { $0.0 == .codex })?.1 ?? 0

                HStack(spacing: 3) {
                    Circle().fill(ProviderKind.claude.brandColor).frame(width: 5, height: 5)
                    Text("Claude \(pctOf(clVal))")
                        .font(.system(size: 9.2).monospacedDigit())
                        .foregroundColor(HUDTheme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 2)
                    Circle().fill(ProviderKind.codex.brandColor).frame(width: 5, height: 5)
                    Text("Codex \(pctOf(cxVal))")
                        .font(.system(size: 9.2).monospacedDigit())
                        .foregroundColor(HUDTheme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(height: 13)
                Spacer(minLength: 3)
                HStack(spacing: 3) {
                    Circle().fill(ProviderKind.antigravity.brandColor).frame(width: 5, height: 5)
                    Text("\(ProviderKind.antigravity.shortName) \(pctOf(agVal))")
                        .font(.system(size: 9.2).monospacedDigit())
                        .foregroundColor(HUDTheme.textMuted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 2)
                    if let deepSeekTokens = provTotals.first(where: { $0.0 == .deepseek })?.1, deepSeekTokens > 0 {
                        Circle().fill(ProviderKind.deepseek.brandColor).frame(width: 5, height: 5)
                        Text("DS \(pctOf(deepSeekTokens))")
                            .font(.system(size: 9.2).monospacedDigit())
                            .foregroundColor(HUDTheme.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text(L("日均 \(Formatters.tokens(grandTotal / 7))", "日均 \(Formatters.tokens(grandTotal / 7))", "Avg \(Formatters.tokens(grandTotal / 7))"))
                            .font(.system(size: 9.2, weight: .medium).monospacedDigit())
                            .foregroundColor(HUDTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .frame(height: 13)
            }
            .padding(cardPadding)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: L("Token 用量", "Token 用量", "Token Usage"), badge: L("近 7 天", "近 7 天", "7d"), trailingText: headerTimeString(state.lastRefreshAt), showRefresh: true)
                Spacer(minLength: 7)
                HStack(alignment: .center, spacing: 14) {
                    HUDDonutRingChart(
                        segments: topModels.prefix(5).enumerated().map { idx, m in
                            let alpha = max(0.55, 1.0 - Double(idx) * 0.10)
                            return (m.provider.brandColor.opacity(alpha), Double(m.tokens(includeCacheRead: inc)))
                        },
                        centerTitle: Formatters.tokens(grandTotal),
                        centerSubtitle: L("近 7 天", "近 7 天", "7 Days"),
                        diameter: 72,
                        lineWidth: 8.5
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(topModels.prefix(4)) { m in
                            let val = m.tokens(includeCacheRead: inc)
                            HStack(spacing: 5) {
                                Circle().fill(m.provider.brandColor).frame(width: 5.5, height: 5.5)
                                Text(m.model)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(HUDTheme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(Formatters.tokens(val))
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                            }
                        }
                        if topModels.isEmpty {
                            Text(L("尚無近 7 天紀錄", "暂无近 7 天记录", "No records in last 7d"))
                                .font(.system(size: 10.5))
                                .foregroundColor(HUDTheme.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 7)
                cardFooter(
                    left: L("合計 \(Formatters.tokens(grandTotal)) · 日均 \(Formatters.tokens(grandTotal / 7))", "合计 \(Formatters.tokens(grandTotal)) · 日均 \(Formatters.tokens(grandTotal / 7))", "Total \(Formatters.tokens(grandTotal)) · Avg \(Formatters.tokens(grandTotal / 7))/d"),
                    right: L("\(sessCount) 個會話", "\(sessCount) 个会话", "\(sessCount) chats")
                )
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(title: L("Token 用量總覽", "Token 用量总览", "Token Overview"), badge: L("近 7 天", "近 7 天", "7d"), trailingText: headerTimeString(state.lastRefreshAt), showRefresh: true)

                HStack(spacing: 10) {
                    statMiniBlock(label: L("總 Token", "总 Token", "Total Tokens"), value: Formatters.tokens(grandTotal))
                    statMiniBlock(label: L("總會話", "总会话", "Sessions"), value: "\(sessCount)")
                    statMiniBlock(label: L("日均", "日均", "Daily Avg"), value: Formatters.tokens(grandTotal / 7))
                }

                VStack(alignment: .leading, spacing: 6) {
                    HUDStackedMiniBarChart(series: stacked, height: 64, showLabels: true)
                    HUDStackedRatioBar(segments: provTotals.map { ($0.0.brandColor, Double($0.1)) }, height: 6)
                    HStack(spacing: 8) {
                        ForEach(provTotals, id: \.0) { prov, val in
                            let pct = grandTotal > 0 ? Double(val) / Double(grandTotal) * 100.0 : 0
                            let labelName = (prov == .deepseek && provTotals.count >= 4) ? "DS" : prov.shortName
                            HStack(spacing: 3.5) {
                                Circle().fill(prov.brandColor).frame(width: 5.5, height: 5.5)
                                Text("\(labelName) \(Formatters.percent(pct))")
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                if !topModels.isEmpty {
                    Divider().background(HUDTheme.subtleDivider)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(L("模型占比排行", "模型占比排行", "Top Models by Share"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(HUDTheme.textSecondary)
                        ForEach(topModels.prefix(4)) { m in
                            let val = m.tokens(includeCacheRead: inc)
                            let pct = grandTotal > 0 ? Double(val) / Double(grandTotal) * 100.0 : 0
                            VStack(spacing: 3) {
                                HStack(spacing: 5) {
                                    Circle().fill(m.provider.brandColor).frame(width: 5, height: 5)
                                    Text(m.model)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(HUDTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(Formatters.tokens(val)) · \(Formatters.percent(pct))")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundColor(HUDTheme.textSecondary)
                                }
                                HUDProgressBar(percent: pct, brandColor: m.provider.brandColor, height: 4, useDangerThreshold: false)
                            }
                        }
                    }
                }
            }
            .padding(cardPadding)
        }
    }

    // MARK: - Subcomponents

    private func quotaWindowRow(_ win: QuotaWindow, brand: Color, compact: Bool) -> some View {
        let oldDesktop = instance.provider == .claude && state.claudeDesktopOutdated
        let expired = win.isExpired() || oldDesktop
        return VStack(alignment: .leading, spacing: compact ? 4.5 : 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(L10n.localizedWindowLabel(win.label))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(expired ? HUDTheme.textSecondary : HUDTheme.textPrimary)
                    .lineLimit(1)
                let resetStr = oldDesktop
                    ? L("上次 ", "上次 ", "Previous ") + Formatters.percent(win.usedPercent)
                    : Formatters.quotaResetPhrase(win.resetsAt)
                let secondaryHint = !resetStr.isEmpty ? resetStr : (win.usedPercent < 0.05 ? L("未計時", "未计时", "Idle") : "")
                if !secondaryHint.isEmpty {
                    Text(secondaryHint)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundColor(expired ? Color(hex: 0xF59E0B) : HUDTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(instance.provider == .claude && expired ? "—" : Formatters.percent(win.usedPercent))
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundColor(expired ? HUDTheme.textMuted : (win.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary))
            }
            HUDQuotaBar(
                percent: instance.provider == .claude && expired ? 0 : win.usedPercent,
                brandColor: expired ? HUDTheme.textMuted : brand,
                style: state.settings.quotaBarStyle,
                segments: 28,
                height: compact ? 6.5 : 7.5
            )
            .opacity(expired ? 0.55 : 1.0)
            if !compact, !expired, let est = L10n.localizedDepletion(win) {
                Text(est)
                    .font(.system(size: 9.5))
                    .foregroundColor(HUDTheme.textSecondary)
            }
        }
    }

    // MARK: - 2B. Claude Ready (Local Network Safety Guard)

    @ViewBuilder
    private var claudeReadyBody: some View {
        let cr = state.claudeReadySnapshot
        let accent = cr.grade.tintColor

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: "Claude",
                    badge: cr.isChecking ? L("檢測中", "检测中", "Scan") : cr.grade.badgeLabel,
                    badgeColor: accent
                )
                if cr.isAvailable {
                    Spacer(minLength: 6)
                    Text(L("環境安全評分", "环境安全评分", "Safety Score"))
                        .font(.system(size: 10))
                        .foregroundColor(HUDTheme.textSecondary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(cr.score)")
                            .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(cr.grade == .ready ? HUDTheme.textPrimary : accent)
                        Text("/100")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundColor(HUDTheme.textMuted)
                    }
                    .padding(.top, 1)
                    .padding(.bottom, 5)

                    claudeReadyHealthBar(score: cr.score, color: accent, segments: 12, height: 6)

                    Spacer(minLength: 6)

                    HStack(spacing: 4) {
                        Text("\(cr.countryCode) · \(cr.ipCategory.shortLabel)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(HUDTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 2)
                        if let ms = cr.claudeLatencyMs {
                            Text("\(ms)ms")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        }
                    }

                    Spacer(minLength: 6)
                    let leftFoot = cr.colo.isEmpty ? cr.maskedEgressIP : "CF \(cr.colo)"
                    let rightFoot: String = {
                        if cr.grade == .blocked {
                            return cr.cfChallenged ? L("命中驗證盾", "命中验证盾", "CF Shield") : L("受限地區", "受限地区", "Blocked")
                        }
                        return cr.driftDetected ? L("出口漂移", "出口漂移", "Drifted") : L("出口穩定", "出口稳定", "Stable")
                    }()
                    cardFooter(left: leftFoot, right: rightFoot)
                } else if cr.hasFailedCheck {
                    Spacer(minLength: 6)
                    Text(cr.isChecking ? L("重試中…", "重试中…", "Retrying…") : L("檢測失敗", "检测失败", "Check Failed"))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(HUDTheme.dangerRed)
                    Text(cr.errorMessage ?? L("無法連線至 claude.ai", "无法连接至 claude.ai", "Unable to reach claude.ai"))
                        .font(.system(size: 9.5))
                        .foregroundColor(HUDTheme.textSecondary)
                        .lineLimit(2)
                        .padding(.top, 2)
                    Spacer(minLength: 6)
                    if !isPreview {
                        HStack {
                            Button(L("重試", "重试", "Retry")) {
                                Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(HUDTheme.dangerRed)
                            .controlSize(.mini)
                            Spacer()
                            Text(headerTimeString(cr.checkedAt))
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textMuted)
                        }
                    } else {
                        cardFooter(left: L("連線逾時", "连接超时", "Timeout"), right: headerTimeString(cr.checkedAt))
                    }
                } else {
                    Spacer(minLength: 8)
                    Text(cr.isChecking ? L("檢測中…", "检测中…", "Checking…") : L("尚未檢測", "尚未检测", "Not Checked"))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(HUDTheme.textPrimary)
                    Text(L("本機標準協議檢測 Claude 安全環境", "本地标准协议检测 Claude 安全环境", "Local standard probes for Claude safety"))
                        .font(.system(size: 9.5))
                        .foregroundColor(HUDTheme.textMuted)
                        .padding(.top, 3)
                    Spacer(minLength: 8)
                    if !isPreview {
                        Button(L("立即檢測", "立即检测", "Run Check")) {
                            Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.claudeReady.brandColor)
                        .controlSize(.mini)
                    } else {
                        cardFooter(left: L("本機檢測", "本地检测", "Local"), right: "—")
                    }
                }
            }
            .padding(14)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: "Claude Ready",
                    badge: cr.isChecking ? L("檢測中", "检测中", "Scanning") : cr.grade.badgeLabel,
                    badgeColor: accent,
                    trailingText: headerTimeString(cr.checkedAt),
                    showRefresh: true
                )
                if cr.isAvailable {
                    Spacer(minLength: 8)
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(cr.score)")
                                    .font(.system(size: 27, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(cr.grade == .ready ? HUDTheme.textPrimary : accent)
                                Text("/100")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                            }
                            Text("\(cr.countryCode) · \(cr.ipCategory.shortLabel)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(HUDTheme.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            HStack(spacing: 4) {
                                if !cr.colo.isEmpty {
                                    Text("CF \(cr.colo)")
                                }
                                if let ms = cr.claudeLatencyMs {
                                    Text("· \(ms)ms")
                                }
                            }
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                        }
                        .frame(width: 108, alignment: .leading)

                        // 2×3 核心檢項狀態膠囊網格
                        let gridCols = [
                            GridItem(.flexible(), spacing: 5),
                            GridItem(.flexible(), spacing: 5)
                        ]
                        LazyVGrid(columns: gridCols, spacing: 5) {
                            ForEach(cr.coreChecks6) { item in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(item.status.tintColor)
                                        .frame(width: 6, height: 6)
                                    Text(item.shortTitle)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundColor(item.status == .fail ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                                .background(innerBlockFill)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(
                                            item.status == .fail
                                                ? HUDTheme.dangerRed.opacity(0.4)
                                                : (item.status == .warn ? Color(hex: 0xF59E0B).opacity(0.35) : Color.white.opacity(0.06)),
                                            lineWidth: 0.6
                                        )
                                )
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    let leftFoot = "\(cr.maskedEgressIP) · \(cr.compactOrgLine)"
                    let rightFoot: String = {
                        if cr.anthropicStatusIndicator == "none" {
                            return L("官方正常", "官方正常", "Anthropic OK")
                        }
                        return cr.grade.fullLabel
                    }()
                    cardFooter(left: leftFoot, right: rightFoot)
                } else if cr.hasFailedCheck {
                    Spacer(minLength: 8)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cr.isChecking ? L("正在重試檢測…", "正在重试检测…", "Retrying Check…") : L("Claude Ready 檢測失敗", "Claude Ready 检测失败", "Claude Ready Check Failed"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(HUDTheme.dangerRed)
                            Text(cr.errorMessage ?? L("無法連線至 claude.ai 或請求逾時，請檢查網路與代理設定後重試。", "无法连接至 claude.ai 或请求超时，请检查网络与代理设置后重试。", "Unable to reach claude.ai or timed out. Check network/proxy and retry."))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if !isPreview {
                            Button(L("重試", "重试", "Retry")) {
                                Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(HUDTheme.dangerRed)
                            .controlSize(.small)
                            .disabled(cr.isChecking)
                        }
                    }
                    Spacer(minLength: 8)
                    cardFooter(left: L("最後嘗試：\(Formatters.relativeTime(cr.checkedAt))", "最后尝试：\(Formatters.relativeTime(cr.checkedAt))", "Last try: \(Formatters.relativeTime(cr.checkedAt))"), right: L("請檢查網路", "请检查网络", "Check Network"))
                } else {
                    Spacer(minLength: 8)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cr.isChecking ? L("正在進行 Claude 安全環境體檢…", "正在进行 Claude 安全环境体检…", "Running Claude Ready Check…") : L("點擊開始 Claude 網路安全體檢", "点击开始 Claude 网络安全体检", "Ready to Check Claude Network Safety"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(HUDTheme.textPrimary)
                            Text(L("直測 claude.ai 出口地區、CF 驗證盾、分流一致性、標準 DNS 歸屬與本機 IPv6/DNS 防洩漏。", "直测 claude.ai 出口地区、CF 验证盾、分流一致性、标准 DNS 归属与本机 IPv6/DNS 防泄露。", "Probes claude.ai egress, CF shield, split routing, DNS ASN/DNSBL & local IPv6/DNS."))
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                        Spacer(minLength: 4)
                        if !isPreview {
                            Button(L("立即檢測", "立即检测", "Check")) {
                                Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ProviderKind.claudeReady.brandColor)
                            .controlSize(.small)
                            .disabled(cr.isChecking)
                        }
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(14)

        case .large:
            VStack(alignment: .leading, spacing: 10) {
                cardHeader(
                    title: "Claude Ready",
                    badge: cr.isChecking ? L("檢測中", "检测中", "Scanning") : cr.grade.badgeLabel,
                    badgeColor: accent,
                    trailingText: headerTimeString(cr.checkedAt),
                    showRefresh: true
                )

                if cr.isAvailable {
                    // Hero 評分列
                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cr.grade.fullLabel)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(accent)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("\(cr.score)")
                                    .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(cr.grade == .ready ? HUDTheme.textPrimary : accent)
                                Text("/ 100")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(cr.maskedEgressIP)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(HUDTheme.textPrimary)
                            Text(cr.compactOrgLine)
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    claudeReadyHealthBar(score: cr.score, color: accent, segments: 28, height: 7)

                    // 三聯摘要卡
                    HStack(spacing: 8) {
                        statMiniBlock(
                            label: L("出口地區", "出口地区", "Egress"),
                            value: cr.colo.isEmpty ? cr.countryCode : "\(cr.countryCode) · \(cr.colo)"
                        )
                        statMiniBlock(
                            label: L("網路屬性", "网络属性", "IP Type"),
                            value: cr.ipCategory.shortLabel
                        )
                        statMiniBlock(
                            label: L("連線延遲", "连接延迟", "Latency"),
                            value: cr.claudeLatencyMs.map { "\($0)ms" } ?? "—"
                        )
                    }

                    Divider().background(HUDTheme.subtleDivider)

                    // 全項體檢清單
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(cr.checks) { item in
                            HStack(spacing: 7) {
                                Image(systemName: item.status.sfSymbol)
                                    .font(.system(size: 11))
                                    .foregroundColor(item.status.tintColor)
                                    .frame(width: 14)
                                Text(item.shortTitle)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(HUDTheme.textPrimary)
                                    .frame(width: 68, alignment: .leading)
                                    .lineLimit(1)
                                Text(item.localizedSummary)
                                    .font(.system(size: 10))
                                    .foregroundColor(item.status == .fail ? HUDTheme.dangerRed : HUDTheme.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 0)
                            }
                        }
                    }

                    let leftFoot = cr.isBaselinePinned
                        ? L("已鎖定安全基準（\(cr.baselineEgress?.countryCode ?? cr.countryCode)）", "已锁定安全基准（\(cr.baselineEgress?.countryCode ?? cr.countryCode)）", "Baseline pinned (\(cr.baselineEgress?.countryCode ?? cr.countryCode))")
                        : L("本地標準協議檢測", "本地标准协议检测", "Local Standard Probes")
                    cardFooter(left: leftFoot, right: cr.proxySummary.isEmpty ? "Direct" : cr.proxySummary)
                } else if cr.hasFailedCheck {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.octagon.fill")
                                .foregroundColor(HUDTheme.dangerRed)
                            Text(L("網路環境檢測失敗", "网络环境检测失败", "Network Safety Check Failed"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(HUDTheme.dangerRed)
                        }
                        Text(cr.errorMessage ?? L("無法連線至 claude.ai 或請求逾時，請確認代理節點與網路連線狀態後重試。", "无法连接至 claude.ai 或请求超时，请确认代理节点与网络连接状态后重试。", "Unable to reach claude.ai or timed out. Verify your proxy/network and retry."))
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                        if !isPreview {
                            Button(cr.isChecking ? L("重試中…", "重试中…", "Retrying…") : L("立即重試檢測", "立即重试检测", "Retry Check")) {
                                Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(HUDTheme.dangerRed)
                            .controlSize(.small)
                            .disabled(cr.isChecking)
                        }
                    }
                    .padding(.vertical, 6)
                    cardFooter(left: L("最後嘗試：\(Formatters.relativeTime(cr.checkedAt))", "最后尝试：\(Formatters.relativeTime(cr.checkedAt))", "Last try: \(Formatters.relativeTime(cr.checkedAt))"), right: cr.proxySummary.isEmpty ? "Direct" : cr.proxySummary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("尚未執行網路環境體檢", "尚未执行网络环境体检", "No Safety Check Run Yet"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("不依賴第三方檢測站：透過 claude.ai 直測、標準 DNS ASN/DNSBL 與本機系統診斷評估 Claude 帳號執行安全性。", "不依赖第三方检测站：通过 claude.ai 直测、标准 DNS ASN/DNSBL 与本地系统诊断评估 Claude 账号运行安全性。", "Zero third-party websites: evaluates Claude safety via claude.ai probes, standard DNS ASN/DNSBL & local macOS checks."))
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                        if !isPreview {
                            Button(L("立即開始體檢", "立即开始体检", "Run Safety Check")) {
                                Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ProviderKind.claudeReady.brandColor)
                            .controlSize(.small)
                            .disabled(cr.isChecking)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .padding(14)
        }
    }

    private func claudeReadyHealthBar(score: Int, color: Color, segments: Int, height: CGFloat) -> some View {
        let clamped = max(0.0, min(1.0, Double(score) / 100.0))
        return Group {
            if state.settings.quotaBarStyle == .continuous {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(color)
                            .frame(width: max(clamped > 0 ? height : 0, geo.size.width * clamped))
                    }
                }
                .frame(height: height)
            } else {
                let filled = Int(round(clamped * Double(segments)))
                HStack(spacing: 2.5) {
                    ForEach(0..<segments, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
                            .fill(idx < filled ? color : Color.white.opacity(0.09))
                            .frame(height: height)
                    }
                }
            }
        }
    }

    private func statMiniBlock(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundColor(HUDTheme.textMuted)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundColor(HUDTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(innerBlockFill)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 0.6)
        )
    }
}
