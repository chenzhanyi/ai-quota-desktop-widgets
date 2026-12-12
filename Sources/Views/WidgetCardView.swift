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
                .help(instance.provider == .overview ? "開啟用量匯總視窗" : "檢視詳細資訊")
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
                    Button(action: { Task { await state.refreshAll() } }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(HUDTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("立即重新整理")
                }
            }
        }
        .frame(height: 20)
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
        let pts = state.dailyPoints(for: .antigravity, days: 7)
        let inc = state.settings.includeCacheReads
        let tok7d = state.totalTokens(for: .antigravity, days: 7, includeCacheRead: inc)
        let tokToday = state.todayTokens(for: .antigravity, includeCacheRead: inc)
        let sessCount = state.recentSessionCount(for: .antigravity, days: 7)
        let vals = pts.map { Double($0.tokens(includeCacheRead: inc)) }
        let labels = pts.map { String(Formatters.shortDateFormatter.string(from: $0.date).suffix(2)) }
        let models = state.modelBreakdown(for: .antigravity, since: SummaryTimeRange.days7.cutoffDate, includeCacheRead: inc)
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
                                Text(item.windowKind == "weekly" ? "週" : "5h")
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
                    cardFooter(left: "今日 \(Formatters.tokens(tokToday))", right: "7d \(Formatters.tokens(tok7d))")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("近 7 天 Token")
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                        Text(Formatters.tokens(tok7d))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(HUDTheme.textPrimary)
                    }
                    Spacer(minLength: 6)
                    HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 26)
                    Spacer(minLength: 6)
                    cardFooter(left: "今日 \(Formatters.tokens(tokToday))", right: "\(sessCount) 會話")
                }
            }
            .padding(cardPadding)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: "Antigravity",
                    badge: hasQuotas ? "剩餘額度" : "本機",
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
                        left: "近 7 天 \(Formatters.tokens(tok7d)) · 今日 \(Formatters.tokens(tokToday))",
                        right: "\(sessCount) 會話"
                    )
                } else {
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("近 7 天 Token")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textMuted)
                            Text(Formatters.tokens(tok7d))
                                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                            Text("今日 \(Formatters.tokens(tokToday))")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                        .frame(width: 118, alignment: .leading)

                        HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 52, showLabels: true)
                    }
                    Spacer(minLength: 8)
                    let topName = models.first?.model ?? "—"
                    cardFooter(left: "主力 \(topName)", right: "\(sessCount) 會話")
                }
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: "Antigravity",
                    badge: hasQuotas ? "剩餘額度" : "本機統計",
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
                             ? (agQuota.statusMessage ?? "於設定開啟官方額度授權即可顯示四項剩餘限額")
                             : "點左上角圖示安裝官方 agy CLI，即可顯示 Gemini / Claude・GPT 四項剩餘額度")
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
                    statMiniBlock(label: "近 7 天 Token", value: Formatters.tokens(tok7d))
                    statMiniBlock(label: "今日 Token", value: Formatters.tokens(tokToday))
                    statMiniBlock(label: "活躍會話", value: "\(sessCount)")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("每日 Token 趨勢")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(HUDTheme.textSecondary)
                    HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 54, showLabels: true)
                }

                if !models.isEmpty {
                    Divider().background(HUDTheme.subtleDivider)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("模型分布（近 7 天）")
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
            if delta <= 0 { return "即將重置" }
            let hours = Int(delta / 3600)
            if hours < 24 {
                let mins = max(1, Int(delta / 60))
                return hours >= 1 ? "\(hours)h \(mins % 60)m" : "\(mins)m"
            } else {
                return Formatters.monthDayChineseFormatter.string(from: reset)
            }
        }
        if let hint = item.resetHint, !hint.isEmpty {
            return hint
        }
        return item.remainingPercent >= 99.5 ? "未消耗" : ""
    }

    private func antigravityCompactQuotaCell(prefix: String, item: AntigravityQuotaItem, brand: Color) -> some View {
        let shortWin = item.windowKind == "weekly" ? "週" : "5h"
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
        let resetStr = item.resetsAt.map { Formatters.quotaResetPhrase($0) } ?? (item.resetHint ?? (item.remainingPercent >= 99.5 ? "未消耗" : ""))
        return VStack(alignment: .leading, spacing: 4.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(item.group) · \(item.label)")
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

    @ViewBuilder
    private var claudeBody: some View {
        let quota = state.claudeQuota
        let badge = isClaudePaused ? "已暫停" : quota.planLabel
        let badgeCol = isClaudePaused ? HUDTheme.textSecondary : ProviderKind.claude.brandColor
        aiQuotaProviderBody(
            kind: .claude,
            title: "Claude",
            quota: quota,
            badge: badge,
            badgeColor: badgeCol,
            pausedMessage: isClaudePaused ? "Claude 桌面版已關閉，暫停更新" : nil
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
        let inc = state.settings.includeCacheReads
        let pts = state.dailyPoints(for: kind, days: 7)
        let tok7d = state.totalTokens(for: kind, days: 7, includeCacheRead: inc)
        let tokToday = state.todayTokens(for: kind, includeCacheRead: inc)
        let vals = pts.map { Double($0.tokens(includeCacheRead: inc)) }
        let labels = pts.map { String(Formatters.shortDateFormatter.string(from: $0.date).suffix(2)) }

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: title, badge: badge, badgeColor: badgeColor)
                if let first = quota.windows.first {
                    Spacer(minLength: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(first.label)
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(Formatters.percent(first.usedPercent))
                                .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(first.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            Text("已用")
                                .font(.system(size: 9.5))
                                .foregroundColor(HUDTheme.textMuted)
                        }
                    }
                    Spacer(minLength: 6)
                    HUDQuotaBar(percent: first.usedPercent, brandColor: brand, style: state.settings.quotaBarStyle, segments: 14, height: 6)
                    Spacer(minLength: 6)
                    if let second = quota.windows.dropFirst().first {
                        HStack {
                            Text(second.label)
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                            Spacer()
                            Text(Formatters.percent(second.usedPercent))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(second.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                        }
                        .frame(height: 13)
                        Spacer(minLength: 3)
                    }
                    cardFooter(
                        left: pausedMessage != nil ? "已凍結" : (first.resetsAt != nil ? Formatters.shortReset(first.resetsAt) : "今日 \(Formatters.tokens(tokToday))"),
                        right: "7d \(Formatters.tokens(tok7d))"
                    )
                } else {
                    Spacer(minLength: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("近 7 天 Token")
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                        Text(Formatters.tokens(tok7d))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(HUDTheme.textPrimary)
                    }
                    Spacer(minLength: 6)
                    HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 26)
                    Spacer(minLength: 6)
                    cardFooter(left: pausedMessage ?? "今日 \(Formatters.tokens(tokToday))", right: "\(state.recentSessionCount(for: kind, days: 7)) 會話")
                }
            }
            .padding(cardPadding)

        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(
                    title: title,
                    badge: badge,
                    badgeColor: badgeColor,
                    trailingText: pausedMessage != nil ? "已暫停" : headerTimeString(quota.updatedAt),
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
                    let leftFoot = pausedMessage
                        ?? quota.windows.first?.depletionEstimate
                        ?? (quota.isStale ? (quota.staleReason ?? "本機上次紀錄") : "今日 \(Formatters.tokens(tokToday))")
                    cardFooter(left: leftFoot, right: "近 7 天 \(Formatters.tokens(tok7d))")
                } else if let only = quota.windows.first {
                    // 單一限額（如 Codex 僅回傳每週限額）：維持與雙列中號卡片完全一致的三段式結構（Header -> 中段兩列 -> 統一底欄 cardFooter）
                    Spacer(minLength: 8)
                    quotaWindowRow(only, brand: brand, compact: true)
                    Spacer(minLength: 9)
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("近 7 天 Token 趨勢")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                            Text("今日 \(Formatters.tokens(tokToday)) · \(state.recentSessionCount(for: kind, days: 7)) 會話")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 22, showLabels: false)
                            .frame(width: 124)
                    }
                    Spacer(minLength: 8)
                    let leftFoot = pausedMessage
                        ?? only.depletionEstimate
                        ?? (quota.isStale ? (quota.staleReason ?? "本機上次紀錄") : "今日 \(Formatters.tokens(tokToday))")
                    cardFooter(left: leftFoot, right: "近 7 天 \(Formatters.tokens(tok7d))")
                } else {
                    Spacer(minLength: 8)
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("近 7 天 Token")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textMuted)
                            Text(Formatters.tokens(tok7d))
                                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                            Text("今日 \(Formatters.tokens(tokToday))")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                        .frame(width: 132, alignment: .leading)
                        HUDMiniBarChart(values: vals, labels: labels, color: brand, height: 52, showLabels: true)
                    }
                    Spacer(minLength: 8)
                    let hint = pausedMessage ?? (state.settings.allowOfficialQuotaFetch ? (quota.staleReason ?? "尚無額度資料") : "於設定開啟官方額度可顯示 5h／週限額")
                    cardFooter(left: hint, right: "\(state.recentSessionCount(for: kind, days: 7)) 會話")
                }
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: title,
                    badge: badge,
                    badgeColor: badgeColor,
                    trailingText: pausedMessage != nil ? "已凍結" : headerTimeString(quota.updatedAt),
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
                    VStack(spacing: 9) {
                        ForEach(quota.windows.prefix(4)) { win in
                            quotaWindowRow(win, brand: brand, compact: false)
                        }
                    }
                } else {
                    Text(state.settings.allowOfficialQuotaFetch ? (quota.staleReason ?? "尚無官方額度資料") : "官方額度查詢尚未開啟，僅統計本機 Token（可於設定開啟）")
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
                        Text("近 7 天 Token")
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
        if abs(amount.rounded() - amount) < 0.01 {
            return "\(symbol)\(Int(amount.rounded()))"
        }
        return Formatters.currency(amount, symbol: symbol)
    }

    private func deepSeekStatusText(_ ds: DeepSeekSnapshot, compact: Bool) -> String {
        if let err = ds.errorMessage, !err.isEmpty {
            return compact ? "連線異常" : err
        }
        if !ds.isAvailable || ds.totalBalance <= 0.001 {
            return compact ? "請充值" : "已耗盡 · 請充值"
        }
        if ds.isDanger {
            if let days = ds.estimatedDaysLeft {
                return compact ? "約 \(days) 天" : "偏低 · 約可用 \(days) 天"
            }
            return compact ? "建議充值" : "餘額偏低 · 建議充值"
        }
        if let days = ds.estimatedDaysLeft {
            return compact ? "約 \(days) 天" : "預估可用 \(days) 天"
        }
        return compact ? "餘額正常" : "餘額充足"
    }

    @ViewBuilder
    private var deepseekBody: some View {
        let ds = state.deepSeekSnapshot
        let sym = ds.currencySymbol
        let brand = ProviderKind.deepseek.brandColor
        let grantedAccent = Color(hex: 0x38BDF8)
        let hasRecordedSpend = ds.spend30d > 0.001 || ds.dailySpends30d.contains(where: { $0.spend > 0.001 })
        let thresholdStr = cleanThresholdString(ds.lowBalanceThreshold, symbol: sym)

        // 小號卡片使用精簡 2~3 字徽章，確保「DeepSeek」完整顯示絕不截斷為 Deep...
        let smallBadgeText: String? = {
            guard ds.isConfigured else { return nil }
            if !ds.isAvailable || ds.totalBalance <= 0.001 { return "耗盡" }
            if ds.isDanger { return "偏低" }
            return ds.currency.uppercased()
        }()
        let fullBadgeText: String? = {
            guard ds.isConfigured else { return nil }
            if !ds.isAvailable || ds.totalBalance <= 0.001 { return "已耗盡" }
            if ds.isDanger { return "餘額偏低" }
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
                             ? "餘額 · 今日 \(Formatters.currency(ds.todaySpend, symbol: sym))"
                             : "帳戶可用餘額")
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
                            Text("充 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Circle().fill(grantedAccent).frame(width: 5, height: 5)
                            Text("贈 \(Formatters.currency(ds.grantedBalance, symbol: sym))")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(height: 13)
                    } else {
                        HStack {
                            Text("充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if ds.hasManualReferenceTank {
                                Text(Formatters.percent(ds.remainingTankPercent))
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            } else {
                                Text("警示 ≤\(thresholdStr)")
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
                            : "今日 \(Formatters.currency(ds.todaySpend, symbol: sym))",
                        right: deepSeekStatusText(ds, compact: true)
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("尚未設定金鑰")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text("點左上角圖示填入 API Key 即可顯示餘額")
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
                                Text("帳戶可用餘額")
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textMuted)
                                Text(Formatters.currency(ds.totalBalance, symbol: sym))
                                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                                Text("近 30 天 \(Formatters.currency(ds.spend30d, symbol: sym))")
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
                                        Text("充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))")
                                            .font(.system(size: 9.5).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                    if ds.grantedBalance > 0.001 {
                                        HStack(spacing: 4) {
                                            Circle().fill(grantedAccent).frame(width: 5, height: 5)
                                            Text("贈送 \(Formatters.currency(ds.grantedBalance, symbol: sym))")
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
                            left: "今日 \(Formatters.currency(ds.todaySpend, symbol: sym)) · 近 7 天 \(Formatters.currency(ds.spend7d, symbol: sym))",
                            right: deepSeekStatusText(ds, compact: false)
                        )
                    } else {
                        // 初次綁定／尚無扣費變動：緊湊雙欄帳戶構成版面，避免空白 30 點虛線與重複 ¥0.00
                        Spacer(minLength: 8)
                        HStack(alignment: .center, spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("帳戶可用餘額")
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textMuted)
                                Text(Formatters.currency(ds.totalBalance, symbol: sym))
                                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                                Text(!ds.isAvailable || ds.totalBalance <= 0.001
                                     ? "帳戶已無可用餘額"
                                     : (ds.isDanger ? "低於警示線 \(thresholdStr)" : "API 可用 · 即時同步"))
                                    .font(.system(size: 10))
                                    .foregroundColor(ds.isDanger ? HUDTheme.dangerRed.opacity(0.9) : HUDTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 124, alignment: .leading)

                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    HStack(spacing: 5) {
                                        Circle().fill(ds.isDanger ? HUDTheme.dangerRed : brand).frame(width: 5.5, height: 5.5)
                                        Text("充值餘額")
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
                                            Text("贈送餘額")
                                                .font(.system(size: 10))
                                                .foregroundColor(HUDTheme.textSecondary)
                                        }
                                        Spacer()
                                        Text(Formatters.currency(ds.grantedBalance, symbol: sym))
                                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    } else {
                                        Text("低餘額警示門檻")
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
                            left: "餘額變動後自動繪製 30 天花費趨勢",
                            right: deepSeekStatusText(ds, compact: false)
                        )
                    }
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("尚未設定 DeepSeek API Key")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text("點左上角圖示或到「偏好設定 → DeepSeek」貼上金鑰（安全儲存於系統鑰匙圈）")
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
                                Text("帳戶可用總餘額")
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
                                    Text("充值 \(Formatters.currency(ds.toppedUpBalance, symbol: sym))")
                                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                        .foregroundColor(HUDTheme.textPrimary)
                                }
                                if ds.grantedBalance > 0.001 {
                                    HStack(spacing: 5) {
                                        Circle().fill(grantedAccent).frame(width: 5.5, height: 5.5)
                                        Text("贈送 \(Formatters.currency(ds.grantedBalance, symbol: sym))")
                                            .font(.system(size: 10.5).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                } else {
                                    Text("警示門檻 ≤ \(thresholdStr)")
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
                        statMiniBlock(label: "今日花費", value: Formatters.currency(ds.todaySpend, symbol: sym))
                        statMiniBlock(label: "近 7 天", value: Formatters.currency(ds.spend7d, symbol: sym))
                        statMiniBlock(label: "近 30 天", value: Formatters.currency(ds.spend30d, symbol: sym))
                    }

                    Divider().background(HUDTheme.subtleDivider)

                    if hasRecordedSpend {
                        // 互動式近 30 天花費柱狀圖（點選任一天可看當日花費與結餘）
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if let selKey = selectedDeepSeekDayKey,
                                   let pt = ds.dailySpends30d.first(where: { $0.dateKey == selKey }) {
                                    Text("\(pt.dateKey) · 花費 \(Formatters.currency(pt.spend, symbol: sym))")
                                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                        .foregroundColor(HUDTheme.textPrimary)
                                    Spacer()
                                    if let closing = pt.closingBalance {
                                        Text("結餘 \(Formatters.currency(closing, symbol: sym))")
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundColor(HUDTheme.textSecondary)
                                    }
                                } else {
                                    Text("近 30 天每日花費趨勢")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(HUDTheme.textSecondary)
                                    Spacer()
                                    Text("點柱子看單日")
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
                            Text("近 30 天每日花費趨勢")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                            HStack(spacing: 7) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(brand)
                                Text("尚無扣費紀錄 · 餘額減少時將自動累積並繪製每日柱狀圖")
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
                            ? "近 7 日均消 \(Formatters.currency(ds.spend7d / 7.0, symbol: sym)) / 天"
                            : "本機自動記錄每日餘額變化",
                        right: deepSeekStatusText(ds, compact: false)
                    )
                } else {
                    Text("點左上角圖示或前往「偏好設定 → DeepSeek」貼上 DeepSeek API Key（儲存於 macOS 鑰匙圈），即可即時追蹤帳戶餘額、充值／贈送構成與近 30 天每日消費趨勢。")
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
                if g.wouldRefuseSend { return "上限" }
                if g.isDanger { return "偏高" }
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
                        Text("每週限額 · \(g.planName)")
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(Formatters.percent(g.percentUsed))
                                .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(g.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            Text("已用")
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
                            Text("加贈餘額")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text(usdCents(rem))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        } else if g.prepaidBalanceCents > 0 {
                            Text("預付餘額")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text(usdCents(g.prepaidBalanceCents))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        } else if g.totalAgentsCount > 0 {
                            Text("活躍 Bot")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text("\(g.activeAgents7dCount) / \(g.totalAgentsCount)")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        } else {
                            Text("今日互動")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text("\(g.todayMessages) 則")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        }
                    }
                    .frame(height: 13)
                    Spacer(minLength: 3)
                    cardFooter(
                        left: g.nextResetAt != nil ? Formatters.shortReset(g.nextResetAt) : "本機快取",
                        right: "7d \(g.messages7d) 則"
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("尚無額度快取")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(g.statusNote ?? "開啟一次 Grok Bot 即可自動讀取本機週額度")
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .medium:
            let medBadge = g.isAvailable ? (g.wouldRefuseSend ? "已達上限" : g.planName) : nil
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
                    let weeklyWin = QuotaWindow(
                        label: "每週限額",
                        usedPercent: g.percentUsed,
                        windowMinutes: 10080,
                        resetsAt: g.nextResetAt,
                        depletionEstimate: g.depletionEstimate
                    )
                    quotaWindowRow(weeklyWin, brand: brand, compact: true)
                    Spacer(minLength: 9)
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents, let tot = g.trialCreditsTotalCents {
                                Text("加贈餘額 \(usdCents(rem)) / \(usdCents(tot))")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                Text("近 7 天 \(g.messages7d) 則 · \(g.activeAgents7dCount) 活躍 Bot")
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                                    .lineLimit(1)
                            } else if g.prepaidBalanceCents > 0 {
                                Text("預付餘額 \(usdCents(g.prepaidBalanceCents))")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                Text("近 7 天 \(g.messages7d) 則 · \(g.activeAgents7dCount) 活躍 Bot")
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                                    .lineLimit(1)
                            } else {
                                Text("近 7 天互動趨勢")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(HUDTheme.textSecondary)
                                    .lineLimit(1)
                                Text("今日 \(g.todayMessages) 則 · \(g.activeAgents7dCount) 活躍 Bot")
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
                        ? "已達限額 · 暫停發送"
                        : (g.depletionEstimate ?? "純本機唯讀快取")
                    let rightFoot: String = {
                        if g.hasActiveTrialCredits, let exp = g.trialCreditsExpiresAt {
                            return "加贈 \(Formatters.monthDayChineseFormatter.string(from: exp)) 到期"
                        }
                        return "近 7 天 \(g.messages7d) 則"
                    }()
                    cardFooter(left: leftFoot, right: rightFoot)
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("尚未偵測到 Grok Bot 額度快取")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(g.statusNote ?? "請先開啟 Grok Bot 桌面版登入一次，小工具將自動純本機唯讀顯示每週共用額度。")
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                }
            }
            .padding(cardPadding)

        case .large:
            let lgBadge = g.isAvailable ? (g.wouldRefuseSend ? "已達上限" : g.planName) : nil
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(
                    title: "Grok Bot",
                    badge: lgBadge,
                    badgeColor: g.isDanger ? HUDTheme.dangerRed : brand,
                    trailingText: headerTimeString(g.readAt),
                    showRefresh: true
                )

                if g.isAvailable {
                    let weeklyWin = QuotaWindow(
                        label: "每週共用限額",
                        usedPercent: g.percentUsed,
                        windowMinutes: 10080,
                        resetsAt: g.nextResetAt,
                        depletionEstimate: g.depletionEstimate
                    )
                    quotaWindowRow(weeklyWin, brand: brand, compact: false)

                    HStack(spacing: 10) {
                        if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents {
                            statMiniBlock(label: "加贈剩餘", value: usdCents(rem))
                        } else if g.prepaidBalanceCents > 0 {
                            statMiniBlock(label: "預付餘額", value: usdCents(g.prepaidBalanceCents))
                        } else {
                            statMiniBlock(label: "今日互動", value: "\(g.todayMessages) 則")
                        }
                        statMiniBlock(label: "近 7 天互動", value: "\(g.messages7d) 則")
                        statMiniBlock(label: "活躍 Bot", value: "\(g.activeAgents7dCount) / \(g.totalAgentsCount)")
                    }

                    if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents, let tot = g.trialCreditsTotalCents {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                let expNote = g.trialCreditsExpiresAt.map { " · \(Formatters.monthDayChineseFormatter.string(from: $0)) 到期" } ?? ""
                                Text("加贈試用額度\(expNote)")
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
                            Text("近 7 天每日互動趨勢")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(HUDTheme.textSecondary)
                            Spacer()
                            Text("今日 \(g.todayMessages) 則")
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textMuted)
                        }
                        HUDMiniBarChart(values: vals7d, labels: labels7d, color: brand, height: 50, showLabels: true)
                    }

                    if !g.topAgents.isEmpty {
                        Divider().background(HUDTheme.subtleDivider)
                        VStack(alignment: .leading, spacing: 7) {
                            Text("活躍 Bot 排行（近 7 天）")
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
                                        Text("\(bot.recentMessages7d) 則")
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
                        left: "Grok Bot 本機快取（免聯網）",
                        right: g.isCacheExpired ? "等待 App 刷新" : "共用 \(g.planName) 額度"
                    )
                } else {
                    Text(g.statusNote ?? "請先開啟 Grok Bot 桌面版登入一次，系統寫入本機週額度快取後即可零風險顯示每週共用額度、加贈餘額與互動趨勢。")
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
        let statusBadge = !t.packageStatusLabel.isEmpty ? t.packageStatusLabel : t.eSimStatusLabel
        let pct = t.usedPercent
        let isDanger = (pct ?? 0) >= 85.0
        let brand = ProviderKind.traffic.brandColor

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: t.isConfigured ? t.linkName : "流量使用", badge: t.isConfigured ? statusBadge : nil)
                if t.isConfigured {
                    Spacer(minLength: 5)
                    let regionNote = t.details.first.map { " · \($0.region)" } ?? ""
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已用流量\(regionNote)")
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
                            Text("共 \(Formatters.dataGB(limit))")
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
                        left: t.remainingDays.map { "剩餘 \($0) 天" } ?? (t.errorMessage ?? "有效"),
                        right: t.eSimStatusLabel
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("尚未設定連結")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text("點左上角圖示貼上流量查詢網址")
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
                    title: t.isConfigured ? t.linkName : "流量使用",
                    badge: t.isConfigured ? statusBadge : nil,
                    trailingText: headerTimeString(t.updatedAt),
                    showRefresh: true
                )
                if t.isConfigured {
                    Spacer(minLength: 8)
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("已用流量")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textMuted)
                            Text(Formatters.dataGB(t.totalUsedGB))
                                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            if let rem = t.remainingGB {
                                Text("剩餘 \(Formatters.dataGB(rem))")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundColor(HUDTheme.textSecondary)
                            } else {
                                Text("eSIM：\(t.eSimStatusLabel)")
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textSecondary)
                            }
                        }
                        .frame(width: 132, alignment: .leading)

                        VStack(alignment: .leading, spacing: 6) {
                            if let pct, let limit = t.totalLimitGB, limit > 0 {
                                HStack {
                                    Text("上限 \(Formatters.dataGB(limit))")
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
                                    Text("地區")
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
                        left: t.delayClaim ?? (t.expirationTime.map { "到期 \(Formatters.dateTimeFormatter.string(from: $0).prefix(10))" } ?? ""),
                        right: t.remainingDays.map { "剩餘 \($0) 天" } ?? t.eSimStatusLabel
                    )
                } else {
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("尚未設定流量查詢連結")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text("點左上角圖示或到「設定」貼上 BillionConnect / eSIM 查詢網址")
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
                    title: t.isConfigured ? t.linkName : "流量使用",
                    badge: t.isConfigured ? statusBadge : nil,
                    trailingText: headerTimeString(t.updatedAt),
                    showRefresh: true
                )

                if t.isConfigured {
                    HStack(spacing: 10) {
                        statMiniBlock(label: "已用流量", value: Formatters.dataGB(t.totalUsedGB))
                        statMiniBlock(label: "eSIM 狀態", value: t.eSimStatusLabel)
                        statMiniBlock(label: "剩餘效期", value: t.remainingDays.map { "\($0) 天" } ?? "—")
                    }

                    if let pct, let limit = t.totalLimitGB, limit > 0 {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("套餐上限 \(Formatters.dataGB(limit))")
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
                            Text("用量明細")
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
                            left: "啟用 \(Formatters.dateTimeFormatter.string(from: act).prefix(10))",
                            right: "到期 \(Formatters.dateTimeFormatter.string(from: exp).prefix(10))"
                        )
                    }
                } else {
                    Text("點左上角圖示或前往「設定 → 流量查詢連結」貼上網址，即可自動追蹤 eSIM／漫遊流量。")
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
        let cutoff = SummaryTimeRange.days7.cutoffDate
        let provTotals = state.providerTotals(since: cutoff, includeCacheRead: inc)
        let grandTotal = provTotals.reduce(Int64(0)) { $0 + $1.1 }
        let stacked = state.stackedDailySeries(since: cutoff, until: Date(), includeCacheRead: inc)
        let topModels = state.modelBreakdown(since: cutoff, includeCacheRead: inc)
        let sessCount = state.recentSessionCount(for: nil, days: 7)

        switch instance.size {
        case .small:
            VStack(alignment: .leading, spacing: 0) {
                cardHeader(title: "Token 總覽")
                Spacer(minLength: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text("近 7 天合計 · \(sessCount) 會話")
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
                    Text("反重力 \(pctOf(agVal))")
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
                        Text("日均 \(Formatters.tokens(grandTotal / 7))")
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
                cardHeader(title: "Token 用量", badge: "近 7 天", trailingText: headerTimeString(state.lastRefreshAt), showRefresh: true)
                Spacer(minLength: 7)
                HStack(alignment: .center, spacing: 14) {
                    HUDDonutRingChart(
                        segments: topModels.prefix(5).enumerated().map { idx, m in
                            let alpha = max(0.55, 1.0 - Double(idx) * 0.10)
                            return (m.provider.brandColor.opacity(alpha), Double(m.tokens(includeCacheRead: inc)))
                        },
                        centerTitle: Formatters.tokens(grandTotal),
                        centerSubtitle: "近 7 天",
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
                            Text("尚無近 7 天紀錄")
                                .font(.system(size: 10.5))
                                .foregroundColor(HUDTheme.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 7)
                cardFooter(
                    left: "合計 \(Formatters.tokens(grandTotal)) · 日均 \(Formatters.tokens(grandTotal / 7))",
                    right: "\(sessCount) 個會話"
                )
            }
            .padding(cardPadding)

        case .large:
            VStack(alignment: .leading, spacing: 11) {
                cardHeader(title: "Token 用量總覽", badge: "近 7 天", trailingText: headerTimeString(state.lastRefreshAt), showRefresh: true)

                HStack(spacing: 10) {
                    statMiniBlock(label: "總 Token", value: Formatters.tokens(grandTotal))
                    statMiniBlock(label: "總會話", value: "\(sessCount)")
                    statMiniBlock(label: "日均", value: Formatters.tokens(grandTotal / 7))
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
                        Text("模型占比排行")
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
        VStack(alignment: .leading, spacing: compact ? 4.5 : 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(win.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.textPrimary)
                    .lineLimit(1)
                let resetStr = Formatters.quotaResetPhrase(win.resetsAt)
                let secondaryHint = !resetStr.isEmpty ? resetStr : (win.usedPercent < 0.05 ? "未計時" : "")
                if !secondaryHint.isEmpty {
                    Text(secondaryHint)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundColor(HUDTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(Formatters.percent(win.usedPercent))
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundColor(win.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
            }
            HUDQuotaBar(
                percent: win.usedPercent,
                brandColor: brand,
                style: state.settings.quotaBarStyle,
                segments: 28,
                height: compact ? 6.5 : 7.5
            )
            if !compact, let est = win.depletionEstimate {
                Text(est)
                    .font(.system(size: 9.5))
                    .foregroundColor(HUDTheme.textSecondary)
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
