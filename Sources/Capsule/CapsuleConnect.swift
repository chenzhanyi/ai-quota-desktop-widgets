import Foundation

// Each tool request owns exactly one socket. The client must write its output before acknowledging.
final class OwnerConnection {
    private let peer: Peer
    private var delivered = false
    var ended: (Bool)->Void = { _ in }

    init(_ request: Packet, home: URL, output: @escaping (Packet)throws->Bool) throws {
        let req = try OwnerRequest(request)
        let bytes = try Wire.json(request)
        let token = Wire.token(bytes)
        let dir = try LocalSocket.folder(home)
        peer = try Peer(LocalSocket.create(dir+"/events.sock",server:false))
        peer.onClose = { [weak self] in
            guard let self else { return }
            self.ended(self.delivered)
        }
        peer.onLine = { [weak self] _, data in
            guard let self else { return }
            defer { self.peer.finish() }
            var reply = data
            guard reply.removeValue(forKey:"digest") as? String == token else { return }
            do {
                try req.validate(reply)
                guard try output(reply) else { return }
                self.delivered = true
                if req.event.isInteractive { try self.peer.write(Wire.json(["ack":token])) }
            } catch { return }
        }
        peer.expire(after:(req.event.expires ?? 0)-Wire.now)
        try peer.write(bytes)
    }

    func cancel() { ended = { _ in }; peer.finish() }
    deinit { peer.finish() }
}

