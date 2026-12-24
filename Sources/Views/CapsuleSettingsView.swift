import CoreImage.CIFilterBuiltins
import SwiftUI

/// 偏好設定「任務膠囊」分頁：總開關、接收器、監看來源、Grok Bot、遠端桌面、提示音、待處理、接入與示範。
/// 狀態來自 CapsuleSettingsModel，由 CapsuleController 填入並執行動作。
struct CapsuleSettingsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: CapsuleSettingsModel
    @State private var showPrivacyDetails = false
    @State private var relayURLDraft = ""
    @State private var relaySecretDraft = ""
    @State private var webPassword = ""
    @State private var webConfirmation = ""
    @State private var webSaving = false
    @State private var webStatus: String?
    @State private var webSaved = false
    @State private var copiedPairLink = false

    private var enabled: Bool { state.settings.taskCapsuleEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            masterCard
            if enabled {
                sourcesCard
                grokCard
                remotePhoneCard
                remoteCard
                soundCard
                pendingCard
            }
            privacyCard
        }
        .padding(20)
        .onAppear {
            model.refresh()
            if relayURLDraft.isEmpty {
                relayURLDraft = model.remoteRelayURL.isEmpty ? model.remoteAdminURL : model.remoteRelayURL
            }
        }
        .onChange(of: enabled) { _, _ in model.refresh() }
        .onChange(of: relayURLDraft) { _, _ in clearRelayFields() }
        .onChange(of: model.remoteEnabled) { _, on in if !on { clearRelayFields() } }
        .onDisappear { clearRelayFields() }
    }

    private func clearRelayFields() {
        relaySecretDraft = ""
        webPassword = ""
        webConfirmation = ""
        webStatus = nil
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

    private var remotePhoneCard: some View {
        SettingsCard(title: L("手機遠端膠囊", "手机远程胶囊", "Remote phone")) {
            row(
                L("啟用遠端同步", "启用远程同步", "Enable remote sync"),
                L("配對後，手機可透過自建中繼查看對話、接收提醒、回答問卷或拒絕操作。內容採用端對端加密。", "配对后，手机可通过自建中继查看对话、接收提醒、回答问卷或拒绝操作。内容采用端到端加密。", "The paired phone can read conversations, receive alerts, answer questions and decline requests through your relay. Content is end-to-end encrypted."),
                isOn: Binding(get: { model.remoteEnabled }, set: { model.setRemoteEnabled($0) })
            )
            if model.remoteEnabled {
                Divider().background(HUDTheme.subtleDivider)
                HStack(spacing: 8) {
                    Circle().fill(remoteStatusColor).frame(width: 7, height: 7)
                    Text(remoteStatusText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(HUDTheme.textPrimary)
                    Spacer()
                    if model.remoteStatus == .connected || model.remoteStatus == .pairedOffline || model.remoteStatus == .waitingForPair {
                        Button(L("解除配對", "解除配对", "Unpair")) { model.revokeRemotePairing() }
                            .controlSize(.small)
                    }
                }
                if let err = model.remoteError, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text(L("中繼網址", "中继地址", "Relay URL"))
                            .font(.system(size: 12))
                            .foregroundColor(HUDTheme.textSecondary)
                            .frame(width: 72, alignment: .leading)
                        TextField("https://relay.yourdomain.com", text: $relayURLDraft)
                            .disabled(webSaving || model.remoteBusy)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                    HStack(spacing: 10) {
                        Text(L("管理密鑰", "管理密钥", "Admin key"))
                            .font(.system(size: 12))
                            .foregroundColor(HUDTheme.textSecondary)
                            .frame(width: 72, alignment: .leading)
                        SecureField(L("手動輸入可取代本機密鑰", "手动输入可替代本机密钥", "Enter a key to override the local one"), text: $relaySecretDraft)
                            .disabled(webSaving || model.remoteBusy)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                    if !model.remoteAdminURL.isEmpty {
                        caption(L("此 Mac 已設定管理密鑰，僅用於 \(model.remoteAdminURL)。", "此 Mac 已设置管理密钥，仅用于 \(model.remoteAdminURL)。", "This Mac has an administrator secret for \(model.remoteAdminURL) only."))
                    }
                    HStack(spacing: 8) {
                        Button(model.remoteBusy
                               ? L("產生配對碼中…", "生成配对码中…", "Generating…")
                               : L("產生配對 QR Code", "生成配对 QR Code", "Generate Pairing QR")) {
                            model.startRemotePairing(relayURLDraft, relaySecretDraft)
                            relaySecretDraft = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ProviderKind.overview.brandColor)
                        .controlSize(.small)
                        .disabled(model.remoteBusy || webSaving || relayURLDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                    }
                    .padding(.top, 2)
                }

                if let fingerprint = model.remoteFingerprint {
                    Divider().background(HUDTheme.subtleDivider)
                    caption(L("請與手機上的指紋逐組核對。沒有顯示或不一致時請取消。", "请与手机上的指纹逐组核对。没有显示或不一致时请取消。", "Compare every group with your phone. Cancel if missing or different."))
                    Text(fingerprint).font(.system(size: 16, weight: .bold, design: .monospaced))
                    HStack {
                        Button(L("取消配對", "取消配对", "Cancel pairing")) { model.revokeRemotePairing() }
                        Button(L("指紋一致，確認配對", "指纹一致，确认配对", "Fingerprints match. Pair")) {
                            model.confirmRemotePhone(fingerprint)
                        }
                    }.disabled(model.remoteBusy)
                } else if let code = model.remotePairCode, let pairURL = model.remotePairURL {
                    Divider().background(HUDTheme.subtleDivider)
                    HStack(alignment: .top, spacing: 14) {
                        if let qrImg = Self.makeQRImage(pairURL) {
                            Image(nsImage: qrImg)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 116, height: 116)
                                .padding(6)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("請在 2 分鐘內用手機掃碼或輸入配對碼", "请在 2 分钟内用手机扫码或输入配对码", "Scan on your phone or enter this code within 2 min"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(HUDTheme.textPrimary)
                            Text(code)
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: 0x51D69B))
                                .textSelection(.enabled)
                            HStack(spacing: 8) {
                                Button(copiedPairLink ? L("已複製連結", "已复制链接", "Link copied") : L("複製配對連結", "复制配对链接", "Copy pairing link")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(pairURL, forType: .string)
                                    copiedPairLink = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedPairLink = false }
                                }
                                .controlSize(.small)
                            }
                            caption(L("Android App 與手機瀏覽器皆可直接開啟此連結完成加密配對。", "Android App 与手机浏览器均可直接打开此链接完成加密配对。", "Works with both the Android app and mobile web PWA."))
                        }
                    }
                }

                Divider().background(HUDTheme.subtleDivider)
                webPasswordSettings
                Divider().background(HUDTheme.subtleDivider)
                row(
                    L("Mac 鎖屏時允許回覆 MCP / Hook 任務", "Mac 锁屏时允许回复 MCP / Hook 任务", "Allow MCP / Hook replies while Mac is locked"),
                    L("已配對手機可在鎖屏時回覆 MCP 和 Hook 問卷，或拒絕本次操作。", "已配对手机可在锁屏时回复 MCP 和 Hook 问卷，或拒绝本次操作。", "A paired phone can answer MCP and Hook questions or deny a request while the Mac is locked."),
                    isOn: Binding(get: { model.remoteAllowLockedReplies }, set: { model.setRemoteAllowLockedReplies($0) })
                )

                Divider().background(HUDTheme.subtleDivider)
                row(
                    L("Mac 鎖屏時允許提交原生問卷", "Mac 锁屏时允许提交原生问卷", "Allow native forms while Mac is locked"),
                    L("只授權目前配對的手機，重新配對後須再開啟。Mac 須保持喚醒並授予輔助使用權限。無法在背景核對原問卷時會停止。", "只授权当前配对的手机，重新配对后须再次开启。Mac 须保持唤醒并授予辅助功能权限。无法在后台核对原问卷时会停止。", "Applies to the current pairing only. Keep the Mac awake and grant Accessibility access. Submission stops if the original form cannot be verified in the background."),
                    isOn: Binding(get: { model.remoteAllowLockedNativeForms }, set: { model.setRemoteAllowLockedNativeForms($0) })
                )
                .disabled(!model.remoteAllowLockedNativeForms && model.remoteStatus != .connected && model.remoteStatus != .pairedOffline)

                Divider().background(HUDTheme.subtleDivider)
                row(
                    L("允許手機傳送文字指令", "允许手机发送文字指令", "Allow phone to send text commands"),
                    L("預設關閉。手機可接續 Codex、Claude Code、Antigravity CLI 與前景的 DeepSeek Harness 對話，指令可能修改檔案。Harness 需解鎖 Mac 並授予輔助使用權限。僅限信任的手機。", "默认关闭。手机可接续 Codex、Claude Code、Antigravity CLI 与前台的 DeepSeek Harness 对话，指令可能修改文件。Harness 需解锁 Mac 并授予辅助使用权限。仅限信任的手机。", "Off by default. A trusted phone can resume Codex, Claude Code, Antigravity CLI and the active DeepSeek Harness chat. Commands may edit files. Harness requires an unlocked Mac and Accessibility access."),
                    isOn: Binding(get: { model.remoteAllowCommands }, set: { model.setRemoteAllowCommands($0) })
                )
            }
        }
    }

    private var webPasswordSettings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L("網頁訪問密碼", "网页访问密码", "Web access password"))
                .font(.system(size: 12, weight: .medium))
            caption(L("至少 12 個字元。儲存後，手機配對保持不變。", "至少 12 个字符。保存后，手机配对保持不变。", "Use at least 12 characters. Saving leaves your phone paired."))
            HStack(spacing: 8) {
                SecureField(L("新密碼", "新密码", "New password"), text: $webPassword)
                SecureField(L("確認密碼", "确认密码", "Confirm password"), text: $webConfirmation)
                Button(webSaving ? L("儲存中…", "保存中…", "Saving…") : L("儲存密碼", "保存密码", "Save password")) {
                    webSaving = true
                    webStatus = nil
                    model.saveRemoteWebPassword(relayURLDraft, relaySecretDraft, webPassword, webConfirmation) { error in
                        webSaving = false
                        webSaved = error == nil
                        if webSaved { clearRelayFields() }
                        webStatus = error ?? L("網頁密碼已更新。", "网页密码已更新。", "Web password updated.")
                    }
                }
                .controlSize(.small)
                .disabled(webPassword.isEmpty || webConfirmation.isEmpty || relayURLDraft.isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            .disabled(webSaving || model.remoteBusy)
            if let webStatus {
                Text(webStatus)
                    .font(.system(size: 11))
                    .foregroundColor(webSaved ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var remoteStatusText: String {
        switch model.remoteStatus {
        case .disabled: return L("未啟用", "未启用", "Off")
        case .unconfigured: return L("尚未配對手機", "尚未配对手机", "Not paired yet")
        case .connecting: return L("正在連線至中繼伺服器…", "正在连接至中继服务器…", "Connecting to relay…")
        case .waitingForPair: return L("等待手機掃碼確認配對…", "等待手机扫码确认配对…", "Waiting for phone to claim code…")
        case .pairedOffline:
            let name = model.remotePeerName.isEmpty ? "Android" : model.remotePeerName
            return L("已配對 \(name) · 目前離線", "已配对 \(name) · 当前离线", "Paired with \(name) · Offline")
        case .connected:
            let name = model.remotePeerName.isEmpty ? "Android" : model.remotePeerName
            return L("已加密連線 · \(name)", "已加密连接 · \(name)", "Encrypted · \(name)")
        }
    }

    private var remoteStatusColor: Color {
        switch model.remoteStatus {
        case .connected: return Color(hex: 0x51D69B)
        case .waitingForPair, .connecting, .pairedOffline: return .orange
        case .disabled, .unconfigured: return HUDTheme.textMuted
        }
    }

    private static func makeQRImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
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
                    SettingsBullet(text: L("膠囊預設只在本機運作。啟用遠端同步並配對後，手機可讀取對話並收到任務內容。", "胶囊默认仅在本机运行。启用远程同步并配对后，手机可读取对话并接收任务内容。", "The capsule runs locally by default. Once you enable remote sync and pair a phone, it can read your conversations and receive task details."))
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
