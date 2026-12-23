import AppKit
import ApplicationServices

/// Answers the native question card of DeepSeek Harness or Antigravity through Accessibility.
///
/// Safety rules:
/// - Exactly one question card may exist in the client. DeepSeek's must name this tool call.
/// - Before any write, every page is read through the card's own previous/next arrows
///   (navigation only) and must match the capsule's questions and options exactly.
/// - Write targets are limited to that card's options, its answer field and the primary
///   Next/Continue/Submit button. Never Skip, dismiss, chat input, plan review or approvals.
/// - Nothing is retried. Any mismatch stops the flow.
final class NativeForm {
    private typealias Element = AXUIElement
    private let app: NSRunningApplication
    private let provider: Service
    private let root: Element
    private let key: String
    private let token: Progress
    private let access: NativeFormAccess
    private let limit = DispatchTime.now() + .seconds(40)
    private(set) var changed = false
    private let bad = Wire.Failure.invalid

    init(app:NSRunningApplication, provider:Service, key:String, token:Progress, access:NativeFormAccess = .desktop) {
        self.app = app
        self.access = access
        self.provider = provider
        self.key = key
        self.token = token
        self.root = AXUIElementCreateApplication(app.processIdentifier)
    }

    /// "question-question:<owner>:<key>-<n>" → (card key, n). Plan review cards use another prefix.
    static func deepseekCard(_ id:String) -> (key:String,index:Int)? {
        guard id.hasPrefix("question-question:"), let dash = id.lastIndex(of:"-"),
              let n = Int(id[id.index(after:dash)...]), (0..<12).contains(n) else { return nil }
        let key = String(id[id.index(id.startIndex,offsetBy:"question-".count)..<dash])
        guard key.utf8.count <= 200 else { return nil }
        return (key,n)
    }

    // MARK: AX helpers

    private func check() throws {
        guard !token.isCancelled, DispatchTime.now() < limit, !app.isTerminated,
              [.deepseek,.antigravity].contains(provider), app.bundleIdentifier == provider.bundleID,
              AXIsProcessTrusted(), access.available, NativeAnswer.validCall(key) else { throw Wire.Failure.unavailable }
    }
    private func attr<T>(_ target:Element,_ name:String) -> T? {
        if token.isCancelled { return nil }
        AXUIElementSetMessagingTimeout(target,0.16)
        var out:CFTypeRef?
        guard AXUIElementCopyAttributeValue(target,name as CFString,&out) == .success else { return nil }
        return out as? T
    }
    private func role(_ e:Element) -> String { attr(e,kAXRoleAttribute) ?? "" }
    private func subrole(_ e:Element) -> String { attr(e,kAXSubroleAttribute) ?? "" }
    private func identifier(_ e:Element) -> String { attr(e,"AXDOMIdentifier") ?? "" }
    private func classes(_ e:Element) -> [String] { attr(e,"AXDOMClassList") ?? [] }
    private func children(_ e:Element) -> [Element] { attr(e,kAXChildrenAttribute) ?? [] }
    private func name(_ e:Element) -> String {
        let title:String = attr(e,kAXTitleAttribute) ?? ""
        return (title.isEmpty ? attr(e,kAXDescriptionAttribute) ?? "" : title).trimmed
    }
    private func value(_ e:Element) -> String { (attr(e,kAXValueAttribute) as String?) ?? "" }
    private func text(_ e:Element) -> String {
        let v = value(e)
        if !v.isEmpty { return v.trimmed }
        let n = name(e)
        if !n.isEmpty { return n }
        return children(e).map(text).joined().trimmed
    }
    private func enabled(_ e:Element) -> Bool { attr(e,kAXEnabledAttribute) == true }

    private func windows() throws -> [Element] {
        try check()
        // Chromium exposes its tree to assistive clients on request. This flag changes no app data.
        AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        guard let list:[Element] = attr(root,kAXWindowsAttribute), (1...8).contains(list.count) else { throw bad }
        return list.filter { role($0) == "AXWindow" && attr($0,kAXMinimizedAttribute) == false }
    }

