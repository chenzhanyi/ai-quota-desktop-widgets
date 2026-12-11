import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var state: AppState?
    private var coordinator: WindowCoordinator?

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
        coord.startLiveDesktop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct AIQuotaAppMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
