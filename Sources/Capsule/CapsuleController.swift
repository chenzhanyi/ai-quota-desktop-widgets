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
    private var connection: NSMenuItem!
    private var masterItem: NSMenuItem!
    private var monitorItem: NSMenuItem!
    private var grokItem: NSMenuItem!
    private var grokFormsItem: NSMenuItem!
    private var pendingItem: NSMenuItem!
    private var sourcesItem: NSMenuItem!
    private var remoteItem: NSMenuItem!
    private var audioItem: NSMenuItem!
    private var demoItem: NSMenuItem!
    private var configItem: NSMenuItem!
    private var checkItem: NSMenuItem!
    private var gatedItems = [NSMenuItem]()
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
        super.init()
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
            self?.grokItem.title = "Grok Bot · " + $0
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

    // MARK: - 選單

    private func buildMenu() {
        root.title = L("任務膠囊", "任务胶囊", "Task Capsule")
        root.image = NSImage(systemSymbolName:"capsule.fill",accessibilityDescription:nil)
        root.submenu = menu
        menu.autoenablesItems = false
        menu.delegate = self
        func item(_ label:String,_ selector:Selector?) -> NSMenuItem {
            let mi = menu.addItem(withTitle:label,action:selector,keyEquivalent:"")
            mi.target = self
            return mi
        }
        masterItem = item("",#selector(toggleMaster))
        connection = item("",#selector(reconnect))
        menu.addItem(.separator())
        monitorItem = item("唯讀監看四個平台的新事件",#selector(toggle))
        monitorItem.toolTip = "Codex、Claude Code、DeepSeek Harness 與 Antigravity 的本機紀錄。每次啟動預設關閉。"
        grokItem = item("Grok Bot · 唯讀任務提醒",#selector(toggleGrok))
        grokItem.toolTip = "唯讀檢查 Bot 清單、任務狀態與可見問卷控制項，需要輔助使用授權。"
        grokFormsItem = item("Grok Bot · 膠囊作答與原生對話",#selector(toggleGrokForms))
        grokFormsItem.toolTip = "只在你點選後讀取當前問卷或開啟 Grok 聊天窗。提交前逐步核對，不操作權限。"
        pendingItem = item("待處理清單",nil)
        pendingItem.submenu = NSMenu(title:"待處理清單")
        pendingItem.submenu?.delegate = self
        sourcesItem = item("來源狀態",nil)
        sourcesItem.submenu = NSMenu(title:"來源狀態")
        sourcesItem.submenu?.delegate = self
        remoteItem = item("遠端桌面",nil)
        remoteItem.image = NSImage(systemSymbolName:"display.2",accessibilityDescription:nil)
        let desktop = NSMenu(title:"遠端桌面")
        desktop.delegate = self
        remoteItem.submenu = desktop
        audioItem = item("提示音",nil)
        audioItem.image = NSImage(systemSymbolName:"speaker.wave.2",accessibilityDescription:nil)
        audioItem.submenu = sounds.menu()
        menu.addItem(.separator())
        demoItem = item("示範",nil)
        let demos = NSMenu(title:"示範")
        demos.autoenablesItems = false
        for (label,selector) in [("任務完成",#selector(sampleDone)),("單題",#selector(sampleSingle)),("多題",#selector(sampleMulti)),
                                 ("Grok Bot 問卷",#selector(sampleGrok)),("拒絕審批",#selector(sampleApproval))] {
            demos.addItem(withTitle:"示範 · "+label,action:selector,keyEquivalent:"").target = self
        }
        demoItem.submenu = demos
        menu.addItem(.separator())
        configItem = item("產生接入設定片段…",#selector(generateConfig))
        configItem.toolTip = "依目前安裝路徑產生九份 MCP／Hook 範本，並唯讀檢查舊版路徑。不會修改任何客戶端設定。"
        checkItem = item("檢查本機接收器",#selector(checkReceiver))
        _ = item("使用說明",#selector(help))
        gatedItems = [connection,monitorItem,grokItem,grokFormsItem,pendingItem,sourcesItem,remoteItem,audioItem,demoItem,checkItem]
    }

    private func refreshMenu() {
        masterItem.title = L("啟用任務膠囊", "启用任务胶囊", "Enable Task Capsule")
        masterItem.state = active ? .on : .off
        masterItem.toolTip = "關閉後停止接收器、監看、面板與提示音，用量監視照常運作。"
        for mi in gatedItems { mi.isHidden = !active }
        guard active else { return }
        if online {
            connection.title = "本機接收器已就緒"
        } else if service.occupied {
            connection.title = "通道正由另一個膠囊使用 · 按此重試"
        } else {
            connection.title = "接收器離線 · 按此重試"
        }
        connection.isEnabled = !online
        monitorItem.isEnabled = online
        monitorItem.state = monitoring ? .on : .off
        grokItem.state = grokEnabled ? .on : .off
        grokFormsItem.state = grok.native ? .on : .off
        let pending = inbox.cards.filter { $0.event.kind != .done }.count
        pendingItem.title = pending > 0 ? "待處理清單（\(pending)）" : "待處理清單"
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === self.menu { refreshMenu() }
    }

    // Refresh the available displays, the queue and source states when a submenu opens.
    func menuNeedsUpdate(_ menu:NSMenu) {
        if menu === self.menu { refreshMenu(); return }
        if menu === pendingItem.submenu { pendingMenu(menu); return }
        if menu === sourcesItem.submenu { sourcesMenu(menu); return }
        guard menu === remoteItem.submenu else { return }
        let screens = NSScreen.screens
        presenter.reconcileDisplays(screens)
        menu.removeAllItems()
        let share = menu.addItem(withTitle:"允許擷取膠囊與問卷",action:#selector(toggleRemoteDesktop),keyEquivalent:"")
        share.target=self
        share.state=presenter.remoteDesktop ? .on : .off
        share.toolTip="只限本次啟動。螢幕分享及錄影可能顯示問題和草稿。關閉也無法保證防止擷取。"
        menu.addItem(.separator())
        func choice(_ name:String,_ id:NSNumber?) {
            let item=menu.addItem(withTitle:name,action:#selector(chooseDisplay(_:)),keyEquivalent:"")
            item.target=self
            item.representedObject=id
            item.state=presenter.pinnedDisplay == id ? .on : .off
        }
        choice("跟隨滑鼠所在螢幕",nil)
        for (i,screen) in screens.enumerated() {
            guard let id=screen.islandDisplayID else { continue }
            let type = CGDisplayIsBuiltin(id.uint32Value) != 0 ? "內建" : "外接"
            choice("螢幕 \(i+1) · \(type) · \(Int(screen.frame.width)) × \(Int(screen.frame.height))",id)
        }
    }

    private func pendingMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let show = menu.addItem(withTitle:"顯示待裁定項目",action:#selector(reshow),keyEquivalent:"")
        show.target = self
        let cards = inbox.cards.filter { $0.event.kind != .done }
        menu.addItem(.separator())
        if cards.isEmpty {
            menu.addItem(withTitle:"目前沒有待處理項目",action:nil,keyEquivalent:"").isEnabled = false
            return
        }
        for (i,card) in cards.enumerated() {
            let e = card.event
            let kind: String
            switch e.kind {
            case .ask: kind = "等待作答"
            case .approval: kind = "權限裁定"
            case .notice: kind = "請回原程式"
            case .done: kind = "完成"
            }
            let label = (i == 0 && inbox.first === card ? "▸ " : "") + "\(e.provider.title) · \(kind) · " +
                (e.demo ? "本機示範" : "會話 "+e.session) + (card.busy ? " · 等待確認" : "")
            let mi = menu.addItem(withTitle:label,action:#selector(focusPending(_:)),keyEquivalent:"")
            mi.target = self
            mi.representedObject = e.id
            mi.isEnabled = !(inbox.first?.busy ?? false) && !withdrawing
        }
    }

    private func sourcesMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots: [(Service,String)] = [(.codex,".codex/sessions"),(.claude,".claude/projects"),
                                         (.deepseek,".dsh/sessions"),(.antigravity,".gemini/antigravity/conversations")]
        for (service,path) in roots {
            var isDir: ObjCBool = false
            let present = FileManager.default.fileExists(atPath:home.appendingPathComponent(path).path,isDirectory:&isDir) && isDir.boolValue
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier:service.bundleID).isEmpty
            let watch = !present ? "未找到本機紀錄" : (monitoring && online ? "唯讀監看中" : "監看未啟用")
            menu.addItem(withTitle:"\(service.title) · \(watch) · \(running ? "程式執行中" : "程式未執行")",action:nil,keyEquivalent:"").isEnabled = false
        }
        let grokState = grokEnabled ? (grokStatus.isEmpty ? "等待任務列表" : grokStatus) : "未啟用"
        menu.addItem(withTitle:"Grok Bot · \(grokState) · 輔助使用\(AXIsProcessTrusted() ? "已授權" : "未授權")",action:nil,keyEquivalent:"").isEnabled = false
        menu.addItem(.separator())
        menu.addItem(withTitle:"通道：~/Library/Caches/\(CapsuleRuntime.channel)",action:nil,keyEquivalent:"").isEnabled = false
        menu.addItem(withTitle:"可提交問卷需 aq_ask、相容 Hook 或 Grok 原生表單；唯讀紀錄只提醒。",action:nil,keyEquivalent:"").isEnabled = false
    }

    @MainActor @objc private func toggleMaster() {
        guard var settings = state?.settings else { setActive(!active); return }
        settings.taskCapsuleEnabled.toggle()
        state?.settings = settings
        state?.saveSettings()
    }
    @objc private func focusPending(_ item:NSMenuItem) {
        guard active, awake, !withdrawing, let id = item.representedObject as? String,
              inbox.first?.busy != true, !mode.isResult else { return }
        guard inbox.bringToFront(id) else { return }
        showNext()
    }
    @objc private func toggleRemoteDesktop() {
        guard active, awake, !hidden, consoleUnlocked() else { return }
        presenter.remoteDesktop.toggle()
    }
    @objc private func chooseDisplay(_ item:NSMenuItem) {
        guard active, awake, !hidden, consoleUnlocked() else { return }
        let id = item.representedObject as? NSNumber
        guard id == nil || NSScreen.screens.contains(where: { $0.islandDisplayID == id }) else { return }
        presenter.pinnedDisplay = id
        if !withdrawing, let card=inbox.first { presenter.present(card,mode,animate:false,relocate:true) }
    }
    @objc private func sampleDone() { add(.sample(.done,.codex)) }
    @objc private func sampleSingle() { add(.sample(.ask,.antigravity,single:true)) }
    @objc private func sampleMulti() { add(.sample(.ask)) }
    @objc private func sampleGrok() { add(.sample(.ask,.grok)) }
    @objc private func sampleApproval() { add(.sample(.approval,.claude)) }
    @objc private func help() {
        if let url = Bundle.main.url(forResource:"CapsuleGuide",withExtension:"md",subdirectory:"Capsule") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func generateConfig() {
        do {
            let folder = try IslandConfig.generate()
            NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("README.md")])
        } catch {
            let alert = NSAlert()
            alert.messageText = "設定片段建立失敗"
            alert.informativeText = "請檢查 ~/Library/Application Support 的資料夾權限。"
            alert.runModal()
        }
    }
    @objc private func checkReceiver() {
        guard let exe = Bundle.main.executableURL else { return }
        let task = Process()
        task.executableURL = exe
        task.arguments = ["--check-receiver"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        checkItem.isEnabled = false
        checkItem.title = "正在檢查本機接收器…"
        task.terminationHandler = { [weak self] p in
            let ok = p.terminationStatus == 0
            DispatchQueue.main.async {
                self?.checkItem.isEnabled = true
                self?.checkItem.title = ok ? "檢查本機接收器 · 隔離自檢通過" : "檢查本機接收器 · 自檢失敗"
            }
        }
        do { try task.run() } catch {
            checkItem.isEnabled = true
            checkItem.title = "檢查本機接收器 · 無法啟動"
        }
    }
    @objc private func reconnect() { if active && !online { service.start() } }
    @objc private func toggle() {
        guard active, online else { return }
        monitoring.toggle()
        monitorItem.state = monitoring ? .on : .off
        syncMonitoring()
    }
    @objc private func toggleGrok() {
        guard active else { return }
        if grok.native {
            grok.native = false
            grokFormsItem.state = .off
            cancelGrokAction()
            grok.stop()
        }
        grokEnabled.toggle()
        grokItem.state = grokEnabled ? .on : .off
        grokItem.title = grokEnabled ? "Grok Bot · 等待任務列表" : "Grok Bot · 唯讀任務提醒"
        if !grokEnabled { grokStatus = "" }
        if grokEnabled && awake && consoleUnlocked() { GrokMonitor.requestAccess() }
        syncMonitoring()
    }
    @objc private func toggleGrokForms() {
        guard active else { return }
        cancelGrokAction()
        grok.stop()
        grok.native.toggle()
        grokFormsItem.state = grok.native ? .on : .off
        if grok.native && !grokEnabled {
            grokEnabled = true
            grokItem.state = .on
            if awake && consoleUnlocked() { GrokMonitor.requestAccess() }
        }
        syncMonitoring()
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
