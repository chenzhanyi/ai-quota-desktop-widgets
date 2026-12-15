import Combine
import Foundation

struct ReminderEntry: Identifiable {
    let task: RemoteTaskDTO
    var id: String { task.id }
    var answers: [RemoteAnswerDTO]
    var waitingUntil: Date?
    var warning: String?

    init(_ task: RemoteTaskDTO) {
        self.task = task
        answers = task.questions.map { RemoteAnswerDTO(id: $0.id, selected: [], other: "") }
    }

    var action: String {
        switch task.kind {
        case "approval": return "decline"
        case "ask" where !task.questions.isEmpty: return "submit"
        default: return "dismiss"
        }
    }

    var submission: [RemoteAnswerDTO] {
        answers.map { .init(id: $0.id, selected: $0.selected, other: $0.other.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    var answered: Int { submission.filter { !$0.selected.isEmpty || !$0.other.isEmpty }.count }

    var validationError: String? {
        for (question, answer) in zip(task.questions, submission) where !answer.other.isEmpty {
            if answer.other.unicodeScalars.count > 500 { return "每題回答最多 500 個字元。" }
            if question.options.contains(where: { $0.label.trimmingCharacters(in: .whitespacesAndNewlines) == answer.other }) {
                return "回答與選項相同，請直接點選該選項。"
            }
        }
        return nil
    }
}

@MainActor
final class Reminders: ObservableObject {
    var send: ((Data) async throws -> Void)?
    var onNew: ((_ id: String, _ provider: String, _ kind: String) -> Void)?
    @Published private(set) var entries: [ReminderEntry] = []
    @Published private(set) var online = false
    @Published private(set) var macLocked: Bool?
    @Published private(set) var allowLockedReplies = false
    @Published var uncertain = false
    private var timer: Task<Void, Never>?
    var pendingCount: Int { entries.filter { $0.task.kind != "done" }.count }

    func setOnline(_ online: Bool) {
        if self.online != online || !online {
            macLocked = nil
            allowLockedReplies = false
        }
        self.online = online
        updateDeadlines()
    }

    func reset() {
        entries = []
        uncertain = false
        setOnline(false)
    }

    func receive(_ data: Data) {
        if let message = try? JSONDecoder().decode(RemoteOutboundMessage.self, from: data) { receive(message) }
    }

    func receive(_ message: RemoteOutboundMessage) {
        switch message.kind {
        case "hello", "lockState":
            macLocked = message.macLocked
            allowLockedReplies = message.allowLockedReplies == true
            if message.kind == "hello" {
                var ids = Set<String>()
                entries = (message.pending ?? []).filter { ids.insert($0.id).inserted }.map(entry)
            }
            for i in entries.indices where blocked(entries[i]) { entries[i].waitingUntil = nil }
        case "show":
            guard let task = message.task else { return }
            let fresh = !entries.contains { $0.id == task.id }
            let next = entry(task)
            entries.removeAll { $0.id == task.id }
            entries.insert(next, at: 0)
            updateDeadlines()
            if fresh, entries.first?.id == task.id {
                onNew?(task.id, task.providerTitle.isEmpty ? task.provider : task.providerTitle, task.kind)
            }
            return
        case "close":
            if message.state == "uncertain", entries.contains(where: { $0.id == message.taskId && $0.waitingUntil != nil }) {
                uncertain = true
            }
            entries.removeAll { $0.id == message.taskId }
        default: return
        }
        updateDeadlines()
    }

    // A Grok form can advance to a new question without changing its task ID.
    private func entry(_ task: RemoteTaskDTO) -> ReminderEntry {
        entries.first { $0.task == task } ?? ReminderEntry(task)
    }

    private func updateDeadlines() {
        timer?.cancel()
        let now = Date()
        entries.removeAll { ($0.task.expires ?? .infinity) <= now.timeIntervalSince1970 }
        var next = Date.distantFuture
        for i in entries.indices {
            if let expiry = entries[i].task.expires { next = min(next, Date(timeIntervalSince1970: expiry)) }
            if let timeout = entries[i].waitingUntil {
                if timeout > now { next = min(next, timeout) }
                else {
                    entries[i].waitingUntil = nil
                    entries[i].warning = "未收到確認，請先在 Mac 核對結果。"
                }
            }
        }
        guard next < .distantFuture else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(next.timeIntervalSinceNow)) } catch { return }
            self?.updateDeadlines()
        }
    }

    func blocked(_ entry: ReminderEntry) -> Bool {
        entry.action != "dismiss" && macLocked == true &&
            (entry.task.isNativeForm || !entry.task.canReplyWhileLocked || !allowLockedReplies)
    }

    func canSend(_ entry: ReminderEntry) -> Bool {
        online && macLocked != nil && !blocked(entry) && entry.waitingUntil == nil &&
        (entry.task.expires ?? .infinity) > Date().timeIntervalSince1970 &&
        (entry.action != "submit" || (entry.answered == entry.answers.count && entry.validationError == nil))
    }

    func edit(_ task: RemoteTaskDTO, question i: Int, option: Int? = nil, text: String = "") {
        guard let index = entries.firstIndex(where: { $0.task == task && $0.waitingUntil == nil }),
              task.questions.indices.contains(i) else { return }
        let q = task.questions[i]
        var picks = Set(entries[index].answers[i].selected)
        var other = entries[index].answers[i].other
        let exclusive = q.mode != "multiple" || (task.provider == "grok" && task.isNativeForm)
        if let option {
            guard q.options.indices.contains(option) else { return }
            if exclusive { other = "" }
            if q.mode != "multiple" { picks = [option] }
            else if !picks.insert(option).inserted { picks.remove(option) }
        } else {
            guard q.allowOther else { return }
            other = text
            if exclusive && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { picks = [] }
        }
        entries[index].answers[i] = .init(id: q.id, selected: picks.sorted(), other: other)
    }

    func respond(to task: RemoteTaskDTO) async {
        guard let send, let i = entries.firstIndex(where: { $0.task == task }), canSend(entries[i]) else { return }
        let entry = entries[i]
        let message = RemoteInboundMessage(kind: entry.action, taskId: task.id,
                                           answers: entry.action == "submit" ? entry.submission : nil)
        let deadline = Date().addingTimeInterval(task.isNativeForm ? 55 : 20)
        entries[i].waitingUntil = deadline
        entries[i].warning = nil
        updateDeadlines()
        do { try await send(JSONEncoder().encode(message)) }
        catch {
            guard let index = entries.firstIndex(where: { $0.id == task.id && $0.waitingUntil == deadline }) else { return }
            entries[index].waitingUntil = nil
            entries[index].warning = "連線中斷，請在 Mac 核對結果。"
        }
    }
}
