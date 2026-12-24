// 端對端檢查：以合併後的 AIQuota 執行檔充當 Hook／MCP 呼叫端，測試程序內的 LocalService 充當接收器。
// 全部使用臨時 HOME、獨立通道名稱與合成題目，不連接任何真實客戶端、桌面會話或使用中的膠囊。
import Foundation
import SQLite3

private var failures = 0
private func check(_ ok: Bool, _ label: String) {
    print((ok ? "PASS " : "FAIL ") + label)
    if !ok { failures += 1 }
}
private func spin(_ seconds: Double, until done: () -> Bool = { false }) {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end && !done() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
}

private final class Child {
    let process = Process()
    let input = Pipe(), output = Pipe()
    private var buffer = Data()
    private let lock = NSLock()
    init(_ exe: String, _ args: [String], home: URL, channel: String) throws {
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8",
                               "AIQUOTA_CAPSULE_CHANNEL": channel]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self, !d.isEmpty else { return }
            self.lock.withLock { self.buffer.append(d) }
        }
        try process.run()
    }
    func write(_ object: Any) {
        let data = try! JSONSerialization.data(withJSONObject: object) + Data([10])
        input.fileHandleForWriting.write(data)
    }
    func close() { try? input.fileHandleForWriting.close() }
    var text: String { lock.withLock { String(decoding: buffer, as: UTF8.self) } }
    func lines() -> [[String: Any]] {
        text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    func waitExit(_ seconds: Double) -> Int32? {
        spin(seconds) { !process.isRunning }
        return process.isRunning ? nil : process.terminationStatus
    }
}

