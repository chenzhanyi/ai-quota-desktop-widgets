import Foundation
import SQLite3

// Mac side of the phone chat feature (Remote/PROTOCOL-chat.md):
//  * RemoteSessionCatalog – lists recent local AI sessions (head-only reads)
//  * RemoteSessionReader  – parses one transcript into RemoteChatItem[] (LRU cached)
//  * RemoteSessionRunner  – runs `session.send` through the provider CLI (argv array, no shell)
//  * RemoteChatService    – glue: turns RemoteChatRequest into reply messages (background queue)

enum RemoteChatLimits {
    static let maxItemChars = 4000
    static let maxPageBytes = 48 * 1024
    static let maxPageItems = 60
    static let defaultPageItems = 30
    static let maxFileBytes = 80 * 1024 * 1024
    static let headBytes = 256 * 1024
    static let defaultSessionsPerProvider = 30
    static let truncationMarker = "…（已截斷）"
    static let maxSendChars = 4000
    static let sendTimeout: TimeInterval = 600
}

enum RemoteChatProvider {
    static let all = ["antigravity", "claude", "codex", "deepseek"]
    static func title(_ id: String) -> String {
        switch id {
        case "antigravity": return "Antigravity"
        case "claude": return "Claude Code"
        case "codex": return "Codex"
        case "deepseek": return "DeepSeek"
        default: return id
        }
    }
    static func isValidSessionId(_ id: String) -> Bool {
        guard (1...128).contains(id.utf8.count) else { return false }
        return id.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 }
    }
}

struct RemoteSessionInfo: Sendable, Equatable {
    let provider: String
    let id: String
    var title: String
    /// Short display name (last path component).
    var workspace: String
    /// Full working directory (never sent to the phone).
    var cwd: String
    let path: String
    let updatedAt: Int
}

// MARK: - Text helpers

enum RemoteChatText {
    static func truncate(_ s: String, max: Int = RemoteChatLimits.maxItemChars) -> String {
        guard let idx = s.index(s.startIndex, offsetBy: max, limitedBy: s.endIndex), idx != s.endIndex else { return s }
        return String(s[s.startIndex..<idx]) + RemoteChatLimits.truncationMarker
    }

    static func oneLine(_ s: String, max: Int = 120) -> String {
        var out = ""
        var lastSpace = false
        for ch in s.prefix(max * 3) {
            if ch.isWhitespace || ch.isNewline {
                if !lastSpace && !out.isEmpty { out.append(" ") }
                lastSpace = true
            } else {
                out.append(ch)
                lastSpace = false
            }
        }
        out = out.trimmingCharacters(in: .whitespaces)
        if out.count > max { out = String(out.prefix(max)) + "…" }
        return out
    }

    /// Removes `<tag>…</tag>` blocks (an unclosed opening tag drops the rest).
    static func stripBlocks(_ text: String, tags: [String]) -> String {
        var s = text
        for tag in tags {
            let open = "<\(tag)>", close = "</\(tag)>"
            while let o = s.range(of: open) {
                if let c = s.range(of: close, range: o.upperBound..<s.endIndex) {
                    s.removeSubrange(o.lowerBound..<c.upperBound)
                } else {
                    s.removeSubrange(o.lowerBound..<s.endIndex)
                }
            }
        }
        return s
    }

    /// Returns the text between `<tag>` and `</tag>` if present.
    static func between(_ text: String, tag: String) -> String? {
        guard let o = text.range(of: "<\(tag)>"),
              let c = text.range(of: "</\(tag)>", range: o.upperBound..<text.endIndex) else { return nil }
        return String(text[o.upperBound..<c.lowerBound])
    }

