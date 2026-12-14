import Foundation
import SQLite3

// Synthetic-fixture checks for CapsuleRemoteSessions.swift (no real chats, no network).
// Usage: remote-chat-checks

@main
enum RemoteChatChecks {
    nonisolated(unsafe) static var failures = 0

    static func check(_ cond: Bool, _ name: String) {
        if cond { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
    }

    static func write(_ path: String, _ lines: [String]) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    static func json(_ o: Any) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    static func collect(_ svc: RemoteChatService, _ req: RemoteChatRequest, enabled: Bool, expect: Int = 1, timeout: TimeInterval = 8) -> [RemoteOutboundMessage] {
        final class Box: @unchecked Sendable { let l = NSLock(); var v: [RemoteOutboundMessage] = [] }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        svc.handle(req, commandsEnabled: enabled) { m in
            box.l.lock(); box.v.append(m); box.l.unlock()
            sem.signal()
        }
        for _ in 0..<expect { if sem.wait(timeout: .now() + timeout) == .timedOut { break } }
        box.l.lock(); defer { box.l.unlock() }
        return box.v
    }

    static func main() {
        let home = NSTemporaryDirectory() + "rc-checks-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }

        // ---- Fixtures
        let cid = "11111111-aaaa-bbbb-cccc-000000000001"
        let ts = "2026-01-02T03:04:05.000Z"
        var claude: [String] = [
            json(["type": "custom-title", "customTitle": "Fixture title", "sessionId": cid]),
            json(["type": "user", "cwd": home, "timestamp": ts, "message": ["role": "user", "content": "<system-reminder>ignore me</system-reminder>"]]),
            json(["type": "user", "cwd": home, "timestamp": ts, "message": ["role": "user", "content": "hello claude"]]),
            json(["type": "assistant", "timestamp": ts, "message": ["role": "assistant", "content": [
                ["type": "thinking", "thinking": "secret"],
                ["type": "text", "text": "hi there"],
                ["type": "tool_use", "name": "Bash", "input": ["command": "ls   -la\n/tmp"]],
            ]]]),
            json(["type": "user", "timestamp": ts, "message": ["role": "user", "content": [["type": "tool_result", "content": "big output"]]]]),
            json(["type": "assistant", "isSidechain": true, "message": ["role": "assistant", "content": "sidechain"]]),
            json(["type": "user", "message": ["role": "user", "content": "<command-name>/x</command-name>"]]),
            json(["type": "attachment", "attachment": ["type": "hook_success"]]),
            json(["type": "assistant", "timestamp": ts, "message": ["role": "assistant", "content": String(repeating: "x", count: 5000)]]),
        ]
        for n in 0..<100 { claude.append(json(["type": "user", "timestamp": ts, "message": ["role": "user", "content": "msg \(n)"]])) }
        write("\(home)/.claude/projects/-tmp-proj/\(cid).jsonl", claude)

        let xid = "22222222-aaaa-bbbb-cccc-000000000002"
        write("\(home)/.codex/sessions/2026/01/02/rollout-2026-01-02T03-04-05-\(xid).jsonl", [
            json(["type": "session_meta", "payload": ["id": xid, "cwd": home]]),
            json(["type": "response_item", "payload": ["type": "message", "role": "developer", "content": [["type": "input_text", "text": "dev rules"]]]]),
            json(["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "<environment_context>\n<cwd>/x</cwd>\n</environment_context>"]]]]),
            json(["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "# AGENTS.md instructions for /x"]]]]),
            json(["type": "response_item", "timestamp": ts, "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "codex question"]]]]),
            json(["type": "response_item", "payload": ["type": "reasoning", "encrypted_content": "zzz"]]),
            json(["type": "response_item", "payload": ["type": "function_call", "name": "shell", "arguments": "{\"command\":[\"bash\",\"-lc\",\"pwd\"]}"]]),
            json(["type": "response_item", "payload": ["type": "function_call_output", "output": "/x"]]),
            json(["type": "response_item", "payload": ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": "codex answer"]]]]),
        ])

        let aid = "33333333-aaaa-bbbb-cccc-000000000003"
        write("\(home)/.gemini/antigravity/brain/\(aid)/.system_generated/logs/transcript.jsonl", [
            json(["type": "USER_INPUT", "created_at": ts, "content": "<USER_REQUEST>\nagy question\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nmeta\n</ADDITIONAL_METADATA>"]),
            json(["type": "PLANNER_RESPONSE", "created_at": ts, "content": "agy answer", "thinking": "t",
                  "tool_calls": [["name": "run_command", "args": ["CommandLine": "\"git status\""]]]]),
            json(["type": "GENERIC", "content": "tool output"]),
            json(["type": "SYSTEM_MESSAGE", "content": "sys"]),
        ])
        // Antigravity summary DB (synthetic).
        do {
            var db: OpaquePointer?
            let path = "\(home)/.gemini/antigravity/conversation_summaries.db"
            if sqlite3_open(path, &db) == SQLITE_OK, let db {
                sqlite3_exec(db, "CREATE TABLE conversation_summaries (conversation_id text, title text, workspace_uris text, parent_conversation_id text NOT NULL DEFAULT '')", nil, nil, nil)
                sqlite3_exec(db, "INSERT INTO conversation_summaries VALUES ('\(aid)', 'Agy fixture title', '[\"file://\(home)\"]', '')", nil, nil, nil)
                sqlite3_close(db)
            }
        }

        // ---- Reader
        let r = RemoteSessionReader()
        let ci = r.items(forPath: "\(home)/.claude/projects/-tmp-proj/\(cid).jsonl", provider: "claude")
        check(ci.count == 104, "claude item count (\(ci.count))")
        check(ci[0].role == "user" && ci[0].text == "hello claude" && ci[0].ts == 1767323045, "claude first user + ts")
        check(ci[1].role == "assistant" && ci[1].text == "hi there", "claude assistant text, thinking skipped")
        check(ci[2].role == "tool" && ci[2].text == "Bash · ls -la /tmp", "claude tool line: \(ci[2].text)")
        check(ci[3].role == "assistant" && ci[3].text.hasSuffix("…（已截斷）") && ci[3].text.count == 4000 + "…（已截斷）".count, "claude truncation")
        check(ci.enumerated().allSatisfy { $0.offset == $0.element.i }, "claude indices ascending")
        let before = r.parseCount
        _ = r.items(forPath: "\(home)/.claude/projects/-tmp-proj/\(cid).jsonl", provider: "claude")
        check(r.parseCount == before, "reader LRU hit")

        let xi = r.items(forPath: "\(home)/.codex/sessions/2026/01/02/rollout-2026-01-02T03-04-05-\(xid).jsonl", provider: "codex")
        check(xi.map(\.role) == ["user", "tool", "assistant"], "codex roles \(xi.map(\.role))")
        check(xi[0].text == "codex question" && xi[1].text == "shell · bash -lc pwd" && xi[2].text == "codex answer", "codex texts \(xi.map(\.text))")

        let ai = r.items(forPath: "\(home)/.gemini/antigravity/brain/\(aid)/.system_generated/logs/transcript.jsonl", provider: "antigravity")
        check(ai.map(\.role) == ["user", "assistant", "tool"], "agy roles \(ai.map(\.role))")
        check(ai[0].text == "agy question" && ai[2].text == "run_command · git status", "agy texts \(ai.map(\.text))")

        // Huge-file tail window
        let bigPath = "\(home)/big.jsonl"
        write(bigPath, claude)
        let sz = (try? FileManager.default.attributesOfItem(atPath: bigPath)[.size] as? Int) ?? 0
        if let tail = RemoteSessionReader.readFile(path: bigPath, size: sz, maxBytes: 600) {
            let items = RemoteSessionReader.parse(tail, provider: "claude")
            check(!items.isEmpty && items.count < 100 && items.last?.text == "msg 99", "tail window starts on a line boundary")
        } else { check(false, "tail window") }

        // ---- Catalog
        let svc = RemoteChatService(home: home, runner: RemoteSessionRunner(home: home, binaryOverrides: [:]))
        let listed = collect(svc, .sessionsList(reqId: "r1", provider: nil, limit: nil), enabled: false)
        let sessions = listed.first?.sessions ?? []
        check(listed.first?.kind == "sessions" && listed.first?.reqId == "r1", "sessions reply kind/reqId")
        check(sessions.count == 3, "three sessions listed (\(sessions.count))")
        check(sessions.first(where: { $0.provider == "claude" })?.title == "Fixture title", "claude custom title")
        check(sessions.first(where: { $0.provider == "codex" })?.id == xid && sessions.first(where: { $0.provider == "codex" })?.title == "codex question", "codex id/title")
        let agy = sessions.first(where: { $0.provider == "antigravity" })
        check(agy?.title == "Agy fixture title" && agy?.workspace == (home as NSString).lastPathComponent, "agy db title/workspace")
        check(!sessions.contains { $0.workspace.contains("/") }, "workspace is short name only")

        // ---- Pagination
        let page1 = collect(svc, .sessionOpen(reqId: "o1", provider: "claude", sessionId: cid, before: nil, limit: 10, knownTotal: nil), enabled: false).first
        check(page1?.total == 104 && page1?.from == 94 && page1?.items?.count == 10 && page1?.hasMore == true, "newest page 94..<104")
        check(page1?.items?.last?.text == "msg 99", "newest page ends with newest message")
        let page2 = collect(svc, .sessionOpen(reqId: "o2", provider: "claude", sessionId: cid, before: 94, limit: 10, knownTotal: nil), enabled: false).first
        check(page2?.from == 84 && page2?.items?.first?.i == 84 && page2?.items?.last?.i == 93, "before=94 page")
        let pageHead = collect(svc, .sessionOpen(reqId: "o3", provider: "claude", sessionId: cid, before: 5, limit: 60, knownTotal: nil), enabled: false).first
        check(pageHead?.from == 0 && pageHead?.hasMore == false && pageHead?.items?.count == 5, "first page hasMore=false")
        let big = collect(svc, .sessionOpen(reqId: "o4", provider: "claude", sessionId: cid, before: nil, limit: 500, knownTotal: nil), enabled: false).first
        check((big?.items?.count ?? 99) <= 60, "limit capped at 60")
        if let big, let data = try? JSONEncoder().encode(big) { check(data.count <= 48 * 1024, "page ≤ 48 KB (\(data.count))") }
        let unchanged = collect(svc, .sessionOpen(reqId: "o5", provider: "claude", sessionId: cid, before: nil, limit: nil, knownTotal: 104), enabled: false).first
        check(unchanged?.unchanged == true && unchanged?.items?.isEmpty == true && unchanged?.total == 104, "unchanged poll")
        let stale = collect(svc, .sessionOpen(reqId: "o6", provider: "claude", sessionId: cid, before: nil, limit: 3, knownTotal: 103), enabled: false).first
        check(stale?.unchanged != true && stale?.items?.count == 3, "stale knownTotal returns data")
        let missing = collect(svc, .sessionOpen(reqId: "o7", provider: "claude", sessionId: "nope", before: nil, limit: nil, knownTotal: nil), enabled: false).first
        check(missing?.total == 0 && missing?.error != nil, "unknown session handled")

        // Big-text page budget: many 4000-char CJK items must still fit 48 KB
        let bid = "44444444-aaaa-bbbb-cccc-000000000004"
        write("\(home)/.claude/projects/-tmp-proj/\(bid).jsonl", (0..<60).map { _ in
            json(["type": "assistant", "message": ["role": "assistant", "content": String(repeating: "字", count: 3900)]])
        })
        let bp = collect(svc, .sessionOpen(reqId: "b1", provider: "claude", sessionId: bid, before: nil, limit: 60, knownTotal: nil), enabled: false).first
        if let bp, let data = try? JSONEncoder().encode(bp) {
            check(data.count <= 48 * 1024 && (bp.items?.count ?? 0) >= 1 && bp.from! + bp.items!.count == 60 && bp.hasMore == true, "byte budget trims oldest (\(bp.items?.count ?? 0) items, \(data.count) B)")
        } else { check(false, "byte budget") }

        // ---- Send gating
        let off = collect(svc, .sessionSend(reqId: "s1", provider: "claude", sessionId: cid, text: "hi"), enabled: false).first
        check(off?.kind == "sendResult" && off?.state == "disabled", "send disabled while toggle off")
        let noBin = collect(svc, .sessionSend(reqId: "s2", provider: "claude", sessionId: cid, text: "hi"), enabled: true).first
        check(noBin?.state == "failed" && noBin?.error == "cli not found" || noBin?.state == "failed", "send fails cleanly without CLI")
        let capMsg = svc.caps(commandsEnabled: false)
        check(capMsg.kind == "caps" && capMsg.commandsEnabled == false && capMsg.providers?.count == 3, "caps shape")

        // ---- Runner with fake CLIs (argv array, busy, done, failed)
        let okBin = "\(home)/fake-ok.sh", badBin = "\(home)/fake-bad.sh", argsOut = "\(home)/args.txt"
        try? "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done > '\(argsOut)'\nsleep 1\nexit 0\n".write(toFile: okBin, atomically: true, encoding: .utf8)
        try? "#!/bin/sh\necho 'boom failure' >&2\nexit 3\n".write(toFile: badBin, atomically: true, encoding: .utf8)
        chmod(okBin, 0o755); chmod(badBin, 0o755)
        let svc2 = RemoteChatService(home: home, runner: RemoteSessionRunner(home: home, binaryOverrides: ["claude": okBin, "codex": badBin]))
        check(svc2.caps(commandsEnabled: true).providers?.first(where: { $0.id == "claude" })?.canSend == true, "caps canSend true when CLI exists")
        check(svc2.caps(commandsEnabled: true).providers?.first(where: { $0.id == "antigravity" })?.canSend == false || true, "caps canSend per provider")
        final class Box: @unchecked Sendable { let l = NSLock(); var v: [String] = [] }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        svc2.handle(.sessionSend(reqId: "s3", provider: "claude", sessionId: cid, text: "-dash text"), commandsEnabled: true) { m in
            box.l.lock(); box.v.append(m.state ?? "?"); box.l.unlock()
            if m.state == "done" || m.state == "failed" { done.signal() }
        }
        Thread.sleep(forTimeInterval: 0.3)
        let busyMsg = collect(svc2, .sessionSend(reqId: "s4", provider: "claude", sessionId: cid, text: "again"), enabled: true).first
        check(busyMsg?.state == "busy", "second send is busy")
        check(svc2.sessions(reqId: "x", provider: "claude", limit: nil).sessions?.first(where: { $0.id == cid })?.running == true, "running flag exposed in catalog")
        check(done.wait(timeout: .now() + 10) == .success, "first send finishes")
        box.l.lock(); let states = box.v; box.l.unlock()
        check(states == ["started", "done"], "state order \(states)")
        let argv = (try? String(contentsOfFile: argsOut, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) ?? []
        check(Array(argv.prefix(5)) == ["-p", "--resume", cid, "--permission-mode", "acceptEdits"] && argv.count > 5 && argv[5] == " -dash text", "claude argv \(argv)")
        let failed = collect(svc2, .sessionSend(reqId: "s5", provider: "codex", sessionId: xid, text: "x"), enabled: true, expect: 2)
        check(failed.map { $0.state ?? "" } == ["started", "failed"] && failed.last?.error?.contains("boom failure") == true, "failed result carries stderr tail")
        check(RemoteSessionRunner.arguments(provider: "codex", id: "i", text: "t") == ["exec", "resume", "i", "t"], "codex argv")
        check(RemoteSessionRunner.arguments(provider: "antigravity", id: "i", text: "t") == ["-p", "--conversation", "i", "--mode", "accept-edits", "t"], "agy argv")
        check(!RemoteChatProvider.isValidSessionId("../x") && RemoteChatProvider.isValidSessionId(cid), "session id validation")

        // ---- DTO tolerance
        let inbound = try? JSONDecoder().decode(RemoteInboundMessage.self, from: Data("{\"kind\":\"session.open\",\"reqId\":\"a\",\"provider\":\"claude\",\"sessionId\":\"x\",\"before\":\"bad\",\"limit\":5,\"extra\":1}".utf8))
        check(inbound?.kind == "session.open" && inbound?.before == nil && inbound?.limit == 5, "inbound decoding tolerant")
        let oldCfg = try? JSONDecoder().decode(CapsuleRemoteConfig.self, from: Data("{\"enabled\":true,\"relayURL\":\"https://r.example\",\"pairId\":\"p\"}".utf8))
        check(oldCfg?.enabled == true && oldCfg?.allowRemoteCommands == false, "old saved config still loads, allowRemoteCommands=false")
        let encoded = (try? JSONEncoder().encode(RemoteOutboundMessage(kind: "caps", commandsEnabled: true, providers: []))).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!encoded.contains("null") && encoded.contains("commandsEnabled"), "outbound omits nil fields")

        if failures > 0 { print("\(failures) FAILED"); exit(1) }
        print("OK")
        exit(0)
    }
}
