import ApplicationServices
import AppKit

// This adapter only accepts an already open, visible questionnaire in the
// selected Bot. There is no text-chat fallback, approval API or key injection.
struct GrokStep {
    let number: Int
    let total: Int
    let question: Question
    let selected: Set<Int>
    let text: String

    static func progress(_ label:String) -> (Int,Int)? {
        guard label.range(of:#"^(第 ?[0-9]{1,2} ?步[，,] ?共 ?[0-9]{1,2} ?步|Step [0-9]{1,2} of [0-9]{1,2})$"#,
                          options:.regularExpression) != nil else { return nil }
        let numbers = label.split(whereSeparator:{ !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count == 2, (1...12).contains(numbers[1]), (1...numbers[1]).contains(numbers[0]) else { return nil }
        return (numbers[0],numbers[1])
    }

    init(title:String, labels:[String], multiple:Bool, hasText:Bool, progress:String,
         next:String, selected:Set<Int>, text:String) throws {
        guard let (n,count) = Self.progress(progress),
              (n == count ? ["完成","提交","送出","Submit","Done"] : ["下一步","Next"]).contains(next),
              !labels.isEmpty || hasText, hasText || text.isEmpty,
              selected.isSubset(of:labels.indices), multiple || selected.count <= 1,
              ([title]+labels).allSatisfy({ Self.safe($0) }) else { throw Wire.Failure.invalid }
        let data:Packet = ["id":"step\(n)","header":"Grok Bot","question":title,
                           "options":labels.map { ["label":$0] },"multi_select":multiple,"allow_other":hasText]
        question = try Questionnaire.parse([data],as:.deepseek)[0]
        self.selected = selected
        self.text = text
        number = n
        total = count
    }

    static func safe(_ label:String) -> Bool {
        let blocked = #"權限|权限|准許|批准|授權|授权|允許|允许|密碼|密码|私鑰|金鑰|驗證碼|助記詞|連接器|執行指令|\b(approve|approval|allow|permission|password|passcode|secret|token|private key|api key|authorize|otp|credentials?)\b"#
        return !label.unicodeScalars.contains { $0.properties.generalCategory == .format } &&
            label.range(of:blocked,options:[.regularExpression,.caseInsensitive]) == nil
    }

    func matches(_ other:Self) -> Bool {
        number == other.number && total == other.total && question.question == other.question.question &&
        question.mode == other.question.mode && question.options.map(\.label) == other.question.options.map(\.label) &&
        question.allowOther == other.question.allowOther
    }

    func accepts(_ draft:Draft) -> Bool {
        draft.valid(question) && draft.selected.isSubset(of:question.options.indices) &&
            !(draft.custom && !draft.selected.isEmpty) && selected.isEmpty && text.isEmpty
    }
}

final class GrokForm {
    typealias Element = AXUIElement
    struct Page {
        let step: GrokStep
        let container: Element
        let options: [Element]
        let field: Element?
        let forward: Element

        func sameControls(_ other:Page) -> Bool {
            step.matches(other.step) && CFEqual(container,other.container) &&
                CFEqual(forward,other.forward) && options.elementsEqual(other.options,by:{ CFEqual($0,$1) }) &&
                ((field == nil && other.field == nil) || (field.flatMap { f in other.field.map { CFEqual(f,$0) } } == true))
        }
    }

    let route: GrokRoute
    private let pid:pid_t
    private let salt:String
    private let token:Progress
    private let access:NativeFormAccess
    private let app:Element
    private let deadline:DispatchTime
    private let expires:Double?
    private let failure = Wire.Failure.unavailable
    init(route:GrokRoute, pid:pid_t, salt:String, token:Progress, expires:Double? = nil, access:NativeFormAccess = .desktop) {
        self.expires = expires
        self.access = access
        self.route = route
        self.pid = pid
        self.salt = salt
        self.token = token
        app = AXUIElementCreateApplication(pid)
        deadline = .now() + .seconds(6)
    }

    private var cancelled:Bool { token.isCancelled || DispatchTime.now() >= deadline || (expires.map { Wire.now >= $0 } ?? false) }
    private func check() throws {
        guard !cancelled, AXIsProcessTrusted(), access.available,
              NSRunningApplication.runningApplications(withBundleIdentifier:Service.grok.bundleID)
                .map(\.processIdentifier) == [pid] else { throw failure }
    }
    private func value(_ e:Element,_ key:String) -> CFTypeRef? {
        guard !cancelled else { return nil }
        AXUIElementSetMessagingTimeout(e,0.18)
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,key as CFString,&result) == .success else { return nil }
        return result
    }
    private func string(_ e:Element,_ key:String) -> String? { value(e,key) as? String }
    private func element(_ e:Element,_ key:String) -> Element? {
        guard let x = value(e,key), CFGetTypeID(x) == AXUIElementGetTypeID() else { return nil }
        return (x as! Element)
    }
    private func children(_ e:Element) throws -> [Element] {
        guard let list = value(e,kAXChildrenAttribute) as? [Element], list.count <= 1600 else { throw failure }
        return list
    }
    private func standard() throws -> [Element] {
        try check()
        guard let all = value(app,kAXWindowsAttribute) as? [Element], all.count <= 8 else { throw failure }
        return try all.filter { w in
            guard let role = string(w,kAXSubroleAttribute) else { throw failure }
            return role == kAXStandardWindowSubrole
        }
    }

    // Use the full salted key, one standard window and the same AX message.
    // Only a receipt check may locate that message behind a later reply.
    private func message(receipt:Bool = false) throws -> (Element,Element) {
        let windows = try standard()
        guard windows.count == 1, let window = windows.first, CFHash(window) == route.window,
              value(window,kAXMinimizedAttribute) as? Bool == false else { throw failure }
        var roots = [Element]()
        guard let rows = GrokTree.read(pid:pid,salt:salt,main:{roots.append($0)},cancelled:{self.cancelled}),
              roots.count == 1, let root = roots.first else { throw failure }
        let matches = rows.filter { $0.key == route.key }
        guard matches.count == 1, let row = matches.first, row.window == route.window,
              row.view != .background, receipt || (row.message == route.message &&
                  (row.view == .questionnaire) == route.isForm) else { throw failure }
        let main = try children(root)
        guard main.count == 3, string(main[0],"AXSubrole") == "AXSectionHeader",
              let headings = try children(main[0]).first, let heading = try children(headings).first,
              string(heading,"AXRole") == "AXHeading", let name = string(heading,"AXDescription"),
              Wire.digest(salt,"bot",name.trimmed.precomposedStringWithCanonicalMapping) == route.key else { throw failure }
        var log = main[1]
        for _ in 0..<2 {
            let group = try children(log)
            guard group.count == 1, let next = group.first else { throw failure }
            log = next
        }
        guard string(log,"AXSubrole") == "AXApplicationLog", let list = try children(log).last else { throw failure }
        let messages = try children(list)
        let anchors = messages.suffix(receipt ? 6 : 1).filter { CFHash($0) == route.message }
        guard anchors.count == 1, let item = anchors.first else { throw failure }
        try check()
        return (window,item)
    }

    private func locate(receipt:Bool = false) throws -> (Element,Element) {
        guard route.isForm else { throw failure }
        let (window,anchor) = try message(receipt:receipt)
        var item = anchor
        for _ in 0..<7 {
            guard string(item,"AXRole") == "AXGroup" else { throw failure }
            let sub = string(item,"AXSubrole")
            let items = try children(item)
            if sub == "AXApplicationGroup", (1...2).contains(items.count), let card = items.first,
               string(card,"AXSubrole") == "AXApplicationGroup" {
                try check()
                return (window,card)
            }
            guard sub == nil, items.count == 1, let next = items.first else { throw failure }
            item = next
        }
        throw failure
    }

    func read() throws -> Page {
        let (_,card) = try locate()
        let items = try children(card)
        guard (4...36).contains(items.count), let header = items.first, string(header,"AXRole") == "AXGroup" else { throw failure }
        let title = try children(header)
        guard let first = title.first, string(first,"AXRole") == "AXStaticText",
              let question = string(first,"AXValue"), GrokStep.safe(question) else { throw failure }
        var multiple = false
        var options = [Element](), names = [String](), selected = Set<Int>()
        var field:Element?, progress:String?, forward:Element?, label:String?
        var text = ""
        func multiHint(_ e:Element) -> Bool {
            string(e,"AXRole") == "AXStaticText" &&
                ["選擇所有適用項目","選取所有適用項目","可複選","Select all that apply"].contains(string(e,"AXValue"))
        }
        for hint in title.dropFirst() {
            guard !multiple, multiHint(hint) else { throw failure }
            multiple = true
        }
        for item in items.dropFirst() {
            switch string(item,"AXRole") {
            case "AXCheckBox":
                guard progress == nil, string(item,"AXSubrole") == "AXToggleButton",
                      let name = string(item,"AXTitle"), let checked = value(item,"AXValue") as? NSNumber,
                      [0,1].contains(checked.intValue), value(item,"AXEnabled") as? Bool == true else { throw failure }
                if checked.boolValue { selected.insert(options.count) }
                options.append(item); names.append(name)
            case "AXGroup":
                let inner = try children(item)
                guard progress == nil, inner.count == 1, let input = inner.first else { throw failure }
                if multiHint(input), !multiple { multiple = true; continue }
                guard field == nil, string(input,"AXRole") == "AXTextArea",
                      ["你自己的回答","Your own answer"].contains(string(input,"AXDescription")),
                      ["其他","Other"].contains(string(input,"AXPlaceholderValue")),
                      value(input,"AXEnabled") as? Bool == true, let current = string(input,"AXValue") else { throw failure }
                field = input; text = current
            case "AXStaticText":
                guard !multiple, multiHint(item) else { throw failure }
                multiple = true
            case "AXImage":
                guard progress == nil, let caption = string(item,"AXDescription") else { throw failure }
                progress = caption
            case "AXButton":
                guard progress != nil, forward == nil, let title = string(item,"AXTitle") else { throw failure }
                if !["跳過","返回","Skip","Back"].contains(title) { forward = item; label = title }
            default: throw failure
            }
        }
        guard let progress, let forward, let label else { throw failure }
        let step = try GrokStep(title:question,labels:names,multiple:multiple,hasText:field != nil,
                                progress:progress,next:label,selected:selected,text:text)
        return Page(step:step,container:card,options:options,field:field,forward:forward)
    }

    private func press(_ e:Element) throws {
        try check()
        guard value(e,kAXEnabledAttribute) as? Bool == true, !cancelled,
              AXUIElementPerformAction(e,kAXPressAction as CFString) == .success else { throw failure }
    }
    // Poll observations only. Never retry a press or text update, even on a timeout.
    private func waitFor<T>(milliseconds:Int = 1400,_ read:() throws -> T?) throws -> T {
        let end = DispatchTime.now() + .milliseconds(milliseconds)
        repeat {
            try check()
            if let result = try? read() { return result }
            Thread.sleep(forTimeInterval:0.065)
        } while DispatchTime.now() < end
        throw failure
    }

    func apply(_ draft:Draft, to original:Page) throws -> Page? {
        let step = original.step
        guard step.accepts(draft) else { throw failure }
        func current(_ choices:Set<Int>,_ text:String = "") throws -> Page {
            let page = try read()
            guard original.sameControls(page), page.step.selected == choices, page.step.text == text else { throw failure }
            return page
        }
        let first = try current([])
        if draft.custom || step.question.mode == "text" {
            var writable = DarwinBoolean(false)
            guard let field = first.field, AXUIElementIsAttributeSettable(field,kAXValueAttribute as CFString,&writable) == .success,
                  writable.boolValue else { throw failure }
            try check()
            guard AXUIElementSetAttributeValue(field,kAXValueAttribute as CFString,draft.text as CFString) == .success else { throw failure }
            let updated = try waitFor { try current([],draft.text) }
            try press(updated.forward)
        } else if step.question.mode == "multiple" {
            var picked = Set<Int>()
            for index in draft.selected.sorted() {
                let page = try current(picked)
                try press(page.options[index])
                picked.insert(index)
                _ = try waitFor { try current(picked) }
            }
            try press(current(picked).forward)
        } else {
            guard let index = draft.selected.first else { throw failure }
            // A single choice advances automatically on the tested Grok client.
            try press(first.options[index])
        }
        if step.number < step.total {
            return try waitFor {
                let next = try read()
                guard next.step.total == step.total, next.step.number == step.number+1,
                      next.step.selected.isEmpty, next.step.text.isEmpty else { return nil }
                return next
            }
        }
        let _:Bool = try waitFor {
            let (_,receipt) = try locate(receipt:true)
            let rows = try children(receipt)
            guard rows.contains(where: { string($0,"AXSubrole") == "AXApplicationGroup" &&
                ["你的回答","Your answer"].contains(string($0,"AXDescription")) }),
                !rows.contains(where: { string($0,"AXSubrole") == "AXToggleButton" }) else { return nil }
            return true
        }
        return nil
    }

    // Invoke the app's own View > Pop Out Chat for the already selected Bot.
    // Never navigate the sidebar, click a chat button or copy a message.
    func openNative() throws {
        guard access == .desktop else { throw failure }
        let (window,card) = try route.isForm ? locate() : message()
        // Grok creates a new editor when popping out a conversation. Do not
        // put an unfinished answer in a second, blank copy of that editor.
        let controls = try route.isForm ? children(card) : []
        let progress = controls.filter { string($0,"AXRole") == "AXImage" }
        let first = progress.count == 1 && GrokStep.progress(string(progress[0],"AXDescription") ?? "")?.0 == 1
        let pristine = !route.isForm || (first && !controls.contains(where: {
            string($0,"AXSubrole") == "AXToggleButton" && (value($0,"AXValue") as? NSNumber)?.intValue != 0
        }) && !controls.dropFirst().contains(where: { string($0,"AXRole") == "AXGroup" }))
        guard let bar = element(app,"AXMenuBar") else { throw failure }
        let views = try children(bar).filter { ["檢視","View"].contains(string($0,"AXTitle")) }
        guard views.count == 1, let view = views.first, let menu = try children(view).first else { throw failure }
        let commands = try children(menu).filter {
            string($0,"AXRole") == "AXMenuItem" && string($0,"AXTitle") == "Pop Out Chat" &&
                string($0,"AXIdentifier") == "itemSelected:"
        }
        guard commands.count == 1, let command = commands.first,
              let appInfo = NSRunningApplication(processIdentifier:pid), appInfo.activate() else { throw failure }
        let _:Bool = try waitFor {
            guard appInfo.isActive, let focus = element(app,"AXFocusedWindow"), CFEqual(focus,window) else { return nil }
            return true
        }
        _ = try message()
        guard appInfo.isActive, let focus = element(app,"AXFocusedWindow"), CFEqual(focus,window) else { throw failure }
        if !pristine || route.step != 0 { return }
        try check()
        guard value(command,kAXEnabledAttribute) as? Bool == true else { throw failure }
        // Electron can create the new window while the menu AX call is still
        // blocked. Observe the result even on timeout. Never press it twice.
        AXUIElementSetMessagingTimeout(command,0.75)
        let result = AXUIElementPerformAction(command,kAXPressAction as CFString)
        guard result == .success || result == .cannotComplete else { throw failure }
        let _:Bool = try waitFor(milliseconds:2900) {
            let windows = try standard()
            guard windows.count == 2, let popout = windows.first(where:{!CFEqual($0,window)}),
                  let title = string(popout,"AXTitle"), title.hasPrefix("Grok Bot · "),
                  Wire.digest(salt,"bot",String(title.dropFirst("Grok Bot · ".count)).trimmed.precomposedStringWithCanonicalMapping) == route.key
            else { return nil }
            return true
        }
    }
}