    /// User text → cleaned text, or nil when it is injected context (system reminders, command wrappers, AGENTS, …).
    static func cleanUser(_ raw: String) -> String? {
        var s = stripBlocks(raw, tags: ["system-reminder"])
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if s.hasPrefix("# AGENTS") || s.hasPrefix("Caveat: The messages below") || s.hasPrefix("[Request interrupted") { return nil }
        if s.hasPrefix("<") {
            var tag = ""
            for ch in s.dropFirst() {
                if ch == ">" || ch == " " || ch == "\n" || ch == "/" { break }
                tag.append(ch)
                if tag.count > 48 { break }
            }
            let tagLike = !tag.isEmpty && tag.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ":" }
            if tagLike {
                let marker = tag.contains("-") || tag.contains("_") || ["INSTRUCTIONS", "permissions"].contains(tag)
                if marker && (s.contains("</\(tag)>") || s.hasPrefix("<\(tag)>")) { return nil }
            }
        }
        return s
    }

    private static let preferredKeys = [
        "command", "cmd", "CommandLine", "file_path", "path", "AbsolutePath", "TargetFile",
        "pattern", "query", "url", "description", "prompt", "focus",
    ]

    static func scalarString(_ v: Any) -> String? {
        if var s = v as? String {
            if s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2,
               let d = s.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) as? String {
                s = decoded
            }
            return s
        }
        if let a = v as? [Any] {
            let parts = a.compactMap { $0 as? String }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    static func shortInput(_ dict: [String: Any]) -> String {
        for k in preferredKeys {
            if let v = dict[k], let s = scalarString(v), !s.isEmpty { return oneLine(s) }
        }
        for k in dict.keys.sorted() {
            if let v = dict[k], let s = scalarString(v), !s.isEmpty { return oneLine(s) }
        }
        return ""
    }

    static func toolLine(name: String, input: [String: Any]?) -> String {
        let short = input.map(shortInput) ?? ""
        return short.isEmpty ? name : "\(name) · \(short)"
    }

    /// "2026-12-10T09:33:14.570Z" → unix seconds (assumes UTC).
    static func parseISO(_ s: String?) -> Int? {
        guard let s else { return nil }
        let u = Array(s.utf8)
        guard u.count >= 19 else { return nil }
        func num(_ a: Int, _ n: Int) -> Int? {
            var v = 0
            for i in a..<(a + n) {
                guard u[i] >= 48 && u[i] <= 57 else { return nil }
                v = v * 10 + Int(u[i] - 48)
            }
            return v
        }
        guard let y = num(0, 4), let mo = num(5, 2), let d = num(8, 2),
              let h = num(11, 2), let mi = num(14, 2), let sec = num(17, 2),
              (1...12).contains(mo), (1...31).contains(d) else { return nil }
        let yy = mo <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let mp = (mo + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        return days * 86400 + h * 3600 + mi * 60 + sec
    }
}

// MARK: - Reader

final class RemoteSessionReader: @unchecked Sendable {
    private struct CacheEntry {
        let key: String
        let items: [RemoteChatItem]
    }
    private let lock = NSLock()
    private var cache: [CacheEntry] = []
    private let capacity = 3
    private(set) var parseCount = 0

    private struct Entry {
        let role: String
        let text: String
        let ts: Int?
    }

    /// Parsed (and LRU-cached) items of the session file. Safe to call from any queue.
    func items(forPath path: String, provider: String) -> [RemoteChatItem] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return [] }
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(provider)|\(path)|\(mtime)|\(size)"
        lock.lock()
        if let idx = cache.firstIndex(where: { $0.key == key }) {
            let hit = cache.remove(at: idx)
            cache.insert(hit, at: 0)
            lock.unlock()
            return hit.items
        }
        lock.unlock()
        guard let data = Self.readFile(path: path, size: size) else { return [] }
        let parsed = Self.parse(data, provider: provider)
        lock.lock()
        parseCount += 1
        cache.removeAll { $0.key == key }
        cache.insert(CacheEntry(key: key, items: parsed), at: 0)
        if cache.count > capacity { cache.removeLast(cache.count - capacity) }
        lock.unlock()
        return parsed
    }

    /// Reads the whole file, or only its last 80 MB (starting at a line boundary) for huge files.
    static func readFile(path: String, size: Int, maxBytes: Int = RemoteChatLimits.maxFileBytes) -> Data? {
        if size <= maxBytes {
            return try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        }
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        do {
            try fh.seek(toOffset: UInt64(size - maxBytes))
            guard let tail = try fh.readToEnd() else { return nil }
            if let nl = tail.firstIndex(of: 0x0A) {
                return tail.subdata(in: tail.index(after: nl)..<tail.endIndex)
            }
            return tail
        } catch {
            return nil
        }
    }

    static func readHead(path: String, maxBytes: Int = RemoteChatLimits.headBytes) -> Data? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        return try? fh.read(upToCount: maxBytes)
    }

    static func forEachLine(_ data: Data, _ body: (Data) -> Void) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            let n = raw.count
            var start = 0
            while start < n {
                let remaining = n - start
                let p = memchr(base + start, 0x0A, remaining)
                let end = p.map { base.distance(to: UnsafeRawPointer($0)) } ?? n
                if end > start {
                    body(Data(bytes: base + start, count: end - start))
                }
                start = end + 1
            }
        }
    }

    /// Pure parser (used by tests too). Items are numbered 0… in file order.
    static func parse(_ data: Data, provider: String) -> [RemoteChatItem] {
        var entries: [Entry] = []
        forEachLine(data) { line in
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            switch provider {
            case "claude": entries.append(contentsOf: claudeEntries(obj))
            case "codex": entries.append(contentsOf: codexEntries(obj))
            case "antigravity": entries.append(contentsOf: antigravityEntries(obj))
            default: break
            }
        }
        var out: [RemoteChatItem] = []
        out.reserveCapacity(entries.count)
        for (i, e) in entries.enumerated() {
            out.append(RemoteChatItem(i: i, role: e.role, text: RemoteChatText.truncate(e.text), ts: e.ts))
        }
        return out
    }

    // MARK: Claude

    private static func claudeEntries(_ o: [String: Any]) -> [Entry] {
        guard let type = o["type"] as? String, type == "user" || type == "assistant" else { return [] }
        if (o["isSidechain"] as? Bool) == true || (o["isMeta"] as? Bool) == true { return [] }
        guard let msg = o["message"] as? [String: Any] else { return [] }
        let ts = RemoteChatText.parseISO(o["timestamp"] as? String)
        var out: [Entry] = []
        func addText(_ t: String) {
            if type == "user" {
                if let c = RemoteChatText.cleanUser(t) { out.append(Entry(role: "user", text: c, ts: ts)) }
            } else {
                let c = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !c.isEmpty { out.append(Entry(role: "assistant", text: c, ts: ts)) }
            }
        }
        if let s = msg["content"] as? String {
            addText(s)
        } else if let blocks = msg["content"] as? [[String: Any]] {
            for b in blocks {
                switch b["type"] as? String {
                case "text":
                    if let t = b["text"] as? String { addText(t) }
                case "tool_use":
                    guard type == "assistant", let name = b["name"] as? String else { continue }
                    out.append(Entry(role: "tool", text: RemoteChatText.toolLine(name: name, input: b["input"] as? [String: Any]), ts: ts))
                default:
                    break
                }
            }
        }
        return out
    }

    // MARK: Codex

    private static func codexEntries(_ o: [String: Any]) -> [Entry] {
        guard (o["type"] as? String) == "response_item", let p = o["payload"] as? [String: Any],
              let ptype = p["type"] as? String else { return [] }
        let ts = RemoteChatText.parseISO(o["timestamp"] as? String)
        switch ptype {
        case "message":
            guard let role = p["role"] as? String, role == "user" || role == "assistant" else { return [] }
            var text = ""
            if let s = p["content"] as? String {
                text = s
            } else if let parts = p["content"] as? [[String: Any]] {
                text = parts.compactMap { part -> String? in
                    let t = part["type"] as? String
                    guard t == "input_text" || t == "output_text" || t == "text" else { return nil }
                    return part["text"] as? String
                }.joined(separator: "\n")
            }
            if role == "user" {
                guard let c = RemoteChatText.cleanUser(text) else { return [] }
                return [Entry(role: "user", text: c, ts: ts)]
            }
            let c = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return c.isEmpty ? [] : [Entry(role: "assistant", text: c, ts: ts)]
        case "function_call", "custom_tool_call":
            guard let name = p["name"] as? String else { return [] }
            let raw = (p["arguments"] as? String) ?? (p["input"] as? String) ?? ""
            if let d = raw.data(using: .utf8), let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                return [Entry(role: "tool", text: RemoteChatText.toolLine(name: name, input: dict), ts: ts)]
            }
            let short = RemoteChatText.oneLine(raw)
            return [Entry(role: "tool", text: short.isEmpty ? name : "\(name) · \(short)", ts: ts)]
        default:
            return []
        }
    }

    // MARK: Antigravity

    private static func antigravityEntries(_ o: [String: Any]) -> [Entry] {
        guard let type = o["type"] as? String else { return [] }
        let ts = RemoteChatText.parseISO(o["created_at"] as? String)
        switch type {
        case "USER_INPUT":
            guard let content = o["content"] as? String else { return [] }
            var text = RemoteChatText.between(content, tag: "USER_REQUEST") ?? content
            text = RemoteChatText.stripBlocks(text, tags: ["ADDITIONAL_METADATA", "USER_SETTINGS_CHANGE"])
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [Entry(role: "user", text: text, ts: ts)]
        case "PLANNER_RESPONSE":
            var out: [Entry] = []
            if let c = (o["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty {
                out.append(Entry(role: "assistant", text: c, ts: ts))
            }
            if let calls = o["tool_calls"] as? [[String: Any]] {
                for call in calls {
                    guard let name = call["name"] as? String else { continue }
                    out.append(Entry(role: "tool", text: RemoteChatText.toolLine(name: name, input: call["args"] as? [String: Any]), ts: ts))
                }
            }
            return out
        default:
            return []
        }
    }
}

