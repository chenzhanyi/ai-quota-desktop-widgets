import Foundation
import SQLite3

enum CodexCompletion {
    static func isMainThread(_ fields: Packet) -> Bool {
        if let source = fields["thread_source"] as? String, source != "user" { return false }
        if let parent = fields["parent_thread_id"] as? String, !parent.isEmpty { return false }
        let source = fields["source"]
        return source as? String != "subagent" && (source as? Packet)?["subagent"] == nil
    }

    static func isRootTurn(_ fields: Packet, turn: String) -> Bool {
        isMainThread(fields) && (fields["root_turn_id"] == nil || fields["root_turn_id"] as? String == turn)
    }

    // Older clients omit the reply. An explicitly empty reply is not a success.
    static func hasReply(_ value: Any?) -> Bool {
        guard let message = value else { return true }
        return (message as? String)?.trimmed.isEmpty == false
    }
}

enum HistoryRecord: Encodable {
    case done(String)
    case ask(String,[Question])
    // A trusted event type can signal attention without exposing tool arguments.
    case attention(String)
    case resolved(String)
    case codexReply(String,String)
    case codexChildEnd
    case clear

    static func parse(_ data: Data, provider: Service) -> [HistoryRecord] {
        guard let row = (try? JSONSerialization.jsonObject(with:data)) as? Packet,
              let kind = row["type"] as? String else { return [] }
        func question(_ call: Packet, _ field: String, _ format: Questionnaire.Format) -> [HistoryRecord] {
            guard let original = call[field] as? String else { return [] }
            let key = format == .codex ? "sync-"+original : original
            guard let arguments = call["arguments"] as? String,
                  let payload = (try? JSONSerialization.jsonObject(with:Data(arguments.utf8))) as? Packet,
                  let questions = try? Questionnaire.parse(payload["questions"],as:format) else { return [.attention(key)] }
            return [.ask(key,questions)]
        }
        switch provider {
        case .codex:
            guard let p = row["payload"] as? Packet, let type = p["type"] as? String else { return [] }
            if kind == "event_msg", type == "task_complete" || type == "turn_aborted" {
                let turn = p["turn_id"] as? String
                if let turn, !CodexCompletion.isRootTurn(p,turn:turn) { return [.codexChildEnd] }
                if type == "turn_aborted" { return [.clear] }
                guard let turn else { return [] }
                guard CodexCompletion.hasReply(p["last_agent_message"]),
                      p["error"] == nil || p["error"] is NSNull || p["error"] as? Bool == false
                else { return [.clear] }
                return [.done(turn)]
            }
            guard kind == "response_item" else { return [] }
            if type == "function_call", let name = p["name"] as? String {
                switch name {
                case "request_user_input_async", "functions.request_user_input_async": return question(p,"call_id",.desktop)
                case "request_user_input", "functions.request_user_input": return question(p,"call_id",.codex)
                default: break
                }
            }
            // An async tool returns immediately. Only a matching user reply closes that form.
            if type == "function_call_output", let id = p["call_id"] as? String { return [.resolved("sync-"+id)] }
            guard type == "message", p["role"] as? String == "user" else { return [] }
            let start = "<send_user_message_question_reply>", end = "</send_user_message_question_reply>"
            var results = [HistoryRecord]()
            for part in p["content"] as? [Packet] ?? [] {
                guard let body = (part["text"] as? String)?.trimmed, body.hasPrefix(start), body.hasSuffix(end) else { continue }
                let bytes = Data(body.dropFirst(start.count).dropLast(end.count).utf8)
                guard let fields = (try? JSONSerialization.jsonObject(with:bytes)) as? [Packet] else { continue }
                var groups = [String:[(index:Int,pair:[String])]]()
                for field in fields {
                    guard let raw = field["questionItemId"] as? String,
                          let ids = (try? JSONSerialization.jsonObject(with:Data(raw.utf8))) as? [Any],
                          ids.count == 3, ids[0] as? String == "request_user_input_async",
                          let id = ids[1] as? String else { continue }
                    guard let index = Wire.integer(ids[2]), (0..<12).contains(index),
                          let title = field["question"] as? String, let answer = field["answer"] as? String
                    else { results.append(.resolved(id)); continue }
                    groups[id,default:[]].append((index,[title,answer]))
                }
                for (id,rows) in groups {
                    let ordered = rows.sorted { $0.index < $1.index }
                    guard ordered.map(\.index) == Array(ordered.indices),
                          let data = try? Wire.json(ordered.map(\.pair)) else { results.append(.resolved(id)); continue }
                    results.append(.codexReply(id,Wire.sha(data)))
                }
            }
            return results
        case .deepseek:
            guard let p = row["data"] as? Packet else { return [] }
            if kind == "turn/end" {
                guard (p["reason"] as? Packet)?["kind"] as? String == "completed" else { return [.clear] }
                if let turn = Wire.integer(p["turn"]) { return [.done(String(turn))] }
                if let turn = p["turn"] as? String { return [.done(turn)] }
            }
            if kind == "approval/asked", let id = p["id"] as? String, p["toolName"] is String {
                return [.attention("approval-"+id)]
            }
            if kind == "approval/decided", let id = p["id"] as? String,
               let outcome = p["outcome"] as? String, ["allowed-once","rejected","cancelled","unavailable"].contains(outcome) {
                return [.resolved("approval-"+id)]
            }
            if kind == "tool/call", p["name"] as? String == "ask_user_question" {
                return question(p,"callId",.deepseek)
            }
            if kind == "tool/result", let key = (p["message"] as? Packet)?["toolCallId"] as? String {
                return [.resolved(key)]
            }
        case .claude:
            guard row["isSidechain"] as? Bool != true, row["isApiErrorMessage"] as? Bool != true,
                  let message = row["message"] as? Packet else { return [] }
            var results = [HistoryRecord]()
            if kind == "assistant", message["stop_reason"] as? String == "end_turn", let id = message["id"] as? String {
                results.append(.done(id))
            }
            for item in message["content"] as? [Packet] ?? [] {
                if kind == "assistant", item["type"] as? String == "tool_use", item["name"] as? String == "AskUserQuestion",
                   let key = item["id"] as? String {
                    let input = item["input"] as? Packet
                    if let qs = try? Questionnaire.parse(input?["questions"],as:.claude) { results.append(.ask(key,qs)) }
                    else { results.append(.attention(key)) }
                }
                if kind == "user", item["type"] as? String == "tool_result", let key = item["tool_use_id"] as? String {
                    results.append(.resolved(key))
                }
            }
            return results
        case .antigravity, .grok: break
        }
        return []
    }
}

