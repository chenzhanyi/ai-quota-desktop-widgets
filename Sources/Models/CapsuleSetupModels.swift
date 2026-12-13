import Foundation

/// The CLI, settings sheet and manual export share exactly the same arguments.
struct CapsuleFragments {
    typealias Object = [String: Any]
    let executable: String
    var shellPath: String { "'" + executable.replacingOccurrences(of:"'",with:"'\\''") + "'" }

    func mcp(_ name: String) -> Object { ["command":executable, "args":["--mcp",name]] }

    func codexTOML() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let quoted = String(decoding:try encoder.encode(executable), as:UTF8.self)
        return """
        [mcp_servers.aiquota_island]
        command = \(quoted)
        args = ["--mcp","codex"]
        tool_timeout_sec = 615
        """
    }

    func hooks(_ name: String) -> Object {
        func command(_ timeout: Int) -> Object {
            ["type":"command","command":shellPath + " --hook " + name,"timeout":timeout]
        }
        if name == "antigravity" {
            return ["aiquota-island":["enabled":true,"Stop":[command(5)]] as Object]
        }
        var events: Object = ["Stop":[["hooks":[command(5)]]], "PermissionRequest":[["hooks":[command(60)]]]]
        if name == "claude" {
            events["PreToolUse"] = [["matcher":"AskUserQuestion","hooks":[command(300)]] as Object]
        }
        return ["hooks":events]
    }

    var deepSeekPatch: String {
        let quoted = executable.replacingOccurrences(of:"'",with:"''")
        return """
        - insert:
            - id: mcp-aiquota-island
              name: '@deepseek-ai/dsh-mcp-client'
              config:
                serverName: aiquota_island
                transport: stdio
                command: '\(quoted)'
                args: ['--mcp', 'deepseek']
                toolCallTimeoutMs: 615000
        """
    }
}

enum CapsuleClient: String, CaseIterable, Codable, Sendable, Identifiable {
    case codex, claude, deepseek, antigravity, grok
    var id: String { rawValue }
    var name: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .deepseek: return "DeepSeek Harness"
        case .antigravity: return "Antigravity"
        case .grok: return "Grok Bot"
        }
    }
    var files: [String] {
        switch self {
        case .codex: return [".codex/config.toml",".codex/hooks.json"]
        case .claude: return [".claude/settings.json"]
        case .deepseek: return [".dsh/cordis.patch.yml"]
        case .antigravity: return [".gemini/config/mcp_config.json",".gemini/config/hooks.json"]
        case .grok: return []
        }
    }

    var detected: Bool {
        let apps: [String]
        switch self {
        case .claude: apps = ["Claude"]
        case .codex: apps = ["Codex","ChatGPT"]
        default: apps = [name]
        }
        let fm = FileManager.default
        return apps.contains { name in
            ["/Applications",fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
                .contains { fm.fileExists(atPath:$0 + "/" + name + ".app") }
        }
    }
}
