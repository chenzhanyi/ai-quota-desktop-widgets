import AppKit
import ApplicationServices
import Foundation

/// 命令列模式在建立任何 UI 之前分流。協議、退出碼與標準輸出沿用 AIQuota Island 建置 12。
/// - `--hook <codex|claude|antigravity>`：讀 stdin 的 Hook JSON，回寫 stdout，永遠以 0 結束。
/// - `--mcp <平台>`：stdio MCP 伺服器（aq_ask、aq_done）。
/// - `--config [資料夾]`：產生九份接入片段與說明，不修改任何客戶端設定。
/// - `--check-receiver`：在臨時 HOME 啟動隔離接收器自檢。
/// - `--check-grok-access`：列出輔助使用與主控台狀態。
/// - `--demo`：正常啟動 App，並顯示一份多題示範（不攔截）。
enum CapsuleCLI {
    static func handle(_ args: [String]) {
        guard args.count > 1 else { return }
        let command = args[1]
        switch command {
        case "--hook", "--mcp":
            signal(SIGPIPE, SIG_IGN)
            guard args.count == 3, let provider = Service(rawValue: args[2]) else { exit(2) }
            if command == "--hook" {
                guard provider != .grok else { exit(2) }
                Connect.runHook(provider)
            }
            ToolServer(provider).run()
        case "--config":
            umask(0o077)
            guard args.count <= 3 else { exit(2) }
            let folder = args.count == 3 ? URL(fileURLWithPath: args[2], isDirectory: true) : nil
            do {
                let out = try IslandConfig.generate(into: folder)
                print(out.path)
                exit(0)
            } catch {
                print("設定片段建立失敗，請檢查目錄和檔案權限。")
                exit(1)
            }
        case "--check-grok-access":
            print("Grok Bot · AX \(AXIsProcessTrusted()) · console \(consoleUnlocked())")
            exit(0)
        case "--check-receiver":
            signal(SIGPIPE, SIG_IGN)
            let ok = LocalService.check()
            print(ok ? "PASS native receiver accepted and acknowledged an isolated event, then closed" : "FAIL receiver self-test")
            exit(ok ? 0 : 1)
        default:
            return
        }
    }
}
