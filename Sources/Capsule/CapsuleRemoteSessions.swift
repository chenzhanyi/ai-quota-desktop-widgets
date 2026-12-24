import Foundation
import CZstd
import SQLite3

// Mac side of the phone chat feature (Remote/PROTOCOL-chat.md):
//  * RemoteSessionCatalog – lists recent local AI sessions (head-only reads)
//  * RemoteSessionReader  – parses one transcript into RemoteChatItem[] (LRU cached)
//  * RemoteSessionRunner  – runs `session.send` through the CLI or the active Harness window
//  * RemoteChatService    – glue: turns RemoteChatRequest into reply messages (background queue)

enum RemoteChatLimits {
    static let maxItemChars = 4000
    static let maxPageBytes = 48 * 1024
    static let maxPageItems = 60
    static let defaultPageItems = 30
    static let maxFileBytes = 80 * 1024 * 1024
    static let headBytes = 256 * 1024
    static let maxIndexBytes = 16 * 1024 * 1024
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
        guard (1...128).contains(id.utf8.count), !id.hasPrefix("-") else { return false }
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
    var readOnly = false
}

// MARK: - Text helpers

enum RemoteChatText {
    // A single Swift Character can contain many scalars. Reserve room for JSON escaping
    // (up to five extra bytes per control character) and retain whole graphemes.
    static func truncate(_ s: String, max: Int = RemoteChatLimits.maxItemChars, byteLimit: Int = 24_000) -> String {
        var prefix = s.prefix(max)
        if prefix.utf8.count > byteLimit {
            var left = byteLimit
            prefix = prefix.prefix { ch in
                left -= ch.utf8.count
                return left >= 0
            }
        }
        return prefix.endIndex == s.endIndex ? s : String(prefix) + RemoteChatLimits.truncationMarker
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
        return truncate(out, max: max + 1, byteLimit: 512)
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
        var s = stripBlocks(raw, tags: ["system-reminder", "environment_context"])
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
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              attrs[.type] as? FileAttributeType == .typeRegular else { return [] }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(provider)|\(path)|\(inode)|\(mtime)|\(size)"
        lock.lock()
        if let idx = cache.firstIndex(where: { $0.key == key }) {
            let hit = cache.remove(at: idx)
            cache.insert(hit, at: 0)
            lock.unlock()
            return hit.items
        }
        lock.unlock()
        let bytes = provider == "deepseek" ? Self.harnessData(path) : Self.readFile(path: path, size: size)
        guard let data = bytes else { return [] }
        let parsed = Self.parse(data, provider: provider)
        lock.lock()
        parseCount += 1
        cache.removeAll { $0.key == key }
        cache.insert(CacheEntry(key: key, items: parsed), at: 0)
        if cache.count > capacity { cache.removeLast(cache.count - capacity) }
        lock.unlock()
        return parsed
    }

    private static func openRegularFile(_ path: String) -> FileHandle? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { close(fd); return nil }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// Reads the whole file, or only its last 80 MB (starting at a line boundary) for huge files.
    static func readFile(path: String, size: Int, maxBytes: Int = RemoteChatLimits.maxFileBytes) -> Data? {
        guard let fh = openRegularFile(path), size >= 0, maxBytes > 0 else { return nil }
        defer { try? fh.close() }
        do {
            if size <= maxBytes { return try fh.read(upToCount: size) }
            // Include the preceding byte so an exactly aligned first row is retained.
            try fh.seek(toOffset: UInt64(size - maxBytes - 1))
            guard let tail = try fh.read(upToCount: maxBytes + 1),
                  let nl = tail.firstIndex(of: 0x0A) else { return nil }
            return tail.subdata(in: tail.index(after: nl)..<tail.endIndex)
        } catch {
            return nil
        }
    }

    static func readHead(path: String, maxBytes: Int = RemoteChatLimits.headBytes) -> Data? {
        guard let fh = openRegularFile(path) else { return nil }
        defer { try? fh.close() }
        return try? fh.read(upToCount: maxBytes)
    }

