import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case traffic
    case sources

    var id: String { rawValue }
    var label: String {
        switch self {
        case .general: return "一般與授權"
        case .traffic: return "流量查詢連結"
        case .sources: return "資料從哪來"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    var onEnterEditMode: () -> Void
    var onOpenGallery: () -> Void

    @State var selectedTab: SettingsTab = .general
    @State private var draftName: String = ""
    @State private var draftURL: String = ""
    @State private var draftLimitGB: String = ""
    @State private var testStatus: String? = nil
    @State private var isTestingTraffic: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // 頂部 Tab 列
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = tab == selectedTab
                    Button(action: { selectedTab = tab }) {
                        Text(tab.label)
                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                            .foregroundColor(active ? .white : HUDTheme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(active ? HUDTheme.elevatedBackground : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button("編輯桌面小工具") { onEnterEditMode() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("添加小工具") { onOpenGallery() }
                    .buttonStyle(.borderedProminent)
                    .tint(ProviderKind.overview.brandColor)
                    .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color(hex: 0x131318))

            Divider().background(HUDTheme.subtleDivider)

            ScrollView {
                switch selectedTab {
                case .general:
                    generalTab
                case .traffic:
                    trafficTab
                case .sources:
                    sourcesTab
                }
            }
        }
        .frame(minWidth: 640, minHeight: 500)
        .background(HUDTheme.windowBackground)
        .preferredColorScheme(.dark)
        .onAppear {
            if let active = state.settings.activeTrafficLink {
                draftName = active.name
                draftURL = active.url
                draftLimitGB = active.totalLimitGB.map { String(format: "%.0f", $0) } ?? ""
            }
        }
    }

    // MARK: - General & Consent

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: "官方額度查詢授權") {
                Toggle(isOn: Binding(
                    get: { state.settings.allowOfficialQuotaFetch },
                    set: { newVal in
                        state.settings.allowOfficialQuotaFetch = newVal
                        state.saveSettings()
                        Task { await state.refreshAll() }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("允許連線官方伺服器查詢 Claude / Codex 額度")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text("本軟體嚴格唯讀不改，不保存也不外傳你的登入憑證，也不自動續登。關閉時僅讀取本機日誌（Codex 仍可從本機日誌顯示上次會話額度）。")
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)

                Divider().background(HUDTheme.subtleDivider)

                HStack(spacing: 8) {
                    Circle()
                        .fill(state.isClaudeDesktopRunning ? Color(hex: 0x22C55E) : Color.white.opacity(0.35))
                        .frame(width: 8, height: 8)
                    Text(state.isClaudeDesktopRunning
                         ? "Claude 桌面版執行中：正常讀取 Claude 資料"
                         : "Claude 桌面版未執行：已依規矩停止一切 Claude 讀取並凍結數值")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)
                }
            }

            settingsCard(title: "顯示與更新") {
                Toggle(isOn: Binding(
                    get: { state.settings.includeCacheReads },
                    set: { newVal in
                        state.settings.includeCacheReads = newVal
                        state.saveSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Token 統計預設包含快取讀取（Cache Read）")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text("關閉時僅計算非快取輸入、快取建立與輸出 Token。")
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                    }
                }
                .toggleStyle(.switch)

                Divider().background(HUDTheme.subtleDivider)

                HStack {
                    Text("小工具背景材質")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { state.settings.widgetMaterial },
                        set: { newVal in
                            state.settings.widgetMaterial = newVal
                            state.saveSettings()
                        }
                    )) {
                        ForEach(WidgetMaterialStyle.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }

                Divider().background(HUDTheme.subtleDivider)

                HStack {
                    Text("額度條顯示樣式")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { state.settings.quotaBarStyle },
                        set: { newVal in
                            state.settings.quotaBarStyle = newVal
                            state.saveSettings()
                        }
                    )) {
                        ForEach(QuotaBarStyle.allCases) { st in
                            Text(st.label).tag(st)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }

                Divider().background(HUDTheme.subtleDivider)

                HStack {
                    Text("自動重新整理間隔")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { state.settings.refreshIntervalSeconds },
                        set: { newVal in
                            state.settings.refreshIntervalSeconds = newVal
                            state.saveSettings()
                            state.restartTimer()
                        }
                    )) {
                        Text("1 分鐘").tag(60)
                        Text("5 分鐘").tag(300)
                        Text("10 分鐘").tag(600)
                        Text("15 分鐘").tag(900)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 280)
                }
            }

            settingsCard(title: "桌面互動說明") {
                VStack(alignment: .leading, spacing: 6) {
                    bullet("直接按住桌面小工具即可拖曳；靠近其他小工具（保留 16 pt 縫隙）或螢幕邊緣時自動磁吸對齊並輕震觸控板。")
                    bullet("拖曳時按住 ⌥ (Option) 鍵可暫時取消磁吸，自由擺放。")
                    bullet("進入「編輯模式」後所有小工具浮至最前，可移除或切換小／中／大尺寸，按 Esc 或「完成」退出。")
                    bullet("點擊小工具左上角圖示可看詳情；點擊「Token 總覽」左上角圖示開啟完整用量匯總視窗。")
                }
            }
        }
        .padding(20)
    }

    // MARK: - Traffic Link Manager

    private var trafficTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: "新增或更新流量查詢連結") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: "貼上你的 eSIM／漫遊流量查詢網址（原生支援 BillionConnect / Trip 格式如 https://flow-consumer-center.billionconnect.com/usageq/trip/zh-tw?token=...，亦相容一般 JSON／網頁 GB 數值）。")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("顯示名稱（選填）").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField("例如：中國漫遊 eSIM", text: $draftName)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("套餐總量上限 GB（選填）").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField("例如：50（留空僅顯示已用量）", text: $draftLimitGB)
                                .textFieldStyle(.roundedBorder)
                        }
                        .frame(width: 190)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("查詢連結 URL").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                        TextField("https://flow-consumer-center.billionconnect.com/usageq/trip/zh-tw?token=...", text: $draftURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }

                    HStack {
                        Button("儲存為新連結並查詢") {
                            saveDraftTraffic(createNew: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.traffic.brandColor)
                        .disabled(draftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTestingTraffic)

                        if state.settings.activeTrafficLink != nil {
                            Button("更新目前選用連結") {
                                saveDraftTraffic(createNew: false)
                            }
                            .buttonStyle(.bordered)
                            .disabled(draftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTestingTraffic)
                        }

                        Spacer()
                        if isTestingTraffic {
                            ProgressView().controlSize(.small)
                        }
                    }

                    if let testStatus {
                        Text(testStatus)
                            .font(.system(size: 11.5))
                            .foregroundColor(HUDTheme.textSecondary)
                            .padding(.top, 2)
                    }
                }
            }

            settingsCard(title: "已儲存的流量連結") {
                if state.settings.trafficLinks.isEmpty {
                    Text("尚未新增任何流量查詢連結。貼上上方網址即可啟用「流量使用」小工具。")
                        .font(.system(size: 12))
                        .foregroundColor(HUDTheme.textMuted)
                } else {
                    VStack(spacing: 8) {
                        ForEach(state.settings.trafficLinks) { link in
                            let isActive = state.settings.activeTrafficLink?.id == link.id
                            HStack(spacing: 10) {
                                Button(action: {
                                    state.settings.selectedTrafficLinkId = link.id
                                    state.saveSettings()
                                    draftName = link.name
                                    draftURL = link.url
                                    draftLimitGB = link.totalLimitGB.map { String(format: "%.0f", $0) } ?? ""
                                    Task { await state.refreshTrafficOnly() }
                                }) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(isActive ? ProviderKind.traffic.brandColor : HUDTheme.textMuted)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(link.name.isEmpty ? "未命名流量" : link.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(HUDTheme.textPrimary)
                                        if let lim = link.totalLimitGB, lim > 0 {
                                            HUDPlanBadge(text: "上限 \(Formatters.dataGB(lim))", color: ProviderKind.traffic.brandColor)
                                        }
                                    }
                                    Text(maskedURL(link.url))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(HUDTheme.textMuted)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button(action: { state.deleteTrafficLink(id: link.id) }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(HUDTheme.textMuted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(HUDTheme.elevatedBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
        .padding(20)
    }

    private func saveDraftTraffic(createNew: Bool) {
        let cleanURL = draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return }
        let limitVal = Double(draftLimitGB.trimmingCharacters(in: .whitespaces))
        let id = createNew ? UUID() : (state.settings.activeTrafficLink?.id ?? UUID())
        let cfg = TrafficLinkConfig(
            id: id,
            name: draftName.trimmingCharacters(in: .whitespaces),
            url: cleanURL,
            totalLimitGB: (limitVal ?? 0) > 0 ? limitVal : nil
        )
        isTestingTraffic = true
        testStatus = "正在查詢流量資料…"
        state.upsertTrafficLink(cfg, select: true)
        Task {
            await state.refreshTrafficOnly()
            isTestingTraffic = false
            let t = state.trafficSnapshot
            if let err = t.errorMessage {
                testStatus = "查詢失敗：\(err)"
            } else {
                testStatus = "查詢成功：已用 \(Formatters.dataGB(t.totalUsedGB))（\(t.eSimStatusLabel)\(t.packageStatusLabel.isEmpty ? "" : " · \(t.packageStatusLabel)")）"
            }
        }
    }

    private func maskedURL(_ raw: String) -> String {
        guard var comps = URLComponents(string: raw), let items = comps.queryItems else { return raw }
        comps.queryItems = items.map { item in
            if item.name.lowercased().contains("token"), let v = item.value, v.count > 10 {
                return URLQueryItem(name: item.name, value: "\(v.prefix(6))…\(v.suffix(4))")
            }
            return item
        }
        return comps.string ?? raw
    }

    // MARK: - Data Sources Transparency ("資料從哪來")

    private var sourcesTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sourceItem(
                provider: .antigravity,
                localPath: "~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl 與 conversation_summaries.db（唯讀）",
                network: "Token 與會話完全本機計算；若本機已安裝官方 Antigravity CLI（agy）並開啟官方額度查詢，則透過官方指令 agy usage --json 讀取 Gemini 與 Claude/GPT 的每週與 5 小時剩餘額度。"
            )
            sourceItem(
                provider: .claude,
                localPath: "~/.claude/projects/**/*.jsonl（本機對話 Token）與 ~/Library/Application Support/Claude/plan-usage-history.json（桌面版 5 小時與每週限額本機紀錄）",
                network: "僅在開啟「允許連線官方伺服器查詢」且 Claude 桌面版正在執行時，唯讀讀取鑰匙圈憑證向官方 OAuth 用量介面查詢即時重置時間與各模型週限額；若 Claude Code OAuth 過期則自動回退顯示本機桌面版紀錄。Claude 桌面版一關閉即立刻停止一切檔案與網路讀取。"
            )
            sourceItem(
                provider: .codex,
                localPath: "~/.codex/sessions/**/*.jsonl 與 archived_sessions（本機 Token 與最新 rate_limits 額度快照）",
                network: "預設完全不聯網即可讀取最近一次會話的額度百分比與重置時間；若開啟官方額度授權，則唯讀使用 ~/.codex/auth.json 向官方用量介面同步最新額度。"
            )
            sourceItem(
                provider: .traffic,
                localPath: "連結設定僅儲存在本機 ~/Library/Application Support/AIQuota/settings.json",
                network: "僅向使用者手動填寫的流量查詢頁面對應官方介面（例如 BillionConnect /api/buyer/usage/new/trip）發出唯讀查詢請求。"
            )
            sourceItem(
                provider: .overview,
                localPath: "直接彙總 Antigravity、Claude、Codex 的本機紀錄",
                network: "完全不聯網。"
            )
        }
        .padding(20)
    }

    private func sourceItem(provider: ProviderKind, localPath: String, network: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProviderIconView(provider: provider, size: 20)
                Text(provider.displayName)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(HUDTheme.textPrimary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("本機資料：\(localPath)")
                    .font(.system(size: 11.5))
                    .foregroundColor(HUDTheme.textSecondary)
                Text("網路行為：\(network)")
                    .font(.system(size: 11.5))
                    .foregroundColor(HUDTheme.textSecondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(HUDTheme.textPrimary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text("•").foregroundColor(HUDTheme.textMuted)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundColor(HUDTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
