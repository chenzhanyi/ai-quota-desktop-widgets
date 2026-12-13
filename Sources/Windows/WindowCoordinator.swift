import AppKit
import Combine
import SwiftUI

@MainActor
final class WindowCoordinator: NSObject {
    let state: AppState
    private var widgetWindows: [UUID: DesktopWidgetWindow] = [:]
    private var editBannerWindow: NSPanel?
    private var galleryWindow: NSWindow?
    private var summaryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []
    private var globalEscMonitor: Any?
    private var localEscMonitor: Any?
    /// 由 App 層注入的額外選單（任務膠囊）。保持鬆耦合，Windows 模組不依賴膠囊型別。
    var statusMenuExtension: (() -> NSMenuItem?)?

    init(state: AppState) {
        self.state = state
        super.init()

        state.onWidgetsChanged = { [weak self] preferredScreenIdx in
            self?.syncDesktopWidgets(preferredScreenIndex: preferredScreenIdx)
        }
        state.onEditModeChanged = { [weak self] enabled in
            self?.applyEditMode(enabled)
        }
        state.onLanguageChanged = { [weak self] in
            self?.refreshLocalizedWindows()
        }

        // 當資料更新時，讓大號自適應高度的小工具重新量測高度
        state.$usage.combineLatest(state.$trafficSnapshot, state.$claudeQuota, state.$codexQuota)
            .combineLatest(state.$antigravityQuota, state.$deepSeekSnapshot, state.$claudeReadySnapshot)
            .combineLatest(state.$claudeOfficialQuota)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshLargeWidgetHeights()
            }
            .store(in: &cancellables)

