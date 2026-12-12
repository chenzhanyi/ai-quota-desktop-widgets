import Foundation

/// Reads Harness session logs. The balance API and its daily ledger have no per-request token counts.
final class DeepSeekHarnessScanner {
    private let directory: URL
    private struct CachedLog {
        var size: Int
        var modified: Date
        var result: LocalScanResult
    }
    private let cacheLock = NSLock()
    private var cache: [URL: CachedLog] = [:]

    init(home: URL? = nil) {
        let root: URL
        if let home {
            root = home
        } else if let path = ProcessInfo.processInfo.environment["DSH_HOME"], !path.isEmpty {
            root = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dsh", isDirectory: true)
        }
        directory = root.appendingPathComponent("sessions", isDirectory: true)
    }

    func scan() -> LocalScanResult {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        var logs: [URL: URL] = [:]
        // A format migration can leave two generations in the same session directory.
        while let url = files?.nextObject() as? URL {
            let name = url.lastPathComponent
            guard name.range(of: #"^session(?:\.v[0-9]+)?\.jsonl(?:\.zstd)?$"#, options: .regularExpression) != nil else { continue }
            let parent = url.deletingLastPathComponent()
            if let previous = logs[parent], name.compare(previous.lastPathComponent, options: .numeric) != .orderedDescending { continue }
            logs[parent] = url
        }

        cacheLock.lock()
        let prevCache = cache
        cacheLock.unlock()

        var result = LocalScanResult()
        var nextCache: [URL: CachedLog] = [:]
        for url in logs.values.sorted(by: { $0.path < $1.path }) {
            guard let info = try? url.resourceValues(forKeys: keys),
                  info.isRegularFile == true, let size = info.fileSize, let modified = info.contentModificationDate else { continue }
            var entry = prevCache[url]
            if entry?.size != size || entry?.modified != modified {
                if let parsed = try? readLog(url) {
                    entry = CachedLog(size: size, modified: modified, result: parsed)
                }
            }
            // A frame may still be getting written. Keep the previous complete read and retry on refresh.
            guard let entry else { continue }
            nextCache[url] = entry
            result.events.append(contentsOf: entry.result.events)
            result.sessions.append(contentsOf: entry.result.sessions)
        }
        cacheLock.lock()
        cache = nextCache
        cacheLock.unlock()
        return result
    }

    private func readLog(_ url: URL) throws -> LocalScanResult {
        let input: FileHandle
        var decoder: Process?
        let finished = DispatchSemaphore(value: 0)
        if url.pathExtension == "zstd" {
            let process = Process()
            let pipe = Pipe()
            let fm = FileManager.default
            if let zstd = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd"].first(where: fm.isExecutableFile(atPath:)) {
                process.executableURL = URL(fileURLWithPath: zstd)
                process.arguments = ["-dc", "--", url.path]
            } else {
                // Harness Desktop ships a Node runtime with Zstandard support.
                let runtime = "DeepSeek Harness.app/Contents/Resources/runtime/primary-runtime/dependencies/node/bin/node"
                let path = ProcessInfo.processInfo.environment["PATH", default: ""].split(separator: ":").map { "\($0)/node" }
                let candidates = ["/Applications/\(runtime)", "\(NSHomeDirectory())/Applications/\(runtime)", "/opt/homebrew/bin/node", "/usr/local/bin/node"] + path
                guard let node = candidates.first(where: fm.isExecutableFile(atPath:)) else { throw CocoaError(.fileReadUnsupportedScheme) }
                process.executableURL = URL(fileURLWithPath: node)
                process.arguments = ["-e", Self.decodeFrames, "--", url.path]
            }
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            process.terminationHandler = { _ in finished.signal() }
            try process.run()
            decoder = process
            input = pipe.fileHandleForReading
        } else {
            input = try FileHandle(forReadingFrom: url)
        }
        defer { try? input.close() }

        var session = HarnessSession()
        var partialLine = Data()
        while let chunk = try input.read(upToCount: 128 * 1024), !chunk.isEmpty {
            var start = chunk.startIndex
            while let newline = chunk[start...].firstIndex(of: 10) {
                partialLine.append(chunk[start..<newline])
                autoreleasepool { session.read(partialLine) }
                partialLine.removeAll(keepingCapacity: true)
                start = newline + 1
            }
            partialLine.append(chunk[start...])
        }
        if !partialLine.isEmpty { session.read(partialLine) }
        if let decoder {
            finished.wait()
            guard decoder.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        }
        return session.result()
    }

    // Harness appends independent frames. Node's decoder stops after the first frame in its input.
    private static let decodeFrames = """
        const fs = require('node:fs');
        const zlib = require('node:zlib');
        function* frames() {
            let input = fs.readFileSync(process.argv[1]);
            while (input.length) {
                const { buffer, engine } = zlib.zstdDecompressSync(input, { info: true });
                if (!engine.bytesWritten) throw new Error('Incomplete Zstandard frame');
                input = input.subarray(engine.bytesWritten);
                yield buffer;
            }
        }
        require('node:stream/promises').pipeline(frames(), process.stdout).catch(() => { process.exitCode = 1 });
        """
}