    /// Breadth-limited search. Leaves are not descended into.
    private func search(_ from:Element, limit:Int = 7000, _ match:(Element)->Bool) throws -> [Element] {
        var found = [Element](), queue = [from], count = 0
        let end = DispatchTime.now() + .seconds(3)
        while !queue.isEmpty {
            let node = queue.removeFirst()
            count += 1
            guard count <= limit, !token.isCancelled, DispatchTime.now() < end else { throw bad }
            if match(node) { found.append(node) }
            let r = role(node)
            if ["AXStaticText","AXImage","AXTextArea","AXTextField","AXRadioButton","AXCheckBox"].contains(r) { continue }
            queue += children(node)
        }
        return found
    }

    // MARK: Locating the single card

    /// The card element and the window that holds it.
    private func card() throws -> (Element,Element) {
        let hits = try cards()
        guard hits.count == 1, let result = hits.first else { throw bad }
        return result
    }

    private func cards() throws -> [(Element,Element)] {
        var hits = [(Element,Element)]()
        for w in try windows() {
            switch provider {
            case .deepseek:
                // Live cards carry a random key, so the card cannot name the tool call.
                // Accept only question cards (never plan review) and require a single one.
                let headings = try search(w) { self.identifier($0).hasPrefix("question-") }
                guard headings.allSatisfy({ NativeForm.deepseekCard(identifier($0)) != nil }) else { throw bad }
                for heading in headings {
                    // The card is the nearest ancestor that also holds a Skip button.
                    var scope = heading
                    var located: Element?
                    for _ in 0..<8 {
                        guard let parent:Element = attr(scope,kAXParentAttribute) else { break }
                        scope = parent
                        let skips = try search(scope,limit:1500) { self.role($0) == "AXButton" && NativeAnswer.skipLabels.contains(self.name($0)) }
                        if skips.count == 1 { located = scope; break }
                        guard skips.isEmpty else { throw bad }
                    }
                    guard let located else { throw bad }
                    hits.append((located,w))
                }
            case .antigravity:
                hits += try search(w) { self.classes($0).contains("agy-takeover-card") }.map { ($0,w) }
            default: throw bad
            }
        }
        return hits
    }

    private struct Option { let element: Element; let label: String; let checked: Bool }
    private struct Page {
        let index: Int
        let total: Int
        let title: Set<String>
        let options: [Option]
        let multiple: Bool
        let writeIn: Element?
        let field: Element?
        let fieldValue: String
        let primary: Element
        let previous: Element?
        let next: Element?
    }

