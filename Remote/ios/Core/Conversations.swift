import Combine
import Foundation

struct ConversationKey: Hashable {
    let provider: String
    let id: String
}

extension RemoteSessionDTO {
    var conversationKey: ConversationKey { ConversationKey(provider: provider, id: id) }
}

struct ConversationPage {
    var items: [RemoteChatItem] = []
    var total: Int?
    var running = false
    var loading = false
    var loadingOlder = false
    var readError: String?
    var sendError: String?
    var sending = false
    var started = false
    var pendingText: String?
    var pendingFrom = 0
    var first: Int { items.first?.i ?? 0 }

    mutating func merge(_ message: RemoteOutboundMessage, older: Bool) {
        if let error = message.error {
            readError = error == "session not found" ? "Mac 上已找不到這個對話。" : error
            return
        }
        guard let count = message.total, count >= 0 else { return }
        let page = message.items ?? []
        if message.unchanged != true {
            let start = message.from ?? page.first?.i ?? 0
            guard start >= 0, count - start >= page.count,
                  page.enumerated().allSatisfy({ $0.element.i == start + $0.offset }) else { return }
            if older {
                // Keep the current page's total and running status when history arrives late.
                guard page.last?.i == first - 1, count >= first else { return }
                items.insert(contentsOf: page, at: 0)
                readError = nil
                return
            }
            guard count == 0 ? page.isEmpty : page.last?.i == count - 1 else { return }
            if let total, count >= total, start <= total {
                items.removeAll { $0.i >= start }
                items += page
            } else {
                items = page
                loadingOlder = false
            }
            if let text = pendingText, page.contains(where: {
                $0.role == "user" && $0.i >= pendingFrom && $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == text
            }) {
                pendingText = nil
                sendError = nil
            }
            total = count
        }
        readError = nil
        running = message.running == true
        if !running && pendingText == nil { sending = false }
    }
}

@MainActor
final class Conversations: ObservableObject {
    var send: ((Data) async throws -> Void)?
    @Published private(set) var online = false
    @Published private(set) var sessions: [RemoteSessionDTO] = []
    @Published private(set) var listError: String?
    @Published private(set) var loading = false
    @Published private var pages: [ConversationKey: ConversationPage] = [:]
    @Published private var providers: [RemoteProviderCap] = []
    @Published private var commandsEnabled = false

    private enum Request: Hashable {
        case list, latest(ConversationKey), older(ConversationKey), command(ConversationKey)
    }
    private var requests: [Request: String] = [:]

    func setOnline(_ online: Bool) {
        guard self.online != online else { return }
        self.online = online
        if online { refresh(); return }
        commandsEnabled = false
        providers = []
        loading = false
        // Keep the ID of an in-flight command for a late receipt. Never replay it.
        requests = requests.filter { if case .command = $0.key { return true }; return false }
        for key in pages.keys {
            pages[key]?.loading = false
            pages[key]?.loadingOlder = false
        }
    }

    func reset() {
        setOnline(false)
        requests.removeAll()
        sessions = []
        pages = [:]
        listError = nil
    }

    func providerName(_ id: String) -> String {
        if let title = providers.first(where: { $0.id == id })?.title { return title }
        return ["codex": "Codex", "claude": "Claude Code", "deepseek": "DeepSeek", "antigravity": "Antigravity"][id] ?? id
    }

    func page(_ key: ConversationKey) -> ConversationPage { pages[key] ?? ConversationPage() }

    func readOnlyReason(_ key: ConversationKey) -> String? {
        guard online else { return "Mac 離線，連線後可繼續對話。" }
        guard let session = sessions.first(where: { $0.conversationKey == key }), !session.readOnly else {
            return "此對話僅供閱讀。"
        }
        guard commandsEnabled else { return "如需傳送，請在 Mac 開啟「允許手機傳送文字指令」。" }
        guard providers.contains(where: { $0.id == key.provider && $0.canSend }) else {
            return "Mac 上的 \(providerName(key.provider)) 目前無法接續對話。"
        }
        return nil
    }

    func refresh() {
        guard online else { return }
        loading = true
        listError = nil
        request(.list, RemoteInboundMessage(kind: "sessions.list", reqId: UUID().uuidString, limit: 30))
    }