@main struct CapsuleEndToEnd {
    static func main() throws {
        signal(SIGPIPE, SIG_IGN)
        let exe = CommandLine.arguments.dropFirst().first ?? ""
        check(exe.hasSuffix(".app/Contents/MacOS/AIQuota") && FileManager.default.isExecutableFile(atPath: exe),
              "測的是合併後 AI 額度 App 內的 AIQuota 執行檔")
        let channel = "AIQuota-Island-E2E-" + String(UUID().uuidString.prefix(8))
        setenv("AIQUOTA_CAPSULE_CHANNEL", channel, 1)
        let home = URL(fileURLWithPath: "/tmp/aq-e2e-" + Wire.id().prefix(10)).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: home) }

        // Receiver self-test is run against the merged executable itself.
        let selfTest = try Child(exe, ["--check-receiver"], home: home, channel: channel)
        check(selfTest.waitExit(8) == 0 && selfTest.text.hasPrefix("PASS native receiver"), "--check-receiver 隔離自檢與輸出格式")

        let service = LocalService()
        var shown = [IslandEvent](), closed = [(String, String)]()
        service.message = { item in
            switch item {
            case .show(let e): shown.append(e)
            case .close(let id, let state): closed.append((id, state))
            }
        }
        var unlocked = true
        var allowLockedReplies = false
        service.available = { unlocked || allowLockedReplies }
        service.start(testHome: home)
        check(service.online, "接收器在臨時 HOME 與獨立通道上線")
        service.configure(enabled: false, unlocked: true, signals: false)
        var st = stat()
        let folder = home.appendingPathComponent("Library/Caches/\(channel)").path
        check(lstat(folder, &st) == 0 && st.st_mode & 0o777 == 0o700 && lstat(folder + "/events.sock", &st) == 0 &&
              st.st_mode & 0o777 == 0o600, "通道資料夾 0700、socket 0600")

        let rival = LocalService()
        rival.start(testHome: home)
        check(!rival.online && rival.occupied, "第二個接收器不會搶占已持有的通道（回報 occupied）")

        func hook(_ provider: String, _ payload: [String: Any]) throws -> Child {
            let c = try Child(exe, ["--hook", provider], home: home, channel: channel)
            c.write(payload)
            c.close()
            return c
        }
        func waitShown(_ n: Int) -> IslandEvent? {
            spin(5) { shown.count >= n }
            return shown.count >= n ? shown[n - 1] : nil
        }

        // TEST: Claude AskUserQuestion — three fixed answers, multi-select array joined for the Hook.
        let questions: [[String: Any]] = [
            ["question": "報告要使用哪種語言？", "header": "語言", "multiSelect": false,
             "options": [["label": "繁體中文"], ["label": "English"]]],
            ["question": "要包含哪些內容？", "header": "內容", "multiSelect": true,
             "options": [["label": "摘要"], ["label": "圖表"], ["label": "附錄"]]],
            ["question": "還有什麼需要補充？", "header": "備註", "multiSelect": false,
             "options": [["label": "沒有"], ["label": "稍後補充"]]]
        ]
        let ask: [String: Any] = ["hook_event_name": "PreToolUse", "session_id": "sess-B", "tool_use_id": "toolu_q1",
                                  "tool_name": "AskUserQuestion", "tool_input": ["questions": questions]]
        let h1 = try hook("claude", ask)
        let e1 = waitShown(1)
        check(e1?.kind == .ask && e1?.source == "Hook" && e1?.questions.count == 3 &&
              e1?.questions[1].mode == "multiple" && e1?.questions.allSatisfy({ !$0.options.contains(where: \.recommended) }) == true,
              "Claude PreToolUse 原題進入膠囊（複選、無預選推薦）")
        let answers: [[String: Any]] = [["id": "q1", "selected": [0], "other": ""],
                                        ["id": "q2", "selected": [0, 1], "other": ""],
                                        ["id": "q3", "selected": [], "other": "自訂 AQ"]]
        let partial = service.send(["id": e1?.id ?? "", "action": "answers", "answers": Array(answers.prefix(2))])
        check(!partial, "未答完的問卷不能提交")
        check(h1.waitExit(5) == 0 && h1.text.trimmingCharacters(in: .whitespacesAndNewlines) == "{}",
              "格式不符的提交關閉請求，Hook 交回原程式（不送出部分答案）")
        let h1b = try hook("claude", ask)
        check(h1b.waitExit(5) == 0 && h1b.text.trimmingCharacters(in: .whitespacesAndNewlines) == "{}" && shown.count == 1,
              "同一請求重放被拒（裝置、會話、回合、請求綁定）")
        let ask2: [String: Any] = ask.merging(["tool_use_id": "toolu_q2"]) { $1 }
        let h2 = try hook("claude", ask2)
        let e2 = waitShown(2)
        let sent = service.send(["id": e2?.id ?? "", "action": "answers", "answers": answers])
        let again = service.send(["id": e2?.id ?? "", "action": "answers", "answers": answers])
        check(sent && !again, "整批作答只送出一次，重複提交被拒")
        check(h2.waitExit(5) == 0, "Hook 收到回覆後以 0 結束")
        let out = (try? JSONSerialization.jsonObject(with: Data(h2.text.utf8))) as? [String: Any]
        let specific = out?["hookSpecificOutput"] as? [String: Any]
        let updated = specific?["updatedInput"] as? [String: Any]
        let mapped = updated?["answers"] as? [String: String]
        check(specific?["hookEventName"] as? String == "PreToolUse" && specific?["permissionDecision"] as? String == "allow" &&
              mapped == ["報告要使用哪種語言？": "繁體中文", "要包含哪些內容？": "摘要, 圖表", "還有什麼需要補充？": "自訂 AQ"] &&
              (updated?["questions"] as? [Any])?.count == 3,
              "Hook 輸出：繁體中文／摘要、圖表（未選附錄）／自訂 AQ，原題保留")
        spin(1) { closed.contains { $0.0 == e2?.id && $0.1 == "accepted" } }
        check(closed.contains { $0.0 == e2?.id && $0.1 == "accepted" }, "呼叫端寫出結果後才回 ack，膠囊記為已提交")

        // TEST: one-time denial for a permission request; no approval path.
        let perm: [String: Any] = ["hook_event_name": "PermissionRequest", "session_id": "sess-B", "tool_use_id": "toolu_p1",
                                   "tool_name": "Bash", "tool_input": ["command": "printf AQ_TEST"]]
        let h3 = try hook("claude", perm)
        let e3 = waitShown(3)
        check(e3?.kind == .approval && e3?.detail.contains("printf") == false, "權限請求只帶工具名與摘要，不含完整參數")
        check(!service.send(["id": e3?.id ?? "", "action": "allow"]), "無法核准操作（allow 被拒且連線結束）")
        check(h3.waitExit(5) == 0 && h3.text.trimmingCharacters(in: .whitespacesAndNewlines) == "{}", "被拒的核准嘗試讓 Hook 交回原程式")
        let perm2: [String: Any] = perm.merging(["tool_use_id": "toolu_p2"]) { $1 }
        let h4 = try hook("claude", perm2)
        let e4 = waitShown(4)
        check(service.send(["id": e4?.id ?? "", "action": "decline"]), "單次拒絕送出")
        _ = h4.waitExit(5)
        let deny = ((try? JSONSerialization.jsonObject(with: Data(h4.text.utf8))) as? [String: Any])?["hookSpecificOutput"] as? [String: Any]
        check((deny?["decision"] as? [String: Any])?["behavior"] as? String == "deny" && deny?["hookEventName"] as? String == "PermissionRequest",
              "PermissionRequest 輸出 deny")

        // TEST: Codex permission requires a turn id; Grok has no Hook.
        let codexPerm: [String: Any] = ["hook_event_name": "PermissionRequest", "session_id": "c1", "tool_name": "shell",
                                        "tool_input": ["command": ["ls"]]]
        let h5 = try hook("codex", codexPerm)
        check(h5.waitExit(5) == 0 && h5.text.trimmingCharacters(in: .whitespacesAndNewlines) == "{}" && shown.count == 4,
              "缺 turn_id 的 Codex 權限請求不進膠囊")

        // TEST: Stop -> completion notice with receipt.
        let stop: [String: Any] = ["hook_event_name": "Stop", "session_id": "sess-B", "turn_id": "t-1"]
        let h6 = try hook("codex", stop)
        let e6 = waitShown(5)
        check(e6?.kind == .done && h6.waitExit(5) == 0, "Stop Hook 送出完成通知並結束")

        // TEST: similar sessions stay isolated.
        let a = try hook("claude", ask.merging(["session_id": "sess-A", "tool_use_id": "toolu_s"]) { $1 })
        let ea = waitShown(6)
        let b = try hook("claude", ask.merging(["session_id": "sess-B", "tool_use_id": "toolu_s"]) { $1 })
        let eb = waitShown(7)
        check(ea != nil && eb != nil && ea?.session != eb?.session && ea?.id != eb?.id, "兩個相似會話的同名請求分開識別")
        check(service.send(["id": eb?.id ?? "", "action": "answers", "answers": answers]), "只回答 B")
        _ = b.waitExit(5)
        check(a.process.isRunning && a.text.isEmpty, "A 未收到 B 的答案，仍在等待")
        check(service.send(["id": ea?.id ?? "", "action": "defer"]), "A 交回原程式")
        _ = a.waitExit(5)
        spin(0.5) { closed.contains { $0.0 == ea?.id } }
        check(a.text.trimmingCharacters(in: .whitespacesAndNewlines) == "{}" && closed.contains { $0.0 == ea?.id && $0.1 == "deferred" },
              "交回原程式不送答案，記為「請回原程式」")

        // TEST: expiry with no answer never reports success.
        let shortReq = Connect.request(.codex, "MCP", "ask", "exp", "1", "aq_ask", "e1", ttl: 2)
        var expiringReq = shortReq
        expiringReq["questions"] = [["id": "lang", "question": "語言？", "options": [["label": "繁體中文"], ["label": "English"]]]]
        var delivered: Bool?
        let owner = try OwnerConnection(expiringReq, home: home) { _ in true }
        owner.ended = { delivered = $0 }
        let ee = waitShown(8)
        spin(4) { delivered != nil }
        check(ee?.kind == .ask && delivered == false && closed.contains { $0.0 == ee?.id && $0.1 == "expired" },
              "過期未送：呼叫端未收到答案，膠囊記為已過期")
        check(!service.send(["id": ee?.id ?? "", "action": "answers", "answers": [["id": "lang", "selected": [0], "other": ""]]]),
              "過期後無法再提交")

        // TEST: locked console blocks new requests.
        unlocked = false
        let h7 = try hook("claude", ask.merging(["tool_use_id": "toolu_lock"]) { $1 })
        check(h7.waitExit(5) == 0 && h7.text.trimmingCharacters(in: .whitespacesAndNewlines) == "{}" && shown.count == 8,
              "鎖屏或不可用時拒收請求，Hook 交回原程式")
        unlocked = true

        // TEST: MCP aq_ask / aq_done / cancellation through the merged executable.
        let mcp = try Child(exe, ["--mcp", "codex"], home: home, channel: channel)
        mcp.write(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:]])
        mcp.write(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        spin(3) { mcp.lines().count >= 2 }
        let listed = mcp.lines()
        let tools = ((listed.first { ($0["id"] as? Int) == 2 }?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?
            .compactMap { $0["name"] as? String }
        check((listed.first?["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-06-18" && tools == ["aq_ask", "aq_done"],
              "MCP 初始化與工具清單（aq_ask、aq_done）")
        let rows: [[String: Any]] = [
            ["id": "lang", "header": "報告語言", "question": "報告要使用哪種語言？", "options": [["label": "繁體中文"], ["label": "English"]]],
            ["id": "parts", "header": "報告內容", "question": "要包含哪些內容？", "multi_select": true,
             "options": [["label": "摘要"], ["label": "圖表"], ["label": "附錄"]]],
            ["id": "note", "header": "備註", "question": "還有什麼需要補充？"]
        ]
        mcp.write(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "aq_ask", "arguments": ["questions": rows]]])
        let em = waitShown(9)
        check(em?.source == "MCP" && em?.questions.map(\.mode) == ["single", "multiple", "text"], "aq_ask 題型：單選、複選、文字")
        check(service.send(["id": em?.id ?? "", "action": "answers", "answers": [
            ["id": "lang", "selected": [0], "other": ""], ["id": "parts", "selected": [0, 1], "other": ""],
            ["id": "note", "selected": [], "other": "自訂 AQ"]]]), "MCP 問卷送出")
        spin(4) { mcp.lines().contains { ($0["id"] as? Int) == 3 } }
        let reply = mcp.lines().first { ($0["id"] as? Int) == 3 }?["result"] as? [String: Any]
        let body = ((reply?["content"] as? [[String: Any]])?.first?["text"] as? String).flatMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        check(reply?["isError"] as? Bool == false &&
              (body?["answers"] as? [String: [String]]) == ["lang": ["繁體中文"], "parts": ["摘要", "圖表"], "note": ["自訂 AQ"]],
              "MCP 回覆：繁體中文／摘要、圖表／自訂 AQ")
        mcp.write(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "aq_ask", "arguments": ["questions": rows]]])
        let ec = waitShown(10)
        mcp.write(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 4]])
        spin(3) { closed.contains { $0.0 == ec?.id } }
        check(closed.contains { $0.0 == ec?.id && $0.1 == "cancelled" } &&
              !service.send(["id": ec?.id ?? "", "action": "answers", "answers": []]), "MCP 取消後膠囊收起且無法提交")
        mcp.write(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "aq_done", "arguments": [:]]])
        let ed = waitShown(11)
        spin(3) { mcp.lines().contains { ($0["id"] as? Int) == 5 } }
        check(ed?.kind == .done && mcp.text.contains("delivered"), "aq_done 完成通知與回執")
        mcp.write(["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": ["name": "run_shell", "arguments": [:]]])
        spin(3) { mcp.lines().contains { ($0["id"] as? Int) == 6 } }
        check((mcp.lines().first { ($0["id"] as? Int) == 6 }?["result"] as? [String: Any])?["isError"] as? Bool == true && shown.count == 11,
              "未知工具不會執行任何操作")
        mcp.close()
        check(mcp.waitExit(5) == 0, "MCP stdin 關閉後結束")

        let direct = try Child(exe,["--call","deepseek","aq_ask"],home:home,channel:channel)
        direct.write(["questions":rows])
        direct.close()
        let request = waitShown(12)
        check(request?.provider == .deepseek && request?.questions.count == 3,"CLI 指定平台與三題")
        check(service.send(["id":request?.id ?? "","action":"answers","answers":[
            ["id":"lang","selected":[0],"other":""],["id":"parts","selected":[0,1],"other":""],
            ["id":"note","selected":[],"other":"自訂 AQ"]]]),"CLI 提交三題")
        check(direct.waitExit(4) == 0 && (direct.lines().first?["answers"] as? [String:[String]]) == body?["answers"] as? [String:[String]],"CLI 與 MCP 答案相同")
        let done = try Child(exe,["--call","antigravity","aq_done"],home:home,channel:channel)
        check(waitShown(13)?.kind == .done && done.waitExit(4) == 0 && done.text.contains("delivered"),"CLI 完成回執")
        let invalid = try Child(exe,["--call","claude","approve"],home:home,channel:channel)
        check(invalid.waitExit(3) == 2 && shown.count == 13,"CLI 不接受審批指令")

        // Hook-only clients still get a main-turn Stop. With history on, wait for task_complete.
        let before = shown.count
        let childStop = try hook("codex", stop.merging(["root_turn_id":"parent","turn_id":"child"]) { $1 })
        let emptyStop = try hook("codex", stop.merging(["turn_id":"empty","last_assistant_message":" "]) { $1 })
        check(childStop.waitExit(5) == 0 && emptyStop.waitExit(5) == 0 && shown.count == before,
              "僅使用 Hook 時，Codex 子回合與無回覆的 Stop 不提示完成")
        // The first scan records a baseline without replaying existing conversations.
        // Wait for its delivery before creating a rollout meant to be a new event.
        var baselineReady = false
        service.historyAvailable = { baselineReady = true; return true }
        service.configure(enabled:true,unlocked:true,signals:false)
        spin(5) { baselineReady }
        check(baselineReady, "建立監聽基準後才寫入新會話")
        service.historyAvailable = { true }
        let thread = UUID().uuidString.lowercased()
        let early = try hook("codex", stop.merging(["session_id":thread,"turn_id":"final"]) { $1 })
        check(early.waitExit(5) == 0 && shown.count == before,"監聽中 Codex Stop 正常結束，不提前提醒")
        let logs = home.appendingPathComponent(".codex/sessions/2026/12/13")
        try FileManager.default.createDirectory(at:logs,withIntermediateDirectories:true)
        let rollout = logs.appendingPathComponent("rollout-test-" + thread + ".jsonl")
        try Data("""
        {"type":"session_meta","payload":{"thread_source":"user"}}
        {"type":"event_msg","payload":{"type":"task_complete","turn_id":"final","root_turn_id":"final","last_agent_message":"Done"}}

        """.utf8).write(to:rollout)
        service.changed(paths:[rollout.path])
        let final = waitShown(before+1)
        check(shown.count == before+1 && final?.source == "唯讀" && final?.kind == .done &&
              final?.codexThread == UUID(uuidString:thread),"Codex 主對話最終紀錄只提醒一次並保留對話入口")
        let other = try hook("claude",stop)
        check(waitShown(before+2)?.provider == .claude && other.waitExit(5) == 0,"監聽中其他平台的 Stop 仍有效")

        // Keep the history cursor across lock/unlock while independently blocking the socket.
        func appendRollout(_ data: Data) throws {
            let file = try FileHandle(forWritingTo:rollout)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf:data)
            service.changed(paths:[rollout.path])
        }
        func question(_ id:String) throws -> Data {
            let args = #"{"questions":[{"title":"Question","options":["A","B"]}]}"#
            return try Wire.json(["type":"response_item","payload":["type":"function_call","call_id":id,
                "name":"functions.request_user_input_async","arguments":args]]) + Data([10])
        }
        unlocked = false
        service.configure(enabled:true,unlocked:false,signals:false)
        try appendRollout(question("locked"))
        let locked = waitShown(before+3)
        check(locked?.forDisplay(hasAccess:true).codexForm == true &&
              locked?.questions.first?.options.map(\.label) == ["A","B"],"鎖屏保留唯讀監看並接收 Codex 原生問卷與選項")
        try appendRollout(nativeAnswer("locked"))
        spin(5) { closed.contains { $0.0 == locked?.id } }
        check(closed.contains { $0.0 == locked?.id && $0.1.hasPrefix("codex-reply-") },"鎖屏時原會話已答的問卷會移除")
        try appendRollout(question("pending"))
        let pending = waitShown(before+4)
        unlocked = true
        service.configure(enabled:true,unlocked:true,signals:false)
        try appendRollout(nativeAnswer("pending"))
        spin(5) { closed.contains { $0.0 == pending?.id } }
        check(shown.count == before+4 && closed.contains { $0.0 == pending?.id && $0.1.hasPrefix("codex-reply-") },
              "解鎖不重播或取消待答問卷，仍能核對同一份回執")
        var blocked = false
        service.historyAvailable = { blocked = true; return false }
        try appendRollout(question("revoked"))
        spin(5) { blocked }
        check(blocked && shown.count == before+4,"撤銷監看許可後不傳遞背景讀取結果")
        unlocked = false
        allowLockedReplies = true
        service.configure(enabled:false,unlocked:false,signals:false,allowLockedReplies:true)
        let lockedHook = try hook("claude", ask.merging(["tool_use_id": "toolu_lock_allowed"]) { $1 })
        let remote = waitShown(before+5)
        check(remote?.supportsLockedReply == true && locked?.forDisplay(hasAccess:true).supportsLockedReply == false,
              "鎖屏回覆僅開放有回覆通道的問卷")
        check(service.send(["id":remote?.id ?? "","action":"answers","answers":answers]) && lockedHook.waitExit(5) == 0 &&
              lockedHook.text.contains("自訂 AQ"),"允許鎖屏回覆後 Hook 能收到已選答案")
        allowLockedReplies = false
        unlocked = true
        service.configure(enabled:false,unlocked:true,signals:false)

        // HOME is the temporary root created above. Exercise CLI dispatch without client data.
        func setup(_ args:[String], _ expected:Int32 = 0) throws -> String {
            let child = try Child(exe,["--setup"] + args + ["--json"],home:home,channel:channel)
            check(child.waitExit(6) == expected,"接入命令列 \(args.first ?? "") 正確結束")
            return child.text
        }
        _ = try setup(["install","--yes"],2)
        let selected = ["codex","claude","deepseek","antigravity"]
        let preview = try setup(["install"]+selected)
        let paths = selected.compactMap(CapsuleClient.init(rawValue:)).flatMap(\.files).map { home.appendingPathComponent($0).path }
        check(preview.contains("available") && paths.allSatisfy { !FileManager.default.fileExists(atPath:$0) },"預覽沒有寫入")
        if !exe.contains(" Dev.app/") {
            let result = try setup(["install","--yes"]+selected)
            check(result.contains("installed") && paths.allSatisfy(FileManager.default.fileExists(atPath:)),"正式執行檔接入四平台")
            _ = try setup(["undo","--yes"]+selected)
            check(paths.allSatisfy { !FileManager.default.fileExists(atPath:$0) },"命令列復原新增檔案")
        }

        // TEST: read-only history for four platforms (synthetic files, incremental, no replay).
        historyChecks()
        configChecks(exe)
        settingsChecks()

        service.stop()
        check(!FileManager.default.fileExists(atPath: folder + "/events.sock"), "停止接收器後移除 socket")
        print(failures == 0 ? "CapsuleEndToEnd PASSED" : "CapsuleEndToEnd FAILED (\(failures))")
        exit(failures == 0 ? 0 : 1)
    }

    static func nativeAnswer(_ request:String) -> Data {
        let item = ["questionItemId":"[\"request_user_input_async\",\"\(request)\",0]","question":"Question","answer":"B"]
        let body = "<send_user_message_question_reply>\n"+String(decoding:try! Wire.json([item]),as:UTF8.self)+"\n</send_user_message_question_reply>"
        return try! Wire.json(["type":"response_item","payload":["type":"message","role":"user","content":[["text":body]]]]) + Data([10])
    }

    static func codexTargetChecks(_ directory:URL,_ id:UUID) {
        let index = directory.appendingPathComponent("session_index.jsonl")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(directory.appendingPathComponent("state_5.sqlite").path,&db) == SQLITE_OK else { fatalError() }
        func run(_ sql:String) {
            precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
        }
        let thread = id.uuidString.lowercased()
        run("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE threads(id TEXT PRIMARY KEY,name TEXT,cwd TEXT,thread_source TEXT,archived INTEGER);
            INSERT INTO threads VALUES ('\(thread)',NULL,'/Work/專案','user',0),
                ('child',NULL,'/Work/專案','subagent',0), ('archived',NULL,'/Work/專案','user',1);
            """)
        func title() -> String? { try? CodexIndex.title(id,directory:directory) }
        check(title() == "/Work/專案" && (try? CodexIndex.title(UUID(),directory:directory)) == nil,
              "未命名的 Codex 對話按會話編號查詢，唯讀核對尚在 WAL 的路徑")
        run("INSERT INTO threads VALUES ('other',NULL,'/Work/專案','user',0)")
        check(title() == nil,"同一路徑的兩個未命名對話不可互相代答")
        run("UPDATE threads SET name='Other' WHERE id='other'")
        let collision = try! Wire.json(["id":UUID().uuidString,"thread_name":"/Work/專案"])
        try! collision.write(to:index)
        check(title() == nil,"缺少標題時仍拒絕與索引中其他對話撞名")
        try! Data("invalid".utf8).write(to:index)
        check(title() == nil,"損壞的索引不能改由資料庫繞過")
        try! Wire.json(["id":thread,"thread_name":"New chat"]).write(to:index)
        check(title() == nil,"索引有預設名稱時不能改用路徑")
        try! Wire.json(["id":thread,"thread_name":"Renamed"]).write(to:index)
        check(title() == "Renamed","重新核對時採用更新後的標題")

        let chat = CodexForm.WindowState(subrole:"AXStandardWindow",modal:false,main:true)
        let about = CodexForm.WindowState(subrole:"AXDialog",modal:false,main:false)
        let modal = CodexForm.WindowState(subrole:"AXDialog",modal:true,main:false)
        check(CodexForm.chatWindow([about,chat]) == 1 && CodexForm.chatWindow([chat,about]) == 0 &&
              CodexForm.chatWindow([chat,chat]) == nil && CodexForm.chatWindow([chat,modal]) == nil &&
              CodexForm.chatWindow([about]) == nil,"非模態輔助對話框不會被當成第二個主視窗，仍拒絕多主窗及模態框")
        let recent = CodexForm.SidebarEntry(selected:false,listDepth:1)
        let project = CodexForm.SidebarEntry(selected:false,listDepth:2)
        let selected = CodexForm.SidebarEntry(selected:true,listDepth:2)
        func row(_ rows:[CodexForm.SidebarEntry], matches:Bool, verified:Bool = false) -> Int? {
            CodexForm.sidebarRow(rows,titleMatches:matches,verifyThread:{ verified })
        }
        check(row([recent,selected],matches:true) == 1 && row([recent,selected],matches:false) == nil &&
              row([selected,selected],matches:true) == nil && row([recent,project],matches:true) == nil &&
              row([],matches:true) == nil && row([project],matches:false) == 0,
              "側欄重複顯示同一對話時僅接受唯一選中列，且須與視窗標題相符")
        check(row([recent,project],matches:false,verified:true) == 1 && row([project,recent],matches:false,verified:true) == 0 &&
              row([recent,project],matches:false) == nil && row([project,project],matches:false,verified:true) == nil,
              "從其他對話切回時，須核對會話編號、專案列及最近列，不依出現順序猜測")
    }

    static func historyChecks() {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/tmp/aq-hist-" + Wire.id().prefix(10)).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let codexDir = root.appendingPathComponent(".codex/sessions/2026/12/13")
        let claudeDir = root.appendingPathComponent(".claude/projects/demo")
        let dshDir = root.appendingPathComponent(".dsh/sessions/test/0f6a2c1e-session")
        let agDir = root.appendingPathComponent(".gemini/antigravity/conversations")
        for d in [codexDir, claudeDir, dshDir, agDir] { try! fm.createDirectory(at: d, withIntermediateDirectories: true) }
        let codex = codexDir.appendingPathComponent("rollout-2026-12-13T00-00-00-0193a2b4-1111-2222-3333-444455556666.jsonl")
        let claude = claudeDir.appendingPathComponent("5d0b6f9e-0000-1111-2222-333344445555.jsonl")
        let dsh = dshDir.appendingPathComponent("session.v4.jsonl.zstd")
        let ag = agDir.appendingPathComponent("7c1e9a0b-aaaa-bbbb-cccc-ddddeeeeffff.db")
        func line(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) + Data([10]) }
        func append(_ url: URL, _ data: Data) {
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            let h = try! FileHandle(forWritingTo: url); h.seekToEndOfFile(); h.write(data); try! h.close()
        }
        // A zstd frame made of raw blocks: decoded incrementally exactly as DeepSeek appends.
        func rawBlock(_ payload: Data, last: Bool = false) -> Data {
            let header = UInt32(payload.count) << 3 | (last ? 1 : 0)
            return Data([UInt8(header & 255), UInt8(header >> 8 & 255), UInt8(header >> 16 & 255)]) + payload
        }
        append(codex, line(["type": "event_msg", "payload": ["type": "task_complete", "turn_id": "old"]]))
        append(claude, line(["type": "assistant", "message": ["id": "msg_old", "stop_reason": "end_turn", "content": []]]))
        append(dsh, Data([0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x58]) +
               rawBlock(line(["type": "turn/end", "data": ["reason": ["kind": "completed"], "turn": 1]])))
        var db: OpaquePointer?
        sqlite3_open(ag.path, &db)
        sqlite3_exec(db, "PRAGMA journal_mode=WAL; CREATE TABLE trajectory_meta(cascade_id TEXT, trajectory_id TEXT);" +
                     "INSERT INTO trajectory_meta VALUES('7c1e9a0b-aaaa-bbbb-cccc-ddddeeeeffff','t');" +
                     "CREATE TABLE steps(idx INTEGER, step_type INTEGER, status INTEGER, step_payload BLOB);" +
                     "INSERT INTO steps VALUES(1,15,3,NULL);", nil, nil, nil)
        let reader = HistoryReader(home: root)
        check(reader.poll().isEmpty, "四平台：啟用時只建立基準，不補播舊事件")
        append(codex, line(["type": "event_msg", "payload": ["type": "task_complete", "turn_id": "t2"]]))
        append(claude, line(["type": "assistant", "isSidechain": true, "message": ["id": "side", "stop_reason": "end_turn", "content": []]]))
        append(claude, line(["type": "assistant", "message": ["id": "msg_q", "stop_reason": "tool_use", "content": [
            ["type": "tool_use", "name": "AskUserQuestion", "id": "toolu_h", "input": ["questions": [
                ["question": "語言？", "header": "語言", "multiSelect": false, "options": [["label": "繁體中文"], ["label": "English"]]]]]]]]]))
        append(dsh, rawBlock(line(["type": "turn/end", "data": ["reason": ["kind": "completed"], "turn": 2]])))
        sqlite3_exec(db, "INSERT INTO steps VALUES(2,15,3,NULL);", nil, nil, nil)
        var rows = reader.poll()
        spin(0.05)
        rows += reader.poll()  // Antigravity waits for one stable snapshot.
        let shows = rows.compactMap { item -> IslandEvent? in if case .show(let e) = item { return e }; return nil }
        let byProvider = Dictionary(grouping: shows, by: \.provider)
        check(byProvider[.codex]?.map(\.kind) == [.done], "Codex 新完成事件")
        check(byProvider[.claude]?.map(\.kind) == [.notice] && byProvider[.claude]?.first?.questions.count == 1,
              "Claude 待答提醒（唯讀、不可直接提交）；側鏈完成不提醒")
        check(byProvider[.deepseek]?.map(\.kind) == [.done], "DeepSeek v4 壓縮紀錄增量解碼")
        check(byProvider[.antigravity]?.map(\.kind) == [.done], "Antigravity 臨時副本解析完成事件")
        check(shows.allSatisfy { $0.source == "唯讀" && !$0.isInteractive }, "歷史只產生唯讀提醒")
        append(claude, line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "toolu_h"]]]]))
        let resolved = reader.poll()
        check(resolved.contains { if case .close(_, "resolved") = $0 { return true }; return false }, "原程式作答後提醒自動關閉")
        check(reader.poll().isEmpty, "重複輪詢沒有重播")
        func shown(_ items: [Delivery]) -> [IslandEvent] {
            items.compactMap { if case .show(let e) = $0 { return e }; return nil }
        }
        func closed(_ items: [Delivery], _ id: String?) -> Bool {
            items.contains { if case .close(let key,"resolved") = $0 { return key == id }; return false }
        }
        // Arbitrary existing and newly created sessions are eligible without an allow-list.
        let newID = UUID().uuidString.lowercased()
        let newSession = codexDir.appendingPathComponent("rollout-test-"+newID+".jsonl")
        let event = line(["type":"event_msg","payload":["type":"task_complete","turn_id":"same-turn"]])
        append(newSession,event)
        append(codex,event)
        let firstUpdate = shown(reader.poll(changedPaths:[newSession.path]))
        check(firstUpdate.count == 1 && firstUpdate.first?.codexThread == UUID(uuidString:newID),
              "全新任意 Codex 會話可監聽，精準路徑只讀指定增量並提供無提示詞的原會話入口")
        let recovery = shown(reader.poll())
        check(recovery.count == 1 && recovery.first?.id != firstUpdate.first?.id && reader.poll().isEmpty,
              "既有會話同名回合獨立，完整掃描能補上遺漏事件並去重")
        let redacted = try! JSONEncoder().encode(firstUpdate[0])
        check(!String(decoding:redacted,as:UTF8.self).contains(newID) &&
              (try? JSONDecoder().decode(IslandEvent.self,from:redacted))?.codexThread == nil,
              "本機執行緒跳轉不進入序列化或外部輸入")
        let outside = root.appendingPathComponent("not-a-session")
        try! fm.createDirectory(at:outside,withIntermediateDirectories:true)
        let symlink = claudeDir.deletingLastPathComponent().appendingPathComponent("link")
        try! fm.createSymbolicLink(at:symlink,withDestinationURL:outside)
        append(outside.appendingPathComponent("unrelated.jsonl"),line(["type":"assistant","message":["stop_reason":"end_turn","id":"no"]]))
        check(reader.poll(changedPaths:[symlink.appendingPathComponent("unrelated.jsonl").path]).isEmpty &&
              reader.poll(changedPaths:[outside.appendingPathComponent("unrelated.jsonl").path]).isEmpty,
              "來源外或符號連結事件不能繞過全量掃描的路徑限制")

        let syncQ = #"{"questions":[{"id":"lang","question":"Language","options":[{"label":"A"},{"label":"B"}]}]}"#
        append(codex,line(["type":"response_item","payload":["type":"function_call","call_id":"same","name":"request_user_input","arguments":syncQ]]))
        let pending = shown(reader.poll(changedPaths:[codex.path]))
        append(codex,line(["type":"response_item","payload":["type":"function_call_output","call_id":"same","output":"ok"]]))
        check(pending.first?.questions.count == 1 && closed(reader.poll(changedPaths:[codex.path]),pending.first?.id),
              "Codex 同步問卷在相符工具回覆後關閉")
        let asyncQ = #"{"questions":[{"title":"Question","options":["A","B"]}]}"#
        append(codex,line(["type":"response_item","payload":["type":"function_call","call_id":"async","name":"functions.request_user_input_async","arguments":asyncQ]]))
        append(codex,line(["type":"response_item","payload":["type":"function_call_output","call_id":"async","output":"waiting"]]))
        let interactive = shown(reader.poll(changedPaths:[codex.path]))
        check(interactive.count == 1 && interactive[0].kind == .notice,"Codex 非同步工具立即返回時仍保留待答")
        check(!interactive[0].forDisplay(hasAccess:false).isInteractive &&
              pending.first?.forDisplay(hasAccess:true).kind == .notice,
              "未授權及同步 CLI 問卷保留唯讀提醒")
        let card = TaskCard(interactive[0].forDisplay(hasAccess:true))
        check(card.event.codexForm && card.event.kind == .ask && card.answered == 0,
              "Codex Desktop 原生問卷可選擇，不能自動提交預選值")
        card.pick(0,1)
        check(card.submission("answers") == nil && card.answered == 1 && !card.busy,
              "Codex 原生問卷不走 MCP 回覆通道")
        let answer = try! CodexAnswer(card.event.questions[0],card.drafts[0])
        let receipt = try! CodexAnswer.receipt([answer])
        let wrong = try! CodexAnswer(card.event.questions[0],Draft(selected:[0]))
        check(answer.value == "B" && (try! CodexAnswer.receipt([wrong])) != receipt, "原生回執逐題核對答案")
        let unbound = try! JSONDecoder().decode(IslandEvent.self,from:JSONEncoder().encode(card.event))
        check(!unbound.codexForm && unbound.codexThread == nil && !unbound.codexDesktopQuestion,
              "不能從外部資料建立原生操作路徑")
        check(card.event.permitsLockedSubmission(replies:false,nativeForms:true) &&
              !card.event.permitsLockedSubmission(replies:true,nativeForms:false) &&
              !unbound.permitsLockedSubmission(replies:true,nativeForms:true) &&
              !interactive[0].permitsLockedSubmission(replies:true,nativeForms:true),
              "鎖屏原生問卷需獨立授權及本機對話路徑，唯讀通知與外部資料無效")
        let hook = IslandEvent(id:"hook",provider:.claude,kind:.ask,source:"Hook",session:"s",questions:card.event.questions)
        let approvalCard = IslandEvent(id:"approval",provider:.codex,kind:.approval,source:"Hook",session:"s")
        check(!hook.permitsLockedSubmission(replies:false,nativeForms:true) &&
              hook.permitsLockedSubmission(replies:true,nativeForms:false) &&
              !approvalCard.permitsLockedSubmission(replies:true,nativeForms:true),
              "鎖屏原生問卷開關不授予 Hook 回覆或權限審批")
        append(newSession,nativeAnswer("async"))
        append(codex,nativeAnswer("other"))
        check(reader.poll().isEmpty,"另一會話或不同請求的回執不會關閉待答問卷")
        append(codex,nativeAnswer("async"))
        check(reader.poll().contains { if case let .close(k,s) = $0 { return k == card.event.id && s == receipt }; return false },
              "只有同一會話、同一請求的正確答覆才會確認")
        let id = UUID(uuidString:newID)!
        let row = line(["id":newID,"thread_name":"B"])
        let duplicate = line(["id":UUID().uuidString,"thread_name":"B"])
        check(CodexIndex.title(id,in:row) == "B" && CodexIndex.title(id,in:row+duplicate) == nil &&
              CodexIndex.title(id,in:row+line(["id":newID,"thread_name":"New chat"])) == nil &&
              CodexIndex.title(id,in:row+Data("bad".utf8)) == nil,"拒絕同名、新聊天及不完整會話索引")
        codexTargetChecks(root.appendingPathComponent(".codex").resolvingSymlinksInPath(),id)
        check(CodexAnswer.validPage("1 of 2",0,2) && CodexAnswer.validPage(nil,0,1) &&
              !CodexAnswer.validPage("2 of 2",0,2) && !CodexAnswer.validPage(nil,0,2) &&
              !CodexAnswer.validPage("1 of 3",0,2), "原生問卷題號和總題數須一致")
        // DeepSeek Harness and Antigravity native question cards.
        let single = Question(id:"a",header:"",question:"Lang?",mode:"single",
                              options:[Choice(label:"繁體中文 (Recommended)"),Choice(label:"English")],allowOther:true)
        let multi = Question(id:"b",header:"",question:"Parts?",mode:"multiple",
                             options:["摘要","圖表","附錄"].map { Choice(label:$0) },allowOther:true)
        let free = Question(id:"c",header:"",question:"Note?",mode:"text",options:[],allowOther:true)
        check((try? NativeAnswer(single,Draft(selected:[1])))?.options == [1] &&
              (try? NativeAnswer(single,Draft(selected:[0,1]))) == nil &&
              (try? NativeAnswer(multi,Draft(selected:[2,0])))?.options == [0,2] &&
              (try? NativeAnswer(free,Draft(text:" AQ ")))?.custom == "AQ" &&
              (try? NativeAnswer(free,Draft())) == nil,"原生問卷答案逐題驗證，單選只能一項")
        check(NativeAnswer.deepseekLabel("繁體中文 (Recommended)") == "繁體中文" &&
              NativeAnswer.deepseekLabel("繁體中文（推荐）") == "繁體中文" &&
              NativeAnswer.deepseekLabel("繁體中文（推薦）") == "繁體中文（推薦）","DeepSeek 推薦標記與畫面一致")
        check(NativeAnswer.antigravityLabel("2 English",1) == "English" &&
              NativeAnswer.antigravityLabel("2 English",0) == nil,"Antigravity 選項編號須對應位置")
        check(NativeAnswer.progress("2 / 3")! == (1,3) && NativeAnswer.progress("1/1")! == (0,1) &&
              NativeAnswer.progress("4 / 3") == nil && NativeAnswer.progress("0/2") == nil &&
              NativeAnswer.progress("1 of 2") == nil,"原生問卷頁碼解析")
        check(NativeForm.deepseekCard("question-question:a374fb:5-2")! == ("question:a374fb:5",2) &&
              NativeForm.deepseekCard("question-plan:a:1-0") == nil &&
              NativeForm.deepseekCard("question-question:a:1-12") == nil,"只接受 DeepSeek 問題卡，不接受計畫審核")
        check(NativeAnswer.isPrimary("Continue ↵") && NativeAnswer.isPrimary("Next") && NativeAnswer.isPrimary("提交") &&
              !NativeAnswer.isPrimary("Next question") && !NativeAnswer.isPrimary("Skip") &&
              !NativeAnswer.isPrimary("Approve"),"主要按鈕只接受下一題或提交")
        var ds = IslandEvent(id:"d1",provider:.deepseek,kind:.notice,source:"唯讀",session:"s",questions:[single])
        ds.formKey = "call_00_x"
        let dsCard = ds.forDisplay(hasAccess:true)
        check(dsCard.clientForm && dsCard.kind == .ask && ds.forDisplay(hasAccess:false).kind == .notice &&
              !(try! JSONDecoder().decode(IslandEvent.self,from:JSONEncoder().encode(dsCard))).clientForm,
              "DeepSeek 原生問卷需輔助使用，且不能從外部資料建立")
        check(TaskCard(dsCard).submission("answers") == nil,"原生問卷不走 MCP 回覆通道")
        var expiredDS = dsCard
        expiredDS.expires = Wire.now - 1
        check(dsCard.permitsLockedSubmission(replies:false,nativeForms:true) &&
              !expiredDS.permitsLockedSubmission(replies:true,nativeForms:true),
              "鎖屏回覆支援已核對的用戶端問卷，過期即停止")
        append(codex,line(["type":"event_msg","payload":["type":"turn_aborted"]]))
        _ = reader.poll()
        let approval = line(["type":"approval/asked","data":["id":"id1","toolName":"local","reason":"test-secret"]])
        append(dsh,rawBlock(approval))
        let permission = shown(reader.poll(changedPaths:[dsh.path]))
        check(permission.count == 1 && permission[0].kind == .notice && permission[0].questions.isEmpty &&
              !permission[0].detail.contains("test-secret") && !permission[0].isInteractive,
              "DeepSeek 原生審批唯讀提醒，不展示參數或代按")
        append(dsh,rawBlock(line(["type":"approval/decided","data":["id":"unrelated","outcome":"rejected"]])))
        check(reader.poll(changedPaths:[dsh.path]).isEmpty,"其他審批結果不關閉當前請求")
        let decision = line(["type":"approval/decided","data":["id":"id1","outcome":"rejected"]])
        append(dsh,rawBlock(decision))
        check(closed(reader.poll(changedPaths:[dsh.path]),permission.first?.id),"DeepSeek 相符審批決定會關閉提醒")
        append(dsh,rawBlock(approval+decision))
        check(shown(reader.poll()).isEmpty,"同批已處理的請求不閃現")
        func agStep(_ sql:String) -> [Delivery] {
            precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
            let wait = reader.poll(changedPaths:[ag.path+"-wal"])
            return wait + reader.poll(changedPaths:[])
        }
        let ask = shown(agStep(#"INSERT INTO steps VALUES(3,132,9,'ask_question {"questions":[{"question":"Parts","is_multi_select":true,"options":["A","B"]}]}');"#))
        check(ask.first?.questions.first?.mode == "multiple" && ask.first?.kind == .notice,
              "Antigravity WAL 的多選問卷在穩定快照後出現")
        check(closed(agStep("UPDATE steps SET status=3 WHERE idx=3;"),ask.first?.id),
              "Antigravity 問卷已處理不再誤報取消")
        let waiting = shown(agStep("INSERT INTO steps VALUES(4,55,9,NULL);"))
        check(waiting.count == 1 && waiting.first?.kind == .notice && waiting.first?.questions.isEmpty == true,
              "Antigravity 非問卷的等待步驟也會提醒")
        let finish = agStep("INSERT INTO steps VALUES(5,15,3,NULL);")
        check(closed(finish,waiting.first?.id) && shown(finish).map(\.kind) == [.done] && reader.poll().isEmpty,
              "Antigravity 完成時清理等待牌，同一完成只顯示一次")
        sqlite3_close(db)
        let names = Set((try? fm.contentsOfDirectory(atPath: agDir.path)) ?? [])
        let base = ag.lastPathComponent
        check(names.isSubset(of: [base, base + "-wal", base + "-shm"]) && names.contains(base),
              "Antigravity 只分析私有暫存副本，原資料夾未新增檔案")

        do {
            let cliDir = root.appendingPathComponent(".gemini/antigravity-cli/conversations")
            try! fm.createDirectory(at:cliDir,withIntermediateDirectories:true)
            let cli = cliDir.appendingPathComponent("agy-session.db")
            var handle: OpaquePointer?
            precondition(sqlite3_open(cli.path,&handle) == SQLITE_OK)
            func agy(_ sql: String) -> [IslandEvent] {
                precondition(sqlite3_exec(handle,sql,nil,nil,nil) == SQLITE_OK)
                return shown(reader.poll(changedPaths:[cli.path+"-wal"]) + reader.poll(changedPaths:[]))
            }
            let input = agy("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE trajectory_meta(cascade_id TEXT, trajectory_id TEXT);
                INSERT INTO trajectory_meta VALUES('agy-session','t');
                CREATE TABLE parent_references(idx INTEGER PRIMARY KEY);
                CREATE TABLE steps(idx INTEGER PRIMARY KEY, step_type INTEGER, status INTEGER, has_subtrajectory INTEGER, error_details BLOB);
                INSERT INTO steps VALUES(0,14,3,0,NULL);
                """)
            check(input.isEmpty && agy("INSERT INTO steps VALUES(1,15,3,1,NULL)").isEmpty &&
                  agy("INSERT INTO steps VALUES(2,15,3,0,X'01')").isEmpty, "Antigravity CLI 輸入、子任務與錯誤不提示完成")
            let reply = agy("INSERT INTO steps VALUES(3,15,3,0,NULL)")
            check(reply.map(\.kind) == [.done] && reply.first?.provider == .antigravity &&
                  agy("INSERT INTO steps VALUES(4,15,3,0,NULL)").isEmpty, "Antigravity CLI 每次使用者輸入僅提醒一次")
            check(agy("INSERT INTO steps VALUES(5,14,3,0,NULL),(6,15,3,0,NULL)").map(\.kind) == [.done] &&
                  agy("INSERT INTO parent_references VALUES(0); INSERT INTO steps VALUES(7,14,3,0,NULL),(8,15,3,0,NULL)").isEmpty,
                  "Antigravity CLI 新回合可再次提醒，分支對話不提醒")
            let lastTurn = "DELETE FROM parent_references; INSERT INTO steps VALUES(9,14,3,0,NULL),(10,15,3,0,NULL)"
            precondition(sqlite3_exec(handle,lastTurn,nil,nil,nil) == SQLITE_OK)
            var persist: Int32 = 0 // Match agy, which removes its WAL on close.
            precondition(sqlite3_file_control(handle,"main",SQLITE_FCNTL_PERSIST_WAL,&persist) == SQLITE_OK)
            precondition(sqlite3_close(handle) == SQLITE_OK)
            check(!fm.fileExists(atPath:cli.path+"-wal") && reader.poll().isEmpty &&
                  shown(reader.poll(changedPaths:[])).map(\.kind) == [.done] && reader.poll().isEmpty,
                  "Antigravity CLI 結束後無 WAL 的資料庫仍可唯讀確認最後回合")
        }

        // Codex may copy the parent's metadata and earlier turns into a child rollout.
        do {
            func rollout(_ fields: Packet, thread: UUID = UUID()) -> URL {
                let id = thread.uuidString.lowercased()
                let url = codexDir.appendingPathComponent("rollout-test-" + id + ".jsonl")
                append(url, line(["type":"session_meta", "payload":fields.merging(["id":id]) { _, new in new }]))
                return url
            }
            func completion(_ turn: String, parent: String? = nil, message: Any = "Done") -> Data {
                let payload: Packet = ["type":"task_complete", "turn_id":turn, "root_turn_id":parent ?? turn,
                                       "last_agent_message":message]
                return line(["type":"event_msg", "payload":payload])
            }
            let existing = rollout(["thread_source":"subagent"])
            let turns = HistoryReader(home: root)
            _ = turns.poll()
            append(existing, event) // Older completion with no root_turn_id.
            check(shown(turns.poll(changedPaths:[existing.path])).isEmpty, "Codex 啟動前建立的子代理完成不提醒")

            let child = rollout(["source":["subagent":["thread_spawn":["depth":1]]]])
            let guardian = rollout(["thread_source":"guardian_review"])
            append(child, line(["type":"session_meta", "payload":["thread_source":"user"]]) + completion("copied"))
            append(guardian, completion("review"))
            check(shown(turns.poll()).isEmpty, "Codex 新子代理繼承的主對話紀錄與背景審查完成不提醒")

            let thread = UUID()
            let main = rollout(["thread_source":"user", "source":"vscode"], thread:thread)
            append(main, completion("step", parent:"final") + completion("empty", message:" \n") +
                   completion("null", message:NSNull()) + line(["type":"event_msg", "payload":["type":"turn_aborted"]]))
            check(shown(turns.poll(changedPaths:[main.path])).isEmpty, "Codex 內部步驟、空回覆與中止不提示成功")
            let prompt = line(["type":"response_item","payload":["type":"function_call","call_id":"q",
                               "name":"request_user_input","arguments":syncQ]])
            append(main,prompt)
            append(child,prompt)
            let prompts = shown(turns.poll())
            let childQuestion = prompts.first { $0.codexThread != thread }?.id
            append(main,completion("nested",parent:"final"))
            append(child,completion("nested",parent:"final"))
            let ended = turns.poll()
            check(prompts.count == 2 && ended.count == 1 && ended.contains {
                if case .close(let id,_) = $0 { return id == childQuestion }; return false
            } && turns.pendingCount == 1,"Codex 子回合結束只關閉子代理待答，保留主對話問卷")
            append(main, completion("final") + completion("final"))
            append(child, completion("child"))
            let final = shown(turns.poll())
            check(final.map(\.kind) == [.done] && final.first?.codexThread == thread && turns.pendingCount == 0 && turns.poll().isEmpty,
                  "Codex 主對話最終回合只提醒一次，子代理後續完成仍不提醒")
        }
    }

    static func settingsChecks() {
        // v1.5.7 settings (no capsule key) upgrade with the capsule on; the older app ignores the new key on rollback.
        let legacy = Data(#"{"language":"zh-Hant","refreshIntervalSeconds":120,"widgets":[]}"#.utf8)
        let upgraded = try? JSONDecoder().decode(AppSettings.self, from: legacy)
        check(upgraded?.taskCapsuleEnabled == true && upgraded?.refreshIntervalSeconds == 120, "舊版設定升級：保留原值，膠囊總開關預設開啟")
        var off = upgraded ?? AppSettings()
        off.taskCapsuleEnabled = false
        let encoded = (try? JSONEncoder().encode(off)) ?? Data()
        let reread = try? JSONDecoder().decode(AppSettings.self, from: encoded)
        let raw = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any]
        check(reread?.taskCapsuleEnabled == false && raw?["taskCapsuleEnabled"] as? Bool == false && raw?["refreshIntervalSeconds"] as? Int == 120,
              "關閉膠囊後寫回設定，其他偏好不變")
        check(AppVariant.supportFolderName == "AIQuota" && CapsuleRuntime.defaultChannel == "AIQuota-Island" &&
              CapsuleRuntime.developmentChannel != CapsuleRuntime.defaultChannel, "正式版沿用設定資料夾與舊通道，開發版使用獨立通道")
    }

    static func configChecks(_ exe: String) {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: "/tmp/aq-cfg-" + Wire.id().prefix(8)).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: base) }
        let fakeHome = base.appendingPathComponent("home")
        try? fm.createDirectory(at: fakeHome.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try? Data(#"{"hooks":{"Stop":[{"hooks":[{"command":"'/x/AIQuota Island.app/Contents/MacOS/Island' --hook claude"}]}]}}"#.utf8)
            .write(to: fakeHome.appendingPathComponent(".claude/settings.json"))
        let target = base.appendingPathComponent("含 空格 與中文/接入")
        let fakeExe = "/Applications/AI 額度.app/Contents/MacOS/AIQuota"
        guard let out = try? IslandConfig.generate(into: target, executable: fakeExe, home: fakeHome) else {
            check(false, "設定片段產生"); return
        }
        let files = (try? fm.contentsOfDirectory(atPath: out.path).filter { $0 != "README.md" }.sorted()) ?? []
        check(files.count == 9, "產生九份設定片段（含空格與中文路徑）")
        let hooks = (try? String(contentsOf: out.appendingPathComponent("claude-hooks.json"), encoding: .utf8)) ?? ""
        let toml = (try? String(contentsOf: out.appendingPathComponent("codex-mcp.toml"), encoding: .utf8)) ?? ""
        check(hooks.contains("'/Applications/AI 額度.app/Contents/MacOS/AIQuota' --hook claude") &&
              toml.contains("command = \"/Applications/AI 額度.app/Contents/MacOS/AIQuota\""), "片段指向最終安裝路徑並正確引號")
        let readme = (try? String(contentsOf: out.appendingPathComponent("README.md"), encoding: .utf8)) ?? ""
        check(readme.contains("~/.claude/settings.json：1 處舊路徑") && readme.contains("## 回退"), "唯讀偵測舊版路徑並附回退說明")
        check(fm.contents(atPath: fakeHome.appendingPathComponent(".claude/settings.json").path).map {
            String(decoding: $0, as: UTF8.self).contains("AIQuota Island.app") } == true, "不修改客戶端設定")
    }
}