    private func page() throws -> Page {
        let (scope,_) = try card()
        let nodes = try search(scope,limit:2500) { _ in true }
        // Progress such as "2 / 3", and the arrows beside it.
        var progress: (Int,Int)?
        var previous: Element?, next: Element?
        for node in nodes where role(node) == "AXStaticText" {
            if let p = NativeAnswer.progress(value(node)) {
                guard progress == nil else { throw bad }
                progress = p
                if let parent:Element = attr(node,kAXParentAttribute) {
                    let row = children(parent)
                    if let at = row.firstIndex(where:{ CFEqual($0,node) }) {
                        if at > 0, role(row[at-1]) == "AXButton" { previous = row[at-1] }
                        if at+1 < row.count, role(row[at+1]) == "AXButton" { next = row[at+1] }
                    }
                }
            }
        }
        // DeepSeek splits "1", " / ", "3" into separate text nodes between the two arrows.
        if progress == nil {
            for prev in nodes where role(prev) == "AXButton" && ["Previous question","上一题","上一題"].contains(name(prev)) {
                guard let parent:Element = attr(prev,kAXParentAttribute) else { continue }
                let row = children(parent)
                guard let at = row.firstIndex(where:{ CFEqual($0,prev) }) else { continue }
                var joined = "", j = at+1
                while j < row.count, role(row[j]) == "AXStaticText" { joined += text(row[j]); j += 1 }
                guard let p = NativeAnswer.progress(joined), j < row.count, role(row[j]) == "AXButton",
                      progress == nil else { throw bad }
                progress = p; previous = prev; next = row[j]
            }
        }
        var index = 0, total = 1
        if let progress { (index,total) = progress }
        if provider == .deepseek {
            let ids = nodes.map(identifier).filter { $0.hasPrefix("question-") }
            guard ids.count == 1, let card = NativeForm.deepseekCard(ids[0]),
                  progress == nil || card.index == index else { throw bad }
            index = card.index
        }
        // Option controls, excluding tab and toggle buttons elsewhere in the card.
        var options = [Option](), writeIn: Element?, multiple = false
        for node in nodes where ["AXRadioButton","AXCheckBox"].contains(role(node)) {
            guard !["AXTabButton","AXToggleButton","AXSwitch"].contains(subrole(node)) else { continue }
            let checked:Int? = attr(node,kAXValueAttribute)
            guard let flag = checked, flag == 0 || flag == 1 else { throw bad }
            if provider == .antigravity {
                let id = identifier(node)
                guard id.hasPrefix("ask-opt-") else { continue }
                if id.hasSuffix("-__write_in__") { writeIn = node; continue }
            }
            if role(node) == "AXCheckBox" { multiple = true }
            options.append(Option(element:node,label:name(node),checked:flag == 1))
        }
        guard options.allSatisfy({ (role($0.element) == "AXCheckBox") == multiple }) else { throw bad }
        let fields = nodes.filter { ["AXTextArea","AXTextField"].contains(role($0)) }
        guard fields.count <= 1 else { throw bad }
        // Primary action: the button right after Skip in the same row.
        let skips = nodes.filter { role($0) == "AXButton" && NativeAnswer.skipLabels.contains(name($0)) }
        guard skips.count == 1, let skip = skips.first, let parent:Element = attr(skip,kAXParentAttribute) else { throw bad }
        let row = children(parent).filter { role($0) == "AXButton" }
        guard let at = row.firstIndex(where:{ CFEqual($0,skip) }), at+1 < row.count,
              NativeAnswer.isPrimary(name(row[at+1])) else { throw bad }
        let title = Set(nodes.filter { ["AXStaticText","AXHeading"].contains(role($0)) }.map(text))
        return Page(index:index,total:total,title:title,options:options,multiple:multiple,writeIn:writeIn,
                    field:fields.first,fieldValue:fields.first.map(value)?.trimmed ?? "",primary:row[at+1],
                    previous:previous,next:next)
    }

    private func label(_ option:Option,_ i:Int) -> String {
        provider == .antigravity ? (NativeAnswer.antigravityLabel(option.label,i) ?? "\u{0}") : option.label
    }
    private func expected(_ q:Question,_ i:Int) -> String {
        provider == .deepseek ? NativeAnswer.deepseekLabel(q.options[i].label).trimmed : q.options[i].label.trimmed
    }

    private func matches(_ p:Page,_ q:Question,_ index:Int,_ total:Int) -> Bool {
        guard p.index == index, p.total == total || (provider == .deepseek && p.total == 1),
              p.title.contains(q.question.trimmed), p.options.count == q.options.count,
              p.multiple == (q.mode == "multiple") else { return false }
        if q.options.isEmpty { return p.field != nil }
        return p.options.indices.allSatisfy { label(p.options[$0],$0) == expected(q,$0) }
    }

    // Poll for a view update only. Never repeat an input or submit.
    private func wait(_ ok:(Page)->Bool) throws -> Page {
        let end = DispatchTime.now() + .milliseconds(1800)
        repeat {
            try check()
            if let p = try? page(), ok(p) { return p }
            Thread.sleep(forTimeInterval:0.05)
        } while DispatchTime.now() < end
        throw bad
    }

    private func press(_ e:Element, write:Bool = true) throws {
        try check()
        guard enabled(e), !token.isCancelled else { throw bad }
        if write { changed = true }
        guard AXUIElementPerformAction(e,kAXPressAction as CFString) == .success else { throw bad }
    }

    private func type(_ field:Element,_ text:String) throws {
        try check()
        var allowed = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(field,kAXValueAttribute as CFString,&allowed) == .success,
              allowed.boolValue else { throw bad }
        changed = true
        guard AXUIElementSetAttributeValue(field,kAXValueAttribute as CFString,text as CFString) == .success else { throw bad }
    }