// MARK: - Catalog

final class RemoteSessionCatalog: @unchecked Sendable {
    let home: String
    private let fm = FileManager.default
    private let lock = NSLock()
    private var codexPathCache: [String: String] = [:]

    init(home: String = NSHomeDirectory()) {
        self.home = home
    }

    func list(provider: String, limit: Int = RemoteChatLimits.defaultSessionsPerProvider) -> [RemoteSessionInfo] {
        let n = max(1, min(limit, 100))
        switch provider {
        case "claude": return listClaude(limit: n)
        case "codex": return listCodex(limit: n)
        case "antigravity": return listAntigravity(limit: n)
        default: return []
        }
    }

    func find(provider: String, id: String) -> RemoteSessionInfo? {
        guard RemoteChatProvider.isValidSessionId(id) else { return nil }
        switch provider {
        case "claude":
            let root = "\(home)/.claude/projects"
            guard let dirs = try? fm.contentsOfDirectory(atPath: root) else { return nil }
            for d in dirs {
                let p = "\(root)/\(d)/\(id).jsonl"
                if fm.fileExists(atPath: p) { return claudeInfo(path: p, id: id) }
            }
            return nil
        case "codex":
            lock.lock(); let cached = codexPathCache[id]; lock.unlock()
            if let cached, fm.fileExists(atPath: cached) { return codexInfo(path: cached) }
            for (path, _) in codexFiles() where path.hasSuffix("-\(id).jsonl") {
                lock.lock(); codexPathCache[id] = path; lock.unlock()
                return codexInfo(path: path)
            }
            return nil
        case "antigravity":
            let p = "\(home)/.gemini/antigravity/brain/\(id)/.system_generated/logs/transcript.jsonl"
            guard fm.fileExists(atPath: p) else { return nil }
            let meta = loadAntigravitySummaries()
            return antigravityInfo(path: p, id: id, meta: meta[id])
        default:
            return nil
        }
    }

