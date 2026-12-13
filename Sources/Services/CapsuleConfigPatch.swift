import Foundation

/// Only add bytes. Apart from an empty YAML list, the user's original bytes are
/// never overwritten. The undo record needs offsets and lengths, not config values.
struct CapsuleConfigPatch {
    typealias Object = CapsuleFragments.Object
    enum Failure: String, Error { case format, conflict, protectedFile, changed, busy, unavailable, write, interrupted }
    struct Insertion {
        let offset: Int
        let data: Data
        var replacesEmptyList = false
    }
    let fragments: CapsuleFragments
    let client: CapsuleClient
    private static let legacy = ["AIQuota Island.app/Contents/MacOS/Island","island_bridge.py","island_connect.py"]

    func plan(_ file: String, _ original: Data?) throws -> [Insertion] {
        let bytes = original ?? Data()
        guard let text = String(data:bytes,encoding:.utf8), !text.contains("\0") else { throw Failure.format }
        if Self.legacy.contains(where:text.contains) { throw Failure.conflict }
        if file.hasSuffix(".toml") || file.hasSuffix(".yml") {
            let toml = file.hasSuffix(".toml")
            let block = try toml ? fragments.codexTOML() : fragments.deepSeekPatch
            let normalized = text.replacingOccurrences(of:"\r\n",with:"\n")
            let lines = normalized.components(separatedBy:"\n")
            let content = lines.map { $0.trimmingCharacters(in:.whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            if toml && content.contains(where:{ $0.contains(" --hook codex") }) { throw Failure.conflict }
            let key = "aiquota_island"
            let references = content.filter { $0.lowercased().contains(key) }
            if !references.isEmpty || text.contains(" --mcp " + client.rawValue) || text.contains("mcp-aiquota-island") {
                guard references.count == 1, ("\n"+normalized+"\n").contains("\n"+block+"\n") else { throw Failure.conflict }
                // A subsequent property in the same TOML table could disable or redirect the server.
                if toml, let idx = content.firstIndex(of:"[mcp_servers.aiquota_island]"),
                   idx+4 < content.count, !content[idx+4].hasPrefix("[") { throw Failure.conflict }
                return []
            }
            let newline = text.contains("\r\n") ? "\r\n" : "\n"
            let payload = block.replacingOccurrences(of:"\n",with:newline)
            if toml {
                guard !text.contains("\"\"\""), !text.contains("'''"),
                      !content.contains(where:{ $0.range(of:#"^["']?mcp_servers["']?\s*="#, options:.regularExpression) != nil })
                else { throw Failure.format }
            } else if content == ["[]"], let r = bytes.range(of:Data("[]".utf8),options:.backwards),
                      normalized.components(separatedBy:"\n").contains("[]"), !normalized.contains("# []") {
                guard String(decoding:bytes[r.upperBound...],as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
                else { throw Failure.format }
                return [Insertion(offset:r.lowerBound,data:Data(payload.utf8),replacesEmptyList:true)]
            } else {
                // Support comments and ordinary block sequences only. Never evaluate YAML or !!js.
                guard lines.allSatisfy({ $0.isEmpty || $0.hasPrefix("#") || $0.hasPrefix(" ") || $0.hasPrefix("- ") }),
                      content.isEmpty || lines.contains(where:{$0.hasPrefix("- ")}) else { throw Failure.format }
            }
            let prefix = text.isEmpty || text.hasSuffix("\n") ? "" : newline
            return [Insertion(offset:bytes.count,data:Data((prefix+payload+newline).utf8))]
        }
        let command = fragments.shellPath + " --hook " + client.rawValue
        let ag = client == .antigravity
        let isMCP = file.hasSuffix("mcp_config.json")
        let desired: Object = isMCP ? ["mcpServers":["aiquota_island":fragments.mcp(client.rawValue)]]
                                    : fragments.hooks(client.rawValue)
        func json(_ item: Any, pretty: Bool = false) throws -> Data {
            var options: JSONSerialization.WritingOptions = [.sortedKeys,.withoutEscapingSlashes]
            if pretty { options.insert(.prettyPrinted) }
            return try JSONSerialization.data(withJSONObject:item, options:options)
        }
        if bytes.isEmpty {
            return [Insertion(offset:0,data:try json(desired,pretty:true)+Data([10]))]
        }
        guard let object = try? JSONSerialization.jsonObject(with:bytes) as? Object else { throw Failure.format }
        let index = try JSONIndex(bytes)
        var inserts = [Insertion]()
        func add(_ values: Object, to path: [String], empty: Bool) throws {
            guard !values.isEmpty else { return }
            guard let pos = index.ends[path] else { throw Failure.format }
            let body = try json(values).dropFirst().dropLast()
            inserts.append(Insertion(offset:pos,data:Data((empty ? "" : ",").utf8)+body))
        }
        let root = isMCP ? "mcpServers" : ag ? "aiquota-island" : "hooks"
        guard object["disableAllHooks"] as? Bool != true else { throw Failure.conflict }
        if object[root] == nil {
            let normalized = text.replacingOccurrences(of:"\\/",with:"/")
            if normalized.contains(command) || normalized.contains(fragments.executable) || normalized.contains(" --hook " + client.rawValue) { throw Failure.conflict }
            try add(desired,to:[],empty:object.isEmpty)
            return inserts
        }
        guard let current = object[root] as? Object, let expected = desired[root] as? Object else { throw Failure.format }
        if isMCP {
            if let other = current["aiquota_island"] as? Object {
                var info = other
                if info["disabled"] as? Bool == false { info.removeValue(forKey:"disabled") }
                guard NSDictionary(dictionary:info).isEqual(to:fragments.mcp(client.rawValue)) else { throw Failure.conflict }
            } else {
                guard current["aiquota_island"] == nil, !current.values.contains(where:{ ($0 as? Object)?["command"] as? String == fragments.executable })
                else { throw Failure.conflict }
                try add(expected,to:[root],empty:current.isEmpty)
            }
        } else if ag {
            guard NSDictionary(dictionary:current).isEqual(to:expected) else { throw Failure.conflict }
        } else {
            var missing = Object()
            for (event,value) in expected {
                if current[event] == nil { missing[event] = value; continue }
                guard let entries = current[event] as? [Object], let item = (value as? [Object])?.first,
                      let end = index.ends[[root,event]] else { throw Failure.format }
                guard entries.allSatisfy({ $0["hooks"] is [Object] }) else { throw Failure.format }
                let hits = entries.filter { entry in
                    (entry["hooks"] as? [Object])?.contains(where: {
                        let cmd = $0["command"] as? String ?? ""
                        return cmd == command || cmd.contains(" --hook " + client.rawValue)
                    }) == true
                }
                if let existing = hits.first {
                    guard hits.count == 1, NSDictionary(dictionary:existing).isEqual(to:item) else { throw Failure.conflict }
                } else {
                    let data = try Data((entries.isEmpty ? "" : ",").utf8) + json(item)
                    inserts.append(Insertion(offset:end,data:data))
                }
            }
            try add(missing,to:[root],empty:current.isEmpty)
        }
        return inserts
    }

    /// Foundation validates the document. Locate only object/array delimiters to
    /// keep unrelated formatting, large numbers, escaped strings and key order intact.
    private struct JSONIndex {
        var ends = [[String]:Int]()
        init(_ data: Data) throws {
            let b = Array(data)
            var i = 0
            func skip() { while i < b.count && [9,10,13,32].contains(b[i]) { i += 1 } }
            func string() throws -> Range<Int> {
                let start = i
                guard i < b.count, b[i] == 34 else { throw Failure.format }
                i += 1
                while i < b.count && b[i] != 34 { i += b[i] == 92 ? 2 : 1 }
                guard i < b.count else { throw Failure.format }
                i += 1
                return start..<i
            }
            func value(_ path: [String], _ depth: Int) throws {
                skip()
                guard i < b.count, depth <= 64 else { throw Failure.format }
                if b[i] == 34 { _ = try string(); return }
                if b[i] != 123 && b[i] != 91 {
                    let before = i
                    while i < b.count && ![44,93,125].contains(b[i]) { i += 1 }
                    guard i > before else { throw Failure.format }
                    return
                }
                let dict = b[i] == 123
                let close: UInt8 = dict ? 125 : 93
                var keys = Set<String>()
                i += 1
                skip()
                while i < b.count && b[i] != close {
                    var key = ""
                    if dict {
                        let range = try string()
                        guard let decoded = try? JSONDecoder().decode(String.self,from:Data(b[range])),
                              keys.insert(decoded).inserted else { throw Failure.format }
                        key = decoded
                        skip()
                        guard i < b.count, b[i] == 58 else { throw Failure.format }
                        i += 1
                    }
                    try value(depth < 2 ? path + [key] : [],depth+1)
                    skip()
                    if i < b.count && b[i] == 44 { i += 1; skip(); if i < b.count && b[i] == close { throw Failure.format } }
                    else { break }
                }
                guard i < b.count, b[i] == close else { throw Failure.format }
                if depth <= 2 { ends[path] = i }
                i += 1
            }
            try value([],0)
            skip()
            guard i == b.count else { throw Failure.format }
        }
    }
}
