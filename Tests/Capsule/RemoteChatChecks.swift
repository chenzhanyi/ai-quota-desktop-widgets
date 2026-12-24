import Foundation
import SQLite3

func consoleUnlocked() -> Bool { false }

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

    static func checkCodexQueue(home: String, id: String, binary: String, service: RemoteChatService) {
        let conflict = "Error: thread/resume: thread/resume failed: thread \(id) already has an active writer (code -32600)"
        let output = "\(home)/queue-arguments"
        let text = "--resume\n推送 '原文' $(echo unchanged)"
        let send = RemoteChatRequest.sessionSend(reqId: "queue", provider: "codex", sessionId: id, text: text)
        func stub(_ resume: [String], _ queue: [String] = ["exit 0"]) {
            write(binary, ["#!/bin/sh", "if [ \"$1\" = exec ]; then"] + resume + [
                "exit 1", "fi", "printf '%s\\n' \"$@\" >> '\(output)'"
            ] + queue)
            chmod(binary, 0o755)
        }
        let reject = "echo '\(conflict)' >&2"
        stub([reject])
        let accepted = collect(service, send, enabled: true, expect: 2)
        check(accepted.compactMap(\.state) == ["started", "done"] &&
              accepted.last?.queued == true && accepted.last?.error == nil &&
              accepted.allSatisfy { $0.sessionId == id && $0.reqId == "queue" },
              "busy Codex Desktop writer accepts one queued send on the same request")
        let args = "queue\n--thread\n\(id)\n--message=\(text)\n"
        func recorded() -> String? { try? String(contentsOfFile: output, encoding: .utf8) }
        check(recorded() == args, "queue preserves literal text and the exact UUID without resuming again")

        stub([reject], ["echo 'Error: private queue output' >&2", "exit 1"])
        let failed = collect(service, send, enabled: true, expect: 2)
        check(failed.last?.state == "failed" && failed.last?.queued == nil &&
              failed.last?.error?.contains("排隊") == true && failed.last?.error?.contains("private") == false &&
              recorded() == args + args, "failed queue is never repeated or reported as completion")
        for lines in [
            ["echo '{\"type\":\"turn.started\"}'", reject],
            [reject.replacingOccurrences(of: id, with: UUID().uuidString)],
            ["echo 'Error: thread/resume: thread/resume failed: thread \(id) not found' >&2"],
            [reject, "echo 'Error: connection lost' >&2"]
        ] {
            stub(lines)
            let result = collect(service, send, enabled: true, expect: 2)
            check(result.last?.state == "failed" && result.last?.error?.contains("thread/resume") == false &&
                  recorded() == args + args, "no queue for an ambiguous or unrelated failure")
        }
        stub([reject, "exec sleep 2"])
        let short = RemoteChatService(home: home, runner: RemoteSessionRunner(home: home, binaryOverrides: ["codex": binary], timeout: 0.15))
        let timedOut = collect(short, send, enabled: true, expect: 2)
        check(timedOut.last?.error?.contains("逾時") == true && recorded() == args + args,
              "a timed out resume never triggers queueing")
    }

    static func checkRelayAdmin(home: String) {
        typealias Admin = CapsuleRelayAdmin
        let base = "https://relay.example.invalid"
        let file = URL(fileURLWithPath: home).appendingPathComponent("relay-admin.json")
        let key = UUID().uuidString
        func save(_ url: String, _ mode: mode_t) {
            write(file.path, [json(["relayURL": url, "secret": key])])
            chmod(file.path, mode)
        }
        save(base, 0o644)
        check(Admin.load(file) == nil, "relay rejects world-readable administrator file")
        save("http://127.0.0.1:9000", 0o600)
        check(Admin.load(file) == nil, "no automatic secret over HTTP, even on loopback")
        save(base, 0o600)
        let link = file.deletingLastPathComponent().appendingPathComponent("link")
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let admin = Admin.load(file)
        check(admin?.relayURL == base && Admin.load(link) == nil, "relay loads a private regular file only")
        let field = "X-Relay-Secret"
        for endpoint in [Admin.Endpoint.pair, .password] {
            let req = Admin.request(endpoint, base: base, manual: "", admin: admin)
            check(req?.httpMethod == "POST" && req?.url?.absoluteString == base + endpoint.rawValue &&
                  req?.value(forHTTPHeaderField: field) == key &&
                  req?.value(forHTTPHeaderField: "Content-Type") == "application/json", "managed relay \(endpoint) request")
            let entered = UUID().uuidString
            check(Admin.request(endpoint, base: base, manual: entered, admin: admin)?.value(forHTTPHeaderField: field) == entered, "manual key wins for \(endpoint)")
            check([".other.invalid", ":8443", "/extra"].allSatisfy {
                Admin.request(endpoint, base: base + $0, manual: "", admin: admin)?.value(forHTTPHeaderField: field) == nil
            }, "managed key never crosses a relay boundary for \(endpoint)")
        }
        check(Admin.request(.password, base: base, manual: "", admin: nil) == nil &&
              Admin.request(.pair, base: base, manual: "", admin: nil) != nil, "only pairing permits an optional secret")
        check(Admin.normalize("http://127.0.0.1:9000", loopback: true) != nil &&
              Admin.normalize("http://127.0.0.1:9000") == nil &&
              ["http://127.0.0.1.other.invalid", "http://localhost@remote.invalid", "http://10.0.0.1", base + "?q=1", base + "#x"]
                .allSatisfy { Admin.normalize($0, loopback: true) == nil }, "non-TLS is limited to development loopback")
        let session = URLSession(configuration: .ephemeral)
        let target = URL(string: base + "/v1/web/password")!
        let task = session.dataTask(with: target)
        let redirect = HTTPURLResponse(url: target, statusCode: 307, httpVersion: nil, headerFields: nil)!
        CapsuleRelayNoRedirect().urlSession(session, task: task, willPerformHTTPRedirection: redirect,
            newRequest: URLRequest(url: URL(string: "https://other.invalid")!)) { req in
            check(req == nil, "relay refuses a redirect before transmitting a second request")
        }
        session.invalidateAndCancel()
        let unicode = String(repeating: "e\u{301}", count: 6)
        let limit = String(repeating: "🌲", count: 64)
        check(Admin.passwordError(unicode, confirmation: unicode) == nil &&
              Admin.passwordError(limit, confirmation: limit) == nil, "password counts Unicode scalars and permits 256 UTF-8 bytes")
        check([String(repeating: " ", count: 12), String(repeating: "林", count: 11), limit + "a"]
                .allSatisfy { Admin.passwordError($0, confirmation: $0) != nil } &&
              Admin.passwordError(limit, confirmation: unicode) != nil, "password rejects blank, short, oversized and mismatched values")
        let ok = Data(#"{"ok":true}"#.utf8)
        check(Admin.responseError(status: 200, data: ok) == nil &&
              Admin.responseError(status: 200, data: Data(#"{"ok":false}"#.utf8)) != nil &&
              [307, 400, 403, 503].allSatisfy { Admin.responseError(status: $0, data: ok) != nil }, "password update requires HTTP 200 and ok=true")
    }

    static func checkHarness(_ svc: RemoteChatService, home: String) {
        let id = "session-12345678-1234-1234-1234-123456789abc"
        let dir = "\(home)/.dsh/sessions/test"
        let header: [String: Any] = ["type":"session", "version":4, "id":id, "cwd":home, "isSeeded":false, "delegationDepth":0]
        let rows = [
            #"{"type":"turn/start","data":{"turn":1}}"#,
            #"{"type":"user/message","data":{"role":"user","source":{"kind":"runtime-context"},"content":[{"type":"text","text":"private cwd"}]}}"#,
            #"{"type":"user/message","time":1730000000123,"data":{"role":"user","source":{"kind":"user"},"content":[{"type":"text","text":"檢查分頁"}]}}"#,
            #"{"type":"assistant/message","data":{"turn":1,"message":{"role":"assistant","source":{"kind":"model"},"content":[{"type":"text","text":"intermediate"}]}}}"#,
            #"{"type":"tool/result","data":{"message":{"content":[{"type":"text","text":"private output"}]}}}"#,
            #"{"type":"assistant/message","data":{"turn":1,"usage":{"inputTokens":123},"stream":[{"text":"private stream"}],"message":{"role":"assistant","source":{"kind":"model","replayState":"private"},"content":[{"type":"reasoning","text":"hidden"},{"type":"text","text":"已確認"}]}}}"#,
            #"{"type":"turn/end","data":{"turn":1,"reason":{"kind":"completed"}}}"#,
            #"{"type":"turn/start","data":{"turn":2}}"#,
            #"{"type":"user/message","data":{"role":"user","source":{"kind":"subagent-settled"},"content":[{"type":"text","text":"not human"}]}}"#,
            #"{"type":"assistant/message","data":{"turn":2,"message":{"role":"assistant","source":{"kind":"model"},"content":[{"type":"text","text":"background"}]}}}"#,
            #"{"type":"turn/end","data":{"turn":2,"reason":{"kind":"completed"}}}"#,
        ]
        func frame(_ lines: [String]) -> Data {
            let body = Data((lines.joined(separator: "\n") + "\n").utf8)
            let n = body.count << 3 | 1
            return Data([0x28,0xb5,0x2f,0xfd,0,0x58,UInt8(n & 255),UInt8(n >> 8 & 255),UInt8(n >> 16)]) + body
        }
        let log = "\(dir)/\(id)/session.v4.jsonl"
        write(log, [json(header)])
        let compressed = frame([json(header)] + rows.prefix(3)) + frame(Array(rows.dropFirst(3)))
        try! compressed.write(to: URL(fileURLWithPath: log + ".zstd"))
        for (other, extra) in [("agent", ["id":"agent","parentSession":id]), ("seed", ["id":"seed","isSeeded":true]), ("wrong", [:])] as [(String, [String: Any])] {
            write("\(dir)/\(other)/session.v4.jsonl", [json(header.merging(extra) { _, new in new })] + rows)
            check(svc.catalog.find(provider: "deepseek", id: other) == nil, "DeepSeek rejects \(other) by direct lookup")
        }
        let list = svc.sessions(reqId: "ds", provider: "deepseek", limit: 1).sessions ?? []
        check(list.map(\.id) == [id] && list.first?.title == "檢查分頁", "DeepSeek lists top-level conversations from the first human prompt")
        let messages = svc.messages(reqId: "ds", provider: "deepseek", sessionId: id, before: nil, limit: nil, knownTotal: nil)
        check(messages.items?.map(\.text) == ["檢查分頁", "已確認"] && messages.items?.first?.ts == 1730000000,
              "DeepSeek reads consecutive Zstd frames and excludes tools, reasoning, environment and autonomous turns")
        let partial = frame([json(header)] + rows.prefix(6))
        try! partial.write(to: URL(fileURLWithPath: log + ".zstd"))
        check(svc.reader.items(forPath: log + ".zstd", provider: "deepseek").map(\.role) == ["user"], "DeepSeek waits for turn/end")
        check(RemoteSessionRunner.arguments(provider: "deepseek", id: id, text: "t") == nil && !svc.runner.canSend(provider: "deepseek"),
              "DeepSeek never falls back to a separate unauthenticated headless profile")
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
        let agyChild = UUID().uuidString.lowercased()
        write("\(home)/.gemini/antigravity/brain/\(aid)/.system_generated/logs/transcript.jsonl", [
            json(["type": "USER_INPUT", "created_at": ts, "content": "<USER_REQUEST>\nagy question\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nmeta\n</ADDITIONAL_METADATA>"]),
            json(["type": "PLANNER_RESPONSE", "created_at": ts, "content": "agy answer", "thinking": "t",
                  "tool_calls": [["name": "run_command", "args": ["CommandLine": "\"git status\""]]]]),
            json(["type": "GENERIC", "content": "tool output"]),
            json(["type": "SYSTEM_MESSAGE", "content": "sys"]),
        ])
        write("\(home)/.gemini/antigravity/brain/\(agyChild)/.system_generated/logs/transcript.jsonl", [
            json(["type": "USER_INPUT", "content": "not in the conversation list"])
        ])
        // Antigravity summary DB (synthetic).
        do {
            var db: OpaquePointer?
            let path = "\(home)/.gemini/antigravity/conversation_summaries.db"
            if sqlite3_open(path, &db) == SQLITE_OK, let db {
                sqlite3_exec(db, "CREATE TABLE conversation_summaries (conversation_id text, title text, workspace_uris text, parent_conversation_id text NOT NULL DEFAULT '')", nil, nil, nil)
                sqlite3_exec(db, "INSERT INTO conversation_summaries VALUES ('\(aid)', 'Agy fixture title', '[\"file://\(home)\"]', '')", nil, nil, nil)
                sqlite3_exec(db, "INSERT INTO conversation_summaries VALUES ('\(agyChild)', 'Child', '[]', '\(aid)')", nil, nil, nil)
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
        let exactSize = claude.suffix(2).reduce(0) { $0 + $1.utf8.count + 1 }
        let aligned = RemoteSessionReader.readFile(path: bigPath, size: sz, maxBytes: exactSize) ?? Data()
        check(RemoteSessionReader.parse(aligned, provider: "claude").map(\.text) == ["msg 98", "msg 99"], "exactly aligned tail keeps both whole lines")

        // ---- Catalog
        // Never let a missing-binary test launch a CLI installed on the developer's machine.
        let missingBins = Dictionary(uniqueKeysWithValues: RemoteChatProvider.all.map { ($0, "\(home)/missing-\($0)") })
        let svc = RemoteChatService(home: home, runner: RemoteSessionRunner(home: home, binaryOverrides: missingBins))
        let listed = collect(svc, .sessionsList(reqId: "r1", provider: nil, limit: nil), enabled: false)
        let sessions = listed.first?.sessions ?? []
        check(listed.first?.kind == "sessions" && listed.first?.reqId == "r1", "sessions reply kind/reqId")
        check(sessions.count == 3, "three sessions listed (\(sessions.count))")
        check(sessions.first(where: { $0.provider == "claude" })?.title == "Fixture title", "claude custom title")
        let copies = "\(home)/.claude/projects/-moved"
        let duplicate = "\(copies)/\(cid).jsonl"
        let other = "\(copies)/same-title.jsonl"
        write(duplicate, [json(["type":"custom-title","customTitle":"Old copy"])])
        write(other, [json(["type":"custom-title","customTitle":"Fixture title"])])
        try? FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-120)], ofItemAtPath:duplicate)
        try? FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-240)], ofItemAtPath:other)
        let unique = svc.catalog.list(provider:"claude",limit:2)
        check(unique.map(\.id) == [cid,"same-title"] && unique.allSatisfy { $0.title == "Fixture title" },
              "Claude deduplicates ID before limiting and retains distinct IDs with the same title")
        check(svc.catalog.find(provider:"claude",id:cid)?.path == unique.first?.path, "Claude list and lookup select the same file")
        try? FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:120)], ofItemAtPath:duplicate)
        check(svc.catalog.list(provider:"claude",limit:1).first?.path == duplicate && svc.catalog.find(provider:"claude",id:cid)?.path == duplicate,
              "Claude lookup follows the most recently updated project")
        try? FileManager.default.removeItem(atPath:copies)
        check(sessions.first(where: { $0.provider == "codex" })?.id == xid && sessions.first(where: { $0.provider == "codex" })?.title == "codex question", "codex id/title")
        let agy = sessions.first(where: { $0.provider == "antigravity" })
        check(agy?.title == "Agy fixture title" && agy?.workspace == (home as NSString).lastPathComponent, "agy db title/workspace")
        check(svc.catalog.find(provider: "antigravity", id: agyChild) == nil, "direct lookup excludes Antigravity child sessions")
        check(!sessions.contains { $0.workspace.contains("/") }, "workspace is short name only")
        let cli = "agy-cli"
        for id in [cli, aid] {
            write("\(home)/.gemini/antigravity-cli/brain/\(id)/.system_generated/logs/transcript.jsonl", [
                json(["type":"USER_INPUT", "content":"CLI question"]), json(["type":"PLANNER_RESPONSE", "content":"CLI reply"])
            ])
        }
        write("\(home)/.gemini/antigravity/brain/desktop/.system_generated/logs/transcript.jsonl",
              [json(["type":"USER_INPUT","content":"Desktop only"])])
        check(svc.catalog.find(provider: "antigravity", id: "desktop")?.readOnly == true, "separate desktop store is read-only")
        let combined = svc.catalog.list(provider: "antigravity")
        check(Set(combined.map(\.id)) == [cli, aid, "desktop"] && combined.count == 3, "merge the agy CLI and desktop stores once per ID")
        check(svc.catalog.find(provider: "antigravity", id: aid)?.title == "CLI question", "agy CLI takes precedence for shared IDs")
        check(svc.messages(reqId: "agy", provider: "antigravity", sessionId: cli, before: nil, limit: nil, knownTotal: nil).items?.last?.text == "CLI reply", "open a CLI-only agy transcript")
        checkRelayAdmin(home: home)
        checkHarness(svc, home: home)

        let codexDir = "\(home)/.codex/sessions/2026/01/02"
        let question = json(["type": "response_item", "payload": ["type": "message", "role": "user", "content": [
            ["type": "input_text", "text": "<environment_context>internal</environment_context>"],
            ["type": "input_text", "text": "保留使用者文字"],
        ]]])
        let parts = RemoteSessionReader.parse(Data(question.utf8), provider: "codex")
        check(parts.map(\.text) == ["保留使用者文字"], "codex strips context without dropping a question in the same message")
        let nested: [[String: Any]] = [
            ["thread_source": "guardian_review"], ["thread_source": "subagent"],
            ["source": ["subagent": ["thread_spawn": ["depth": 1]]]], ["parent_thread_id": xid],
        ]
        var hidden: [String] = []
        for (i, fields) in nested.enumerated() {
            let id = UUID().uuidString.lowercased()
            let path = "\(codexDir)/rollout-child-\(id).jsonl"
            let header = fields.merging(["id": id]) { _, new in new }
            write(path, [json(["type": "session_meta", "payload": header]),
                         json(["type": "session_meta", "payload": ["id": xid, "thread_source": "user"]]), question])
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(Double(i + 10))], ofItemAtPath: path)
            hidden.append(id)
        }
        check(svc.catalog.list(provider: "codex", limit: 1).map(\.id) == [xid], "child rollouts and inherited headers do not fill the session limit")
        check(hidden.allSatisfy { svc.catalog.find(provider: "codex", id: $0) == nil }, "direct lookup also excludes internal Codex threads")
        check(svc.catalog.find(provider: "codex", id: "000000000002") == nil, "partial ID cannot select a Codex session")
        let index = "\(home)/.codex/session_index.jsonl"
        write(index, [json(["id": xid, "thread_name": "Older name"]), "broken", json(["id": xid, "thread_name": "對話標題"])])
        check(svc.catalog.list(provider: "codex").map(\.title) == ["對話標題"] &&
              svc.catalog.find(provider: "codex", id: xid)?.title == "對話標題", "catalog and thread prefer the latest Codex sidebar title")
        write(index, [json(["id": xid, "thread_name": "New chat"])])
        check(svc.catalog.find(provider: "codex", id: xid)?.title == "codex question", "renamed placeholder falls back to first user text")
        let rotated = UUID().uuidString.lowercased()
        let file = "\(codexDir)/rollout-test-\(rotated).jsonl"
        let bigHeader = json(["type": "session_meta", "payload": ["id": rotated, "thread_source": "user",
                             "padding": String(repeating: "x", count: RemoteChatLimits.headBytes)]])
        write(file, [bigHeader, question])
        check(svc.catalog.find(provider: "codex", id: rotated)?.title == "保留使用者文字", "long Codex header yields a usable conversation")
        write(file, [json(["type": "session_meta", "payload": ["id": rotated, "thread_source": "guardian_review"]]), question])
        check(svc.catalog.find(provider: "codex", id: rotated) == nil, "cached path is rechecked on file replacement")
        let symlink = UUID().uuidString.lowercased()
        let outside = "\(home)/unrelated.jsonl"
        write(outside, [json(["type": "session_meta", "payload": ["id": symlink]]), question])
        try? FileManager.default.createSymbolicLink(atPath: "\(codexDir)/rollout-test-\(symlink).jsonl", withDestinationPath: outside)
        check(svc.catalog.find(provider: "codex", id: symlink) == nil && svc.catalog.list(provider: "codex").map(\.id) == [xid],
              "symbolic links cannot add conversations")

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
        let emoji = "👨‍👩‍👧‍👦"
        write("\(home)/.claude/projects/-tmp-proj/\(bid).jsonl", [
            json(["type": "user", "message": ["role": "user", "content": "上一頁"]]),
            json(["type": "assistant", "message": ["role": "assistant", "content": String(repeating: emoji, count: 3900)]])
        ])
        let unicode = svc.messages(reqId: "emoji", provider: "claude", sessionId: bid, before: nil, limit: 1, knownTotal: nil)
        let bytes = (try? JSONEncoder().encode(unicode).count) ?? Int.max
        check(bytes <= RemoteChatLimits.maxPageBytes && unicode.from == 1 && unicode.items?.last?.text.hasSuffix(RemoteChatLimits.truncationMarker) == true,
              "multi-scalar graphemes in a single item still fit the wire budget")
        let older = svc.messages(reqId: "prev", provider: "claude", sessionId: bid, before: unicode.from, limit: 10, knownTotal: nil)
        check(older.items?.map(\.text) == ["上一頁"] && older.hasMore == false, "older page keeps the item before a byte-limited page")

        // ---- Send gating
        let off = collect(svc, .sessionSend(reqId: "s1", provider: "claude", sessionId: cid, text: "hi"), enabled: false).first
        check(off?.kind == "sendResult" && off?.state == "disabled", "send disabled while toggle off")
        let noBin = collect(svc, .sessionSend(reqId: "s2", provider: "claude", sessionId: cid, text: "hi"), enabled: true).first
        check(noBin?.state == "failed" && noBin?.error == "cli not found", "send fails cleanly without CLI")
        let capMsg = svc.caps(commandsEnabled: false)
        check(capMsg.kind == "caps" && capMsg.commandsEnabled == false && capMsg.providers?.map(\.id) == RemoteChatProvider.all, "caps shape")

        // ---- Runner with fake CLIs (argv array, busy, done, failed)
        let okBin = "\(home)/fake-ok.sh", badBin = "\(home)/fake-bad.sh", argsOut = "\(home)/args.txt"
        try? "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done > '\(argsOut)'\nsleep 1\nexit 0\n".write(toFile: okBin, atomically: true, encoding: .utf8)
        try? "#!/bin/sh\necho 'boom failure' >&2\nexit 3\n".write(toFile: badBin, atomically: true, encoding: .utf8)
        chmod(okBin, 0o755); chmod(badBin, 0o755)
        let apps = "\(home)/Applications"
        let nestedCLI = "\(apps)/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        let standaloneCLI = "\(apps)/Codex.app/Contents/Resources/codex"
        write(nestedCLI, ["#!/bin/sh", "exit 0"])
        chmod(nestedCLI, 0o755)
        check(RemoteSessionRunner.bundledCodex(in: [apps]) == nestedCLI, "discovers the ChatGPT bundled Codex CLI")
        chmod(nestedCLI, 0o644)
        write(standaloneCLI, ["#!/bin/sh", "exit 0"])
        chmod(standaloneCLI, 0o755)
        check(RemoteSessionRunner.bundledCodex(in: [apps]) == standaloneCLI, "standalone Codex remains supported")
        let bins = missingBins.merging(["claude": okBin, "codex": badBin]) { _, new in new }
        let message = String(repeating: "a", count: 19) + "🚀" + String(repeating: "中😀", count: 300)
        let chunks = HarnessChat.unicodeChunks(message)
        check(chunks.allSatisfy { $0.count <= 20 } && chunks.map { String(decoding: $0, as: UTF16.self) }.joined() == message,
              "Harness chunks preserve surrogate pairs")
        let isolated = RemoteSessionRunner(home: home, binaryOverrides: ["claude": okBin, "codex": home])
        check(isolated.binaryPath(for: "codex") == nil, "CLI cannot be a directory")
        for cwd in ["", ".", home + "/deleted"] {
            let result = isolated.start(provider: "claude", id: cid, cwd: cwd, text: "test") { _ in }
            if case .missingWorkspace = result { check(true, "missing workspace refused") }
            else { check(false, "unavailable workspace must not fall back to home") }
        }
        let svc2 = RemoteChatService(home: home, runner: RemoteSessionRunner(home: home, binaryOverrides: bins))
        check(svc2.caps(commandsEnabled: true).providers?.first(where: { $0.id == "claude" })?.canSend == true, "caps canSend true when CLI exists")
        check(svc2.caps(commandsEnabled: true).providers?.first(where: { $0.id == "antigravity" })?.canSend == false, "caps canSend per provider")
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
        check(RemoteSessionRunner.arguments(provider: "codex", id: "i", text: "t") == ["exec", "resume", "--json", "i", "t"], "codex argv")
        let warning = "2026-12-15T07:21:47Z WARN codex__skills::interface: ignoring interface.icon_small: icon path"
        func failure(_ log: String, _ events: String = "") -> String {
            RemoteSessionRunner.failure(provider:"codex",status:3,stderr:log,json:events)
        }
        check(failure(String(repeating:warning+"\n",count:100)+"ERROR: workspace unavailable\n"+warning) == "ERROR: workspace unavailable",
              "ignore skill warnings before and after the actual failure")
        check(failure(warning).contains("結束碼 3") && !failure(warning).contains("WARN"), "no raw warning on failed exit")
        check(!failure("error: Authorization: Bearer private").contains("private"), "do not forward credentials")
        let stdout = json(["type":"item.completed","item":["text":"private"]])
        check(!failure(warning, stdout).contains("private"), "never show ordinary Codex output as an error")
        let turnError = json(["type":"turn.failed","error":["message":"test turn failed"]])
        write(badBin, ["#!/bin/sh", "echo '\(warning)' >&2", "echo '\(stdout)'", "echo '\(turnError)'", "exit 3"])
        chmod(badBin, 0o755)
        let structured = collect(svc2, .sessionSend(reqId:"s6",provider:"codex",sessionId:xid,text:"x"), enabled:true,expect:2)
        check(structured.last?.error == "test turn failed", "real CLI pipes prioritize structured errors over icon warnings")
        write(badBin, ["#!/bin/sh", "echo '\(warning)' >&2", "exit 0"])
        chmod(badBin, 0o755)
        let warned = collect(svc2, .sessionSend(reqId:"s7",provider:"codex",sessionId:xid,text:"x"), enabled:true,expect:2)
        check(warned.last?.state == "done" && warned.last?.error == nil, "a successful command can emit warnings")
        checkCodexQueue(home: home, id: xid, binary: badBin, service: svc2)
        check(RemoteSessionRunner.arguments(provider: "antigravity", id: "i", text: "t") == ["--conversation", "i", "--mode", "accept-edits", "-p", "t"], "agy argv")
        check(!RemoteChatProvider.isValidSessionId("../x") && !RemoteChatProvider.isValidSessionId("-flag") &&
              RemoteChatProvider.isValidSessionId(cid), "session id validation")

        // ---- DTO tolerance
        let inbound = try? JSONDecoder().decode(RemoteInboundMessage.self, from: Data("{\"kind\":\"session.open\",\"reqId\":\"a\",\"provider\":\"claude\",\"sessionId\":\"x\",\"before\":\"bad\",\"limit\":5,\"extra\":1}".utf8))
        check(inbound?.kind == "session.open" && inbound?.before == nil && inbound?.limit == 5, "inbound decoding tolerant")
        let oldCfg = try? JSONDecoder().decode(CapsuleRemoteConfig.self, from: Data("{\"enabled\":true,\"relayURL\":\"https://r.example\",\"pairId\":\"p\"}".utf8))
        check(oldCfg?.enabled == true && oldCfg?.allowRemoteCommands == false, "old saved config still loads, allowRemoteCommands=false")
        let oldLock = try? JSONDecoder().decode(CapsuleRemoteConfig.self, from: Data(#"{"allowLockedReplies":true}"#.utf8))
        check(oldLock?.allowLockedReplies == true && oldLock?.allowLockedNativeForms == false,
              "existing Hook permission never enables native locked submissions")
        let encoded = (try? JSONEncoder().encode(RemoteOutboundMessage(kind: "caps", commandsEnabled: true, providers: []))).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!encoded.contains("null") && encoded.contains("commandsEnabled"), "outbound omits nil fields")

        if failures > 0 { print("\(failures) FAILED"); exit(1) }
        print("OK")
        exit(0)
    }
}