    /// Development diagnostics: what the reader sees, without question or answer text.
    func probe() -> String {
        do {
            let p = try page()
            return "page \(p.index+1)/\(p.total) options \(p.options.count) multiple \(p.multiple) checked \(p.options.filter(\.checked).count) " +
                "writeIn \(p.writeIn != nil) field \(p.field != nil) primary \"\(name(p.primary))\" enabled \(enabled(p.primary)) " +
                "prev \(p.previous.map(name) ?? "-") next \(p.next.map(name) ?? "-") titles \(p.title.count)"
        } catch { return "FAIL \(error)" }
    }

    // MARK: Flow

    /// Bring the window holding the card forward. Fails while the card is not shown.
    func focus() throws {
        let (_,window) = try card()
        guard access == .desktop else { return }
        try check()
        guard app.activate(), AXUIElementPerformAction(window,kAXRaiseAction as CFString) == .success else { throw bad }
    }

    private func requireEmptyDraft(_ page:Page) throws {
        guard access == .locked else { return }
        guard page.field.map({ attr($0,kAXValueAttribute) as String? == "" }) ?? true,
              !page.options.contains(where: { $0.checked }),
              page.writeIn.map({ attr($0,kAXValueAttribute) as Int? == 0 }) ?? true else { throw bad }
    }

    /// Read every page through the card's arrows and require an exact match, then return to the first.
    func verify(_ questions:[Question]) throws {
        let total = questions.count
        guard (1...12).contains(total) else { throw bad }
        var p = try wait { _ in true }
        while p.index > 0 {
            guard let back = p.previous else { throw bad }
            let from = p.index
            try press(back,write:false)
            p = try wait { $0.index == from-1 }
        }
        for i in 0..<total {
            p = try wait { self.matches($0,questions[i],i,total) }
            try requireEmptyDraft(p)
            if i < total-1 {
                guard let forward = p.next else { throw bad }
                try press(forward,write:false)
            }
        }
        while p.index > 0 {
            guard let back = p.previous else { throw bad }
            let from = p.index
            try press(back,write:false)
            p = try wait { $0.index == from-1 }
        }
    }

    func apply(_ answers:[NativeAnswer]) throws {
        let total = answers.count
        for (i,answer) in answers.enumerated() {
            let q = answer.question
            let last = i == total-1
            let start = try wait { self.matches($0,q,i,total) }
            try requireEmptyDraft(start)
            if q.mode == "multiple" {
                for j in Set(start.options.indices.filter { start.options[$0].checked }).symmetricDifference(answer.options).sorted() {
                    try press(start.options[j].element)
                }
                _ = try wait { page in self.matches(page,q,i,total) && page.options.indices.filter { page.options[$0].checked } == answer.options }
            }
            if let custom = answer.custom {
                if q.mode != "multiple", let writeIn = start.writeIn, attr(writeIn,kAXValueAttribute) != 1 {
                    try press(writeIn)
                }
                let current = try wait { self.matches($0,q,i,total) && $0.field != nil }
                guard let field = current.field else { throw bad }
                try type(field,custom)
                _ = try wait { self.matches($0,q,i,total) && $0.fieldValue == custom }
            }
            if q.mode == "single", answer.custom == nil, let j = answer.options.first {
                if !start.options[j].checked { try press(start.options[j].element) }
                // Some clients advance by themselves after a single choice.
                let after = try wait { ($0.index == i+1 && !last) || (self.matches($0,q,i,total) && $0.options[j].checked) }
                if after.index == i+1 { continue }
            }
            let ready = try wait { self.matches($0,q,i,total) && self.enabled($0.primary) }
            try press(ready.primary)
            if !last { _ = try wait { $0.index == i+1 } }
        }
    }

    /// After the final submit the native card must leave the screen. This reads the UI only.
    func closed() -> Bool {
        let end = DispatchTime.now() + .seconds(5)
        repeat {
            if (try? cards())?.isEmpty == true { return true }
            Thread.sleep(forTimeInterval:0.1)
        } while DispatchTime.now() < end && !token.isCancelled
        return false
    }
}