    func open(_ key: ConversationKey, older: Bool = false, force: Bool = false) {
        guard online else { return }
        var current = page(key)
        if older {
            guard !current.loadingOlder, current.first > 0 else { return }
            current.loadingOlder = true
        } else {
            guard force || !current.loading else { return }
            current.loading = true
        }
        current.readError = nil
        pages[key] = current
        request(older ? .older(key) : .latest(key), RemoteInboundMessage(
            kind: "session.open", reqId: UUID().uuidString, provider: key.provider, sessionId: key.id,
            before: older ? current.first : nil, limit: 30, knownTotal: older || force ? nil : current.total))
    }

    @discardableResult
    func submit(_ draft: String, to key: ConversationKey) -> Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard readOnlyReason(key) == nil, !text.isEmpty, text.count <= 4000,
              var current = pages[key], let total = current.total, !current.sending, !current.running,
              current.readError == nil else { return false }
        current.sendError = nil
        current.sending = true
        current.started = false
        current.pendingText = text
        current.pendingFrom = total
        pages[key] = current
        request(.command(key), RemoteInboundMessage(kind: "session.send", reqId: UUID().uuidString,
                                                    provider: key.provider, sessionId: key.id, text: text))
        return true
    }

    private func request(_ request: Request, _ payload: RemoteInboundMessage) {
        guard let id = payload.reqId else { return }
        requests[request] = id
        Task {
            guard online, requests[request] == id else {
                fail(request, id: id)
                return
            }
            do {
                guard let send else { throw URLError(.notConnectedToInternet) }
                try await send(JSONEncoder().encode(payload))
            } catch {
                fail(request, id: id)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in
            self?.fail(request, id: id)
        }
    }

    private func fail(_ request: Request, id: String) {
        guard requests[request] == id else { return }
        let message = "未收到 Mac 回應，請確認連線後重新整理。"
        switch request {
        case .list:
            loading = false
            listError = message
        case .latest(let key):
            pages[key]?.loading = false
            pages[key]?.readError = message
        case .older(let key):
            pages[key]?.loadingOlder = false
            pages[key]?.readError = message
        case .command(let key):
            guard pages[key]?.sending == true, pages[key]?.started != true else { return }
            pages[key]?.sending = false
            pages[key]?.sendError = "未確認傳送結果，請先核對原對話再決定是否重送。"
            return
        }
        requests[request] = nil
    }

    func receive(_ data: Data) {
        if let message = try? JSONDecoder().decode(RemoteOutboundMessage.self, from: data) { receive(message) }
    }

    func receive(_ message: RemoteOutboundMessage) {
        guard online else { return }
        if message.kind == "caps" {
            providers = message.providers ?? []
            commandsEnabled = message.commandsEnabled == true
            return
        }
        guard let id = message.reqId else { return }
        if message.kind == "sessions", requests[.list] == id {
            requests[.list] = nil
            loading = false
            listError = message.error
            if let list = message.sessions { sessions = list }
            return
        }
        guard let provider = message.provider, let session = message.sessionId else { return }
        let key = ConversationKey(provider: provider, id: session)
        guard var current = pages[key] else { return }
        if message.kind == "messages" {
            let older = requests[.older(key)] == id
            let request: Request = older ? .older(key) : .latest(key)
            guard requests[request] == id else { return }
            requests[request] = nil
            if older { current.loadingOlder = false } else { current.loading = false }
            current.merge(message, older: older)
            if !current.loadingOlder { requests[.older(key)] = nil }
            pages[key] = current
        } else if message.kind == "sendResult", requests[.command(key)] == id {
            current.loading = false
            switch message.state {
            case "started":
                requests[.latest(key)] = nil
                current.started = true
                current.running = true
                current.sending = true
                current.sendError = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 630) { [weak self] in
                    guard let self, self.requests[.command(key)] == id, self.pages[key]?.sending == true else { return }
                    self.pages[key]?.started = false
                    self.pages[key]?.running = false
                    self.fail(.command(key), id: id)
                }
                pages[key] = current
                return
            case "done":
                current.pendingText = nil
                current.sendError = nil
            case "disabled": current.sendError = "Mac 已停用手機文字指令。"
            case "busy": current.sendError = "此對話已有指令執行中。"
            case "failed": current.sendError = message.error ?? "傳送失敗。"
            default: return
            }
            requests[.command(key)] = nil
            current.running = false
            current.sending = false
            pages[key] = current
            open(key, force: true)
        }
    }
}
