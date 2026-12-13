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
        case .general: return L("一般與授權", "常规与授权", "General")
        case .deepseek: return "DeepSeek"
        case .traffic: return L("流量連結", "流量链接", "Traffic")
        case .update: return L("版本更新", "版本更新", "Updates")
        case .sources: return L("資料來源", "数据来源", "Sources")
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
    @State private var draftLinkId: UUID? = nil
    @State private var draftName: String = ""
    @State private var draftURL: String = ""
    @State private var draftLimitGB: String = ""
    @State private var testStatus: String? = nil
    @State private var isTestingTraffic: Bool = false

    @State private var dsDraftAccountId: UUID? = nil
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
                Button(L("編輯桌面小工具", "编辑桌面小组件", "Edit Widgets")) { onEnterEditMode() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(L("添加小工具", "添加小组件", "Add Widget")) { onOpenGallery() }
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
            loadTrafficDraft(from: state.settings.activeTrafficLink)
            loadDeepSeekDraft(from: state.settings.activeDeepSeekAccount)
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
            settingsCard(title: L("官方額度查詢授權", "官方额度查询授权", "Official Quota Sync")) {
                Toggle(isOn: Binding(
                    get: { state.settings.allowOfficialQuotaFetch },
                    set: { newVal in
                        state.settings.allowOfficialQuotaFetch = newVal
                        if !newVal {
                            state.invalidateClaudeWork()
                        }
                        state.saveSettings()
                        Task { await state.refreshAll() }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("允許連線官方伺服器查詢 Claude / Codex 額度", "允许连接官方服务器查询 Claude / Codex 额度", "Allow official server sync for Claude / Codex quotas"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("本軟體嚴格唯讀不改，不保存也不外傳你的登入憑證，也不自動續登。關閉時僅讀取本機日誌（Codex 仍可從本機日誌顯示上次會話額度）。", "本软件严格只读不改，不保存也不外传你的登录凭证，也不自动续登。关闭时仅读取本地日志（Codex 仍可从本地日志显示上次会话额度）。", "Strictly read-only. Credentials are never stored, sent externally, or refreshed. When off, only local logs are read."))
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 12)
                }
                .toggleStyle(.switch)

                if state.settings.allowOfficialQuotaFetch {
                    HStack {
                        Text(L("Claude 額度來源", "Claude 额度来源", "Claude quota source"))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { state.settings.claudeDesktopOnly },
                            set: { desktopOnly in
                                state.settings.claudeDesktopOnly = desktopOnly
                                state.invalidateClaudeWork()
                                state.saveSettings()
                                Task { await state.refreshClaudeOnly() }
                            }
                        )) {
                            Text(L("自動", "自动", "Auto")).tag(false)
                            Text(L("僅 Desktop", "仅 Desktop", "Desktop only")).tag(true)
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 206)
                    }
                    Text(state.settings.claudeDesktopOnly
                         ? L("僅讀取 Desktop 寫入的歷史紀錄，可能落後於使用量頁面。", "仅读取 Desktop 写入的历史记录，可能落后于使用量页面。", "Reads only Desktop history. It may lag behind the Usage page.")
                         : L("背景優先讀取 Desktop。紀錄滿 20 分鐘、已跨週重置或缺少額度時，才查 Claude Code。按卡片 ↻ 可手動查詢，限流期間只讀本機。", "后台优先读取 Desktop。记录满 20 分钟、已过每周重置时间或缺少额度时，才查 Claude Code。点击卡片 ↻ 可手动查询，限流期间只读本地。", "Auto checks Claude Code only when Desktop readings are missing, 20 minutes old or from before a known weekly reset. Click ↻ on the card to check manually. During rate limits, only local data is read."))
                        .font(.caption).foregroundColor(HUDTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Text(L("啟動與背景刷新不會彈出鑰匙圈視窗。如需授權，請點該卡片的 ↻。", "启动与后台刷新不会弹出钥匙串窗口。如需授权，请点对应卡片的 ↻。", "Startup and background refresh are silent. Click ↻ on a card to authorize Keychain access."))
                    .font(.caption).foregroundColor(HUDTheme.textSecondary).fixedSize(horizontal: false, vertical: true)

                Divider().background(HUDTheme.subtleDivider)

                HStack(spacing: 8) {
                    Circle()
                        .fill(state.isClaudeDesktopRunning ? Color(hex: 0x22C55E) : Color.white.opacity(0.35))
                        .frame(width: 8, height: 8)
                    Text(state.isClaudeDesktopRunning
                         ? L("Claude 桌面版執行中：正常讀取 Claude 資料", "Claude 桌面版运行中：正常读取 Claude 数据", "Claude Desktop running: reading Claude data normally")
                         : L("Claude 桌面版未執行：已依規矩停止一切 Claude 讀取並凍結數值", "Claude 桌面版未运行：已按规则停止一切 Claude 读取并冻结数值", "Claude Desktop closed: all reads paused & values frozen"))
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)
                }
            }

            settingsCard(title: L("顯示與更新", "显示与更新", "Display & Refresh")) {
                HStack {
                    Text(L("介面語言", "界面语言", "Language"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { state.settings.language },
                        set: { newVal in
                            state.setLanguage(newVal)
                        }
                    )) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.pickerLabel).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                Divider().background(HUDTheme.subtleDivider)

                Toggle(isOn: Binding(
                    get: { state.settings.includeCacheReads },
                    set: { newVal in
                        state.settings.includeCacheReads = newVal
                        state.saveSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Token 統計預設包含快取讀取（Cache Read）", "Token 统计默认包含缓存读取（Cache Read）", "Include Cache Reads in Token Totals"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("關閉時僅計算非快取輸入、快取建立與輸出 Token。", "关闭时仅计算非缓存输入、缓存写入与输出 Token。", "When off, counts only uncached input, cache write, and output tokens."))
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 12)
                }
                .toggleStyle(.switch)

                Divider().background(HUDTheme.subtleDivider)

                HStack {
                    Text(L("小工具背景材質", "小组件背景材质", "Widget Surface"))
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
                    .labelsHidden()
                    .fixedSize()
                }

                Divider().background(HUDTheme.subtleDivider)

                HStack {
                    Text(L("額度條顯示樣式", "额度条显示样式", "Quota Bar Style"))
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
                    .labelsHidden()
                    .fixedSize()
                }

                Divider().background(HUDTheme.subtleDivider)

                HStack {
                    Text(L("自動重新整理間隔", "自动刷新间隔", "Auto-Refresh Interval"))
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
                        Text(L("1 分鐘", "1 分钟", "1m")).tag(60)
                        Text(L("5 分鐘", "5 分钟", "5m")).tag(300)
                        Text(L("10 分鐘", "10 分钟", "10m")).tag(600)
                        Text(L("15 分鐘", "15 分钟", "15m")).tag(900)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            settingsCard(title: L("Claude Ready 安全哨兵", "Claude Ready 安全哨兵", "Claude Ready Guard")) {
                Toggle(isOn: Binding(
                    get: { state.settings.claudeReadyAutoCheckOnNetworkChange },
                    set: { newVal in
                        state.settings.claudeReadyAutoCheckOnNetworkChange = newVal
                        state.saveSettings()
                        state.updateClaudeReadyNetworkMonitor()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("切換網路或代理節點時自動重新檢測", "切换网络或代理节点时自动重新检测", "Auto-check when network or proxy changes"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("透過系統 NWPathMonitor 監聽網路異動，僅於切網時輕量自檢，平時不額外發送請求。", "通过系统 NWPathMonitor 监听网络变动，仅在切网时轻量自检，平时不额外发送请求。", "Uses native NWPathMonitor to run a lightweight check only after network switches."))
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 12)
                }
                .toggleStyle(.switch)

                Divider().background(HUDTheme.subtleDivider)

                Toggle(isOn: Binding(
                    get: { state.settings.claudeReadyNotifyOnRisk },
                    set: { newVal in
                        state.settings.claudeReadyNotifyOnRisk = newVal
                        state.saveSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("出口漂移或落入受限地區時發送系統通知", "出口漂移或落入受限地区时发送系统通知", "Notify on restricted egress or country drift"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("偵測到受限國家、Cloudflare 攔截或跨國出口漂移時，第一時間透過 macOS 通知提醒。", "检测到受限国家、Cloudflare 拦截或跨国出口漂移时，第一时间通过 macOS 通知提醒。", "Sends a macOS alert when egress hits a blocked region, CF shield, or country drift."))
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 12)
                }
                .toggleStyle(.switch)
            }

            settingsCard(title: L("任務膠囊", "任务胶囊", "Task Capsule")) {
                Toggle(isOn: Binding(
                    get: { state.settings.taskCapsuleEnabled },
                    set: { newVal in
                        state.settings.taskCapsuleEnabled = newVal
                        state.saveSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("啟用任務膠囊（完成提醒、問卷與單次拒絕）", "启用任务胶囊（完成提醒、问卷与单次拒绝）", "Enable Task Capsule (completions, questions, one-time denial)"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("關閉時停止本機接收器、監看、面板與提示音，用量監視照常運作。監看、Grok Bot 與遠端桌面擷取每次啟動預設關閉，請從選單列「任務膠囊」開啟。", "关闭时停止本地接收器、监看、面板与提示音，用量监视照常运作。监看、Grok Bot 与远程桌面截取每次启动默认关闭，请从菜单栏「任务胶囊」开启。", "Turning it off stops the local receiver, watchers, panel and sounds; usage monitoring keeps running. Watching, Grok Bot and capture permission reset to off on every launch — use the menu bar “Task Capsule” submenu."))
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 12)
                }
                .toggleStyle(.switch)

                Divider().background(HUDTheme.subtleDivider)

                VStack(alignment: .leading, spacing: 6) {
                    bullet(L("唯讀解析 Codex、Claude Code、DeepSeek Harness 與 Antigravity 的本機紀錄；Antigravity 只分析私有暫存副本。只讀到歷史時僅提醒並提供回原程式入口。", "只读解析 Codex、Claude Code、DeepSeek Harness 与 Antigravity 的本地记录；Antigravity 只分析私有临时副本。只读到历史时仅提醒并提供回原程序入口。", "Reads local Codex, Claude Code, DeepSeek Harness and Antigravity logs read-only (Antigravity via a private temporary copy). History alone only reminds you and offers a way back to the app."))
                    bullet(L("可提交的問卷只來自本機 aq_ask、相容 Hook 或 Grok 原生表單；一般權限只能單次拒絕或回原程式，不會自動核准。", "可提交的问卷只来自本地 aq_ask、兼容 Hook 或 Grok 原生表单；一般权限只能单次拒绝或回原程序，不会自动批准。", "Submittable questions only come from local aq_ask, compatible Hooks or Grok native forms. Permissions can only be denied once or handed back — never auto-approved."))
                    bullet(L("不使用官方 Remote Control 或雲端硬碟，不讀取憑據，不上傳對話；通道限本機同一使用者。", "不使用官方 Remote Control 或云端硬盘，不读取凭据，不上传对话；通道限本地同一用户。", "No vendor Remote Control or cloud drive, no credentials, no uploads; the channel is local to your user account."))
                }
            }

            settingsCard(title: L("桌面互動說明", "桌面交互说明", "Desktop Tips")) {
                VStack(alignment: .leading, spacing: 6) {
                    bullet(L("直接按住桌面小工具即可拖曳；靠近其他小工具（保留 16 pt 縫隙）或螢幕邊緣時自動磁吸對齊並輕震觸控板。", "直接按住桌面小组件即可拖拽；靠近其他小组件（保留 16 pt 缝隙）或屏幕边缘时自动磁吸对齐并轻震触控板。", "Drag any desktop widget directly; it snaps cleanly to edges and neighbors (16 pt gap) with haptic feedback."))
                    bullet(L("拖曳時按住 ⌥ (Option) 鍵可暫時取消磁吸，自由擺放。", "拖拽时按住 ⌥ (Option) 键可暂时取消磁吸，自由摆放。", "Hold ⌥ (Option) while dragging to temporarily disable snapping."))
                    bullet(L("進入「編輯模式」後所有小工具浮至最前，可移除或切換小／中／大尺寸，按 Esc 或「完成」退出。", "进入「编辑模式」后所有小组件浮至最前，可移除或切换小／中／大尺寸，按 Esc 或「完成」退出。", "Edit Mode brings widgets to the front to resize (S/M/L) or remove; press Esc or Done to exit."))
                    bullet(L("點擊小工具左上角圖示可看詳情；點擊「Token 總覽」左上角圖示開啟完整用量匯總視窗。", "点击小组件左上角图标可看详情；点击「Token 总览」左上角图标打开完整用量汇总窗口。", "Click a card's top-left icon for details, or click Overview's icon to open Usage Summary."))
                }
            }
        }
        .padding(20)
    }

    // MARK: - DeepSeek API Key & Balance Manager

    private var deepSeekTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: L("設定 DeepSeek API Key（查詢帳戶餘額）", "设置 DeepSeek API Key（查询账户余额）", "DeepSeek API Key (Balance Query)")) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("貼上你的 DeepSeek 開放平台 API Key（sk-...），金鑰會直接加密儲存在 macOS 系統鑰匙圈（Keychain）中，不會明文寫入設定檔。小工具會透過官方 /user/balance 介面讀取總餘額、充值／贈送餘額，並在本機自動累積每日消費趨勢。", "粘贴你的 DeepSeek 开放平台 API Key（sk-...），密钥会直接加密存储在 macOS 系统钥匙串（Keychain）中，不会明文写入配置文件。小组件会通过官方 /user/balance 接口读取总余额、充值／赠送余额，并在本地自动累计每日消费趋势。", "Paste your DeepSeek API Key (sk-...). It is stored securely in macOS Keychain (never in plaintext). Reads /user/balance (read-only) and tracks daily spend deltas locally."))
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("顯示名稱（選填）", "显示名称（选填）", "Label (optional)")).font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField(L("例如：DeepSeek 主力", "例如：DeepSeek 主力", "e.g. DeepSeek Main"), text: $dsDraftName)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("滿格基準金額（選填）", "满格基准金额（选填）", "Full Bar Ref (optional)")).font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField(L("如 100（留空自動取峰值）", "如 100（留空自动取峰值）", "e.g. 100 (auto if blank)"), text: $dsDraftRefTank)
                                .textFieldStyle(.roundedBorder)
                        }
                        .frame(width: 175)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("低餘額警示門檻", "低余额预警门槛", "Low Alert")).font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField("10", text: $dsDraftLowAlert)
                                .textFieldStyle(.roundedBorder)
                        }
                        .frame(width: 110)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Key (sk-...)").font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                        SecureField("sk-...", text: $dsDraftKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }

                    HStack {
                        Button(L("儲存至鑰匙圈並查詢餘額", "保存至钥匙串并查询余额", "Save to Keychain & Fetch")) {
                            saveDraftDeepSeek(createNew: state.settings.activeDeepSeekAccount == nil)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.deepseek.brandColor)
                        .disabled((dsDraftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state.settings.activeDeepSeekAccount == nil) || isTestingDeepSeek)

                        if state.settings.activeDeepSeekAccount != nil && !dsDraftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button(L("新增為另一把金鑰帳號", "新增为另一把密钥账号", "Add as New Account")) {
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

            settingsCard(title: L("已儲存的 DeepSeek 帳號", "已保存的 DeepSeek 账号", "Saved DeepSeek Accounts")) {
                if state.settings.deepSeekAccounts.isEmpty {
                    Text(L("尚未新增任何 DeepSeek API Key。於上方貼上儲存後，即可在桌面添加 DeepSeek 餘額小工具。", "尚未添加任何 DeepSeek API Key。在上方粘贴保存后，即可在桌面添加 DeepSeek 余额小组件。", "No DeepSeek API key saved yet. Paste and save one above to enable the DeepSeek widget."))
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
                                    loadDeepSeekDraft(from: acct)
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
                                        HUDPlanBadge(text: L("警示 ≤ \(Formatters.editableDecimal(acct.lowBalanceAlert))", "预警 ≤ \(Formatters.editableDecimal(acct.lowBalanceAlert))", "Alert ≤ \(Formatters.editableDecimal(acct.lowBalanceAlert))"), color: ProviderKind.deepseek.brandColor)
                                    }
                                    Text(acct.maskedKey)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(HUDTheme.textMuted)
                                }

                                Spacer()

                                Button(action: {
                                    guard state.deleteDeepSeekAccount(id: acct.id) else {
                                        dsTestStatus = L("鑰匙圈未能刪除金鑰，已保留帳號設定", "钥匙串未能删除密钥，已保留账号设置", "Keychain deletion failed. Account settings were kept.")
                                        return
                                    }
                                    loadDeepSeekDraft(from: state.settings.activeDeepSeekAccount)
                                }) {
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

    private func loadDeepSeekDraft(from acct: DeepSeekAccountConfig?) {
        dsDraftKey = ""
        dsDraftAccountId = acct?.id
        dsTestStatus = nil
        isTestingDeepSeek = false
        if let acct {
            dsDraftName = acct.name
            dsDraftRefTank = acct.referenceTankAmount.map { Formatters.editableDecimal($0) } ?? ""
            dsDraftLowAlert = Formatters.editableDecimal(acct.lowBalanceAlert)
        } else {
            dsDraftName = ""
            dsDraftRefTank = ""
            dsDraftLowAlert = "10"
        }
    }

    private func saveDraftDeepSeek(createNew: Bool) {
        let cleanKey = dsDraftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeId = state.settings.activeDeepSeekAccount?.id
        // 若草稿綁定的帳號與目前選中帳號不一致，保護目標帳號不被舊草稿金鑰誤覆寫
        let targetId: UUID
        if createNew {
            targetId = UUID()
        } else if let boundId = dsDraftAccountId, boundId == activeId {
            targetId = boundId
        } else {
            targetId = activeId ?? UUID()
        }
        let keyToWrite: String? = (createNew || dsDraftAccountId == nil || dsDraftAccountId == targetId)
            ? (cleanKey.isEmpty ? nil : cleanKey)
            : nil

        let refVal = AppSettings.sanitizeOptionalPositive(Double(dsDraftRefTank.trimmingCharacters(in: .whitespaces)))
        let alertVal = AppSettings.sanitizeNonNegative(Double(dsDraftLowAlert.trimmingCharacters(in: .whitespaces)), fallback: 10.0)

        let saveResult = state.upsertDeepSeekAccount(
            id: targetId,
            name: dsDraftName,
            rawAPIKey: keyToWrite,
            referenceTank: refVal,
            lowAlert: alertVal,
            select: true,
            autoRefresh: false
        )

        switch saveResult {
        case .failure(let err):
            isTestingDeepSeek = false
            dsTestStatus = err.localizedDescription
            return
        case .success(let savedCfg):
            dsDraftAccountId = savedCfg.id
            dsDraftRefTank = savedCfg.referenceTankAmount.map { Formatters.editableDecimal($0) } ?? ""
            dsDraftLowAlert = Formatters.editableDecimal(savedCfg.lowBalanceAlert)
            dsDraftKey = ""
        }

        isTestingDeepSeek = true
        dsTestStatus = L("正在向 DeepSeek 官方介面查詢餘額…", "正在向 DeepSeek 官方接口查询余额…", "Querying DeepSeek balance…")
        let requestedId = targetId
        Task {
            let outcome = await state.refreshDeepSeekOnly()
            guard dsDraftAccountId == requestedId else { return }
            isTestingDeepSeek = false
            switch outcome {
            case .superseded:
                return
            case .applied(let snap):
                if let err = snap.errorMessage {
                    dsTestStatus = L("查詢失敗：\(err)", "查询失败：\(err)", "Query failed: \(err)")
                } else {
                    let sym = snap.currencySymbol
                    dsTestStatus = L(
                        "查詢成功：可用總餘額 \(Formatters.currency(snap.totalBalance, symbol: sym))（充值 \(Formatters.currency(snap.toppedUpBalance, symbol: sym)) · 贈送 \(Formatters.currency(snap.grantedBalance, symbol: sym))）",
                        "查询成功：可用总余额 \(Formatters.currency(snap.totalBalance, symbol: sym))（充值 \(Formatters.currency(snap.toppedUpBalance, symbol: sym)) · 赠送 \(Formatters.currency(snap.grantedBalance, symbol: sym))）",
                        "Success: Balance \(Formatters.currency(snap.totalBalance, symbol: sym)) (Top-up \(Formatters.currency(snap.toppedUpBalance, symbol: sym)) · Granted \(Formatters.currency(snap.grantedBalance, symbol: sym)))"
                    )
                }
            }
        }
    }

    // MARK: - Traffic Link Manager

    private var trafficTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: L("新增或更新流量查詢連結", "新增或更新流量查询链接", "Add or Update Usage Query Link")) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: L("貼上你的 eSIM／漫遊流量查詢網址（原生支援 BillionConnect / Trip 格式如 https://flow-consumer-center.billionconnect.com/usageq/trip/zh-tw?token=...，亦相容一般 JSON／網頁 GB 數值）。", "粘贴你的 eSIM／漫游流量查询网址（原生支持 BillionConnect / Trip 格式如 https://flow-consumer-center.billionconnect.com/usageq/trip/zh-tw?token=...，也兼容一般 JSON／网页 GB 数值）。", "Paste your eSIM / roaming usage URL (native BillionConnect / Trip support, plus generic JSON/HTML GB fallback)."))
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("顯示名稱（選填）", "显示名称（选填）", "Label (optional)")).font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField(L("例如：中國漫遊 eSIM", "例如：中国漫游 eSIM", "e.g. Travel eSIM"), text: $draftName)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("套餐總量上限 GB（選填）", "套餐总量上限 GB（选填）", "Plan Cap GB (optional)")).font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                            TextField(L("例如：50（留空僅顯示已用量）", "例如：50（留空仅显示已用量）", "e.g. 50 (optional)"), text: $draftLimitGB)
                                .textFieldStyle(.roundedBorder)
                        }
                        .frame(width: 190)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("查詢連結 URL", "查询链接 URL", "Query URL")).font(.system(size: 10.5)).foregroundColor(HUDTheme.textMuted)
                        TextField("https://flow-consumer-center.billionconnect.com/usageq/trip/zh-tw?token=...", text: $draftURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }

                    HStack {
                        Button(L("儲存為新連結並查詢", "保存为新链接并查询", "Save New & Fetch")) {
                            saveDraftTraffic(createNew: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.traffic.brandColor)
                        .disabled(draftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTestingTraffic)

                        if state.settings.activeTrafficLink != nil {
                            Button(L("更新目前選用連結", "更新当前选用链接", "Update Selected")) {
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

            settingsCard(title: L("已儲存的流量連結", "已保存的流量链接", "Saved Usage Links")) {
                if state.settings.trafficLinks.isEmpty {
                    Text(L("尚未新增任何流量查詢連結。貼上上方網址即可啟用「流量使用」小工具。", "尚未添加任何流量查询链接。粘贴上方网址即可启用「流量使用」小组件。", "No usage links saved yet. Paste a URL above to enable the Traffic widget."))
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
                                    loadTrafficDraft(from: link)
                                    Task { await state.refreshTrafficOnly() }
                                }) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(isActive ? ProviderKind.traffic.brandColor : HUDTheme.textMuted)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(link.name.isEmpty ? L("未命名流量", "未命名流量", "Untitled Link") : link.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(HUDTheme.textPrimary)
                                        if let lim = link.totalLimitGB, lim > 0 {
                                            HUDPlanBadge(text: L("上限 \(Formatters.dataGB(lim))", "上限 \(Formatters.dataGB(lim))", "Cap \(Formatters.dataGB(lim))"), color: ProviderKind.traffic.brandColor)
                                        }
                                    }
                                    Text(maskedURL(link.url))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(HUDTheme.textMuted)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button(action: {
                                    let deletingActive = (state.settings.activeTrafficLink?.id == link.id) || (draftLinkId == link.id)
                                    state.deleteTrafficLink(id: link.id)
                                    if deletingActive {
                                        loadTrafficDraft(from: state.settings.activeTrafficLink)
                                    }
                                }) {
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

    private func loadTrafficDraft(from link: TrafficLinkConfig?) {
        draftLinkId = link?.id
        testStatus = nil
        isTestingTraffic = false
        if let link {
            draftName = link.name
            draftURL = link.url
            draftLimitGB = link.totalLimitGB.map { Formatters.editableDecimal($0) } ?? ""
        } else {
            draftName = ""
            draftURL = ""
            draftLimitGB = ""
        }
    }

    private func saveDraftTraffic(createNew: Bool) {
        let cleanURL = draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return }
        let activeId = state.settings.activeTrafficLink?.id
        // 若是更新目前選用連結，核對草稿 ID 必須與目前選用連結一致，防止刪除後舊草稿誤覆寫下一筆連結
        let id: UUID
        if createNew {
            id = UUID()
        } else if let boundId = draftLinkId, boundId == activeId {
            id = boundId
        } else if draftLinkId == nil, let activeId {
            id = activeId
        } else {
            loadTrafficDraft(from: state.settings.activeTrafficLink)
            testStatus = L("連結已變更，已重新載入目前選用連結，請確認後再儲存。", "链接已变更，已重新加载当前选用链接，请确认后再保存。", "Selection changed; reloaded current link. Review before saving.")
            return
        }
        let limitVal = AppSettings.sanitizeOptionalPositive(Double(draftLimitGB.trimmingCharacters(in: .whitespaces)))
        let cfg = TrafficLinkConfig(
            id: id,
            name: draftName.trimmingCharacters(in: .whitespaces),
            url: cleanURL,
            totalLimitGB: limitVal
        )
        draftLinkId = cfg.id
        draftLimitGB = cfg.totalLimitGB.map { Formatters.editableDecimal($0) } ?? ""
        isTestingTraffic = true
        testStatus = L("正在查詢流量資料…", "正在查询流量数据…", "Fetching usage data…")
        state.upsertTrafficLink(cfg, select: true, autoRefresh: false)
        let requestedId = cfg.id
        Task {
            let outcome = await state.refreshTrafficOnly()
            guard draftLinkId == requestedId else { return }
            isTestingTraffic = false
            switch outcome {
            case .superseded:
                return
            case .applied(let t):
                if let err = t.errorMessage {
                    testStatus = L("查詢失敗：\(err)", "查询失败：\(err)", "Query failed: \(err)")
                } else {
                    let st1 = L10n.localizedTrafficStatus(t.eSimStatusLabel)
                    let st2 = t.packageStatusLabel.isEmpty ? "" : " · \(L10n.localizedTrafficStatus(t.packageStatusLabel))"
                    testStatus = L("查詢成功：已用 \(Formatters.dataGB(t.totalUsedGB))（\(st1)\(st2)）", "查询成功：已用 \(Formatters.dataGB(t.totalUsedGB))（\(st1)\(st2)）", "Success: Used \(Formatters.dataGB(t.totalUsedGB)) (\(st1)\(st2))")
                }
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
            settingsCard(title: L("目前版本與線上更新", "当前版本与在线更新", "Current Version & Updates")) {
                HStack(alignment: .center, spacing: 14) {
                    ProviderIconView(provider: .overview, size: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("\(L("AI 額度", "AI 额度", "AI Quota")) v\(updater.currentVersion)")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(HUDTheme.textPrimary)
                            HUDPlanBadge(text: "Commit \(updater.currentShortSHA)", color: ProviderKind.antigravity.brandColor)
                        }
                        let displayBundlePath = state.isDemoDataMode ? "/Applications/AI 額度.app" : Bundle.main.bundleURL.path
                        Text("\(L("執行路徑：", "运行路径：", "App Path: "))\(displayBundlePath)")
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
                        Button(L("立即更新至 Commit \(remote.shortSHA) 並重啟", "立即更新至 Commit \(remote.shortSHA) 并重启", "Update to \(remote.shortSHA) & Relaunch")) {
                            state.saveSettings()
                            Task { await updater.performUpdate(repoURL: remote.repoURL, expectedSHA: remote.sha, force: false) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.codex.brandColor)
                        .disabled(updater.isBusy)

                        Button(L("重新檢查", "重新检查", "Recheck")) {
                            state.saveSettings()
                            Task { await updater.checkForUpdates(repoURL: state.settings.updateRepoURL) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(updater.isBusy)
                    } else {
                        Button(L("檢查線上更新", "检查在线更新", "Check for Updates")) {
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
                        Button(L("強制重新拉取編譯", "强制重新拉取编译", "Force Rebuild")) {
                            state.saveSettings()
                            Task { await updater.performUpdate(repoURL: state.settings.updateRepoURL, force: true) }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundColor(HUDTheme.textMuted)
                        .help(L("即使版本相同仍強制從 GitHub 重新拉取並編譯覆蓋", "即使版本相同仍强制从 GitHub 重新拉取并编译覆盖", "Force pull & rebuild from GitHub even if up to date"))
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

            settingsCard(title: L("更新來源與自動檢查", "更新来源与自动检查", "Update Source & Auto-Check")) {
                Toggle(isOn: Binding(
                    get: { state.settings.autoCheckUpdatesOnLaunch },
                    set: { newVal in
                        state.settings.autoCheckUpdatesOnLaunch = newVal
                        state.saveSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("啟動時自動檢查 GitHub 是否有新版本", "启动时自动检查 GitHub 是否有新版本", "Check GitHub for updates on launch"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(HUDTheme.textPrimary)
                        Text(L("僅檢查最新 Commit 編號，不會自動覆蓋安裝；發現新版時會在選單列提示你手動確認更新。", "仅检查最新 Commit 编号，不会自动覆盖安装；发现新版时会在菜单栏提示你手动确认更新。", "Checks the latest commit SHA only; notifies in the menu bar without auto-installing."))
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 12)
                }
                .toggleStyle(.switch)

                Divider().background(HUDTheme.subtleDivider)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("線上 Git 倉庫位址", "在线 Git 仓库地址", "Git Repository URL"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(HUDTheme.textSecondary)
                        Spacer()
                        if state.settings.updateRepoURL != AppUpdater.defaultRepoURL {
                            Button(L("還原預設倉庫", "还原默认仓库", "Reset Default")) {
                                state.settings.updateRepoURL = AppUpdater.defaultRepoURL
                                state.updater.invalidateIfRepoChanged(AppUpdater.defaultRepoURL)
                                state.saveSettings()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5))
                            .foregroundColor(ProviderKind.antigravity.brandColor)
                            .disabled(updater.isActivelyUpdating)
                        }
                    }
                    TextField(AppUpdater.defaultRepoURL, text: Binding(
                        get: { state.settings.updateRepoURL },
                        set: { newVal in
                            state.settings.updateRepoURL = newVal
                            state.updater.invalidateIfRepoChanged(newVal)
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .disabled(updater.isActivelyUpdating)
                }
            }

            settingsCard(title: L("更新運作原理", "更新运作原理", "How Updates Work")) {
                VStack(alignment: .leading, spacing: 6) {
                    bullet(L("1. 檢查版本：比對本機 App 內嵌的 Git Commit SHA 與 GitHub main 分支最新 Commit。", "1. 检查版本：比对本地 App 内嵌的 Git Commit SHA 与 GitHub main 分支最新 Commit。", "1. Version check: Compares embedded Git Commit SHA with GitHub main HEAD."))
                    bullet(L("2. 增量拉取：於 ~/Library/Application Support/AIQuota/updater-repo 透過 git fetch 增量同步最新原始碼。", "2. 增量拉取：在 ~/Library/Application Support/AIQuota/updater-repo 通过 git fetch 增量同步最新源码。", "2. Incremental fetch: Syncs source into ~/Library/Application Support/AIQuota/updater-repo."))
                    bullet(L("3. 本機編譯：呼叫系統內建 swiftc 執行 build.sh 產出全新簽章的 AI 額度.app（若編譯失敗則安全中止，絕不破壞現有程式）。", "3. 本地编译：调用系统内置 swiftc 执行 build.sh 产出全新签名的 AI 额度.app（编译失败则安全中止，绝不破坏现有程序）。", "3. Local build: Compiles with system swiftc via build.sh (aborts safely on error without affecting current app)."))
                    bullet(L("4. 熱替換重啟：啟動獨立背景替換腳本，在舊程序退出後原子覆蓋原 .app 並自動重新開啟。", "4. 热替换重启：启动独立后台替换脚本，在旧进程退出后原子覆盖原 .app 并自动重新打开。", "4. Atomic relaunch: Replaces the app bundle after exit and automatically relaunches."))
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
            Text(L("點擊下方「檢查線上更新」可立即比對本機與 GitHub 倉庫版本。", "点击下方「检查在线更新」可立即比对本地与 GitHub 仓库版本。", "Click “Check for Updates” to compare local build with GitHub."))
                .font(.system(size: 12))
                .foregroundColor(HUDTheme.textSecondary)
        case .checking:
            HStack(spacing: 8) {
                Text(L("正在比對本機（\(updater.currentShortSHA)）與 GitHub 最新版本…", "正在比对本地（\(updater.currentShortSHA)）与 GitHub 最新版本…", "Comparing local (\(updater.currentShortSHA)) with GitHub…"))
                    .font(.system(size: 12))
                    .foregroundColor(HUDTheme.textSecondary)
            }
        case .upToDate(let sha):
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(ProviderKind.codex.brandColor)
                Text(L("目前已是最新版本（本機與線上皆為 Commit \(String(sha.prefix(7)))，無須重新拉取）", "当前已是最新版本（本地与在线均为 Commit \(String(sha.prefix(7)))，无需重新拉取）", "Up to date (local & remote match Commit \(String(sha.prefix(7))))"))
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
                    let localTag = localSHA.isEmpty ? L("舊版", "旧版", "old") : String(localSHA.prefix(7))
                    Text(L("發現新版本：\(localTag) → \(remote.shortSHA)", "发现新版本：\(localTag) → \(remote.shortSHA)", "Update available: \(localTag) → \(remote.shortSHA)"))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(HUDTheme.textPrimary)
                    if let dt = remote.committedAt {
                        Text("· \(Formatters.relativeTime(dt))")
                            .font(.system(size: 11))
                            .foregroundColor(HUDTheme.textMuted)
                    }
                }
                if let msg = remote.message, !msg.isEmpty {
                    Text("\(L("更新內容：", "更新内容：", "Commit: "))\(msg)")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.textSecondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ProviderKind.codex.brandColor.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .pulling:
            Text(L("步驟 1/3：正在從 GitHub 拉取最新程式碼…", "步骤 1/3：正在从 GitHub 拉取最新源码…", "Step 1/3: Pulling latest source from GitHub…"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(HUDTheme.textPrimary)
        case .building:
            Text(L("步驟 2/3：正在使用系統 Swift 編譯新版主程式…", "步骤 2/3：正在使用系统 Swift 编译新版主程序…", "Step 2/3: Building new binary with Swift…"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(HUDTheme.textPrimary)
        case .installing:
            Text(L("步驟 3/3：正在替換應用程式並重新啟動…", "步骤 3/3：正在替换应用程序并重新启动…", "Step 3/3: Installing update & relaunching…"))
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
                modeBadge: L("可選 CLI", "可选 CLI", "CLI"),
                modeColor: Color(hex: 0x4285F4),
                localPaths: [
                    "~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl",
                    "~/.gemini/antigravity/conversation_summaries.db"
                ],
                localNote: L("唯讀解析本機對話紀錄與摘要資料庫，計算近 7 天／今日 Token、活躍會話與模型分布。", "只读解析本地对话记录与摘要数据库，计算近 7 天／今日 Token、活跃会话与模型分布。", "Read-only scan of local transcripts & summaries for 7d/today tokens, active sessions, and model share."),
                networkNote: L("Token 統計完全離線；僅於開啟「官方額度查詢」且本機已安裝官方 CLI 時，執行 agy usage --json 讀取 Gemini 與 Claude / GPT 四項剩餘額度。", "Token 统计完全离线；仅在开启「官方额度查询」且本地已安装官方 CLI 时，执行 agy usage --json 读取 Gemini 与 Claude / GPT 四项剩余额度。", "Token analytics are 100% offline. When enabled and agy CLI is installed, runs agy usage --json for the 4 remaining quotas."),
                privacyNote: L("嚴格唯讀，不修改對話檔案，亦不儲存任何登入憑證。", "严格只读，不修改对话文件，也不存储任何登录凭证。", "Strictly read-only. Never modifies logs or stores credentials.")
            )
        case .claude:
            return SourceDetailSpec(
                modeBadge: L("可選聯網", "可选联网", "Optional"),
                modeColor: Color(hex: 0xD97757),
                localPaths: [
                    "~/.claude/projects/**/*.jsonl",
                    "~/Library/Application Support/Claude/plan-usage-history.json",
                    "~/Library/Application Support/Claude/config.json",
                    "~/.claude.json"
                ],
                localNote: L("本機統計對話 Token，並依桌面版目前的組織讀取額度紀錄。開啟官方同步並選擇自動模式後，才會讀取 ~/.claude.json 的組織 ID 來核對 Claude Code 的額度來源。", "本地统计对话 Token，并按桌面版当前组织读取额度记录。开启官方同步并选择自动模式后，才会读取 ~/.claude.json 的组织 ID 来核对 Claude Code 的额度来源。", "Counts local tokens and reads quota history for the active Desktop organization. Only in Auto with official sync enabled does the app check the Claude Code organization ID in ~/.claude.json."),
                networkNote: L("開啟官方同步並選擇「自動」後，Desktop 紀錄過期、缺少額度或手動刷新 Claude 卡片時，才會透過鑰匙圈授權查詢 Claude Code。「僅 Desktop」不連線查詢額度。", "开启官方同步并选择「自动」后，Desktop 记录过期、缺少额度或手动刷新 Claude 卡片时，才会通过钥匙串授权查询 Claude Code。「仅 Desktop」不联网查询额度。", "With official sync enabled, Auto uses the Claude Code Keychain item to check stale or missing readings and manual card refreshes. Desktop only makes no quota requests."),
                privacyNote: L("特別安全規矩：Claude 桌面版一關閉即刻停止一切檔案與網路讀取，畫面凍結變暗，重開後才自動恢復。", "特别安全规则：Claude 桌面版一关闭立刻停止一切文件与网络读取，画面冻结变暗，重开后才自动恢复。", "Safety rule: Immediately halts all reads and freezes/dims the card the moment Claude Desktop quits.")
            )
        case .claudeReady:
            return SourceDetailSpec(
                modeBadge: L("標準協議", "标准协议", "Standards"),
                modeColor: Color(hex: 0x10B981),
                localPaths: [
                    "~/Library/Application Support/AIQuota/claude-ready-history.json",
                    L("本機系統介面（getifaddrs / CFNetwork / scutil --dns / TimeZone）", "本机系统接口（getifaddrs / CFNetwork / scutil --dns / TimeZone）", "Local OS probes (getifaddrs / CFNetwork / scutil / TimeZone)")
                ],
                localNote: L("本機直接檢查公網 IPv6、系統 DNS、代理／TUN、終端環境變數與系統時區，並於本機內嵌受限地區與機房 ASN 規則庫及歷史出口基準。", "本地直接检查公网 IPv6、系统 DNS、代理／TUN、终端环境变量与系统时区，并在本地内嵌受限地区与机房 ASN 规则库及历史出口基准。", "Locally inspects IPv6, system DNS, proxy/TUN, shell env & timezone against a built-in region/datacenter ASN ruleset and local egress baseline."),
                networkNote: L("不依賴任何第三方商業檢測站：僅直測 claude.ai/cdn-cgi/trace、1.1.1.1/cdn-cgi/trace、api.anthropic.com、status.anthropic.com，並以標準 DNS（Team Cymru ASN / DNSBL）與官方 RIR RDAP 辨識歸屬。", "不依赖任何第三方商业检测站：仅直测 claude.ai/cdn-cgi/trace、1.1.1.1/cdn-cgi/trace、api.anthropic.com、status.anthropic.com，并以标准 DNS（Team Cymru ASN / DNSBL）与官方 RIR RDAP 识别归属。", "Zero third-party aggregator websites: probes claude.ai/cdn-cgi/trace, 1.1.1.1/cdn-cgi/trace, api.anthropic.com, status.anthropic.com, plus standard DNS (Team Cymru / DNSBL) & RIR RDAP."),
                privacyNote: L("完全不讀取也不上傳任何 Claude 帳號憑證或 Cookie；出口歷史僅儲存在本機 Application Support。", "完全不读取也不上传任何 Claude 账号凭证或 Cookie；出口历史仅存储在本地 Application Support。", "Never reads or sends Claude credentials or cookies; egress history stays strictly local.")
            )
        case .codex:
            return SourceDetailSpec(
                modeBadge: L("可選聯網", "可选联网", "Optional"),
                modeColor: Color(hex: 0x10A37F),
                localPaths: [
                    "~/.codex/sessions/**/*.jsonl",
                    "~/.codex/archived_sessions/**/*.jsonl"
                ],
                localNote: L("免聯網即可從本機會話紀錄讀取 Token 與最新 rate_limits 額度快照，並依方案自動切換 Plus（5h＋每週）或 Pro（每週）版面。", "免联网即可从本地会话记录读取 Token 与最新 rate_limits 额度快照，并按方案自动切换 Plus（5h＋每周）或 Pro（每周）版面。", "Offline token stats & latest rate_limits snapshots; automatically adapts between Plus (5h+weekly) and Pro (weekly)."),
                networkNote: L("開啟官方額度授權時，唯讀使用 ~/.codex/auth.json 向官方用量介面同步即時額度與重置時間。", "开启官方额度授权时，只读使用 ~/.codex/auth.json 向官方用量接口同步实时额度与重置时间。", "When opted-in, reads ~/.codex/auth.json to sync live official quota & reset times."),
                privacyNote: L("只讀不改、不幫第三方工具續登，也不保存或外傳任何憑證。", "只读不改、不帮第三方工具续登，也不保存或外传任何凭证。", "Strictly read-only; never refreshes third-party logins or stores credentials.")
            )
        case .deepseek:
            return SourceDetailSpec(
                modeBadge: L("唯讀查詢", "只读查询", "Read API"),
                modeColor: Color(hex: 0x4D6BFE),
                localPaths: [
                    L("~/.dsh/sessions/（支援 DSH_HOME）", "~/.dsh/sessions/（支持 DSH_HOME）", "~/.dsh/sessions/ (supports DSH_HOME)"),
                    "~/Library/Application Support/AIQuota/deepseek-ledger.json"
                ],
                localNote: L("會話與 Token 唯讀自本機 DeepSeek Harness；每日花費趨勢由每次查詢的餘額差值自動記帳（自動排除充值增加）。", "会话与 Token 只读自本地 DeepSeek Harness；每日花费趋势由每次查询的余额差值自动记账（自动排除充值增加）。", "Sessions/tokens from local DeepSeek Harness; daily spend trend is computed from balance deltas (excluding top-ups)."),
                networkNote: L("僅向 DeepSeek 官方介面 GET https://api.deepseek.com/user/balance 發出唯讀餘額查詢請求。", "仅向 DeepSeek 官方接口 GET https://api.deepseek.com/user/balance 发出只读余额查询请求。", "Queries only the official GET https://api.deepseek.com/user/balance endpoint."),
                privacyNote: L("API Key 直接加密存於 macOS 系統鑰匙圈（com.local.aiquota.deepseek），絕不以明文寫入設定檔。", "API Key 直接加密存于 macOS 系统钥匙串（com.local.aiquota.deepseek），绝不以明文写入配置文件。", "API Key is encrypted in macOS Keychain (com.local.aiquota.deepseek), never written in plaintext.")
            )
        case .grokbot:
            return SourceDetailSpec(
                modeBadge: L("純本機", "纯本地", "Local"),
                modeColor: Color(hex: 0x10A37F),
                localPaths: [
                    "~/Library/Application Support/Grok Bot/sand-client-persistence/*.blob"
                ],
                localNote: L("唯讀解碼 Base32 檔名之本機 JSON 快取（weekly-usage.cache、roster.last-roster 與 transcript.replicas.*），顯示每週共用額度、加贈餘額與近 7 天互動趨勢。", "只读解码 Base32 文件名的本地 JSON 缓存（weekly-usage.cache、roster.last-roster 与 transcript.replicas.*），显示每周共用额度、赠送余额与近 7 天互动趋势。", "Read-only parser for local Base32 JSON caches (weekly-usage, roster & transcripts) showing shared quota and 7d activity."),
                networkNote: L("完全不發送任何網路請求，隨 Grok Bot 桌面版自動更新快取。", "完全不发送任何网络请求，随 Grok Bot 桌面版自动更新缓存。", "Zero network requests; updates automatically as Grok Bot refreshes its local cache."),
                privacyNote: L("零聯網、零風險，不觸碰任何登入憑證、密鑰或瀏覽器 Cookie。", "零联网、零风险，不触碰任何登录凭证、密钥或浏览器 Cookie。", "100% offline. Never touches login credentials, keys, or browser cookies.")
            )
        case .traffic:
            return SourceDetailSpec(
                modeBadge: L("自訂網址", "自定义网址", "Custom"),
                modeColor: Color(hex: 0x06B6D4),
                localPaths: [
                    "~/Library/Application Support/AIQuota/settings.json"
                ],
                localNote: L("查詢網址與套餐上限僅儲存在本機設定檔，不會同步至任何外部伺服器。", "查询网址与套餐上限仅存储在本地配置文件，不会同步至任何外部服务器。", "Query URLs and optional data caps stay strictly in your local settings file."),
                networkNote: L("僅向使用者自行填入的流量查詢連結對應介面（如 BillionConnect /api/buyer/usage/new/trip）發送唯讀查詢。", "仅向用户自行填入的流量查询链接对应接口（如 BillionConnect /api/buyer/usage/new/trip）发送只读查询。", "Sends read-only queries solely to the custom URL you provide (native BillionConnect support)."),
                privacyNote: L("只查詢使用者主動設定的網址，不附帶任何額外追蹤標頭或裝置識別碼。", "只查询用户主动设置的网址，不附带任何额外追踪头或设备标识符。", "Queries only your configured URL with no extra tracking headers or device IDs.")
            )
        case .overview:
            return SourceDetailSpec(
                modeBadge: L("純本機", "纯本地", "Local"),
                modeColor: Color(hex: 0x10A37F),
                localPaths: [
                    L("彙總 Antigravity、Claude、Codex、DeepSeek Harness 本機會話資料", "汇总 Antigravity、Claude、Codex、DeepSeek Harness 本地会话数据", "Aggregates local Antigravity, Claude, Codex & DeepSeek Harness logs")
                ],
                localNote: L("即時聚合各家本機 Token 與會話統計，產生近 7 天圓環占比與年度熱力圖。", "实时聚合各家本地 Token 与会话统计，生成近 7 天圆环占比与年度热力图。", "Combines local token & session stats in memory for 7d donut breakdown and yearly heatmap."),
                networkNote: L("完全不聯網。", "完全不联网。", "100% offline."),
                privacyNote: L("所有彙總計算皆於記憶體內即時完成，絕不上傳任何使用紀錄。", "所有汇总计算均在内存内实时完成，绝不上传任何使用记录。", "All aggregation runs locally in memory; nothing is ever uploaded.")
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
                        Label(L("本機資料來源", "本地数据来源", "Local Data Sources"), systemImage: "folder")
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
                        Label(L("網路行為", "网络行为", "Network Behavior"), systemImage: "network")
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
                Text(L("共支援 \(ProviderKind.allCases.count) 項小工具 · 所有本機檔案皆採嚴格唯讀模式，絕不修改原軟體設定或外傳資料。", "共支持 \(ProviderKind.allCases.count) 项小组件 · 所有本地文件均采用严格只读模式，绝不修改原软件设置或外传数据。", "Supports \(ProviderKind.allCases.count) widgets · All local files are strictly read-only and never uploaded."))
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