    private func mtime(_ path: String) -> Int? {
        guard let d = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return nil }
        return Int(d.timeIntervalSince1970)
    }

    private func shortName(_ cwd: String) -> String {
        cwd.isEmpty ? "" : (cwd as NSString).lastPathComponent
    }

    private func titleFrom(head: Data?, provider: String) -> String {
        guard let head else { return "" }
        let items = RemoteSessionReader.parse(head, provider: provider)
        guard let first = items.first(where: { $0.role == "user" }) else { return "" }
        return RemoteChatText.oneLine(first.text, max: 80)
    }

    // MARK: Claude

    private func listClaude(limit: Int) -> [RemoteSessionInfo] {
        let root = "\(home)/.claude/projects"
        guard let dirs = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        var files: [(String, Int)] = []
        for d in dirs {
            guard let names = try? fm.contentsOfDirectory(atPath: "\(root)/\(d)") else { continue }
            for n in names where n.hasSuffix(".jsonl") {
                let p = "\(root)/\(d)/\(n)"
                if let m = mtime(p) { files.append((p, m)) }
            }
        }
        files.sort { $0.1 > $1.1 }
        return files.prefix(limit).compactMap { p, _ in
            let id = ((p as NSString).lastPathComponent as NSString).deletingPathExtension
            guard RemoteChatProvider.isValidSessionId(id) else { return nil }
            return claudeInfo(path: p, id: id)
        }
    }

    private func claudeInfo(path: String, id: String) -> RemoteSessionInfo {
        let head = RemoteSessionReader.readHead(path: path)
        var custom = ""
        var cwd = ""
        if let head {
            RemoteSessionReader.forEachLine(head) { line in
                guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
                if (o["type"] as? String) == "custom-title", let t = o["customTitle"] as? String, !t.isEmpty { custom = t }
                if cwd.isEmpty, let c = o["cwd"] as? String, !c.isEmpty { cwd = c }
            }
        }
        var title = custom.isEmpty ? titleFrom(head: head, provider: "claude") : RemoteChatText.oneLine(custom, max: 80)
        if title.isEmpty { title = String(id.prefix(8)) }
        return RemoteSessionInfo(provider: "claude", id: id, title: title, workspace: shortName(cwd), cwd: cwd,
                                 path: path, updatedAt: mtime(path) ?? 0)
    }

    // MARK: Codex

    private func codexFiles() -> [(String, Int)] {
        let root = URL(fileURLWithPath: "\(home)/.codex/sessions")
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                     options: [.skipsHiddenFiles]) else { return [] }
        var files: [(String, Int)] = []
        for case let url as URL in en {
            let name = url.lastPathComponent
            guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { continue }
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            files.append((url.path, Int(vals?.contentModificationDate?.timeIntervalSince1970 ?? 0)))
        }
        return files
    }

    private func listCodex(limit: Int) -> [RemoteSessionInfo] {
        var files = codexFiles()
        files.sort { $0.1 > $1.1 }
        return files.prefix(limit).compactMap { codexInfo(path: $0.0) }
    }

    private func codexInfo(path: String) -> RemoteSessionInfo? {
        let head = RemoteSessionReader.readHead(path: path)
        var id = ""
        var cwd = ""
        if let head {
            RemoteSessionReader.forEachLine(head) { line in
                guard id.isEmpty, let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      (o["type"] as? String) == "session_meta", let p = o["payload"] as? [String: Any] else { return }
                id = (p["id"] as? String) ?? ""
                cwd = (p["cwd"] as? String) ?? ""
            }
        }
        if id.isEmpty {
            let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            id = String(base.suffix(36))
        }
        guard RemoteChatProvider.isValidSessionId(id) else { return nil }
        var title = titleFrom(head: head, provider: "codex")
        if title.isEmpty { title = String(id.prefix(8)) }
        return RemoteSessionInfo(provider: "codex", id: id, title: title, workspace: shortName(cwd), cwd: cwd,
                                 path: path, updatedAt: mtime(path) ?? 0)
    }

    // MARK: Antigravity

    struct AgyMeta {
        var title: String
        var cwd: String
        var isChild: Bool
    }

    func loadAntigravitySummaries() -> [String: AgyMeta] {
        var map: [String: AgyMeta] = [:]
        let dbPath = "\(home)/.gemini/antigravity/conversation_summaries.db"
        guard fm.fileExists(atPath: dbPath) else { return map }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return map
        }
        defer { sqlite3_close(db) }
        let sql = "SELECT conversation_id, title, workspace_uris, parent_conversation_id FROM conversation_summaries"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return map }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cid = sqlite3_column_text(stmt, 0).map({ String(cString: $0) }) else { continue }
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let ws = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let parent = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
            map[cid] = AgyMeta(title: title, cwd: Self.workspacePath(ws), isChild: !parent.isEmpty)
        }
        return map
    }

    static func workspacePath(_ raw: String) -> String {
        if raw.isEmpty { return "" }
        var first = raw
        if raw.hasPrefix("["), let d = raw.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [String], let f = arr.first {
            first = f
        }
        if let url = URL(string: first), url.isFileURL { return url.path }
        return first.hasPrefix("/") ? first : ""
    }

    private func listAntigravity(limit: Int) -> [RemoteSessionInfo] {
        let root = "\(home)/.gemini/antigravity/brain"
        guard let dirs = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        let meta = loadAntigravitySummaries()
        var files: [(String, String, Int)] = []
        for d in dirs where RemoteChatProvider.isValidSessionId(d) {
            if meta[d]?.isChild == true { continue }
            let p = "\(root)/\(d)/.system_generated/logs/transcript.jsonl"
            if let m = mtime(p) { files.append((d, p, m)) }
        }
        files.sort { $0.2 > $1.2 }
        return files.prefix(limit).map { antigravityInfo(path: $0.1, id: $0.0, meta: meta[$0.0]) }
    }

    private func antigravityInfo(path: String, id: String, meta: AgyMeta?) -> RemoteSessionInfo {
        var title = RemoteChatText.oneLine(meta?.title ?? "", max: 80)
        if title.isEmpty { title = titleFrom(head: RemoteSessionReader.readHead(path: path), provider: "antigravity") }
        if title.isEmpty { title = String(id.prefix(8)) }
        let cwd = meta?.cwd ?? ""
        return RemoteSessionInfo(provider: "antigravity", id: id, title: title, workspace: shortName(cwd), cwd: cwd,
                                 path: path, updatedAt: mtime(path) ?? 0)
    }
}

