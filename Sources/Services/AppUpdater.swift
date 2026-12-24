import AppKit
import Foundation

struct RemoteCommitInfo: Equatable {
    var sha: String
    var shortSHA: String { String(sha.prefix(7)) }
    var message: String?
    var committedAt: Date?
    var htmlURL: String?
    var repoURL: String = AppUpdater.defaultRepoURL
}

enum UpdatePhase: Equatable {
    case idle
    case checking
    case upToDate(currentSHA: String)
    case updateAvailable(currentSHA: String, remote: RemoteCommitInfo)
    case releaseChecked(newerVersion: String?)
    case pulling
    case building
    case installing
    case failed(String)
}

@MainActor
final class AppUpdater: ObservableObject {
    nonisolated static let defaultRepoURL = "https://github.com/chenzhanyi/ai-quota-desktop-widgets.git"
    nonisolated static let releasesURL = URL(string: "https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases")!
    let usesReleaseUpdates: Bool

    @Published var phase: UpdatePhase = .idle
    @Published var progressLog: [String] = []
    @Published var lastCheckedAt: Date?
    private var lastCheckedRepoURL: String = ""
    private var checkRequestSeq: UInt64 = 0

    typealias RemoteLookup = @MainActor (String) async -> RemoteCommitInfo?
    private let lookupRemote: RemoteLookup

    init(usesReleaseUpdates: Bool = AppVariant.isDistribution, lookupRemote: RemoteLookup? = nil) {
        self.usesReleaseUpdates = usesReleaseUpdates
        self.lookupRemote = lookupRemote ?? { repo in
            if let info = await Self.fetchGitHubCommitAPI(repoURL: repo) { return info }
            return await Self.fetchViaGitLsRemote(repoURL: repo)
        }
    }

