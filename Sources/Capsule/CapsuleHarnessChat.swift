import AppKit
import ApplicationServices

/// Use the signed-in Harness window. The standalone headless profile has separate credentials.
enum HarnessChat {
    @MainActor private static func findProcess(active: Bool) -> pid_t? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Service.deepseek.bundleID)
        guard AXIsProcessTrusted(), apps.count == 1, let app = apps.first,
              app.bundleURL?.standardizedFileURL.path == "/Applications/DeepSeek Harness.app" else { return nil }
        return !active || app.isActive ? app.processIdentifier : nil
    }

    static func processID(active: Bool = false) -> pid_t? {
        if Thread.isMainThread { return MainActor.assumeIsolated { findProcess(active: active) } }
        return DispatchQueue.main.sync { findProcess(active: active) }
    }

    static func unicodeChunks(_ text: String) -> [[UInt16]] {
        let units = Array(text.utf16)
        var chunks: [[UInt16]] = []
        var start = 0
        while start < units.count {
            var end = min(start + 20, units.count)
            if end < units.count && UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            chunks.append(Array(units[start..<end]))
            start = end
        }
        return chunks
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
        var visited = 0
        while let node = queue.popLast() {
            visited += 1
            guard visited <= 4096 else { return nil }
            guard DispatchTime.now() < end, let role: String = value(node, "AXRole") else { return nil }
            switch role {
            case "AXTextArea": inputs.append(node)
            case "AXButton":
                if let key: String = value(node, "AXDOMIdentifier"), key.hasPrefix("dsh-session-panel-toggle-") { ids.append(key) }
                let label = (value(node, "AXTitle") ?? "") + (value(node, "AXDescription") ?? "")
                if ["Send message", "傳送訊息", "發送訊息", "发送消息"].contains(label) { buttons.append(node) }
            case "AXStaticText", "AXImage", "AXTextField": break
            default:
                let children: [AXUIElement] = value(node, "AXChildren") ?? []
                guard visited + queue.count + children.count <= 4096 else { return nil }
                queue += children
            }
        }
        guard ids == ["dsh-session-panel-toggle-" + id], inputs.count == 1, buttons.count == 1 else { return nil }
        return (inputs[0], buttons[0])
    }

    /// No clipboard, global key events, Enter or retries. Recheck the session and entire draft before pressing Send.
    static func submit(id: String, text: String) -> String? {
        let wrongWindow = "請在已解鎖的 Mac 前景開啟這個 DeepSeek Harness 對話"
        guard let pid = processID(active: true), consoleUnlocked() else { return wrongWindow }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let target = composer(root, id) else { return wrongWindow }
        guard value(target.input, "AXValue") as String? == "" else { return "請先處理 Harness 輸入框的草稿" }
        AXUIElementSetAttributeValue(target.input, "AXFocused" as CFString, kCFBooleanTrue)
        guard let focused: AXUIElement = value(root, "AXFocusedUIElement"), CFEqual(focused, target.input),
              processID(active: true) == pid, consoleUnlocked(), value(target.input, "AXValue") as String? == "" else { return wrongWindow }
        let uncertain = "未能確認傳送，請在 Harness 檢查草稿和對話"
        var writable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(target.input, kAXValueAttribute as CFString, &writable) == .success,
           writable.boolValue {
            guard AXUIElementSetAttributeValue(target.input, kAXValueAttribute as CFString, text as CFString) == .success else { return uncertain }
        } else {
            let source = CGEventSource(stateID: .privateState)
            for bytes in unicodeChunks(text) {
                guard processID(active: true) == pid, consoleUnlocked(),
                      let current: AXUIElement = value(root, "AXFocusedUIElement"), CFEqual(current, target.input) else { return uncertain }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return uncertain }
                    event.flags = []
                    event.keyboardSetUnicodeString(stringLength: bytes.count, unicodeString: bytes)
                    event.postToPid(pid)
                }
            }
        }
        Thread.sleep(forTimeInterval: 0.25)
        guard let current = composer(root, id), CFEqual(current.input, target.input), processID(active: true) == pid, consoleUnlocked(),
              value(current.send, "AXEnabled") == true, value(current.input, "AXValue") as String? == text,
              AXUIElementPerformAction(current.send, "AXPress" as CFString) == .success else { return uncertain }
        return nil
    }
}
