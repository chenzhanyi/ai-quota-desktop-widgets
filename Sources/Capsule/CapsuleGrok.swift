import AppKit
import ApplicationServices

// Bounded traversal of the Grok Bot task list. Editors, static text, logs and
// chat transcripts are never queried for a value. A partial tree is not a sample.
enum GrokTree {
    struct Node<Element> {
        let role: String
        let subrole: String?
        let children: [Element]
    }
    // The sidebar may report an idle Bot while a native questionnaire is
    // waiting. Inspect the active header and the trailing control group only.
    // Never read message articles, option labels, user input, or AXValue.
    private static func current<Element>(_ main: Node<Element>, salt: String,
                                         node: (Element) -> Node<Element>?,
                                         labels: (Element) -> [String]?,
                                         stamp: (Element) -> UInt?,
                                         cancelled: () -> Bool) throws -> (String,Bool,UInt?)? {
        var anchor: UInt?
        var visited = 0
        func fetch(_ e: Element) throws -> Node<Element> {
            visited += 1
            guard visited <= 96, !cancelled(), let result = node(e) else { throw Wire.Failure.unavailable }
            return result
        }
        func tail(_ log: Node<Element>) throws -> Bool {
            guard let wrapper = log.children.last else { return false }
            let list = try fetch(wrapper)
            guard list.role == "AXGroup", list.subrole == nil, let last = list.children.last else { return false }
            anchor = stamp(last)
            var group = try fetch(last)
            for _ in 0..<7 {
                guard group.role == "AXGroup", group.subrole == nil || group.subrole == "AXApplicationGroup"
                else { return false }
                // On focus Grok inserts a sibling message toolbar. Follow the
                // inner form group and never descend into that toolbar.
                if group.children.count == 2,group.subrole == "AXApplicationGroup" {
                    let first = try fetch(group.children[0])
                    if first.subrole == "AXApplicationGroup" { group = first; continue }
                }
                guard group.children.count == 1, let child = group.children.first else { break }
                group = try fetch(child)
            }
            guard group.subrole == "AXApplicationGroup", (2...48).contains(group.children.count) else { return false }
            var input = false, navigation = false, step = false
            for child in group.children {
                let item = try fetch(child)
                if item.subrole == "AXToggleButton" || ["AXTextField","AXTextArea","AXRadioButton","AXCheckBox"].contains(item.role) {
                    input = true
                } else if item.role == "AXGroup",item.children.count == 1 {
                    let wrapped = try fetch(item.children[0])
                    if ["AXTextField","AXTextArea"].contains(wrapped.role) { input = true }
                } else if item.role == "AXButton" {
                    navigation = navigation || (labels(child) ?? []).contains {
                        ["下一步","提交","送出","完成","Next","Submit","Done"].contains($0)
                    }
                } else if item.role == "AXImage" {
                    step = step || (labels(child) ?? []).contains {
                        $0.range(of:#"^(第 ?[0-9]{1,2} ?步[，,] ?共 ?[0-9]{1,2} ?步|Step [0-9]{1,2} of [0-9]{1,2})$"#,
                                 options:.regularExpression) != nil
                    }
                }
            }
            return input && navigation && step
        }
        var queue = main.children.map { ($0,false) }, index = 0
        var keys = [String](), logs = [Node<Element>]()
        while index < queue.count {
            let (e,header) = queue[index]
            index += 1
            let group = try fetch(e)
            if group.subrole == "AXApplicationLog" { logs.append(group); continue }
            if header && group.role == "AXHeading" {
                guard let title = labels(e)?.first(where:{ !$0.trimmed.isEmpty }) else { return nil }
                keys.append(Wire.digest(salt,"bot",title.trimmed.precomposedStringWithCanonicalMapping))
            }
            guard group.role == "AXGroup",
                  group.subrole == nil || ["AXSectionHeader","AXApplicationGroup"].contains(group.subrole) else { continue }
            guard group.children.count <= 96 - queue.count else { return nil }
            queue.append(contentsOf:group.children.map { ($0,header || group.subrole == "AXSectionHeader") })
        }
        guard keys.count == 1, logs.count == 1 else { return nil }
        let form = try tail(logs[0])
        return (keys[0],form,anchor)
    }
    static func scan<Element>(windows: [(UInt,Element)], salt: String,
                              node: (Element) -> Node<Element>?, labels: (Element) -> [String]?,
                              region: (Element) -> String? = { _ in nil },
                              stamp: (Element) -> UInt? = { _ in nil },
                              cancelled: () -> Bool) -> [GrokTask]? {
        guard windows.count <= 8, Set(windows.map(\.0)).count == windows.count else { return nil }
        var queue = windows.map { ($0.0,$0.1,false) }, index = 0, rows = [GrokTask]()
        var active = [UInt:(String,Bool,UInt?)]()
        let limit = 1600
        while index < queue.count {
            let (window,element,inBots) = queue[index]
            index += 1
            guard !cancelled(), let item = node(element) else { return nil }
            switch item.role {
            case "AXButton":
                guard !cancelled(), let names = labels(element) else { return nil }
                let candidates = names.compactMap { label in
                    inBots ? GrokTask(bot:label,window:window,salt:salt) : GrokTask(button:label,window:window,salt:salt)
                }
                if let task = candidates.first {
                    guard candidates.allSatisfy({ $0.key == task.key && $0.state == task.state }) else { return nil }
                    rows.append(task)
                }
            case "AXStaticText","AXTextField","AXTextArea","AXComboBox","AXSecureTextField","AXImage","AXLink":
                continue
            default:
                if item.subrole == "AXLandmarkMain" {
                    do {
                        if let context = try current(item,salt:salt,node:node,labels:labels,stamp:stamp,cancelled:cancelled) {
                            guard active[window] == nil else { return nil }
                            active[window] = context
                        }
                    } catch { return nil }
                    continue
                }
                if ["AXLog","AXDocumentArticle","AXApplicationLog","AXSecureTextField"].contains(item.subrole) { continue }
                guard item.children.count <= limit - queue.count else { return nil }
                var bots = inBots
                // Electron inserts anonymous wrappers. Match the semantic region,
                // independent of window depth. Skip the main chat subtree above.
                if !inBots, item.subrole == "AXLandmarkRegion" {
                    bots = ["Bot 清單","Bot 列表","Bot list"].contains(region(element))
                }
                queue.append(contentsOf:item.children.map { (window,$0,bots) })
            }
        }
        for i in rows.indices {
            guard let (key,form,anchor) = active[rows[i].window], rows[i].key == key else { continue }
            rows[i].view = form ? .questionnaire : .selected
            rows[i].message = anchor
            if form { rows[i].state = .attention }
        }
        return rows
    }

