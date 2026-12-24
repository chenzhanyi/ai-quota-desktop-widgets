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
    @State private var dsSaveError: String? = nil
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
                let refreshing = state.isRefreshingWidget(provider)
                Button {
                    Task { await state.refreshWidget(for: provider) }
                } label: {
                    Group {
                        if refreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(HUDTheme.textPrimary)
                        }
                    }
                    .frame(width: 26, height: 26)
                    .background(HUDTheme.elevatedBackground)
                    .clipShape(Circle())
                }
                .disabled(refreshing || (provider == .claude && !state.isClaudeDesktopRunning))
                .buttonStyle(.plain)
                .accessibilityLabel(L("立即重新整理", "立即刷新", "Refresh Now"))
                .help(L("立即重新整理", "立即刷新", "Refresh Now"))
            }

            Divider().background(HUDTheme.subtleDivider)

            switch provider {
            case .antigravity:
                aiDetailContent(for: .antigravity, quota: nil)
            case .claude:
                if state.isClaudeDesktopRunning, let error = state.claudeSyncNotice {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(state.claudeRetryAt == nil ? HUDTheme.textSecondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if state.isClaudeDesktopRunning, state.claudeDesktopOutdated {
                    Text(L("這是桌面版先前寫入的紀錄。最新額度請看 Claude 的「設定 → 使用量」。", "这是桌面版之前写入的记录。最新额度请看 Claude 的「设置 → 使用量」。", "Desktop history is out of date. Check Settings → Usage in Claude for current values."))
                        .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
                aiDetailContent(for: .claude, quota: state.claudeCardQuota)
                if state.claudeShowsSeparateCLI, let cli = state.claudeOfficialQuota {
                    Text(L("Claude Code · 組織未能核對", "Claude Code · 组织未能核对", "Claude Code · Separate organization"))
                        .font(.headline)
                    ForEach(cli.windows) { window in
                        let percent = window.isExpired() ? "—" : Formatters.percent(window.usedPercent)
                        detailStatBox(L10n.localizedWindowLabel(window.label), percent + " · " + Formatters.resetCountdown(window.resetsAt))
                    }
                }
            case .claudeReady:
                claudeReadyDetailContent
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
                    Button(L("開啟用量匯總", "打开用量汇总", "Usage Summary")) { onOpenSummary() }
                        .buttonStyle(.borderedProminent)
                        .tint(provider.brandColor)
                        .controlSize(.small)
                }
                Spacer()
                Button(L("偏好設定…", "偏好设置…", "Settings…")) { onOpenSettings() }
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
                editLimitText = active.totalLimitGB.map { Formatters.editableDecimal($0) } ?? ""
            } else {
                showTrafficEditor = true
            }
            if let dsAcct = state.settings.activeDeepSeekAccount {
                dsName = dsAcct.name
                dsRefTank = dsAcct.referenceTankAmount.map { Formatters.editableDecimal($0) } ?? ""
                dsAlert = Formatters.editableDecimal(dsAcct.lowBalanceAlert)
            } else {
                showDeepSeekEditor = true
            }
        }
    }

    @ViewBuilder
    private var claudeReadyDetailContent: some View {
        let cr = state.claudeReadySnapshot
        let accent = cr.grade.tintColor

        if cr.isAvailable {
            HStack(spacing: 10) {
                detailStatBox(L("安全評分", "安全评分", "Score"), "\(cr.score) / 100")
                detailStatBox(L("出口地區", "出口地区", "Egress"), cr.colo.isEmpty ? cr.countryCode : "\(cr.countryCode) · \(cr.colo)")
                detailStatBox(L("網路屬性", "网络属性", "IP Type"), cr.ipCategory.shortLabel)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("完整體檢明細", "完整体检明细", "Safety Checks"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    Spacer()
                    Text(cr.maskedEgressIP)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(HUDTheme.textMuted)
                }

                ForEach(cr.checks) { item in
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: item.status.sfSymbol)
                            .font(.system(size: 11))
                            .foregroundColor(item.status.tintColor)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(HUDTheme.textPrimary)
                            Text(item.localizedSummary)
                                .font(.system(size: 10))
                                .foregroundColor(item.status == .fail ? HUDTheme.dangerRed : HUDTheme.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }

            if !cr.recentHistory.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("近期出口紀錄", "近期出口记录", "Recent Egress History"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    ForEach(cr.recentHistory.prefix(3)) { rec in
                        HStack(spacing: 6) {
                            Text(rec.countryCode)
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundColor(HUDTheme.textPrimary)
                                .frame(width: 24, alignment: .leading)
                            Text(rec.maskedIP)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(HUDTheme.textSecondary)
                            Text("· \(rec.category.shortLabel)")
                                .font(.system(size: 10))
                                .foregroundColor(HUDTheme.textMuted)
                                .lineLimit(1)
                            Spacer()
                            Text(Formatters.relativeTime(rec.timestamp))
                                .font(.system(size: 9.5))
                                .foregroundColor(HUDTheme.textMuted)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Button(cr.isBaselinePinned
                       ? L("解除基準鎖定", "解除基准锁定", "Unpin Baseline")
                       : L("設為安全基準", "设为安全基准", "Pin as Baseline")) {
                    if cr.isBaselinePinned {
                        state.clearClaudeReadyBaseline()
                    } else {
                        state.pinClaudeReadyBaseline()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button(cr.isChecking ? L("檢測中…", "检测中…", "Checking…") : L("立即重新檢測", "立即重新检测", "Re-check Now")) {
                    Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)
                .disabled(cr.isChecking)
            }
        } else if cr.hasFailedCheck {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundColor(HUDTheme.dangerRed)
                    Text(L("Claude Ready 檢測失敗", "Claude Ready 检测失败", "Claude Ready Check Failed"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(HUDTheme.dangerRed)
                    Spacer()
                    if let t = cr.checkedAt {
                        Text(Formatters.relativeTime(t))
                            .font(.system(size: 9.5))
                            .foregroundColor(HUDTheme.textMuted)
                    }
                }
                Text(cr.errorMessage ?? L("無法連線至 claude.ai 或請求逾時，請確認網路與代理節點後重試。", "无法连接至 claude.ai 或请求超时，请确认网络与代理节点后重试。", "Could not reach claude.ai or request timed out. Check your network/proxy and retry."))
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(cr.isChecking ? L("重試中…", "重试中…", "Retrying…") : L("立即重試檢測", "立即重试检测", "Retry Check")) {
                    Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                }
                .buttonStyle(.borderedProminent)
                .tint(HUDTheme.dangerRed)
                .controlSize(.small)
                .disabled(cr.isChecking)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HUDTheme.elevatedBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("尚未執行 Claude Ready 安全體檢", "尚未执行 Claude Ready 安全体检", "No Claude Ready Check Run Yet"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HUDTheme.textPrimary)
                Text(L("完全不依賴第三方檢測網站：直測 claude.ai 出口與 CF 盾、標準 DNS 查詢 ASN/黑名單，並檢查本機 IPv6／DNS／代理與時區一致性。", "完全不依赖第三方检测网站：直测 claude.ai 出口与 CF 盾、标准 DNS 查询 ASN/黑名单，并检查本机 IPv6／DNS／代理与时区一致性。", "Zero third-party websites: checks claude.ai egress & CF shield, standard DNS ASN/DNSBL, and local IPv6/DNS/proxy/timezone."))
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(cr.isChecking ? L("檢測中…", "检测中…", "Checking…") : L("立即開始體檢", "立即开始体检", "Run Check Now")) {
                    Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
                }
                .buttonStyle(.borderedProminent)
                .tint(ProviderKind.claudeReady.brandColor)
                .controlSize(.small)
                .disabled(cr.isChecking)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HUDTheme.elevatedBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var deepSeekDetailContent: some View {
        let ds = state.deepSeekSnapshot
        let sym = ds.currencySymbol

        if ds.hasBalanceReading {
            HStack(spacing: 10) {
                detailStatBox(L("可用總餘額", "可用总余额", "Total Balance"), Formatters.currency(ds.totalBalance, symbol: sym))
                detailStatBox(L("充值餘額", "充值余额", "Topped-up"), Formatters.currency(ds.toppedUpBalance, symbol: sym))
                detailStatBox(L("贈送餘額", "赠送余额", "Granted"), Formatters.currency(ds.grantedBalance, symbol: sym))
            }
            HStack(spacing: 10) {
                detailStatBox(L("今日花費", "今日花费", "Today"), Formatters.currency(ds.todaySpend, symbol: sym))
                detailStatBox(L("近 7 天", "近 7 天", "7d Spend"), Formatters.currency(ds.spend7d, symbol: sym))
                detailStatBox(L("近 30 天", "近 30 天", "30d Spend"), Formatters.currency(ds.spend30d, symbol: sym))
            }
            OtherDeepSeekWallets(snapshot: ds)
            if ds.isStale, let updated = ds.updatedAt {
                Text(L("上次成功查詢", "上次成功查询", "Last fetched") + " " + Formatters.dateTimeFormatter.string(from: updated)).font(.caption)
            }
            if let err = ds.errorMessage {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.dangerRed)
            }
        } else if ds.isConfigured {
            Text(ds.errorMessage ?? ds.pendingBalanceLabel).font(.caption)
        }

        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L("DeepSeek API 金鑰（系統鑰匙圈加密）", "DeepSeek API 密钥（系统钥匙串加密）", "DeepSeek API Key (Keychain)"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.textSecondary)
                Spacer()
                Button(showDeepSeekEditor ? L("收合", "收起", "Hide") : (ds.isConfigured ? L("更新金鑰", "更新密钥", "Update Key") : L("設定金鑰", "设置密钥", "Set Key"))) {
                    showDeepSeekEditor.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(ProviderKind.deepseek.brandColor)
            }

            if showDeepSeekEditor {
                TextField(L("帳號名稱（選填，如：DeepSeek 主力）", "账号名称（选填，如：DeepSeek 主力）", "Account name (optional)"), text: $dsName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                SecureField(L("貼上 API Key (sk-...)", "粘贴 API Key (sk-...)", "Paste API Key (sk-...)"), text: $dsKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                HStack {
                    TextField(L("滿格基準金額（選填，如 100）", "满格基准金额（选填，如 100）", "Full bar ref (optional, e.g. 100)"), text: $dsRefTank)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Button(L("儲存並查詢", "保存并查询", "Save & Fetch")) {
                        let id = state.settings.activeDeepSeekAccount?.id ?? UUID()
                        let ref = AppSettings.sanitizeOptionalPositive(Double(dsRefTank.trimmingCharacters(in: .whitespaces)))
                        let alert = AppSettings.sanitizeNonNegative(Double(dsAlert.trimmingCharacters(in: .whitespaces)), fallback: 10.0)
                        let res = state.upsertDeepSeekAccount(
                            id: id,
                            name: dsName,
                            rawAPIKey: dsKey.isEmpty ? nil : dsKey,
                            referenceTank: ref,
                            lowAlert: alert,
                            select: true
                        )
                        switch res {
                        case .success:
                            dsSaveError = nil
                            dsKey = ""
                            showDeepSeekEditor = false
                        case .failure(let err):
                            dsSaveError = err.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ProviderKind.deepseek.brandColor)
                    .controlSize(.small)
                    .disabled(dsKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state.settings.activeDeepSeekAccount == nil)
                }
                if let dsSaveError {
                    Text(dsSaveError)
                        .font(.system(size: 10))
                        .foregroundColor(HUDTheme.dangerRed)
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
                    Text(L("每週共用額度（\(g.planName)）", "每周共用额度（\(g.planName)）", "Shared Weekly Quota (\(g.planName))"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    Spacer()
                    Text(L("純本機快取（免聯網）", "纯本地缓存（免联网）", "Local Cache (Offline)"))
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
                        if let est = Formatters.estimateDepletion(usedPercent: g.percentUsed, windowMinutes: 10080, resetsAt: g.nextResetAt) ?? g.depletionEstimate {
                            Text(est)
                                .font(.system(size: 9.5))
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                if g.hasActiveTrialCredits, let rem = g.trialCreditsRemainingCents {
                    detailStatBox(L("加贈剩餘", "赠送剩余", "Bonus Left"), usd(rem))
                } else if g.prepaidBalanceCents > 0 {
                    detailStatBox(L("預付餘額", "预付余额", "Prepaid"), usd(g.prepaidBalanceCents))
                } else {
                    detailStatBox(L("今日互動", "今日互动", "Today"), L("\(g.todayMessages) 則", "\(g.todayMessages) 条", "\(g.todayMessages)"))
                }
                detailStatBox(L("近 7 天互動", "近 7 天互动", "7d Msgs"), L("\(g.messages7d) 則", "\(g.messages7d) 条", "\(g.messages7d)"))
                detailStatBox(L("活躍 Bot", "活跃 Bot", "Active Bots"), "\(g.activeAgents7dCount) / \(g.totalAgentsCount)")
            }

            if !g.topAgents.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("近 7 天活躍 Bot", "近 7 天活跃 Bot", "Active Bots (7d)"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    ForEach(g.topAgents.prefix(5)) { bot in
                        HStack {
                            Text(bot.name)
                                .font(.system(size: 11))
                                .foregroundColor(HUDTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text(L("\(bot.recentMessages7d) 則", "\(bot.recentMessages7d) 条", "\(bot.recentMessages7d)"))
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                    }
                }
            }
        } else {
            Text(g.statusNote ?? L("尚未偵測到 Grok Bot 本機額度快取，請先開啟 Grok Bot 桌面版登入一次。", "尚未检测到 Grok Bot 本地额度缓存，请先打开 Grok Bot 桌面版登录一次。", "No local Grok Bot cache found. Launch and sign into Grok Bot once."))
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
        let tok7d = state.usage.week.tokens(for: kind, includeCacheRead: inc)
        let tokToday = state.usage.todayTokens(for: kind, includeCacheRead: inc)
        let models = state.usage.week.models(for: kind, includeCacheRead: inc)

        if kind == .antigravity {
            let agq = state.antigravityQuota
            if !agq.items.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(L("模型剩餘額度", "模型剩余额度", "Remaining Model Quotas"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(HUDTheme.textSecondary)
                        Spacer()
                        Text(L10n.localizedSourceNote(agq.sourceNote))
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
                                Text(L10n.localizedWindowLabel(item.label))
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
                    Text(L("取得 Gemini 與 Claude／GPT 四項剩餘額度", "获取 Gemini 与 Claude／GPT 四项剩余额度", "Enable 4 Model Quotas via Official CLI"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textPrimary)
                    Text(L("Antigravity 透過官方 CLI 指令 agy usage --json 提供模型限額查詢。在終端機安裝並登入後，小工具即自動顯示四項剩餘比例與重置倒數：", "Antigravity 通过官方 CLI 命令 agy usage --json 提供模型限额查询。在终端安装并登录后，小组件即自动显示四项剩余比例与重置倒计时：", "Install and sign in to the official Antigravity CLI to display Gemini and Claude/GPT remaining quotas:"))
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
                        Button(L("複製", "复制", "Copy")) {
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
            Text(L("Claude 桌面版目前未執行，依安全規矩已停止所有檔案與官方額度讀取；重新啟動 Claude 後會自動恢復。", "Claude 桌面版当前未运行，按安全规则已停止所有文件与官方额度读取；重新启动 Claude 后会自动恢复。", "Claude Desktop is closed. All local & API reads are paused and frozen until Claude reopens."))
                .font(.system(size: 11))
                .foregroundColor(HUDTheme.textSecondary)
                .padding(10)
                .background(HUDTheme.elevatedBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }

        if let quota, !quota.windows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("額度狀態", "额度状态", "Quota Status"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    Spacer()
                    Text(L10n.localizedSourceNote(quota.sourceNote))
                        .font(.system(size: 9.5))
                        .foregroundColor(HUDTheme.textMuted)
                }
                if kind == .claude, let date = quota.updatedAt {
                    Text(L("額度紀錄 ", "额度记录 ", "Quota reading ") + Formatters.dateTimeFormatter.string(from: date))
                        .font(.caption).foregroundColor(HUDTheme.textSecondary)
                }
                ForEach(quota.windows) { w in
                    let oldDesktop = kind == .claude && state.claudeDesktopOutdated
                    let expired = oldDesktop || (kind == .claude && w.isExpired())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(L10n.localizedWindowLabel(w.label))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(HUDTheme.textPrimary)
                            Spacer()
                            if oldDesktop {
                                Text(L("上次 ", "上次 ", "Previous ") + Formatters.percent(w.usedPercent))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(HUDTheme.textMuted)
                            }
                            Text(expired ? "—" : Formatters.percent(w.usedPercent))
                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                .foregroundColor(!expired && w.isDanger ? HUDTheme.dangerRed : HUDTheme.textPrimary)
                        }
                        HUDQuotaBar(percent: expired ? 0 : w.usedPercent, brandColor: expired ? HUDTheme.textMuted : kind.brandColor, style: state.settings.quotaBarStyle, segments: 24, height: 6.5)
                            .opacity(expired ? 0.55 : 1)
                        HStack {
                            Text(Formatters.resetCountdown(w.resetsAt))
                                .font(.system(size: 9.5))
                                .foregroundColor(HUDTheme.textMuted)
                            Spacer()
                            if !expired, let est = L10n.localizedDepletion(w) {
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
            detailStatBox(L("今日 Token", "今日 Token", "Today"), Formatters.tokens(tokToday))
            detailStatBox(L("近 7 天 Token", "近 7 天 Token", "7d Tokens"), Formatters.tokens(tok7d))
            detailStatBox(L("近 7 天會話", "近 7 天会话", "7d Chats"), "\(state.usage.week.sessionCount(for: kind))")
        }

        if !models.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(L("近 7 天主力模型", "近 7 天主力模型", "Top Models (7d)"))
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

        if t.isConfigured && t.updatedAt == nil, let error = t.errorMessage {
            Text(error).font(.caption).foregroundColor(HUDTheme.textSecondary)
        } else if t.isConfigured {
            HStack(spacing: 10) {
                detailStatBox(L("已用流量", "已用流量", "Data Used"), Formatters.dataGB(t.totalUsedGB))
                detailStatBox(L("eSIM 狀態", "eSIM 状态", "eSIM Status"), L10n.localizedTrafficStatus(t.eSimStatusLabel))
                detailStatBox(L("剩餘效期", "剩余有效期", "Validity"), t.remainingDays.map { L("\($0) 天", "\($0) 天", "\($0)d") } ?? "—")
            }

            if t.isStale, let updated = t.updatedAt {
                Text(L("上次成功查詢", "上次成功查询", "Last fetched") + " " + Formatters.dateTimeFormatter.string(from: updated))
                    .font(.caption).foregroundColor(HUDTheme.textSecondary)
            }
            if let err = t.errorMessage {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.dangerRed)
            }

            if !t.details.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("各地區／每日明細", "各地区／每日明细", "Daily Breakdown"))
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
                Text(L("流量查詢連結", "流量查询链接", "Usage Query URL"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.textSecondary)
                Spacer()
                Button(showTrafficEditor ? L("收合", "收起", "Hide") : L("編輯連結", "编辑链接", "Edit URL")) {
                    showTrafficEditor.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(ProviderKind.traffic.brandColor)
            }

            if showTrafficEditor {
                TextField(L("名稱（例如：中國漫遊 eSIM）", "名称（例如：中国漫游 eSIM）", "Label (e.g. Travel eSIM)"), text: $editName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                TextField(L("貼上查詢連結 (https://flow-consumer-center.billionconnect.com/...)", "粘贴查询链接 (https://flow-consumer-center.billionconnect.com/...)", "Paste usage URL (https://...)"), text: $editURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                HStack {
                    TextField(L("套餐總流量上限 GB（選填）", "套餐总流量上限 GB（选填）", "Plan cap GB (optional)"), text: $editLimitText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Button(L("儲存並查詢", "保存并查询", "Save & Fetch")) {
                        let existingId = state.settings.activeTrafficLink?.id ?? UUID()
                        let limit = Double(editLimitText.trimmingCharacters(in: .whitespaces))
                        let cfg = TrafficLinkConfig(
                            id: existingId,
                            name: editName.trimmingCharacters(in: .whitespaces),
                            url: editURL.trimmingCharacters(in: .whitespacesAndNewlines),
                            totalLimitGB: AppSettings.sanitizeOptionalPositive(limit)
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