enum Trajectory {
    // The client file is never passed to SQLite. Even temporary WAL/SHM files belong to our copy.
    static func tail(_ path: String, session: String, cli: Bool = false) throws -> HistoryRecord? {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("aq-snapshot-"+Wire.id())
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        let copy = folder.appendingPathComponent("events.db").path
        for ext in ["","-wal"] {
            var s = stat()
            if lstat(path+ext,&s) != 0, ext != "", errno == ENOENT { continue }
            guard s.st_mode & S_IFMT == S_IFREG, s.st_size <= 256<<20 else { throw Wire.Failure.invalid }
            try fm.copyItem(atPath:path+ext,toPath:copy+ext)
            guard lstat(copy+ext,&s) == 0, s.st_mode & S_IFMT == S_IFREG else { throw Wire.Failure.invalid }
        }
        // macOS may spell its temporary directory via /var. SQLite NOFOLLOW
        // rejects even a system symlink in a parent of the private copy.
        guard let canonical = realpath(folder.path,nil) else { throw Wire.Failure.unavailable }
        defer { free(canonical) }
        let local = String(cString:canonical) + "/events.db"
        // agy removes the WAL on exit. Open that checkpointed snapshot as immutable
        // so read-only SQLite never tries to recreate the missing journal.
        let checkpointed = cli && !fm.fileExists(atPath:local+"-wal")
        let location = checkpointed ? URL(fileURLWithPath:local).absoluteString + "?immutable=1" : local
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW | (checkpointed ? SQLITE_OPEN_URI : 0)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(location,&db,flags,nil) == SQLITE_OK,
              sqlite3_exec(db,"PRAGMA query_only=ON; PRAGMA trusted_schema=OFF",nil,nil,nil) == SQLITE_OK else {
            throw Wire.Failure.invalid
        }
        sqlite3_busy_timeout(db,200)
        sqlite3_limit(db,SQLITE_LIMIT_LENGTH,4<<20)
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let match = "SELECT count(*) FROM trajectory_meta WHERE cascade_id=?1 OR trajectory_id=?1"
        guard sqlite3_prepare_v2(db,match,-1,&stmt,nil) == SQLITE_OK,
              sqlite3_bind_text(stmt,1,session,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_int(stmt,0) == 1 else { throw Wire.Failure.invalid }
        sqlite3_finalize(stmt)
        stmt = nil
        // agy can append several PLANNER_RESPONSE steps per USER_INPUT. Key completion
        // by the input and inspect only the actual tail, never a previous successful step.
        let sql = cli ? """
            SELECT (SELECT max(idx) FROM steps WHERE step_type=14 AND status=3)
            FROM steps WHERE idx=(SELECT max(idx) FROM steps) AND step_type=15 AND status=3
              AND NOT has_subtrajectory AND coalesce(length(error_details),0)=0
              AND NOT EXISTS (SELECT 1 FROM parent_references)
            """ : """
            SELECT idx,step_type,status,CASE WHEN step_type=132 AND status=9 THEN substr(step_payload,1,65536) END
            FROM steps ORDER BY idx DESC LIMIT 1
            """
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else { throw Wire.Failure.invalid }
        let status = sqlite3_step(stmt)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW else { throw Wire.Failure.invalid }
        if cli && sqlite3_column_type(stmt,0) != SQLITE_INTEGER { return nil }
        let id = String(sqlite3_column_int64(stmt,0))
        if cli { return .done(id) }
        switch (sqlite3_column_int(stmt,1),sqlite3_column_int(stmt,2)) {
        case (15,3): return .done(id)
        case (_,3): return .resolved(id)
        case (132,9):
            guard let ptr = sqlite3_column_blob(stmt,3) else { return .attention(id) }
            let payload = Data(bytes:ptr,count:Int(sqlite3_column_bytes(stmt,3)))
            if let form = extract(payload), let questions = try? Questionnaire.parse(form["questions"],as:.antigravity) {
                return .ask(id,questions)
            }
            return .attention(id)
        // WAITING also covers non-question operations. Do not infer permission or parse their payload.
        case (_,9): return .attention(id)
        default: return .clear
        }
    }

    // Only decode the first complete questions object embedded in the supported binary step.
    private static func extract(_ bytes: Data) -> Packet? {
        guard bytes.range(of:Data("ask_question".utf8)) != nil,
              let begin = bytes.range(of:Data(#"{"questions":"#.utf8))?.lowerBound else { return nil }
        var depth = 0, string = false, escaped = false
        for i in begin..<bytes.endIndex {
            if escaped { escaped = false; continue }
            if string && bytes[i] == 92 { escaped = true; continue }
            if bytes[i] == 34 { string.toggle(); continue }
            if string { continue }
            if bytes[i] == 123 { depth += 1 }
            if bytes[i] == 125 {
                depth -= 1
                if depth == 0 { return (try? JSONSerialization.jsonObject(with:bytes[begin...i])) as? Packet }
            }
        }
        return nil
    }
}
