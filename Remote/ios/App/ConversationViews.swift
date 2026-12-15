import SwiftUI

struct ConversationListView: View {
    @ObservedObject var store: Conversations
    let icons: [String: CGImage]
    @State private var search = ""

    private var matches: [RemoteSessionDTO] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        return store.sessions.filter { session in
            let text = "\(session.title) \(session.workspace) \(store.providerName(session.provider))"
            return terms.allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
        }
    }

    var body: some View {
        NavigationStack {
            let rows = matches
            List {
                if !store.online { Label("Mac 離線", systemImage: "wifi.slash").foregroundStyle(.secondary) }
                if let error = store.listError { Text(error).foregroundStyle(.secondary) }
                if rows.isEmpty {
                    if store.loading {
                        ProgressView("正在讀取對話…")
                    } else if !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else if store.online && store.listError == nil {
                        ContentUnavailableView("沒有近期對話", systemImage: "bubble.left.and.bubble.right",
                            description: Text("先在 Mac 的開發工具開啟對話，再下拉重新整理。"))
                    }
                }
                group("執行中", sessions: rows.filter(isRunning))
                group("最近對話", sessions: rows.filter { !isRunning($0) })
            }
            .searchable(text: $search, prompt: "搜尋對話、專案或平台")
            .navigationTitle("對話")
            .navigationDestination(for: ConversationKey.self) { key in
                ConversationView(store: store, key: key)
            }
            .refreshable { store.refresh() }
        }
    }

    private func isRunning(_ session: RemoteSessionDTO) -> Bool {
        let page = store.page(session.conversationKey)
        return page.total == nil ? session.running : page.running
    }

    @ViewBuilder
    private func group(_ title: String, sessions: [RemoteSessionDTO]) -> some View {
        if !sessions.isEmpty {
            Section(title) {
                ForEach(sessions, id: \.conversationKey) { session in
                    NavigationLink(value: session.conversationKey) {
                        HStack(spacing: 12) {
                            if let icon = icons[session.provider] {
                                ProviderIcon(image: icon, size: 38)
                            } else {
                                Image(systemName: "chevron.left.forwardslash.chevron.right")
                                    .font(.callout.bold())
                                    .foregroundStyle(.tint)
                                    .frame(width: 38, height: 38)
                                    .background(.tint.opacity(0.12), in: Circle())
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(session.title.isEmpty ? "未命名對話" : session.title)
                                    .font(.headline).lineLimit(2)
                                HStack(spacing: 5) {
                                    if session.readOnly { Image(systemName: "lock").accessibilityLabel("唯讀") }
                                    Text([store.providerName(session.provider), session.workspace]
                                        .filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                                    Spacer()
                                    Text(Date(timeIntervalSince1970: TimeInterval(session.updatedAt)), style: .relative)
                                        .lineLimit(1)
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .accessibilityIdentifier("chat-session-\(session.id)")
                }
            }
        }
    }
}

private struct ConversationView: View {
    @ObservedObject var store: Conversations
    let key: ConversationKey
    @State private var draft = ""
    @State private var atBottom = true
    private var page: ConversationPage { store.page(key) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 18) {
                    if page.first > 0 {
                        Button(page.loadingOlder ? "載入中…" : "載入更早訊息") { store.open(key, older: true) }
                            .disabled(!store.online || page.loadingOlder)
                    }
                    if let error = page.readError { Text(error).foregroundStyle(.secondary) }
                    if page.loading && page.total == nil { ProgressView("正在讀取訊息…") }
                    if page.total == 0 { ContentUnavailableView("還沒有訊息", systemImage: "bubble.left") }
                    ForEach(page.items, id: \.i) { item in
                        message(item.text, role: item.role)
                            .accessibilityIdentifier("chat-message-\(item.i)")
                    }
                    if let pending = page.pendingText, page.sending {
                        message(pending, role: "user").opacity(0.65)
                    }
                    if page.sending || page.running {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(page.running ? "執行中" : "等待 Mac 確認").foregroundStyle(.secondary)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { atBottom = true }.onDisappear { atBottom = false }
                }
                .padding()
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: page.total) { old, _ in
                if atBottom || old == nil { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: page.pendingText) { _, text in
                if text != nil { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .navigationTitle(store.sessions.first { $0.conversationKey == key }?.title ?? store.providerName(key.provider))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .toolbar {
            Button("重新整理", systemImage: "arrow.clockwise") { store.open(key, force: true) }
                .disabled(!store.online || page.loading)
        }
        .safeAreaInset(edge: .bottom) { composer }
        .task(id: store.online) {
            guard store.online else { return }
            store.open(key, force: true)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(page.running || page.sending ? 3 : 8)) }
                catch { break }
                store.open(key)
            }
        }
    }

    @ViewBuilder
    private func message(_ text: String, role: String) -> some View {
        if role == "user" {
            Text(text).textSelection(.enabled)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
                .padding(.leading, 32)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else if role == "tool" {
            Label(text, systemImage: "terminal")
                .font(.footnote.monospaced()).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(text).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if let error = page.sendError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if let reason = store.readOnlyReason(key) {
                Text(reason).font(.footnote).foregroundStyle(.secondary)
            } else {
                if draft.count > 4000 { Text("訊息最多 4,000 字。").font(.footnote).foregroundStyle(.red) }
                HStack(alignment: .bottom, spacing: 12) {
                    TextField("輸入訊息", text: $draft, axis: .vertical)
                        .accessibilityIdentifier("chat-input")
                        .lineLimit(1...6).textFieldStyle(.plain)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 20))
                    Button {
                        if store.submit(draft, to: key) { draft = "" }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.largeTitle).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("傳送")
                    .accessibilityIdentifier("chat-send")
                    .disabled(page.total == nil || page.readError != nil || page.running || page.sending ||
                        draft.count > 4000 || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onChange(of: page.sendError, initial: true) { _, error in
            if error != nil && draft.isEmpty { draft = page.pendingText ?? "" }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}
