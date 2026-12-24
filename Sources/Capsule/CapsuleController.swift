import AppKit
import Combine
import Foundation

/// 任務膠囊在主程式內的生命週期。由 AppDelegate 持有，選單項目嵌入 AI 額度既有的選單列，
/// 不建立第二個常駐選單列圖示或程序。關閉總開關只停止膠囊（接收器、監看、Grok、面板、
/// 計時器、音訊與系統通知），用量監視照常運作。
final class CapsuleController: NSObject {
    private let presenter = Presenter()
    private let service = LocalService()
    private let signals = HistorySignals()
    private let grok = GrokMonitor()
    private var codexAction: (id:String,token:Progress,receipt:String?)?
    private var remoteForm: (pairID:String, token:Progress, access:NativeFormAccess)?
    private let codexQueue = DispatchQueue(label:"local.aiquota.codex.form",qos:.userInitiated)
    private let nativeAttention = NativeAttentionMonitor()
    private var grokPages = [String:GrokForm.Page]()
    private var grokAction: Progress?
    private let grokQueue = DispatchQueue(label:"local.aiquota.grok.form",qos:.userInitiated)
    private let inbox = Inbox()
    private let remoteBridge: CapsuleRemoteBridge
    private var lastPhoneQuota: RemoteQuotaSnapshot?
    private let remoteChat = RemoteChatService()
    private lazy var sounds = IslandSounds(legacy:UserDefaults(suiteName:"local.aiquota.island")) { [weak self] in
        self?.active == true && self?.awake == true && self?.hidden == false && consoleUnlocked()
    }
    private weak var state: AppState?
    private var cancellables = Set<AnyCancellable>()
    private let model: CapsuleSettingsModel
    private let desktopAccess: Bool
    private var grokStatus = ""
    private var grokEnabled = false
    private var active = false
    private var observing = false
    private var online = false, monitoring = false, awake = false, withdrawing = false
    private var mode = Presentation.pill
    private var deadline: Date?
    private var hidden = false
    private var timer: Timer?
    private var pendingDemo = false