    func consumeLastSwapError(at errorURL: URL? = nil) {
        // 若前次背景替換失敗並寫入錯誤紀錄，於下次開啟時主動提示並清理
        let errLog = errorURL ?? Self.lastSwapErrorLogURL
        if let raw = try? String(contentsOf: errLog, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                self.phase = .failed(trimmed)
            }
            try? FileManager.default.removeItem(at: errLog)
        }
    }

    var isActivelyUpdating: Bool {
        switch phase {
        case .pulling, .building, .installing:
            return true
        default:
            return false
        }
    }

    func invalidateIfRepoChanged(_ newRepoURL: String) {
        let norm = Self.normalizeRepoURL(newRepoURL)
        guard !isActivelyUpdating else { return }
        if !lastCheckedRepoURL.isEmpty && norm == lastCheckedRepoURL { return }
        // 即使正在 checking 也要遞增序號並立即失效舊請求，防止延遲回覆把舊倉庫更新按鈕帶回畫面
        checkRequestSeq &+= 1
        lastCheckedRepoURL = norm
        phase = .idle
        progressLog = []
    }

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
    }

    var currentCommitSHA: String {
        let raw = (Bundle.main.infoDictionary?["GitCommitSHA"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw
    }

    var currentShortSHA: String {
        currentCommitSHA.isEmpty ? L("本地開發版", "本地开发版", "Dev Build") : String(currentCommitSHA.prefix(7))
    }

    var hasUpdateAvailable: Bool {
        if case .updateAvailable = phase { return true }
        if case .releaseChecked(.some) = phase { return true }
        return false
    }

    var isBusy: Bool {
        switch phase {
        case .checking, .pulling, .building, .installing:
            return true
        default:
            return false
        }
    }

    private static var updaterWorkspaceDir: URL {
        AppVariant.supportDirectory
            .appendingPathComponent("updater-repo", isDirectory: true)
    }

    private static var lastSwapErrorLogURL: URL {
        AppVariant.supportDirectory
            .appendingPathComponent("last-update-error.log")
    }

    // MARK: - 1. 檢查線上倉庫最新版本

    func checkForUpdates(repoURL: String) async {
        guard !isActivelyUpdating else { return }
        let cleanRepo = usesReleaseUpdates ? Self.defaultRepoURL : Self.normalizeRepoURL(repoURL)
        checkRequestSeq &+= 1
        let mySeq = checkRequestSeq
        lastCheckedRepoURL = cleanRepo
        guard validateRepository(cleanRepo) else { return }
        phase = .checking

        if usesReleaseUpdates {
            let result: UpdatePhase
            do {
                let url = URL(string: "https://api.github.com/repos/chenzhanyi/ai-quota-desktop-widgets/releases")!
                var request = URLRequest(url: url, timeoutInterval: 12)
                request.setValue("AIQuota-Mac-Updater/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                result = .releaseChecked(newerVersion: try Self.newerMacRelease(in: data, than: currentVersion))
            } catch {
                result = .failed(L("無法檢查發行版本，請稍後再試。", "无法检查发布版本，请稍后重试。", "Could not check releases. Try again later."))
            }
            guard mySeq == checkRequestSeq else { return }
            lastCheckedAt = Date()
            phase = result
            return
        }

        // 優先查詢 GitHub REST API（可拿到 commit 訊息與時間），若遇限流回退 git ls-remote
        let remoteInfo = await lookupRemote(cleanRepo)

        // 若檢查途中使用者已切換倉庫網址或啟動新檢查，直接丟棄過時結果
        guard mySeq == checkRequestSeq, lastCheckedRepoURL == cleanRepo else { return }

        lastCheckedAt = Date()

        guard var remote = remoteInfo, !remote.sha.isEmpty else {
            phase = .failed(L("無法連線至線上倉庫，請確認網路或倉庫網址是否正確", "无法连接至在线仓库，请确认网络或仓库地址是否正确", "Could not reach remote repository. Check your network or repo URL."))
            return
        }
        remote.repoURL = cleanRepo

        let local = currentCommitSHA
        if !local.isEmpty && local.lowercased() == remote.sha.lowercased() {
            phase = .upToDate(currentSHA: local)
        } else {
            phase = .updateAvailable(currentSHA: local, remote: remote)
        }
    }

    /// Only use version metadata for the notification. Never open an API-provided URL
    /// or treat a mobile-only release, source archive or older tag as a Mac update.
    nonisolated static func newerMacRelease(in data: Data, than current: String) throws -> String? {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String }
            let tag_name: String
            let draft, prerelease: Bool
            let assets: [Asset]
        }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        var latest = current
        for release in releases where !release.draft && !release.prerelease {
            let tag = release.tag_name
            guard tag.wholeMatch(of: #/v[0-9]+\.[0-9]+\.[0-9]+/#) != nil,
                  release.assets.contains(where: { $0.name == "AIQuota-\(tag)-macOS-arm64.dmg" }) else { continue }
            let version = String(tag.dropFirst())
            if version.compare(latest, options: .numeric) == .orderedDescending { latest = version }
        }
        return latest == current ? nil : latest
    }

    // MARK: - 2. 先比對線上與本機版本，有新版才拉取編譯並自動重啟（force=true 時才強制重編）

    func performUpdate(repoURL: String, expectedSHA: String? = nil, force: Bool = false) async {
        guard !isBusy else { return }
        guard !usesReleaseUpdates else {
            phase = .failed(L("請從 GitHub Releases 下載 Mac 發行版。", "请从 GitHub Releases 下载 Mac 发布版。", "Download the Mac app from GitHub Releases."))
            return
        }
        let cleanRepo = Self.normalizeRepoURL(repoURL)
        lastCheckedRepoURL = cleanRepo
        progressLog = []
        guard validateRepository(cleanRepo) else { return }

        // 開發驗收版不得替換 /Applications 內使用中的正式版。
        if AppVariant.isDevelopment {
            phase = .failed(L("開發驗收版不執行線上更新，請以 build.sh 重新建置。", "开发验收版不执行在线更新，请以 build.sh 重新构建。", "Development builds never self-update. Rebuild with build.sh."))
            return
        }

        // 先比對遠端與本機 Commit SHA，若已一致直接顯示「已是最新版本」；若遠端已前進超過使用者確認的 SHA，先提示新版本讓使用者重新確認
        if !force {
            phase = .checking
            checkRequestSeq &+= 1
            let sequence = checkRequestSeq
            let remoteInfo = await lookupRemote(cleanRepo)
            guard sequence == checkRequestSeq, lastCheckedRepoURL == cleanRepo else { return }
            lastCheckedAt = Date()

            guard var remote = remoteInfo, !remote.sha.isEmpty else {
                let message = L("無法確認遠端版本，已停止更新。請檢查網路或倉庫網址。", "无法确认远程版本，已停止更新。请检查网络或仓库地址。", "Could not verify the remote version. Check the network or repository URL.")
                phase = .failed(message)
                appendLog(message)
                return
            }
            remote.repoURL = cleanRepo
            let local = currentCommitSHA
            if !local.isEmpty && local.lowercased() == remote.sha.lowercased() {
                phase = .upToDate(currentSHA: local)
                return
            }
            if let expectedSHA, !expectedSHA.isEmpty, remote.sha.lowercased() != expectedSHA.lowercased() {
                phase = .updateAvailable(currentSHA: local, remote: remote)
                appendLog(L(
                    "遠端分支已前進至 Commit \(remote.shortSHA)（原確認為 \(String(expectedSHA.prefix(7)))），請再次點擊確認更新。",
                    "远端分支已前进至 Commit \(remote.shortSHA)（原确认为 \(String(expectedSHA.prefix(7)))），请再次点击确认更新。",
                    "Remote main advanced to \(remote.shortSHA) (previously \(String(expectedSHA.prefix(7)))). Click again to confirm."
                ))
                return
            }
        }

        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/git") else {
            phase = .failed(L("找不到系統 git 工具，請先執行 xcode-select --install", "找不到系统 git 工具，请先执行 xcode-select --install", "System git not found. Run xcode-select --install first."))
            return
        }
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/swiftc") else {
            phase = .failed(L("找不到系統 Swift 編譯器 (swiftc)，請先執行 xcode-select --install", "找不到系统 Swift 编译器 (swiftc)，请先执行 xcode-select --install", "System Swift compiler (swiftc) not found. Run xcode-select --install first."))
            return
        }

        let repoDir = Self.updaterWorkspaceDir
        phase = .pulling
        appendLog(L("正在從線上倉庫拉取最新程式碼 (\(cleanRepo))…", "正在从在线仓库拉取最新代码 (\(cleanRepo))…", "Pulling latest source from \(cleanRepo)…"))

        let pullResult = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
            let fm = FileManager.default
            let gitDir = repoDir.appendingPathComponent(".git")

            do {
                try fm.createDirectory(at: repoDir.deletingLastPathComponent(), withIntermediateDirectories: true)

                if fm.fileExists(atPath: gitDir.path) {
                    let change = Self.runShell("/usr/bin/git", args: ["-C", repoDir.path, "remote", "set-url", "origin", cleanRepo], timeout: 15)
                    guard change.status == 0 else { return .failure(Self.err(change.stderr)) }
                    let fetch = Self.runShell("/usr/bin/git", args: ["-C", repoDir.path, "fetch", "--depth=1", "origin", "main"], timeout: 60)
                    if fetch.status != 0 {
                        // 快取損毀時重建 clone
                        try? fm.removeItem(at: repoDir)
                    } else {
                        let reset = Self.runShell("/usr/bin/git", args: ["-C", repoDir.path, "reset", "--hard", "origin/main"], timeout: 20)
                        if reset.status != 0 {
                            return .failure(Self.err(L("git reset 失敗：\(reset.stderr)", "git reset 失败：\(reset.stderr)", "git reset failed: \(reset.stderr)")))
                        }
                    }
                }

                if !fm.fileExists(atPath: gitDir.path) {
                    try? fm.removeItem(at: repoDir)
                    let clone = Self.runShell("/usr/bin/git", args: ["clone", "--depth=1", "--branch", "main", cleanRepo, repoDir.path], timeout: 90)
                    if clone.status != 0 {
                        return .failure(Self.err(L("git clone 失敗：\(clone.stderr)", "git clone 失败：\(clone.stderr)", "git clone failed: \(clone.stderr)")))
                    }
                }

                let head = Self.runShell("/usr/bin/git", args: ["-C", repoDir.path, "rev-parse", "HEAD"], timeout: 10)
                return .success(head.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            } catch {
                return .failure(error)
            }
        }.value

        let localFullSHA = currentCommitSHA
        let fetchedSHA: String
        switch pullResult {
        case .failure(let error):
            phase = .failed(error.localizedDescription)
            appendLog("❌ \(error.localizedDescription)")
            return
        case .success(let newFullSHA):
            guard newFullSHA.range(of: #"^[0-9a-fA-F]{40}$"#, options: .regularExpression) != nil else {
                phase = .failed(L("無法確認版本。", "无法确认版本。", "Cannot verify the fetched commit."))
                return
            }
            fetchedSHA = newFullSHA
            // 二次保險：拉取後若發現遠端 HEAD 與本機完全相同且非強制重編，直接中止編譯並顯示已是最新
            if !force, !localFullSHA.isEmpty, localFullSHA.lowercased() == newFullSHA.lowercased() {
                progressLog = []
                phase = .upToDate(currentSHA: localFullSHA)
                return
            }
            // 三次保險：若使用者確認了指定 SHA，拉取後實際 HEAD 不符則中止編譯，要求重新確認
            if !force, let expectedSHA, !expectedSHA.isEmpty, newFullSHA.lowercased() != expectedSHA.lowercased() {
                let updatedRemote = RemoteCommitInfo(sha: newFullSHA, message: nil, committedAt: nil, htmlURL: nil, repoURL: cleanRepo)
                phase = .updateAvailable(currentSHA: localFullSHA, remote: updatedRemote)
                appendLog(L(
                    "拉取到的 Commit 為 \(updatedRemote.shortSHA)，與先前確認的 \(String(expectedSHA.prefix(7))) 不同，已暫停編譯，請重新確認。",
                    "拉取到的 Commit 为 \(updatedRemote.shortSHA)，与先前确认的 \(String(expectedSHA.prefix(7))) 不同，已暂停编译，请重新确认。",
                    "Fetched commit \(updatedRemote.shortSHA) differs from confirmed \(String(expectedSHA.prefix(7))). Paused for re-confirmation."
                ))
                return
            }
            appendLog(L("✓ 已拉取最新版本 Commit \(String(newFullSHA.prefix(7)))", "✓ 已拉取最新版本 Commit \(String(newFullSHA.prefix(7)))", "✓ Pulled latest commit \(String(newFullSHA.prefix(7)))"))
        }

        // Recheck the running app's public signing identity before staging and after copying.
        let signing = AppSigning.running
        guard signing != .invalid else {
            phase = .failed(L("無法核對目前程式簽章，已停止更新。","无法核对当前程序签名，已停止更新。","Could not verify the current signing identity. Update stopped."))
            return
        }
        guard confirmBuild(cleanRepo, sha: fetchedSHA, signing: signing) else {
            phase = .idle
            return
        }
        let requiredIdentity = signing.requirement
        // Step 2: 執行 build.sh 編譯最新 App Bundle 並驗證簽章
        phase = .building
        appendLog(L("正在本機編譯新版，可能需要幾分鐘…", "正在本机编译新版，可能需要几分钟…", "Building locally. This may take a few minutes…"))

        let buildResult = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
            let buildScript = repoDir.appendingPathComponent("build.sh")
            guard FileManager.default.fileExists(atPath: buildScript.path) else {
                return .failure(Self.err(L("倉庫中找不到 build.sh 編譯腳本", "仓库中找不到 build.sh 编译脚本", "build.sh not found in repository")))
            }
            let res = Self.runShell("/bin/bash", args: [buildScript.path], cwd: repoDir.path, timeout: 900)
            guard res.status == 0 else {
                let tail = String((res.stderr.isEmpty ? res.stdout : res.stderr).suffix(300))
                return .failure(Self.err(L("編譯失敗：\(tail)", "编译失败：\(tail)", "Build failed: \(tail)")))
            }
            let builtApp = repoDir.appendingPathComponent("build/AI 額度.app")
            let builtExec = builtApp.appendingPathComponent("Contents/MacOS/AIQuota")
            guard FileManager.default.isExecutableFile(atPath: builtExec.path) else {
                return .failure(Self.err(L("編譯完成但未找到可執行檔 AIQuota", "编译完成但未找到可执行文件 AIQuota", "Build finished but AIQuota binary was missing")))
            }
            let requirement = requiredIdentity.map { ["-R="+$0] } ?? []
            let verify = Self.runShell("/usr/bin/codesign", args: ["--verify", "--deep", "--strict"] + requirement + [builtApp.path], timeout: 20)
            if requiredIdentity != nil && verify.status != 0 {
                return .failure(Self.err(L("新版簽章未通過原有身分檢查，已保留目前版本。","新版签名未通过原有身份检查，已保留当前版本。","Signing identity check failed. The current app has been kept.")))
            }
            guard verify.status == 0 else {
                let detail = String((verify.stderr.isEmpty ? verify.stdout : verify.stderr).suffix(200))
                return .failure(Self.err(L("新版簽章驗證失敗：\(detail)", "新版签名验证失败：\(detail)", "Code signature verification failed: \(detail)")))
            }
            return .success(builtApp)
        }.value

        let stagedAppURL: URL
        switch buildResult {
        case .failure(let error):
            phase = .failed(error.localizedDescription)
            appendLog("❌ \(error.localizedDescription)")
            return
        case .success(let url):
            stagedAppURL = url
            appendLog(L("✓ 新版本編譯與簽章完成", "✓ 新版本编译与签名完成", "✓ Compiled and signed successfully"))
        }

        // Step 3: 判斷安裝目標路徑（若目前從 .app 執行則原地更新，否則安裝至 /Applications/AI 額度.app）
        phase = .installing
        let targetAppPath: String = {
            let bundlePath = Bundle.main.bundleURL.path
            if bundlePath.hasSuffix(".app") {
                return bundlePath
            }
            return "/Applications/AI 額度.app"
        }()

        appendLog(L("正在替換 \(targetAppPath) 並重新啟動…", "正在替换 \(targetAppPath) 并重新启动…", "Replacing \(targetAppPath) and relaunching…"))

        // 啟動獨立背景腳本：同磁碟暫存 -> 驗證可執行檔與簽章 -> 確認舊程序退出 -> 原子替換並於失敗時自動回復舊版
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let swapScript = Self.makeSafeSwapScript(
            currentPID: currentPID,
            stagedPath: stagedAppURL.path,
            targetPath: targetAppPath,
            errorLogPath: Self.lastSwapErrorLogURL.path,
            requiredIdentity: requiredIdentity
        )

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/bash")
        launcher.arguments = ["-c", swapScript]
        launcher.environment = Self.toolEnvironment
        do {
            try launcher.run()
            try? await Task.sleep(nanoseconds: 350_000_000)
            NSApp.terminate(nil)
        } catch {
            phase = .failed(L("無法啟動更新替換程序：\(error.localizedDescription)", "无法启动更新替换程序：\(error.localizedDescription)", "Failed to launch updater swapper: \(error.localizedDescription)"))
        }
    }

    /// 產生具備同磁碟暫存、簽章驗證、退出確認與失敗自動回復舊版能力的替換腳本（可於隔離目錄單元測試）
    nonisolated static func makeSafeSwapScript(
        currentPID: Int32,
        stagedPath: String,
        targetPath: String,
        errorLogPath: String,
        verifyCodesign: Bool = true,
        requiredIdentity: String? = nil
    ) -> String {
        let q: (String) -> String = { s in
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let targetDir = (targetPath as NSString).deletingLastPathComponent
        let template = (targetDir as NSString).appendingPathComponent(".aiquota.XXXXXXXX")
        let requirement = requiredIdentity.map { q("-R="+$0) + " " } ?? ""
        let verifyLine = verifyCodesign
            ? "/usr/bin/codesign --verify --deep --strict \(requirement)\"$STAGING\" >/dev/null 2>&1"
            : ":"

        return """
        (
          TARGET=\(q(targetPath))
          SRC=\(q(stagedPath))
          ERRLOG=\(q(errorLogPath))
          log_err() {
            mkdir -p "$(dirname "$ERRLOG")" 2>/dev/null || true
            printf "%s\n" "$1" > "$ERRLOG"
          }
          umask 077
          rm -f "$ERRLOG" 2>/dev/null || true
          WORK=$(/usr/bin/mktemp -d \(q(template))) || { log_err "Could not create private staging directory"; /usr/bin/open "$TARGET"; exit 1; }
          STAGING="$WORK/staged.app"
          BACKUP="$WORK/previous.app"
          trap 'rm -rf "$STAGING"; rmdir "$WORK" 2>/dev/null || true' EXIT
          if ! /bin/cp -R "$SRC" "$STAGING" 2>/dev/null; then
            log_err "Copy new app to staging failed; previous version preserved."
            rm -rf "$STAGING" 2>/dev/null || true
            /usr/bin/open "$TARGET" >/dev/null 2>&1 || true
            exit 1
          fi
          if [ ! -x "$STAGING/Contents/MacOS/AIQuota" ]; then
            log_err "Staged executable missing; previous version preserved."
            rm -rf "$STAGING" 2>/dev/null || true
            /usr/bin/open "$TARGET" >/dev/null 2>&1 || true
            exit 1
          fi
          EXITED=0
          for i in $(seq 1 55); do
            if ! kill -0 \(currentPID) 2>/dev/null; then
              EXITED=1
              break
            fi
            sleep 0.15
          done
          if [ "$EXITED" -ne 1 ]; then
            log_err "Timed out waiting for previous AIQuota process to exit; update aborted safely."
            rm -rf "$STAGING" 2>/dev/null || true
            exit 1
          fi
          launch_replacement() {
            /usr/bin/open "$TARGET" || /usr/bin/open -n "$TARGET"
          }
          if [ -e "$TARGET" ]; then
            if ! /bin/mv "$TARGET" "$BACKUP" 2>/dev/null; then
              log_err "Could not back up existing app bundle; update aborted."
              rm -rf "$STAGING" 2>/dev/null || true
              launch_replacement >/dev/null 2>&1 || true
              exit 1
            fi
          fi
          if ! \(verifyLine); then
            log_err "New bundle signature check failed"
            [ -e "$BACKUP" ] && /bin/mv "$BACKUP" "$TARGET"
            launch_replacement >/dev/null 2>&1 || true
            exit 1
          fi
          if ! /bin/mv "$STAGING" "$TARGET" 2>/dev/null; then
            log_err "Atomic swap failed; restored previous version."
            rm -rf "$STAGING" 2>/dev/null || true
            [ -e "$BACKUP" ] && /bin/mv "$BACKUP" "$TARGET" 2>/dev/null || true
            launch_replacement >/dev/null 2>&1 || true
            exit 1
          fi
          if ! launch_replacement >/dev/null 2>&1; then
            log_err "New version failed to launch; rolled back to previous version."
            rm -rf "$TARGET" 2>/dev/null || true
            [ -e "$BACKUP" ] && /bin/mv "$BACKUP" "$TARGET" 2>/dev/null || true
            launch_replacement >/dev/null 2>&1 || true
            exit 1
          fi
          rm -rf "$BACKUP" 2>/dev/null || true
        ) >/dev/null 2>&1 &
        """
    }

    private func appendLog(_ text: String) {
        progressLog.append(text)
    }

    // MARK: - Helpers

    static func normalizeRepoURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return defaultRepoURL }
        guard let pair = parseGitHubOwnerRepo(trimmed) else { return "" }
        return "https://github.com/\(pair.owner)/\(pair.repo).git"
    }

    private static func parseGitHubOwnerRepo(_ raw: String) -> (owner: String, repo: String)? {
        guard let url = URLComponents(string: raw, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              raw.lowercased().hasPrefix("https://github.com/") else { return nil }
        var path = String(url.percentEncodedPath.dropFirst())
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        let parts = path.components(separatedBy: "/")
        guard parts.count == 2,
              parts[0].range(of: #"^[a-zA-Z0-9][a-zA-Z0-9-]{0,38}$"#, options: .regularExpression) != nil,
              parts[1].range(of: #"^[a-zA-Z0-9_.-]{1,100}$"#, options: .regularExpression) != nil,
              ![".", ".."].contains(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    private func validateRepository(_ repo: String) -> Bool {
        guard !repo.isEmpty else {
            phase = .failed(L("請使用 https://github.com/擁有者/倉庫。", "请使用 https://github.com/所有者/仓库。", "Use https://github.com/owner/repository."))
            return false
        }
        return true
    }

    private func confirmBuild(_ repo: String, sha: String, signing: AppSigning) -> Bool {
        guard signing == .adHoc || repo.lowercased() != Self.defaultRepoURL.lowercased() else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("確認執行原始碼並替換程式", "确认执行源代码并替换应用", "Confirm building and replacing the app")
        let warning = signing == .adHoc
            ? L("目前是臨時簽章，無法核對新版開發者身分。", "当前是临时签名，无法核对新版开发者身份。", "The current ad hoc signature cannot verify developer continuity.")
            : L("這是自訂原始碼倉庫。", "这是自定义源代码仓库。", "This is a custom source repository.")
        alert.informativeText = warning + "\n" + L("將執行以下版本的 build.sh，請先確認來源可信。", "将执行以下版本的 build.sh，请先确认来源可信。", "This will run build.sh from the following commit. Verify that you trust the source.") + "\n\(repo)\n\(sha)"
        alert.addButton(withTitle: L("取消", "取消", "Cancel"))
        alert.addButton(withTitle: L("信任並更新", "信任并更新", "Trust and update"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func fetchGitHubCommitAPI(repoURL: String) async -> RemoteCommitInfo? {
        guard let pair = parseGitHubOwnerRepo(repoURL),
              let apiURL = URL(string: "https://api.github.com/repos/\(pair.owner)/\(pair.repo)/commits/main") else {
            return nil
        }
        var req = URLRequest(url: apiURL)
        req.timeoutInterval = 10
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("AIQuota-Mac-Updater/1.1", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sha = json["sha"] as? String, !sha.isEmpty else {
                return nil
            }
            var msg: String?
            var date: Date?
            if let commit = json["commit"] as? [String: Any] {
                if let fullMsg = commit["message"] as? String {
                    msg = fullMsg.split(separator: "\n").first.map(String.init)
                }
                if let committer = commit["committer"] as? [String: Any],
                   let dateStr = committer["date"] as? String {
                    date = Formatters.parseISO(dateStr)
                }
            }
            let htmlURL = json["html_url"] as? String
            return RemoteCommitInfo(sha: sha, message: msg, committedAt: date, htmlURL: htmlURL)
        } catch {
            return nil
        }
    }

    private static func fetchViaGitLsRemote(repoURL: String) async -> RemoteCommitInfo? {
        await Task.detached(priority: .utility) {
            let res = runShell("/usr/bin/git", args: ["ls-remote", repoURL, "refs/heads/main"], timeout: 15)
            guard res.status == 0 else { return nil }
            guard let firstToken = res.stdout.split(whereSeparator: { $0.isWhitespace }).first else {
                return nil
            }
            let sha = String(firstToken)
            guard sha.count >= 7 else { return nil }
            return RemoteCommitInfo(sha: sha, message: nil, committedAt: nil, htmlURL: nil)
        }.value
    }

    nonisolated static var toolEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("GIT_") && !["BASH_ENV", "ENV", "CDPATH"].contains($0.key)
        }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
        env["GIT_CONFIG_NOSYSTEM"] = "1"
        env["GIT_CONFIG_GLOBAL"] = "/dev/null"
        env["GIT_ALLOW_PROTOCOL"] = "https"
        env["GIT_TERMINAL_PROMPT"] = "0"
        return env
    }

    nonisolated private static func runShell(
        _ executable: String,
        args: [String],
        cwd: String? = nil,
        timeout: Double
    ) -> (stdout: String, stderr: String, status: Int32) {
        let env = toolEnvironment
        let gitOptions = ["-c", "protocol.file.allow=never", "-c", "protocol.ext.allow=never",
                          "-c", "http.followRedirects=false", "-c", "core.hooksPath=/dev/null"]
        let res = SubprocessRunner.run(
            executable: executable,
            args: executable == "/usr/bin/git" ? gitOptions + args : args,
            cwd: cwd,
            environment: env,
            timeout: timeout,
            captureStderr: true
        )
        return (res.stdout, res.stderr, res.status)
    }

    nonisolated private static func err(_ msg: String) -> NSError {
        NSError(domain: "AIQuota.Updater", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
