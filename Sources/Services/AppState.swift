import AppKit
import Combine
import CryptoKit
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
    /// 任務膠囊偏好設定頁的狀態，由 CapsuleController 填入。
    let capsuleSettings = CapsuleSettingsModel()

    // 各家資料快照
    @Published private(set) var usage = UsageAnalytics()
    private var usageBuildVersion: UInt64 = 0
    private var events: [TokenEventRecord] = []
    private var sessions: [SessionRecord] = []
    @Published var antigravityQuota: AntigravityQuotaSnapshot = AntigravityQuotaSnapshot()
    @Published var claudeQuota: ProviderQuotaSnapshot = ProviderQuotaSnapshot(provider: .claude)
    @Published private(set) var claudeOfficialQuota: ProviderQuotaSnapshot?
    @Published private(set) var claudeLastCheckedAt: Date?
    @Published private(set) var claudeQuotaError: String?
    private(set) var claudeAccessDenied = false
    @Published private var activeClaudeQuotaTask: Task<Void, Never>?
    private var claudeManualRefreshPending = false
    private var claudeCodeOrgId: String?
    private var claudeDesktopWeeklyReset: Date?
    private var claudeRefreshTask: Task<Void, Never>?
    private var claudeHistoryWatch: AnyCancellable?
    private static let backoffKey = "ClaudeQuotaRetry.v1"
    private static let weeklyResetKey = "ClaudeWeeklyReset.v1"

    /// A confirmed weekly reset survives relaunch. Only a one-way digest of the organization
    /// is stored, so the boundary can be matched without keeping the account identifier.
    private struct StoredWeeklyReset: Codable {
        var orgDigest: String
        var resetsAt: Date
    }

    nonisolated static func weeklyResetDigest(_ org: String) -> String {
        let digest = SHA256.hash(data: Data(org.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private func rememberWeeklyReset(_ reset: Date, org: String) {
        let stored = StoredWeeklyReset(orgDigest: Self.weeklyResetDigest(org), resetsAt: reset)
        if let data = try? JSONEncoder().encode(stored) {
            retryDefaults?.set(data, forKey: Self.weeklyResetKey)
        }
    }

    private func storedWeeklyReset(for org: String?) -> Date? {
        guard let org, let data = retryDefaults?.data(forKey: Self.weeklyResetKey),
              let stored = try? JSONDecoder().decode(StoredWeeklyReset.self, from: data),
              stored.orgDigest == Self.weeklyResetDigest(org) else { return nil }
        return stored.resetsAt
    }
    private let retryDefaults: UserDefaults?
    @Published private var claudeBackoff: ClaudeQuotaBackoff?
    private var lastClaudeRequestAt: Date?

    var usesClaudeCode: Bool { settings.allowOfficialQuotaFetch && !settings.claudeDesktopOnly }

    var claudeRetryAt: Date? {
        guard usesClaudeCode, let until = claudeBackoff?.until, until > Date() else { return nil }
        return until
    }

    var claudeSyncNotice: String? {
        if let until = claudeRetryAt {
            let time = Formatters.quotaTime(until)
            return L("CLI 限流至 \(time)", "CLI 限流至 \(time)", "CLI limited until \(time)")
        }
        return claudeQuotaError
    }

    // Keep CLI diagnostics in the popover and refresh tooltip when Desktop is healthy.
    var claudeCardNotice: String? {
        claudeCardQuota.coversClaudeUsage(at: Date()) ? nil : claudeSyncNotice
    }

    private func saveBackoff(_ backoff: ClaudeQuotaBackoff?) {
        guard backoff != claudeBackoff else { return }
        claudeBackoff = backoff
        if let backoff, let data = try? JSONEncoder().encode(backoff) {
            retryDefaults?.set(data, forKey: Self.backoffKey)
        } else {
            retryDefaults?.removeObject(forKey: Self.backoffKey)
        }
    }

    var isRefreshingClaudeQuota: Bool { activeClaudeQuotaTask != nil }

    var claudeCardQuota: ProviderQuotaSnapshot {
        guard usesClaudeCode, let official = claudeOfficialQuota else { return claudeQuota }
        // Never assign the Desktop organization to a CLI reading. An explicit server ID
        // takes precedence over the profile hint used to select the labelled CLI source.
        if let desktop = claudeQuota.organizationId, let source = official.organizationId ?? claudeCodeOrgId {
            guard desktop.caseInsensitiveCompare(source) == .orderedSame else { return claudeQuota }
            if let local = claudeQuota.updatedAt, let remote = official.updatedAt, local > remote {
                return claudeQuota
            }
            return official
        }
        return claudeQuota.windows.isEmpty ? official : claudeQuota
    }

    var claudeDesktopOutdated: Bool {
        let quota = claudeCardQuota
        return quota.planLabel == "Desktop" && quota.isStale
    }

    var claudeShowsSeparateCLI: Bool {
        guard usesClaudeCode, let official = claudeOfficialQuota else { return false }
        if let desktop = claudeQuota.organizationId, let source = official.organizationId ?? claudeCodeOrgId {
            return desktop.caseInsensitiveCompare(source) != .orderedSame
        }
        return !claudeQuota.windows.isEmpty
    }

    @Published var claudeReadySnapshot: ClaudeReadySnapshot = ClaudeReadySnapshot()
    // A local quota snapshot cannot attest to a successful official sync.
    @Published private(set) var codexOfficialSyncSucceeded: Bool?
    private(set) var codexAccessDenied = false
    // Keep local readings separate so disabling official sync cannot expose its last result.
    private(set) var codexLocalQuota: ProviderQuotaSnapshot?
    @Published var codexQuota: ProviderQuotaSnapshot = ProviderQuotaSnapshot(provider: .codex)
    @Published private var refreshingDeepSeekAccount: DeepSeekAccountConfig?
    var isRefreshingDeepSeek: Bool { refreshingDeepSeekAccount != nil }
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
    typealias ClaudeRequest = @Sendable (Bool, @escaping @Sendable () -> Bool) async -> QuotaFetchResult
    private let requestClaude: ClaudeRequest
    private let claudeRunning: @Sendable () -> Bool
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
        let dir = AppVariant.supportDirectory
        return dir.appendingPathComponent("settings.json")
    }

    init(ephemeralShotMode: Bool = false, scanner: LocalLogScanner = LocalLogScanner(),
         readyProbe: (@Sendable () async -> ClaudeReadyProbeInput)? = nil,
         claudeRunning: @escaping @Sendable () -> Bool = { AppState.detectClaudeDesktopRunning() },
         requestClaude: ClaudeRequest? = nil, retryDefaults: UserDefaults? = nil,
         deepSeekService: DeepSeekService? = nil) {
        self.claudeRunning = claudeRunning
        self.requestClaude = requestClaude ?? { [quotaFetcher] interactive, check in
            await quotaFetcher.fetchClaudeQuota(interactive: interactive, shouldContinue: check)
        }
        self.retryDefaults = retryDefaults ?? (ephemeralShotMode ? nil : .standard)
        self.scanner = scanner
        let service = ClaudeReadyService(historyStore: ClaudeReadyHistoryStore(ephemeral: ephemeralShotMode))
        self.claudeReadyService = service
        self.readyProbe = readyProbe ?? { await service.probe() }
        self.isEphemeralShotMode = ephemeralShotMode
        self.deepSeekService = deepSeekService ?? DeepSeekService(ephemeral: ephemeralShotMode)
        if ephemeralShotMode {
            self.settings = AppSettings.defaultInitial()
        } else {
            self.settings = Self.loadSettings()
        }
        if let data = self.retryDefaults?.data(forKey: Self.backoffKey) {
            self.claudeBackoff = try? JSONDecoder().decode(ClaudeQuotaBackoff.self, from: data)
        }
        L10n.apply(self.settings.language)
        self.isClaudeDesktopRunning = claudeRunning()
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
            if settings.autoCheckUpdatesOnLaunch && !AppVariant.isDevelopment {
                let repo = settings.updateRepoURL
                Task { [weak self] in
                    await self?.updater.checkForUpdates(repoURL: repo)
                }
            }
        }
    }

    deinit {
        claudeRefreshTask?.cancel()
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
        activeClaudeQuotaTask?.cancel()
        activeClaudeQuotaTask = nil
        claudeManualRefreshPending = false
        claudeRefreshTask?.cancel()
        claudeRefreshTask = nil
        claudeHistoryWatch = nil
        lastClaudeRequestAt = nil
        if !usesClaudeCode {
            claudeOfficialQuota = nil
            claudeQuotaError = nil
            claudeAccessDenied = false
            claudeCodeOrgId = nil
            claudeDesktopWeeklyReset = nil
            claudeLastCheckedAt = nil
        }
        activeClaudeOnlyTask?.cancel()
        activeClaudeOnlyTask = nil
    }

    private func handleClaudeRunningStateChange() {
        guard !isDemoDataMode else { return }
        let running = claudeRunning()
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

        let claudeRunningNow = claudeRunning()
        isClaudeDesktopRunning = claudeRunningNow
        let shouldContinueClaude = claudeWorkGuard()
        async let quota: Void = claudeRunningNow ? refreshClaudeQuota() : ()

        // Run transcript scanning independently of the small, time-sensitive quota request.
        let scannerRef = self.scanner
        let localResult = await Task.detached(priority: .utility) {
            scannerRef.scanAll(includeClaude: claudeRunningNow, shouldContinueClaude: shouldContinueClaude)
        }.value

        let claudeStillValid = claudeRunningNow
            && localResult.claudeScanCompleted
            && shouldContinueClaude()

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

        codexLocalQuota = localResult.codexLocalQuota
        if let localCodexQuota = localResult.codexLocalQuota {
            if !settings.allowOfficialQuotaFetch || codexQuota.windows.isEmpty {
                self.codexQuota = localCodexQuota
            }
        }
        self.grokBotSnapshot = localResult.grokBotSnapshot
        await rebuildUsage()

        if settings.allowOfficialQuotaFetch {
            async let agyTask = quotaFetcher.fetchAntigravityQuota()
            async let codexTask = quotaFetcher.fetchCodexQuota()
            let (agRes, cxRes) = await (agyTask, codexTask)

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

            codexAccessDenied = cxRes.isAccessDenied
            switch cxRes {
            case .success(let snap):
                codexOfficialSyncSucceeded = true
                self.codexQuota = snap
            case .authExpired(let msg):
                codexOfficialSyncSucceeded = false
                if var fallback = localResult.codexLocalQuota ?? (codexQuota.windows.isEmpty ? nil : codexQuota) {
                    fallback.isStale = true
                    fallback.staleReason = msg
                    self.codexQuota = fallback
                } else {
                    self.codexQuota = ProviderQuotaSnapshot(provider: .codex, isStale: true, staleReason: msg)
                }
            case .accessDenied(let msg), .unavailable(let msg), .rateLimited(let msg, _):
                codexOfficialSyncSucceeded = false
                if let fallback = localResult.codexLocalQuota {
                    self.codexQuota = fallback
                } else if !codexQuota.windows.isEmpty {
                    var prev = codexQuota
                    prev.isStale = true
                    prev.staleReason = msg
                    self.codexQuota = prev
                }
            }
        }

        // 3. DeepSeek 餘額、流量與 Claude Ready（僅在已擺放小工具時隨自動刷新同步）
        let hasClaudeReadyWidget = settings.widgets.contains(where: { $0.provider == .claudeReady })
        async let dsTask = refreshDeepSeekOnly()
        async let trTask = refreshTrafficOnly()
        async let crTask: Void = hasClaudeReadyWidget ? refreshClaudeReadyOnly(triggeredByNetworkChange: false) : ()
        _ = await (quota, dsTask, trTask, crTask)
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

    // MARK: - Claude

    func refreshWidget(for provider: ProviderKind) async {
        switch provider {
        case .claude: await refreshClaudeOnly(interactive: true)
        case .deepseek: await refreshDeepSeekOnly(interactive: true)
        case .claudeReady: await refreshClaudeReadyOnly()
        default: await refreshAll()
        }
    }

    func isRefreshingWidget(_ provider: ProviderKind) -> Bool {
        switch provider {
        case .claude: return isRefreshingClaudeQuota
        case .deepseek: return isRefreshingDeepSeek
        default: return false
        }
    }

    // Desktop writes this small history separately from the chat logs. Watch the
    // file, including atomic replacements, without polling or performing OAuth.
    private func watchClaudeHistory() {
        guard !isEphemeralShotMode, claudeHistoryWatch == nil, claudeRunning() else { return }
        let fd = open(scanner.claudeHistoryURL.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        let generation = currentClaudeGeneration()
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self, self.currentClaudeGeneration() == generation else { return }
            self.claudeHistoryWatch = nil
            let check = self.claudeWorkGuard()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, check() else { return }
                self.watchClaudeHistory()
                let context = await Task.detached(priority: .utility) { [scanner = self.scanner] in
                    scanner.claudeQuotaContext(includeCode: false, shouldContinue: check)
                }.value
                guard check() else { return }
                self.applyClaudeLocalQuota(context.desktop, activeOrgId: context.activeOrgId)
                self.scheduleClaudeRefresh()
            }
        }
        claudeHistoryWatch = AnyCancellable { source.cancel() }
        source.resume()
    }

    private func claudeWorkGuard() -> @Sendable () -> Bool {
        let generation = currentClaudeGeneration()
        return { [weak self] in
            guard let self else { return false }
            return !Task.isCancelled && self.currentClaudeGeneration() == generation && self.claudeRunning()
        }
    }

    func refreshClaudeOnly(interactive: Bool = false) async {
        guard !isDemoDataMode else { return }
        guard claudeRunning() else {
            isClaudeDesktopRunning = false
            invalidateClaudeWork()
            return
        }
        isClaudeDesktopRunning = true
        async let quota: Void = refreshClaudeQuota(interactive: interactive)
        let shouldContinue = claudeWorkGuard()
        let clLocal = await Task.detached(priority: .utility) { [scanner] in
            scanner.scanClaudeOnly(shouldContinue: shouldContinue)
        }.value
        if clLocal.completed, shouldContinue() {
            events = events.filter { $0.provider != .claude } + clLocal.events
            sessions = (sessions.filter { $0.provider != .claude } + clLocal.sessions)
                .sorted { $0.lastActivityAt > $1.lastActivityAt }
            await rebuildUsage()
        }
        await quota
    }

    // The card, popover, weekly reset and periodic refresh share the same in-flight request.
    private func refreshClaudeQuota(interactive: Bool = false, scheduled: Bool = false) async {
        guard !isDemoDataMode, claudeRunning() else { return }
        if interactive { claudeManualRefreshPending = true }
        if let activeClaudeQuotaTask {
            await activeClaudeQuotaTask.value
            return
        }
        let generation = currentClaudeGeneration()
        let task = Task { @MainActor [weak self] in
            guard let self, self.currentClaudeGeneration() == generation else { return }
            defer {
                if self.currentClaudeGeneration() == generation {
                    self.activeClaudeQuotaTask = nil
                    self.claudeManualRefreshPending = false
                    self.scheduleClaudeRefresh()
                }
            }
            await self.readClaudeQuota(scheduled: scheduled)
        }
        activeClaudeQuotaTask = task
        await task.value
    }

    private func readClaudeQuota(scheduled: Bool) async {
        watchClaudeHistory()
        let shouldContinue = claudeWorkGuard()
        let sync = usesClaudeCode
        // Revalidate any previously displayed CLI account. Otherwise defer even the profile
        // lookup until we know that an OAuth request is necessary.
        let checkProfile = sync && claudeOfficialQuota != nil
        var context = await Task.detached(priority: .userInitiated) { [scanner] in
            scanner.claudeQuotaContext(includeCode: checkProfile, shouldContinue: shouldContinue)
        }.value
        guard shouldContinue() else { return }
        if checkProfile && claudeCodeOrgId?.lowercased() != context.codeOrgId?.lowercased() {
            claudeOfficialQuota = nil
            claudeDesktopWeeklyReset = nil
        }
        applyClaudeLocalQuota(context.desktop, activeOrgId: context.activeOrgId)
        claudeLastCheckedAt = Date()
        guard sync, usesClaudeCode, claudeRetryAt == nil else { return }
        if !claudeManualRefreshPending {
            guard !claudeQuota.coversClaudeUsage(at: Date()) else { return }
            // Desktop pauses its own sampling, so an old Desktop sample alone must not
            // turn every timer tick into an OAuth request.
            if let official = claudeOfficialQuota, official.coversClaudeOfficialRequest(at: Date()) { return }
            if !scheduled, let last = lastClaudeRequestAt, Date().timeIntervalSince(last) < 60 { return }
        }
        if !checkProfile {
            context.codeOrgId = await Task.detached(priority: .userInitiated) { [scanner] in
                shouldContinue() ? scanner.claudeCodeOrganizationID() : nil
            }.value
            guard shouldContinue(), usesClaudeCode else { return }
            // The file watcher may have delivered a new sample while the profile was read.
            if !claudeManualRefreshPending, claudeQuota.coversClaudeUsage(at: Date()) { return }
        }
        lastClaudeRequestAt = Date()
        let response = await requestClaude(claudeManualRefreshPending, shouldContinue)
        guard shouldContinue(), usesClaudeCode else { return }

        // A sign-in, organization switch or Desktop sample may arrive while OAuth is in flight.
        let latest = await Task.detached(priority: .userInitiated) { [scanner] in
            scanner.claudeQuotaContext(includeCode: true, shouldContinue: shouldContinue)
        }.value
        guard shouldContinue(), usesClaudeCode else { return }
        applyClaudeLocalQuota(latest.desktop, activeOrgId: latest.activeOrgId)
        if context.activeOrgId?.lowercased() != latest.activeOrgId?.lowercased()
            || context.codeOrgId?.lowercased() != latest.codeOrgId?.lowercased() {
            claudeOfficialQuota = nil
            claudeDesktopWeeklyReset = nil
            claudeQuotaError = L("Claude 帳號已切換，請重新整理", "Claude 账号已切换，请重新刷新", "Claude account changed. Refresh again.")
            return
        }
        applyClaudeQuotaResult(response, activeOrgId: latest.activeOrgId, codeOrgId: latest.codeOrgId)
    }

    // All wake-ups re-read Desktop before deciding whether to contact Claude Code.
    func nextClaudeRefresh(at now: Date) -> Date? {
        var deadlines = [Date]()
        if !claudeQuota.isStale, let expiry = claudeQuota.claudeDesktopExpiry {
            deadlines.append(expiry)
        }
        if usesClaudeCode {
            if let retry = claudeBackoff?.until, retry > now { deadlines.append(retry) }
            // A newer local sample has no reset field. Keep the confirmed same-org boundary.
            let cutoff = now.addingTimeInterval(-2)
            if let reset = claudeDesktopWeeklyReset, reset > cutoff {
                deadlines.append(reset.addingTimeInterval(2))
            }
            if let reset = claudeCardQuota.nextWeeklyReset(after: cutoff) {
                deadlines.append(reset.addingTimeInterval(2))
            }
        }
        return deadlines.min()
    }

    private func scheduleClaudeRefresh() {
        claudeRefreshTask?.cancel()
        guard !isEphemeralShotMode, claudeRunning(), let next = nextClaudeRefresh(at: Date()) else { return }
        claudeRefreshTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
            catch { return }
            guard let self, !Task.isCancelled, self.claudeRunning() else { return }
            await self.refreshClaudeQuota(scheduled: true)
        }
    }

    /// 依組織 ID 嚴格套用 Claude 本機桌面版快照（無論官方同步是否開啟，只要組織已切換且新組織尚無紀錄，皆立即清除舊組織數字）
    func applyClaudeLocalQuota(_ localQuota: ProviderQuotaSnapshot?, activeOrgId: String?) {
        if claudeQuota.organizationId?.lowercased() != activeOrgId?.lowercased() {
            // An unattributed reading must not follow a Desktop organization switch.
            claudeOfficialQuota = nil
            claudeDesktopWeeklyReset = nil
            claudeQuotaError = nil
            claudeAccessDenied = false
        }
        if claudeDesktopWeeklyReset == nil {
            claudeDesktopWeeklyReset = storedWeeklyReset(for: activeOrgId)
        }
        if var localQuota, let activeOrgId,
           localQuota.organizationId?.caseInsensitiveCompare(activeOrgId) == .orderedSame {
            if let reset = claudeDesktopWeeklyReset, let sample = localQuota.updatedAt,
               sample < reset, reset <= Date() {
                localQuota.isStale = true
                localQuota.staleReason = L("已過週重置時間，等待新資料", "已过周重置时间，等待新数据", "Weekly reset passed. Awaiting a new reading.")
            }
            claudeQuota = localQuota
        } else {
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

    func applyClaudeQuotaResult(_ result: QuotaFetchResult, activeOrgId: String? = nil, codeOrgId: String? = nil) {
        if let activeOrgId, claudeQuota.organizationId?.caseInsensitiveCompare(activeOrgId) != .orderedSame {
            applyClaudeLocalQuota(nil, activeOrgId: activeOrgId)
        }
        claudeLastCheckedAt = Date()
        claudeAccessDenied = result.isAccessDenied
        switch result {
        case .success(var snapshot):
            saveBackoff(nil)
            claudeQuotaError = nil
            claudeCodeOrgId = codeOrgId
            if let org = claudeQuota.organizationId,
               (snapshot.organizationId ?? codeOrgId)?.caseInsensitiveCompare(org) == .orderedSame {
                claudeDesktopWeeklyReset = snapshot.windows.first { $0.label == "每週限額" }?.resetsAt
                if let reset = claudeDesktopWeeklyReset { rememberWeeklyReset(reset, org: org) }
            } else {
                claudeDesktopWeeklyReset = nil
            }
            snapshot.planLabel = "CLI · " + (snapshot.planLabel ?? "Claude Code")
            claudeOfficialQuota = snapshot
        case .authExpired(let message):
            claudeQuotaError = message
            claudeOfficialQuota = nil
        case .accessDenied(let message), .unavailable(let message), .rateLimited(let message, _):
            if case .rateLimited(_, let after) = result {
                saveBackoff(.next(after: claudeBackoff, retryAfter: after))
                claudeQuotaError = nil
            } else {
                claudeQuotaError = message
            }
            if var previous = claudeOfficialQuota, codeOrgId?.lowercased() == claudeCodeOrgId?.lowercased(),
               (previous.updatedAt ?? .distantPast) > (claudeQuota.updatedAt ?? .distantPast) {
                previous.isStale = true
                previous.staleReason = message
                claudeOfficialQuota = previous
            } else {
                claudeOfficialQuota = nil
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
        refreshingDeepSeekAccount = nil
        return deepSeekSeqCounter.increment()
    }

    nonisolated private func currentDeepSeekSeq() -> UInt64 {
        deepSeekSeqCounter.get()
    }

    @discardableResult
    func refreshDeepSeekOnly(interactive: Bool = false) async -> RefreshOutcome<DeepSeekSnapshot> {
        guard !isDemoDataMode else { return .superseded }
        if let refreshingDeepSeekAccount, refreshingDeepSeekAccount == settings.activeDeepSeekAccount {
            return .superseded
        }
        let mySeq = nextDeepSeekSeq()
        guard let active = settings.activeDeepSeekAccount else {
            var empty = DeepSeekSnapshot()
            empty.isConfigured = false
            self.deepSeekSnapshot = empty
            return .applied(empty)
        }

        refreshingDeepSeekAccount = active
        defer { if currentDeepSeekSeq() == mySeq { refreshingDeepSeekAccount = nil } }
        let fetched = await deepSeekService.fetchBalance(account: active, interactive: interactive) { [weak self] in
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
            prev.needsKeychainAccess = fetched.needsKeychainAccess
            prev.credentialRejected = fetched.credentialRejected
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
            let previousKey: String?
            do {
                previousKey = existingAccount != nil ? try deepSeekService.keyBeforeSaving(id) : nil
            } catch {
                return .failure(NSError(domain: "AIQuota.Keychain", code: Int(errSecInteractionNotAllowed), userInfo: [
                    NSLocalizedDescriptionKey: L("無法核對原金鑰，已保留原設定與餘額基準。請先授權讀取鑰匙圈再重試。", "无法核对原密钥，已保留原设置与余额基准。请先授权读取钥匙串再重试。", "Could not verify the existing key. Settings and balance history are unchanged. Grant Keychain access and retry.")
                ]))
            }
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

    func deleteDeepSeekAccount(id: UUID) -> Bool {
        let status = DeepSeekService.deleteAPIKey(for: id)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        _ = nextDeepSeekSeq()
        settings.deepSeekAccounts.removeAll { $0.id == id }
        if settings.selectedDeepSeekAccountId == id {
            settings.selectedDeepSeekAccountId = settings.deepSeekAccounts.first?.id
        }
        saveSettings()
        Task { await refreshDeepSeekOnly() }
        return true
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