    @MainActor init(state: AppState?) {
        self.state = state
        self.desktopAccess = state?.isEphemeralShotMode != true
        self.model = state?.capsuleSettings ?? CapsuleSettingsModel()
        self.remoteBridge = CapsuleRemoteBridge(ephemeral: state?.isEphemeralShotMode == true)
        super.init()
        inbox.didChange = { [weak self] in self?.syncPending() }
        bindRemoteBridge()
        bindModel()
        presenter.intent = { [weak self] in self?.act($0) }
        service.available = { [weak self] in
            guard let self, self.active else { return false }
            return self.lockedRepliesEnabled || (self.awake && consoleUnlocked())
        }
        service.historyAvailable = { [weak self] in
            guard let self, self.active, self.monitoring, self.online else { return false }
            return self.hasPairedRemote || (self.awake && consoleUnlocked())
        }
        service.message = { [weak self] delivery in
            switch delivery {
            case .show(let event):
                let localForm = (event.codexDesktopQuestion || event.formKey != nil) && self?.desktopAccess == true && AXIsProcessTrusted()
                if localForm, event.codexDesktopQuestion, self?.codexAction?.receipt != nil,
                   self?.inbox.first?.event.codexThread == event.codexThread { self?.codexAction?.token.cancel() }
                self?.add(event.forDisplay(hasAccess:localForm))
            case .close(let id,let state): self?.complete(id,state)
            }
        }
        nativeAttention.message = { [weak self] in self?.service.message($0) }
        grok.message = { [weak self] delivery in
            guard let self else { return }
            // The final native receipt can appear before the worker returns.
            // Only the worker can confirm an in-flight answer or handoff.
            if case .close(let id,_) = delivery, self.inbox.first?.event.id == id,
               self.inbox.first?.busy == true, self.grokAction != nil { return }
            self.service.message(delivery)
        }
        grok.status = { [weak self] text in
            guard let self else { return }
            if self.grokStatus != text {
                self.grokStatus = text
                self.model.grokStatus = text
            }
            self.model.updateAccessibility(AXIsProcessTrusted())
        }
        service.status = { [weak self] in self?.serviceChanged($0) }
        signals.changed = { [weak self] paths in
            guard let self, self.active, self.monitoring, self.online else { return }
            if self.awake && !consoleUnlocked() { self.sleepNow() }
            if self.awake || self.hasPairedRemote { self.service.changed(paths:paths) }
        }
        state?.$settings.map(\.taskCapsuleEnabled).removeDuplicates()
            .receive(on:RunLoop.main)
            .sink { [weak self] enabled in self?.setActive(enabled) }
            .store(in:&cancellables)
        state?.objectWillChange
            .filter { [weak self] in self?.remoteBridge.state == .connected }
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in self?.publishPhoneQuota(sync: false) }
            .store(in: &cancellables)
        if state == nil { setActive(true) }
    }

    func showDemoOnLaunch() {
        pendingDemo = true
        if active && awake { pendingDemo = false; add(.sample(.ask)) }
    }

    // MARK: - 總開關與生命週期

    private func setActive(_ enabled: Bool) {
        guard enabled != active else { return }
        active = enabled
        if enabled { startCapsule() } else { stopCapsule() }
        syncModel()
    }

    private func startCapsule() {
        if desktopAccess {
            presenter.remoteDesktop = CapsuleCapture.load(from:.standard)
            let saved = CapsuleWatchOptions.load(from:.standard)
            monitoring = saved.history
            grokEnabled = saved.grok
            grok.native = saved.forms
        }
        awake = consoleUnlocked()
        hidden = false
        observe(true)
        service.start()
        remoteBridge.startIfEnabled()
        updateTimer()
        if pendingDemo { showDemoOnLaunch() }
    }

    /// Releases every capsule resource. Usage monitoring is unaffected.
    private func stopCapsule() {
        // Closing sockets below reports each request as cancelled; never animate a result.
        awake = false
        timer?.invalidate(); timer = nil
        cancelGrokAction()
        codexAction?.token.cancel()
        codexAction = nil
        remoteForm = nil
        grok.stop()
        nativeAttention.stop()
        grokEnabled = false; grok.native = false
        monitoring = false
        signals.stop()
        sounds.silence()
        remoteBridge.stop()
        service.stop()
        observe(false)
        for card in inbox.cards { inbox.remove(card.event.id) }
        grokPages.removeAll()
        withdrawing = false; deadline = nil; mode = .pill
        presenter.remoteDesktop = false
        presenter.pinnedDisplay = nil
        presenter.hide()
        online = false
        awake = false
    }

    func shutdown() {
        if active { stopCapsule() }
        active = false
    }

    func reopen() {
        guard active else { return }
        if inbox.first != nil { reshow() }
    }

    private func observe(_ on: Bool) {
        guard on != observing else { return }
        observing = on
        let n = NSWorkspace.shared.notificationCenter
        let d = DistributedNotificationCenter.default()
        guard on else {
            n.removeObserver(self)
            d.removeObserver(self)
            NotificationCenter.default.removeObserver(self,name:NSApplication.didChangeScreenParametersNotification,object:nil)
            return
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification,NSWorkspace.screensDidWakeNotification] {
            n.addObserver(self,selector:#selector(reposition),name:name,object:nil)
        }
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            n.addObserver(self,selector:#selector(suspend),name:name,object:nil)
        }
        d.addObserver(self,selector:#selector(suspend),name:Notification.Name("com.apple.screenIsLocked"),object:nil)
        d.addObserver(self,selector:#selector(reposition),name:Notification.Name("com.apple.screenIsUnlocked"),object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(reposition),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
    }

    // MARK: - 偏好設定頁

    private func bindModel() {
        let m = model
        m.refresh = { [weak self] in self?.refreshAll() }
        m.openAccessibilitySettings = { [weak self] in
            guard self?.desktopAccess == true, consoleUnlocked(),
                  let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
            NSWorkspace.shared.open(url)
        }
        m.reconnect = { [weak self] in self?.reconnect() }
        m.checkReceiver = { [weak self] in self?.checkReceiver() }
        m.setMonitoring = { [weak self] in self?.setMonitoring($0) }
        m.setGrokReminders = { [weak self] in self?.setGrokReminders($0) }
        m.setGrokForms = { [weak self] in self?.setGrokForms($0) }
        m.setRemoteCapture = { [weak self] on in
            guard let self, self.active else { return }
            if self.desktopAccess { CapsuleCapture.save(on,to:.standard) }
            self.presenter.remoteDesktop = on
            self.syncModel()
        }
        m.chooseDisplay = { [weak self] in self?.chooseDisplay($0) }
        m.setSoundsEnabled = { [weak self] in self?.sounds.enabled = $0; self?.syncSounds() }
        m.setCue = { [weak self] raw,on in
            guard let cue = IslandCue(rawValue:raw) else { return }
            self?.sounds.setEnabled(cue,on); self?.syncSounds()
        }
        m.setVolume = { [weak self] in self?.sounds.levelIndex = $0; self?.syncSounds() }
        m.preview = { [weak self] raw in if let cue = IslandCue(rawValue:raw) { self?.sounds.audition(cue) } }
        m.showDemo = { [weak self] demo in
            guard let self else { return }
            switch demo {
            case .done: self.add(.sample(.done,.codex))
            case .single: self.add(.sample(.ask,.antigravity,single:true))
            case .multi: self.add(.sample(.ask))
            case .grok: self.add(.sample(.ask,.grok))
            case .approval: self.add(.sample(.approval,.claude))
            }
        }
        m.focusPending = { [weak self] in self?.focusPending($0) }
        m.showPending = { [weak self] in self?.reshow() }
        m.generateConfig = { [weak self] in self?.generateConfig() }
        m.openGuide = { [weak self] in self?.help() }
        m.setRemoteEnabled = { [weak self] on in self?.remoteBridge.setEnabled(on) }
        m.setRemoteAllowLockedReplies = { [weak self] on in self?.remoteBridge.setAllowLockedReplies(on) }
        m.setRemoteAllowLockedNativeForms = { [weak self] on in self?.remoteBridge.setAllowLockedNativeForms(on) }
        m.setRemoteAllowCommands = { [weak self] on in self?.remoteBridge.setAllowRemoteCommands(on) }
        m.saveRemoteWebPassword = { [weak self] url, secret, password, confirmation, completion in
            self?.remoteBridge.updateWebPassword(relayURL: url, relaySecret: secret, password: password,
                                                  confirmation: confirmation, completion: completion)
        }
        m.startRemotePairing = { [weak self] url, secret in
            guard let self else { return }
            self.model.remoteBusy = true
            self.model.remoteError = nil
            self.remoteBridge.startPairing(relayURL: url, relaySecret: secret) { [weak self] _ in
                guard let self else { return }
                self.model.remoteBusy = self.remoteBridge.isRequestingPair
            }
        }
        m.confirmRemotePhone = { [weak self] fingerprint in
            guard let self else { return }
            if !self.remoteBridge.confirmPhone(fingerprint: fingerprint) {
                self.model.remoteError = L("無法確認配對，請產生新碼。", "无法确认配对，请生成新码。", "Pairing could not be verified. Generate a new code.")
            }
        }
        m.revokeRemotePairing = { [weak self] in self?.remoteBridge.revokePairing() }
        m.channelPath = "~/Library/Caches/\(CapsuleRuntime.channel)"
        m.volumeLevels = [L("輕柔", "轻柔", "Soft"), L("標準", "标准", "Normal"), L("清晰", "清晰", "Clear")]
        syncSounds()
    }

    /// 偏好設定頁打開時：重新整理螢幕、來源與授權狀態。
    private func refreshAll() {
        model.remoteAdminURL = remoteBridge.configuredAdminURL ?? ""
        presenter.reconcileDisplays(NSScreen.screens)
        var displays = [CapsuleSettingsModel.Display(id:nil,name:L("跟隨滑鼠所在螢幕", "跟随鼠标所在屏幕", "Follow the pointer"))]
        for (i,screen) in NSScreen.screens.enumerated() {
            guard let id = screen.islandDisplayID else { continue }
            let type = CGDisplayIsBuiltin(id.uint32Value) != 0 ? L("內建", "内建", "Built-in") : L("外接", "外接", "External")
            displays.append(.init(id:id.uint32Value,name:"\(L("螢幕", "屏幕", "Display")) \(i+1) · \(type) · \(Int(screen.frame.width)) × \(Int(screen.frame.height))"))
        }
        model.displays = displays
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots: [(Service,String)] = [(.codex,".codex/sessions"),(.claude,".claude/projects"),
                                         (.deepseek,".dsh/sessions"),(.antigravity,".gemini/antigravity/conversations")]
        model.sources = roots.map { service,path in
            let paths = service == .antigravity ? [path, ".gemini/antigravity-cli/conversations"] : [path]
            let present = paths.contains { folder in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath:home.appendingPathComponent(folder).path,isDirectory:&isDir) && isDir.boolValue
            }
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier:service.bundleID).isEmpty
            let watch = !present ? L("未找到本機紀錄", "未找到本地记录", "No local history")
                : (monitoring && online ? L("唯讀監看中", "只读监看中", "Watching read-only") : L("監看未啟用", "监看未启用", "Not watching"))
            let app = running ? L("程式執行中", "程序运行中", "App running") : L("程式未執行", "程序未运行", "App not running")
            return .init(id:service.rawValue,title:service.title,detail:"\(watch) · \(app)",ok:present && monitoring && online && awake)
        }
        syncModel()
    }

    private func syncModel() {
        let m = model
        m.receiver = !active ? .disabled : (online ? .ready : (service.occupied ? .occupied : .offline))
        m.monitoring = monitoring
        m.grokReminders = grokEnabled
        m.grokForms = grok.native
        m.grokStatus = grokStatus
        m.updateAccessibility(desktopAccess && AXIsProcessTrusted())
        m.remoteCapture = presenter.remoteDesktop
        m.pinnedDisplay = presenter.pinnedDisplay?.uint32Value
        syncPending()
    }

    private func syncSounds() {
        model.soundsEnabled = sounds.enabled
        model.cues = IslandCue.allCases.map { .init(id:$0.rawValue,label:Self.cueLabel($0),enabled:sounds.isEnabled($0)) }
        model.volumeLevel = sounds.levelIndex
    }

    static func cueLabel(_ cue:IslandCue) -> String {
        switch cue {
        case .done: return L("任務完成", "任务完成", "Task done")
        case .review: return L("需要審核", "需要审核", "Needs review")
        case .question: return L("等待作答", "等待作答", "Waiting for answers")
        case .submitted: return L("已提交", "已提交", "Submitted")
        }
    }

    private func syncPending() {
        let items = pendingItems()
        if model.pending != items { model.pending = items }
    }

    private func pendingItems() -> [CapsuleSettingsModel.Pending] {
        inbox.cards.filter { $0.event.kind != .done && !(inbox.first === $0 && mode.isResult) }.map { card in
            let e = card.event
            let kind: String
            switch e.kind {
            case .ask: kind = L("等待作答", "等待作答", "Waiting for answers")
            case .approval: kind = L("權限裁定", "权限裁定", "Permission decision")
            case .notice: kind = L("請回原程式", "请回原程序", "Return to the app")
            case .done: kind = L("完成", "完成", "Done")
            }
            let label = e.source == "原生視窗" ? L("視窗", "窗口", "Window") : L("會話", "会话", "Session")
            let where_ = e.demo ? L("本機示範", "本地示范", "Local demo") : label+" "+e.session
            let busy = card.busy ? " · "+L("等待確認", "等待确认", "Confirming") : ""
            return .init(id:e.id,title:"\(e.provider.title) · \(kind) · \(where_)\(busy)",front:inbox.first === card)
        }
    }

    private func focusPending(_ id:String) {
        guard active, awake, !withdrawing, inbox.first?.busy != true, !mode.isResult else { return }
        guard inbox.bringToFront(id) else { return }
        showNext()
    }
    private func chooseDisplay(_ raw:UInt32?) {
        guard active, awake, !hidden, consoleUnlocked() else { return }
        let id = raw.map { NSNumber(value:$0) }
        guard id == nil || NSScreen.screens.contains(where: { $0.islandDisplayID == id }) else { return }
        presenter.pinnedDisplay = id
        if !withdrawing, let card=inbox.first { presenter.present(card,mode,animate:false,relocate:true) }
        syncModel()
    }
    private func help() {
        if let url = Bundle.main.url(forResource:"CapsuleGuide",withExtension:"md",subdirectory:"Capsule") {
            NSWorkspace.shared.open(url)
        }
    }
    private func generateConfig() {
        do {
            let folder = try IslandConfig.generate()
            model.configMessage = L("已產生於 ", "已生成于 ", "Created in ")+folder.path
            NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("README.md")])
        } catch {
            model.configMessage = L("建立失敗，請檢查 ~/Library/Application Support 的資料夾權限。", "创建失败，请检查 ~/Library/Application Support 的文件夹权限。", "Could not create the files. Check permissions of ~/Library/Application Support.")
        }
    }
    private func checkReceiver() {
        guard let exe = Bundle.main.executableURL, !model.checkingReceiver else { return }
        let task = Process()
        task.executableURL = exe
        task.arguments = ["--check-receiver"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        model.checkingReceiver = true
        model.receiverCheck = nil
        task.terminationHandler = { [weak self] p in
            let ok = p.terminationStatus == 0
            DispatchQueue.main.async {
                self?.model.checkingReceiver = false
                self?.model.receiverCheck = ok ? L("隔離自檢通過", "隔离自检通过", "Isolated self-check passed")
                                               : L("自檢失敗", "自检失败", "Self-check failed")
            }
        }
        do { try task.run() } catch {
            model.checkingReceiver = false
            model.receiverCheck = L("無法啟動自檢", "无法启动自检", "Could not start the self-check")
        }
    }
    private func reconnect() { if active && !online { service.start() } }
    private func saveWatchOptions() {
        guard desktopAccess else { return }
        CapsuleWatchOptions(history:monitoring,grok:grokEnabled,forms:grok.native).save(to:.standard)
    }
    private func setMonitoring(_ on:Bool) {
        guard active, online, on != monitoring else { syncModel(); return }
        // One explicit opt-in covers all sessions, including Grok's local task list.
        // Native forms are still read or written only on an explicit card action.
        monitoring = on
        cancelGrokAction()
        grok.stop()
        grokEnabled = on
        grok.native = on
        grokStatus = ""
        saveWatchOptions()
        syncMonitoring()
        refreshAll()
    }
    private func setGrokReminders(_ on:Bool) {
        guard active, on != grokEnabled else { syncModel(); return }
        if !on && grok.native {
            grok.native = false
            cancelGrokAction()
            grok.stop()
        }
        grokEnabled = on
        if !on { grokStatus = ""; nativeAttention.stop() }
        saveWatchOptions()
        syncMonitoring()
        syncModel()
    }
    private func setGrokForms(_ on:Bool) {
        guard active, on != grok.native else { syncModel(); return }
        cancelGrokAction()
        grok.stop()
        grok.native = on
        if on { grokEnabled = true }
        saveWatchOptions()
        syncMonitoring()
        syncModel()
    }
    private var hasPairedRemote: Bool {
        let config = remoteBridge.currentConfig
        return config.enabled && config.isPaired
    }
    private var lockedRepliesEnabled: Bool {
        hasPairedRemote && remoteBridge.currentConfig.allowLockedReplies
    }
    private var lockedNativeFormsEnabled: Bool {
        desktopAccess && hasPairedRemote && remoteBridge.currentConfig.allowLockedNativeForms
    }
    private func formToken(remoteAccess: NativeFormAccess?) -> Progress {
        let token = Progress(totalUnitCount: 1)
        if let remoteAccess { remoteForm = (remoteBridge.currentConfig.pairId, token, remoteAccess) }
        return token
    }
    private func releaseForm(_ token: Progress) {
        if remoteForm?.token === token { remoteForm = nil }
    }
    private func formAvailable(_ access: NativeFormAccess, token: Progress) -> Bool {
        guard active, !token.isCancelled, access.available else { return false }
        if access == .desktop { return awake }
        return lockedNativeFormsEnabled && remoteForm?.token === token &&
            remoteForm?.pairID == remoteBridge.currentConfig.pairId
    }
    private func syncMonitoring() {
        guard active else { return }
        if desktopAccess && grokEnabled && awake { grok.poll() }
        else if grokEnabled && grok.native && lockedNativeFormsEnabled { grok.pause() }
        else { grok.stop() }
        // Keep file monitoring independent from interactive desktop access.
        let enabled = monitoring && online && (awake || hasPairedRemote)
        if !enabled || !awake { nativeAttention.stop() }
        let lockedSubmission = remoteForm?.access == .locked && codexAction?.token === remoteForm?.token
        if !enabled || (!awake && !lockedSubmission) { codexAction?.token.cancel() }
        if !enabled { signals.stop() }
        service.configure(enabled:enabled,unlocked:awake,signals:enabled && signals.start(),allowLockedReplies:lockedRepliesEnabled)
        updateTimer()
    }
    private func serviceChanged(_ up: Bool) {
        online=up
        syncModel()
        if !model.sources.isEmpty { refreshAll() }
        guard active else { return }
        syncMonitoring()
        if !up {
            for card in inbox.cards where !card.event.demo && card.event.grokRoute == nil && !(card.event.provider == .grok && card.event.source == "唯讀") {
                complete(card.event.id,"uncertain")
            }
        }
    }
    @objc private func suspend() {
        guard active else { return }
        hidden=true
        sleepNow()
        updateTimer()
    }
    private func sleepNow() {
        guard awake else { return }
        awake=false
        cancelGrokAction(keepPages: lockedNativeFormsEnabled)
        sounds.silence()
        if !withdrawing, let card = inbox.first, mode.isResult || card.event.kind == .done {
            if !mode.isResult { remoteBridge.pushClose(taskId: card.event.id, state: "dismissed") }
            inbox.remove(card.event.id)
        }
        withdrawing=false; deadline=nil; mode = .pill
        presenter.hide()
        remoteBridge.pushLockState(locked: true)
        syncMonitoring()
    }
    @objc private func reposition(_ note:Notification) {
        guard active else { return }
        defer { updateTimer() }
        if note.name == NSApplication.didChangeScreenParametersNotification {
            presenter.reconcileDisplays(NSScreen.screens)
        }
        if note.name != NSWorkspace.activeSpaceDidChangeNotification && note.name != NSApplication.didChangeScreenParametersNotification {
            hidden=false
        }
        guard !hidden, consoleUnlocked() else { sleepNow(); return }
        if !awake { awake=true; remoteBridge.pushLockState(locked: false); syncMonitoring() }
        if !withdrawing,let card = inbox.first {
            presenter.present(card,mode,animate:false,relocate:true)
        }
    }
    private func reshow() {
        guard active, awake, !withdrawing, consoleUnlocked() else { return }
        if let card=inbox.first { presenter.present(card,mode,animate:false,relocate:true) }
        else if desktopAccess && grokEnabled { grok.revisit() }
    }
    // The app receives space, lock and sleep notifications independently of the timer.
    // No background UI polling when both monitoring and the panel are inactive.
    private func updateTimer() {
        let interval:TimeInterval = !active || hidden ? 0 : (inbox.first != nil ? 0.25 : (desktopAccess && grokEnabled ? 1 : monitoring || !awake ? 2 : 0))
        if timer?.timeInterval == interval { return }
        timer?.invalidate()
        timer=nil
        guard interval>0 else { return }
        let clock=Timer(timeInterval:interval,repeats:true) { [weak self] _ in self?.tick() }
        clock.tolerance=interval*0.1
        timer=clock
        RunLoop.main.add(clock,forMode:.common)
    }
    private func tick() {
        guard active else { return }
        guard !hidden,consoleUnlocked() else { sleepNow(); return }
        if !awake {
            awake=true; remoteBridge.pushLockState(locked: false); syncMonitoring(); showNext()
            if pendingDemo { showDemoOnLaunch() }
        }
        // The current process, never a parent CLI or a saved preference, is authoritative.
        if desktopAccess && (monitoring || grokEnabled) {
            model.updateAccessibility(AXIsProcessTrusted())
        }
        if desktopAccess && grokEnabled { grok.poll() }
        if desktopAccess && monitoring && online { nativeAttention.poll(includeGrok:grokEnabled) }
        let now=Date()
        for card in inbox.cards {
            if card.event.expired && !card.busy { complete(card.event.id,"expired") }
        }
        if !withdrawing && !mode.isResult { inbox.previewNext(at:now) }
        if let end=deadline,now>=end { dismiss() }
    }
    private func add(_ e:IslandEvent) {
        if awake && !consoleUnlocked() { sleepNow() }
        let remoteHistory = monitoring && hasPairedRemote && (e.source == "唯讀" || e.nativeForm)
        guard active, e.acceptable, awake || remoteHistory || (lockedRepliesEnabled && e.supportsLockedReply) else {
            if e.isInteractive && !e.demo && e.grokRoute == nil && !e.nativeForm { service.send(["id":e.id,"action":"defer"]) }
            return
        }
        if !awake && e.kind == .done {
            // No desktop timer runs while locked. Don't replay completions on unlock.
            let pairID = remoteBridge.currentConfig.pairId
            remoteBridge.pushEvent(e)
            DispatchQueue.main.asyncAfter(deadline:.now()+3.5) { [weak self] in
                guard let self, active, remoteBridge.currentConfig.pairId == pairID else { return }
                remoteBridge.pushClose(taskId:e.id, state:"dismissed")
            }
            return
        }
        let old = inbox.first
        if old?.event.kind == .done && e.kind != .done && !withdrawing,let id=old?.event.id {
            if !mode.isResult { remoteBridge.pushClose(taskId: id, state: "dismissed") }
            inbox.remove(id)
        }
        guard inbox.add(e) else {
            if e.isInteractive && !e.demo && e.grokRoute == nil && !e.nativeForm { service.send(["id":e.id,"action":"defer"]) }
            return
        }
        remoteBridge.pushEvent(e)
        guard awake else { return }
        sounds.arrived(e)
        if inbox.first !== old && !withdrawing { showNext() }
        else if !withdrawing && !mode.isResult { inbox.previewNext(at:Date()) }
    }
    private func showNext() {
        defer { syncPending() }
        updateTimer()
        deadline=nil; mode = .pill
        guard active, awake, let card=inbox.first else { presenter.hide(); return }
        card.announced = true
        if card.event.kind == .done { deadline=Date(timeIntervalSinceNow:3.5) }
        else { inbox.previewNext(at:Date()) }
        presenter.present(card,.pill)
    }
    private func act(_ intent:Intent) {
        guard active,awake,consoleUnlocked(),let card=inbox.first,!card.busy,!mode.isResult,!withdrawing else { return }
        defer { syncPending() }
        switch intent {
        case .expand: mode = .expanded
        case .fold: mode = .pill
        case .next: inbox.next(); showNext(); return
        case .dismiss(let style):
            if card.event.demo || !card.event.isInteractive || card.event.grokRoute != nil || card.event.nativeForm { dismiss(style) }
            return
        case .handoff:
            if card.event.codexThread != nil { runCodex(card,submit:false); return }
            if card.event.grokRoute != nil { runGrok(card,open:true); return }
            if card.event.kind == .notice || card.event.kind == .done || card.event.clientForm { openOriginal(card); return }
            send("defer",card); return
        case .submit:
            if card.event.codexForm { runCodex(card,submit:true); return }
            if card.event.clientForm { runClientForm(card); return }
            if card.event.grokRoute != nil { runGrok(card,open:false) }
            else { send("answers",card) }
            return
        case .decline: send("decline",card); return
        }
        presenter.present(card,mode)
    }
    private func openOriginal(_ card:TaskCard) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:card.event.provider.bundleID)
        guard apps.count == 1, let app = apps.first else { card.handoffFailure = .app; return }
        if card.event.source == "原生視窗" {
            guard nativeAttention.raise(card.event.id,app:app) else { card.handoffFailure = .app; return }
            dismiss()
            return
        }
        // Bringing an app to the front is not proof that the right session was opened.
        guard app.activate() else { card.handoffFailure = .app; return }
        dismiss()
    }
    private func runCodex(_ card:TaskCard, submit:Bool, remoteAccess:NativeFormAccess? = nil) {
        let event = card.event
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:Service.codex.bundleID)
        guard AXIsProcessTrusted() else { card.handoffFailure = .accessibility; return }
        guard desktopAccess, monitoring, online, event.provider == .codex,
              let thread = event.codexThread, codexAction == nil,
              !event.expired, apps.count == 1, let app = apps.first else { card.handoffFailure = .app; return }
        let answers: [CodexAnswer]
        let receipt: String?
        if submit {
            guard event.codexForm, !event.questions.isEmpty, card.drafts.count == event.questions.count,
                  inbox.cards.filter({ $0.event.codexThread == thread && $0.event.codexDesktopQuestion }).count == 1,
                  let choices = try? zip(event.questions,card.drafts).map(CodexAnswer.init),
                  let proof = try? CodexAnswer.receipt(choices) else { card.handoffFailure = .codexQuestion; return }
            answers = choices
            receipt = proof
        } else {
            answers = []
            receipt = nil
        }
        let access = remoteAccess ?? .desktop
        let token = formToken(remoteAccess: remoteAccess)
        codexAction = (event.id,token,receipt)
        card.busy = true
        card.handoffFailure = nil
        deadline = nil
        let form = CodexForm(app:app,thread:thread,token:token,access:access)
        codexQueue.async { [weak self] in
            let result = Result<Void,Error> {
                try form.focus()
                if submit { try form.apply(answers) }
            }
            DispatchQueue.main.async { [weak self,weak card] in
                guard let self, let card, self.codexAction?.token === token else { return }
                guard self.inbox.first === card, self.formAvailable(access, token: token) else {
                    self.complete(event.id,"uncertain")
                    return
                }
                switch result {
                case .success where submit:
                    // The matching native reply can arrive before this callback. A click is not a receipt.
                    DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self] in
                        if self?.codexAction?.token === token { self?.complete(event.id,"uncertain") }
                    }
                case .success: self.complete(event.id,"opened")
                case .failure where form.changed: self.complete(event.id,"uncertain")
                case .failure(let error):
                    self.codexAction = nil
                    self.releaseForm(token)
                    card.busy = false
                    card.handoffFailure = error as? HandoffFailure ?? .app
                    if remoteAccess != nil { self.reportFormFailure(card) }
                    if event.kind == .done { self.deadline = Date(timeIntervalSinceNow:2.5) }
                    self.syncPending()
                }
            }
        }
    }

    /// Same single native-form slot as Codex: one write flow at a time, never retried.
    private func runClientForm(_ card:TaskCard, remoteAccess:NativeFormAccess? = nil) {
        let event = card.event
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:event.provider.bundleID)
        guard desktopAccess, monitoring, online, event.clientForm, let call = event.formKey,
              codexAction == nil, AXIsProcessTrusted(), !event.expired, apps.count == 1, let app = apps.first,
              card.drafts.count == event.questions.count,
              inbox.cards.filter({ $0.event.provider == event.provider && $0.event.formKey == call }).count == 1,
              let answers = try? zip(event.questions,card.drafts).map(NativeAnswer.init) else {
            card.handoffFailure = .app; return
        }
        let access = remoteAccess ?? .desktop
        let token = formToken(remoteAccess: remoteAccess)
        codexAction = (event.id,token,nil)
        card.busy = true
        card.handoffFailure = nil
        deadline = nil
        let form = NativeForm(app:app,provider:event.provider,key:call,token:token,access:access)
        codexQueue.async { [weak self] in
            var confirmed = false
            let result = Result<Void,Error> {
                try form.focus()
                try form.verify(answers.map(\.question))
                try form.apply(answers)
                // While locked, an inaccessible or hidden window is not proof
                // of submission. Wait for the session's actual tool result.
                confirmed = access == .desktop && form.closed()
            }
            DispatchQueue.main.async { [weak self,weak card] in
                guard let self, let card, self.codexAction?.token === token else { return }
                guard self.inbox.first === card, self.formAvailable(access, token: token) else {
                    self.complete(event.id,"uncertain"); return
                }
                switch result {
                case .success where confirmed:
                    // The native card closed right after the final submit.
                    self.complete(event.id,"accepted")
                case .success:
                    // The tool result in the session log closes the card. A click is not a receipt.
                    DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self] in
                        if self?.codexAction?.token === token { self?.complete(event.id,"uncertain") }
                    }
                case .failure where form.changed: self.complete(event.id,"uncertain")
                case .failure:
                    self.codexAction = nil
                    self.releaseForm(token)
                    card.busy = false
                    card.handoffFailure = .app
                    if remoteAccess != nil { self.reportFormFailure(card) }
                    self.syncPending()
                }
            }
        }
    }

    private func cancelGrokAction(keepPages: Bool = false) {
        if let token = grokAction { token.cancel(); releaseForm(token) }
        grokAction = nil
        if !keepPages { grokPages.removeAll() }
        if let card = inbox.first, card.busy, card.event.grokRoute != nil {
            complete(card.event.id,"uncertain")
        }
    }
    private func runGrok(_ card:TaskCard,open:Bool,remoteAccess:NativeFormAccess? = nil) {
        let event = card.event
        guard grok.native, grokAction == nil, let pid = grok.pid, let route = event.grokRoute,
              event.provider == .grok, !event.expired else { return }
        guard open || route.isForm else { return }
        if event.kind == .done { deadline = nil }
        let page = grokPages[event.id]
        let answering = !open && event.kind == .ask
        let draft = card.drafts.first
        if answering {
            guard let page, let draft, page.step.accepts(draft) else { return }
        }
        let access = remoteAccess ?? .desktop
        let token = formToken(remoteAccess: remoteAccess)
        let form = GrokForm(route:route,pid:pid,salt:grok.salt,token:token,expires:event.expires,access:access)
        grokAction = token
        card.handoffFailure = nil
        card.busy = true
        grokQueue.async { [weak self] in
            let result = Result<GrokForm.Page?,Error> {
                if open { try form.openNative(); return nil }
                if answering, let page, let draft { return try form.apply(draft,to:page) }
                let initial = try form.read()
                guard initial.step.selected.isEmpty, initial.step.text.isEmpty else { throw Wire.Failure.invalid }
                return initial
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.grokAction === token else { return }
                self.grokAction = nil
                defer { self.releaseForm(token); self.syncPending() }
                guard self.formAvailable(access, token: token), self.inbox.first === card, self.grok.pid == pid else {
                    self.complete(event.id,"uncertain"); return
                }
                switch result {
                case .success(.some(let next)):
                    var link = route
                    link.step = next.step.number
                    link.total = next.step.total
                    let updated = IslandEvent(id:event.id,provider:.grok,kind:.ask,source:"原生問卷",
                        session:event.session,questions:[next.step.question],expires:event.expires ?? Wire.now+300,grokRoute:link)
                    guard self.inbox.replaceFirst(card,with:updated), let first = self.inbox.first else {
                        self.complete(event.id,"expired"); return
                    }
                    self.grokPages[event.id] = next
                    self.remoteBridge.pushEvent(updated)
                    if access == .desktop {
                        self.mode = .expanded
                        self.presenter.present(first,.expanded)
                    }
                case .success(nil): self.complete(event.id,open ? "opened" : "accepted")
                case .failure:
                    if answering || event.kind == .done { self.complete(event.id,"uncertain") }
                    else { card.busy = false; card.handoffFailure = .app }
                }
            }
        }
    }
    private func send(_ action:String,_ card:TaskCard) {
        guard let payload=card.submission(action) else { return }
        if card.event.demo { complete(card.event.id,"accepted") }
        else if !service.send(payload) { complete(card.event.id,"uncertain") }
    }
    private func complete(_ id:String,_ outcome:String) {
        defer { syncPending() }
        let state: String
        if let active = codexAction, active.id == id {
            active.token.cancel()
            releaseForm(active.token)
            codexAction = nil
            if let receipt = active.receipt {
                state = outcome == receipt ? "accepted" : "uncertain"
            } else { state = outcome.hasPrefix("codex-reply-") ? "resolved" : outcome }
        } else { state = outcome.hasPrefix("codex-reply-") ? "resolved" : outcome }
        grokPages[id] = nil
        remoteBridge.pushClose(taskId: id, state: state)
        guard let card=inbox.first else { return }
        guard !withdrawing, id==card.event.id else {
            if let queued=inbox.cards.first(where: { $0.event.id==id }) { sounds.closed(queued,state:state) }
            inbox.remove(id)
            return
        }
        guard !mode.isResult else { return }
        if !awake { inbox.remove(id); return }
        sounds.closed(card,state:state)
        let result: Presentation
        switch state {
        case "accepted" where card.busy: result = .result(card.event.kind == .approval ? "已提交拒絕" : "已提交",true)
        case "opened": result = .result("已開啟原生對話",true)
        case "resolved": result = .result("原會話已處理",true)
        case "cleared": result = .result("已無待處理提示",true)
        case "untracked": result = .result("已停止追蹤",false)
        case "deferred": result = .result("請回原程式",false)
        case "expired": result = .result("已過期",false)
        case "cancelled": result = .result("已取消",false)
        default: result = .result("請核對原會話",false)
        }
        mode=result
        deadline=Date(timeIntervalSinceNow:1.75)
        presenter.present(card,mode)
    }
    private func dismiss(_ style:Retraction = .normal) {
        guard !withdrawing, let card = inbox.first, inbox.beginRetraction() else { return }
        grokPages[card.event.id] = nil
        remoteBridge.pushClose(taskId: card.event.id, state: "dismissed")
        deadline=nil; withdrawing=true
        presenter.retract(style) { [weak self] in
            guard let self else { return }
            self.withdrawing=false
            self.showNext()
        }
    }

    // MARK: - Remote Phone Bridge

    @MainActor private func publishPhoneQuota(sync: Bool) {
        guard active, remoteBridge.state == .connected, let state else { return }
        let snapshot = CapsuleRemoteQuota(
            settings: state.settings, usage: state.usage, codex: state.codexQuota,
            codexVerified: state.codexOfficialSyncSucceeded, localCodex: state.codexLocalQuota,
            claude: state.claudeCardQuota, localClaude: state.claudeQuota,
            claudeFailed: state.claudeQuotaError != nil, claudeOnline: state.isClaudeDesktopRunning,
            antigravity: state.antigravityQuota, deepSeek: state.deepSeekSnapshot,
            traffic: state.trafficSnapshot, grok: state.grokBotSnapshot,
            codexDenied: state.codexAccessDenied, claudeDenied: state.claudeAccessDenied
        ).snapshot()
        // Initial presence and the client's sync request can arrive together.
        if let last = lastPhoneQuota, last.cards == snapshot.cards, !sync || last.updatedAt == snapshot.updatedAt { return }
        lastPhoneQuota = snapshot
        remoteBridge.pushQuota(snapshot)
    }

    @MainActor private func bindRemoteBridge() {
        syncRemoteModel(
            state: remoteBridge.state,
            cfg: remoteBridge.currentConfig,
            pairCode: remoteBridge.activePairCode,
            error: remoteBridge.errorMessage
        )
        remoteBridge.onStateChanged = { [weak self] st, cfg, pairCode, err in
            if let action = self?.remoteForm, !cfg.enabled || action.pairID != cfg.pairId ||
                (action.access == .locked && !cfg.allowLockedNativeForms) {
                action.token.cancel()
                self?.remoteForm = nil
            }
            self?.syncRemoteModel(state: st, cfg: cfg, pairCode: pairCode, error: err)
            if self?.awake == false { self?.syncMonitoring() }
        }
        let chat = remoteChat
        var icons: [String: String]?
        remoteBridge.capsProvider = { enabled in
            if icons == nil {
                icons = Dictionary(uniqueKeysWithValues: Service.allCases.compactMap { item in
                    AppIconLoader.shared.phoneIcon(for: item.provider, bundleID: item.bundleID).map { (item.rawValue, $0) }
                })
            }
            var message = chat.caps(commandsEnabled: enabled)
            message.icons = icons
            return message
        }
        remoteBridge.onRemoteAction = { [weak self] action in
            self?.handleRemoteAction(action)
        }
    }

    private func syncRemoteModel(
        state: CapsuleRemoteBridge.ConnectionState,
        cfg: CapsuleRemoteConfig,
        pairCode: CapsuleRemotePairCode?,
        error: String?
    ) {
        if state != .connected { lastPhoneQuota = nil }
        let m = model
        m.remoteEnabled = cfg.enabled
        m.remoteRelayURL = cfg.relayURL
        m.remotePeerName = cfg.phoneName
        m.remoteBusy = remoteBridge.isRequestingPair
        m.remoteFingerprint = remoteBridge.pendingFingerprint
        m.remotePairCode = pairCode?.pairCode
        m.remotePairURL = pairCode?.universalURL
        m.remotePairExpiresAt = pairCode?.expiresAt
        m.remoteError = error
        m.remoteAllowLockedReplies = cfg.allowLockedReplies
        m.remoteAllowLockedNativeForms = cfg.allowLockedNativeForms
        m.remoteAllowCommands = cfg.allowRemoteCommands
        switch state {
        case .disabled: m.remoteStatus = .disabled
        case .unconfigured: m.remoteStatus = .unconfigured
        case .connecting: m.remoteStatus = .connecting
        case .waitingForPair: m.remoteStatus = .waitingForPair
        case .pairedOffline: m.remoteStatus = .pairedOffline
        case .connected: m.remoteStatus = .connected
        }
    }

    private func handleRemoteAction(_ action: RemoteIncomingAction) {
        guard active, hasPairedRemote else { return }
        if awake && !consoleUnlocked() { sleepNow() }
        let unlocked = awake && consoleUnlocked()
        switch action {
        case .chat(let request):
            let bridge = remoteBridge
            let pairID = bridge.currentConfig.pairId
            guard bridge.currentConfig.enabled, bridge.currentConfig.isPaired else { return }
            remoteChat.handle(request, commandsEnabled: bridge.currentConfig.allowRemoteCommands) { msg in
                DispatchQueue.main.async {
                    // A reply may outlive the paired phone that requested it.
                    guard bridge.currentConfig.enabled, bridge.currentConfig.pairId == pairID else { return }
                    bridge.pushChat(msg)
                }
            }
        case .sync:
            // A completed card stays on screen briefly after the phone received its close.
            let pending = inbox.cards.filter { !$0.event.expired && !(mode.isResult && inbox.first === $0) }
            remoteBridge.pushSnapshot(cards: pending, macLocked: !unlocked)
            Task { @MainActor [weak self] in self?.publishPhoneQuota(sync: true) }
        case .dismiss(let taskId):
            guard !inbox.cards.contains(where: { $0.event.id == taskId && $0.busy }) else { return }
            if unlocked, inbox.first?.event.id == taskId {
                dismiss(.normal)
            } else if let card = inbox.cards.first(where: { $0.event.id == taskId }),
                      card.event.demo || !card.event.isInteractive || card.event.grokRoute != nil || card.event.nativeForm {
                inbox.remove(taskId)
                remoteBridge.pushClose(taskId: taskId, state: "dismissed")
                syncPending()
            }
        case .decline(let taskId):
            guard let card = inbox.cards.first(where: { $0.event.id == taskId }),
                  !card.busy, card.event.kind == .approval, !card.event.expired else {
                remoteBridge.pushClose(taskId: taskId, state: "cancelled")
                return
            }
            guard unlocked || (lockedRepliesEnabled && card.event.supportsLockedReply) else {
                remoteBridge.pushLockState(locked: true)
                return
            }
            send("decline", card)
        case .submit(let taskId, let answers):
            guard let card = inbox.cards.first(where: { $0.event.id == taskId }),
                  card.event.kind == .ask, !card.event.expired else {
                remoteBridge.pushClose(taskId: taskId, state: "cancelled")
                return
            }
            guard !card.busy else { return }
            let native = card.event.nativeForm || card.event.grokRoute != nil
            guard unlocked || card.event.permitsLockedSubmission(replies: lockedRepliesEnabled, nativeForms: lockedNativeFormsEnabled) else {
                remoteBridge.pushLockState(locked: true)
                remoteBridge.pushSubmitError(taskId: taskId, error: "Mac 未允許鎖屏提交這份問卷。")
                return
            }
            guard let drafts = remoteDrafts(answers, for: card) else {
                remoteBridge.pushSubmitError(taskId: taskId, error: "答案與目前的問卷不符，請重新核對。")
                return
            }
            let access: NativeFormAccess = unlocked ? .desktop : .locked
            if native {
                guard access.available, AXIsProcessTrusted() else {
                    remoteBridge.pushSubmitError(taskId: taskId, error: "無法存取原問卷，請確認 Mac 的輔助使用權限及登入狀態。")
                    return
                }
                guard !withdrawing, inbox.first?.busy != true, !mode.isResult else {
                    remoteBridge.pushSubmitError(taskId: taskId, error: "Mac 正在處理另一項提醒，請稍後再試。")
                    return
                }
                if inbox.first !== card {
                    guard inbox.bringToFront(taskId) else { return }
                    showNext()
                }
            }
            card.drafts = drafts
            if card.event.codexForm { runCodex(card, submit: true, remoteAccess: access) }
            else if card.event.clientForm { runClientForm(card, remoteAccess: access) }
            else if card.event.grokRoute != nil { runGrok(card, open: false, remoteAccess: access) }
            else { send("answers", card) }
            if native && !card.busy { reportFormFailure(card) }
        }
    }

    private func reportFormFailure(_ card: TaskCard) {
        let reason: String
        switch card.handoffFailure {
        case .accessibility: reason = "請在 Mac 授予 AI 額度輔助使用權限。"
        case .codexDraft: reason = "原問卷已有草稿，請在 Mac 核對。"
        case .codexTitle, .codexWindow, .codexRow: reason = "無法定位唯一的 Codex 對話，請在 Mac 開啟原問卷。"
        default: reason = "無法核對原問卷，請在 Mac 確認問卷仍開啟。"
        }
        remoteBridge.pushSubmitError(taskId: card.event.id, error: reason)
    }

    private func remoteDrafts(_ answers: [RemoteAnswerDTO], for card: TaskCard) -> [Draft]? {
        let questions = card.event.questions
        guard answers.count == questions.count, card.drafts.count == questions.count else { return nil }
        var rebuilt: [Draft] = []
        rebuilt.reserveCapacity(questions.count)
        for (q, ans) in zip(questions, answers) {
            guard ans.id == q.id else { return nil }
            var picks = Set<Int>()
            for idx in ans.selected {
                guard q.options.indices.contains(idx) else { return nil }
                picks.insert(idx)
            }
            let cleanOther = ans.other.trimmingCharacters(in: .whitespacesAndNewlines)
            let draft = Draft(selected: picks, custom: !cleanOther.isEmpty, text: cleanOther)
            guard draft.valid(q) else { return nil }
            rebuilt.append(draft)
        }
        return rebuilt
    }
}