// MARK: - Runner

final class RemoteSessionRunner: @unchecked Sendable {
    enum StartResult: Equatable, Sendable { case started, busy, unavailable }

    private final class Job: @unchecked Sendable {
        let process = Process()
        let errPipe = Pipe()
        private let lock = NSLock()
        private var tail = Data()
        private var timeoutItem: DispatchWorkItem?
        var timedOut = false

        func setTimeout(_ item: DispatchWorkItem) {
            lock.lock(); timeoutItem = item; lock.unlock()
        }
        func cancelTimeout() {
            lock.lock(); let item = timeoutItem; timeoutItem = nil; lock.unlock()
            item?.cancel()
        }

        func appendErr(_ d: Data) {
            lock.lock(); defer { lock.unlock() }
            tail.append(d)
            if tail.count > 8192 { tail = tail.suffix(8192) }
        }
        func errText() -> String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: tail, as: UTF8.self)
        }
    }

    private let home: String
    private let overrides: [String: String]
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var running: Set<String> = []
    private var codexCache: (path: String?, at: Date)?

    init(home: String = NSHomeDirectory(), binaryOverrides: [String: String] = [:], timeout: TimeInterval = RemoteChatLimits.sendTimeout) {
        self.home = home
        self.overrides = binaryOverrides
        self.timeout = timeout
    }

    private var searchDirs: [String] {
        var dirs = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for d in envPath.split(separator: ":").map(String.init) where !d.isEmpty && !dirs.contains(d) { dirs.append(d) }
        return dirs
    }

    private func firstExecutable(named name: String) -> String? {
        for d in searchDirs {
            let p = "\(d)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    func binaryPath(for provider: String) -> String? {
        if let o = overrides[provider] { return FileManager.default.isExecutableFile(atPath: o) ? o : nil }
        switch provider {
        case "claude": return firstExecutable(named: "claude")
        case "antigravity": return firstExecutable(named: "agy")
        case "codex":
            if let p = firstExecutable(named: "codex") { return p }
            lock.lock()
            if let c = codexCache, Date().timeIntervalSince(c.at) < 60 { lock.unlock(); return c.path }
            lock.unlock()
            let found = findInCodexApp()
            lock.lock(); codexCache = (found, Date()); lock.unlock()
            return found
        default: return nil
        }
    }

    private func findInCodexApp() -> String? {
        let fm = FileManager.default
        for base in ["/Applications/Codex.app/Contents/Resources", "\(home)/Applications/Codex.app/Contents/Resources"] {
            guard let en = fm.enumerator(atPath: base) else { continue }
            while let rel = en.nextObject() as? String {
                if en.level > 4 { en.skipDescendants(); continue }
                if (rel as NSString).lastPathComponent == "codex" {
                    let p = "\(base)/\(rel)"
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue, fm.isExecutableFile(atPath: p) { return p }
                }
            }
        }
        return nil
    }

    func canSend(provider: String) -> Bool { binaryPath(for: provider) != nil }

    private func key(_ provider: String, _ id: String) -> String { "\(provider)/\(id)" }

    func isRunning(provider: String, id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return running.contains(key(provider, id))
    }

    static func arguments(provider: String, id: String, text: String) -> [String]? {
        // A leading space keeps option parsers from treating text that starts with "-" as a flag.
        let t = text.hasPrefix("-") ? " " + text : text
        switch provider {
        case "claude": return ["-p", "--resume", id, "--permission-mode", "acceptEdits", t]
        case "codex": return ["exec", "resume", id, t]
        case "antigravity": return ["-p", "--conversation", id, "--mode", "accept-edits", t]
        default: return nil
        }
    }

    func start(provider: String, id: String, cwd: String, text: String,
               onLaunch: @escaping @Sendable () -> Void = {},
               onFinish: @escaping @Sendable (_ ok: Bool, _ error: String?) -> Void) -> StartResult {
        guard let bin = binaryPath(for: provider), let args = Self.arguments(provider: provider, id: id, text: text) else {
            return .unavailable
        }
        let k = key(provider, id)
        lock.lock()
        if running.contains(k) { lock.unlock(); return .busy }
        running.insert(k)
        lock.unlock()

        let job = Job()
        let p = job.process
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        var isDir: ObjCBool = false
        p.currentDirectoryURL = URL(fileURLWithPath: (!cwd.isEmpty && FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir) && isDir.boolValue) ? cwd : home)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (searchDirs + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = job.errPipe
        job.errPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { job.appendErr(d) }
        }
        let timeoutItem = DispatchWorkItem {
            guard job.process.isRunning else { return }
            job.timedOut = true
            job.process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if job.process.isRunning { kill(job.process.processIdentifier, SIGKILL) }
            }
        }
        job.setTimeout(timeoutItem)
        let finishLock = self.lock
        p.terminationHandler = { [weak self] proc in
            job.cancelTimeout()
            job.errPipe.fileHandleForReading.readabilityHandler = nil
            let rest = (try? job.errPipe.fileHandleForReading.readToEnd()) ?? Data()
            if !rest.isEmpty { job.appendErr(rest) }
            finishLock.lock(); self?.running.remove(k); finishLock.unlock()
            let ok = proc.terminationReason == .exit && proc.terminationStatus == 0
            if ok {
                onFinish(true, nil)
            } else {
                var msg = job.timedOut ? "timeout" : RemoteChatText.oneLine(job.errText().trimmingCharacters(in: .whitespacesAndNewlines), max: 300)
                if msg.isEmpty { msg = "exit \(proc.terminationStatus)" }
                onFinish(false, msg.count > 300 ? String(msg.suffix(300)) : msg)
            }
        }
        onLaunch()
        do {
            try p.run()
        } catch {
            job.errPipe.fileHandleForReading.readabilityHandler = nil
            lock.lock(); running.remove(k); lock.unlock()
            onFinish(false, RemoteChatText.oneLine(error.localizedDescription, max: 300))
            return .started
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutItem)
        return .started
    }
}

