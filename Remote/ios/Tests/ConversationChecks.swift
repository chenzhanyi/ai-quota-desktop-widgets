import Foundation

@main
enum ConversationChecks {
    @MainActor static func main() async throws {
        let chats = Conversations()
        var sent = [RemoteInboundMessage]()
        chats.send = { sent.append(try JSONDecoder().decode(RemoteInboundMessage.self, from: $0)) }

        @MainActor func next(_ kind: String) async -> RemoteInboundMessage {
            for _ in 0..<100 where sent.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
            precondition(sent.first?.kind == kind, "Expected \(kind)")
            return sent.removeFirst()
        }

        let session = RemoteSessionDTO(provider: "codex", id: "abc", title: "示範", workspace: "測試", updatedAt: 50, running: false)
        let key = session.conversationKey
        let caps = RemoteOutboundMessage(kind: "caps", commandsEnabled: true, providers: [
            RemoteProviderCap(id: "codex", title: "Codex", canSend: true)
        ])
        func history(_ id: String?, _ indices: Range<Int>, total: Int) -> RemoteOutboundMessage {
            .init(kind: "messages", reqId: id, provider: key.provider, sessionId: key.id,
                  items: indices.map { .init(i: $0, role: "user", text: "提問 \($0)", ts: nil) },
                  from: indices.lowerBound, total: total, running: false)
        }
        func result(_ id: String?, _ state: String) -> RemoteOutboundMessage {
            .init(kind: "sendResult", state: state, reqId: id, provider: key.provider, sessionId: key.id)
        }
        chats.setOnline(true)
        let oldList = await next("sessions.list")
        chats.refresh()
        let list = await next("sessions.list")
        chats.receive(.init(kind: "sessions", reqId: oldList.reqId, sessions: [session]))
        precondition(chats.loading && chats.sessions.isEmpty)
        chats.receive(.init(kind: "sessions", reqId: list.reqId, sessions: [session]))
        precondition(chats.sessions == [session] && !chats.loading)
        chats.open(key)
        let first = await next("session.open")
        chats.receive(history(first.reqId, 3..<6, total: 6))
        precondition(chats.page(key).first == 3 && !chats.submit("請整理", to: key))

        chats.open(key, older: true)
        let older = await next("session.open")
        chats.open(key)
        let latest = await next("session.open")
        precondition(older.before == 3 && latest.knownTotal == 6)
        chats.receive(history(latest.reqId, 4..<7, total: 7))
        chats.receive(history(older.reqId, 0..<3, total: 6))
        precondition(chats.page(key).items.map(\.i) == Array(0..<7) && chats.page(key).total == 7)

        chats.open(key)
        let poll = await next("session.open")
        chats.receive(.init(kind: "messages", reqId: poll.reqId, provider: key.provider, sessionId: key.id,
                            items: [], total: 7, unchanged: true, running: false))
        precondition(chats.page(key).items.count == 7)
        chats.receive(try JSONEncoder().encode(caps))
        precondition(!chats.submit("   ", to: key) && !chats.submit(String(repeating: "a", count: 4001), to: key))
        chats.open(key)
        let idle = await next("session.open")
        precondition(chats.submit(" 提問 7 ", to: key))
        let command = await next("session.send")
        precondition(command.text == "提問 7" && !chats.submit("不可重送", to: key))
        chats.receive(result("bad", "done"))
        precondition(chats.page(key).sending)
        chats.receive(result(command.reqId, "started"))
        chats.receive(history(idle.reqId, 4..<7, total: 7))
        precondition(chats.page(key).running)
        chats.receive(result(command.reqId, "done"))
        let done = await next("session.open")
        precondition(done.knownTotal == nil && chats.page(key).pendingText == nil)
        chats.receive(history(done.reqId, 5..<8, total: 8))
        precondition(chats.page(key).items.count == 8)
        chats.open(key, force: true)
        let shrink = await next("session.open")
        chats.receive(history(shrink.reqId, 1..<3, total: 3))
        precondition(chats.page(key).items.map(\.i) == [1, 2])

        precondition(chats.submit("請整理", to: key))
        let failed = await next("session.send")
        chats.receive(result(failed.reqId, "failed"))
        precondition(chats.page(key).pendingText == "請整理" && chats.page(key).sendError != nil)
        _ = await next("session.open")
        chats.setOnline(false)
        precondition(!chats.submit("不能傳送", to: key))
        chats.setOnline(true)
        let update = await next("sessions.list")
        precondition(!chats.submit("預設唯讀", to: key))
        var readOnly = session
        readOnly.readOnly = true
        chats.receive(.init(kind: "sessions", reqId: update.reqId, sessions: [readOnly]))
        chats.receive(caps)
        precondition(!chats.submit("唯讀", to: key) && sent.isEmpty)
        chats.reset()
        precondition(chats.sessions.isEmpty && chats.page(key).items.isEmpty && !chats.online)
        print("iOS conversations: permissions, pagination, request matching and delivery checks passed")
    }
}
