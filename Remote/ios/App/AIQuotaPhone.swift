import SwiftUI
import UserNotifications
import ImageIO

struct ProviderIcon: View {
    let image: CGImage
    let size: CGFloat

    static func decode(_ payload: [String: String]) -> [String: CGImage] {
        // Validate the PNG signature and 64×64 IHDR before allocating a bitmap.
        let header: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13,
                               73, 72, 68, 82, 0, 0, 0, 64, 0, 0, 0, 64]
        var icons: [String: CGImage] = [:]
        for id in ["codex", "claude", "antigravity", "deepseek", "grok"] {
            guard let encoded = payload[id], encoded.utf8.count <= 12_000,
                  let data = Data(base64Encoded: encoded), data.starts(with: header),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) == 1,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
                  image.width == 64, image.height == 64 else { continue }
            icons[id] = image
        }
        return icons
    }

    var body: some View {
        Image(decorative: image, scale: 2).renderingMode(.original).resizable()
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

@main
struct AIQuotaPhone: App {
    @StateObject private var hub = PhoneHub()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if hub.status == .unpaired {
                    PairingView(hub: hub)
                } else {
                    PhoneTabs(hub: hub, reminders: hub.reminders)
                }
            }
            .tint(.accentColor)
            .onOpenURL { url in
                if hub.status == .unpaired { hub.invitation = url.absoluteString }
            }
            .onChange(of: phase, initial: true) { _, phase in
                hub.active = phase == .active
                if phase == .active { hub.resume() }
                if phase == .background { hub.enterBackground() }
            }
            .overlay {
                if phase == .background {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                        .overlay { Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

@MainActor
final class PhoneHub: ObservableObject {
    let link = PhoneLink()
    let conversations = Conversations()
    let reminders = Reminders()
    @Published private(set) var status: LinkStatus = .unpaired
    @Published private(set) var quota: RemoteQuotaSnapshot?
    @Published private(set) var icons: [String: CGImage] = [:]
    @Published var invitation = ""
    @Published var tab = 0
    @Published var banner: String?
    var active = false
    private var hideBanner: Task<Void, Never>?

    init() {
        conversations.send = { [link] data in try await link.send(data) }
        reminders.send = { [link] data in try await link.send(data) }
        link.onMessage = { [weak self] data in
            guard let self, let message = try? JSONDecoder().decode(RemoteOutboundMessage.self, from: data) else { return }
            switch message.kind {
            case "quota": quota = message.quota?.redacted
            case "caps":
                if let payload = message.icons { icons = ProviderIcon.decode(payload) }
                conversations.receive(message)
            case "sessions", "messages", "sendResult": conversations.receive(message)
            default: reminders.receive(message)
            }
        }
        link.onStatus = { [weak self] in self?.changed($0) }
        reminders.onNew = { [weak self] id, provider, kind in self?.notice(id, provider, kind) }
    }

    private func changed(_ state: LinkStatus) {
        status = state
        if state == .unpaired {
            quota = nil
            icons = [:]
            conversations.reset()
            reminders.reset()
            tab = 0
            banner = nil
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            return
        }
        invitation = ""
        reminders.setOnline(state == .online)
        conversations.setOnline(state == .online)
        if state == .online { Task { await sync() } }
    }

    func sync() async {
        try? await link.send(Data(#"{"kind":"sync"}"#.utf8))
    }

    func enterBackground() {
        banner = nil
        // Preserve the connection while iOS still grants execution time.
        // Reconnect on return even if the previous socket went stale during suspension.
        reconnectOnReturn = true
    }

    private var reconnectOnReturn = false
    func resume() {
        if reconnectOnReturn { link.disconnect() }
        reconnectOnReturn = false
        link.connect()
    }

    private func notice(_ id: String, _ provider: String, _ kind: String) {
        let label = kind == "done" ? "任務已完成" : kind == "ask" ? "等待你的回覆" : "需要你處理"
        if active {
            guard tab != 1 else { return }
            banner = provider + " · " + label
            hideBanner?.cancel()
            hideBanner = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { self?.banner = nil }
            }
        } else {
            let content = UNMutableNotificationContent()
            content.title = provider
            content.body = label
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}

private struct PhoneTabs: View {
    @ObservedObject var hub: PhoneHub
    @ObservedObject var reminders: Reminders

    var body: some View {
        TabView(selection: $hub.tab) {
            ConversationListView(store: hub.conversations, icons: hub.icons)
                .tabItem { Label("對話", systemImage: "bubble.left.and.bubble.right") }.tag(0)
            ReminderListView(store: reminders, icons: hub.icons)
                .tabItem { Label("提醒", systemImage: "bell") }.badge(reminders.pendingCount).tag(1)
            QuotaView(hub: hub)
                .tabItem { Label("額度", systemImage: "chart.bar.fill") }.tag(3)
            DeviceSettings(hub: hub)
                .tabItem { Label("設定", systemImage: "gearshape") }.tag(2)
        }
        .overlay(alignment: .top) {
            if let text = hub.banner {
                Button {
                    hub.tab = 1
                    hub.banner = nil
                } label: {
                    Label(text, systemImage: "bell.badge.fill").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .foregroundStyle(.white).background(.black, in: Capsule())
                }
                .padding(.top, 4).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: hub.banner)
    }
}

private struct DeviceSettings: View {
    @ObservedObject var hub: PhoneHub
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var confirming = false
    @State private var removing = false
    @State private var error: String?

    private var status: String {
        switch hub.status {
        case .unpaired: return "尚未配對"
        case .connecting: return "連線中"
        case .offline: return "中繼已離線"
        case .waiting: return "等待 Mac 上線"
        case .online: return "已加密連線"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hub.link.macName).font(.headline)
                            Text(status).font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: hub.status == .online ? "lock.shield.fill" : "desktopcomputer")
                            .foregroundStyle(hub.status == .online ? Color.green : Color.secondary)
                    }
                    LabeledContent("中繼", value: hub.link.relayURL)
                    if hub.status == .offline { Button("重新連線") { hub.link.connect() } }
                } header: { Text("我的 Mac") }
                Section {
                    Button {
                        if authorization == .notDetermined {
                            Task {
                                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                                await refresh()
                            }
                        } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    } label: {
                        LabeledContent("系統通知", value: authorization == .notDetermined ? "允許通知" :
                                        authorization == .denied ? "已關閉" : "已開啟")
                    }
                } footer: {
                    Text("App 執行時可接收提醒。iOS 暫停 App 後，重新開啟會同步待辦。")
                }
                Section {
                    Button("解除配對", role: .destructive) { confirming = true }
                        .disabled(removing).accessibilityIdentifier("unpair")
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("設定")
            .task(id: phase) { await refresh() }
            .confirmationDialog("解除這台 Mac 的配對？", isPresented: $confirming, titleVisibility: .visible) {
                Button("確認解除", role: .destructive) {
                    removing = true
                    Task {
                        defer { removing = false }
                        do { try await hub.link.unpair() }
                        catch { self.error = "解除失敗，請確認中繼連線後再試。" }
                    }
                }
            } message: { Text("這台 iPhone 的配對與對話草稿會一併清除。") }
        }
    }

    private func refresh() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
