import Foundation

// Parse semantic task or Bot buttons only. Never parse conversation text,
// infer an approval from a badge or retain the original name for display/logging.
struct GrokTask {
    enum State { case open, attention, done, idle, working, unread }
    let key: String
    let window: UInt
    var state: State
    enum View { case background, selected, questionnaire }
    var view: View = .background
    var message: UInt?

    // On accounts without task threads the sidebar labels end with a comma-
    // separated list of badges, including in Chinese. Only parse buttons from
    // the Bot list, never buttons in the chat, toolbar or routine manager.
    init?(bot button: String, window: UInt, salt: String) {
        guard button.utf8.count <= 2048, !button.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        var parts = button.components(separatedBy:", ")
        func consume(_ candidates: [String]) -> Bool {
            guard parts.count > 1,let last = parts.last,candidates.contains(last) else { return false }
            parts.removeLast()
            return true
        }
        let working = consume(["Working","工作中"])
        let unread = consume(["Unread activity","未讀動態","未读动态"])
        let waiting = consume(["Needs attention","需要注意","需要关注"])
        _ = consume(["Main Bot","主要 Bot","主 Bot"])
        let name = parts.joined(separator:", ").trimmed.precomposedStringWithCanonicalMapping
        guard !name.isEmpty, !(waiting && unread) else { return nil }
        key = Wire.digest(salt,"bot",name)
        self.window = window
        state = waiting ? .attention : (working ? .working : unread ? .unread : .idle)
    }

    init?(button: String, window: UInt, salt: String) {
        guard button.utf8.count <= 2048, !button.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        var text = button[...]
        func strip(_ suffix: String) -> Bool {
            guard text.hasSuffix(suffix) else { return false }
            text.removeLast(suffix.count)
            return true
        }
        // The app appends Working or In progress with Intl.ListFormat (short unit).
        // Unread alone has no bearing on either completion or pending input.
        if text.hasPrefix("Open task ") || text.hasPrefix("Open done task ") {
            let completed = text.hasPrefix("Open done task ")
            text.removeFirst(completed ? "Open done task ".count : "Open task ".count)
            let running = strip(", Working") || strip(", In progress")
            let unread = strip(", new reply")
            let waiting = strip(", needs attention")
            guard !(completed && (waiting || running)), !(unread && waiting) else { return nil }
            state = completed ? .done : waiting ? .attention : .open
        } else if text.hasPrefix("開啟任務 ") || text.hasPrefix("打开任务 ") {
            let tw = text.hasPrefix("開啟任務 ")
            text.removeFirst("開啟任務 ".count)
            let running = tw ? (strip(" 工作中") || strip(" 進行中")) : (strip("工作中") || strip("进行中"))
            let unread = strip(tw ? "，新回覆" : "，新回复")
            let completed = strip("，已完成")
            let waiting = strip(tw ? "，需要注意" : "，需要关注")
            guard !(completed && (waiting || running)), !(unread && waiting) else { return nil }
            state = completed ? .done : waiting ? .attention : .open
        } else { return nil }
        let name = String(text).trimmed.precomposedStringWithCanonicalMapping
        guard !name.isEmpty else { return nil }
        self.window = window
        key = Wire.digest(salt,name)
    }
}

struct GrokTasks {
    private var previous = [String:GrokTask]()
    private var pending = [String:String]()
    private var settling = Set<String>()
    var count: Int { previous.count }

    // Explicitly requested from the menu when the inbox is empty. Keep
    // working Bots and completion detection intact.
    mutating func revisit() {
        for (key,row) in previous where row.view == .questionnaire {
            pending.removeValue(forKey:key)
            previous.removeValue(forKey:key)
        }
    }

    // A fresh sample, a name collision or a move to another window establishes
    // a baseline. A name cannot identify a conversation for sending a reply.
    mutating func update(_ rows: [GrokTask], native:Bool = false) -> [Delivery] {
        var unique = Dictionary(grouping:rows,by:\.key).compactMapValues { $0.count == 1 ? $0.first : nil }
        // A Bot can look idle even with a waiting form. Losing sight of the
        // current conversation is not proof the user submitted it.
        for (key,old) in previous where old.view == .questionnaire {
            if let row = unique[key],row.window == old.window,row.view == .background,
               row.state == .idle || row.state == .unread { unique[key] = old }
        }
        var changes = [Delivery]()
        for (key,id) in pending {
            let same = unique[key] != nil && unique[key]?.window == previous[key]?.window
            let wasForm = previous[key]?.view == .questionnaire
            let isForm = unique[key]?.view == .questionnaire
            let sameForm = wasForm == isForm && (!isForm || previous[key]?.message == unique[key]?.message)
            if same && unique[key]?.state == .attention && (!native || sameForm) { continue }
            changes.append(.close(id, same ? "cleared" : "untracked"))
            pending[key] = nil
        }
        var nextSettling = Set<String>()
        for input in rows {
            let key = input.key
            guard let row = unique[key] else { continue }
            let fresh = native && row.view == .questionnaire && row.message != nil &&
                (row.message != previous[key]?.message || row.window != previous[key]?.window || previous[key]?.view != .questionnaire)
            // A newly visible explicit attention badge is actionable even if the bot
            // already needed attention before watching started. Never replay old completions.
            let waiting = native && row.state == .attention && previous[key] == nil
            guard fresh || waiting || previous[key]?.window == row.window else { continue }
            let old = previous[key] ?? row
            let attention = row.state == .attention
            let quiet = row.state == .idle || row.state == .unread
            // Allow two stable snapshots after "Working" to avoid reporting
            // a brief gap before an approval. Unread by itself is never enough.
            if quiet && old.state == .working { nextSettling.insert(key); continue }
            let ended = quiet && settling.contains(key)
            guard fresh || waiting || ended || (old.state != row.state && (attention || row.state == .done)) ||
                    (native && attention && old.view == .questionnaire && row.view != .questionnaire) else { continue }
            let id = Wire.id()
            if attention { pending[key] = id }
            let detail: String
            let canOpen = row.view == .questionnaire || (ended && row.view == .selected)
            let route = native && canOpen ? row.message.map {
                GrokRoute(key:row.key,window:row.window,message:$0,isForm:row.view == .questionnaire)
            } : nil
            if route?.isForm == true {
                detail = "在膠囊逐題作答，或開啟 Grok 的獨立聊天視窗，查看上下文並直接回覆。"
            } else if row.view == .questionnaire {
                detail = "Grok Bot 有尚未送出的問卷。請回到原對話逐題選擇並提交。此處只會開啟程式。"
            } else if attention {
                detail = "Grok Bot 有項目需要你處理。請回到原對話核對問題、權限或交接要求。此處只會開啟程式。"
            } else { detail = ended ? "回合已結束" : "" }
            changes.append(.show(IslandEvent(id:id,provider:.grok,kind:attention ? .notice : .done,
                source:route?.isForm == true ? "原生問卷" : "唯讀",session:String(key.prefix(8)),detail:detail,grokRoute:route)))
        }
        settling = nextSettling
        previous = unique
        return changes
    }
}
