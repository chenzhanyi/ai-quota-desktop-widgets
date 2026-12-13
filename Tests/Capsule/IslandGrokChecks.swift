// Entirely synthetic. No live accessibility calls, windows, accounts, or sound.
import Foundation

@main struct GrokChecks {
    private static func check(_ passed: Bool,_ label: String) {
        guard passed else { print("FAIL " + label); exit(1) }
        print("PASS " + label)
    }
    private static func row(_ label: String,_ window: UInt = 1) -> GrokTask {
        guard let result = GrokTask(button:label,window:window,salt:"demo") else { fatalError(label) }
        return result
    }
    private static func shown(_ messages:[Delivery]) -> [IslandEvent] {
        messages.compactMap { if case .show(let event) = $0 { return event }; return nil }
    }
    private static func closed(_ messages:[Delivery],_ id:String,_ reason:String) -> Bool {
        messages.contains { if case .close(let ticket,let state) = $0 { return id == ticket && state == reason }; return false }
    }
    static func main() throws {
        let fixtures = [
            ["Open task UniqueTest, Working","Open task UniqueTest, new reply, In progress",
             "Open task UniqueTest, needs attention","Open done task UniqueTest, new reply","Open done task UniqueTest"],
            ["開啟任務 UniqueTest 工作中","開啟任務 UniqueTest，新回覆 進行中",
             "開啟任務 UniqueTest，需要注意","開啟任務 UniqueTest，已完成，新回覆","開啟任務 UniqueTest，已完成"],
            ["打开任务 UniqueTest工作中","打开任务 UniqueTest，新回复进行中",
             "打开任务 UniqueTest，需要关注","打开任务 UniqueTest，已完成，新回复","打开任务 UniqueTest，已完成"]
        ]
        for (index,words) in fixtures.enumerated() {
            let rows = words.map { row($0) }
            var t = GrokTasks()
            check(Set(rows.map(\.key)).count == 1 && rows.map(\.state) == [.open,.open,.attention,.done,.done],
                  "language \(index+1) task identity, activity and unread variants")
            check(t.update([rows[0]]).isEmpty && t.update([rows[1]]).isEmpty,"no alert on first sight or unread")
            let events = shown(t.update([rows[2]]))
            guard events.count == 1, let ask = events.first else { fatalError() }
            let encoded = String(decoding:try JSONEncoder().encode(ask),as:UTF8.self)
            check(ask.provider == .grok && ask.kind == .notice && !ask.isInteractive && ask.questions.isEmpty &&
                  ask.session.count == 8 && !encoded.contains("UniqueTest") && TaskCard(ask).submission("answers") == nil,
                  "attention has no title, reply, tool or approval")
            check(t.update([rows[2]]).isEmpty,"no repeated attention")
            let changes = t.update([rows[3]])
            check(closed(changes,ask.id,"cleared") && shown(changes).map(\.kind) == [.done] && t.update([rows[4]]).isEmpty,
                  "clears matching notice, one completion even after reading")
            check(t.update([]).isEmpty && t.update([rows[4]]).isEmpty && t.update([]).isEmpty &&
                  t.update([rows[2]]).isEmpty,"fresh baseline on resume, old alerts stay silent")
        }
        let invalid = ["Open task ","Open task \n","Open done task X, needs attention","開啟任務 ，已完成",
                       "Open task X, needs attention, new reply","Done","需要注意","New reply",
                       "foo Open done task X","Open task "+String(repeating:"x",count:2049)]
        check(invalid.allSatisfy { GrokTask(button:$0,window:2,salt:"demo") == nil },"unrelated, malformed and oversized labels")
        let a = row("Open task A"), b = row("Open task A-2")
        let done = row("Open done task A"), wait = row("Open task A, needs attention")
        check(a.key != GrokTask(button:"Open task A",window:1,salt:"new")!.key,"identity changes on restart")
        var tasks = GrokTasks()
        _ = tasks.update([a,b])
        var all = GrokTasks()
        check(shown(all.update([wait, row("Open done task idle")],native:true)).map(\.kind) == [.notice]
              && all.update([wait],native:true).isEmpty,
              "all-platform opt-in catches an existing attention badge once without replaying past completions")
        let first = shown(tasks.update([row("Open done task A-2"),wait]))
        guard let notice = first.first(where: { $0.kind == .notice }) else { fatalError() }
        check(first.count == 2 && Set(first.map(\.session)).count == 2 && notice.session == a.key.prefix(8),
              "similar titles and row reorder preserve distinct events")
        let ambiguous = tasks.update([wait,row("Open done task A",2)])
        check(closed(ambiguous,notice.id,"untracked") && shown(ambiguous).isEmpty && tasks.count == 0 &&
              tasks.update([done]).isEmpty,"duplicate task across windows never treated as resolved")
        check(tasks.update([a]).isEmpty && tasks.update([row("Open done task A",2)]).isEmpty,
              "a move to another window cannot cause completion")
        check(tasks.update([a,a]).isEmpty && tasks.update([wait]).isEmpty,"same-window collisions reset the baseline")
        _ = tasks.update([a])
        let alert = shown(tasks.update([wait]))[0]
        check(closed(tasks.update([]),alert.id,"untracked") && tasks.update([done]).isEmpty,
              "discarded or locked sample clears stale cards and prevents replay")
        func bot(_ cls: String,_ w: UInt = 1) -> GrokTask {
            GrokTask(bot:cls,window:w,salt:"demo")!
        }
        for (locale,badges) in [("繁中",["主要 Bot","未讀動態","工作中","需要注意"]),
                                 ("简中",["主 Bot","未读动态","工作中","需要关注"]),
                                 ("English",["Main Bot","Unread activity","Working","Needs attention"])] {
            let title = "QA, Project"
            let idle = bot(title+", "+badges[0])
            let unread = bot(title+", "+badges[0]+", "+badges[1])
            let busy = bot(title+", "+badges[0]+", "+badges[1]+", "+badges[2])
            let blocked = bot(title+", "+badges[0]+", "+badges[3]+", "+badges[2])
            check(Set([idle,unread,busy,blocked].map(\.key)).count == 1 && idle.key == bot(title).key &&
                  idle.key != row("Open task "+title).key,locale+" Bot list name and badge identity")
            var stream = GrokTasks()
            check(stream.update([idle]).isEmpty && stream.update([unread]).isEmpty && stream.update([idle]).isEmpty,
                  locale+" unread, read and initial state do not imply completion")
            check(stream.update([busy]).isEmpty && stream.update([idle]).isEmpty,locale+" one quiet sample cannot end a turn")
            let attention = shown(stream.update([blocked]))
            check(attention.count == 1 && attention[0].kind == .notice && !attention[0].isInteractive &&
                  shown(stream.update([idle])).isEmpty,locale+" attention takes precedence over work and cancels settling")
            _ = stream.update([busy])
            _ = stream.update([unread])
            let ended = shown(stream.update([idle]))
            check(ended.count == 1 && ended[0].kind == .done && ended[0].completionText == "回合已結束" &&
                  stream.update([idle]).isEmpty,locale+" working then quiet across two samples emits once")
            _ = stream.update([busy])
            _ = stream.update([idle])
            check(stream.update([busy]).isEmpty && stream.update([idle,idle]).isEmpty && stream.update([idle]).isEmpty,
                  locale+" resumed work and collisions prevent false completion")
        }
        let make = GrokTree.Node<Int>.init
        let nodes = [make("AXWindow",nil,[1,2,3,4,5,6]),make("AXStaticText",nil,[7]),
                     make("AXTextField",nil,[7]),make("AXGroup","AXLog",[7]),make("AXGroup",nil,[8]),
                     make("AXTextArea",nil,[7]),make("AXLink",nil,[7]),make("AXButton",nil,[]),make("AXButton",nil,[])]
        var layout = (0..<11).map { make("AXGroup",nil,[$0+1]) }
        layout.append(make("AXGroup","AXLandmarkRegion",[12,13]))
        layout.append(make("AXGroup","AXApplicationGroup",[14]))
        layout.append(make("AXList","AXContentList",[15]))
        layout.append(make("AXButton",nil,[]))
        layout.append(make("AXButton",nil,[]))
        layout.append(make("AXGroup","AXLandmarkMain",[17]))
        layout.append(make("AXButton",nil,[]))
        layout[0]=make("AXWindow",nil,[1,16])
        for title in ["Bot 清單","Bot 列表","Bot list","unknown"] {
            let entries = GrokTree.scan(windows:[(1,0)],salt:"demo",node:{layout[$0]},
                labels:{[$0 == 14 ? "QA, 主要 Bot" : $0 == 15 ? "Project, 工作中" : "Open done task Ignore"]},
                region:{_ in title},cancelled:{false})
            check(entries?.map(\.state) == (title == "unknown" ? [] : [.idle,.working]),
                  "nested sidebar scope and exclusion of chat controls "+title)
        }
        // Live 1.11.1 layout, synthetic values. Focusing the card adds a
        // message toolbar alongside the application group. Only its peer
        // contains the step, the navigation and the answer controls.
        func card(_ focus: Bool,_ step: Int,_ heading: String = "B",native: Bool = true) -> [GrokTask] {
            let tree = [
                make("AXWindow",nil,[1,3]), make("AXGroup","AXLandmarkRegion",[2]),make("AXButton",nil,[]),
                make("AXGroup","AXLandmarkMain",[4,6]),make("AXGroup","AXSectionHeader",[5]),make("AXHeading",nil,[]),
                make("AXGroup","AXApplicationLog",[7]),make("AXGroup",nil,[8,9]),make("AXGroup","AXDocumentArticle",[99]),
                make("AXGroup",nil,[10]),make("AXGroup","AXApplicationGroup",focus ? [11,12] : [11]),
                make("AXGroup","AXApplicationGroup",[13,14,15,16]),make("AXToolbar",nil,[99]),
                make("AXGroup",nil,[17]),step<3 ? make("AXCheckBox","AXToggleButton",[]) : make("AXGroup",nil,[18]),
                make("AXImage",nil,[]),make("AXButton",nil,[]),make("AXStaticText",nil,[]),make("AXTextArea",nil,[])]
            let names = [2:"B",5:heading,15:native ? "第 \(step) 步，共 3 步" : "圖片",16:step == 3 ? "完成" : "下一步"]
            return GrokTree.scan(windows:[(1,0)],salt:"demo",node:{tree[$0]},
                labels:{ i in guard let value=names[i] else { fatalError("unexpected read of user content") }; return [value] },
                region:{_ in "Bot 清單"},cancelled:{false})!
        }
        var waiting = GrokTasks()
        _ = waiting.update([bot("B, 工作中")])
        let live = shown(waiting.update(card(false,1)))
        check(live.count == 1 && live[0].kind == .notice && !live[0].isInteractive &&
              live[0].detail.contains("問卷"),"visible form overrides idle and emits read-only attention")
        check(waiting.update(card(true,2)).isEmpty && waiting.update(card(true,3)).isEmpty &&
              waiting.update(card(true,1)).isEmpty,"step transitions and focused toolbar do not dismiss the card")
        check(waiting.update([bot("B")]).isEmpty && waiting.update(card(true,2)).isEmpty,
              "switching conversations keeps the original waiting ticket")
        check(closed(waiting.update(card(false,1,native:false)),live[0].id,"cleared"),
              "clear only after active conversation loses its form")
        check(card(true,3,"A")[0].state == .idle && card(true,2,native:false)[0].state == .idle,
              "different heading or non-step image never marks another conversation")
        var read = [Int]()
        func scan(_ names: [String], _ cancelled: Bool = false) -> [GrokTask]? {
            GrokTree.scan(windows:[(1,0)],salt:"demo",node:{nodes[$0]},labels:{ read.append($0); return names },
                          cancelled:{cancelled})
        }
        check(scan(["Open task A","Open task A"])?.map(\.key) == [a.key] && read == [8],
              "only task buttons inspected, duplicate AX labels coalesced, editor and log skipped")
        check(scan(["Open task A","Open done task A"]) == nil && scan(["Open task A"],true) == nil,
              "contradictory AX names and cancelled scans discarded")
        let heavy = GrokTree.scan(windows:[(1,0)],salt:"demo",node:{_ in make("AXGroup",nil,Array(0...1600))},
                                  labels:{_ in []},cancelled:{false})
        let missing = GrokTree.scan(windows:[(1,0)],salt:"demo",node:{_ in nil},labels:{_ in []},cancelled:{false})
        let clash = GrokTree.scan(windows:[(1,0),(1,0)],salt:"demo",node:{_ in nodes[8]},
                                  labels:{_ in ["Open task A"]},cancelled:{false})
        check(clash == nil,"ambiguous window fingerprints discarded")
        let extra = GrokTree.scan(windows:(0..<9).map { (UInt($0),0) },salt:"demo",node:{_ in nodes[8]},
                                  labels:{_ in []},cancelled:{false})
        check(heavy == nil && missing == nil && extra == nil,"node, unreadable tree and window limits")
    }
}
