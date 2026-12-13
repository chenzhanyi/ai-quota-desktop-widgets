import AppKit
import ApplicationServices

/// Resolve the UUID from the local rollout against the last known sidebar name.
/// Do this on demand, never during idle polling. A name shared by two threads is unusable.
enum CodexIndex {
    private struct Entry: Decodable { let id: UUID; let thread_name: String }

    static func title(_ thread: UUID, in data: Data) -> String? {
        let decoder = JSONDecoder()
        var entries = [UUID:String]()
        for line in data.split(separator:10) {
            guard let row = try? decoder.decode(Entry.self,from:Data(line)) else { return nil }
            entries[row.id] = row.thread_name
        }
        guard let name = entries[thread], !name.trimmed.isEmpty, name.utf8.count <= 1024,
              !["new chat","新對話","新对话","新聊天"].contains(name.trimmed.lowercased()),
              entries.values.filter({ $0.trimmed == name.trimmed }).count == 1 else { return nil }
        return name
    }

    static func title(_ thread: UUID) throws -> String {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/session_index.jsonl")
        let fd = open(url.path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Wire.Failure.unavailable }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close() }
        var stat = stat()
        guard fstat(fd,&stat) == 0, stat.st_mode & S_IFMT == S_IFREG, stat.st_uid == getuid(),
              stat.st_size > 0, stat.st_size <= 16<<20,
              let data = try file.read(upToCount:Int(stat.st_size)+1), data.count == stat.st_size,
              let title = title(thread,in:data) else { throw Wire.Failure.invalid }
        return title
    }
}

struct CodexAnswer {
    let question: Question
    let option: Int?
    let value: String

    init(_ q:Question,_ draft:Draft) throws {
        guard draft.valid(q), draft.selected.count <= 1,
              q.mode == "single" || q.mode == "text" else { throw Wire.Failure.invalid }
        question = q
        option = draft.selected.first
        if let option {
            guard q.options.indices.contains(option) else { throw Wire.Failure.invalid }
            value = q.options[option].label
        } else {
            guard q.allowOther, !draft.clean.isEmpty else { throw Wire.Failure.invalid }
            value = draft.clean
        }
    }

    static func receipt(_ answers:[Self]) throws -> String {
        let pairs = answers.map { [$0.question.question,$0.value] }
        return "codex-reply-"+Wire.sha(try Wire.json(pairs))
    }

    static func validPage(_ label:String?, _ index:Int, _ count:Int) -> Bool {
        guard (1...12).contains(count), (0..<count).contains(index) else { return false }
        guard let label else { return count == 1 }
        let n = index+1
        return ["\(n) of \(count)","\(n)/\(count)","\(n) / \(count)","第 \(n) 題，共 \(count) 題",
                "第 \(n) 题，共 \(count) 题"].contains(label.trimmed)
    }
}

/// The only write targets are inside Codex's native question composer. Never type
/// into chat, send a hotkey, open a URL, touch an approval, or retry an action.
final class CodexForm {
    private typealias Element = AXUIElement
    private let app: NSRunningApplication
    private let root: Element
    private let thread: UUID
    private let token: Progress
    private var title = ""
    private var window: Element?
    private var row: Element?
    private var composer: Element?
    private let limit = DispatchTime.now() + .seconds(24)
    private(set) var changed = false
    private let bad = Wire.Failure.invalid

    init(app:NSRunningApplication, thread:UUID, token:Progress) {
        self.app = app
        self.thread = thread
        self.token = token
        self.root = AXUIElementCreateApplication(app.processIdentifier)
    }

    private func check() throws {
        guard !token.isCancelled, DispatchTime.now() < limit, !app.isTerminated,
              app.bundleIdentifier == Service.codex.bundleID, AXIsProcessTrusted(),
              consoleUnlocked() else { throw Wire.Failure.unavailable }
    }
    private func attr<T>(_ target:Element,_ key:String) -> T? {
        if token.isCancelled { return nil }
        AXUIElementSetMessagingTimeout(target,0.16)
        var out:CFTypeRef?
        guard AXUIElementCopyAttributeValue(target,key as CFString,&out) == .success else { return nil }
        return out as? T
    }
    private func role(_ e:Element) -> String { attr(e,kAXRoleAttribute) ?? "" }
    private func children(_ e:Element) -> [Element] { attr(e,kAXChildrenAttribute) ?? [] }
    private func name(_ e:Element) -> String {
        let title:String = attr(e,kAXTitleAttribute) ?? ""
        return title.isEmpty ? attr(e,kAXDescriptionAttribute) ?? "" : title
    }
    private func hasClass(_ e:Element,_ name:String) -> Bool {
        let list:[String] = attr(e,"AXDOMClassList") ?? []
        return list.contains(name)
    }

