import AppKit
import ApplicationServices

/// Use the signed-in Harness window. The standalone headless profile has separate credentials.
enum HarnessChat {
    static var app: NSRunningApplication? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Service.deepseek.bundleID)
        guard AXIsProcessTrusted(), apps.count == 1, let app = apps.first,
              app.bundleURL?.standardizedFileURL.path == "/Applications/DeepSeek Harness.app" else { return nil }
        return app
    }

    private static func value<T>(_ node: AXUIElement, _ key: String) -> T? {
        var result: CFTypeRef?
        AXUIElementSetMessagingTimeout(node, 0.2)
        guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
        return result as? T
    }

    /// The panel toggle carries the exact session ID. Never infer the target from a title or position.
    private static func composer(_ root: AXUIElement, _ id: String) -> (input: AXUIElement, send: AXUIElement)? {
        guard let windows: [AXUIElement] = value(root, "AXWindows"), windows.count == 1 else { return nil }
        var queue = windows, ids = [String](), inputs = [AXUIElement](), buttons = [AXUIElement]()
        let end = DispatchTime.now() + .seconds(3)
        while let node = queue.popLast() {
            guard DispatchTime.now() < end, let role: String = value(node, "AXRole") else { return nil }
            switch role {
            case "AXTextArea": inputs.append(node)
            case "AXButton":
                if let key: String = value(node, "AXDOMIdentifier"), key.hasPrefix("dsh-session-panel-toggle-") { ids.append(key) }
                let label = (value(node, "AXTitle") ?? "") + (value(node, "AXDescription") ?? "")
                if ["Send message", "傳送訊息", "發送訊息", "发送消息"].contains(label) { buttons.append(node) }
            case "AXStaticText", "AXImage", "AXTextField": break
            default: queue += value(node, "AXChildren") ?? []
            }
        }
        guard ids == ["dsh-session-panel-toggle-" + id], inputs.count == 1, buttons.count == 1 else { return nil }
        return (inputs[0], buttons[0])
    }

    /// No clipboard, global key events, Enter or retries. Recheck the session and entire draft before pressing Send.
    static func submit(id: String, text: String) -> String? {
        let wrongWindow = "請在已解鎖的 Mac 前景開啟這個 DeepSeek Harness 對話"
        guard let app, consoleUnlocked(), app.isActive else { return wrongWindow }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let target = composer(root, id) else { return wrongWindow }
        guard value(target.input, "AXValue") as String? == "" else { return "請先處理 Harness 輸入框的草稿" }
        AXUIElementSetAttributeValue(target.input, "AXFocused" as CFString, kCFBooleanTrue)
        guard let focused: AXUIElement = value(root, "AXFocusedUIElement"), CFEqual(focused, target.input),
              app.isActive, consoleUnlocked(), value(target.input, "AXValue") as String? == "" else { return wrongWindow }
        let source = CGEventSource(stateID: .privateState)
        let bytes = Array(text.utf16)
        let uncertain = "未能確認傳送，請在 Harness 檢查草稿和對話"
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return uncertain }
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: bytes.count, unicodeString: bytes)
            event.postToPid(app.processIdentifier)
        }
        Thread.sleep(forTimeInterval: 0.25)
        guard let current = composer(root, id), CFEqual(current.input, target.input), app.isActive, consoleUnlocked(),
              value(current.send, "AXEnabled") == true, value(current.input, "AXValue") as String? == text,
              AXUIElementPerformAction(current.send, "AXPress" as CFString) == .success else { return uncertain }
        return nil
    }
}
