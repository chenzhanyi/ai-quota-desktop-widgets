import SwiftUI

struct ProviderDetailPopover: View {
    @ObservedObject var state: AppState
    let provider: ProviderKind
    var onOpenSummary: () -> Void
    var onOpenSettings: () -> Void

    @State private var editName: String = ""
    @State private var editURL: String = ""
    @State private var editLimitText: String = ""
    @State private var showTrafficEditor: Bool = false

    @State private var dsName: String = ""
    @State private var dsKey: String = ""
    @State private var dsRefTank: String = ""
    @State private var dsAlert: String = "10"
    @State private var showDeepSeekEditor: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 8) {
                ProviderIconView(provider: provider, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.displayName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(HUDTheme.textPrimary)
                    Text(provider.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundColor(HUDTheme.textSecondary)
                }
                Spacer()
                Button(action: {
                    Task { await state.refreshAll() }
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(HUDTheme.elevatedBackground)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("立即重新整理")
            }

            Divider().background(HUDTheme.subtleDivider)

            switch provider {
            case .antigravity:
                aiDetailContent(for: .antigravity, quota: nil)
            case .claude:
                aiDetailContent(for: .claude, quota: state.claudeQuota)
            case .codex:
                aiDetailContent(for: .codex, quota: state.codexQuota)
            case .deepseek:
                deepSeekDetailContent
            case .grokbot:
                grokBotDetailContent
            case .traffic:
                trafficDetailContent
            case .overview:
                EmptyView()
            }

            Divider().background(HUDTheme.subtleDivider)

            HStack {
                if provider.isAIProvider {
                    Button("開啟用量匯總") { onOpenSummary() }
                        .buttonStyle(.borderedProminent)
                        .tint(provider.brandColor)
                        .controlSize(.small)
                }
                Spacer()
                Button("偏好設定…") { onOpenSettings() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 340)
        .background(HUDTheme.cardBackground)
        .preferredColorScheme(.dark)
        .onAppear {
            if let active = state.settings.activeTrafficLink {
                editName = active.name
                editURL = active.url
                editLimitText = active.totalLimitGB.map { String(format: "%.0f", $0) } ?? ""
            } else {
                showTrafficEditor = true
            }
            if let dsAcct = state.settings.activeDeepSeekAccount {
                dsName = dsAcct.name
                dsRefTank = dsAcct.referenceTankAmount.map { String(format: "%.0f", $0) } ?? ""
                dsAlert = String(format: "%.0f", dsAcct.lowBalanceAlert)
            } else {
                showDeepSeekEditor = true
            }
        }
    }

    @ViewBuilder
    private var deepSeekDetailContent: some View {
        let ds = state.deepSeekSnapshot
        let sym = ds.currencySymbol

        if ds.isConfigured {
            HStack(spacing: 10) {
                detailStatBox("可用總餘額", Formatters.currency(ds.totalBalance, symbol: sym))
                detailStatBox("充值餘額", Formatters.currency(ds.toppedUpBalance, symbol: sym))
                detailStatBox("贈送餘額", Formatters.currency(ds.grantedBalance, symbol: sym))
            }
            HStack(spacing: 10) {
                detailStatBox("今日花費", Formatters.currency(ds.todaySpend, symbol: sym))
                detailStatBox("近 7 天", Formatters.currency(ds.spend7d, symbol: sym))
                detailStatBox("近 30 天", Formatters.currency(ds.spend30d, symbol: sym))
            }
            if let err = ds.errorMessage {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.dangerRed)
            }
        }

        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("DeepSeek API 金鑰（系統鑰匙圈加密）")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.textSecondary)
                Spacer()
                Button(showDeepSeekEditor ? "收合" : (ds.isConfigured ? "更新金鑰" : "設定金鑰")) {
                    showDeepSeekEditor.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(ProviderKind.deepseek.brandColor)
            }

            if showDeepSeekEditor {
                TextField("帳號名稱（選填，如：DeepSeek 主力）", text: $dsName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                SecureField("貼上 API Key (sk-...)", text: $dsKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                HStack {
                    TextField("滿格基準金額（選填，如 100）", text: $dsRefTank)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Button("儲存並查詢") {
                        let id = state.settings.activeDeepSeekAccount?.id ?? UUID()
                        let ref = Double(dsRefTank.trimmingCharacters(in: .whitespaces))
                        let alert = Double(dsAlert.trimmingCharacters(in: .whitespaces)) ?? 10.0
                        state.upsertDeepSeekAccount(
                            id: id,
                            name: dsName,
                            rawAPIKey: dsKey.isEmpty ? nil : dsKey,
                            referenceTank: ref,
                            lowAlert: alert,
                            select: true
                        )
                        dsKey = ""
                        showDeepSeekEditor = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ProviderKind.deepseek.brandColor)
                    .controlSize(.small)
                    .disabled(dsKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state.settings.activeDeepSeekAccount == nil)
                }
            }
        }
    }

    @ViewBuilder
    private var grokBotDetailContent: some View {
        let g = state.grokBotSnapshot
        let usd: (Int) -> String = { Formatters.currency(Double($0) / 100.0, symbol: "$") }

        if g.isAvailable {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("每週共用額度（\(g.planName)）")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    Spacer()
                    Text("純本機快取（免聯網）")
                        .font(.system(size: 9.5))
                        .foregroundColor(HUDTheme.textMuted)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(g.planLabel)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Spacer()
                        Text(Formatters.percent(g.percentUsed))
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundColor(g.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                    }
                    HUDQuotaBar(percent: g.percentUsed, brandColor: ProviderKind.grokbot.brandColor, style: state.settings.quotaBarStyle, segments: 24, height: 6.5)
                    HStack {
                        Text(Formatters.resetCountdown(g.nextResetAt))
                            .font(.system(size: 9.5))
                            .foregroundColor(HUDTheme.textMuted)
                        Spacer()
                        if let est = g.depletionEstimate {
                            Text(est)
                                .font(.system(size: 9.5))
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents {
                    detailStatBox("加贈剩餘", usd(rem))
                } else if g.prepaidBalanceCents > 0 {
                    detailStatBox("預付餘額", usd(g.prepaidBalanceCents))
                } else {
                    detailStatBox("今日互動", "\(g.todayMessages) 則")
                }
                detailStatBox("近 7 天互動", "\(g.messages7d) 則")
                detailStatBox("活躍 Bot", "\(g.activeAgents7dCount) / \(g.totalAgentsCount)")
            }

            if !g.topAgents.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("近 7 天活躍 Bot")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    ForEach(g.topAgents.prefix(5)) { bot in
                        HStack {
                            Text(bot.name)
                                .font(.system(size: 11))
                                .foregroundColor(HUDTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(bot.recentMessages7d) 則")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                    }
                }
            }
        } else {
            Text(g.statusNote ?? "尚未偵測到 Grok Bot 本機額度快取，請先開啟 Grok Bot 桌面版登入一次。")
                .font(.system(size: 11))
                .foregroundColor(HUDTheme.textSecondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HUDTheme.elevatedBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func aiDetailContent(for kind: ProviderKind, quota: ProviderQuotaSnapshot?) -> some View {
        let inc = state.settings.includeCacheReads
        let tok7d = state.totalTokens(for: kind, days: 7, includeCacheRead: inc)
        let tokToday = state.todayTokens(for: kind, includeCacheRead: inc)
        let models = state.modelBreakdown(for: kind, since: SummaryTimeRange.days7.cutoffDate, includeCacheRead: inc)

        if kind == .antigravity {
            let agq = state.antigravityQuota
            if !agq.items.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("模型剩餘額度")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(HUDTheme.textSecondary)
                        Spacer()
                        Text(agq.sourceNote)
                            .font(.system(size: 9.5))
                            .foregroundColor(HUDTheme.textMuted)
                    }
                    ForEach(agq.items) { item in
                        HStack(spacing: 8) {
                            Text(item.group)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(item.group == "Gemini" ? ProviderKind.antigravity.brandColor : ProviderKind.claude.brandColor)
                                .frame(width: 78, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.label)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(HUDTheme.textPrimary)
                                if let reset = item.resetsAt {
                                    Text(Formatters.resetCountdown(reset))
                                        .font(.system(size: 9.5))
                                        .foregroundColor(HUDTheme.textMuted)
                                }
                            }
                            Spacer()
                            Text(Formatters.percent(item.remainingPercent))
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundColor(item.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                            HUDMiniRingGauge(remainingPercent: item.remainingPercent, color: Color(hex: 0x4ADE80), diameter: 17, lineWidth: 2.4)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("取得 Gemini 與 Claude／GPT 四項剩餘額度")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textPrimary)
                    Text("Antigravity 透過官方 CLI 指令 agy usage --json 提供模型限額查詢。在終端機安裝並登入後，小工具即自動顯示四項剩餘比例與重置倒數：")
                        .font(.system(size: 10.5))
                        .foregroundColor(HUDTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("curl -fsSL https://antigravity.google/cli/install.sh | bash")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundColor(HUDTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("複製") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("curl -fsSL https://antigravity.google/cli/install.sh | bash", forType: .string)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(10)
                .background(HUDTheme.elevatedBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }

        if kind == .claude && !state.isClaudeDesktopRunning {
            Text("Claude 桌面版目前未執行，依安全規矩已停止所有檔案與官方額度讀取；重新啟動 Claude 後會自動恢復。")
                .font(.system(size: 11))
                .foregroundColor(HUDTheme.textSecondary)
                .padding(10)
                .background(HUDTheme.elevatedBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }

        if let quota, !quota.windows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("額度狀態")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    Spacer()
                    Text(quota.sourceNote)
                        .font(.system(size: 9.5))
                        .foregroundColor(HUDTheme.textMuted)
                }
                ForEach(quota.windows) { w in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(w.label)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(HUDTheme.textPrimary)
                            Spacer()
                            Text(Formatters.percent(w.usedPercent))
                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                .foregroundColor(w.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                        }
                        HUDQuotaBar(percent: w.usedPercent, brandColor: kind.brandColor, style: state.settings.quotaBarStyle, segments: 24, height: 6.5)
                        HStack {
                            Text(Formatters.resetCountdown(w.resetsAt))
                                .font(.system(size: 9.5))
                                .foregroundColor(HUDTheme.textMuted)
                            Spacer()
                            if let est = w.depletionEstimate {
                                Text(est)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(HUDTheme.textSecondary)
                            }
                        }
                    }
                }
            }
        }

        HStack(spacing: 10) {
            detailStatBox("今日 Token", Formatters.tokens(tokToday))
            detailStatBox("近 7 天 Token", Formatters.tokens(tok7d))
            detailStatBox("近 7 天會話", "\(state.recentSessionCount(for: kind, days: 7))")
        }

        if !models.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("近 7 天主力模型")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.textSecondary)
                ForEach(models.prefix(4)) { m in
                    HStack {
                        Text(m.model)
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text(Formatters.tokens(m.tokens(includeCacheRead: inc)))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundColor(HUDTheme.textSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var trafficDetailContent: some View {
        let t = state.trafficSnapshot

        if t.isConfigured {
            HStack(spacing: 10) {
                detailStatBox("已用流量", Formatters.dataGB(t.totalUsedGB))
                detailStatBox("eSIM 狀態", t.eSimStatusLabel)
                detailStatBox("剩餘效期", t.remainingDays.map { "\($0) 天" } ?? "—")
            }

            if let err = t.errorMessage {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.dangerRed)
            }

            if !t.details.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("各地區／每日明細")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    ForEach(t.details.prefix(6)) { row in
                        HStack {
                            Text(row.dateLabel)
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(HUDTheme.textMuted)
                                .frame(width: 72, alignment: .leading)
                            Text(row.region)
                                .font(.system(size: 11))
                                .foregroundColor(HUDTheme.textPrimary)
                            Spacer()
                            Text(row.usageRaw)
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                        }
                    }
                }
            }
        }

        // 快速編輯查詢連結
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("流量查詢連結")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.textSecondary)
                Spacer()
                Button(showTrafficEditor ? "收合" : "編輯連結") {
                    showTrafficEditor.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(ProviderKind.traffic.brandColor)
            }

            if showTrafficEditor {
                TextField("名稱（例如：中國漫遊 eSIM）", text: $editName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                TextField("貼上查詢連結 (https://flow-consumer-center.billionconnect.com/...)", text: $editURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                HStack {
                    TextField("套餐總流量上限 GB（選填）", text: $editLimitText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Button("儲存並查詢") {
                        let existingId = state.settings.activeTrafficLink?.id ?? UUID()
                        let limit = Double(editLimitText.trimmingCharacters(in: .whitespaces))
                        let cfg = TrafficLinkConfig(
                            id: existingId,
                            name: editName.trimmingCharacters(in: .whitespaces),
                            url: editURL.trimmingCharacters(in: .whitespacesAndNewlines),
                            totalLimitGB: (limit ?? 0) > 0 ? limit : nil
                        )
                        state.upsertTrafficLink(cfg, select: true)
                        showTrafficEditor = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ProviderKind.traffic.brandColor)
                    .controlSize(.small)
                }
            }
        }
    }

    private func detailStatBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundColor(HUDTheme.textMuted)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundColor(HUDTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.elevatedBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
