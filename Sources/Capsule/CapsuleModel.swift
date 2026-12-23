import AppKit
import SwiftUI

enum Service: String, Codable, CaseIterable {
    case codex, deepseek, claude, antigravity, grok
    var title: String {
        switch self {
        case .codex: return "Codex"
        case .deepseek: return "DeepSeek"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        case .grok: return "Grok Bot"
        }
    }
    var symbol: String {
        switch self {
        case .codex: return "terminal.fill"
        case .deepseek: return "water.waves"
        case .claude: return "sun.max.fill"
        case .antigravity: return "sparkle"
        case .grok: return "circle.slash"
        }
    }
    /// 對應主程式的平台模型，品牌色與用量卡片共用 `ProviderKind.brandColor`。
    var provider: ProviderKind {
        switch self {
        case .codex: return .codex
        case .deepseek: return .deepseek
        case .claude: return .claude
        case .antigravity: return .antigravity
        case .grok: return .grokbot
        }
    }
    var tint: Color { provider.brandColor }
    var bundleID: String {
        switch self {
        case .codex: return "com.openai.codex"
        case .deepseek: return "com.deepseek.dsh"
        case .claude: return "com.anthropic.claudefordesktop"
        case .antigravity: return "com.google.antigravity"
        case .grok: return "com.anysphere.sand"
        }
    }
}

struct Choice: Codable {
    let label: String
    var description: String = ""
    var recommended = false
}
struct Question: Codable {
    let id: String
    let header: String
    let question: String
    let mode: String
    let options: [Choice]
    let allowOther: Bool
}
enum Delivery {
    case show(IslandEvent)
    case close(String, String)
}

enum TaskKind: String, Codable { case done, ask, approval, notice }
// Only populated by the local Grok monitor. No external request can set a route.
struct GrokRoute: Equatable {
    let key: String
    let window: UInt
    let message: UInt
    var isForm = true
    var step = 0
    var total = 0
}

struct IslandEvent: Codable {
    let id: String
    let provider: Service
    let kind: TaskKind
    let source: String
    let session: String
    var questions: [Question] = []
    var detail: String = ""
    var expires: Double? = nil
    // A route cannot enter through a JSON file, Hook or local socket.
    private enum CodingKeys:String,CodingKey { case id,provider,kind,source,session,questions,detail,expires }
    var grokRoute: GrokRoute? = nil
    var codexThread: UUID? = nil
    var codexDesktopQuestion = false
    var codexForm: Bool { provider == .codex && codexThread != nil && codexDesktopQuestion && kind == .ask }
    /// Set only by the local history watcher: a DeepSeek `ask_user_question` call id or an Antigravity step.
    var formKey: String? = nil
    var clientForm: Bool { [.deepseek,.antigravity].contains(provider) && formKey != nil && kind == .ask && source == "原生問卷" }
    /// A native client form answered through Accessibility rather than a reply channel.
    var nativeForm: Bool { codexForm || clientForm }
    // Only locally resolved routes can be used for a background form submission.
    // Neither the remote message nor a socket client supplies these fields.
    var supportsLockedNativeReply: Bool {
        guard kind == .ask, source == "原生問卷", !questions.isEmpty else { return false }
        return nativeForm || (provider == .grok && grokRoute?.isForm == true && (grokRoute?.step ?? 0) > 0)
    }
    func permitsLockedSubmission(replies: Bool, nativeForms: Bool) -> Bool {
        guard acceptable, kind == .ask else { return false }
        return (replies && supportsLockedReply) || (nativeForms && supportsLockedNativeReply)
    }
    var supportsLockedReply: Bool { (source == "MCP" || source == "Hook") && !nativeForm && grokRoute == nil }
    // Only a local Codex Desktop callback can be promoted. Synchronous CLI requests
    // and every socket-delivered question retain their original reply channel.
    func forDisplay(hasAccess:Bool) -> Self {
        if hasAccess, [.deepseek,.antigravity].contains(provider), source == "唯讀", kind == .notice,
           let key = formKey, NativeAnswer.validCall(key), !questions.isEmpty {
                        var event = Self(id:id,provider:provider,kind:.ask,source:"原生問卷",session:session,questions:questions,
                             detail:"提交前會核對 \(provider.title) 原問卷的每一題。也可開啟 \(provider.title) 作答。",expires:expires)
            event.formKey = key
            return event
        }
        guard hasAccess, provider == .codex, source == "唯讀", kind == .notice,
              let thread = codexThread, codexDesktopQuestion, !questions.isEmpty,
              questions.allSatisfy({ $0.mode == "single" || $0.mode == "text" }) else { return self }
        return Self(id:id,provider:.codex,kind:.ask,source:"原生問卷",session:session,questions:questions,
                    detail:"提交前會核對 Codex 原對話及每一題。也可切回原對話作答。",
                    expires:expires,codexThread:thread,codexDesktopQuestion:true)
    }
    var completionText: String { provider == .grok && source == "唯讀" && detail == "回合已結束" ? detail : "任務已完成" }
    var demo: Bool { source == "示範" }
    var isInteractive: Bool { kind == .ask || kind == .approval }
    var expired: Bool { expires.map { $0 <= Date().timeIntervalSince1970 } ?? false }
    var acceptable: Bool {
        !id.isEmpty && !expired && (kind != .ask || !questions.isEmpty) && questions.count <= 12 &&
          Set(questions.map(\.id)).count == questions.count &&
          questions.allSatisfy { ["single","multiple","text"].contains($0.mode) && $0.options.count <= 24 }
    }
    static func sample(_ kind: TaskKind, _ provider: Service = .deepseek, single: Bool = false) -> Self {
        let questions = [
            Question(id:"lang",header:"報告語言",question:"報告要使用哪種語言？",mode:"single",
                     options:[Choice(label:"繁體中文",recommended:true), Choice(label:"English")],allowOther:false),
            Question(id:"parts",header:"報告內容",question:"要包含哪些內容？",mode:"multiple",
                     options:["摘要","圖表","附錄"].map { Choice(label:$0) },allowOther:false),
            Question(id:"note",header:"備註",question:"還有什麼需要補充？",mode:"text",options:[],allowOther:true)
        ]
        return Self(id: UUID().uuidString, provider: provider, kind: kind, source: "示範", session:"B",
                    questions:kind == .ask ? Array(questions.prefix(single ? 1 : 3)) : [],
                    detail:kind == .approval ? "Bash · printf AQ_TEST" : "")
    }
}

