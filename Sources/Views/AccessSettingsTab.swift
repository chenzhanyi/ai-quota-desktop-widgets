import AppKit
import SwiftUI
import UserNotifications

/// One-shot return to the existing settings window. A close, minimize, hide or
/// tab switch cancels the return, even if a delayed Keychain reply arrives.
@MainActor
final class AccessWindowReturn: NSObject {
    private weak var window: NSWindow?
    private var action: (@MainActor (NSWindow) -> Void)?

    init(window: NSWindow, restore: @escaping @MainActor (NSWindow) -> Void = { target in
        guard !target.isMiniaturized, !NSApp.isHidden, target.isOnActiveSpace,
              NSApp.keyWindow == nil || NSApp.keyWindow === target else { return }
        NSApp.activate(ignoringOtherApps:true)
        target.makeKeyAndOrderFront(nil)
    }) {
        self.window = window
        self.action = restore
        super.init()
        let center = NotificationCenter.default
        for name in [NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification] {
            center.addObserver(self,selector:#selector(cancel),name:name,object:window)
        }
        center.addObserver(self,selector:#selector(cancel),name:NSApplication.willHideNotification,object:nil)
    }
    @objc func cancel() {
        action = nil
        NotificationCenter.default.removeObserver(self)
    }
    func resume() {
        guard let window, let action else { return }
        cancel()
        action(window)
    }
}

/// Reading this page checks macOS grants and existing snapshots only.
/// Every interactive request is tied to an explicit button on the page.
@MainActor
struct AccessSettingsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: CapsuleSettingsModel
    let go: (SettingsTab) -> Void
    let hostWindow: NSWindow?
    @State private var notifications: UNAuthorizationStatus?
    @State private var requesting = false
    @State private var error: String?
    @State private var checkingAccount = false
    @State private var windowReturn: AccessWindowReturn?

    private var accent: Color { ProviderKind.overview.brandColor }
    private var trusted: Bool { model.accessibilityGranted }
    private var grant: String { L("前往授權","前往授权","Grant access") }
    private var manage: String { L("系統設定","系统设置","Settings") }
    private var allowed: String { L("已授權","已授权","Granted") }
    private var disabled: String { L("未開啟","未开启","Off") }
    private var verified: String { L("上次查詢成功","上次查询成功","Last check OK") }
    private var unchecked: String { L("尚未驗證","尚未验证","Not verified") }
    private var retry: String { L("需檢查","需检查","Check needed") }
    private var canNotify: Bool { notifications == .authorized || notifications == .provisional }
    private var notificationLabel: String {
        if state.isEphemeralShotMode { return L("尚未要求","尚未请求","Not requested") }
        if canNotify { return allowed }
        if notifications == nil { return L("檢查中","检查中","Checking") }
        return notifications == .notDetermined ? L("尚未要求","尚未请求","Not requested") : L("已關閉","已关闭","Denied")
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                Image(systemName:"lock.shield.fill").font(.system(size:20)).foregroundStyle(accent)
                VStack(alignment:.leading,spacing:3) {
                    Text(SettingsTab.access.label).font(.system(size:16,weight:.semibold))
                    note(L("只開啟需要的功能。返回這裡會自動更新系統授權狀態。","只开启需要的功能。返回这里会自动更新系统授权状态。","Enable only what you use. System permissions refresh when you return."))
                }
                Spacer()
                Button { Task { await refresh() } } label: {
                    Label(L("重新檢查","重新检查","Recheck"),systemImage:"arrow.clockwise")
                }.controlSize(.small)
            }.padding(.horizontal,4)
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            systemCard
            quotaCard
            networkCard
        }
        .padding(20)
        .task { await refresh() }
        .onDisappear { windowReturn?.cancel(); windowReturn = nil }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    private var systemCard: some View {
        SettingsCard(title:L("macOS 權限","macOS 权限","macOS permissions")) {
            row("accessibility",L("輔助使用","辅助功能","Accessibility"),
                L("Codex、DeepSeek、Antigravity 原生問卷、Grok Bot 任務與審批視窗提醒。","Codex、DeepSeek、Antigravity 原生问卷、Grok Bot 任务与审批窗口提醒。","Codex, DeepSeek & Antigravity native forms, Grok Bot tasks and approval alerts.")) {
                badge(trusted ? allowed : L("本版未授權","本版未授权","Not granted"),trusted)
                Button(manage) { if !state.isEphemeralShotMode { model.openAccessibilitySettings() } }
            }
            if model.windowAlertsPaused {
                HStack(spacing:8) {
                    note(L("視窗提醒暫停。本機紀錄、MCP 與 Hook 仍可運作。","窗口提醒暂停。本地记录、MCP 和 Hook 仍可工作。","Window alerts paused. Local history, MCP and hooks still work."))
                    Spacer()
                    Button(SettingsTab.capsule.label) { go(.capsule) }.controlSize(.small)
                }
            }
            rule
            row("bell",L("系統通知","系统通知","Notifications"),
                L("用於 Claude Ready 風險提醒。任務膠囊和提示音可獨立運作。","用于 Claude Ready 风险提醒。任务胶囊和提示音可独立运行。","Used for Claude Ready risk alerts. The capsule and its sounds work independently.")) {
                badge(notificationLabel,canNotify)
                Button(notifications == .notDetermined || state.isEphemeralShotMode ? grant : manage) {
                    Task { await requestNotifications() }
                }.disabled(requesting || (notifications == nil && !state.isEphemeralShotMode))
            }
            rule
            HStack(spacing:8) {
                VStack(alignment:.leading,spacing:4) {
                    note(signingLabel)
                    if !trusted {
                        note(L("已開啟仍未生效？先按「重新檢查」。若仍未授權，請在「輔助使用」移除舊項，再從 Finder 加入目前這份程式。","已开启仍未生效？先点“重新检查”。若仍未授权，请在“辅助功能”移除旧项，再从 Finder 添加当前这份程序。","Already enabled? Recheck first. If access is still missing, remove the old entry in Accessibility and add the running app from Finder."))
                    }
                }
                Spacer()
                Button(L("在 Finder 顯示","在 Finder 显示","Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }.controlSize(.small)
            }
        }
    }

    private var quotaCard: some View {
        SettingsCard(title:L("官方額度與鑰匙圈","官方额度与钥匙串","Official quotas & Keychain")) {
            row("network",L("允許官方額度查詢","允许官方额度查询","Allow official quota sync"),
                L("允許使用目前登入的帳號查詢 Claude Code、Codex 與 Antigravity。關閉後仍顯示本機紀錄。","允许使用当前登录的账号查询 Claude Code、Codex 和 Antigravity。关闭后仍显示本地记录。","Query Claude Code, Codex and Antigravity using existing sign-ins. Local history remains available when off.")) {
                toggle(\.allowOfficialQuotaFetch,L("官方同步","官方同步","Official sync")) { on in
                    if !on { state.invalidateClaudeWork() }
                    Task { await state.refreshAll() }
                }
            }
            rule
            if state.settings.allowOfficialQuotaFetch {
                Picker(L("Claude 額度來源","Claude 额度来源","Claude source"), selection:Binding(
                    get:{ state.settings.claudeDesktopOnly },
                    set:{ value in
                        state.settings.claudeDesktopOnly = value
                        state.invalidateClaudeWork()
                        state.saveSettings()
                        Task { await state.refreshClaudeOnly() }
                    })) {
                        Text(L("自動","自动","Auto")).tag(false)
                        Text(L("僅 Desktop","仅 Desktop","Desktop only")).tag(true)
                    }.pickerStyle(.segmented).frame(maxWidth:310)
            }
            row("key","Claude Code",
                L("自動模式優先讀取 Desktop。手動查詢會使用 Claude Code 鑰匙圈項目。","自动模式优先读取 Desktop。手动查询会使用 Claude Code 钥匙串项目。","Auto prefers Desktop data. A manual check uses the Claude Code Keychain item.")) {
                badge(claudeStatus,claudeStatus == verified ? true : nil)
                Button(checkLabel(claudeStatus)) { checkAccounts(.claude) }
                    .disabled(!state.usesClaudeCode || !state.isClaudeDesktopRunning || state.claudeRetryAt != nil || state.isRefreshingClaudeQuota || checkingAccount)
            }
            if state.usesClaudeCode, let notice = state.claudeSyncNotice { note(notice) }
            rule
            row("key","DeepSeek API",
                L("使用目前帳號的專用金鑰查詢餘額。與 Harness 的本機監聽分開。","使用当前账号的专用密钥查询余额。与 Harness 的本地监听分开。","Use the selected account’s API key to check its balance. Separate from Harness monitoring.")) {
                badge(deepSeekStatus,deepSeekStatus == verified ? true : nil)
                Button(L("管理金鑰","管理密钥","Manage key")) { go(.deepseek) }
                if state.settings.activeDeepSeekAccount != nil {
                    Button(checkLabel(deepSeekStatus)) { checkAccounts(.deepseek) }
                        .disabled(checkingAccount || state.isRefreshingDeepSeek)
                }
            }
            HStack(spacing:12) {
                note(L("先沿用鑰匙圈授權，背景不彈窗。若 macOS 詢問，請核對程式與項目。要保留授權，請為每項選「永遠允許」。","优先沿用钥匙串授权，后台不弹窗。若 macOS 询问，请核对程序和项目。要保留授权，请为每项选「始终允许」。","Checks use existing access first. Background checks stay silent. To remember access, verify the app and choose Always Allow for each item when macOS asks."))
                Spacer(minLength:0)
                if state.usesClaudeCode && state.settings.activeDeepSeekAccount != nil {
                    Button(L("一起檢查兩項","一起检查两项","Check both")) { checkAccounts(.claude,.deepseek) }
                        .disabled(!state.isClaudeDesktopRunning || state.claudeRetryAt != nil || checkingAccount ||
                                  state.isRefreshingClaudeQuota || state.isRefreshingDeepSeek)
                        .controlSize(.small)
                }
            }
            rule
            row("person.crop.circle","Codex · Antigravity",
                L("Codex 使用原程式登入。Antigravity 需先在終端機執行 agy 登入。","Codex 使用原程序登录。Antigravity 需先在终端执行 agy 登录。","Sign in to Codex in its app and to Antigravity with agy in Terminal.")) {
                Button(L("檢查額度","检查额度","Check quotas")) { Task { await state.refreshAll() } }
                    .disabled(!state.settings.allowOfficialQuotaFetch || state.isRefreshing)
            }
            if state.settings.allowOfficialQuotaFetch {
                HStack {
                    Text("Codex").font(.caption)
                    badge(state.codexOfficialSyncSucceeded.map { $0 ? verified : retry } ?? unchecked,state.codexOfficialSyncSucceeded)
                    Text("Antigravity").font(.caption).padding(.leading,8)
                    badge(agStatus,agStatus == verified ? true : nil)
                }
            }
        }
    }

    private var networkCard: some View {
        SettingsCard(title:L("連線與提醒","连接与提醒","Connections & alerts")) {
            row("arrow.up.arrow.down",L("流量查詢","流量查询","Traffic queries"),
                L("只向你選定的訂閱連結查詢。","仅向所选订阅链接查询。","Query the selected subscription link.")) {
                Button(SettingsTab.traffic.label) { go(.traffic) }
                toggle(\.allowTrafficFetch,SettingsTab.traffic.label) { _ in Task { await state.refreshTrafficOnly() } }
            }
            rule
            row("wifi","Claude Ready",L("切換網路時重新檢測，風險通知需上方的系統授權。","切换网络时重新检测，风险通知需上方的系统授权。","Check after network changes. Risk alerts need the notification grant above.")) {
                HStack(spacing:12) {
                    HStack(spacing:6) {
                        Text(L("切網檢測","切网检测","On changes")).font(.system(size:11.5)).foregroundStyle(HUDTheme.textSecondary)
                        toggle(\.claudeReadyAutoCheckOnNetworkChange,L("切網檢測","切网检测","On changes")) { _ in state.updateClaudeReadyNetworkMonitor() }
                    }
                    HStack(spacing:6) {
                        Text(L("風險通知","风险通知","Risk alerts")).font(.system(size:11.5)).foregroundStyle(HUDTheme.textSecondary)
                        toggle(\.claudeReadyNotifyOnRisk,L("風險通知","风险通知","Risk alerts"))
                    }
                }
            }
            rule
            row("arrow.triangle.2.circlepath",L("啟動時檢查更新","启动时检查更新","Check for updates at launch"),
                L("檢查設定的 GitHub 儲存庫。安裝更新仍由你決定。","检查配置的 GitHub 仓库。安装更新仍由你决定。","Check the configured GitHub repository. You decide when to install.")) {
                Button(SettingsTab.update.label) { go(.update) }
                toggle(\.autoCheckUpdatesOnLaunch,SettingsTab.update.label)
            }
        }
    }

    private var claudeStatus: String {
        guard state.settings.allowOfficialQuotaFetch else { return disabled }
        if state.settings.claudeDesktopOnly { return "Desktop" }
        if !state.isClaudeDesktopRunning { return L("請開啟 Claude","请打开 Claude","Open Claude") }
        if state.claudeSyncNotice != nil { return retry }
        return state.claudeOfficialQuota == nil ? unchecked : verified
    }
    private var deepSeekStatus: String {
        guard let active = state.settings.activeDeepSeekAccount else { return L("未設定","未设置","Not set up") }
        let snap = state.deepSeekSnapshot
        if snap.accountID != active.id { return unchecked }
        if snap.needsKeychainAccess == true { return L("待授權","待授权","Not granted") }
        if snap.errorMessage != nil { return retry }
        return snap.updatedAt == nil ? unchecked : verified
    }
    private var agStatus: String {
        let snapshot = state.antigravityQuota
        if !snapshot.items.isEmpty && !snapshot.isStale { return verified }
        return snapshot.statusMessage == nil ? unchecked : retry
    }
    private func checkLabel(_ status:String) -> String {
        if status == verified { return L("重新查詢","重新查询","Refresh") }
        return L("檢查並查詢","检查并查询","Check access")
    }

    private func checkAccounts(_ providers: ProviderKind...) {
        guard !checkingAccount, !state.isEphemeralShotMode else { return }
        checkingAccount = true
        let selected = state.settings.activeDeepSeekAccount?.id
        let window = hostWindow ?? NSApp.keyWindow
        Task {
            defer { checkingAccount = false }
            for (index,provider) in providers.enumerated() {
                // A tab change, close, or account switch cancels the second request.
                if index > 0 {
                    guard windowReturn != nil, window?.isVisible == true,
                          window?.isMiniaturized == false, !NSApp.isHidden else { break }
                }
                if provider == .deepseek && (selected == nil || state.settings.activeDeepSeekAccount?.id != selected) { break }
                windowReturn?.cancel()
                let focus = window.map { AccessWindowReturn(window:$0) }
                windowReturn = focus
                await QuotaKeychain.$didFinishInteraction.withValue({ [weak focus] in
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.12) { focus?.resume() }
                }) {
                    await state.refreshWidget(for:provider)
                }
            }
        }
    }
    private func refresh() async {
        guard !state.isEphemeralShotMode, Bundle.main.bundleURL.pathExtension == "app" else { return }
        model.refresh()
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
    private var signingLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        let kind: String
        switch AppSigning.running {
        case .adHoc: kind = L("臨時簽章，重新建置後可能需要再次授權。","临时签名，重新构建后可能需要再次授权。","Ad-hoc signature. Rebuilding may require new permissions.")
        case .certificate:
            kind = AppVariant.isDistribution
                ? L("發行版 · 請從 GitHub Releases 更新", "发布版 · 请从 GitHub Releases 更新", "Distribution build · Update from GitHub Releases")
                : L("本機憑證簽章 · 更新時核對程式身分","本地证书签名 · 更新时核对程序身份","Local certificate · Identity checked on update")
        case .invalid: kind = L("無法核對程式簽章","无法核对程序签名","Cannot verify signing identity")
        }
        return "\(Bundle.main.bundleURL.lastPathComponent) \(version)  ·  \(kind)"
    }
    private func requestNotifications() async {
        guard !requesting, !state.isEphemeralShotMode, Bundle.main.bundleURL.pathExtension == "app" else { return }
        requesting = true
        defer { requesting = false }
        error = nil
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            do { _ = try await center.requestAuthorization(options:[.alert,.sound]) }
            catch { self.error = L("請到系統設定的「通知」檢查 AI 額度。","请到系统设置的「通知」检查 AI 額度。","Check AI 額度 under System Settings → Notifications.") }
        } else {
            openPane("com.apple.Notifications-Settings.extension?id="+(Bundle.main.bundleIdentifier ?? ""))
        }
        await refresh()
    }
    private func openPane(_ pane:String) {
        error = nil
        guard let url = URL(string:"x-apple.systempreferences:"+pane), NSWorkspace.shared.open(url) else {
            error = L("無法開啟系統設定。請手動前往「隱私權與安全性 → 輔助使用」或「通知」。","无法打开系统设置。请手动前往「隐私与安全性 → 辅助功能」或「通知」。","Open System Settings → Privacy & Security → Accessibility or Notifications.")
            return
        }
    }
    private var rule: some View { Divider().background(HUDTheme.subtleDivider) }
    private func binding(_ path: WritableKeyPath<AppSettings,Bool>,_ changed: @escaping (Bool) -> Void = { _ in }) -> Binding<Bool> {
        Binding(get:{ state.settings[keyPath:path] },set:{ value in
            state.settings[keyPath:path] = value
            state.saveSettings()
            changed(value)
        })
    }
    private func toggle(_ path:WritableKeyPath<AppSettings,Bool>, _ title:String,_ changed:@escaping (Bool) -> Void = { _ in }) -> some View {
        Toggle(title,isOn:binding(path,changed)).labelsHidden().toggleStyle(.switch)
    }
    private func note(_ text:String) -> some View {
        Text(verbatim:text).font(.system(size:11.5)).foregroundStyle(HUDTheme.textSecondary)
            .fixedSize(horizontal:false,vertical:true)
    }
    private func badge(_ title:String,_ ok:Bool?) -> some View {
        let color:Color = ok.map { $0 ? Color(hex:0x51D69B) : Color(hex:0xF5BC65) } ?? HUDTheme.textSecondary
        return HStack(spacing:5) {
            Circle().fill(color).frame(width:6,height:6)
            Text(verbatim:title).font(.system(size:11,weight:.medium)).foregroundStyle(color)
        }.fixedSize()
    }
    private func row<Actions:View>(_ symbol:String,_ title:String,_ detail:String,@ViewBuilder actions:() -> Actions) -> some View {
        HStack(alignment:.center,spacing:12) {
            Image(systemName:symbol).font(.system(size:15,weight:.medium)).foregroundStyle(accent)
                .frame(width:29,height:29).background(accent.opacity(0.13),in:RoundedRectangle(cornerRadius:8))
            VStack(alignment:.leading,spacing:3) {
                Text(verbatim:title).font(.system(size:12.5,weight:.medium)).foregroundStyle(HUDTheme.textPrimary)
                note(detail)
            }.frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing:10) { actions() }.controlSize(.small).fixedSize()
        }
    }
}