private struct HarnessSession {
    private typealias JSON = [String: Any]
    private struct Step: Hashable {
        let turn: Int
        let step: Int
    }
    private var id = ""
    private var workspace = ""
    private var title = ""
    private var firstPrompt = ""
    private var model: String?
    private var createdAt: Date?
    private var isSeeded = false
    private var waitingForSeedEnd = false
    private var inheritedCount = 0
    private var samples: [Step: TokenEventRecord] = [:]
    private var responses: [Step: (date: Date, model: String)] = [:]

    mutating func read(_ line: Data) {
        guard let row = try? JSONSerialization.jsonObject(with: line) as? JSON,
              let type = row["type"] as? String else { return }
        if type == "session" {
            id = row["id"] as? String ?? ""
            workspace = (row["cwd"] as? NSString)?.lastPathComponent ?? ""
            createdAt = Self.date(row["createdAt"])
            isSeeded = row["isSeeded"] as? Bool ?? false
            inheritedCount = row["inheritedEventCount"] as? Int ?? 0
            waitingForSeedEnd = isSeeded && row["inheritedEventCount"] == nil
            return
        }
        guard !id.isEmpty, let data = row["data"] as? JSON else { return }
        switch type {
        case "session/end-seed" where isSeeded:
            // Forks replay their parent's history before the final seed marker.
            samples.removeAll()
            responses.removeAll()
            firstPrompt = ""
            waitingForSeedEnd = false
        case "request/header":
            let config = (data["header"] as? JSON)?["config"] as? JSON
            model = config?["model"] as? String
        case "session/title":
            if let name = data["title"] as? String { title = LocalLogScanner.trimTitle(name) }
        case "user/message":
            if firstPrompt.isEmpty, (data["source"] as? JSON)?["kind"] as? String == "user" {
                let blocks = data["content"] as? [JSON] ?? []
                if let text = blocks.compactMap({ $0["text"] as? String }).first {
                    firstPrompt = LocalLogScanner.trimTitle(text)
                }
            }
        case "assistant/message", "assistant/attempt":
            guard !waitingForSeedEnd, (row["seq"] as? Int ?? 0) >= inheritedCount,
                  let time = Self.date(row["time"]),
                  let turn = data["turn"] as? Int, let step = data["step"] as? Int else { return }
            let key = Step(turn: turn, step: step)
            let source = (data["message"] as? JSON)?["source"] as? JSON
            let modelName = source?["model"] as? String ?? model ?? L("未知模型", "未知模型", "Unknown Model")
            if type == "assistant/message" { responses[key] = (time, modelName) }
            // Each step may repeat usage in stream chunks and in its final message.
            var usage = data["usage"] as? JSON
            if usage == nil, let stream = data["stream"] as? [JSON] {
                for record in stream.reversed() {
                    if let chunk = record["chunk"] as? JSON, chunk["type"] as? String == "usage", let value = chunk["usage"] as? JSON {
                        usage = value
                        break
                    }
                }
            }
            guard let usage else { return }
            let event = TokenEventRecord(
                provider: .deepseek,
                sessionId: id,
                model: modelName,
                timestamp: time,
                inputTokens: usage["inputTokens"] as? Int64 ?? 0,
                cacheCreationTokens: usage["cacheWriteTokens"] as? Int64 ?? 0,
                cacheReadTokens: usage["cacheReadTokens"] as? Int64 ?? 0,
                outputTokens: usage["outputTokens"] as? Int64 ?? 0
            )
            if event.tokens(includeCacheRead: true) > 0 { samples[key] = event }
        default:
            break
        }
    }

    private static func date(_ value: Any?) -> Date? {
        (value as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    func result() -> LocalScanResult {
        var events: [TokenEventRecord] = []
        for (key, var event) in samples {
            if responses[key]?.date != event.timestamp { event.completedResponses = 0 }
            events.append(event)
        }
        for (key, response) in responses where samples[key]?.timestamp != response.date {
            // A final message may arrive after midnight, with usage only on the earlier attempt.
            events.append(TokenEventRecord(provider: .deepseek, sessionId: id, model: response.model,
                                           timestamp: response.date, inputTokens: 0, cacheCreationTokens: 0,
                                           cacheReadTokens: 0, outputTokens: 0))
        }
        events.sort { $0.timestamp < $1.timestamp }
        guard let first = events.first, let last = events.last else { return LocalScanResult() }
        var modelTotals: [String: Int64] = [:]
        let sessionTitle = [title, firstPrompt].first { !$0.isEmpty } ?? L("DeepSeek 會話 \(id.suffix(8))", "DeepSeek 会话 \(id.suffix(8))", "DeepSeek Session \(id.suffix(8))")
        var session = SessionRecord(id: "dsh-\(id)", provider: .deepseek, title: sessionTitle, workspace: workspace,
                                    primaryModel: first.model, startedAt: createdAt ?? first.timestamp, lastActivityAt: last.timestamp,
                                    messageCount: responses.count, inputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 0, outputTokens: 0)
        for event in events {
            modelTotals[event.model, default: 0] += event.tokens(includeCacheRead: true)
            session.addTokens(from: event)
        }
        session.primaryModel = modelTotals.max { $0.value < $1.value }?.key ?? first.model
        return LocalScanResult(events: events, sessions: [session])
    }
}
