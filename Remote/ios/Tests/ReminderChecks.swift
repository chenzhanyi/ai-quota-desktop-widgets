import Foundation

@main
enum ReminderChecks {
    @MainActor static func main() async throws {
        let store = Reminders()
        let options = ["對話", "提醒"].map { RemoteChoiceDTO(label: $0, description: "", recommended: true) }
        let questions = ["single", "multiple", "text"].map { mode in
            RemoteQuestionDTO(id: mode, header: "", question: mode, mode: mode,
                              options: mode == "text" ? [] : options, allowOther: true)
        }
        func task(_ id: String, _ kind: String = "ask", native: Bool = false, expires: Double? = nil,
                  form: [RemoteQuestionDTO]? = nil) -> RemoteTaskDTO {
            RemoteTaskDTO(id: id, provider: native ? "grok" : "codex", providerTitle: native ? "Grok" : "Codex",
                          kind: kind, source: native ? "原生問卷" : "MCP", session: "", detail: "",
                          questions: form ?? (kind == "ask" ? questions : []), expires: expires,
                          isNativeForm: native, canReplyWhileLocked: !native)
        }
        func feed(_ message: RemoteOutboundMessage) {
            store.receive(try! JSONEncoder().encode(message))
        }
        var sent: [RemoteInboundMessage] = []
        var alerts: [String] = []
        store.send = { sent.append(try JSONDecoder().decode(RemoteInboundMessage.self, from: $0)) }
        store.onNew = { id, provider, kind in alerts.append([id, provider, kind].joined(separator: "/")) }
        let ask = task("a")
        let done = task("d", "done")
        store.setOnline(true)
        feed(.init(kind: "hello", macLocked: false, pending: []))
        feed(.init(kind: "show", task: ask))
        feed(.init(kind: "show", task: ask))
        precondition(alerts == ["a/Codex/ask"] && store.entries[0].answered == 0)
        await store.respond(to: ask)
        precondition(sent.isEmpty)
        store.edit(ask, question: 0, option: 1)
        store.edit(ask, question: 0, text: "另外")
        precondition(store.entries[0].answers[0].selected.isEmpty)
        store.edit(ask, question: 0, option: 0)
        store.edit(ask, question: 1, option: 1)
        store.edit(ask, question: 1, option: 0)
        store.edit(ask, question: 1, text: "對話")
        store.edit(ask, question: 2, text: "  確認  ")
        precondition(!store.canSend(store.entries[0]))
        store.edit(ask, question: 1, text: " 其他 ")
        store.edit(ask, question: 2, text: String(repeating: "好", count: 501))
        precondition(!store.canSend(store.entries[0]))
        store.edit(ask, question: 2, text: "  確認  ")
        feed(.init(kind: "show", task: done))
        precondition(store.pendingCount == 1 && store.entries.count == 2 && alerts.last == "d/Codex/done")
        store.setOnline(false)
        await store.respond(to: ask)
        store.setOnline(true)
        await store.respond(to: ask)
        feed(.init(kind: "hello", macLocked: true, allowLockedReplies: false, pending: [ask, done]))
        await store.respond(to: ask)
        precondition(store.entries[0].answered == 3 && sent.isEmpty && alerts.count == 2)
        feed(.init(kind: "lockState", macLocked: true, allowLockedReplies: true))
        await store.respond(to: ask)
        await store.respond(to: ask)
        precondition(sent.count == 1 && sent[0].kind == "submit" && sent[0].taskId == ask.id)
        let answers = sent[0].answers!
        precondition(answers.map(\.id) == questions.map(\.id))
        precondition(answers.map(\.selected) == [[0], [0,1], []])
        precondition(answers.map(\.other) == ["", "其他", "確認"])
        feed(.init(kind: "close", taskId: ask.id, state: "accepted"))
        precondition(store.entries.count == 1 && store.pendingCount == 0)
        await store.respond(to: done)
        precondition(sent.last?.kind == "dismiss")
        let approval = task("p", "approval")
        feed(.init(kind: "show", task: approval))
        await store.respond(to: approval)
        precondition(sent.last?.kind == "decline" && sent.last?.answers == nil)
        feed(.init(kind: "close", taskId: approval.id, state: "uncertain"))
        precondition(store.uncertain)
        let grok = task("g", native: true, form: [questions[1]])
        feed(.init(kind: "hello", macLocked: true, allowLockedReplies: true, pending: [grok]))
        store.edit(grok, question: 0, option: 1)
        store.edit(grok, question: 0, text: "其它")
        precondition(store.entries[0].answers[0].selected.isEmpty)
        store.edit(grok, question: 0, option: 0)
        precondition(store.entries[0].answers[0].other.isEmpty && !store.canSend(store.entries[0]))
        feed(.init(kind: "lockState", macLocked: false))
        await store.respond(to: grok)
        let next = task("g", native: true, form: [questions[0]])
        feed(.init(kind: "show", task: next))
        store.edit(grok, question: 0, option: 1)
        precondition(store.entries[0].answered == 0 && store.entries[0].waitingUntil == nil)
        feed(.init(kind: "show", task: task("old", expires: 1)))
        precondition(store.entries.count == 1 && alerts.count == 3)
        let short = task("short", expires: Date().timeIntervalSince1970 + 0.1)
        feed(.init(kind: "show", task: short))
        precondition(store.pendingCount == 2)
        try await Task.sleep(for: .milliseconds(300))
        precondition(store.entries.map(\.id) == ["g"])
        store.send = { _ in throw CancellationError() }
        store.edit(next, question: 0, option: 0)
        await store.respond(to: next)
        precondition(store.entries[0].warning != nil && store.canSend(store.entries[0]))
        store.reset()
        precondition(store.entries.isEmpty && !store.online && !store.uncertain)
        print("ReminderChecks PASSED")
    }
}