    static func read(pid: pid_t, salt: String, main: (AXUIElement)->Void = { _ in }, cancelled: ()->Bool) -> [GrokTask]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.18)
        let deadline = DispatchTime.now() + .milliseconds(650)
        var value: CFTypeRef?
        guard !cancelled(), AXUIElementCopyAttributeValue(app,kAXWindowsAttribute as CFString,&value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        func get(_ e: AXUIElement, _ keys: CFArray) -> [Any]? {
            guard !cancelled(), DispatchTime.now() < deadline else { return nil }
            AXUIElementSetMessagingTimeout(e,0.18)
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e,keys,[],&result) == .success,
                  let fields = result as? [Any], fields.count == CFArrayGetCount(keys) else { return nil }
            // AX can return success with individual per-attribute failures.
            for field in fields where CFGetTypeID(field as CFTypeRef) == AXValueGetTypeID() {
                let value = field as! AXValue
                var error = AXError.success
                guard AXValueGetValue(value,.axError,&error),
                      error == .attributeUnsupported || error == .noValue else { return nil }
            }
            return fields
        }
        let structure = [kAXRoleAttribute,kAXSubroleAttribute,kAXChildrenAttribute] as CFArray
        let names = [kAXTitleAttribute,kAXDescriptionAttribute] as CFArray
        return scan(windows:windows.map { (CFHash($0),$0) },salt:salt,node:{ e in
            guard let v = get(e,structure), let role = v[0] as? String else { return nil }
            if v[1] as? String == "AXLandmarkMain" { main(e) }
            return Node(role:role,subrole:v[1] as? String,children:v[2] as? [AXUIElement] ?? [])
        },labels:{ e in
            get(e,names)?.compactMap { $0 as? String }
        },region:{ e in
            get(e,names)?.compactMap { $0 as? String }.first { !$0.isEmpty }
        },stamp:{ CFHash($0) },cancelled:{ cancelled() || DispatchTime.now() >= deadline })
    }
}

// Lifetime and delivery are owned by the main thread. Only AX reads run on the
// serial worker. A lock, opt-out or process change invalidates in-flight samples.
final class GrokMonitor {
    private let worker = DispatchQueue(label:"local.aiquota.grok",qos:.utility)
    private var tasks = GrokTasks()
    private var job: Progress?
    private(set) var pid: pid_t?
    private(set) var salt = Wire.id()
    var native = false
    private var next = DispatchTime.now()
    var message: (Delivery)->Void = { _ in }
    var status: (String)->Void = { _ in }

    private static func apps() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier:Service.grok.bundleID)
    }
    // A paired, authorized phone can finish a previously read form. Keep the
    // route and page identity, but do not scan windows while the screen is locked.
    func pause() {
        job?.cancel()
        job = nil
        next = .now()
    }
    func stop() {
        pause()
        if pid != nil {
            pid = nil
            salt = Wire.id()
            tasks.update([]).forEach(message)
        }
    }
    func revisit() {
        guard native else { return }
        tasks.revisit()
        next = .now()
        poll()
    }
    func poll() {
        guard DispatchTime.now() >= next, job == nil else { return }
        guard consoleUnlocked() else { stop(); return }
        let apps = Self.apps()
        guard AXIsProcessTrusted(), apps.count == 1, let app = apps.first else {
            stop()
            status(!AXIsProcessTrusted() ? "需要輔助使用授權" : apps.isEmpty ? "等待程式啟動" : "偵測到多個程序")
            next = .now() + .seconds(8)
            return
        }
        let current = app.processIdentifier
        if pid != current { stop(); pid = current }
        let token = salt
        let work = Progress(totalUnitCount:1)
        job = work
        worker.async { [weak self] in
            let sample = GrokTree.read(pid:current,salt:token) { work.isCancelled }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.salt == token, self.job === work, !work.isCancelled else { return }
                self.job = nil
                guard consoleUnlocked(), AXIsProcessTrusted(), !app.isTerminated,
                      Self.apps().map(\.processIdentifier) == [current] else { self.stop(); return }
                self.next = .now() + .milliseconds(850)
                // A transient AX timeout is not evidence that a task disappeared.
                guard let sample else { self.status("無法完整讀取任務列表"); return }
                self.tasks.update(sample,native:self.native).forEach(self.message)
                if self.tasks.count == 0 { self.status("等待可辨識的 Bot 或任務") }
                else { self.status("監看 \(self.tasks.count) 個項目") }
            }
        }
    }
}
