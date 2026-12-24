import Foundation

// Run via ./test.sh.
@main
enum DeepSeekHarnessScannerTests {
    static func main() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = home.appendingPathComponent("sessions/workspace/example")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }

        let log = directory.appendingPathComponent("session.v4.jsonl")
        let records = #"""
        {"type":"session","id":"example","cwd":"/test/Example","createdAt":100000,"isSeeded":true}
        {"type":"assistant/message","seq":0,"time":90000,"data":{"turn":0,"step":0,"usage":{"inputTokens":999}}}
        {"type":"session/end-seed","seq":1,"time":100000,"data":{}}
        {"type":"user/message","seq":2,"time":100000,"data":{"source":{"kind":"user"},"content":[{"text":"Check totals"}]}}
        {"type":"request/header","seq":3,"time":100000,"data":{"header":{"config":{"model":"deepseek-flash"}}}}
        {"type":"assistant/attempt","seq":4,"time":101000,"data":{"turn":1,"step":0,"stream":[{"chunk":{"type":"usage","usage":{"inputTokens":1}}}]}}
        {"type":"assistant/message","seq":5,"time":102000,"data":{"turn":1,"step":0,"usage":{"inputTokens":12,"outputTokens":5,"cacheReadTokens":30,"cacheWriteTokens":2},"stream":[{"chunk":{"type":"usage","usage":{"inputTokens":12}}}]}}
        {"type":"assistant/message","seq":6,"time":86502000,"data":{"turn":2,"step":0,"message":{"source":{"model":"deepseek-v4-pro"}},"stream":[{"chunk":{"type":"usage","usage":{"inputTokens":3,"outputTokens":2}}}]}}
        """#
        try records.write(to: log, atomically: true, encoding: .utf8)
        try records.write(to: directory.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        let scanner = DeepSeekHarnessScanner(home: home)
        let result = scanner.scan()
        precondition(result.sessions.count == 1 && result.events.count == 2)
        let session = result.sessions[0]
        precondition(session.provider == .deepseek && session.title == "Check totals" && session.workspace == "Example")
        precondition(session.messageCount == 2 && session.primaryModel == "deepseek-flash")
        precondition(session.inputTokens == 15 && session.outputTokens == 7)
        precondition(session.cacheReadTokens == 30 && session.cacheCreationTokens == 2)
        precondition(session.tokens(includeCacheRead: true) == 54 && session.tokens(includeCacheRead: false) == 24)
        precondition(result.events.map(\.model) == ["deepseek-flash", "deepseek-v4-pro"])
        precondition(result.events.map(\.timestamp) == [Date(timeIntervalSince1970: 102), Date(timeIntervalSince1970: 86502)])
        precondition(scanner.scan().events == result.events)

        let renamed = records + "\n" + #"{"type":"session/title","seq":7,"time":86503000,"data":{"title":"Updated title"}}"#
        try renamed.write(to: log, atomically: true, encoding: .utf8)
        precondition(scanner.scan().sessions.first?.title == "Updated title")
        var lines = BoundedJSONLines(limit: 8)
        var seen: [String] = []
        for part in ["12345678", "9", "abc\nok\nlast"] {
            lines.append(Data(part.utf8)) { seen.append(String(decoding: $0, as: UTF8.self)) }
        }
        precondition(seen == ["ok"] && lines.committed == 16 && lines.finalLine == Data("last".utf8))
        func frame(_ text: String) -> Data {
            let body = Data(text.utf8)
            let n = body.count << 3 | 1
            return Data([0x28,0xb5,0x2f,0xfd,0,0x58,UInt8(n & 255),UInt8(n >> 8 & 255),UInt8(n >> 16)]) + body
        }
        let compressed = directory.appendingPathComponent("session.v5.jsonl.zstd")
        let frames = frame(records + "\n") + frame(#"{"type":"session/title","data":{"title":"Compressed"}}"#)
        try frames.write(to: compressed)
        precondition(scanner.scan().sessions.first?.title == "Compressed")
        try frames.dropLast().write(to: compressed)
        precondition(scanner.scan().sessions.first?.title == "Compressed")
        precondition(DeepSeekHarnessScanner(home: home).scan().sessions.isEmpty)
        try fm.removeItem(at: directory)
        precondition(scanner.scan().sessions.isEmpty)
    }
}
