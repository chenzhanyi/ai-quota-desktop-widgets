import Foundation

// Produce opt-in fragments only. No client configuration is opened, rewritten or installed.
enum IslandConfig {
    /// 預設輸出位置：~/Library/Application Support/AIQuota/capsule-config（開發版為 AIQuota-Dev）。
    static var defaultFolder: URL { AppVariant.supportDirectory.appendingPathComponent("capsule-config", isDirectory: true) }

    /// 已知的舊版執行檔特徵。只比對字串，不保存或輸出任何設定內容。
    static let legacyMarkers = ["AIQuota Island.app/Contents/MacOS/Island", "island_bridge.py", "island_connect.py"]

    /// 只在使用者主動產生接入片段時唯讀檢查。不讀 ~/.claude.json 等可能含帳戶資料的檔案。
    static let clientConfigs = [
        ".claude/settings.json", ".claude/settings.local.json",
        ".codex/config.toml", ".codex/hooks.json",
        "Library/Application Support/Claude/claude_desktop_config.json",
        ".gemini/antigravity/mcp_config.json", ".gemini/settings.json",
        ".dsh/config.toml", ".dsh/mcp.json"
    ]

    struct LegacyHit: Equatable { let file: String; let count: Int }

    static func scanLegacy(home: URL) -> [LegacyHit] {
        var hits = [LegacyHit]()
        for relative in clientConfigs {
            let path = home.appendingPathComponent(relative).path
            var s = stat()
            guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size <= 2 << 20,
                  let data = FileManager.default.contents(atPath: path) else { continue }
            let text = String(decoding: data, as: UTF8.self)
            let count = legacyMarkers.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
            if count > 0 { hits.append(LegacyHit(file: "~/" + relative, count: count)) }
        }
        return hits
    }

    @discardableResult
    static func generate(into folder: URL? = nil, executable override: String? = nil,
                         home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let fm = FileManager.default
        let out = (folder ?? defaultFolder).standardizedFileURL
        guard let executable = override ?? Bundle.main.executableURL?.resolvingSymlinksInPath().path,
              executable.hasPrefix("/"), executable.rangeOfCharacter(from: .controlCharacters) == nil else { throw Wire.Failure.invalid }
        try fm.createDirectory(at: out, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = out.resolvingSymlinksInPath()
        var s = stat()
        guard lstat(real.path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR, s.st_uid == getuid() else { throw Wire.Failure.invalid }
        func save(_ filename: String, _ data: Data) throws {
            let path = real.appendingPathComponent(filename)
            var st = stat()
            if lstat(path.path, &st) == 0, st.st_mode & S_IFMT != S_IFREG { throw Wire.Failure.invalid }
            try (data + Data([10])).write(to: path, options: .atomic)
            chmod(path.path, 0o600)
        }
        func json(_ filename: String, _ packet: Packet) throws {
            try save(filename, JSONSerialization.data(withJSONObject: packet, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
        }
        var files = [String]()
        for service in Service.allCases {
            let name = service.rawValue
            try json(name + "-mcp.json", ["command": executable, "args": ["--mcp", name]])
            files.append(name + "-mcp.json")
            if service == .codex {
                let quoted = String(decoding: try JSONEncoder().encode(executable), as: UTF8.self)
                    .replacingOccurrences(of: "\\/", with: "/")
                let text = """
                    [mcp_servers.aiquota_island]
                    command = \(quoted)
                    args = ["--mcp","codex"]
                    tool_timeout_sec = 615
                    """
                try save("codex-mcp.toml", Data(text.utf8))
                files.append("codex-mcp.toml")
            }
            if service == .deepseek || service == .grok { continue }
            let command = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "' --hook " + name
            func handler(_ seconds: Int) -> Packet { ["type": "command", "command": command, "timeout": seconds] }
            if service == .antigravity {
                let ag: Packet = ["enabled": true, "Stop": [handler(5)]]
                try json(name + "-hooks.json", ["aiquota-island": ag])
            } else {
                var hooks: Packet = ["Stop": [["hooks": [handler(5)]]], "PermissionRequest": [["hooks": [handler(60)]]]]
                if service == .claude {
                    let pre: Packet = ["matcher": "AskUserQuestion", "hooks": [handler(300)]]
                    hooks["PreToolUse"] = [pre]
                }
                try json(name + "-hooks.json", ["hooks": hooks])
            }
            files.append(name + "-hooks.json")
        }
        let hits = scanLegacy(home: home)
        let legacy = hits.isEmpty
            ? "未在已知設定檔中找到舊版膠囊路徑。"
            : hits.map { "- \($0.file)：\($0.count) 處舊路徑" }.joined(separator: "\n")
        let guide = """
            # AI 額度 · 任務膠囊接入片段

            本資料夾只含範本，程式不會自動安裝或修改任何客戶端設定。

            執行檔：\(executable)
            通道：~/Library/Caches/\(CapsuleRuntime.channel)/events.sock

            ## 產生的檔案（\(files.count) 份）
            \(files.map { "- " + $0 }.joined(separator: "\n"))

            ## 所有對話的提醒與回覆

            在「偏好設定 → 任務膠囊」開啟「監聽所有對話」，新事件不依對話名稱篩選。
            本機紀錄和輔助使用只提供可辨識的提醒。要直接提交問卷，需由工具呼叫 aq_ask、
            Claude 的 AskUserQuestion Hook 或可核對的 Grok Bot 原生問卷發起。
            Claude 和 Codex 的 PermissionRequest 只支援拒絕本次操作或交還原程式。
            Codex 可能將新增的 Hook 標為未信任。請自行核對程式、完整路徑和參數後，
            在 Codex 檢閱信任狀態。接收器自檢不會啟用 Hook，也無法證明客戶端已接通。

            ## 從獨立版 AIQuota Island 遷移（預覽）
            \(legacy)

            需要遷移時，請在對應設定檔把舊的 `…/AIQuota Island.app/Contents/MacOS/Island`
            換成上方執行檔路徑，參數（--mcp／--hook 平台名稱）保持不變。合併前先備份原檔，
            並以一次性測試對話核對。這份清單只比對字串，沒有複製或上傳設定內容。

            ## 回退
            1. 在 AI 額度選單關閉「任務膠囊」總開關，或結束 AI 額度。
            2. 把設定檔還原為備份，或改回舊版 Island 執行檔路徑，再開啟舊版 AIQuota Island。
            3. 舊版與新版共用同一通道，但同一時間只有一方能持有接收器，不會互相搶占。
            """
        try save("README.md", Data(guide.utf8))
        return real
    }
}
