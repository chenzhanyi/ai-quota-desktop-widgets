import SwiftUI

/// 偏好設定「任務膠囊」分頁：總開關、接收器、監看來源、Grok Bot、遠端桌面、提示音、待處理、接入與示範。
/// 狀態來自 CapsuleSettingsModel，由 CapsuleController 填入並執行動作。
struct CapsuleSettingsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: CapsuleSettingsModel
    @State private var showPrivacyDetails = false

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
                Divider().background(HUDTheme.subtleDivider)
                HStack(spacing: 8) {
                    CapsuleSetupButton(model:model,demo:state.isEphemeralShotMode).controlSize(.small)
                    Button(L("匯出手動範本…", "导出手动模板…", "Export templates…")) { model.generateConfig() }
                        .controlSize(.small)
                    Button(L("使用說明", "使用说明", "Guide")) { model.openGuide() }
                        .controlSize(.small)
                    Spacer()
                }
                caption(model.configMessage ?? L("接入助手可安裝或復原 MCP 與 Hook。Codex 的 Hook 需在客戶端檢閱並信任。", "接入助手可安装或还原 MCP 与 Hook。Codex 的 Hook 需在客户端审阅并信任。", "Connect apps installs or removes MCP and hooks. Review and trust Codex hooks in the client."))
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
            if model.windowAlertsPaused || (model.grokReminders && !model.accessibilityGranted) {
                HStack(spacing:8) {
                    Image(systemName:"lock.shield").foregroundColor(.orange)
                    caption(L("視窗提醒暫停。Codex 原對話與問卷、Grok Bot 和審批視窗需要輔助使用。", "窗口提醒暂停。Codex 原对话与问卷、Grok Bot 和审批窗口需要辅助功能。", "Window alerts paused. Codex chats and forms, Grok Bot and approval alerts need Accessibility."))
                    Spacer()
                    Button(SettingsTab.access.label) { state.requestedSettingsTab = .access }.controlSize(.small)
                }
            }
            caption(L("綠點表示正在監看本機紀錄。無法直接回覆的事件可回原程式處理。", "绿点表示正在监看本地记录。无法直接回复的事件可回原程序处理。", "Green means local history is monitored. Open the original app for events without a reply channel."))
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
            if model.monitoring {
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: 0x51D69B)).frame(width: 6, height: 6)
                    caption(L("目前跟隨「全平台監聽」運作；下方開關可獨立微調。", "当前跟随“全平台监听”运行；下方开关可独立微调。", "Currently synced with Watch All Platforms; toggle below to fine-tune."))
                }
            }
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
            if model.grokReminders && model.accessibilityGranted && !model.grokStatus.isEmpty {
                caption(model.grokStatus)
            }
        }
    }

    private var remoteCard: some View {
        SettingsCard(title: L("截圖與遠端桌面", "截图与远程桌面", "Screenshots & remote desktop")) {
            row(
                L("允許擷取膠囊與問卷", "允许截取胶囊与问卷", "Allow capturing the capsule and questions"),
                L("預設關閉。開啟後，截圖、錄影與畫面分享可能看見膠囊、問卷和草稿。重新啟動會保留選擇。", "默认关闭。开启后，截图、录屏和屏幕共享可能看到胶囊、问卷和草稿。重启会保留选择。", "Off by default. Screenshots, screen recording and sharing may include the capsule, questions and drafts. This choice persists across launches."),
                isOn: Binding(get: { model.remoteCapture }, set: { model.setRemoteCapture($0) })
            )
            HStack(spacing: 10) {
                Text(L("顯示在", "显示在", "Show on"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(HUDTheme.textPrimary)
                Spacer()
                Picker("", selection: Binding<UInt32?>(get: { model.pinnedDisplay }, set: { model.chooseDisplay($0) })) {
                    ForEach(model.displays) { display in
                        Text(display.name).tag(display.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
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
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                    Spacer()
                    Picker("", selection: Binding(get: { model.volumeLevel }, set: { model.setVolume($0) })) {
                        ForEach(Array(model.volumeLevels.enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                }
            }
        }
    }

    private var pendingCard: some View {
        SettingsCard(title: L("待處理與示範", "待处理与示范", "Pending & demos")) {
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
        VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: $showPrivacyDetails) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsBullet(text: L("可透過 aq_ask、相容 Hook，以及 Codex、DeepSeek、Antigravity、Grok 原生問卷提交答案。審批僅能單次拒絕或回原程式處理。", "可通过 aq_ask、兼容 Hook，以及 Codex、DeepSeek、Antigravity、Grok 原生问卷提交答案。审批仅能单次拒绝或回原程序处理。", "Reply via aq_ask, compatible hooks, or Codex, DeepSeek, Antigravity & Grok native forms. Approvals only allow one-time denial or handling in the original app."))
                    SettingsBullet(text: L("Antigravity 只分析私有暫存副本，不修改原生客戶端資料庫。", "Antigravity 只分析私有临时副本，不修改原生客户端数据库。", "Antigravity uses a private temporary copy. The capsule never modifies client databases."))
                    SettingsBullet(text: L("膠囊只在本機同一使用者間傳遞資料，不使用官方 Remote Control 或雲端硬碟，不讀取憑據或上傳對話。", "胶囊仅在本机同一用户间传递数据，不使用官方 Remote Control 或云端硬盘，不读取凭据或上传对话。", "The capsule is local to your user account. No vendor Remote Control, cloud drive, credential access or conversation uploads."))
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 11))
                        .foregroundColor(HUDTheme.textSecondary)
                    Text(L("隱私與安全說明", "隐私与安全说明", "Privacy & Safety Details"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(HUDTheme.textPrimary)
                }
            }
            .accentColor(HUDTheme.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HUDTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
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
