import Foundation
import CryptoKit

typealias Packet = [String: Any]

enum Wire {
    enum Failure: Error { case invalid, unavailable, occupied }
    static let limit = 65536
    static var now: Double { Date().timeIntervalSince1970 }
    static func id() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

    static func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes, .sortedKeys])
    }
    static func packet(_ data: Data) throws -> Packet {
        guard data.count < limit, let p = try JSONSerialization.jsonObject(with: data) as? Packet else {
            throw Failure.invalid
        }
        return p
    }
    static func sha(_ bytes: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var result = [UInt8]()
        result.reserveCapacity(64)
        for b in SHA256.hash(data: bytes) {
            result.append(digits[Int(b >> 4)])
            result.append(digits[Int(b & 15)])
        }
        return String(decoding: result, as: UTF8.self)
    }
    // Bind the acknowledgement to exactly the bytes received, including key order.
    static func token(_ line: Data) -> String { sha(Data([91]) + line + Data([93])) }
    static func digest(_ fields: String...) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return sha(try! encoder.encode(fields))
    }
    static func integer(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              !["f","d"].contains(String(cString: n.objCType)) else { return nil }
        return Int(n.stringValue)
    }
    static func flag(_ p: Packet, _ name: String, default fallback: Bool = false) throws -> Bool {
        guard let v = p[name] else { return fallback }
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw Failure.invalid }
        return n.boolValue
    }
    static func key(_ value: Any?) throws -> String {
        guard let s = value as? String, !s.isEmpty, s.unicodeScalars.count <= 256,
              !s.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format })
        else { throw Failure.invalid }
        return s
    }
    static func text(_ value: Any?, _ max: Int, optional: Bool = false) throws -> String {
        guard let s = value as? String, s.unicodeScalars.count <= max, optional || !s.trimmed.isEmpty,
              !s.unicodeScalars.contains(where: { $0.value < 9 || (14...31).contains($0.value) })
        else { throw Failure.invalid }
        return s
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum Questionnaire {
    enum Format { case codex, desktop, claude, deepseek, antigravity, isolated }
    private static let suffix = try! NSRegularExpression(
        pattern: #"^(?:[(（](?:Recommended|推薦|推荐)[）)])|[(（](?:Recommended|推薦|推荐)[）)]$"#,
        options: .caseInsensitive)

    static func parse(_ rows: Any?, as format: Format) throws -> [Question] {
        guard let raw = rows as? [Packet], (1...12).contains(raw.count) else { throw Wire.Failure.invalid }
        var ids = Set<String>()
        let indexed = [.desktop, .claude, .antigravity].contains(format)
        let result = try raw.enumerated().map { i, q -> Question in
            for secret in ["isSecret","is_secret","secret","sensitive"] {
                if try Wire.flag(q,secret) { throw Wire.Failure.invalid }
            }
            guard Set(q.keys).isDisjoint(with: ["command","approval","decision","password"]) else { throw Wire.Failure.invalid }
            let title = try Wire.text(q[format == .desktop ? "title" : "question"],1024)
            let header = try Wire.text(q["header"] ?? "",100,optional:true)
            let id = try Wire.text(q["id"] ?? (indexed ? "q\(i+1)" : ""),128)
            let choices = q["options"] is NSNull ? [] : (q["options"] ?? [])
            guard ids.insert(id).inserted, let items = choices as? [Any], items.count <= 24 else { throw Wire.Failure.invalid }
            var labels = Set<String>()
            let options = try items.map { item -> Choice in
                let object: Packet
                if format == .desktop || format == .antigravity { object = ["label":item] }
                else if let data = item as? Packet { object = data }
                else { throw Wire.Failure.invalid }
                let label = try Wire.text(object["label"],180)
                let detail = try Wire.text(object["description"] ?? "",512,optional:true)
                let visible = suffix.stringByReplacingMatches(in:label,range:NSRange(label.startIndex...,in:label),withTemplate:"").trimmed
                guard !visible.isEmpty, labels.insert(visible).inserted else { throw Wire.Failure.invalid }
                let recommended = try Wire.flag(object,"recommended") || visible != label.trimmed ||
                    title.contains("（推薦\(label)）") || title.contains("（推荐\(label)）")
                return Choice(label:label,description:detail,recommended:recommended)
            }
            let multiple: Bool, other: Bool
            switch format {
            case .codex, .isolated:
                multiple = format == .isolated && id == "parts"
                other = try Wire.flag(q,"isOther")
            case .desktop:
                multiple = false
                other = true
            case .deepseek:
                multiple = try Wire.flag(q,"multi_select")
                other = try Wire.flag(q,"allow_other",default:true)
            case .claude:
                multiple = try Wire.flag(q,"multiSelect")
                other = try Wire.flag(q,"allowOther",default:true)
            case .antigravity:
                guard q["is_multi_select"] != nil else { throw Wire.Failure.invalid }
                multiple = try Wire.flag(q,"is_multi_select")
                other = try Wire.flag(q,"allowOther",default:true)
            }
            guard !multiple || !options.isEmpty else { throw Wire.Failure.invalid }
            return Question(id:id,header:header,question:title,mode:options.isEmpty ? "text" : (multiple ? "multiple" : "single"),
                            options:options,allowOther:other || options.isEmpty)
        }
        guard format != .isolated || ids.contains("parts"),
              try JSONEncoder().encode(result).count <= 23000 else { throw Wire.Failure.invalid }
        return result
    }

    static func values(_ questions: [Question], _ input: Any?) throws -> [String:[String]] {
        guard let rows = input as? [Packet], questions.count == rows.count else { throw Wire.Failure.invalid }
        var values = [String:[String]]()
        for (q,row) in zip(questions,rows) {
            guard row.count == 3, row["id"] as? String == q.id, let selected = row["selected"] as? [Any],
                  selected.count <= q.options.count else { throw Wire.Failure.invalid }
            var picks = Set<Int>()
            for index in selected {
                guard let j = Wire.integer(index), q.options.indices.contains(j), picks.insert(j).inserted else {
                    throw Wire.Failure.invalid
                }
            }
            let other = try Wire.text(row["other"],500,optional:true)
            guard Draft(selected:picks, custom:!other.isEmpty, text:other).valid(q) else { throw Wire.Failure.invalid }
            values[q.id] = picks.sorted().map { q.options[$0].label } + (other.isEmpty ? [] : [other])
        }
        return values
    }
}

struct OwnerRequest {
    let event: IslandEvent
    let claim: String
    let watchID: String?

    init(_ data: Packet, ticket: String = Wire.id()) throws {
        guard let provider = Service(rawValue:data["provider"] as? String ?? ""),
              let source = data["source"] as? String, ["MCP","Hook","隔離測試"].contains(source),
              provider != .grok || source == "MCP",
              let kind = TaskKind(rawValue:data["kind"] as? String ?? ""), kind != .notice,
              let end = Wire.integer(data["expires"]), Double(end) > Wire.now, Double(end) <= Wire.now+1801 else {
            throw Wire.Failure.invalid
        }
        let device = try Wire.key(data["device"]), thread = try Wire.key(data["thread"])
        let turn = try Wire.key(data["turn"]), item = try Wire.key(data["item"]), request = try Wire.key(data["request"])
        claim = Wire.digest(provider.rawValue,source,device,thread,turn,item,request)
        let isHook = source == "Hook" && kind == .ask
        watchID = isHook ? Wire.digest(provider.rawValue,thread,"ask",item) : nil
        var e = IslandEvent(id:ticket,provider:provider,kind:kind,source:source,
                            session:String(Wire.digest(provider.rawValue,thread).prefix(8)),expires:Double(end))
        switch kind {
        case .ask:
            guard !isHook || provider == .claude else { throw Wire.Failure.invalid }
            let isolated = source == "隔離測試" && provider == .codex
            e.questions = try Questionnaire.parse(data["questions"],as:isHook ? .claude : (isolated ? .isolated : .deepseek))
        case .approval:
            guard source == "Hook", provider == .codex || provider == .claude else { throw Wire.Failure.invalid }
            e.detail = try Wire.key(data["tool"]) + "  ·  " + item.prefix(10) + "\n拒絕會結束本次操作。若要檢視完整參數或允許，請回原程式。"
        default: break
        }
        event = e
    }

    func validate(_ response: Packet) throws {
        guard !event.expired, let action = response["action"] as? String else { throw Wire.Failure.invalid }
        switch (event.kind,action) {
        case (.approval,"decline"), (.done,"received"), (.approval,"defer"), (.ask,"defer"):
            guard response.count == 1 else { throw Wire.Failure.invalid }
        case (.ask,"answers"):
            guard response.count == 2 else { throw Wire.Failure.invalid }
            _ = try Questionnaire.values(event.questions,response["answers"])
        default: throw Wire.Failure.invalid
        }
    }
}
