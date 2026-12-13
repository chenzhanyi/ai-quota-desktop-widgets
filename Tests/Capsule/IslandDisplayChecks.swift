// Synthetic window only. --live shows the panel briefly on each attached display.
// No pixels, session data, or credentials are captured.
import AppKit
import ScreenCaptureKit
import SwiftUI

@main struct IslandDisplayChecks {
    private static func check(_ ok:Bool, _ label:String) {
        guard ok else { print("FAIL "+label); exit(1) }
        print("PASS "+label)
    }

    @MainActor private static func listed(_ panel:NSPanel,_ name:String) async {
        guard #available(macOS 14.4,*) else { return }
        let id = CGWindowID(panel.windowNumber)
        do {
            let own = try await SCShareableContent.currentProcess
            let window = own.windows.first { $0.windowID == id }
            print(name,"own window listed",window != nil,"layer",window?.windowLayer ?? -1)
        } catch {
            print(name,"listing unavailable")
        }
    }

    @MainActor static func main() async {
        let live=CommandLine.arguments.contains("--live")
        NSApplication.shared.setActivationPolicy(live ? .accessory : .prohibited)
        let screens=NSScreen.screens
        let previous=Set(NSApp.windows.map(ObjectIdentifier.init))
        let p=Presenter()
        guard let panel=NSApp.windows.first(where:{ !previous.contains(ObjectIdentifier($0)) && $0 is NSPanel }) as? NSPanel else {
            print("FAIL no test panel"); exit(1)
        }
        check(!p.remoteDesktop && p.pinnedDisplay == nil,"launch follows pointer with compatibility off")
        check(panel.sharingType == .none && panel.level == .statusBar && !panel.isVisible,"original window settings")
        p.pinnedDisplay = 123
        p.remoteDesktop = true
        check(panel.sharingType == .readOnly && panel.level == .floating && panel.title=="AI 額度 · 任務膠囊",
              "compatibility uses read-only sharing and a floating layer")
        check(panel.collectionBehavior.contains([.canJoinAllSpaces,.fullScreenAuxiliary]) && panel.styleMask.contains(.nonactivatingPanel),
              "same nonactivating panel across Spaces and fullscreen")
        p.reconcileDisplays([])
        check(p.remoteDesktop && p.pinnedDisplay == nil && panel.sharingType == .readOnly &&
              panel.level == .floating,"removed target drops the pin and preserves the explicit capture choice")
        guard let first=screens.first,let firstID=first.islandDisplayID else { print("SKIP no display"); return }
        p.pinnedDisplay=firstID
        p.remoteDesktop=true
        p.reconcileDisplays(Array(screens.reversed()))
        check(p.pinnedDisplay == firstID && p.remoteDesktop,"pin follows display identity across reordering")
        p.hide()
        check(p.remoteDesktop && p.pinnedDisplay == firstID,"preference survives a hidden panel")
        let next=Presenter()
        check(!next.remoteDesktop && next.pinnedDisplay == nil,"new presenter starts without sharing")
        if CommandLine.arguments.contains("--arrival") {
            guard consoleUnlocked() else { print("BLOCK locked"); exit(2) }
            // Use the actual presenter and window server. Hide test pixels and never take focus.
            panel.alphaValue = 0
            let done = TaskCard(.sample(.done))
            var worst: CGFloat = 0
            for (index,screen) in screens.enumerated() {
                for capture in [false,true] {
                    p.hide()
                    p.pinnedDisplay = screen.islandDisplayID
                    p.remoteDesktop = capture
                    let top = Geometry.landing(screen:screen.frame,visible:screen.visibleFrame,notch:screen.safeAreaInsets.top)
                    let target = Geometry.frame(center:screen.frame.midX,top:top,size:Geometry.capsule)
                    p.present(done,.pill)
                    var count = 0, maxDrift: CGFloat = 0
                    while let view = panel.contentView as? MotionView, count < 140 {
                        let end = panel.frame.minY + view.bounds.maxY - view.gap
                        maxDrift = max(maxDrift,abs(end-target.maxY),abs(panel.frame.midX-target.midX))
                        count += 1
                        try? await Task.sleep(nanoseconds:8_000_000)
                    }
                    print("display",index+1,"capture",capture,"samples",count,"drift",maxDrift)
                    worst = max(worst,maxDrift)
                    check(count > 0 && count < 140 && panel.frame == target && panel.contentView is NSHostingView<IslandView>,
                          "arrival completed in target frame")
                    let ask = TaskCard(.sample(.ask))
                    let exits:[(String,Presentation,Retraction)] = [
                        ("done",.pill,.normal), ("cancel",.expanded,.cancel), ("submitted",.result("已提交",true),.normal)
                    ]
                    for (label,mode,style) in exits {
                        if label != "done" { p.present(ask,mode,animate:false) }
                        let original = panel.frame
                        var closed = false
                        p.retract(style) { closed = true }
                        var drift:CGFloat = 0, frames = 0
                        while let view = panel.contentView as? MotionView, frames < 160 {
                            let y = panel.frame.minY + view.bounds.maxY - view.gap
                            drift = max(drift,abs(original.maxY-y),abs(original.midX-panel.frame.midX))
                            frames += 1
                            try? await Task.sleep(nanoseconds:8_000_000)
                        }
                        print("exit",index+1,"capture",capture,label,"samples",frames,"drift",drift)
                        check(frames > 0 && closed && !panel.isVisible,"retraction reached the screen edge and closed")
                        worst = max(worst,drift)
                    }
                    p.hide()
                }
            }
            check(worst < 1,"animation and interactive view share the same screen anchor")
            return
        }
        guard live else { return }
        guard consoleUnlocked() else { print("BLOCK locked"); exit(2) }
        let card=TaskCard(.sample(.ask))
        card.pick(0,0)
        card.pick(1,0)
        card.drafts[2].text="AQ"
        p.remoteDesktop=false
        p.present(card,.pill,animate:false)
        defer { p.hide() }
        check(panel.isVisible && panel.sharingType == .none && panel.level == .statusBar,"original panel settings")
        await listed(panel,"original")
        p.remoteDesktop=true
        check(panel.sharingType == .readOnly && panel.level == .floating && panel.title == "AI 額度 · 任務膠囊",
              "compatibility applies to the visible panel")
        await listed(panel,"compatible")
        for (i,screen) in screens.enumerated() {
            guard consoleUnlocked() else { p.hide(); print("BLOCK locked"); exit(2) }
            p.pinnedDisplay=screen.islandDisplayID
            p.present(card,.expanded,animate:false,relocate:true)
            check(panel.screen?.islandDisplayID == screen.islandDisplayID &&
                  abs(panel.frame.midX-screen.frame.midX) <= 1 && panel.sharingType == .readOnly,
                  "expanded panel centered on selected screen \(i+1)")
            await listed(panel,"expanded \(i+1)")
            p.present(card,.pill,animate:false)
            check(panel.screen?.islandDisplayID == screen.islandDisplayID && card.answered == 3,
                  "fold retains screen and draft \(i+1)")
            check(NSApp.windows.filter { $0 is NSPanel && $0.isVisible }.count == 1,
                  "only one interactive panel on screen \(i+1)")
        }
        p.remoteDesktop=false
        check(panel.sharingType == .none && panel.level == .statusBar && panel.title.isEmpty,
              "switching off restores original panel")
        p.hide()
        check(!panel.isVisible,"panel closed")
    }
}
