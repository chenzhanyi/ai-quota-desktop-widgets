import AppKit
import Foundation

struct RemoteCommitInfo: Equatable {
    var sha: String
    var shortSHA: String { String(sha.prefix(7)) }
    var message: String?
    var committedAt: Date?
    var htmlURL: String?
}

enum UpdatePhase: Equatable {
    case idle
    case checking
    case upToDate(currentSHA: String)
    case updateAvailable(currentSHA: String, remote: RemoteCommitInfo)
    case pulling
    case building
    case installing
    case failed(String)
}

@MainActor
final class AppUpdater: ObservableObject {
    static let defaultRepoURL = "https://github.com/chenzhanyi/ai-quota-desktop-widgets.git"

    @Published var phase: UpdatePhase = .idle
    @Published var progressLog: [String] = []
    @Published var lastCheckedAt: Date?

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
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("AIQuota", isDirectory: true)
            .appendingPathComponent("updater-repo", isDirectory: true)
    }

    // MARK: - 1. 檢查線上倉庫最新版本

    func checkForUpdates(repoURL: String) async {
        guard !isBusy else { return }
        let cleanRepo = Self.normalizeRepoURL(repoURL)
        phase = .checking

        // 優先查詢 GitHub REST API（可拿到 commit 訊息與時間），若遇限流回退 git ls-remote
        var remoteInfo = await Self.fetchGitHubCommitAPI(repoURL: cleanRepo)
        if remoteInfo == nil {
            remoteInfo = await Self.fetchViaGitLsRemote(repoURL: cleanRepo)
        }

        lastCheckedAt = Date()

        guard let remote = remoteInfo, !remote.sha.isEmpty else {
            phase = .failed(L("無法連線至線上倉庫，請確認網路或倉庫網址是否正確", "无法连接至在线仓库，请确认网络或仓库地址是否正确", "Could not reach remote repository. Check your network or repo URL."))
            return
        }

        let local = currentCommitSHA
        if !local.isEmpty && local.lowercased() == remote.sha.lowercased() {
            phase = .upToDate(currentSHA: local)
        } else {
            phase = .updateAvailable(currentSHA: local, remote: remote)
        }
    }

    // MARK: - 2. 先比對線上與本機版本，有新版才拉取編譯並自動重啟（force=true 時才強制重編）

    func performUpdate(repoURL: String, force: Bool = false) async {
        guard !isBusy else { return }
        let cleanRepo = Self.normalizeRepoURL(repoURL)
        progressLog = []

        // 先比對遠端與本機 Commit SHA，若已一致直接顯示「已是最新版本」，不拉取也不編譯！
        if !force {
            phase = .checking
            var remoteInfo = await Self.fetchGitHubCommitAPI(repoURL: cleanRepo)
            if remoteInfo == nil {
                remoteInfo = await Self.fetchViaGitLsRemote(repoURL: cleanRepo)
            }
            lastCheckedAt = Date()

            if let remote = remoteInfo, !remote.sha.isEmpty {
                let local = currentCommitSHA
                if !local.isEmpty && local.lowercased() == remote.sha.lowercased() {
                    phase = .upToDate(currentSHA: local)
                    return
                }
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
                    _ = Self.runShell("/usr/bin/git", args: ["-C", repoDir.path, "remote", "set-url", "origin", cleanRepo], timeout: 15)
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
        switch pullResult {
        case .failure(let error):
            phase = .failed(error.localizedDescription)
            appendLog("❌ \(error.localizedDescription)")
            return
        case .success(let newFullSHA):
            // 二次保險：拉取後若發現遠端 HEAD 與本機完全相同且非強制重編，直接中止編譯並顯示已是最新
            if !force, !localFullSHA.isEmpty, localFullSHA.lowercased() == newFullSHA.lowercased() {
                progressLog = []
                phase = .upToDate(currentSHA: localFullSHA)
                return
            }
            appendLog(L("✓ 已拉取最新版本 Commit \(String(newFullSHA.prefix(7)))", "✓ 已拉取最新版本 Commit \(String(newFullSHA.prefix(7)))", "✓ Pulled latest commit \(String(newFullSHA.prefix(7)))"))
        }

        // Step 2: 執行 build.sh 編譯最新 App Bundle
        phase = .building
        appendLog(L("正在使用系統 Swift 編譯新版本（約需 15～30 秒）…", "正在使用系统 Swift 编译新版本（约需 15～30 秒）…", "Compiling with system Swift (~15–30s)…"))

        let buildResult = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
            let buildScript = repoDir.appendingPathComponent("build.sh")
            guard FileManager.default.fileExists(atPath: buildScript.path) else {
                return .failure(Self.err(L("倉庫中找不到 build.sh 編譯腳本", "仓库中找不到 build.sh 编译脚本", "build.sh not found in repository")))
            }
            let res = Self.runShell("/bin/bash", args: [buildScript.path], cwd: repoDir.path, timeout: 180)
            guard res.status == 0 else {
                let tail = String((res.stderr.isEmpty ? res.stdout : res.stderr).suffix(300))
                return .failure(Self.err(L("編譯失敗：\(tail)", "编译失败：\(tail)", "Build failed: \(tail)")))
            }
            let builtApp = repoDir.appendingPathComponent("build/AI 額度.app")
            let builtExec = builtApp.appendingPathComponent("Contents/MacOS/AIQuota")
            guard FileManager.default.isExecutableFile(atPath: builtExec.path) else {
                return .failure(Self.err(L("編譯完成但未找到可執行檔 AIQuota", "编译完成但未找到可执行文件 AIQuota", "Build finished but AIQuota binary was missing")))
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

        // 啟動獨立背景腳本：等待當前進程退出 -> 原子替換 .app -> 重新開啟新版 App
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let swapScript = """
        (
          for i in $(seq 1 30); do
            if ! kill -0 \(currentPID) 2>/dev/null; then
              break
            fi
            sleep 0.15
          done
          rm -rf "\(targetAppPath)"
          cp -R "\(stagedAppURL.path)" "\(targetAppPath)"
          xattr -dr com.apple.quarantine "\(targetAppPath)" 2>/dev/null || true
          open "\(targetAppPath)"
        ) >/dev/null 2>&1 &
        """

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/bash")
        launcher.arguments = ["-c", swapScript]
        do {
            try launcher.run()
            try? await Task.sleep(nanoseconds: 350_000_000)
            NSApp.terminate(nil)
        } catch {
            phase = .failed("無法啟動更新替換程序：\(error.localizedDescription)")
        }
    }

    private func appendLog(_ text: String) {
        progressLog.append(text)
    }

    // MARK: - Helpers

    static func normalizeRepoURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return defaultRepoURL }
        return trimmed
    }

    /// 從 https://github.com/owner/repo(.git) 解析出 (owner, repo)
    private static func parseGitHubOwnerRepo(_ repoURL: String) -> (owner: String, repo: String)? {
        var clean = repoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasSuffix(".git") {
            clean = String(clean.dropLast(4))
        }
        guard let url = URL(string: clean),
              url.host?.lowercased().contains("github.com") == true else {
            return nil
        }
        let comps = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard comps.count >= 2 else { return nil }
        return (comps[0], comps[1])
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

    nonisolated private static func runShell(
        _ executable: String,
        args: [String],
        cwd: String? = nil,
        timeout: Double
    ) -> (stdout: String, stderr: String, status: Int32) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        if let cwd {
            proc.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return ("", error.localizedDescription, -1)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            return ("", "執行逾時", -1)
        }

        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (out, err, proc.terminationStatus)
    }

    nonisolated private static func err(_ msg: String) -> NSError {
        NSError(domain: "AIQuota.Updater", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
