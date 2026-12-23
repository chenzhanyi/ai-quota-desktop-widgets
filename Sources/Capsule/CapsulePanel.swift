import AppKit
import SwiftUI

func consoleUnlocked() -> Bool {
    guard let state = CGSessionCopyCurrentDictionary() as? [String:Any],
          state[kCGSessionOnConsoleKey as String] as? Bool == true,
          state[kCGSessionLoginDoneKey as String] as? Bool == true,
          NSWorkspace.shared.frontmostApplication != nil else { return false }
    return state["CGSSessionScreenIsLocked"].map { ($0 as? Bool) == false } ?? true
}

// A locked submission is scoped to the signed-in user's existing app. Missing
// console state, switching users and a change of lock state all stop the worker.
enum NativeFormAccess {
    case desktop, locked

    static func isLockedConsole(_ state: [String: Any]?) -> Bool {
        guard let state else { return false }
        return state[kCGSessionOnConsoleKey as String] as? Bool == true
            && state[kCGSessionLoginDoneKey as String] as? Bool == true
            && (state[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid()
            && state["CGSSessionScreenIsLocked"] as? Bool == true
    }

    var available: Bool {
        switch self {
        case .desktop: return consoleUnlocked()
        case .locked: return Self.isLockedConsole(CGSessionCopyCurrentDictionary() as? [String: Any])
        }
    }
}

private final class TopPanel: NSPanel {
    var fold: (() -> Void)?
    // On entry and exit the transparent strip reaches the physical display edge.
    // Constraining that snapshot below the menu bar would move it by the bar's height.
    // All interactive and resize frames still go through AppKit.
    var edgeFrame: NSRect?
    override func constrainFrameRect(_ proposed: NSRect, to screen: NSScreen?) -> NSRect {
        if let edgeFrame, proposed == edgeFrame { return proposed }
        return super.constrainFrameRect(proposed,to:screen)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender:Any?) { fold?() }
}

extension NSScreen {
    var islandDisplayID: NSNumber? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber }
}

final class Presenter {
    private let panel = TopPanel(contentRect:.zero, styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private var clock: Timer?
    private weak var displayed: TaskCard?
    private var display: NSNumber?
    // A screen chosen for this launch takes precedence over the pointer and the last panel.
    var pinnedDisplay: NSNumber?
    var remoteDesktop = false {
        didSet {
            // This is a capture hint, not a privacy guarantee. Keep one interactive panel.
            panel.sharingType = remoteDesktop ? .readOnly : .none
            panel.level = remoteDesktop ? .floating : .statusBar
            panel.title = remoteDesktop ? "AI 額度 · 任務膠囊" : ""
        }
    }
    var intent: (Intent) -> Void = { _ in }
    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.animationBehavior = .none
        panel.isMovable = false
        panel.sharingType = .none
        panel.isExcludedFromWindowsMenu = true
        panel.fold = { [weak self] in self?.intent(.fold) }
    }
    func hide() {
        clock?.invalidate()
        clock = nil
        displayed = nil
        panel.edgeFrame = nil
        panel.orderOut(nil)
        panel.contentView = nil
        display = nil
    }
    func reconcileDisplays(_ screens:[NSScreen]) {
        if let pinnedDisplay, !screens.contains(where: { $0.islandDisplayID == pinnedDisplay }) {
            self.pinnedDisplay = nil
        }
    }
    func present(_ card:TaskCard,_ mode:Presentation, animate:Bool = true, relocate:Bool = false) {
        guard consoleUnlocked() else { hide(); return }
        let screens = NSScreen.screens
        reconcileDisplays(screens)
        let targetID = pinnedDisplay ?? (relocate ? nil : display)
        let preferred = targetID.flatMap { id in screens.first { $0.islandDisplayID == id } }
        let pointer = screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let screen = preferred ?? pointer ?? NSScreen.main ?? screens.first else { return }
        display = screen.islandDisplayID
        let top = Geometry.landing(screen:screen.frame,visible:screen.visibleFrame,notch:screen.safeAreaInsets.top)
        let available = CGSize(width:screen.visibleFrame.width,height:top-screen.visibleFrame.minY)
        let size = Geometry.size(for:mode,card:card,available:available)
        let target = Geometry.frame(center:screen.frame.midX,top:top,size:size)
        displayed = card
        let content = hosting(card,mode,size) { [weak self,weak card] i in
            guard let card, self?.displayed === card else { return }
            self?.intent(i)
        }
        let oldView = panel.contentView
        let enter = !panel.isVisible
        let finish = { [weak self] in
            guard let self, consoleUnlocked() else { self?.hide(); return }
            self.panel.edgeFrame = nil
            self.panel.contentView = nil
            self.panel.setFrame(target,display:false)
            self.panel.contentView = content
            self.panel.ignoresMouseEvents = false
            self.panel.hasShadow = true
            self.panel.orderFrontRegardless()
            if mode.expanded { self.panel.makeKey() }
            else if self.panel.isKeyWindow { self.panel.resignKey() }
        }
        clock?.invalidate()
        guard animate, !(oldView is MotionView), let newImage = imageOfView(content) else { finish(); return }
        let motion = MotionView(enter ? .appear : .morph,before:enter ? nil : oldView.flatMap(imageOfView),after:newImage,
                            from:enter ? size : (oldView?.bounds.size ?? size),to:size,gap:enter ? screen.frame.maxY-top : 0,
                            reduce:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        play(motion,center:screen.frame.midX,top:top+motion.gap,finish:finish)
    }
    func retract(_ style:Retraction = .normal, _ finish:@escaping ()->Void) {
        guard consoleUnlocked(),panel.isVisible, let content = panel.contentView,
              let image = imageOfView(content),
              let screen = panel.screen else { hide(); finish(); return }
        // The menu bar can be hidden. Use this panel's screen, not the gap or Mac model.
        let motion = MotionView.departure(image,size:content.bounds.size,
                             gap:max(0,screen.frame.maxY-panel.frame.maxY),
                             reduce:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,card:displayed,
                             fadeAtTop:screen.safeAreaInsets.top == 0,style:style)
        displayed = nil
        play(motion,center:panel.frame.midX,top:screen.frame.maxY) { [weak self] in self?.hide(); finish() }
    }
    private func play(_ motion:MotionView,center:CGFloat,top:CGFloat,finish:@escaping()->Void) {
        clock?.invalidate()
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.contentView = nil
        let frame = Geometry.frame(center:center,top:top,size:motion.bounds.size)
        panel.edgeFrame = motion.gap > 0 && (motion.transition == .appear || motion.transition.isExit) ? frame : nil
        panel.setFrame(frame,display:false)
        panel.contentView = motion
        panel.orderFrontRegardless()
        var last = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval:1/60.0,repeats:true) { [weak self,weak motion] t in
            guard let self, let motion, self.clock === t, self.panel.contentView === motion else {
                t.invalidate(); return
            }
            let now = ProcessInfo.processInfo.systemUptime
            motion.advance(by:now-last)
            last = now
            if motion.fraction >= 1 {
                t.invalidate()
                self.clock = nil
                if motion.transition.isExit || motion.transition == .appear { motion.displayIfNeeded() }
                finish()
            }
        }
        clock=timer; RunLoop.main.add(timer,forMode:.common)
    }
}
