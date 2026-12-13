import AppKit
import ApplicationServices

// A small, read-only fallback for permission dialogs that never reach history.
// Only sibling action labels are compared. No AXValue, editor, log or transcript
// text, window title or coordinates enter the capsule. There is no AXPress path.
enum NativeDecision {
    private static let deny: Set<String> = [
        "deny","deny once","deny once (esc)","reject","reject once","don't allow","don’t allow","no, deny","decline",
        "拒絕一次（esc）","拒绝一次（esc）",
        "拒絕","拒絕一次","拒絕本次","不允許","拒绝","拒绝一次","拒绝本次","不允许"
    ]
    private static let allow: Set<String> = [
        "allow","allow once","allow this time","approve","approve once","yes, allow once",
        "允許","允許一次","僅允許一次","本次允許","允許本次","核准","核准一次",
        "允许","允许一次","仅允许一次","本次允许","允许本次","批准","批准一次"
    ]
    static func matches(_ names:[String]) -> Bool {
        let buttons = Set(names.filter { $0.utf8.count <= 64 }.map { $0.trimmed.lowercased() })
        return !buttons.isDisjoint(with:deny) && !buttons.isDisjoint(with:allow)
    }

    static func find<T>(_ window:T, node:(T) -> (String,String?,[T])?, label:(T) -> String?,
                        cancelled:() -> Bool) -> T? {
        // Prefer trailing controls. Skip documents, histories and the message stream.
        var budget = 160
        func search(_ parent:T, children:[T], depth:Int) -> T? {
            guard depth <= 16, children.count <= 120, !cancelled() else { return nil }
            var names = [String](), groups = [(T,[T])]()
            for element in children.reversed() {
                guard budget > 0, !cancelled() else { return nil }
                budget -= 1
                guard let (role,subrole,items) = node(element) else { continue }
                if role == "AXButton" {
                    if let title = label(element) { names.append(title) }
                } else if ["AXSheet","AXGroup","AXWebArea","AXScrollArea","AXSplitGroup","AXWindow"].contains(role),
                          !["AXLog","AXApplicationLog","AXDocumentArticle","AXLandmarkNavigation",
                            "AXLandmarkComplementary"].contains(subrole ?? "") {
                    groups.append((element,items))
                }
            }
            if matches(names) { return parent }
            for (group,items) in groups {
                if let match = search(group,children:items,depth:depth+1) { return match }
            }
            return nil
        }
        guard let (role,_,children) = node(window), role == "AXWindow" else { return nil }
        return search(window,children:children,depth:0)
    }
}

final class NativeAttentionMonitor {
    private struct Binding {
        let event: IslandEvent
        let pid: pid_t
        let window: AXUIElement
        let group: AXUIElement
        var misses = 0
    }
    private let queue = DispatchQueue(label:"local.aiquota.native-review",qos:.utility)
    private var tracked = [String:Binding]()
    private var work: Progress?
    private var next = DispatchTime.now()
    private var index = 0
    var message: (Delivery) -> Void = { _ in }

    func stop() {
        work?.cancel()
        work = nil
        next = .now()
        let old = tracked
        tracked.removeAll()
        for item in old.values { message(.close(item.event.id,"untracked")) }
    }

    // Only raise a window still owned by the same running process. Never press a control.
    func raise(_ id:String, app:NSRunningApplication) -> Bool {
        guard let item = tracked[id], item.pid == app.processIdentifier, !app.isTerminated,
              AXIsProcessTrusted(), consoleUnlocked() else { return false }
        var owner: pid_t = 0
        guard AXUIElementGetPid(item.window,&owner) == .success, owner == item.pid,
              AXUIElementGetPid(item.group,&owner) == .success, owner == item.pid else { return false }
        AXUIElementSetMessagingTimeout(item.window,0.12)
        return app.activate() && AXUIElementPerformAction(item.window,kAXRaiseAction as CFString) == .success
    }

    func poll(includeGrok:Bool) {
        guard work == nil, DispatchTime.now() >= next else { return }
        guard AXIsProcessTrusted(), consoleUnlocked() else { stop(); return }
        // Stagger the five clients, never block the main thread or queue a second scan.
        next = .now() + .milliseconds(850)
        let providers = Service.allCases.filter { $0 != .grok || includeGrok }
        let service = providers[index % providers.count]
        index = (index+1) % providers.count
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:service.bundleID)
        guard apps.count == 1, let app = apps.first else { update(service,0,[]); return }
        let pid = app.processIdentifier
        let token = Progress(totalUnitCount:1)
        work = token
        queue.async { [weak self] in
            let pairs = Self.read(pid:pid,cancelled:{ token.isCancelled })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.work === token else { return }
                self.work = nil
                guard !app.isTerminated, AXIsProcessTrusted(), consoleUnlocked(),
                      let pairs else { return }
                self.update(service,pid,pairs)
            }
        }
    }

    private func update(_ service:Service,_ pid:pid_t,_ pairs:[(AXUIElement,AXUIElement)]) {
        var current = Set<String>()
        for (window,group) in pairs {
            if let old = tracked.values.first(where: {
                $0.pid == pid && CFEqual($0.window,window) && CFEqual($0.group,group)
            }) {
                current.insert(old.event.id)
                tracked[old.event.id]?.misses = 0
                continue
            }
            let id = Wire.id()
            let event = IslandEvent(id:id,provider:service,kind:.notice,source:"原生視窗",
                                    session:String(id.prefix(8)),
                                    detail:"原生視窗有允許與拒絕選項。請開啟視窗核對操作內容並自行決定。")
            tracked[id] = Binding(event:event,pid:pid,window:window,group:group)
            current.insert(id)
            message(.show(event))
        }
        for (id,item) in tracked where item.event.provider == service && !current.contains(id) {
            if item.pid == pid, item.misses == 0 { tracked[id]?.misses = 1; continue }
            tracked[id] = nil
            message(.close(id,"cleared"))
        }
    }

    private static func read(pid:pid_t,cancelled:() -> Bool) -> [(AXUIElement,AXUIElement)]? {
        let app = AXUIElementCreateApplication(pid)
        let end = DispatchTime.now() + .milliseconds(220)
        func done() -> Bool { cancelled() || DispatchTime.now() >= end }
        func attribute(_ element:AXUIElement,_ key:String) -> CFTypeRef? {
            guard !done() else { return nil }
            AXUIElementSetMessagingTimeout(element,0.08)
            var value:CFTypeRef?
            guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else { return nil }
            return value
        }
        guard let windows = attribute(app,kAXWindowsAttribute) as? [AXUIElement], windows.count <= 16 else { return nil }
        let fields = [kAXRoleAttribute,kAXSubroleAttribute,kAXChildrenAttribute] as CFArray
        func node(_ element:AXUIElement) -> (String,String?,[AXUIElement])? {
            guard !done() else { return nil }
            AXUIElementSetMessagingTimeout(element,0.08)
            var raw:CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element,fields,[],&raw) == .success,
                  let values = raw as? [Any], values.count == 3, let role = values[0] as? String else { return nil }
            return (role,values[1] as? String,values[2] as? [AXUIElement] ?? [])
        }
        var result = [(AXUIElement,AXUIElement)]()
        for window in windows {
            let group = NativeDecision.find(window,node:node,label:{ element in
                if let title = attribute(element,kAXTitleAttribute) as? String, !title.trimmed.isEmpty { return title }
                return attribute(element,kAXDescriptionAttribute) as? String
            },cancelled:done)
            if done() { return nil }
            if let group { result.append((window,group)) }
        }
        return result
    }
}