    private func onlyWindow() throws -> Element {
        try check()
        guard let windows:[Element] = attr(root,kAXWindowsAttribute), windows.count == 1,
              let w = windows.first, role(w) == "AXWindow", attr(w,kAXMinimizedAttribute) == false,
              (window.map { CFEqual($0,w) } ?? true) else { throw bad }
        return w
    }

    // Names are inspected only on sidebar controls. No transcript, chat input
    // or text of other threads is needed to identify a native question panel.
    private func locate(_ w:Element,form:Bool) throws -> Element {
        var found = [Element](), count = 0
        let end = DispatchTime.now() + .seconds(3)
        let keys = [kAXRoleAttribute,"AXDOMClassList",kAXChildrenAttribute] as CFArray
        func visit(_ node:Element, _ depth:Int) throws {
            count += 1
            guard count <= 3500, depth < 60, !token.isCancelled, DispatchTime.now() < end else { throw bad }
            AXUIElementSetMessagingTimeout(node,0.16)
            var out:CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node,keys,[],&out) == .success,
                  let values = out as? [Any], values.count == 3, let role = values[0] as? String else { throw bad }
            guard ["AXWindow","AXGroup","AXWebArea","AXList","AXScrollArea","AXSplitGroup","AXTabGroup","AXSection","AXOutline","AXRow"].contains(role) else { return }
            let classes = values[1] as? [String] ?? []
            let kids = values[2] as? [Element] ?? []
            if classes.contains("sidebar-item") {
                if !form {
                    for button in kids where self.role(button) == "AXButton" && name(button) == title {
                        found.append(button)
                    }
                }
                return
            }
            if classes.contains("composer-question-open") {
                if form { found.append(node) }
                return
            }
            for child in kids { try visit(child,depth+1) }
        }
        try visit(w,0)
        guard found.count == 1, let target = found.first else { throw bad }
        return target
    }

    private func current() throws {
        let w = try onlyWindow()
        guard let row, name(w) == title, name(row) == title, attr(row,"AXARIACurrent") == "page",
              let parent:Element = attr(row,kAXWindowAttribute), CFEqual(parent,w) else { throw bad }
    }

    private func press(_ e:Element) throws {
        try check()
        guard attr(e,kAXEnabledAttribute) == true, !token.isCancelled,
              AXUIElementPerformAction(e,kAXPressAction as CFString) == .success else { throw bad }
    }

    /// Navigate only via the exact existing sidebar button. Verify the title AND
    /// selected row after navigation. Activation alone is never proof of success.
    func focus() throws {
        title = try CodexIndex.title(thread)
        let w = try onlyWindow()
        window = w
        let button = try locate(w,form:false)
        row = button
        if name(w) != title || attr(button,"AXARIACurrent") != "page" {
            guard role(button) == "AXButton", name(button) == title, try CodexIndex.title(thread) == title,
                  let owner:Element = attr(button,kAXWindowAttribute), CFEqual(owner,try onlyWindow()) else { throw bad }
            try press(button)
        }
        let until = DispatchTime.now() + .milliseconds(1700)
        while (try? current()) == nil {
            try check()
            guard DispatchTime.now() < until else { throw bad }
            Thread.sleep(forTimeInterval:0.06)
        }
        guard app.activate(), AXUIElementPerformAction(w,kAXRaiseAction as CFString) == .success else { throw bad }
        try current()
    }

    private struct Page {
        let buttons:[Element]
        let selected:[Int]
        let field:Element?
        let text:String
        let action:Element
    }

    private func page(_ q:Question, index:Int, total:Int) throws -> Page {
        try current()
        guard let composer, hasClass(composer,"composer-question-open"),
              let owner:Element = attr(composer,kAXWindowAttribute), let window, CFEqual(window,owner),
              let panel = children(composer).first, role(panel) == "AXGroup" else { throw bad }
        let controls = children(panel)
        guard (2...36).contains(controls.count) else { throw bad }
        var labels = [String](), prompts = [String](), radios = [Element](), fields = [Element](), actions = [Element]()
        let next = index+1 == total ? ["Submit","Submit answers","Send","提交","提交答案","傳送","送出","发送"] :
                                      ["Next","下一步","下一題","下一题"]
        for control in controls {
            switch role(control) {
            case "AXStaticText": labels.append(attr(control,kAXValueAttribute) ?? "")
            case "AXGroup":
                let parts = children(control).compactMap { item -> String? in
                    guard role(item) == "AXStaticText" else { return nil }
                    return attr(item,kAXValueAttribute)
                }
                if !parts.isEmpty { prompts.append(parts.joined()) }
            case "AXRadioGroup":
                guard radios.isEmpty else { throw bad }
                radios = children(control)
            case "AXTextArea","AXTextField": fields.append(control)
            case "AXButton": if next.contains(name(control)) { actions.append(control) }
            default: break
            }
        }
        let steps = labels.filter { $0.contains(where:\.isNumber) }
        guard steps.count <= 1, CodexAnswer.validPage(steps.first,index,total),
              prompts == [q.question], fields.count <= 1, actions.count == 1, let action = actions.first,
              radios.count == q.options.count, (!radios.isEmpty || !fields.isEmpty) else { throw bad }
        var selected = [Int]()
        for (i,radio) in radios.enumerated() {
            guard role(radio) == "AXRadioButton", name(radio) == q.options[i].label,
                  let flag:Int = attr(radio,kAXValueAttribute), flag == 0 || flag == 1 else { throw bad }
            if flag == 1 { selected.append(i) }
        }
        var text = ""
        if let field = fields.first {
            guard let value:String = attr(field,kAXValueAttribute) else { throw bad }
            text = value.trimmed
        }
        return Page(buttons:radios,selected:selected,field:fields.first,text:text,action:action)
    }

    // Poll for a view update only. Never repeat an input or submit.
    private func waitPage(_ q:Question, _ index:Int, _ total:Int, matching: (Page)->Bool) throws -> Page {
        let end = DispatchTime.now() + .milliseconds(1300)
        repeat {
            try current()
            if let result = try? page(q,index:index,total:total), matching(result) { return result }
            Thread.sleep(forTimeInterval:0.045)
        } while DispatchTime.now() < end
        throw bad
    }

    func apply(_ answers:[CodexAnswer]) throws {
        guard (1...12).contains(answers.count), let window else { throw bad }
        try current()
        composer = try locate(window,form:true)
        for (i,answer) in answers.enumerated() {
            let q = answer.question
            let initial = try waitPage(q,i,answers.count) { $0.selected.isEmpty && $0.text.isEmpty }
            try current()
            guard try CodexIndex.title(thread) == title, !token.isCancelled else { throw bad }
            if let index = answer.option {
                let radio = initial.buttons[index]
                guard role(radio) == "AXRadioButton", name(radio) == answer.value else { throw bad }
                changed = true
                try press(radio)
            } else {
                guard let field = initial.field, let parent:Element = attr(field,kAXParentAttribute),
                      let composer, let panel = children(composer).first, CFEqual(parent,panel) else { throw bad }
                var allowed = DarwinBoolean(false)
                guard AXUIElementIsAttributeSettable(field,kAXValueAttribute as CFString,&allowed) == .success,
                      allowed.boolValue else { throw bad }
                try current()
                changed = true
                guard AXUIElementSetAttributeValue(field,kAXValueAttribute as CFString,answer.value as CFString) == .success else { throw bad }
            }
            let confirmed = try waitPage(q,i,answers.count) { state in
                let correct = answer.option.map { state.selected == [$0] && state.text.isEmpty }
                    ?? (state.selected.isEmpty && state.text == answer.value)
                return correct && attr(state.action,kAXEnabledAttribute) == true
            }
            try current()
            guard CFEqual(initial.action,confirmed.action) else { throw bad }
            try press(confirmed.action)
        }
    }
}