enum Connect {
    static var home: URL {
        if let path = ProcessInfo.processInfo.environment["HOME"], path.hasPrefix("/") {
            return URL(fileURLWithPath:path,isDirectory:true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static func write(_ packet: Packet) throws {
        let data = try Wire.json(packet)
        guard data.count < Wire.limit else { throw Wire.Failure.invalid }
        try FileHandle.standardOutput.write(contentsOf:data + Data([10]))
    }

    static func request(_ provider: Service, _ source: String, _ kind: String, _ session: String,
                        _ turn: String, _ item: String, _ id: String, ttl: Int) -> Packet {
        ["provider":provider.rawValue,"source":source,"kind":kind,"device":"local-\(getuid())",
         "thread":session,"turn":turn,"item":item,"request":id,"expires":Int(Wire.now)+ttl]
    }

    static func hook(_ provider: Service, _ data: Packet) throws -> Packet {
        let event = (data["hook_event_name"] ?? data["hookEventName"]) as? String
        let session = try Wire.key(data["session_id"] ?? data["conversationId"])
        let invocation = Wire.id()
        let turn = try Wire.key(data["turn_id"] ?? data["tool_use_id"] ?? invocation)
        if event == "Stop" {
            if provider == .codex {
                guard data["turn_id"] != nil,
                      CodexCompletion.isRootTurn(data,turn:turn),
                      CodexCompletion.hasReply(data["last_assistant_message"])
                else { throw Wire.Failure.invalid }
            }
            guard data["error"] == nil || data["error"] is NSNull || data["error"] as? Bool == false,
                  try !Wire.flag(data,"stop_hook_active"), try Wire.flag(data,"fullyIdle",default:true) else {
                throw Wire.Failure.invalid
            }
            return request(provider,"Hook","done",session,turn,"stop",turn,ttl:15)
        }
        let tool = try Wire.key(data["tool_name"])
        guard let params = data["tool_input"] as? Packet else { throw Wire.Failure.invalid }
        if event == "PreToolUse", provider == .claude, tool == "AskUserQuestion" {
            let id = try Wire.key(data["tool_use_id"])
            guard params.count == 1, let questions = params["questions"] as? [Packet],
                  Set(questions.compactMap { $0["question"] as? String }).count == questions.count else {
                throw Wire.Failure.invalid
            }
            var req = request(provider,"Hook","ask",session,turn,id,id,ttl:280)
            req["questions"] = questions
            return req
        }
        guard event == "PermissionRequest", tool != "AskUserQuestion", provider == .codex || provider == .claude,
              provider != .codex || data["turn_id"] != nil else { throw Wire.Failure.invalid }
        // Only the tool name and operation digest cross the socket.
        let item = try Wire.sha(Wire.json([tool,params] as [Any]))
        var req = try request(provider,"Hook","approval",session,turn,item,Wire.key(data["tool_use_id"] ?? invocation),ttl:55)
        req["tool"] = tool
        return req
    }

    static func hookResult(_ req: Packet, _ reply: Packet) throws -> Packet {
        let event = try OwnerRequest(req).event
        switch (event.kind,reply["action"] as? String) {
        case (.approval,"decline"):
            let decision = ["behavior":"deny","message":"Declined by the user in AIQuota."]
            let result: Packet = ["hookEventName":"PermissionRequest","decision":decision]
            return ["hookSpecificOutput":result]
        case (.ask,"answers") where event.provider == .claude && event.source == "Hook":
            // A submitted questionnaire only. Ordinary permission requests have no allow path.
            let values = try Questionnaire.values(event.questions,reply["answers"])
            var answers = [String:String]()
            for q in event.questions { answers[q.question] = values[q.id]?.joined(separator:", ") }
            let updated: Packet = ["questions":req["questions"] as Any,"answers":answers]
            let result: Packet = ["hookEventName":"PreToolUse","permissionDecision":"allow","updatedInput":updated]
            return ["hookSpecificOutput":result]
        default: return [:]
        }
    }

    static func runHook(_ provider: Service) -> Never {
        do {
            var raw = Data()
            while let block = try FileHandle.standardInput.read(upToCount:65536), !block.isEmpty {
                guard raw.count+block.count <= 1<<20 else { throw Wire.Failure.invalid }
                raw.append(block)
            }
            guard let data = try JSONSerialization.jsonObject(with:raw) as? Packet else { throw Wire.Failure.invalid }
            let req = try hook(provider,data)
            let client = try OwnerConnection(req,home:home) { reply in
                try write(hookResult(req,reply))
                return true
            }
            client.ended = { success in
                if !success { try? write([:]) }
                exit(0)
            }
            withExtendedLifetime(client) { dispatchMain() }
        } catch {
            try? write([:])
            exit(0)
        }
    }
}

final class ToolServer {
    private let provider: Service
    private let session = Wire.id()
    private var calls = [String:OwnerConnection]()
    private var buffer = Data()
    init(_ provider: Service) { self.provider = provider }

    static let tools: [Packet] = {
        func schema(_ properties: Packet, _ required: [String]) -> Packet {
            ["type":"object","properties":properties,"required":required,"additionalProperties":false]
        }
        func text(_ n: Int) -> Packet { ["type":"string","minLength":1,"maxLength":n] }
        let option = schema(["label":text(180),"description":text(512)],["label"])
        let options: Packet = ["type":"array","maxItems":24,"items":option]
        let question = schema(["id":text(80),"header":text(80),"question":text(1024),"options":options,
                               "multi_select":["type":"boolean"],"allow_other":["type":"boolean"]],["id","question"])
        let rows: Packet = ["type":"array","items":question,"minItems":1,"maxItems":12]
        return [
            ["name":"aq_ask","description":"Ask the local user non-secret development questions. Use multi_select for multiple answers and omit options for text. Never authorize tools or collect credentials.",
             "inputSchema":schema(["questions":rows],["questions"])],
            ["name":"aq_done","description":"Notify the local user once when the requested task is complete.",
             "inputSchema":schema([:],[])]
        ]
    }()

    private func toolRequest(_ id: String, _ params: Packet) throws -> Packet {
        guard let args = (params["arguments"] ?? Packet()) as? Packet else { throw Wire.Failure.invalid }
        if params["name"] as? String == "aq_done", args.isEmpty {
            return Connect.request(provider,"MCP","done",session,id,"aq_done",id,ttl:15)
        }
        guard params["name"] as? String == "aq_ask", args.count == 1, let rows = args["questions"] as? [Packet] else {
            throw Wire.Failure.invalid
        }
        for row in rows {
            guard Set(row.keys).isSubset(of:["id","header","question","options","multi_select","allow_other"]),
                  let options = (row["options"] ?? [Packet]()) as? [Packet],
                  options.allSatisfy({ Set($0.keys).isSubset(of:["label","description"]) }) else {
                throw Wire.Failure.invalid
            }
        }
        var req = Connect.request(provider,"MCP","ask",session,id,"aq_ask",id,ttl:600)
        req["questions"] = rows
        return req
    }

    private static func result(_ id: Any, _ body: Packet, failed: Bool = false) throws {
        let row = ["type":"text","text":String(decoding:try Wire.json(body),as:UTF8.self)]
        let result: Packet = ["isError":failed,"content":[row]]
        try Connect.write(["jsonrpc":"2.0","id":id,"result":result])
    }

    private static func response(_ reply: Packet, event: IslandEvent) throws -> Packet {
        switch reply["action"] as? String {
        case "answers": return ["answers":try Questionnaire.values(event.questions,reply["answers"])]
        case "received": return ["delivered":true]
        default: return ["cancelled":true]
        }
    }

    /// A single local call shares the MCP schema and the same confirmed socket reply.
    /// There is deliberately no command-line facility for approving operations.
    func runOnce(_ name: String) -> Never {
        do {
            var arguments = Packet()
            if name == "aq_ask" {
                var data = Data()
                while let next = try FileHandle.standardInput.read(upToCount:65536), !next.isEmpty {
                    guard data.count + next.count < Wire.limit else { throw Wire.Failure.invalid }
                    data.append(next)
                }
                guard let object = try JSONSerialization.jsonObject(with:data) as? Packet else { throw Wire.Failure.invalid }
                arguments = object
            }
            let request = try toolRequest(Wire.id(),["name":name,"arguments":arguments])
            let event = try OwnerRequest(request).event
            let client = try OwnerConnection(request,home:Connect.home) { reply in
                try Connect.write(Self.response(reply,event:event))
                return true
            }
            client.ended = { success in
                if !success { try? Connect.write(["error":"unconfirmed"]) }
                exit(success ? 0 : 1)
            }
            withExtendedLifetime(client) { dispatchMain() }
        } catch {
            try? Connect.write(["error":"invalid_or_unavailable"])
            exit(1)
        }
    }

    private func call(_ id: Any, _ key: String, _ params: Packet) {
        let fail = { try? Self.result(id,["error":"No confirmed answer. Ask in the original conversation. Do not retry automatically."],failed:true) }
        do {
            let req = try toolRequest(key,params)
            let event = try OwnerRequest(req).event
            let client = try OwnerConnection(req,home:Connect.home) { response in
                let body = try Self.response(response,event:event)
                try Self.result(id,body,failed:body["cancelled"] != nil)
                return true
            }
            calls[key] = client
            client.ended = { [weak self] success in
                self?.calls.removeValue(forKey:key)
                if !success { _ = fail() }
            }
        } catch { _ = fail() }
    }

    private func identifier(_ value: Any?) -> String? {
        if let n = Wire.integer(value) { return "n:\(n)" }
        if let s = try? Wire.key(value), s.unicodeScalars.count <= 254 { return "s:"+s }
        return nil
    }

    private func handle(_ msg: Packet) throws {
        let method = msg["method"] as? String
        let params = msg["params"] as? Packet ?? [:]
        guard let id = msg["id"] else {
            if method == "notifications/cancelled", let key = identifier(params["requestId"]) {
                calls.removeValue(forKey:key)?.cancel()
            }
            return
        }
        guard let key = identifier(id), calls[key] == nil else { return }
        let result: Packet
        switch method {
        case "initialize":
            result = ["protocolVersion":"2025-06-18","capabilities":["tools":Packet()],
                      "serverInfo":["name":"aiquota-island","version":"0.1"]]
        case "ping": result = [:]
        case "tools/list": result = ["tools":Self.tools]
        case "tools/call" where calls.count < 32: call(id,key,params); return
        default:
            let error: Packet = ["code":-32601,"message":"Method unavailable"]
            try Connect.write(["jsonrpc":"2.0","id":id,"error":error])
            return
        }
        try Connect.write(["jsonrpc":"2.0","id":id,"result":result])
    }

    private func readInput() throws {
        var bytes = [UInt8](repeating:0,count:8192)
        let n = read(STDIN_FILENO,&bytes,bytes.count)
        if n < 0 && (errno == EINTR || errno == EAGAIN) { return }
        guard n > 0 else { throw Wire.Failure.unavailable }
        buffer.append(bytes,count:n)
        while let end = buffer.firstIndex(of:10) {
            let line = Data(buffer.prefix(upTo:end))
            buffer.removeSubrange(...end)
            try handle(Wire.packet(line))
        }
        if buffer.count >= Wire.limit { throw Wire.Failure.invalid }
    }

    func run() -> Never {
        let input = DispatchSource.makeReadSource(fileDescriptor:STDIN_FILENO,queue:.main)
        input.setEventHandler { [self] in
            do { try readInput() }
            catch {
                for call in calls.values { call.cancel() }
                exit(0)
            }
        }
        input.resume()
        withExtendedLifetime(input) { dispatchMain() }
    }
}