// MARK: - Service

final class RemoteChatService: @unchecked Sendable {
    let catalog: RemoteSessionCatalog
    let reader: RemoteSessionReader
    let runner: RemoteSessionRunner
    private let queue = DispatchQueue(label: "capsule.remote.chat", qos: .utility, attributes: .concurrent)

    init(home: String = NSHomeDirectory(), runner: RemoteSessionRunner? = nil) {
        self.catalog = RemoteSessionCatalog(home: home)
        self.reader = RemoteSessionReader()
        self.runner = runner ?? RemoteSessionRunner(home: home)
    }

    func caps(commandsEnabled: Bool) -> RemoteOutboundMessage {
        let providers = ["antigravity", "claude", "codex"].map {
            RemoteProviderCap(id: $0, title: RemoteChatProvider.title($0), canSend: runner.canSend(provider: $0))
        }
        return RemoteOutboundMessage(kind: "caps", commandsEnabled: commandsEnabled, providers: providers)
    }

    /// Never blocks the caller: work runs on a background queue and `reply` is invoked from there (possibly several times).
    func handle(_ request: RemoteChatRequest, commandsEnabled: Bool, reply: @escaping @Sendable (RemoteOutboundMessage) -> Void) {
        switch request {
        case .sessionsList(let reqId, let provider, let limit):
            queue.async { reply(self.sessions(reqId: reqId, provider: provider, limit: limit)) }
        case .sessionOpen(let reqId, let provider, let sessionId, let before, let limit, let knownTotal):
            queue.async {
                reply(self.messages(reqId: reqId, provider: provider, sessionId: sessionId, before: before, limit: limit, knownTotal: knownTotal))
            }
        case .sessionSend(let reqId, let provider, let sessionId, let text):
            guard commandsEnabled else {
                reply(sendResult(reqId, provider, sessionId, "disabled"))
                return
            }
            queue.async { self.send(reqId: reqId, provider: provider, sessionId: sessionId, text: text, reply: reply) }
        }
    }

