import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var state: AppState?
    private var coordinator: WindowCoordinator?
    private var capsule: CapsuleController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let shotSpec = ProcessInfo.processInfo.environment["QUOTA_SHOT"], !shotSpec.isEmpty {
            NSApp.setActivationPolicy(.prohibited)
            Task { @MainActor in
                await ShotRunner.run(spec: shotSpec)
                NSApp.terminate(nil)
            }
            return
        }

        // 無 Dock 圖示，常駐選單列
        NSApp.setActivationPolicy(.accessory)

        let appState = AppState(ephemeralShotMode: false)
        let coord = WindowCoordinator(state: appState)
        self.state = appState
        self.coordinator = coord
        // 任務膠囊共用同一個選單列圖示與生命週期；總開關關閉時不建立任何監聽。
        let capsule = CapsuleController(state: appState)
        self.capsule = capsule
        coord.statusMenuExtension = { [weak capsule] in capsule?.menuItem }
        capsule.openSettings = { [weak coord] in MainActor.assumeIsolated { coord?.openSettings(tab: .capsule) } }
        if CommandLine.arguments.contains("--demo") { capsule.showDemoOnLaunch() }
        coord.startLiveDesktop()
        if CommandLine.arguments.contains("--access") { coord.openSettings(tab:.access) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        capsule?.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        capsule?.reopen()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct AIQuotaAppMain {
    static func main() {
        // Hook／MCP／設定片段等命令列模式在建立任何 UI 之前分流並自行結束。
        CapsuleCLI.handle(CommandLine.arguments)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
