import AppKit
import Combine
import Foundation

/// 任務膠囊在主程式內的生命週期。由 AppDelegate 持有，選單項目嵌入 AI 額度既有的選單列，
/// 不建立第二個常駐選單列圖示或程序。關閉總開關只停止膠囊（接收器、監看、Grok、面板、
/// 計時器、音訊與系統通知），用量監視照常運作。
final class CapsuleController: NSObject, NSMenuDelegate {
    private let presenter = Presenter()
    private let service = LocalService()
    private let signals = HistorySignals()
    private let grok = GrokMonitor()
    private var grokPages = [String:GrokForm.Page]()
    private var grokAction: Progress?
    private let grokQueue = DispatchQueue(label:"local.aiquota.grok.form",qos:.userInitiated)
    private let inbox = Inbox()
    private lazy var sounds = IslandSounds(legacy:UserDefaults(suiteName:"local.aiquota.island")) { [weak self] in
        self?.active == true && self?.awake == true && self?.hidden == false && consoleUnlocked()
    }
    private weak var state: AppState?
    private var cancellables = Set<AnyCancellable>()
    private let root = NSMenuItem()
    private let menu = NSMenu()
    private var statusItem: NSMenuItem!
    private var pendingItem: NSMenuItem!
    private var settingsItem: NSMenuItem!
    private let model: CapsuleSettingsModel
    /// 開啟偏好設定的「任務膠囊」分頁，由 AppDelegate 接上。
    var openSettings: () -> Void = {}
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
        self.model = state?.capsuleSettings ?? CapsuleSettingsModel()
        super.init()
        bindModel()
        buildMenu()
        presenter.intent = { [weak self] in self?.act($0) }
        service.available = { [weak self] in self?.active == true && self?.awake == true && consoleUnlocked() }
        service.message = { [weak self] delivery in
            switch delivery {
            case .show(let event): self?.add(event)
            case .close(let id,let state): self?.complete(id,state)
            }
        }
        grok.message = { [weak self] delivery in
            guard let self else { return }
            // The final native receipt can appear before the worker returns.
            // Only the worker can confirm an in-flight answer or handoff.
            if case .close(let id,_) = delivery, self.inbox.first?.event.id == id,
               self.inbox.first?.busy == true, self.grokAction != nil { return }
            self.service.message(delivery)
        }
        grok.status = { [weak self] in
            self?.grokStatus = $0
            self?.model.grokStatus = $0
        }
        service.status = { [weak self] in self?.serviceChanged($0) }
        signals.changed = { [weak self] in
            guard let self, self.active, self.monitoring, self.online, self.awake else { return }
            if consoleUnlocked() { self.service.changed() }
            else { self.sleepNow() }
        }
        state?.$settings.map(\.taskCapsuleEnabled).removeDuplicates()
            .receive(on:RunLoop.main)
            .sink { [weak self] enabled in self?.setActive(enabled) }
            .store(in:&cancellables)
        if state == nil { setActive(true) }
    }

    /// 嵌入主選單的「任務膠囊」項目。主選單每次打開都會重建，因此沿用同一個項目即可。
    var menuItem: NSMenuItem {
        root.menu?.removeItem(root)
        refreshMenu()
        return root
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
        refreshMenu()
    }

    private func startCapsule() {
        awake = consoleUnlocked()
        hidden = false
        observe(true)
        service.start()
        updateTimer()
        if pendingDemo { showDemoOnLaunch() }
    }

    /// Releases every capsule resource. Usage monitoring is unaffected.
    private func stopCapsule() {
        // Closing sockets below reports each request as cancelled; never animate a result.
        awake = false
        timer?.invalidate(); timer = nil
        cancelGrokAction()
        grok.stop()
        grokEnabled = false; grok.native = false
        monitoring = false
        signals.stop()
        sounds.silence()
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

    // MARK: - 選單（精簡：狀態、待處理、開啟設定）

    private func buildMenu() {
        root.title = L("任務膠囊", "任务胶囊", "Task Capsule")
        root.image = NSImage(systemSymbolName:"capsule.fill",accessibilityDescription:nil)
        root.submenu = menu
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem = menu.addItem(withTitle:"",action:nil,keyEquivalent:"")
        statusItem.isEnabled = false
        pendingItem = menu.addItem(withTitle:"",action:nil,keyEquivalent:"")
        pendingItem.submenu = NSMenu()
        pendingItem.submenu?.autoenablesItems = false
        pendingItem.submenu?.delegate = self
        menu.addItem(.separator())
        settingsItem = menu.addItem(withTitle:L("任務膠囊設定…", "任务胶囊设置…", "Task Capsule Settings…"),
                                    action:#selector(showSettings),keyEquivalent:"")
        settingsItem.target = self
    }

    private func refreshMenu() {
        syncModel()
        statusItem.title = statusText
        let pending = inbox.cards.filter { $0.event.kind != .done }.count
        pendingItem.title = L("待處理（\(pending)）", "待处理（\(pending)）", "Pending (\(pending))")
        pendingItem.isHidden = !active || pending == 0
    }

    private var statusText: String {
        guard active else { return L("未啟用", "未启用", "Off") }
        if online { return monitoring ? L("接收器就緒 · 監看中", "接收器就绪 · 监看中", "Receiver ready · Watching")
                                      : L("接收器就緒", "接收器就绪", "Receiver ready") }
        if service.occupied { return L("通道正由另一個膠囊使用", "通道正由另一个胶囊使用", "Channel used by another capsule") }
        return L("接收器離線", "接收器离线", "Receiver offline")
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === self.menu { refreshMenu() }
    }

    func menuNeedsUpdate(_ menu:NSMenu) {
        if menu === self.menu { refreshMenu(); return }
        if menu === pendingItem.submenu { pendingMenu(menu) }
    }

    private func pendingMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let show = menu.addItem(withTitle:L("顯示目前項目", "显示当前项目", "Show Current Item"),action:#selector(reshow),keyEquivalent:"")
        show.target = self
        menu.addItem(.separator())
        for item in pendingItems() {
            let mi = menu.addItem(withTitle:(item.front ? "▸ " : "")+item.title,action:#selector(focusPendingItem(_:)),keyEquivalent:"")
            mi.target = self
            mi.representedObject = item.id
            mi.isEnabled = !(inbox.first?.busy ?? false) && !withdrawing
        }
    }

    @objc private func showSettings() { openSettings() }
    @objc private func focusPendingItem(_ item:NSMenuItem) {
        if let id = item.representedObject as? String { focusPending(id) }
    }

    // MARK: - 偏好設定頁

    private func bindModel() {
        let m = model
        m.refresh = { [weak self] in self?.refreshAll() }
        m.reconnect = { [weak self] in self?.reconnect() }
        m.checkReceiver = { [weak self] in self?.checkReceiver() }
        m.setMonitoring = { [weak self] in self?.setMonitoring($0) }
        m.setGrokReminders = { [weak self] in self?.setGrokReminders($0) }
        m.setGrokForms = { [weak self] in self?.setGrokForms($0) }
        m.setRemoteCapture = { [weak self] on in
            guard let self, self.active else { return }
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
        m.channelPath = "~/Library/Caches/\(CapsuleRuntime.channel)"
        m.volumeLevels = [L("輕柔", "轻柔", "Soft"), L("標準", "标准", "Normal"), L("清晰", "清晰", "Clear")]
        syncSounds()
    }

    /// 偏好設定頁打開時：重新整理螢幕、來源與授權狀態。
    private func refreshAll() {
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
            var isDir: ObjCBool = false
            let present = FileManager.default.fileExists(atPath:home.appendingPathComponent(path).path,isDirectory:&isDir) && isDir.boolValue
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier:service.bundleID).isEmpty
            let watch = !present ? L("未找到本機紀錄", "未找到本地记录", "No local history")
                : (monitoring && online ? L("唯讀監看中", "只读监看中", "Watching read-only") : L("監看未啟用", "监看未启用", "Not watching"))
            let app = running ? L("程式執行中", "程序运行中", "App running") : L("程式未執行", "程序未运行", "App not running")
            return .init(id:service.rawValue,title:service.title,detail:"\(watch) · \(app)",ok:present)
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
        m.accessibilityGranted = AXIsProcessTrusted()
        m.remoteCapture = presenter.remoteDesktop
        m.pinnedDisplay = presenter.pinnedDisplay?.uint32Value
        m.pending = pendingItems()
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

    private func pendingItems() -> [CapsuleSettingsModel.Pending] {
        inbox.cards.filter { $0.event.kind != .done }.map { card in
            let e = card.event
            let kind: String
            switch e.kind {
            case .ask: kind = L("等待作答", "等待作答", "Waiting for answers")
            case .approval: kind = L("權限裁定", "权限裁定", "Permission decision")
            case .notice: kind = L("請回原程式", "请回原程序", "Return to the app")
            case .done: kind = L("完成", "完成", "Done")
            }
            let where_ = e.demo ? L("本機示範", "本地示范", "Local demo") : L("會話", "会话", "Session")+" "+e.session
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
    private func setMonitoring(_ on:Bool) {
        guard active, online, on != monitoring else { syncModel(); return }
        monitoring = on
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
        if !on { grokStatus = "" }
        if on && awake && consoleUnlocked() { GrokMonitor.requestAccess() }
        syncMonitoring()
        syncModel()
    }
    private func setGrokForms(_ on:Bool) {
        guard active, on != grok.native else { syncModel(); return }
        cancelGrokAction()
        grok.stop()
        grok.native = on
        if on && !grokEnabled {
            grokEnabled = true
            if awake && consoleUnlocked() { GrokMonitor.requestAccess() }
        }
        syncMonitoring()
        syncModel()
    }
    private func syncMonitoring() {
        guard active else { return }
        if grokEnabled && awake { grok.poll() } else { grok.stop() }
        let enabled = monitoring && awake && online
        if !enabled { signals.stop() }
        service.configure(enabled:enabled,unlocked:awake,signals:enabled && signals.start())
        updateTimer()
    }
    private func serviceChanged(_ up: Bool) {
        online=up
        refreshMenu()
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
        cancelGrokAction()
        sounds.silence()
        if !withdrawing && (mode.isResult || inbox.first?.event.kind == .done) {
            if let id=inbox.first?.event.id { inbox.remove(id) }
        }
        withdrawing=false; deadline=nil; mode = .pill
        presenter.hide()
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
        if !awake { awake=true; syncMonitoring() }
        if !withdrawing,let card = inbox.first {
            presenter.present(card,mode,animate:false,relocate:true)
        }
    }
    @objc private func reshow() {
        guard active, awake, !withdrawing, consoleUnlocked() else { return }
        if let card=inbox.first { presenter.present(card,mode,animate:false,relocate:true) }
        else if grokEnabled { grok.revisit() }
    }
    // The app receives space, lock and sleep notifications independently of the timer.
    // No background UI polling when both monitoring and the panel are inactive.
    private func updateTimer() {
        let interval:TimeInterval = !active || hidden ? 0 : (inbox.first != nil ? 0.25 : (grokEnabled ? 1 : monitoring || !awake ? 2 : 0))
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
            awake=true; syncMonitoring(); showNext()
            if pendingDemo { showDemoOnLaunch() }
        }
        if grokEnabled { grok.poll() }
        let now=Date()
        for card in inbox.cards {
            if let until = card.recentUntil, now >= until { card.recent=nil; card.recentUntil=nil }
            if card.event.expired && !card.busy { complete(card.event.id,"expired") }
        }
        if let end=deadline,now>=end { dismiss() }
    }
    private func add(_ e:IslandEvent) {
        guard active, awake, consoleUnlocked(), e.acceptable else {
            if e.isInteractive && !e.demo && e.grokRoute == nil { service.send(["id":e.id,"action":"defer"]) }
            return
        }
        let old = inbox.first
        if let old, old.event.kind != .done, !withdrawing, !mode.isResult, e.kind == .done {
            old.recent=e
            old.recentUntil=Date(timeIntervalSinceNow:2.6)
            sounds.arrived(e)
            return
        }
        if old?.event.kind == .done && e.kind != .done && !withdrawing,let id=old?.event.id {
            inbox.remove(id)
        }
        guard inbox.add(e) else {
            if e.isInteractive && !e.demo && e.grokRoute == nil { service.send(["id":e.id,"action":"defer"]) }
            return
        }
        sounds.arrived(e)
        if inbox.first !== old && !withdrawing { showNext() }
    }
    private func showNext() {
        defer { model.pending = pendingItems() }
        updateTimer()
        deadline=nil; mode = .pill
        guard active, awake, let card=inbox.first else { presenter.hide(); return }
        if card.event.kind == .done { deadline=Date(timeIntervalSinceNow:3.5) }
        presenter.present(card,.pill)
    }
    private func act(_ intent:Intent) {
        guard active,awake,consoleUnlocked(),let card=inbox.first,!card.busy,!mode.isResult,!withdrawing else { return }
        switch intent {
        case .expand: mode = .expanded
        case .fold: mode = .pill
        case .next: inbox.next(); showNext(); return
        case .dismiss(let style):
            if card.event.demo || !card.event.isInteractive || card.event.grokRoute != nil { dismiss(style) }
            return
        case .handoff:
            if card.event.grokRoute != nil { runGrok(card,open:true); return }
            if card.event.kind == .notice {
                let apps = NSRunningApplication.runningApplications(withBundleIdentifier:card.event.provider.bundleID)
                guard apps.count==1,let app=apps.first,app.activate() else {
                    card.handoffFailed=true
                    return
                }
                dismiss(); return
            }
            send("defer",card); return
        case .submit:
            if card.event.grokRoute != nil { runGrok(card,open:false) }
            else { send("answers",card) }
            return
        case .decline: send("decline",card); return
        }
        presenter.present(card,mode)
    }
    private func cancelGrokAction() {
        grokAction?.cancel()
        grokAction = nil
        grokPages.removeAll()
        if let card = inbox.first, card.busy, card.event.grokRoute != nil {
            complete(card.event.id,"uncertain")
        }
    }
    private func runGrok(_ card:TaskCard,open:Bool) {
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
        let token = Progress(totalUnitCount:1)
        let form = GrokForm(route:route,pid:pid,salt:grok.salt,token:token,expires:event.expires)
        grokAction = token
        card.handoffFailed = false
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
                guard self.active, self.awake, consoleUnlocked(), self.inbox.first === card, self.grok.pid == pid else {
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
                    self.mode = .expanded
                    self.presenter.present(first,.expanded)
                case .success(nil): self.complete(event.id,open ? "opened" : "accepted")
                case .failure:
                    if answering || event.kind == .done { self.complete(event.id,"uncertain") }
                    else { card.busy = false; card.handoffFailed = true }
                }
            }
        }
    }
    private func send(_ action:String,_ card:TaskCard) {
        guard let payload=card.submission(action) else { return }
        if card.event.demo { complete(card.event.id,"accepted") }
        else if !service.send(payload) { complete(card.event.id,"uncertain") }
    }
    private func complete(_ id:String,_ state:String) {
        defer { model.pending = pendingItems() }
        grokPages[id] = nil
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
        deadline=nil; withdrawing=true
        presenter.retract(style) { [weak self] in
            guard let self else { return }
            self.withdrawing=false
            self.showNext()
        }
    }
}