    private func sendResult(_ reqId: String, _ provider: String, _ sessionId: String, _ state: String, error: String? = nil) -> RemoteOutboundMessage {
        RemoteOutboundMessage(kind: "sendResult", state: state, reqId: reqId, provider: provider, sessionId: sessionId, error: error)
    }

    func sessions(reqId: String, provider: String?, limit: Int?) -> RemoteOutboundMessage {
        let providers = provider.map { [$0] } ?? ["antigravity", "claude", "codex", "deepseek"]
        let n = limit ?? RemoteChatLimits.defaultSessionsPerProvider
        var all: [RemoteSessionInfo] = []
        for p in providers { all.append(contentsOf: catalog.list(provider: p, limit: n)) }
        all.sort { $0.updatedAt > $1.updatedAt }
        var dtos = all.map {
            RemoteSessionDTO(provider: $0.provider, id: $0.id, title: $0.title, workspace: $0.workspace,
                             updatedAt: $0.updatedAt, running: runner.isRunning(provider: $0.provider, id: $0.id))
        }
        // Keep the reply under the 48 KB budget.
        while dtos.count > 1, ((try? JSONEncoder().encode(dtos).count) ?? 0) > RemoteChatLimits.maxPageBytes - 1024 { dtos.removeLast() }
        return RemoteOutboundMessage(kind: "sessions", reqId: reqId, sessions: dtos)
    }