    // Harness v4 appends independent zstd frames. Bound the input, decoder window and output.
    static func harnessData(_ path: String, limit: Int = RemoteChatLimits.maxFileBytes) -> Data? {
        guard let bytes = readHead(path: path, maxBytes: limit) else { return nil }
        guard path.hasSuffix(".zstd") else { return bytes }
        guard let stream = ZSTD_createDStream() else { return nil }
        defer { ZSTD_freeDStream(stream) }
        guard ZSTD_isError(ZSTD_DCtx_setParameter(stream, ZSTD_d_windowLogMax, 23)) == 0 else { return nil }
        return bytes.withUnsafeBytes { raw in
            var input = ZSTD_inBuffer(src: raw.baseAddress, size: raw.count, pos: 0)
            var decoded = Data()
            var chunk = [UInt8](repeating: 0, count: 64 << 10)
            while decoded.count < limit {
                let before = input.pos
                let count = chunk.withUnsafeMutableBytes { buffer -> Int in
                    var out = ZSTD_outBuffer(dst: buffer.baseAddress, size: min(buffer.count, limit - decoded.count), pos: 0)
                    return ZSTD_isError(ZSTD_decompressStream(stream, &out, &input)) == 0 ? out.pos : -1
                }
                guard count >= 0 else { return nil }
                if input.pos == before && count == 0 { break }
                decoded.append(contentsOf: chunk.prefix(count))
                if input.pos == input.size && count < chunk.count { break }
            }
            return decoded
        }
    }