        state.$settings
            .map(\.widgetMaterial)
            .removeDuplicates()
            .sink { [weak self] material in
                // @Published 會在 settings 寫回前送出新材質。
                self?.refreshWidgetMaterials(material)
            }
            .store(in: &cancellables)
    }

    func startLiveDesktop() {
        setupStatusBarItem()
        syncDesktopWidgets()
        Task { await state.refreshAll() }
    }

    // MARK: - Status Bar (Menu Bar Icon)

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let img = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: L("AI 額度", "AI 额度", "AI Quota"))
            img?.isTemplate = true
            button.image = img
            button.toolTip = L("AI 額度", "AI 额度", "AI Quota")
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
    }

    private func rebuildStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: L("AI 額度 · 桌面小工具", "AI 额度 · 桌面小组件", "AI Quota · Desktop Widgets"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if let last = state.lastRefreshAt {
            let sub = NSMenuItem(title: L("上次更新：\(Formatters.relativeTime(last))", "上次更新：\(Formatters.relativeTime(last))", "Updated: \(Formatters.relativeTime(last))"), action: nil, keyEquivalent: "")
            sub.isEnabled = false
            menu.addItem(sub)
        }

        if !state.isClaudeDesktopRunning {
            let cl = NSMenuItem(title: L("Claude 桌面版未執行（已暫停讀取）", "Claude 桌面版未运行（已暂停读取）", "Claude Desktop closed (paused)"), action: nil, keyEquivalent: "")
            cl.isEnabled = false
            menu.addItem(cl)
        }

        if state.claudeReadySnapshot.isAvailable {
            let cr = state.claudeReadySnapshot
            let dot: String = {
                switch cr.grade {
                case .ready: return "🟢"
                case .caution: return "🟡"
                case .blocked: return "🔴"
                case .unknown: return "⚪️"
                }
            }()
            let crLine = NSMenuItem(
                title: "\(dot) Claude Ready: \(cr.score) · \(cr.countryCode) (\(cr.ipCategory.shortLabel))",
                action: #selector(menuCheckClaudeReady),
                keyEquivalent: ""
            )
            crLine.target = self
            menu.addItem(crLine)
        }

        menu.addItem(.separator())

        let addItem = NSMenuItem(title: L("添加小工具…", "添加小组件…", "Add Widget…"), action: #selector(menuOpenGallery), keyEquivalent: "n")
        addItem.target = self
        menu.addItem(addItem)

        let editTitle = state.isEditMode
            ? L("完成編輯桌面小工具", "完成编辑桌面小组件", "Done Editing Widgets")
            : L("編輯桌面小工具", "编辑桌面小组件", "Edit Desktop Widgets")
        let editItem = NSMenuItem(title: editTitle, action: #selector(menuToggleEditMode), keyEquivalent: "e")
        editItem.target = self
        menu.addItem(editItem)

        let summaryItem = NSMenuItem(title: L("開啟用量匯總視窗…", "打开用量汇总窗口…", "Open Usage Summary…"), action: #selector(menuOpenSummary), keyEquivalent: "u")
        summaryItem.target = self
        menu.addItem(summaryItem)

        let dsItem = NSMenuItem(title: L("設定 DeepSeek 餘額金鑰…", "设置 DeepSeek 余额密钥…", "Configure DeepSeek Key…"), action: #selector(menuOpenDeepSeekSettings), keyEquivalent: "")
        dsItem.target = self
        menu.addItem(dsItem)

        let trafficItem = NSMenuItem(title: L("設定流量查詢連結…", "设置流量查询链接…", "Configure Traffic Link…"), action: #selector(menuOpenTrafficSettings), keyEquivalent: "")
        trafficItem.target = self
        menu.addItem(trafficItem)

        if let extra = statusMenuExtension?() {
            menu.addItem(.separator())
            menu.addItem(extra)
        }

        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: L("立即重新整理全部", "立即刷新全部", "Refresh All"), action: #selector(menuRefreshAll), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let crCheckItem = NSMenuItem(title: L("立即檢測 Claude Ready 環境", "立即检测 Claude Ready 环境", "Run Claude Ready Check"), action: #selector(menuCheckClaudeReady), keyEquivalent: "")
        crCheckItem.target = self
        menu.addItem(crCheckItem)

        let accessItem = NSMenuItem(title:SettingsTab.access.label+"…", action:#selector(menuOpenAccess), keyEquivalent:"")
        accessItem.target = self
        accessItem.image = NSImage(systemSymbolName:"lock.shield",accessibilityDescription:nil)
        menu.addItem(accessItem)

        let settingsItem = NSMenuItem(title: L("偏好設定與資料來源…", "偏好设置与数据来源…", "Settings & Data Sources…"), action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateTitle = state.updater.hasUpdateAvailable
            ? L("發現新版本可用 · 點此更新…", "发现新版本可用 · 点击更新…", "Update Available · Click to Update…")
            : L("檢查線上更新…", "检查在线更新…", "Check for Updates…")
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(menuOpenUpdate), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L("結束 AI 額度", "退出 AI 额度", "Quit AI Quota"), action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuOpenGallery() { openGallery() }
    @objc private func menuToggleEditMode() { state.setEditMode(!state.isEditMode) }
    @objc private func menuOpenSummary() { openUsageSummary() }
    @objc private func menuOpenDeepSeekSettings() { openSettings(tab: .deepseek) }
    @objc private func menuOpenTrafficSettings() { openSettings(tab: .traffic) }
    @objc private func menuRefreshAll() { Task { await state.refreshAll() } }
    @objc private func menuCheckClaudeReady() { Task { await state.refreshClaudeReadyOnly(triggeredByNetworkChange: false) } }
    @objc private func menuOpenAccess() { openSettings(tab: .access) }
    @objc private func menuOpenSettings() { openSettings(tab: .general) }
    @objc private func menuOpenUpdate() {
        openSettings(tab: .update)
        Task { await state.updater.checkForUpdates(repoURL: state.settings.updateRepoURL) }
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - Desktop Widgets Lifecycle

    func syncDesktopWidgets(preferredScreenIndex: Int? = nil) {
        let desiredIds = Set(state.settings.widgets.map { $0.id })

        // 記錄目前是否有輔助視窗為焦點，避免新增桌面小工具時搶走「添加小工具」視窗的點擊焦點
        let activeKeyWin = NSApp.keyWindow

        // 移除已刪除的視窗
        for (id, win) in widgetWindows where !desiredIds.contains(id) {
            win.orderOut(nil)
            win.close()
            widgetWindows.removeValue(forKey: id)
        }

        let screens = NSScreen.screens
        let primaryScreen = screens.first ?? NSScreen.main
        let targetScreen: NSScreen?
        if let idx = preferredScreenIndex, screens.indices.contains(idx) {
            targetScreen = screens[idx]
        } else {
            targetScreen = primaryScreen
        }
        let targetVisibleFrame = targetScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        // 先收集已存在視窗的佔位，僅在尺寸真的改變時才重建內容（避免多餘重繪干擾事件鏈）
        var occupied: [CGRect] = []
        for inst in state.settings.widgets {
            if let existing = widgetWindows[inst.id] {
                if existing.renderedSize != inst.size {
                    existing.rebuildContent(instance: inst, state: state)
                }
                occupied.append(existing.frame)
            }
        }

        var createdAny = false
        for inst in state.settings.widgets {
            if widgetWindows[inst.id] != nil { continue }
            createdAny = true
            let win = DesktopWidgetWindow(instance: inst, state: state, coordinator: self)
            win.syncFrameSizePreservingTopLeft(for: inst, editMode: state.isEditMode)

            let origin: CGPoint
            if let saved = inst.savedPoint {
                if inst.usesGlobalCoords {
                    let scrFrame = SnapEngine.screenForSavedPoint(saved, size: win.frame.size, screens: screens)
                    let raw = CGPoint(x: saved.x, y: saved.y - win.frame.height)
                    origin = SnapEngine.clampToScreen(raw, size: win.frame.size, screen: scrFrame)
                } else {
                    // 相容舊版相對主螢幕左上角座標
                    let baseFrame = primaryScreen?.visibleFrame ?? targetVisibleFrame
                    let raw = SnapEngine.topLeftToAppKitOrigin(saved, height: win.frame.height, screen: baseFrame)
                    origin = SnapEngine.clampToScreen(raw, size: win.frame.size, screen: baseFrame)
                }
            } else {
                // 只看目標螢幕上已佔用的位置，從目標螢幕左上角自動排位並立即記住座標
                let screenOccupied = occupied.filter { $0.intersects(targetVisibleFrame) }
                origin = SnapEngine.findAutoOrigin(for: win.frame.size, occupiedFrames: screenOccupied, screenFrame: targetVisibleFrame)
            }
            win.setFrameOrigin(origin)
            // 使用 orderFrontRegardless / orderFront 而不奪取輔助視窗焦點
            if state.isEditMode {
                win.orderFrontRegardless()
            } else {
                win.orderFront(nil)
            }
            widgetWindows[inst.id] = win
            occupied.append(win.frame)

            // 新放到特定螢幕的小工具若未自訂位置，將其鎖定至該螢幕座標，避免之後重啟換螢幕
            if !inst.hasCustomPosition && preferredScreenIndex != nil {
                state.updateWidgetGlobalTopLeft(id: inst.id, globalTopLeft: CGPoint(x: win.frame.minX, y: win.frame.maxY))
            }
        }

        if createdAny, let keyWin = activeKeyWin, keyWin.isVisible, !(keyWin is DesktopWidgetWindow) {
            NSApp.activate(ignoringOtherApps: true)
            keyWin.makeKeyAndOrderFront(nil)
        }
    }

    func moveWidget(id: UUID, toScreenIndex idx: Int) {
        let screens = NSScreen.screens
        guard screens.indices.contains(idx), let win = widgetWindows[id] else { return }
        let targetFrame = screens[idx].visibleFrame
        let othersOnTarget = otherWidgetFrames(excluding: id).filter { $0.intersects(targetFrame) }
        let origin = SnapEngine.findAutoOrigin(for: win.frame.size, occupiedFrames: othersOnTarget, screenFrame: targetFrame)
        win.setFrameOrigin(origin)
        state.updateWidgetGlobalTopLeft(id: id, globalTopLeft: CGPoint(x: win.frame.minX, y: win.frame.maxY))
    }

    func refreshLargeWidgetHeights() {
        for inst in state.settings.widgets where inst.size == .large {
            widgetWindows[inst.id]?.syncFrameSizePreservingTopLeft(for: inst, editMode: state.isEditMode)
        }
    }

    private func refreshWidgetMaterials(_ material: WidgetMaterialStyle) {
        for win in widgetWindows.values {
            win.updateMaterialAppearance(material)
        }
    }

    private func refreshLocalizedWindows() {
        statusItem?.button?.toolTip = L("AI 額度", "AI 额度", "AI Quota")
        galleryWindow?.title = L("添加小工具", "添加小组件", "Add Widget")
        summaryWindow?.title = L("AI 用量匯總", "AI 用量汇总", "AI Usage Summary")
        settingsWindow?.title = L("AI 額度 · 偏好設定", "AI 额度 · 偏好设置", "AI Quota · Settings")
        if editBannerWindow != nil {
            hideEditBanner()
            if state.isEditMode { showEditBanner() }
        }
        DispatchQueue.main.async { [weak self] in
            self?.refreshLargeWidgetHeights()
        }
    }

    func otherWidgetFrames(excluding id: UUID) -> [CGRect] {
        widgetWindows.compactMap { (key, win) in
            key == id ? nil : win.frame
        }
    }

    func commitDraggedPosition(id: UUID, globalTopLeft: CGPoint) {
        state.updateWidgetGlobalTopLeft(id: id, globalTopLeft: globalTopLeft)
    }

    // MARK: - Edit Mode

    private func applyEditMode(_ enabled: Bool) {
        for win in widgetWindows.values {
            win.updateLevel(editMode: enabled)
        }
        if enabled {
            showEditBanner()
            installEscMonitors()
        } else {
            hideEditBanner()
            removeEscMonitors()
        }
    }

    private func showEditBanner() {
        if let existing = editBannerWindow {
            existing.orderFrontRegardless()
            return
        }

        let bannerView = HStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .foregroundColor(.white.opacity(0.8))
            Text(L("編輯模式：拖曳調整位置（按住 ⌥ 取消磁吸），點左上「−」移除，按 Esc 退出",
                   "编辑模式：拖拽调整位置（按住 ⌥ 取消磁吸），点左上「−」移除，按 Esc 退出",
                   "Edit Mode: Drag to move (hold ⌥ to unsnap), click “−” to remove, press Esc to exit"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white)
            Button(L("完成", "完成", "Done")) { [weak self] in
                self?.state.setEditMode(false)
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundColor(.black)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(hex: 0x1D1D24))
        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
        .clipShape(Capsule())
        .preferredColorScheme(.dark)

        let host = NSHostingView(rootView: bannerView)
        let size = host.fittingSize
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 16)

        let panel = NSPanel(
            contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        panel.contentView = host
        panel.orderFrontRegardless()
        self.editBannerWindow = panel
    }

    private func hideEditBanner() {
        editBannerWindow?.orderOut(nil)
        editBannerWindow?.close()
        editBannerWindow = nil
    }

    private func installEscMonitors() {
        removeEscMonitors()
        localEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.state.setEditMode(false)
                return nil
            }
            return event
        }
        globalEscMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor [weak self] in
                    self?.state.setEditMode(false)
                }
            }
        }
    }

    private func removeEscMonitors() {
        if let m = localEscMonitor { NSEvent.removeMonitor(m); localEscMonitor = nil }
        if let m = globalEscMonitor { NSEvent.removeMonitor(m); globalEscMonitor = nil }
    }

    // MARK: - Auxiliary Windows

    func openGallery() {
        if let win = galleryWindow {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            return
        }
        let win = makeUtilityWindow(
            title: L("添加小工具", "添加小组件", "Add Widget"),
            size: NSSize(width: 820, height: 590),
            rootView: WidgetGalleryView(state: state)
        )
        self.galleryWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func openUsageSummary(tab: SummaryTab = .usage, range: SummaryTimeRange = .days30) {
        if let win = summaryWindow {
            win.contentViewController = NSHostingController(
                rootView: UsageSummaryView(state: state, initialTab: tab, initialRange: range)
            )
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            return
        }
        let win = makeUtilityWindow(
            title: L("AI 用量匯總", "AI 用量汇总", "AI Usage Summary"),
            size: NSSize(width: 960, height: 680),
            rootView: UsageSummaryView(state: state, initialTab: tab, initialRange: range)
        )
        self.summaryWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func openSettings(tab: SettingsTab = .general) {
        if let win = settingsWindow {
            if win.frame.width < 300 || win.frame.height < 200 {
                win.setContentSize(NSSize(width: 680, height: 540))
                win.center()
            }
            state.requestedSettingsTab = tab
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(
            state: state,
            onEnterEditMode: { [weak self] in
                self?.state.setEditMode(true)
            },
            onOpenGallery: { [weak self] in
                self?.openGallery()
            },
            selectedTab: tab
        )
        let initialSize = NSSize(width: 720, height: 540)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        // SecurityAgent may temporarily become the active application.
        win.hidesOnDeactivate = false
        win.title = L("AI 額度 · 偏好設定", "AI 额度 · 偏好设置", "AI Quota · Settings")
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(red: 0.063, green: 0.063, blue: 0.078, alpha: 1.0)
        win.isReleasedWhenClosed = false

        // 使用 NSHostingView 並明確指定初始 contentSize，避免 NSHostingController(sizingOptions: []) 將視窗縮成 0x0
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: initialSize)
        win.contentView = host
        win.setContentSize(initialSize)
        win.center()

        self.settingsWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    private func makeUtilityWindow<V: View>(title: String, size: NSSize, rootView: V) -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(red: 0.063, green: 0.063, blue: 0.078, alpha: 1.0)
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: rootView)
        win.center()
        return win
    }
}

extension WindowCoordinator: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildStatusMenu(menu)
    }
}