    func messages(reqId: String, provider: String, sessionId: String, before: Int?, limit: Int?, knownTotal: Int?) -> RemoteOutboundMessage {
        guard let info = catalog.find(provider: provider, id: sessionId) else {
            return RemoteOutboundMessage(kind: "messages", reqId: reqId, provider: provider, sessionId: sessionId, title: "",
                                         items: [], from: 0, total: 0, hasMore: false, running: false, error: "session not found")
        }
        let all = reader.items(forPath: info.path, provider: provider)
        let total = all.count
        let running = runner.isRunning(provider: provider, id: sessionId)
        let title = String(info.title.prefix(200))
        if before == nil, let k = knownTotal, k == total {
            return RemoteOutboundMessage(kind: "messages", reqId: reqId, provider: provider, sessionId: sessionId, title: title,
                                         items: [], from: total, total: total, hasMore: total > 0, unchanged: true, running: running)
        }
        let want = max(1, min(limit ?? RemoteChatLimits.defaultPageItems, RemoteChatLimits.maxPageItems))
        let end = max(0, min(before ?? total, total))
        var start = max(0, end - want)
        // Trim from the old side until the encoded page fits the budget (always keep ≥ 1 item).
        let encoder = JSONEncoder()
        var budget = RemoteChatLimits.maxPageBytes - 2048
        var i = end
        while i > start {
            let size = ((try? encoder.encode(all[i - 1]).count) ?? 0) + 1
            if size > budget && i < end { break }
            budget -= size
            i -= 1
        }
        start = i
        let page = Array(all[start..<end])
        return RemoteOutboundMessage(kind: "messages", reqId: reqId, provider: provider, sessionId: sessionId, title: title,
                                     items: page, from: start, total: total, hasMore: start > 0, running: running)
    }

    private func send(reqId: String, provider: String, sessionId: String, text rawText: String,
                      reply: @escaping @Sendable (RemoteOutboundMessage) -> Void) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RemoteChatProvider.isValidSessionId(sessionId), !text.isEmpty, text.count <= RemoteChatLimits.maxSendChars else {
            reply(sendResult(reqId, provider, sessionId, "failed", error: "invalid request"))
            return
        }
        guard let info = catalog.find(provider: provider, id: sessionId) else {
            reply(sendResult(reqId, provider, sessionId, "failed", error: "session not found"))
            return
        }
        let result = runner.start(provider: provider, id: sessionId, cwd: info.cwd, text: text, onLaunch: { [self] in
            reply(sendResult(reqId, provider, sessionId, "started"))
        }, onFinish: { [self] ok, err in
            reply(sendResult(reqId, provider, sessionId, ok ? "done" : "failed", error: err))
        })
        switch result {
        case .started:
            break
        case .busy:
            reply(sendResult(reqId, provider, sessionId, "busy"))
        case .unavailable:
            reply(sendResult(reqId, provider, sessionId, "failed", error: "cli not found"))
        }
    }
}