struct Draft: Equatable {
    var selected = Set<Int>()
    var custom = false
    var text = ""
    var clean: String { text.trimmingCharacters(in:.whitespacesAndNewlines) }
    func valid(_ q: Question) -> Bool {
        let other = q.mode == "text" || custom
        if other && (!q.allowOther || clean.isEmpty || text.utf8.count > 2000 || text.unicodeScalars.count > 500 ||
            q.options.contains { $0.label.trimmingCharacters(in:.whitespacesAndNewlines) == clean }) { return false }
        let count = selected.count + (other ? 1 : 0)
        return count > 0 && (q.mode == "multiple" || count == 1)
    }
}

enum HandoffFailure: Error {
    case app, accessibility, codexTitle, codexWindow, codexRow, codexQuestion, codexDraft, codexField
}

final class TaskCard: ObservableObject {
    let event: IslandEvent
    @Published var drafts: [Draft]
    @Published var busy = false
    @Published var handoffFailure: HandoffFailure?
    @Published var count = 0
    @Published var recent: IslandEvent?
    var recentUntil: Date?
    var announced = false
    init(_ e: IslandEvent) {
        event = e
        drafts = Array(repeating: Draft(), count: e.questions.count)
    }
    func pick(_ i: Int, _ j: Int?) {
        guard !busy, !event.expired, drafts.indices.contains(i) else { return }
        let q = event.questions[i]
        guard let j = j else {
            guard q.allowOther else { return }
            if q.mode != "multiple" || event.grokRoute != nil { drafts[i].selected.removeAll() }
            drafts[i].custom.toggle()
            return
        }
        guard q.options.indices.contains(j) else { return }
        if q.mode == "multiple" {
            if event.grokRoute != nil { drafts[i].custom = false }
            if !drafts[i].selected.insert(j).inserted { drafts[i].selected.remove(j) }
        } else {
            drafts[i].selected = [j]
            drafts[i].custom = false
        }
    }
    var answered: Int { drafts.indices.filter { drafts[$0].valid(event.questions[$0]) }.count }
    func submission(_ action: String) -> [String:Any]? {
        guard !busy, !event.expired, event.isInteractive, event.grokRoute == nil, !event.nativeForm else { return nil }
        var payload: [String:Any] = ["id":event.id,"action":action]
        switch action {
        case "answers":
            guard event.kind == .ask, !drafts.isEmpty, answered == drafts.count else { return nil }
            payload["answers"] = drafts.indices.map { i -> [String:Any] in
                let q = event.questions[i], d = drafts[i]
                return ["id":q.id,"selected":d.selected.sorted(),"other":q.mode == "text" || d.custom ? d.text : ""]
            }
        case "decline": guard event.kind == .approval else { return nil }
        case "defer": break
        default: return nil
        }
        busy = true
        return payload
    }
}