    static func harnessHeader(_ data: Data) -> [String: Any]? {
        guard let end = data.firstIndex(of: 10),
              let header = try? JSONSerialization.jsonObject(with: data[..<end]) as? [String: Any],
              header["type"] as? String == "session", header["version"] as? Int == 4,
              header["delegationDepth"] as? Int == 0, header["isSeeded"] as? Bool == false,
              header["parentSession"] == nil, header["origin"] == nil, header["inheritedEventCount"] == nil else { return nil }
        return header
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
        if provider == "deepseek", harnessHeader(data) == nil { return [] }
        var entries: [Entry] = []
        var harness = HarnessTurn()
        forEachLine(data) { line in
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            switch provider {
            case "claude": entries.append(contentsOf: claudeEntries(obj))
            case "codex": entries.append(contentsOf: codexEntries(obj))
            case "antigravity": entries.append(contentsOf: antigravityEntries(obj))
            case "deepseek":
                if let entry = harness.consume(obj) { entries.append(entry) }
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

    // A user/message may be injected context, a worker update or a real prompt. A turn can
    // contain many assistant steps. Release only the final text of a completed human turn.
    private struct HarnessTurn {
        typealias Row = [String: Any]
        var turn: Int?
        var human = false
        var answer: Entry?

        mutating func consume(_ row: Row) -> Entry? {
            guard let type = row["type"] as? String, let data = row["data"] as? Row else { return nil }
            let ts = (row["time"] as? Int).map { $0 / 1000 }
            func text(_ message: Row) -> String? {
                guard let blocks = message["content"] as? [Row],
                      !blocks.contains(where: { $0["type"] as? String == "tool-call" }) else { return nil }
                let body = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                return RemoteChatText.cleanUser(body.joined(separator: "\n"))
            }
            switch type {
            case "turn/start":
                self = HarnessTurn(turn: data["turn"] as? Int)
            case "user/message":
                guard turn != nil, data["role"] as? String == "user",
                      (data["source"] as? Row)?["kind"] as? String == "user", let body = text(data) else { return nil }
                human = true
                answer = nil
                return Entry(role: "user", text: body, ts: ts)
            case "assistant/attempt", "tool/call", "tool/result":
                answer = nil
            case "assistant/message":
                answer = nil
                guard human, data["turn"] as? Int == turn, data["interrupted"] as? Bool != true,
                      let message = data["message"] as? Row, message["role"] as? String == "assistant",
                      (message["source"] as? Row)?["kind"] as? String == "model", let body = text(message) else { return nil }
                answer = Entry(role: "assistant", text: body, ts: ts)
            case "turn/end":
                defer { self = HarnessTurn() }
                if data["turn"] as? Int == turn, (data["reason"] as? Row)?["kind"] as? String == "completed" { return answer }
            default: break
            }
            return nil
        }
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
                text = role == "user" ? RemoteChatText.cleanUser(s) ?? "" : s
            } else if let parts = p["content"] as? [[String: Any]] {
                text = parts.compactMap { part -> String? in
                    let t = part["type"] as? String
                    guard t == "input_text" || t == "output_text" || t == "text" else { return nil }
                    guard let value = part["text"] as? String else { return nil }
                    return role == "user" ? RemoteChatText.cleanUser(value) : value
                }.joined(separator: "\n")
            }
            let c = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return c.isEmpty ? [] : [Entry(role: role, text: c, ts: ts)]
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
    private var titleCache: (inode: ino_t, date: timespec, size: off_t, names: [String: String])?

    init(home: String = NSHomeDirectory()) {
        self.home = home
    }

    func list(provider: String, limit: Int = RemoteChatLimits.defaultSessionsPerProvider) -> [RemoteSessionInfo] {
        let n = max(1, min(limit, 100))
        switch provider {
        case "claude": return listClaude(limit: n)
        case "codex": return listCodex(limit: n)
        case "deepseek": return harnessSessions(limit: n)
        case "antigravity": return listAntigravity(limit: n)
        default: return []
        }
    }

    func find(provider: String, id: String) -> RemoteSessionInfo? {
        guard RemoteChatProvider.isValidSessionId(id) else { return nil }
        switch provider {
        case "claude": return listClaude(limit: 1, matching: id).first
        case "codex":
            let names = codexTitles()
            lock.lock(); let cached = codexPathCache[id]; lock.unlock()
            if let cached, let info = codexInfo(path: cached, titles: names), info.id == id { return info }
            for (path, _) in codexFiles() where path.hasSuffix("-\(id).jsonl") {
                guard let info = codexInfo(path: path, titles: names), info.id == id else { continue }
                lock.lock(); codexPathCache[id] = path; lock.unlock()
                return info
            }
            return nil
        case "deepseek": return harnessSessions(limit: 1, matching: id).first
        case "antigravity":
            return listAntigravity(limit: 1, matching: id).first
        default:
            return nil
        }
    }

    private func mtime(_ path: String) -> Int? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return info.st_mtimespec.tv_sec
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

    // .dsh/sessions/<workspace>/<session-id>/session.v4.jsonl[.zstd]
    private func harnessSessions(limit: Int, matching: String? = nil) -> [RemoteSessionInfo] {
        let root = "\(home)/.dsh/sessions"
        guard let projects = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        var files: [(id: String, path: String, date: Int)] = []
        func directory(_ path: String) -> Bool {
            var info = stat()
            return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
        }
        for project in projects where !project.hasPrefix(".") {
            let folder = "\(root)/\(project)"
            guard directory(folder) else { continue }
            let ids = matching.map { [$0] } ?? (try? fm.contentsOfDirectory(atPath: folder)) ?? []
            for id in ids where RemoteChatProvider.isValidSessionId(id) && directory("\(folder)/\(id)") {
                let log = "\(folder)/\(id)/session.v4.jsonl"
                for path in [log + ".zstd", log] {
                    guard let date = mtime(path) else { continue }
                    files.append((id, path, date))
                    break
                }
            }
        }
        var result = [RemoteSessionInfo]()
        for file in files.sorted(by: { $0.date > $1.date }) {
            guard let head = RemoteSessionReader.harnessData(file.path, limit: RemoteChatLimits.headBytes),
                  let header = RemoteSessionReader.harnessHeader(head), header["id"] as? String == file.id else { continue }
            let title = titleFrom(head: head, provider: "deepseek")
            guard !title.isEmpty else { continue }
            let cwd = header["cwd"] as? String ?? ""
            result.append(RemoteSessionInfo(provider: "deepseek", id: file.id, title: title,
                                            workspace: shortName(cwd), cwd: cwd, path: file.path, updatedAt: file.date))
            if result.count == limit { break }
        }
        return result
    }

    // MARK: Claude

    private func listClaude(limit: Int, matching: String? = nil) -> [RemoteSessionInfo] {
        let root = "\(home)/.claude/projects"
        guard let dirs = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        // A moved project can leave an older copy under a different directory.
        // List, open and send must select the same file for a given session ID.
        var files: [String: (seconds: Int, nanos: Int, path: String)] = [:]
        for d in dirs {
            let names = matching.map { [$0 + ".jsonl"] } ?? (try? fm.contentsOfDirectory(atPath: "\(root)/\(d)")) ?? []
            for n in names where n.hasSuffix(".jsonl") {
                let id = String(n.dropLast(6))
                guard RemoteChatProvider.isValidSessionId(id) else { continue }
                let p = "\(root)/\(d)/\(n)"
                var info = stat()
                guard lstat(p, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                let entry = (info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, p)
                if let existing = files[id], existing >= entry { continue }
                files[id] = entry
            }
        }
        return files.sorted { $0.value > $1.value }.prefix(limit).map {
            claudeInfo(path: $0.value.path, id: $0.key)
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

    // The sidebar index is append-only. Cache the latest title by ID, never by name:
    // two conversations may share a title, and a later rename should update both screens.
    private func codexTitles() -> [String: String] {
        let path = "\(home)/.codex/session_index.jsonl"
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              info.st_size <= RemoteChatLimits.maxIndexBytes else { return [:] }
        let date = info.st_mtimespec
        lock.lock(); let cached = titleCache; lock.unlock()
        if let cached, cached.inode == info.st_ino, cached.size == info.st_size,
           cached.date.tv_sec == date.tv_sec, cached.date.tv_nsec == date.tv_nsec { return cached.names }
        guard let data = RemoteSessionReader.readHead(path: path, maxBytes: Int(info.st_size)) else { return [:] }
        var names: [String: String] = [:]
        RemoteSessionReader.forEachLine(data) { line in
            guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = row["id"] as? String, RemoteChatProvider.isValidSessionId(id),
                  let raw = row["thread_name"] as? String else { return }
            let title = RemoteChatText.oneLine(raw, max: 80)
            let placeholder = ["", "new chat", "新對話", "新对话", "新聊天"].contains(title.lowercased())
            names[id.lowercased()] = placeholder ? nil : title
        }
        lock.lock(); titleCache = (info.st_ino, date, info.st_size, names); lock.unlock()
        return names
    }

    private func codexFiles() -> [(String, Int)] {
        let root = URL(fileURLWithPath: "\(home)/.codex/sessions")
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                     options: [.skipsHiddenFiles]) else { return [] }
        var files: [(String, Int)] = []
        for case let url as URL in en {
            let name = url.lastPathComponent
            guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { continue }
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true else { continue }
            files.append((url.path, Int(vals.contentModificationDate?.timeIntervalSince1970 ?? 0)))
        }
        return files
    }

    private func listCodex(limit: Int) -> [RemoteSessionInfo] {
        let titles = codexTitles()
        let files = codexFiles().sorted { $0.1 == $1.1 ? $0.0 > $1.0 : $0.1 > $1.1 }
        var sessions: [RemoteSessionInfo] = []
        var paths: [String: String] = [:]
        for (path, _) in files {
            guard let session = codexInfo(path: path, titles: titles), paths[session.id] == nil else { continue }
            sessions.append(session)
            paths[session.id] = path
            if sessions.count == limit { break }
        }
        lock.lock(); codexPathCache = paths; lock.unlock()
        return sessions
    }

    private func codexInfo(path: String, titles: [String: String]) -> RemoteSessionInfo? {
        guard var head = RemoteSessionReader.readHead(path: path) else { return nil }
        // Only the opening metadata belongs to this rollout. A child can contain a
        // complete copy of the parent's metadata and messages later in the file.
        if head.count == RemoteChatLimits.headBytes, !head.contains(10) {
            guard let extended = RemoteSessionReader.readHead(path: path, maxBytes: 2 << 20) else { return nil }
            head = extended
        }
        let first = head.prefix { $0 != 10 }
        guard let row = try? JSONSerialization.jsonObject(with: first) as? [String: Any],
              let type = row["type"] as? String else { return nil }
        var meta: [String: Any] = [:]
        if type == "session_meta" {
            guard let fields = row["payload"] as? [String: Any] else { return nil }
            // Match the completion monitor's definition of a top-level user conversation.
            let source = fields["source"]
            guard (fields["thread_source"] as? String ?? "user") == "user",
                  (fields["parent_thread_id"] as? String ?? "").isEmpty,
                  source as? String != "subagent", (source as? [String: Any])?["subagent"] == nil else { return nil }
            meta = fields
        }
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let id = meta["id"] as? String ?? String(base.suffix(36))
        guard RemoteChatProvider.isValidSessionId(id), base.hasSuffix("-\(id)") else { return nil }
        let cwd = meta["cwd"] as? String ?? ""
        var title = titles[id.lowercased()] ?? titleFrom(head: head, provider: "codex")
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

    private func loadAntigravitySummaries(root: String) -> [String: AgyMeta] {
        var map: [String: AgyMeta] = [:]
        // Resolve the parent only. macOS uses /var -> /private/var and SQLite NOFOLLOW checks ancestors.
        guard let parent = realpath(root, nil) else { return map }
        defer { free(parent) }
        let dbPath = String(cString: parent) + "/conversation_summaries.db"
        guard mtime(dbPath) != nil else { return map }
        var db: OpaquePointer?
        // agy removes its WAL after checkpointing. A read-only sandbox cannot create another one.
        let location = URL(fileURLWithPath: dbPath).absoluteString + (fm.fileExists(atPath: dbPath + "-wal") ? "" : "?immutable=1")
        guard sqlite3_open_v2(location, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return map
        }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF;", nil, nil, nil) == SQLITE_OK else { return map }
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

    private func listAntigravity(limit: Int, matching: String? = nil) -> [RemoteSessionInfo] {
        // Recent agy versions keep CLI conversations in a separate store. Prefer it on ID collisions.
        var seen = Set<String>()
        var files: [(id: String, path: String, date: Int, meta: AgyMeta?)] = []
        for name in ["antigravity-cli", "antigravity"] {
            let root = "\(home)/.gemini/\(name)"
            let ids = matching.map { [$0] } ?? (try? fm.contentsOfDirectory(atPath: "\(root)/brain")) ?? []
            guard !ids.isEmpty else { continue }
            let meta = loadAntigravitySummaries(root: root)
            for id in ids where RemoteChatProvider.isValidSessionId(id) {
                let path = "\(root)/brain/\(id)/.system_generated/logs/transcript.jsonl"
                guard let date = mtime(path), seen.insert(id).inserted, meta[id]?.isChild != true else { continue }
                files.append((id, path, date, meta[id]))
            }
        }
        return files.sorted { $0.date > $1.date }.prefix(limit).map {
            antigravityInfo(path: $0.path, id: $0.id, meta: $0.meta)
        }
    }

    private func antigravityInfo(path: String, id: String, meta: AgyMeta?) -> RemoteSessionInfo {
        var title = RemoteChatText.oneLine(meta?.title ?? "", max: 80)
        if title.isEmpty { title = titleFrom(head: RemoteSessionReader.readHead(path: path), provider: "antigravity") }
        if title.isEmpty { title = String(id.prefix(8)) }
        let cwd = meta?.cwd ?? ""
        return RemoteSessionInfo(provider: "antigravity", id: id, title: title, workspace: shortName(cwd), cwd: cwd,
                                 path: path, updatedAt: mtime(path) ?? 0,
                                 readOnly: path.hasPrefix("\(home)/.gemini/antigravity/") && fm.fileExists(atPath: "\(home)/.gemini/antigravity-cli"))
    }
}

// MARK: - Runner

final class RemoteSessionRunner: @unchecked Sendable {
    enum StartResult: Equatable, Sendable { case started, busy, unavailable }
    enum Outcome: Sendable { case done, queued, failed(String) }

    private final class Job: @unchecked Sendable {
        let process = Process()
        let errPipe = Pipe()
        let eventPipe: Pipe?
        private let drained = DispatchGroup()
        private let lock = NSLock()
        private var tail = Data()
        private var events = Data()
        private var timeoutItem: DispatchWorkItem?
        private var timedOut = false

        init(codex: Bool) {
            eventPipe = codex ? Pipe() : nil
            if let eventPipe { process.standardOutput = eventPipe }
            else { process.standardOutput = FileHandle.nullDevice }
            process.standardError = errPipe
            for pipe in [errPipe, eventPipe].compactMap({ $0 }) {
                let isEvent = pipe === eventPipe
                drained.enter()
                pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                    guard let self else { return }
                    let bytes = handle.availableData
                    if bytes.isEmpty {
                        handle.readabilityHandler = nil
                        drained.leave()
                        return
                    }
                    lock.withLock {
                        if isEvent { self.events.append(bytes); self.events = self.events.suffix(16384) }
                        else { self.tail.append(bytes); self.tail = self.tail.suffix(8192) }
                    }
                }
            }
        }

        func setTimeout(_ item: DispatchWorkItem) {
            lock.lock(); timeoutItem = item; lock.unlock()
        }
        func cancelTimeout() {
            lock.lock(); let item = timeoutItem; timeoutItem = nil; lock.unlock()
            item?.cancel()
        }

        func markTimeout() { lock.withLock { timedOut = true } }

        func finishReading() -> (timedOut: Bool, drained: Bool, stderr: String, json: String) {
            // A descendant can keep a pipe open after the CLI exits.
            let complete = drained.wait(timeout: .now() + 0.25) == .success
            errPipe.fileHandleForReading.readabilityHandler = nil
            eventPipe?.fileHandleForReading.readabilityHandler = nil
            return lock.withLock { (timedOut, complete, String(decoding: tail, as: UTF8.self), String(decoding: events, as: UTF8.self)) }
        }
    }

    // Only this rejection happens before a turn starts. Never re-submit after
    // a JSON event, a timeout, a different thread's error or a generic failure.
    static func rejectedByCodexWriter(id: String, stderr: String, json: String) -> Bool {
        guard json.isEmpty, let thread = UUID(uuidString: id),
              let last = stderr.split(whereSeparator: \.isNewline).last else { return false }
        let reason = "thread/resume failed: thread \(thread.uuidString.lowercased()) already has an active writer"
        let line = last.trimmingCharacters(in: .whitespaces).lowercased()
        return ["error: thread/resume: ", "error: "].contains { prefix in
            line == prefix + reason || line == prefix + reason + " (code -32600)"
        }
    }

    // Codex reports turn errors on stdout. Never forward an assistant message or a tool event.
    static func failure(provider: String, status: Int32, stderr: String, json: String) -> String {
        var reason: String?
        if provider == "codex" {
            for line in json.split(whereSeparator: \.isNewline).reversed() {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let type = obj["type"] as? String, type == "turn.failed" || type == "error" else { continue }
                let error = obj["error"] as? [String: Any]
                if let msg = (error?["message"] ?? obj["message"]) as? String, !msg.isEmpty {
                    reason = msg
                    break
                }
            }
        }
        if reason == nil {
            let lines = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.range(of: #"\b(WARN|INFO|DEBUG|TRACE)\b|interface\.icon_"#, options: .regularExpression) == nil }
            reason = lines.last { $0.range(of: #"(?i)\b(error|fatal|failed|failure|denied|invalid|not found|not inside)\b"#, options: .regularExpression) != nil }
            if provider != "codex" && reason == nil { reason = lines.last }
        }
        let fallback = "\(RemoteChatProvider.title(provider)) 執行失敗（結束碼 \(status)），請在 Mac 檢查對話。"
        guard let reason else { return fallback }
        let msg = reason.lowercased()
        if msg.contains("not inside a trusted directory") { return "請先在 Mac 的 Codex 確認此專案受信任，再重新傳送。" }
        if msg.contains("usage limit") || msg.contains("quota exceeded") { return "額度已用完，請在 Mac 確認重設時間。" }
        if msg.contains("unauthorized") || msg.contains("not logged in") || msg.contains("401 ") { return "請在 Mac 重新登入 \(RemoteChatProvider.title(provider))。" }
        if msg.contains("context window") || msg.contains("context length") { return "對話超過模型的長度限制，請在 Mac 壓縮對話或開啟新對話。" }
        if provider == "codex" && msg.contains("thread/resume") {
            if msg.contains("already has an active writer") { return "Codex 正在使用這段對話，請先在 Mac 確認訊息是否送達。" }
            if msg.contains("not found") || msg.contains("no rollout") { return "找不到這段 Codex 對話，請重新整理對話清單。" }
            return "無法接續 Codex 對話，請在 Mac 開啟原對話查看。"
        }
        guard msg.range(of: #"bearer |sk-|api[_ -]?key|token[=:]|password|authorization:"#, options: .regularExpression) == nil else { return fallback }
        return RemoteChatText.oneLine(reason.replacingOccurrences(of: NSHomeDirectory(), with: "~"), max: 180)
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
            let found = Self.bundledCodex(in: ["/Applications", "\(home)/Applications"])
            lock.lock(); codexCache = (found, Date()); lock.unlock()
            return found
        default: return nil
        }
    }

    static func bundledCodex(in roots: [String]) -> String? {
        let fm = FileManager.default
        for root in roots {
            for app in ["ChatGPT.app", "Codex.app"] {
                let base = "\(root)/\(app)/Contents/Resources"
                for relative in ["codex-cli/CodexCLI.app/Contents/MacOS/codex", "codex"] {
                    let path = "\(base)/\(relative)"
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue,
                       fm.isExecutableFile(atPath: path) { return path }
                }
            }
        }
        // Older standalone builds bundled the CLI under version-specific subfolders.
        for root in roots {
            let base = "\(root)/Codex.app/Contents/Resources"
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

    func canSend(provider: String) -> Bool {
        if provider == "deepseek" { return overrides[provider] == nil && HarnessChat.app != nil }
        return binaryPath(for: provider) != nil
    }

    private func key(_ provider: String, _ id: String) -> String { "\(provider)/\(id)" }

    func isRunning(provider: String, id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return running.contains(key(provider, id))
    }

    // Called only on the chat worker. A button press alone does not prove the turn succeeded.
    func sendHarness(_ info: RemoteSessionInfo, text: String, reader: RemoteSessionReader,
                     report: (String, String?) -> Void) {
        guard canSend(provider: info.provider) else { report("disabled", nil); return }
        let k = key(info.provider, info.id)
        lock.lock()
        let inserted = running.insert(k).inserted
        lock.unlock()
        guard inserted else { report("busy", nil); return }
        defer { lock.lock(); running.remove(k); lock.unlock() }
        func messages() -> [RemoteChatItem] { reader.items(forPath: info.path, provider: info.provider) }
        let count = messages().count
        if let error = HarnessChat.submit(id: info.id, text: text) { report("failed", error); return }
        report("started", nil)
        let end = DispatchTime.now() + timeout
        while DispatchTime.now() < end {
            Thread.sleep(forTimeInterval: 0.8)
            let next = messages().dropFirst(count)
            if let prompt = next.first {
                guard prompt.role == "user", prompt.text == RemoteChatText.truncate(text) else { break }
                if next.dropFirst().first?.role == "assistant" { report("done", nil); return }
            }
        }
        report("failed", "未確認回合結果，請查看 Harness 對話")
    }

    static func arguments(provider: String, id: String, text: String) -> [String]? {
        // A leading space keeps option parsers from treating text that starts with "-" as a flag.
        let t = text.hasPrefix("-") ? " " + text : text
        switch provider {
        case "claude": return ["-p", "--resume", id, "--permission-mode", "acceptEdits", t]
        case "codex": return ["exec", "resume", "--json", id, t]
        case "antigravity": return ["--conversation", id, "--mode", "accept-edits", "-p", t]
        default: return nil
        }
    }

    func start(provider: String, id: String, cwd: String, text: String,
               onLaunch: @escaping @Sendable () -> Void = {},
               onFinish: @escaping @Sendable (Outcome) -> Void) -> StartResult {
        guard let bin = binaryPath(for: provider), let args = Self.arguments(provider: provider, id: id, text: text) else {
            return .unavailable
        }
        let k = key(provider, id)
        guard lock.withLock({ running.insert(k).inserted }) else { return .busy }
        onLaunch()
        run(bin: bin, args: args, provider: provider, cwd: cwd, deadline: .now() + timeout,
            queueTarget: provider == "codex" ? (id, text) : nil) { [self] result in
            _ = lock.withLock { running.remove(k) }
            onFinish(result)
        }
        return .started
    }

    private func run(bin: String, args: [String], provider: String, cwd: String, deadline: DispatchTime,
                     queueTarget: (id: String, text: String)?, onFinish: @escaping @Sendable (Outcome) -> Void) {
        let queueing = provider == "codex" && queueTarget == nil
        let job = Job(codex: provider == "codex")
        let p = job.process
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        var isDir: ObjCBool = false
        let hasWorkspace = !cwd.isEmpty && FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir) && isDir.boolValue
        p.currentDirectoryURL = URL(fileURLWithPath: hasWorkspace ? cwd : home)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (searchDirs + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let timeoutItem = DispatchWorkItem {
            guard job.process.isRunning else { return }
            job.markTimeout()
            job.process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if job.process.isRunning { kill(job.process.processIdentifier, SIGKILL) }
            }
        }
        job.setTimeout(timeoutItem)
        p.terminationHandler = { [self] proc in
            job.cancelTimeout()
            let output = job.finishReading()
            if output.timedOut {
                onFinish(.failed("執行逾時，請先在 Mac 核對對話。"))
            } else if proc.terminationReason == .exit && proc.terminationStatus == 0 {
                onFinish(queueing ? .queued : .done)
            } else if let target = queueTarget, proc.terminationReason == .exit, output.drained,
                      DispatchTime.now() < deadline,
                      Self.rejectedByCodexWriter(id: target.id, stderr: output.stderr, json: output.json) {
                // Keep the same busy slot and deadline. The existing writer owns
                // execution. "queue" only accepts text, and never starts a second resume.
                run(bin: bin, args: ["queue", "--thread", target.id, "--message=" + target.text],
                    provider: provider, cwd: cwd, deadline: deadline, queueTarget: nil, onFinish: onFinish)
            } else if queueing {
                onFinish(.failed("Codex 正在使用這段對話，未確認排隊結果。請先在 Mac 查看原對話。"))
            } else {
                onFinish(.failed(Self.failure(provider: provider, status: proc.terminationStatus,
                                              stderr: output.stderr, json: output.json)))
            }
        }
        do {
            try p.run()
        } catch {
            job.cancelTimeout()
            p.terminationHandler = nil
            job.errPipe.fileHandleForReading.readabilityHandler = nil
            job.eventPipe?.fileHandleForReading.readabilityHandler = nil
            onFinish(.failed(RemoteChatText.oneLine(error.localizedDescription, max: 300)))
            return
        }
        DispatchQueue.global().asyncAfter(deadline: deadline, execute: timeoutItem)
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
        let providers = RemoteChatProvider.all.map {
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
        let providers = provider.map { [$0] } ?? RemoteChatProvider.all
        let n = limit ?? RemoteChatLimits.defaultSessionsPerProvider
        var all: [RemoteSessionInfo] = []
        for p in providers { all.append(contentsOf: catalog.list(provider: p, limit: n)) }
        all.sort { $0.updatedAt > $1.updatedAt }
        var dtos: [RemoteSessionDTO] = []
        let encoder = JSONEncoder()
        var remaining = RemoteChatLimits.maxPageBytes - 1024
        for info in all {
            let dto = RemoteSessionDTO(provider: info.provider, id: info.id, title: info.title, workspace: info.workspace,
                                       updatedAt: info.updatedAt, running: runner.isRunning(provider: info.provider, id: info.id), readOnly: info.readOnly)
            guard let bytes = try? encoder.encode(dto).count, bytes + 1 <= remaining else { break }
            dtos.append(dto)
            remaining -= bytes + 1
        }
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
        if info.readOnly {
            reply(sendResult(reqId, provider, sessionId, "failed", error: "這個桌面對話無法由 agy 接續"))
            return
        }
        if provider == "deepseek" {
            runner.sendHarness(info, text: text, reader: reader) { state, error in
                reply(sendResult(reqId, provider, sessionId, state, error: error))
            }
            return
        }
        let result = runner.start(provider: provider, id: sessionId, cwd: info.cwd, text: text, onLaunch: { [self] in
            reply(sendResult(reqId, provider, sessionId, "started"))
        }, onFinish: { [self] outcome in
            switch outcome {
            case .done: reply(sendResult(reqId, provider, sessionId, "done"))
            case .queued:
                // Older phones understand "done" as a successful CLI exit.
                var receipt = sendResult(reqId, provider, sessionId, "done")
                receipt.queued = true
                reply(receipt)
            case .failed(let error): reply(sendResult(reqId, provider, sessionId, "failed", error: error))
            }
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
