import AppKit
import SwiftUI

@MainActor
final class DesktopWidgetWindow: NSPanel {
    let instanceId: UUID
    private(set) var renderedSize: WidgetSize
    private weak var coordinator: WindowCoordinator?
    private weak var appState: AppState?
    private var containerView: WidgetBackdropContainerView?
    private var hostingView: DraggableWidgetHostView<WidgetCardView>?
    private var detailPopover: NSPopover?

    static var desktopWidgetLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    init(instance: WidgetInstance, state: AppState, coordinator: WindowCoordinator) {
        self.instanceId = instance.id
        self.renderedSize = instance.size
        self.appState = state
        self.coordinator = coordinator

        let initialRect = CGRect(origin: .zero, size: instance.size.defaultSize)
        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.appearance = NSAppearance(named: .darkAqua)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovable = false // 我們用自訂磁吸拖曳控制器接管拖曳
        self.hidesOnDeactivate = false
        self.canHide = false
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        self.level = state.isEditMode ? .floating : Self.desktopWidgetLevel

        rebuildContent(instance: instance, state: state)
    }

    override var canBecomeKey: Bool {
        appState?.isEditMode == true
    }

    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        appState?.setEditMode(false)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, appState?.isEditMode == true { // Esc
            appState?.setEditMode(false)
            return
        }
        super.keyDown(with: event)
    }

    func updateLevel(editMode: Bool) {
        self.level = editMode ? .floating : Self.desktopWidgetLevel
        if editMode {
            self.orderFrontRegardless()
        } else {
            self.orderBack(nil)
            self.orderFront(nil)
        }
        if let state = appState, let inst = state.settings.widgets.first(where: { $0.id == instanceId }) {
            rebuildContent(instance: inst, state: state)
        }
    }

    func rebuildContent(instance: WidgetInstance, state: AppState) {
        self.renderedSize = instance.size
        let card = WidgetCardView(
            state: state,
            instance: instance,
            isPreview: false,
            onIconClick: { [weak self] in
                self?.handleIconClick()
            },
            onRemove: { [weak self] in
                guard let self else { return }
                self.appState?.removeWidget(id: self.instanceId)
            },
            onResize: { [weak self] newSize in
                guard let self else { return }
                self.appState?.resizeWidget(id: self.instanceId, to: newSize)
            }
        )

        if let host = hostingView {
            host.rootView = card
            containerView?.updateBackdrop(
                material: state.settings.widgetMaterial,
                editMode: state.isEditMode
            )
        } else {
            let host = DraggableWidgetHostView(rootView: card)
            host.wantsLayer = true
            host.layer?.backgroundColor = .clear
            host.widgetWindow = self
            host.coordinator = coordinator

            let container = WidgetBackdropContainerView(hostView: host)
            container.updateBackdrop(
                material: state.settings.widgetMaterial,
                editMode: state.isEditMode
            )
            self.hostingView = host
            self.containerView = container
            self.contentView = container
        }
        syncFrameSizePreservingTopLeft(for: instance, editMode: state.isEditMode)
    }

    func updateMaterialAppearance(_ material: WidgetMaterialStyle) {
        guard let state = appState else { return }
        containerView?.updateBackdrop(
            material: material,
            editMode: state.isEditMode
        )
        invalidateShadow()
    }

    func syncFrameSizePreservingTopLeft(for instance: WidgetInstance, editMode: Bool) {
        guard let host = hostingView else { return }
        host.layoutSubtreeIfNeeded()
        let padW: CGFloat = editMode ? 18 : 0
        let padH: CGFloat = editMode ? 24 : 0
        let targetW = instance.size.fixedWidth + padW
        let targetH: CGFloat
        if let fixedH = instance.size.fixedHeight {
            targetH = fixedH + padH
        } else {
            let fitting = host.fittingSize.height
            targetH = max(210 + padH, ceil(fitting))
        }

        let oldFrame = self.frame
        let newOriginY = oldFrame.maxY - targetH
        let newFrame = CGRect(x: oldFrame.origin.x, y: newOriginY, width: targetW, height: targetH)
        if abs(oldFrame.width - newFrame.width) > 0.5 || abs(oldFrame.height - newFrame.height) > 0.5 {
            self.setFrame(newFrame, display: true)
        }
        containerView?.layoutBackdropFrame(editMode: editMode)
        self.invalidateShadow()
    }

    func handleIconClick() {
        guard let state = appState,
              let inst = state.settings.widgets.first(where: { $0.id == instanceId }),
              let coordinator else { return }

        if inst.provider == .overview {
            coordinator.openUsageSummary()
            return
        }

        if let existing = detailPopover, existing.isShown {
            existing.performClose(nil)
            return
        }

        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(
            rootView: ProviderDetailPopover(
                state: state,
                provider: inst.provider,
                onOpenSummary: { [weak pop, weak coordinator] in
                    pop?.performClose(nil)
                    coordinator?.openUsageSummary()
                },
                onOpenSettings: { [weak pop, weak coordinator] in
                    pop?.performClose(nil)
                    let targetTab: SettingsTab
                    switch inst.provider {
                    case .traffic: targetTab = .traffic
                    case .deepseek: targetTab = .deepseek
                    default: targetTab = .general
                    }
                    coordinator?.openSettings(tab: targetTab)
                }
            )
        )
        self.detailPopover = pop
        if let anchorView = self.contentView {
            let iconRect = NSRect(x: 14, y: anchorView.bounds.height - 34, width: 22, height: 22)
            pop.show(relativeTo: iconRect, of: anchorView, preferredEdge: .maxX)
        }
    }

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        guard let state = appState,
              let inst = state.settings.widgets.first(where: { $0.id == instanceId }) else {
            return menu
        }

        let titleItem = NSMenuItem(title: inst.provider.displayName, action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        // 尺寸切換
        for sz in WidgetSize.allCases {
            let item = NSMenuItem(
                title: L("切換為\(sz.label)號", "切换为\(sz.label)号", "Switch to \(sz.fullLabel)"),
                action: #selector(contextResize(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = sz.rawValue
            item.state = (sz == inst.size) ? .on : .off
            menu.addItem(item)
        }

        // 多螢幕時快速移至指定螢幕
        let screens = NSScreen.screens
        if screens.count > 1 {
            menu.addItem(.separator())
            for (idx, scr) in screens.enumerated() {
                let name = scr.localizedName.isEmpty ? L("螢幕 \(idx + 1)", "屏幕 \(idx + 1)", "Display \(idx + 1)") : scr.localizedName
                let label = idx == 0
                    ? L("移至 \(name)（主螢幕）", "移至 \(name)（主屏幕）", "Move to \(name) (Main)")
                    : L("移至 \(name)", "移至 \(name)", "Move to \(name)")
                let mItem = NSMenuItem(title: label, action: #selector(contextMoveToScreen(_:)), keyEquivalent: "")
                mItem.target = self
                mItem.representedObject = idx
                mItem.state = (self.screen == scr) ? .on : .off
                menu.addItem(mItem)
            }
        }

        menu.addItem(.separator())

        let detailTitle = inst.provider == .overview
            ? L("開啟用量匯總視窗…", "打开用量汇总窗口…", "Open Usage Summary…")
            : L("檢視詳細資訊…", "查看详细信息…", "View Details…")
        let detailItem = NSMenuItem(title: detailTitle, action: #selector(contextDetail), keyEquivalent: "")
        detailItem.target = self
        menu.addItem(detailItem)

        let refreshItem = NSMenuItem(title: L("立即重新整理", "立即刷新", "Refresh Now"), action: #selector(contextRefresh), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let styleTitle = state.settings.quotaBarStyle == .segmented
            ? L("額度條切換為連續樣式", "额度条切换为连续样式", "Switch to Solid Bar")
            : L("額度條切換為分段方格", "额度条切换为分段方格", "Switch to Segmented Bar")
        let styleItem = NSMenuItem(title: styleTitle, action: #selector(contextToggleBarStyle), keyEquivalent: "")
        styleItem.target = self
        menu.addItem(styleItem)

        let matTitle = state.settings.widgetMaterial == .liquidGlass
            ? L("背景切換為純黑深色", "背景切换为纯黑深色", "Switch to Solid Dark")
            : L("背景切換為液態玻璃（毛玻璃）", "背景切换为液态玻璃（毛玻璃）", "Switch to Liquid Glass")
        let matItem = NSMenuItem(title: matTitle, action: #selector(contextToggleMaterial), keyEquivalent: "")
        matItem.target = self
        menu.addItem(matItem)

        menu.addItem(.separator())

        let editTitle = state.isEditMode
            ? L("完成編輯", "完成编辑", "Done Editing")
            : L("進入編輯模式", "进入编辑模式", "Edit Widgets")
        let editItem = NSMenuItem(title: editTitle, action: #selector(contextToggleEdit), keyEquivalent: "")
        editItem.target = self
        menu.addItem(editItem)

        let addItem = NSMenuItem(title: L("添加小工具…", "添加小组件…", "Add Widget…"), action: #selector(contextOpenGallery), keyEquivalent: "")
        addItem.target = self
        menu.addItem(addItem)

        let settingsItem = NSMenuItem(title: L("偏好設定…", "偏好设置…", "Settings…"), action: #selector(contextOpenSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let removeItem = NSMenuItem(title: L("移除此小工具", "移除此小组件", "Remove Widget"), action: #selector(contextRemove), keyEquivalent: "")
        removeItem.target = self
        menu.addItem(removeItem)

        return menu
    }

    @objc private func contextResize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let sz = WidgetSize(rawValue: raw) else { return }
        appState?.resizeWidget(id: instanceId, to: sz)
    }

    @objc private func contextMoveToScreen(_ sender: NSMenuItem) {
        guard let idx = sender.representedObject as? Int else { return }
        coordinator?.moveWidget(id: instanceId, toScreenIndex: idx)
    }

    @objc private func contextDetail() {
        handleIconClick()
    }

    @objc private func contextRefresh() {
        guard let state = appState,
              let instance = state.settings.widgets.first(where: { $0.id == instanceId }) else { return }
        Task { await state.refreshWidget(for: instance.provider) }
    }

    @objc private func contextToggleBarStyle() {
        guard let state = appState else { return }
        state.settings.quotaBarStyle = (state.settings.quotaBarStyle == .segmented) ? .continuous : .segmented
        state.saveSettings()
    }

    @objc private func contextToggleMaterial() {
        guard let state = appState else { return }
        state.settings.widgetMaterial = (state.settings.widgetMaterial == .liquidGlass) ? .solidDark : .liquidGlass
        state.saveSettings()
    }

    @objc private func contextToggleEdit() {
        guard let state = appState else { return }
        state.setEditMode(!state.isEditMode)
    }

    @objc private func contextOpenGallery() {
        coordinator?.openGallery()
    }

    @objc private func contextOpenSettings() {
        coordinator?.openSettings()
    }

    @objc private func contextRemove() {
        appState?.removeWidget(id: instanceId)
    }
}

/// 直接在 AppKit 視窗底層承載 NSVisualEffectView(blendingMode: .behindWindow, state: .active)，
/// 不經過任何 SwiftUI clipShape 遮罩，確保在非焦點桌面面板上 100% 即時模糊透出桌布色彩且無雙重黑邊
@MainActor
final class WidgetBackdropContainerView: NSView {
    private let visualEffectView = NSVisualEffectView()
    private let darkScrimView = NSView()
    private let hostView: NSView
    private var isEditMode: Bool = false

    init(hostView: NSView) {
        self.hostView = hostView
        super.init(frame: .zero)
        self.wantsLayer = true
        self.layer?.backgroundColor = .clear

        // 使用 .popover + .darkAqua 避免 .hudWindow 內建的外圈黑框，並保留細膩的高斯桌布色彩模糊
        visualEffectView.appearance = NSAppearance(named: .darkAqua)
        visualEffectView.material = .popover
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.wantsLayer = true
        visualEffectView.layer?.cornerRadius = HUDTheme.cardCornerRadius
        visualEffectView.layer?.cornerCurve = .continuous
        visualEffectView.layer?.masksToBounds = true

        // 在同一個圓角裁切層內疊加中性深炭黑調合層，避免亮黃／亮白桌布把卡片染成芥末黃，同時保留柔和透光感與單一微光邊框
        darkScrimView.wantsLayer = true
        darkScrimView.layer?.backgroundColor = NSColor(srgbRed: 0.058, green: 0.062, blue: 0.078, alpha: 0.58).cgColor
        darkScrimView.layer?.cornerRadius = HUDTheme.cardCornerRadius
        darkScrimView.layer?.cornerCurve = .continuous
        darkScrimView.layer?.borderWidth = 0.65
        darkScrimView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        darkScrimView.autoresizingMask = [.width, .height]
        visualEffectView.addSubview(darkScrimView)

        addSubview(visualEffectView)
        addSubview(hostView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override var isOpaque: Bool { false }

    override func layout() {
        super.layout()
        hostView.frame = bounds
        layoutBackdropFrame(editMode: isEditMode)
    }

    func updateBackdrop(material: WidgetMaterialStyle, editMode: Bool) {
        self.isEditMode = editMode
        visualEffectView.isHidden = (material != .liquidGlass)
        layoutBackdropFrame(editMode: editMode)
    }

    func layoutBackdropFrame(editMode: Bool) {
        self.isEditMode = editMode
        if editMode {
            let rect = CGRect(
                x: 9,
                y: 15,
                width: max(0, bounds.width - 18),
                height: max(0, bounds.height - 24)
            )
            visualEffectView.frame = rect
        } else {
            visualEffectView.frame = bounds
        }
        darkScrimView.frame = visualEffectView.bounds
    }
}

// MARK: - Custom Drag & Context Menu Hosting View

@MainActor
final class DraggableWidgetHostView<Content: View>: NSHostingView<Content> {
    weak var widgetWindow: DesktopWidgetWindow?
    weak var coordinator: WindowCoordinator?

    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = .clear
    }

    private var dragStartScreenPoint: CGPoint?
    private var dragStartWindowOrigin: CGPoint?
    private var isDragging = false
    private var wasSnappedX = false
    private var wasSnappedY = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        widgetWindow?.buildContextMenu()
    }

    override func mouseDown(with event: NSEvent) {
        dragStartScreenPoint = NSEvent.mouseLocation
        dragStartWindowOrigin = widgetWindow?.frame.origin
        isDragging = false
        wasSnappedX = false
        wasSnappedY = false
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let win = widgetWindow,
              let startMouse = dragStartScreenPoint,
              let startOrigin = dragStartWindowOrigin else {
            super.mouseDragged(with: event)
            return
        }

        let current = NSEvent.mouseLocation
        let dx = current.x - startMouse.x
        let dy = current.y - startMouse.y

        if !isDragging && hypot(dx, dy) < 4.0 {
            return
        }
        isDragging = true

        let proposed = CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
        let screens = NSScreen.screens
        // 依目前游標所在螢幕動態決定吸附邊界，讓雙螢幕拖曳完全自由可控
        let cursorScreen = screens.first(where: { $0.frame.contains(current) }) ?? win.screen ?? screens.first
        let screenFrame = cursorScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let allVisibleScreens = screens.map { $0.visibleFrame }
        let otherFrames = coordinator?.otherWidgetFrames(excluding: win.instanceId) ?? []
        let disableSnap = event.modifierFlags.contains(.option)

        let res = SnapEngine.snap(
            proposedOrigin: proposed,
            size: win.frame.size,
            otherFrames: otherFrames,
            screenFrame: screenFrame,
            allScreens: allVisibleScreens,
            disableSnapping: disableSnap
        )

        // 剛吸上邊緣時讓觸控板輕震一下
        if (!wasSnappedX && res.snappedX) || (!wasSnappedY && res.snappedY) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        wasSnappedX = res.snappedX
        wasSnappedY = res.snappedY

        win.setFrameOrigin(res.origin)
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging, let win = widgetWindow {
            // 儲存統一全域 AppKit 左上角座標（minX, maxY），重啟或切換螢幕焦點都不會跑位
            let globalTopLeft = CGPoint(x: win.frame.minX, y: win.frame.maxY)
            coordinator?.commitDraggedPosition(id: win.instanceId, globalTopLeft: globalTopLeft)
            isDragging = false
            dragStartScreenPoint = nil
            dragStartWindowOrigin = nil
            return
        }
        dragStartScreenPoint = nil
        dragStartWindowOrigin = nil
        super.mouseUp(with: event)
    }
}