// A reply always belongs to the original card, even if another app sends a task mid-edit.
final class Inbox {
    private(set) var cards = [TaskCard]()
    var first: TaskCard? { cards.first }
    var didChange: () -> Void = {}
    @discardableResult func add(_ e: IslandEvent) -> Bool {
        guard e.acceptable, !cards.contains(where: { $0.event.id == e.id }) else { return false }
        if cards.count >= 96 {
            guard e.kind != .done, let last = cards.last, last.event.kind == .done else { return false }
            cards.removeLast()
        }
        let card = TaskCard(e)
        if e.kind == .done { cards.append(card) }
        else { cards.insert(card, at: cards.firstIndex(where: { $0.event.kind == .done }) ?? cards.count) }
        updateCount()
        return true
    }
    @discardableResult func replaceFirst(_ current:TaskCard, with event:IslandEvent) -> Bool {
        guard first === current, current.event.id == event.id, event.acceptable else { return false }
        let next = TaskCard(event)
        next.announced = current.announced
        next.recent = current.recent
        next.recentUntil = current.recentUntil
        cards[0] = next
        updateCount()
        return true
    }
    func remove(_ id: String) { cards.removeAll { $0.event.id == id }; updateCount() }
    // The presenter animates a snapshot. Detach the old card before another
    // request can take its place, even if sleep cancels the animation.
    func beginRetraction() -> Bool {
        guard !cards.isEmpty else { return false }
        cards.removeFirst()
        updateCount()
        return true
    }
    /// Chosen from the pending list. The current card keeps its draft and moves behind it.
    @discardableResult func bringToFront(_ id: String) -> Bool {
        guard let current = first, !current.busy, let index = cards.firstIndex(where: { $0.event.id == id }),
              index > 0, cards[index].event.kind != .done else { return false }
        let card = cards.remove(at: index)
        cards.insert(card, at: 0)
        updateCount()
        return true
    }
    func next() {
        guard let current = first, !current.busy, cards.count > 1 else { return }
        cards.removeFirst()
        cards.insert(current, at: cards.firstIndex(where: { $0.event.kind == .done }) ?? cards.count)
        updateCount()
    }
    // Surface every arrival, even when the user keeps the first form open.
    // A preview must never move, answer or replace the card being edited.
    func previewNext(at now: Date) {
        guard let head = first, head.event.kind != .done else { return }
        if let until = head.recentUntil, until > now, let recent = head.recent,
           recent.kind == .done || cards.contains(where: { $0.event.id == recent.id }) { return }
        if head.recent != nil { head.recent = nil; head.recentUntil = nil }
        guard cards.count > 1, let next = cards.dropFirst().first(where: { !$0.announced }) else { return }
        next.announced = true
        head.recent = next.event
        head.recentUntil = now.addingTimeInterval(2.6)
        if next.event.kind == .done { remove(next.event.id) }
    }
    private func updateCount() {
        let n = cards.filter { $0.event.kind != .done }.count
        for c in cards where c.count != n { c.count = n }
        didChange()
    }
}

/// One capsule answer mapped to a native client questionnaire (DeepSeek Harness, Antigravity).
struct NativeAnswer {
    struct Invalid: Error {}
    let question: Question
    let options: [Int]
    let custom: String?

    init(_ q:Question,_ draft:Draft) throws {
        guard draft.valid(q) else { throw Invalid() }
        question = q
        options = draft.selected.sorted()
        guard options.allSatisfy(q.options.indices.contains) else { throw Invalid() }
        let other = q.mode == "text" || draft.custom
        custom = other ? draft.clean : nil
        if q.mode == "single", options.count + (custom == nil ? 0 : 1) != 1 { throw Invalid() }
        if q.mode == "text", !options.isEmpty || custom == nil { throw Invalid() }
    }

    /// DeepSeek strips a trailing "(Recommended)" / "（推荐）" before it renders a label.
    static func deepseekLabel(_ label:String) -> String {
        let pattern = #"\s*(?:\((?:recommended|推荐)\)|（(?:recommended|推荐)）)\s*$"#
        guard let regex = try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]) else { return label }
        return regex.stringByReplacingMatches(in:label,range:NSRange(label.startIndex...,in:label),withTemplate:"")
    }

    /// Antigravity prefixes each option's accessible name with its 1-based number.
    static func antigravityLabel(_ name:String,_ index:Int) -> String? {
        let prefix = "\(index+1) "
        return name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : nil
    }

    static func validCall(_ call:String) -> Bool {
        !call.isEmpty && call.utf8.count <= 128 &&
            call.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_:.".unicodeScalars.contains($0) }
    }

    /// "2 / 3" or "2/3" → (1, 3).
    static func progress(_ text:String) -> (Int,Int)? {
        let parts = text.split(separator:"/").map { $0.trimmingCharacters(in:.whitespaces) }
        guard parts.count == 2, let n = Int(parts[0]), let total = Int(parts[1]),
              (1...12).contains(total), (1...total).contains(n) else { return nil }
        return (n-1,total)
    }

    static let skipLabels: Set<String> = ["Skip","跳过","跳過"]
    static func isPrimary(_ name:String) -> Bool {
        let n = name.trimmingCharacters(in:.whitespaces)
        return ["Next","下一题","下一題","Submit","提交","Continue","Done","Send","繼續","继续","完成","送出"]
            .contains { label in
                // Allow a trailing key hint such as "↵", never more words.
                n.hasPrefix(label) && !n.dropFirst(label.count).contains(where:{ $0.isLetter || $0.isNumber })
            }
    }
}
