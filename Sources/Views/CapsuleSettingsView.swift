import SwiftUI

/// 偏好設定「任務膠囊」分頁：總開關、接收器、監看來源、Grok Bot、遠端桌面、提示音、待處理、接入與示範。
/// 狀態來自 CapsuleSettingsModel，由 CapsuleController 填入並執行動作。
struct CapsuleSettingsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: CapsuleSettingsModel

    private var enabled: Bool { state.settings.taskCapsuleEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            masterCard
            if enabled {
                sourcesCard
                grokCard
                remoteCard
                soundCard
                pendingCard
                toolsCard
            }
            privacyCard
        }
        .padding(20)
        .onAppear { model.refresh() }
        .onChange(of: enabled) { _, _ in model.refresh() }
    }

    // MARK: - 卡片

    private var masterCard: some View {
        SettingsCard(title: L("任務膠囊", "任务胶囊", "Task Capsule")) {
            row(
                L("啟用任務膠囊", "启用任务胶囊", "Enable Task Capsule"),
                L("完成提醒、問卷作答與單次拒絕。關閉時停止接收器、監看、面板與提示音，用量監視照常運作。", "完成提醒、问卷作答与单次拒绝。关闭时停止接收器、监看、面板与提示音，用量监视照常运作。", "Completions, questionnaires and one-time denial. Turning it off stops the receiver, watchers, panel and sounds; usage monitoring keeps running."),
                isOn: Binding(
                    get: { state.settings.taskCapsuleEnabled },
                    set: { newVal in
                        state.settings.taskCapsuleEnabled = newVal
                        state.saveSettings()
                    }
                )
            )
            Button {
                state.requestedSettingsTab = .access
            } label: {
                Label(L("開啟授權中心", "打开授权中心", "Open Access Settings"),systemImage:"lock.shield")
            }.controlSize(.small)
            if enabled {
                Divider().background(HUDTheme.subtleDivider)
                HStack(spacing: 8) {
                    Circle().fill(receiverColor).frame(width: 7, height: 7)
                    Text(receiverText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                    Spacer()
                    if model.receiver == .offline || model.receiver == .occupied {
                        Button(L("重試", "重试", "Retry")) { model.reconnect() }
                            .controlSize(.small)
                    }
                    Button(model.checkingReceiver ? L("檢查中…", "检查中…", "Checking…") : L("檢查接收器", "检查接收器", "Check Receiver")) {
                        model.checkReceiver()
                    }
                    .controlSize(.small)
                    .disabled(model.checkingReceiver)
                }
                if let check = model.receiverCheck {
                    caption(L("接收器自檢：", "接收器自检：", "Self-check: ") + check)
                }
                caption(L("本機通道：", "本地通道：", "Local channel: ") + model.channelPath)
            }
        }
    }

    private var sourcesCard: some View {
        SettingsCard(title: L("全平台監聽", "全平台监听", "Watch All Platforms")) {
            row(
                L("監聽所有對話", "监听所有对话", "Watch all conversations"),
                L("一次開啟五個平台。監聽所有新舊對話接下來的完成、問卷與待處理事件，包含 Grok Bot 提醒與原生問卷。開啟後會記住選擇。", "一次开启五个平台。监听所有新旧对话接下来的完成、问卷与待处理事件，包括 Grok Bot 提醒与原生问卷。开启后会记住选择。", "Watch new events across existing and new conversations on all five platforms. Includes Grok Bot reminders and native forms. Your choice is saved."),
                isOn: Binding(get: { model.monitoring }, set: { model.setMonitoring($0) })
            )
            .disabled(model.receiver != .ready)
            caption(L("綠點表示正在監看本機紀錄。Grok 和原生視窗提示需要輔助使用。未提供回寫通道的項目可從膠囊回原程式處理。", "绿点表示正在监看本地记录。Grok 和原生窗口提示需要辅助功能。未提供回写通道的项目可从胶囊回原程序处理。", "Green means local history watching is active. Grok and native window alerts need Accessibility. For events without a reply channel, open the app from the capsule."))
            if !model.sources.isEmpty {
                Divider().background(HUDTheme.subtleDivider)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.sources) { source in
                        HStack(spacing: 8) {
                            Circle().fill(source.ok ? Color.green.opacity(0.8) : HUDTheme.textMuted)
                                .frame(width: 6, height: 6)
                            Text(source.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(HUDTheme.textPrimary)
                                .frame(width: 130, alignment: .leading)
                            Text(source.detail)
                                .font(.system(size: 11))
                                .foregroundColor(HUDTheme.textMuted)
                        }
                    }
                }
            }
        }
    }

    private var grokCard: some View {
        SettingsCard(title: "Grok Bot") {
            row(
                L("唯讀任務提醒", "只读任务提醒", "Read-only task reminders"),
                L("唯讀檢查 Bot 清單、任務狀態與可見問卷控制項。需要輔助使用授權。", "只读检查 Bot 列表、任务状态与可见问卷控件。需要辅助功能授权。", "Reads the bot list, task state and visible question controls. Needs Accessibility permission."),
                isOn: Binding(get: { model.grokReminders }, set: { model.setGrokReminders($0) })
            )
            row(
                L("膠囊作答與原生對話", "胶囊作答与原生对话", "Answer in the capsule or open the native chat"),
                L("只在你點選後讀取當前問卷或開啟 Grok 聊天窗。提交前逐步核對，不操作權限。", "只在你点选后读取当前问卷或打开 Grok 聊天窗。提交前逐步核对，不操作权限。", "Only reads the current form or opens Grok after you click. Every step is checked before submitting; permissions are never touched."),
                isOn: Binding(get: { model.grokForms }, set: { model.setGrokForms($0) })
            )
            caption(
                L("輔助使用：", "辅助功能：", "Accessibility: ")
                + (model.accessibilityGranted ? L("已授權", "已授权", "granted") : L("未授權，請到授權中心", "未授权，请前往授权中心", "not granted · open Access"))
                + (model.grokReminders && !model.grokStatus.isEmpty ? " · " + model.grokStatus : "")
            )
        }
    }

    private var remoteCard: some View {
        SettingsCard(title: L("遠端桌面", "远程桌面", "Remote Desktop")) {
            row(
                L("允許擷取膠囊與問卷", "允许截取胶囊与问卷", "Allow capturing the capsule and questions"),
                L("膠囊預設不被螢幕分享與錄影看見。透過遠端桌面使用時才開啟，只限本次啟動。其他分享或錄影程式也可能看見問題與草稿。", "胶囊默认不被屏幕共享与录屏看见。通过远程桌面使用时才开启，只限本次启动。其他共享或录屏程序也可能看见问题与草稿。", "By default the capsule is hidden from screen sharing and recording. Turn this on only for remote desktop; it lasts for this launch. Other sharing or recording apps may also see questions and drafts."),
                isOn: Binding(get: { model.remoteCapture }, set: { model.setRemoteCapture($0) })
            )
            HStack(spacing: 10) {
                Text(L("顯示在", "显示在", "Show on"))
                    .font(.system(size: 12))
                    .foregroundColor(HUDTheme.textSecondary)
                Picker("", selection: Binding<UInt32?>(get: { model.pinnedDisplay }, set: { model.chooseDisplay($0) })) {
                    ForEach(model.displays) { display in
                        Text(display.name).tag(display.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 320)
                Spacer()
            }
        }
    }

    private var soundCard: some View {
        SettingsCard(title: L("提示音", "提示音", "Sounds")) {
            row(
                L("啟用提示音", "启用提示音", "Play sounds"),
                L("鎖屏或膠囊停用時一律靜音，解鎖後不補播。", "锁屏或胶囊停用时一律静音，解锁后不补播。", "Always silent while locked or when the capsule is off; nothing replays after unlocking."),
                isOn: Binding(get: { model.soundsEnabled }, set: { model.setSoundsEnabled($0) })
            )
            if model.soundsEnabled {
                Divider().background(HUDTheme.subtleDivider)
                ForEach(model.cues) { cue in
                    HStack {
                        Toggle(isOn: Binding(get: { cue.enabled }, set: { model.setCue(cue.id, $0) })) {
                            Text(cue.label)
                                .font(.system(size: 12))
                                .foregroundColor(HUDTheme.textPrimary)
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        Button {
                            model.preview(cue.id)
                        } label: {
                            Label(L("試聽", "试听", "Preview"), systemImage: "speaker.wave.2")
                                .font(.system(size: 11))
                        }
                        .controlSize(.small)
                    }
                }
                HStack(spacing: 10) {
                    Text(L("音量", "音量", "Volume"))
                        .font(.system(size: 12))
                        .foregroundColor(HUDTheme.textSecondary)
                    Picker("", selection: Binding(get: { model.volumeLevel }, set: { model.setVolume($0) })) {
                        ForEach(Array(model.volumeLevels.enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                    Spacer()
                }
            }
        }
    }

    private var pendingCard: some View {
        SettingsCard(title: L("待處理", "待处理", "Pending")) {
            if model.pending.isEmpty {
                caption(L("目前沒有待處理項目。", "目前没有待处理项目。", "Nothing is waiting."))
            } else {
                ForEach(model.pending) { item in
                    HStack {
                        Text((item.front ? "▸ " : "") + item.title)
                            .font(.system(size: 12))
                            .foregroundColor(HUDTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Button(L("顯示", "显示", "Show")) { model.focusPending(item.id) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var toolsCard: some View {
        SettingsCard(title: L("接入與示範", "接入与示范", "Setup & Demos")) {
            HStack(spacing: 8) {
                Button(L("產生接入設定片段…", "生成接入配置片段…", "Generate Setup Snippets…")) { model.generateConfig() }
                    .controlSize(.small)
                Button(L("使用說明", "使用说明", "Guide")) { model.openGuide() }
                    .controlSize(.small)
                Spacer()
            }
            caption(L("Claude 可用問卷 Hook。Claude 和 Codex 可用審批 Hook 拒絕本次操作。Codex 需先由你檢閱並信任 Hook。其他工具可用 aq_ask 發起可提交的問卷。", "Claude 可用问卷 Hook。Claude 和 Codex 可用审批 Hook 拒绝本次操作。Codex 需先由你审阅并信任 Hook。其他工具可用 aq_ask 发起可提交的问卷。", "Claude supports questionnaire hooks. Claude and Codex can deny a request via hooks. Review and trust hooks in Codex first. Compatible tools can request answers with aq_ask."))
            caption(model.configMessage ?? L("依目前安裝路徑產生九份 MCP／Hook 範本並唯讀檢查舊路徑，不會修改任何客戶端設定。", "依当前安装路径生成九份 MCP／Hook 模板并只读检查旧路径，不会修改任何客户端设置。", "Writes nine MCP/Hook templates for the current install path and checks old paths read-only. No client settings are changed."))
            Divider().background(HUDTheme.subtleDivider)
            HStack(spacing: 6) {
                Text(L("示範", "示范", "Demo"))
                    .font(.system(size: 12))
                    .foregroundColor(HUDTheme.textSecondary)
                ForEach(CapsuleSettingsModel.Demo.allCases) { demo in
                    Button(demoLabel(demo)) { model.showDemo(demo) }
                        .controlSize(.small)
                }
                Spacer()
            }
        }
    }

    private var privacyCard: some View {
        SettingsCard(title: L("隱私與安全", "隐私与安全", "Privacy & Safety")) {
            VStack(alignment: .leading, spacing: 6) {
                SettingsBullet(text: L("可提交的問卷只來自本機 aq_ask、相容 Hook 或 Grok 原生表單；一般權限只能單次拒絕或回原程式，不會自動核准。", "可提交的问卷只来自本地 aq_ask、兼容 Hook 或 Grok 原生表单；一般权限只能单次拒绝或回原程序，不会自动批准。", "Submittable questions only come from local aq_ask, compatible Hooks or Grok native forms. Permissions can only be denied once or handed back — never auto-approved."))
                SettingsBullet(text: L("Antigravity 只分析私有暫存副本；不修改原生客戶端資料庫。", "Antigravity 只分析私有临时副本；不修改原生客户端数据库。", "Antigravity is analysed from a private temporary copy; native client databases are never modified."))
                SettingsBullet(text: L("不使用官方 Remote Control 或雲端硬碟，不讀取憑據，不上傳對話；通道限本機同一使用者。", "不使用官方 Remote Control 或云端硬盘，不读取凭据，不上传对话；通道限本地同一用户。", "No vendor Remote Control or cloud drive, no credentials, no uploads; the channel is local to your user account."))
            }
        }
    }

    // MARK: - 小元件

    private func row(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(HUDTheme.textPrimary)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(HUDTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 12)
        }
        .toggleStyle(.switch)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(HUDTheme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var receiverText: String {
        switch model.receiver {
        case .ready: return L("本機接收器已就緒", "本地接收器已就绪", "Local receiver ready")
        case .offline: return L("接收器離線", "接收器离线", "Receiver offline")
        case .occupied: return L("通道正由另一個膠囊使用", "通道正由另一个胶囊使用", "Channel in use by another capsule")
        case .disabled: return L("未啟用", "未启用", "Off")
        }
    }

    private var receiverColor: Color {
        switch model.receiver {
        case .ready: return .green.opacity(0.85)
        case .offline, .occupied: return .orange
        case .disabled: return HUDTheme.textMuted
        }
    }

    private func demoLabel(_ demo: CapsuleSettingsModel.Demo) -> String {
        switch demo {
        case .done: return L("完成", "完成", "Done")
        case .single: return L("單題", "单题", "One question")
        case .multi: return L("多題", "多题", "Several")
        case .grok: return "Grok"
        case .approval: return L("審批", "审批", "Approval")
        }
    }
}
