import AppKit
import QuartzCore
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case deepseek
    case traffic
    case update
    case sources

    var id: String { rawValue }
    var index: Int {
        switch self {
        case .general: return 0
        case .deepseek: return 1
        case .traffic: return 2
        case .update: return 3
        case .sources: return 4
        }
    }
    var label: String {
        switch self {
        case .general: return "一般與授權"
        case .deepseek: return "DeepSeek"
        case .traffic: return "流量連結"
        case .update: return "版本更新"
        case .sources: return "資料來源"
        }
    }
}

private struct TabHeightEntry: Equatable {
    var tab: SettingsTab
    var height: CGFloat
}

private struct SettingsContentHeightKey: PreferenceKey {
    static let defaultValue: [TabHeightEntry] = []
    static func reduce(value: inout [TabHeightEntry], nextValue: () -> [TabHeightEntry]) {
        value.append(contentsOf: nextValue())
    }
}

private struct SettingsWindowAccessor: NSViewRepresentable {
    var onResolve: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = WindowProbeView()
        v.onWindow = onResolve
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let win = nsView.window {
            onResolve(win)
        }
    }

    private final class WindowProbeView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindow?(window)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    var onEnterEditMode: () -> Void
    var onOpenGallery: () -> Void

    @State var selectedTab: SettingsTab = .general
    @State private var movingForward: Bool = true
    @State private var hostWindow: NSWindow? = nil
    @State private var hasAppliedInitialWindowSize: Bool = false
    @Namespace private var tabIndicatorNamespace
    @State private var draftName: String = ""
    @State private var draftURL: String = ""
    @State private var draftLimitGB: String = ""
    @State private var testStatus: String? = nil
    @State private var isTestingTraffic: Bool = false

    @State private var dsDraftName: String = ""
    @State private var dsDraftKey: String = ""
    @State private var dsDraftRefTank: String = ""
    @State private var dsDraftLowAlert: String = "10"
    @State private var dsTestStatus: String? = nil
    @State private var isTestingDeepSeek: Bool = false
    @State private var selectedSourceProvider: ProviderKind = .antigravity

    private let headerBarHeight: CGFloat = 52

    var body: some View {
        VStack(spacing: 0) {
            // 頂部 Tab 列（帶滑動膠囊動畫）
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = tab == selectedTab
                    Button(action: { switchTab(to: tab) }) {
                        Text(tab.label)
                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                            .foregroundColor(active ? .white : HUDTheme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background {
                                if active {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(HUDTheme.elevatedBackground)
                                        .matchedGeometryEffect(id: "settingsActiveTabPill", in: tabIndicatorNamespace)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            .frame(height: headerBarHeight)
            .background(Color(hex: 0x131318))

            Divider().background(HUDTheme.subtleDivider)

            if state.isEphemeralShotMode {
                activeTabView(for: selectedTab)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        activeTabView(for: selectedTab)
                            .id(selectedTab)
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(with: .offset(x: movingForward ? 16 : -16, y: 0)),
                                    removal: .opacity.combined(with: .offset(x: movingForward ? -12 : 12, y: 0))
                                )
                            )
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(width: 720)
        .background(HUDTheme.windowBackground)
        .background(
            SettingsWindowAccessor { win in
                if hostWindow !== win {
                    hostWindow = win
                }
            }
        )
        .preferredColorScheme(.dark)
        .onPreferenceChange(SettingsContentHeightKey.self) { entries in
            guard let match = entries.last(where: { $0.tab == selectedTab }), match.height > 40 else { return }
            resizeWindowToFit(tabContentHeight: match.height)
        }
        .onReceive(state.$requestedSettingsTab) { req in
            guard let target = req else { return }
            state.requestedSettingsTab = nil
            switchTab(to: target)
        }
        .onAppear {
            if let active = state.settings.activeTrafficLink {
                draftName = active.name
                draftURL = active.url
                draftLimitGB = active.totalLimitGB.map { String(format: "%.0f", $0) } ?? ""
            }
            if let ds = state.settings.activeDeepSeekAccount {
                dsDraftName = ds.name
                dsDraftRefTank = ds.referenceTankAmount.map { String(format: "%.0f", $0) } ?? ""
                dsDraftLowAlert = String(format: "%.0f", ds.lowBalanceAlert)
            }
        }
    }

    @ViewBuilder
    private func activeTabView(for tab: SettingsTab) -> some View {
        Group {
            switch tab {
            case .general:
                generalTab
            case .deepseek:
                deepSeekTab
            case .traffic:
                trafficTab
            case .update:
                updateTab
            case .sources:
                sourcesTab
            }
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: SettingsContentHeightKey.self,
                    value: [TabHeightEntry(tab: tab, height: geo.size.height)]
                )
            }
        )
    }

    private func switchTab(to newTab: SettingsTab) {
        guard newTab != selectedTab else { return }
        movingForward = newTab.index >= selectedTab.index
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            selectedTab = newTab
        }
    }

    private func resizeWindowToFit(tabContentHeight: CGFloat) {
        guard !state.isEphemeralShotMode, let win = hostWindow else { return }
        let screenVisible = (win.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let titleBarHeight = max(0, win.frame.height - win.contentLayoutRect.height)
        let maxContentHeight = max(420, screenVisible.height - titleBarHeight - 64)
        let desiredContentHeight = min(maxContentHeight, max(280, ceil(headerBarHeight + 1 + tabContentHeight)))
        let targetWindowHeight = desiredContentHeight + titleBarHeight

        let currentFrame = win.frame
        guard abs(currentFrame.height - targetWindowHeight) > 1.5 else {
            hasAppliedInitialWindowSize = true
            return
        }

        // 錨定視窗頂部邊緣（maxY 不動），讓上方 Tab 按鈕位置固定不跳動，底部自然平滑伸縮
        var newOriginY = currentFrame.maxY - targetWindowHeight
        if newOriginY < screenVisible.minY + 12 {
            newOriginY = screenVisible.minY + 12
        }
        let targetFrame = NSRect(
            x: currentFrame.origin.x,
            y: newOriginY,
            width: 720,
            height: targetWindowHeight
        )

        if !hasAppliedInitialWindowSize {
            hasAppliedInitialWindowSize = true
            // 延遲至下一個 RunLoop，確保視窗已完成首次顯示與置中後再微調高度
            DispatchQueue.main.async {
                let fresh = win.frame
                let y = max(screenVisible.minY + 12, fresh.maxY - targetWindowHeight)
                win.setFrame(NSRect(x: fresh.origin.x, y: y, width: 720, height: targetWindowHeight), display: true)
            }
            return
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            ctx.allowsImplicitAnimation = true
            win.animator().setFrame(targetFrame, display: true)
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

    // MARK: - DeepSeek API Key & Balance Manager

    private var deepSeekTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: "設定 DeepSeek API Key（查詢帳戶餘額）") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("貼上你的 DeepSeek 開放平台 API Key（sk-...），金鑰會直接加密儲存在 macOS 系統鑰匙圈（Keychain）中，不會明文寫入設定檔。小工具會透過官方 /user/balance 介面讀取總餘額、充值／贈送餘額，並在本機自動累積每日消費趨勢。")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("顯示名稱（選填）").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField("例如：DeepSeek 主力", text: $dsDraftName)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("滿格基準金額（選填）").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField("如 100（留空自動取峰值）", text: $dsDraftRefTank)
                                .textFieldStyle(.roundedBorder)
                        }
                        .frame(width: 165)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("低餘額警示門檻").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField("10", text: $dsDraftLowAlert)
                                .textFieldStyle(.roundedBorder)
                        }
                        .frame(width: 110)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Key（sk-...）").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                        SecureField("sk-...", text: $dsDraftKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }

                    HStack {
                        Button("儲存至鑰匙圈並查詢餘額") {
                            saveDraftDeepSeek(createNew: state.settings.activeDeepSeekAccount == nil)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.deepseek.brandColor)
                        .disabled((dsDraftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state.settings.activeDeepSeekAccount == nil) || isTestingDeepSeek)

                        if state.settings.activeDeepSeekAccount != nil && !dsDraftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("新增為另一把金鑰帳號") {
                                saveDraftDeepSeek(createNew: true)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isTestingDeepSeek)
                        }

                        Spacer()
                        if isTestingDeepSeek {
                            ProgressView().controlSize(.small)
                        }
                    }

                    if let dsTestStatus {
                        Text(dsTestStatus)
                            .font(.system(size: 11.5))
                            .foregroundColor(HUDTheme.textSecondary)
                            .padding(.top, 2)
                    }
                }
            }

            settingsCard(title: "已儲存的 DeepSeek 帳號") {
                if state.settings.deepSeekAccounts.isEmpty {
                    Text("尚未新增任何 DeepSeek API Key。於上方貼上儲存後，即可在桌面添加 DeepSeek 餘額小工具。")
                        .font(.system(size: 12))
                        .foregroundColor(HUDTheme.textMuted)
                } else {
                    VStack(spacing: 8) {
                        ForEach(state.settings.deepSeekAccounts) { acct in
                            let isActive = state.settings.activeDeepSeekAccount?.id == acct.id
                            HStack(spacing: 10) {
                                Button(action: {
                                    state.settings.selectedDeepSeekAccountId = acct.id
                                    state.saveSettings()
                                    dsDraftName = acct.name
                                    dsDraftRefTank = acct.referenceTankAmount.map { String(format: "%.0f", $0) } ?? ""
                                    dsDraftLowAlert = String(format: "%.0f", acct.lowBalanceAlert)
                                    Task { await state.refreshDeepSeekOnly() }
                                }) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(isActive ? ProviderKind.deepseek.brandColor : HUDTheme.textMuted)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(acct.name.isEmpty ? "DeepSeek" : acct.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(HUDTheme.textPrimary)
                                        HUDPlanBadge(text: "警示 ≤ \(Int(acct.lowBalanceAlert))", color: ProviderKind.deepseek.brandColor)
                                    }
                                    Text(acct.maskedKey)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(HUDTheme.textMuted)
                                }

                                Spacer()

                                Button(action: { state.deleteDeepSeekAccount(id: acct.id) }) {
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

    private func saveDraftDeepSeek(createNew: Bool) {
        let cleanKey = dsDraftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = createNew ? UUID() : (state.settings.activeDeepSeekAccount?.id ?? UUID())
        let refVal = Double(dsDraftRefTank.trimmingCharacters(in: .whitespaces))
        let alertVal = Double(dsDraftLowAlert.trimmingCharacters(in: .whitespaces)) ?? 10.0

        isTestingDeepSeek = true
        dsTestStatus = "正在向 DeepSeek 官方介面查詢餘額…"
        state.upsertDeepSeekAccount(
            id: id,
            name: dsDraftName,
            rawAPIKey: cleanKey.isEmpty ? nil : cleanKey,
            referenceTank: refVal,
            lowAlert: alertVal,
            select: true
        )
        dsDraftKey = ""

        Task {
            await state.refreshDeepSeekOnly()
            isTestingDeepSeek = false
            let snap = state.deepSeekSnapshot
            if let err = snap.errorMessage {
                dsTestStatus = "查詢失敗：\(err)"
            } else {
                let sym = snap.currencySymbol
                dsTestStatus = "查詢成功：可用總餘額 \(Formatters.currency(snap.totalBalance, symbol: sym))（充值 \(Formatters.currency(snap.toppedUpBalance, symbol: sym)) · 贈送 \(Formatters.currency(snap.grantedBalance, symbol: sym))）"
            }
        }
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

    // MARK: - Online GitHub Repo Updater ("版本與更新")

    private var updateTab: some View {
        @ObservedObject var updater = state.updater

        return VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: "目前版本與線上更新") {
                HStack(alignment: .center, spacing: 14) {
                    ProviderIconView(provider: .overview, size: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("AI 額度 v\(updater.currentVersion)")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(HUDTheme.textPrimary)
                            HUDPlanBadge(text: "Commit \(updater.currentShortSHA)", color: ProviderKind.antigravity.brandColor)
                        }
                        let displayBundlePath = state.isDemoDataMode ? "/Applications/AI 額度.app" : Bundle.main.bundleURL.path
                        Text("執行路徑：\(displayBundlePath)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                }

                Divider().background(HUDTheme.subtleDivider)

                // 狀態區塊
                updatePhaseStatusView(updater: updater)

                // 操作按鈕列：預設主按鈕為「檢查線上更新」，僅在比對發現新版時才顯示「立即更新」主按鈕
                HStack(spacing: 10) {
                    if case .updateAvailable(_, let remote) = updater.phase {
                        Button("立即更新至 Commit \(remote.shortSHA) 並重啟") {
                            state.saveSettings()
                            Task { await updater.performUpdate(repoURL: state.settings.updateRepoURL, force: false) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.codex.brandColor)
                        .disabled(updater.isBusy)

                        Button("重新檢查") {
                            state.saveSettings()
                            Task { await updater.checkForUpdates(repoURL: state.settings.updateRepoURL) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(updater.isBusy)
                    } else {
                        Button("檢查線上更新") {
                            state.saveSettings()
                            Task { await updater.checkForUpdates(repoURL: state.settings.updateRepoURL) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.antigravity.brandColor)
                        .disabled(updater.isBusy)
                    }

                    Spacer()

                    if updater.isBusy {
                        ProgressView().controlSize(.small)
                    } else if !updater.hasUpdateAvailable {
                        Button("強制重新拉取編譯") {
                            state.saveSettings()
                            Task { await updater.performUpdate(repoURL: state.settings.updateRepoURL, force: true) }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundColor(HUDTheme.textMuted)
                        .help("即使版本相同仍強制從 GitHub 重新拉取並編譯覆蓋")
                    }
                }

                if !updater.progressLog.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(updater.progressLog.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(HUDTheme.textSecondary)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HUDTheme.elevatedBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            settingsCard(title: "更新來源與自動檢查") {
                Toggle(isOn: Binding(
                    get: { state.settings.autoCheckUpdatesOnLaunch },
                    set: { newVal in
                        state.settings.autoCheckUpdatesOnLaunch = newVal
                        state.saveSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("啟動時自動檢查 GitHub 是否有新版本")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text("僅檢查最新 Commit 編號，不會自動覆蓋安裝；發現新版時會在選單列提示你手動確認更新。")
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                    }
                }
                .toggleStyle(.switch)

                Divider().background(HUDTheme.subtleDivider)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("線上 Git 倉庫位址")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(HUDTheme.textSecondary)
                        Spacer()
                        if state.settings.updateRepoURL != AppUpdater.defaultRepoURL {
                            Button("還原預設倉庫") {
                                state.settings.updateRepoURL = AppUpdater.defaultRepoURL
                                state.saveSettings()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5))
                            .foregroundColor(ProviderKind.antigravity.brandColor)
                        }
                    }
                    TextField(AppUpdater.defaultRepoURL, text: Binding(
                        get: { state.settings.updateRepoURL },
                        set: { state.settings.updateRepoURL = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                }
            }

            settingsCard(title: "更新運作原理") {
                VStack(alignment: .leading, spacing: 6) {
                    bullet("1. 檢查版本：比對本機 App 內嵌的 Git Commit SHA 與 GitHub main 分支最新 Commit。")
                    bullet("2. 增量拉取：於 ~/Library/Application Support/AIQuota/updater-repo 透過 git fetch 增量同步最新原始碼。")
                    bullet("3. 本機編譯：呼叫系統內建 swiftc 執行 build.sh 產出全新簽章的 AI 額度.app（若編譯失敗則安全中止，絕不破壞現有程式）。")
                    bullet("4. 熱替換重啟：啟動獨立背景替換腳本，在舊程序退出後原子覆蓋原 .app 並自動重新開啟。")
                }
            }
        }
        .padding(20)
        .onAppear {
            if case .idle = updater.phase, !state.isEphemeralShotMode {
                Task { await updater.checkForUpdates(repoURL: state.settings.updateRepoURL) }
            }
        }
    }

    @ViewBuilder
    private func updatePhaseStatusView(updater: AppUpdater) -> some View {
        switch updater.phase {
        case .idle:
            Text("點擊下方「檢查線上更新」可立即比對本機與 GitHub 倉庫版本。")
                .font(.system(size: 12))
                .foregroundColor(HUDTheme.textSecondary)
        case .checking:
            HStack(spacing: 8) {
                Text("正在比對本機（\(updater.currentShortSHA)）與 GitHub 最新版本…")
                    .font(.system(size: 12))
                    .foregroundColor(HUDTheme.textSecondary)
            }
        case .upToDate(let sha):
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(ProviderKind.codex.brandColor)
                Text("目前已是最新版本（本機與線上皆為 Commit \(String(sha.prefix(7)))，無須重新拉取）")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(HUDTheme.textPrimary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ProviderKind.codex.brandColor.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .updateAvailable(let localSHA, let remote):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundColor(ProviderKind.codex.brandColor)
                    let localTag = localSHA.isEmpty ? "舊版" : String(localSHA.prefix(7))
                    Text("發現新版本：\(localTag) → \(remote.shortSHA)")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(HUDTheme.textPrimary)
                    if let dt = remote.committedAt {
                        Text("· \(Formatters.relativeTime(dt))")
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                    }
                }
                if let msg = remote.message, !msg.isEmpty {
                    Text("更新內容：\(msg)")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ProviderKind.codex.brandColor.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .pulling:
            Text("步驟 1/3：正在從 GitHub 拉取最新程式碼…")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(HUDTheme.textPrimary)
        case .building:
            Text("步驟 2/3：正在使用系統 Swift 編譯新版主程式…")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(HUDTheme.textPrimary)
        case .installing:
            Text("步驟 3/3：正在替換應用程式並重新啟動…")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(HUDTheme.textPrimary)
        case .failed(let msg):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(HUDTheme.dangerRed)
                Text(msg)
                    .font(.system(size: 11.5))
                    .foregroundColor(HUDTheme.dangerRed)
            }
        }
    }

    // MARK: - Data Sources Transparency ("資料從哪來")

    private struct SourceDetailSpec {
        var modeBadge: String
        var modeColor: Color
        var localPaths: [String]
        var localNote: String
        var networkNote: String
        var privacyNote: String
    }

    private func sourceSpec(for provider: ProviderKind) -> SourceDetailSpec {
        switch provider {
        case .antigravity:
            return SourceDetailSpec(
                modeBadge: "可選 CLI",
                modeColor: Color(hex: 0x4285F4),
                localPaths: [
                    "~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl",
                    "~/.gemini/antigravity/conversation_summaries.db"
                ],
                localNote: "唯讀解析本機對話紀錄與摘要資料庫，計算近 7 天／今日 Token、活躍會話與模型分布。",
                networkNote: "Token 統計完全離線；僅於開啟「官方額度查詢」且本機已安裝官方 CLI 時，執行 agy usage --json 讀取 Gemini 與 Claude / GPT 四項剩餘額度。",
                privacyNote: "嚴格唯讀，不修改對話檔案，亦不儲存任何登入憑證。"
            )
        case .claude:
            return SourceDetailSpec(
                modeBadge: "可選聯網",
                modeColor: Color(hex: 0xD97757),
                localPaths: [
                    "~/.claude/projects/**/*.jsonl",
                    "~/Library/Application Support/Claude/plan-usage-history.json"
                ],
                localNote: "本機統計對話 Token，並於離線或 OAuth 過期時自動讀取桌面版 plan-usage-history.json 作為 5 小時與每週限額備援。",
                networkNote: "僅在開啟官方額度授權且 Claude 桌面版執行中時，唯讀讀取鑰匙圈憑證查詢官方 OAuth 用量介面，取得精確重置倒數與各模型週限額。",
                privacyNote: "特別安全規矩：Claude 桌面版一關閉即刻停止一切檔案與網路讀取，畫面凍結變暗，重開後才自動恢復。"
            )
        case .codex:
            return SourceDetailSpec(
                modeBadge: "可選聯網",
                modeColor: Color(hex: 0x10A37F),
                localPaths: [
                    "~/.codex/sessions/**/*.jsonl",
                    "~/.codex/archived_sessions/**/*.jsonl"
                ],
                localNote: "免聯網即可從本機會話紀錄讀取 Token 與最新 rate_limits 額度快照，並依方案自動切換 Plus（5h＋每週）或 Pro（每週）版面。",
                networkNote: "開啟官方額度授權時，唯讀使用 ~/.codex/auth.json 向官方用量介面同步即時額度與重置時間。",
                privacyNote: "只讀不改、不幫第三方工具續登，也不保存或外傳任何憑證。"
            )
        case .deepseek:
            return SourceDetailSpec(
                modeBadge: "唯讀查詢",
                modeColor: Color(hex: 0x4D6BFE),
                localPaths: [
                    "~/.dsh/sessions/（支援 DSH_HOME）",
                    "~/Library/Application Support/AIQuota/deepseek-ledger.json"
                ],
                localNote: "會話與 Token 唯讀自本機 DeepSeek Harness；每日花費趨勢由每次查詢的餘額差值自動記帳（自動排除充值增加）。",
                networkNote: "僅向 DeepSeek 官方介面 GET https://api.deepseek.com/user/balance 發出唯讀餘額查詢請求。",
                privacyNote: "API Key 直接加密存於 macOS 系統鑰匙圈（com.local.aiquota.deepseek），絕不以明文寫入設定檔。"
            )
        case .grokbot:
            return SourceDetailSpec(
                modeBadge: "純本機",
                modeColor: Color(hex: 0x10A37F),
                localPaths: [
                    "~/Library/Application Support/Grok Bot/sand-client-persistence/*.blob"
                ],
                localNote: "唯讀解碼 Base32 檔名之本機 JSON 快取（weekly-usage.cache、roster.last-roster 與 transcript.replicas.*），顯示每週共用額度、加贈餘額與近 7 天互動趨勢。",
                networkNote: "完全不發送任何網路請求，隨 Grok Bot 桌面版自動更新快取。",
                privacyNote: "零聯網、零風險，不觸碰任何登入憑證、密鑰或瀏覽器 Cookie。"
            )
        case .traffic:
            return SourceDetailSpec(
                modeBadge: "自訂網址",
                modeColor: Color(hex: 0x06B6D4),
                localPaths: [
                    "~/Library/Application Support/AIQuota/settings.json"
                ],
                localNote: "查詢網址與套餐上限僅儲存在本機設定檔，不會同步至任何外部伺服器。",
                networkNote: "僅向使用者自行填入的流量查詢連結對應介面（如 BillionConnect /api/buyer/usage/new/trip）發送唯讀查詢。",
                privacyNote: "只查詢使用者主動設定的網址，不附帶任何額外追蹤標頭或裝置識別碼。"
            )
        case .overview:
            return SourceDetailSpec(
                modeBadge: "純本機",
                modeColor: Color(hex: 0x10A37F),
                localPaths: [
                    "彙總 Antigravity、Claude、Codex、DeepSeek Harness 本機會話資料"
                ],
                localNote: "即時聚合各家本機 Token 與會話統計，產生近 7 天圓環占比與年度熱力圖。",
                networkNote: "完全不聯網。",
                privacyNote: "所有彙總計算皆於記憶體內即時完成，絕不上傳任何使用紀錄。"
            )
        }
    }

    private var sourcesTab: some View {
        let spec = sourceSpec(for: selectedSourceProvider)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                // 左側可捲動精簡清單：支援軟體再多也不撐高視窗
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(ProviderKind.allCases) { prov in
                            let isSelected = prov == selectedSourceProvider
                            let itemSpec = sourceSpec(for: prov)
                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    selectedSourceProvider = prov
                                }
                            }) {
                                HStack(spacing: 8) {
                                    ProviderIconView(provider: prov, size: 19)
                                    Text(prov.displayName)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                        .foregroundColor(isSelected ? HUDTheme.textPrimary : HUDTheme.textSecondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(itemSpec.modeBadge)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(isSelected ? itemSpec.modeColor : HUDTheme.textMuted)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(isSelected ? itemSpec.modeColor.opacity(0.16) : Color.white.opacity(0.05))
                                        .clipShape(Capsule())
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(isSelected ? HUDTheme.elevatedBackground : Color.clear)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(isSelected ? Color.white.opacity(0.12) : Color.clear, lineWidth: 0.8)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .frame(width: 222, height: 344)
                .background(HUDTheme.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // 右側結構化詳情卡
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ProviderIconView(provider: selectedSourceProvider, size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Text(selectedSourceProvider.displayName)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(HUDTheme.textPrimary)
                                HUDPlanBadge(text: spec.modeBadge, color: spec.modeColor)
                            }
                            Text(selectedSourceProvider.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundColor(HUDTheme.textMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                    }

                    Divider().background(HUDTheme.subtleDivider)

                    // 1. 本機資料路徑
                    VStack(alignment: .leading, spacing: 5) {
                        Label("本機資料來源", systemImage: "folder")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(HUDTheme.textSecondary)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(spec.localPaths, id: \.self) { path in
                                Text(path)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(HUDTheme.textPrimary.opacity(0.88))
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.white.opacity(0.05))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                        Text(spec.localNote)
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // 2. 網路行為
                    VStack(alignment: .leading, spacing: 4) {
                        Label("網路行為", systemImage: "network")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(HUDTheme.textSecondary)
                        Text(spec.networkNote)
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)

                    // 3. 隱私與安全保障底條
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(hex: 0x10A37F))
                            .padding(.top, 1)
                        Text(spec.privacyNote)
                            .font(.system(size: 10.5))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: 0x10A37F, opacity: 0.09))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color(hex: 0x10A37F, opacity: 0.22), lineWidth: 0.8))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 344, maxHeight: 344, alignment: .topLeading)
                .background(HUDTheme.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.textMuted)
                Text("共支援 \(ProviderKind.allCases.count) 項小工具 · 所有本機檔案皆採嚴格唯讀模式，絕不修改原軟體設定或外傳資料。")
                    .font(.system(size: 10.5))
                    .foregroundColor(HUDTheme.textMuted)
            }
            .padding(.horizontal, 4)
        }
        .padding(18)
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
