import AppKit
import Combine
import Foundation

enum RefreshOutcome<Snapshot: Sendable>: Sendable {
    case applied(Snapshot)
    case superseded
}

final class AtomicUInt64: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64

    init(_ initial: UInt64 = 0) {
        self.value = initial
    }

    func get() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    @discardableResult
    func increment() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        value &+= 1
        return value
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var settings: AppSettings
    @Published var isEditMode: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var lastRefreshAt: Date?
    @Published var requestedSettingsTab: SettingsTab? = nil

    // 各家資料快照
    @Published private(set) var usage = UsageAnalytics()
    private var usageBuildVersion: UInt64 = 0
    private var events: [TokenEventRecord] = []
    private var sessions: [SessionRecord] = []
    @Published var antigravityQuota: AntigravityQuotaSnapshot = AntigravityQuotaSnapshot()
    @Published var claudeQuota: ProviderQuotaSnapshot = ProviderQuotaSnapshot(provider: .claude)
    @Published private(set) var claudeOfficialQuota: ProviderQuotaSnapshot?
    var claudeCardQuota: ProviderQuotaSnapshot {
        guard settings.allowOfficialQuotaFetch, let official = claudeOfficialQuota else { return claudeQuota }
        if let org = claudeQuota.organizationId, official.organizationId == org { return official }
        return claudeQuota.windows.isEmpty ? official : claudeQuota
    }
    @Published var claudeReadySnapshot: ClaudeReadySnapshot = ClaudeReadySnapshot()
    @Published var codexQuota: ProviderQuotaSnapshot = ProviderQuotaSnapshot(provider: .codex)
    @Published var deepSeekSnapshot: DeepSeekSnapshot = DeepSeekSnapshot()
    @Published var grokBotSnapshot: GrokBotSnapshot = GrokBotSnapshot()
    @Published var trafficSnapshot: TrafficSnapshot = TrafficSnapshot()

    /// Claude 桌面版特別規矩：關閉即刻凍結並變暗，重新開啟自動恢復
    @Published var isClaudeDesktopRunning: Bool = false

    /// 線上 GitHub 倉庫拉取與自我編譯更新器
    let updater = AppUpdater()
    private var updaterCancellable: AnyCancellable?

    /// 截圖自檢模式：不讀寫真實磁碟設定
    let isEphemeralShotMode: Bool
    var isDemoDataMode: Bool = false

    private let scanner: LocalLogScanner
    private let quotaFetcher = QuotaFetcher()
    private let trafficFetcher = TrafficFetcher()
    private let deepSeekService: DeepSeekService
    private let claudeReadyService: ClaudeReadyService
    private let readyProbe: @Sendable () async -> ClaudeReadyProbeInput
    private var networkGeneration: UInt64 = 0
    private var refreshTimer: AnyCancellable?
    private var systemObservers = Set<AnyCancellable>()

    // 並發安全與過時回應防護
    private var activeRefreshTask: Task<Void, Never>?
    private var pendingFollowUpRefresh: Bool = false
    nonisolated private let claudeGenCounter = AtomicUInt64(1)
    private var activeClaudeOnlyTask: Task<Void, Never>?
    private var trafficRequestSeq: UInt64 = 0
    nonisolated private let deepSeekSeqCounter = AtomicUInt64(0)

    /// 供 WindowCoordinator 同步桌面視窗的回呼（可指定新放置小工具的目標螢幕索引）
    var onWidgetsChanged: ((Int?) -> Void)?
    var onEditModeChanged: ((Bool) -> Void)?
    var onLanguageChanged: (() -> Void)?

    private static var settingsFileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("AIQuota", isDirectory: true)
        return dir.appendingPathComponent("settings.json")
    }

    init(ephemeralShotMode: Bool = false, scanner: LocalLogScanner = LocalLogScanner(), readyProbe: (@Sendable () async -> ClaudeReadyProbeInput)? = nil) {
        self.scanner = scanner
        let service = ClaudeReadyService(historyStore: ClaudeReadyHistoryStore(ephemeral: ephemeralShotMode))
        self.claudeReadyService = service
        self.readyProbe = readyProbe ?? { await service.probe() }
        self.isEphemeralShotMode = ephemeralShotMode
        self.deepSeekService = DeepSeekService(ephemeral: ephemeralShotMode)
        if ephemeralShotMode {
            self.settings = AppSettings.defaultInitial()
        } else {
            self.settings = Self.loadSettings()
        }
        L10n.apply(self.settings.language)
        self.isClaudeDesktopRunning = Self.detectClaudeDesktopRunning()
        self.updaterCancellable = updater.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        if !ephemeralShotMode {
            updater.consumeLastSwapError()
            for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
                NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
                    .sink { [weak self] _ in Task { @MainActor in await self?.rebuildUsage() } }
                    .store(in: &systemObservers)
            }
            setupClaudeWorkspaceMonitor()
            updateClaudeReadyNetworkMonitor()
            restartTimer()
            if settings.autoCheckUpdatesOnLaunch {
                let repo = settings.updateRepoURL
                Task { [weak self] in
                    await self?.updater.checkForUpdates(repoURL: repo)
                }
            }
        }
    }

    deinit {
        let service = claudeReadyService
        Task { @MainActor in service.stopNetworkMonitor() }
    }

    // MARK: - Persistence

    private static func loadSettings() -> AppSettings {
        let url = settingsFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings.defaultInitial()
        }
        return decoded
    }

    func saveSettings() {
        guard !isEphemeralShotMode else { return }
        let url = Self.settingsFileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: url, options: .atomic)
        } catch {
            // 靜默失敗，不影響桌面小工具使用
        }
    }

    // MARK: - Claude Desktop 監聽規矩

    nonisolated static func detectClaudeDesktopRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            if let bid = app.bundleIdentifier?.lowercased(),
               bid == "com.anthropic.claudefordesktop" || bid.contains("anthropic.claude") {
                return true
            }
            if app.localizedName == "Claude" {
                return true
            }
            return false
        }
    }

    private func setupClaudeWorkspaceMonitor() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.publisher(for: name).receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.handleClaudeRunningStateChange() }
                .store(in: &systemObservers)
        }
    }

    private func bumpClaudeGeneration() -> UInt64 {
        claudeGenCounter.increment()
    }

    nonisolated private func currentClaudeGeneration() -> UInt64 {
        claudeGenCounter.get()
    }

    func invalidateClaudeWork() {
        _ = bumpClaudeGeneration()
        if !settings.allowOfficialQuotaFetch { claudeOfficialQuota = nil }
        activeClaudeOnlyTask?.cancel()
        activeClaudeOnlyTask = nil
    }

    private func handleClaudeRunningStateChange() {
        guard !isDemoDataMode else { return }
        let running = Self.detectClaudeDesktopRunning()
        let wasRunning = isClaudeDesktopRunning
        isClaudeDesktopRunning = running
        if !running {
            // 立刻使任何進行中的 Claude 掃描與網路請求失效，嚴格遵守關閉即凍結規矩
            invalidateClaudeWork()
        } else if running && !wasRunning {
            // Claude 桌面版重新打開 -> 使舊工作失效並自動恢復讀取
            invalidateClaudeWork()
            activeClaudeOnlyTask = Task { [weak self] in
                await self?.refreshClaudeOnly()
            }
        }
    }

    // MARK: - Timer & Refresh

    func restartTimer() {
        refreshTimer?.cancel()
        guard !isEphemeralShotMode else { return }
        let interval = max(60, TimeInterval(settings.refreshIntervalSeconds))
        refreshTimer = Timer.publish(every: interval, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshAll(fromTimer: true)
            }
        }
    }

    func setLanguage(_ newLanguage: AppLanguage) {
        settings.language = newLanguage
        L10n.apply(newLanguage)
        saveSettings()
        objectWillChange.send()
        onLanguageChanged?()
    }

    func loadDemoData() {
        isDemoDataMode = true
        let demo = DemoDataFactory.make()
        events = demo.events
        sessions = demo.sessions
        usage = UsageAnalytics(events: events, sessions: sessions)
        antigravityQuota = demo.antigravityQuota
        claudeQuota = demo.claudeQuota
        claudeReadySnapshot = demo.claudeReady
        codexQuota = demo.codexQuota
        deepSeekSnapshot = demo.deepSeek
        grokBotSnapshot = demo.grokBot
        trafficSnapshot = demo.traffic
        isClaudeDesktopRunning = demo.claudeDesktopRunning
        lastRefreshAt = Date()
    }

    /// 單飛合併刷新：正在刷新時重用同一個任務，額外觸發合併為最多一次補刷（杜絕背景資料競爭與提早結束）
    func refreshAll(fromTimer: Bool = false) async {
        guard !isDemoDataMode else { return }
        if let existing = activeRefreshTask {
            guard !fromTimer else { return }
            pendingFollowUpRefresh = true
            await existing.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRefreshing = true
            defer {
                self.isRefreshing = false
                self.activeRefreshTask = nil
            }
            repeat {
                self.pendingFollowUpRefresh = false
                await self.performSingleRefreshAll()
                self.lastRefreshAt = Date()
            } while self.pendingFollowUpRefresh && !self.isDemoDataMode
        }
        activeRefreshTask = task
        await task.value
    }

    private func performSingleRefreshAll() async {
        guard !isDemoDataMode else { return }

        let claudeRunningNow = Self.detectClaudeDesktopRunning()
        isClaudeDesktopRunning = claudeRunningNow
        let claudeGenAtStart = currentClaudeGeneration()

        // 1. 本機掃描（若 Claude 未執行或在途中退出，立刻中止 Claude 讀檔並保留既有凍結快照）
        let scannerRef = self.scanner
        let shouldContinueClaude: @Sendable () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.currentClaudeGeneration() == claudeGenAtStart
                && !Task.isCancelled
                && Self.detectClaudeDesktopRunning()
        }
        let localResult = await Task.detached(priority: .utility) {
            scannerRef.scanAll(includeClaude: claudeRunningNow, shouldContinueClaude: shouldContinueClaude)
        }.value

        let claudeStillValid = claudeRunningNow
            && localResult.claudeScanCompleted
            && currentClaudeGeneration() == claudeGenAtStart
            && Self.detectClaudeDesktopRunning()

        if claudeStillValid {
            self.events = localResult.events
            self.sessions = localResult.sessions
        } else {
            // 保留凍結中的 Claude 舊資料，更新 Antigravity、Codex、DeepSeek Harness 與 Grok Bot
            let frozenClaudeEvents = self.events.filter { $0.provider == .claude }
            let frozenClaudeSessions = self.sessions.filter { $0.provider == .claude }
            let nonClaudeEvents = localResult.events.filter { $0.provider != .claude }
            let nonClaudeSessions = localResult.sessions.filter { $0.provider != .claude }
            self.events = nonClaudeEvents + frozenClaudeEvents
            self.sessions = (nonClaudeSessions + frozenClaudeSessions).sorted { $0.lastActivityAt > $1.lastActivityAt }
        }

        // 先套用 Claude / Codex 本機額度快照（並嚴格依組織 ID 隔離）
        if claudeStillValid {
            applyClaudeLocalQuota(localResult.claudeLocalQuota, activeOrgId: localResult.claudeActiveOrgId)
        }
        if let localCodexQuota = localResult.codexLocalQuota {
            if !settings.allowOfficialQuotaFetch || codexQuota.windows.isEmpty {
                self.codexQuota = localCodexQuota
            }
        }
        self.grokBotSnapshot = localResult.grokBotSnapshot
        await rebuildUsage()

        // 2. 官方額度（僅在使用者明確開啟授權時查詢；發起 Claude 查詢前再次確認 Claude 仍在執行且代號未失效）
        if settings.allowOfficialQuotaFetch {
            let allowClaudeNet = claudeStillValid && Self.detectClaudeDesktopRunning() && currentClaudeGeneration() == claudeGenAtStart
            async let agyTask = quotaFetcher.fetchAntigravityQuota()
            async let codexTask = quotaFetcher.fetchCodexQuota()
            async let claudeTask: QuotaFetchResult? = allowClaudeNet
                ? quotaFetcher.fetchClaudeQuota(shouldContinue: shouldContinueClaude)
                : nil

            let (agRes, cxRes, clRes) = await (agyTask, codexTask, claudeTask)

            if !agRes.items.isEmpty {
                self.antigravityQuota = agRes
            } else if !self.antigravityQuota.items.isEmpty {
                var prev = self.antigravityQuota
                prev.isStale = true
                prev.statusMessage = agRes.statusMessage
                self.antigravityQuota = prev
            } else {
                self.antigravityQuota = agRes
            }

            switch cxRes {
            case .success(let snap):
                self.codexQuota = snap
            case .authExpired(let msg):
                if var fallback = localResult.codexLocalQuota ?? (codexQuota.windows.isEmpty ? nil : codexQuota) {
                    fallback.isStale = true
                    fallback.staleReason = msg
                    self.codexQuota = fallback
                } else {
                    self.codexQuota = ProviderQuotaSnapshot(provider: .codex, isStale: true, staleReason: msg)
                }
            case .unavailable(let msg):
                if let fallback = localResult.codexLocalQuota {
                    self.codexQuota = fallback
                } else if !codexQuota.windows.isEmpty {
                    var prev = codexQuota
                    prev.isStale = true
                    prev.staleReason = msg
                    self.codexQuota = prev
                }
            }

            if let clRes,
               settings.allowOfficialQuotaFetch,
               currentClaudeGeneration() == claudeGenAtStart,
               Self.detectClaudeDesktopRunning() {
                applyClaudeQuotaResult(clRes, activeOrgId: localResult.claudeActiveOrgId)
            }
        }

        // 3. DeepSeek 餘額、流量與 Claude Ready（僅在已擺放小工具時隨自動刷新同步）
        let hasClaudeReadyWidget = settings.widgets.contains(where: { $0.provider == .claudeReady })
        async let dsTask = refreshDeepSeekOnly()
        async let trTask = refreshTrafficOnly()
        async let crTask: Void = hasClaudeReadyWidget ? refreshClaudeReadyOnly(triggeredByNetworkChange: false) : ()
        _ = await (dsTask, trTask, crTask)
    }

    /// 依組織 ID 嚴格套用 Claude 本機桌面版快照（無論官方同步是否開啟，只要組織已切換且新組織尚無紀錄，皆立即清除舊組織數字）
    func applyClaudeLocalQuota(_ localQuota: ProviderQuotaSnapshot?, activeOrgId: String?) {
        if let localQuota {
            claudeQuota = localQuota
        } else if let activeOrgId, !activeOrgId.isEmpty,
                  claudeQuota.organizationId != activeOrgId {
            // 使用者已切換至尚無本機紀錄的新組織：無論是否開啟官方同步皆先清除舊組織百分比，避免官方查詢逾時／過期時沿用舊組織數值
            self.claudeQuota = ProviderQuotaSnapshot(
                provider: .claude,
                planLabel: "Desktop",
                organizationId: activeOrgId,
                windows: [],
                updatedAt: nil,
                isStale: false,
                staleReason: L("等待此組織產生 Claude 額度紀錄", "等待此组织产生 Claude 额度记录", "Awaiting quota history for current org")
            )
        }
    }

    // MARK: - Claude Ready Local Network Safety Check

    func updateClaudeReadyNetworkMonitor() {
        guard !isEphemeralShotMode else { return }
        if settings.claudeReadyAutoCheckOnNetworkChange {
            claudeReadyService.startNetworkMonitor { [weak self] in
                guard let self, !self.isDemoDataMode else { return }
                let hasWidget = self.settings.widgets.contains(where: { $0.provider == .claudeReady })
                guard hasWidget || self.claudeReadySnapshot.isAvailable || self.claudeReadySnapshot.isChecking else { return }
                await self.refreshClaudeReadyOnly(triggeredByNetworkChange: true)
            }
        } else {
            claudeReadyService.stopNetworkMonitor()
        }
    }

    func refreshClaudeReadyOnly(triggeredByNetworkChange: Bool = false) async {
        guard !isDemoDataMode else { return }
        if triggeredByNetworkChange { networkGeneration &+= 1 }
        guard !claudeReadySnapshot.isChecking else { return }
        let prevGrade = claudeReadySnapshot.grade
        let prevCountry = claudeReadySnapshot.countryCode
        claudeReadySnapshot.isChecking = true

        let startedGeneration = networkGeneration
        var checkedGeneration = startedGeneration
        var input = await readyProbe()
        while checkedGeneration != networkGeneration {
            checkedGeneration = networkGeneration
            input = await readyProbe()
        }
        let result = claudeReadyService.finishCheck(input)
        claudeReadySnapshot = result

        // 若開啟高危提醒，且切網後進入高危或發生跨國出口漂移，發送 macOS 系統通知
        if settings.claudeReadyNotifyOnRisk && !isEphemeralShotMode {
            let becameBlocked = result.grade == .blocked && prevGrade != .blocked
            let countryDrifted = (triggeredByNetworkChange || startedGeneration != checkedGeneration) && result.driftDetected && !prevCountry.isEmpty && prevCountry != result.countryCode
            if becameBlocked {
                ClaudeReadyService.sendRiskNotification(
                    title: L("Claude Ready · 高危網路警示", "Claude Ready · 高危网络预警", "Claude Ready · High-Risk Network"),
                    body: L(
                        "目前出口（\(result.countryCode.isEmpty ? "無法連線" : result.countryCode)）不適合執行 Claude，請先檢查節點再開啟。",
                        "当前出口（\(result.countryCode.isEmpty ? "无法连接" : result.countryCode)）不适合运行 Claude，请先检查节点再打开。",
                        "Current egress (\(result.countryCode.isEmpty ? "unreachable" : result.countryCode)) is unsafe for Claude. Check your proxy before opening."
                    )
                )
            } else if countryDrifted {
                ClaudeReadyService.sendRiskNotification(
                    title: L("Claude Ready · 出口已漂移", "Claude Ready · 出口已漂移", "Claude Ready · Egress Drifted"),
                    body: L(
                        "出口國家已由 \(prevCountry) 切換為 \(result.countryCode)（\(result.ipCategory.shortLabel)），評分 \(result.score)。",
                        "出口国家已由 \(prevCountry) 切换为 \(result.countryCode)（\(result.ipCategory.shortLabel)），评分 \(result.score)。",
                        "Egress switched from \(prevCountry) to \(result.countryCode) (\(result.ipCategory.shortLabel)), score \(result.score)."
                    )
                )
            }
        }
    }

    func pinClaudeReadyBaseline() {
        claudeReadySnapshot = claudeReadyService.pinBaseline(from: claudeReadySnapshot)
    }

    func clearClaudeReadyBaseline() {
        claudeReadySnapshot = claudeReadyService.clearPinnedBaseline(from: claudeReadySnapshot)
    }

    func refreshClaudeOnly() async {
        guard !isDemoDataMode else { return }
        guard Self.detectClaudeDesktopRunning() else {
            isClaudeDesktopRunning = false
            invalidateClaudeWork()
            return
        }
        isClaudeDesktopRunning = true
        let gen = currentClaudeGeneration()

        let scannerRef = self.scanner
        let shouldContinue: @Sendable () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.currentClaudeGeneration() == gen
                && !Task.isCancelled
                && Self.detectClaudeDesktopRunning()
        }
        let clLocal = await Task.detached(priority: .utility) {
            scannerRef.scanClaudeOnly(shouldContinue: shouldContinue)
        }.value

        // 再次確認 Claude 沒在掃描途中關閉或切換代號
        guard clLocal.completed, currentClaudeGeneration() == gen, Self.detectClaudeDesktopRunning() else {
            if !Self.detectClaudeDesktopRunning() {
                isClaudeDesktopRunning = false
            }
            return
        }

        let otherEvents = self.events.filter { $0.provider != .claude }
        let otherSessions = self.sessions.filter { $0.provider != .claude }
        self.events = otherEvents + clLocal.events
        self.sessions = (otherSessions + clLocal.sessions).sorted { $0.lastActivityAt > $1.lastActivityAt }
        applyClaudeLocalQuota(clLocal.localQuota, activeOrgId: clLocal.activeOrgId)
        await rebuildUsage()

        if settings.allowOfficialQuotaFetch, currentClaudeGeneration() == gen, Self.detectClaudeDesktopRunning() {
            let res = await quotaFetcher.fetchClaudeQuota(shouldContinue: shouldContinue)
            if settings.allowOfficialQuotaFetch && currentClaudeGeneration() == gen && Self.detectClaudeDesktopRunning() {
                applyClaudeQuotaResult(res, activeOrgId: clLocal.activeOrgId)
            }
        }
    }

    func applyClaudeQuotaResult(_ res: QuotaFetchResult, activeOrgId: String? = nil) {
        applyClaudeLocalQuota(nil, activeOrgId: activeOrgId)
        switch res {
        case .success(var snap):
            snap.planLabel = "CLI · " + (snap.planLabel ?? "Claude Code")
            claudeOfficialQuota = snap
        case .authExpired(let message), .unavailable(let message):
            claudeOfficialQuota = nil
            if claudeQuota.windows.isEmpty {
                claudeQuota.staleReason = message
                claudeQuota.isStale = true
            }
        }
    }

    @discardableResult
    func refreshTrafficOnly() async -> RefreshOutcome<TrafficSnapshot> {
        guard !isDemoDataMode else { return .superseded }
        trafficRequestSeq &+= 1
        let mySeq = trafficRequestSeq

        guard settings.allowTrafficFetch, let active = settings.activeTrafficLink, !active.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            var snap = TrafficSnapshot()
            snap.isConfigured = false
            snap.linkName = L("流量使用", "流量使用", "Traffic")
            snap.eSimStatusLabel = L("未設定連結", "未设置链接", "No Link")
            self.trafficSnapshot = snap
            return .applied(snap)
        }

        let fetched = await trafficFetcher.fetch(config: active)
        // 丟棄已過時、被刪除、被切換或同 ID 已修改網址的晚到回應
        guard mySeq == trafficRequestSeq,
              settings.allowTrafficFetch,
              settings.activeTrafficLink == active else {
            return .superseded
        }
        if fetched.errorMessage != nil && self.trafficSnapshot.updatedAt != nil && self.trafficSnapshot.url == active.url {
            // 保留上次成功數值並標註非最新
            var prev = self.trafficSnapshot
            prev.totalLimitGB = active.totalLimitGB
            prev.linkName = active.name.isEmpty ? prev.linkName : active.name
            prev.isStale = true
            prev.errorMessage = fetched.errorMessage
            self.trafficSnapshot = prev
            return .applied(fetched)
        } else {
            self.trafficSnapshot = fetched
            return .applied(fetched)
        }
    }

    // MARK: - Widget Management

    func addWidget(provider: ProviderKind, size: WidgetSize, targetScreenIndex: Int? = nil) {
        let inst = WidgetInstance(provider: provider, size: size)
        settings.widgets.append(inst)
        saveSettings()
        // 非同步排程更新桌面視窗，避免在 SwiftUI 按鈕點擊 transaction 內重入建立 NSHostingView 導致點擊鎖死
        DispatchQueue.main.async { [weak self] in
            self?.onWidgetsChanged?(targetScreenIndex)
        }
        if provider == .claudeReady && !claudeReadySnapshot.isAvailable && !isDemoDataMode && !isEphemeralShotMode {
            Task { await refreshClaudeReadyOnly(triggeredByNetworkChange: false) }
        }
    }

    func removeWidget(id: UUID) {
        settings.widgets.removeAll { $0.id == id }
        saveSettings()
        DispatchQueue.main.async { [weak self] in
            self?.onWidgetsChanged?(nil)
        }
    }

    func resizeWidget(id: UUID, to size: WidgetSize) {
        guard let idx = settings.widgets.firstIndex(where: { $0.id == id }) else { return }
        settings.widgets[idx].size = size
        saveSettings()
        DispatchQueue.main.async { [weak self] in
            self?.onWidgetsChanged?(nil)
        }
    }

    /// 儲存統一全域 AppKit 座標（x = frame.minX, y = frame.maxY）
    func updateWidgetGlobalTopLeft(id: UUID, globalTopLeft: CGPoint) {
        guard let idx = settings.widgets.firstIndex(where: { $0.id == id }) else { return }
        settings.widgets[idx].x = Double(globalTopLeft.x)
        settings.widgets[idx].y = Double(globalTopLeft.y)
        settings.widgets[idx].hasCustomPosition = true
        settings.widgets[idx].usesGlobalCoords = true
        saveSettings()
    }

    func setEditMode(_ enabled: Bool) {
        guard isEditMode != enabled else { return }
        isEditMode = enabled
        onEditModeChanged?(enabled)
    }

    func upsertTrafficLink(_ config: TrafficLinkConfig, select: Bool = true, autoRefresh: Bool = true) {
        var clean = config
        clean.totalLimitGB = AppSettings.sanitizeOptionalPositive(config.totalLimitGB)
        if let idx = settings.trafficLinks.firstIndex(where: { $0.id == clean.id }) {
            settings.trafficLinks[idx] = clean
        } else {
            settings.trafficLinks.append(clean)
        }
        if select {
            settings.selectedTrafficLinkId = clean.id
        }
        saveSettings()
        if autoRefresh {
            Task { await refreshTrafficOnly() }
        }
    }

    func deleteTrafficLink(id: UUID) {
        trafficRequestSeq &+= 1
        settings.trafficLinks.removeAll { $0.id == id }
        if settings.selectedTrafficLinkId == id {
            settings.selectedTrafficLinkId = settings.trafficLinks.first?.id
        }
        saveSettings()
        Task { await refreshTrafficOnly() }
    }

    private func nextDeepSeekSeq() -> UInt64 {
        deepSeekSeqCounter.increment()
    }

    nonisolated private func currentDeepSeekSeq() -> UInt64 {
        deepSeekSeqCounter.get()
    }

    @discardableResult
    func refreshDeepSeekOnly() async -> RefreshOutcome<DeepSeekSnapshot> {
        guard !isDemoDataMode else { return .superseded }
        let mySeq = nextDeepSeekSeq()
        guard let active = settings.activeDeepSeekAccount else {
            var empty = DeepSeekSnapshot()
            empty.isConfigured = false
            self.deepSeekSnapshot = empty
            return .applied(empty)
        }

        let fetched = await deepSeekService.fetchBalance(account: active) { [weak self] in
            guard let self else { return false }
            return self.currentDeepSeekSeq() == mySeq
        }
        guard currentDeepSeekSeq() == mySeq, settings.activeDeepSeekAccount == active else {
            return .superseded
        }
        if fetched.errorMessage != nil && deepSeekSnapshot.updatedAt != nil && deepSeekSnapshot.accountID == active.id {
            var prev = self.deepSeekSnapshot
            prev.accountName = active.name.isEmpty ? "DeepSeek" : active.name
            prev.lowBalanceThreshold = active.lowBalanceAlert
            prev.isStale = true
            prev.errorMessage = fetched.errorMessage
            self.deepSeekSnapshot = prev
            return .applied(fetched)
        } else {
            self.deepSeekSnapshot = fetched
            return .applied(fetched)
        }
    }

    /// 儲存或更新 DeepSeek 帳號；若寫入鑰匙圈失敗，絕不改動現有設定、遮罩或發出查詢；若改換成不同金鑰則重置餘額基準避免誤記跨帳號差額花費
    @discardableResult
    func upsertDeepSeekAccount(
        id: UUID = UUID(),
        name: String,
        rawAPIKey: String?,
        referenceTank: Double?,
        lowAlert: Double,
        select: Bool = true,
        autoRefresh: Bool = true
    ) -> Result<DeepSeekAccountConfig, Error> {
        let existingAccount = settings.deepSeekAccounts.first(where: { $0.id == id })
        var masked = existingAccount?.maskedKey ?? "sk-••••"
        var keyActuallyChanged = false
        if let raw = rawAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let previousKey = existingAccount != nil ? DeepSeekService.readAPIKey(for: id) : nil
            let status = DeepSeekService.saveAPIKeyWithStatus(raw, for: id)
            guard status == errSecSuccess else {
                let err = NSError(
                    domain: "AIQuota.Keychain",
                    code: Int(status),
                    userInfo: [NSLocalizedDescriptionKey: L(
                        "寫入 macOS 系統鑰匙圈失敗（錯誤碼 \(status)），原金鑰與設定保持不變",
                        "写入 macOS 系统钥匙串失败（错误码 \(status)），原密钥与设置保持不变",
                        "Failed to save API key to macOS Keychain (OSStatus \(status)). Existing key and settings were left unchanged."
                    )]
                )
                return .failure(err)
            }
            masked = DeepSeekService.maskKey(raw)
            if existingAccount != nil && previousKey != raw {
                keyActuallyChanged = true
            }
        }
        if keyActuallyChanged {
            // 新金鑰首次查詢僅建立餘額基準，避免原 UUID 改綁其他帳號時將差額誤算為今日花費（同時保留過往每日花費紀錄）
            _ = nextDeepSeekSeq()
            if deepSeekSnapshot.accountID == id { deepSeekSnapshot = DeepSeekSnapshot() }
            deepSeekService.resetBalanceBaseline(for: id.uuidString)
        }
        let cleanRef = AppSettings.sanitizeOptionalPositive(referenceTank)
        let cleanAlert = AppSettings.sanitizeNonNegative(lowAlert, fallback: 10.0)
        let cfg = DeepSeekAccountConfig(
            id: id,
            name: name.trimmingCharacters(in: .whitespaces),
            maskedKey: masked,
            referenceTankAmount: cleanRef,
            lowBalanceAlert: cleanAlert
        )
        if let idx = settings.deepSeekAccounts.firstIndex(where: { $0.id == id }) {
            settings.deepSeekAccounts[idx] = cfg
        } else {
            settings.deepSeekAccounts.append(cfg)
        }
        if select {
            settings.selectedDeepSeekAccountId = id
        }
        saveSettings()
        if autoRefresh {
            Task { await refreshDeepSeekOnly() }
        }
        return .success(cfg)
    }

    func deleteDeepSeekAccount(id: UUID) {
        _ = nextDeepSeekSeq()
        DeepSeekService.deleteAPIKey(for: id)
        settings.deepSeekAccounts.removeAll { $0.id == id }
        if settings.selectedDeepSeekAccountId == id {
            settings.selectedDeepSeekAccountId = settings.deepSeekAccounts.first?.id
        }
        saveSettings()
        Task { await refreshDeepSeekOnly() }
    }

    private func rebuildUsage() async {
        usageBuildVersion &+= 1
        let version = usageBuildVersion
        let events = self.events, sessions = self.sessions
        let previous = usage
        let index = await Task.detached(priority: .utility) {
            UsageAnalytics.updated(from: previous, events: events, sessions: sessions)
        }.value
        guard version == usageBuildVersion else { return }
        self.events = index.events
        if previous !== index { usage = index }
    }
}
