import Foundation

@main
struct CapsuleSetupTests {
    static func main() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("aq-setup-\(UUID().uuidString)")
        try fm.createDirectory(at:home,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:home) }
        let path = "/Applications/AQ '用量'.app/Contents/MacOS/AIQuota"
        let setup = CapsuleSetup(home:home,executable:path)
        func url(_ file: String) -> URL { home.appendingPathComponent(file) }
        func put(_ file: String, _ text: String) throws {
            try fm.createDirectory(at:url(file).deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:url(file))
        }
        func verify(_ test: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try test() else { throw NSError(domain:message,code:1) }
        }
        let seeds = [
            ".codex/config.toml":"# preserved\r\n[projects.example]\r\ntrust_level = \"untrusted\"\r\n",
            ".codex/hooks.json":#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"old"}]}],"PermissionRequest":[]}}"#,
            ".claude/settings.json":#"{"nested":{"text":"[}{}] \" \u7532","amount":1234567890123456789},"hooks":{"Stop":[],"PreToolUse":[{"matcher":"Other","hooks":[]}]}}"#,
            ".gemini/config/mcp_config.json":#"{"mcpServers":{"keep":{"command":"preserved"}}}"#,
            ".gemini/config/hooks.json":#"{"other":{"enabled":false}}"#,
            ".dsh/cordis.patch.yml":"# existing patch\n[]\n"
        ]
        try verify(setup.inspect(.grok).status == .native,"Grok is native")
        for c in CapsuleClient.allCases where c != .grok {
            for seeded in [false,true] {
                if seeded { for file in c.files { try put(file,seeds[file]!) } }
                let preview = setup.inspect(c)
                try verify(preview.status == .available,"preview \(c) \(String(describing:preview.reason))")
                let installed = try setup.apply(preview,undo:false)
                try verify(installed.status == .installed && installed.canUndo,"installed \(c)")
                try verify(try setup.apply(installed,undo:false) == installed,"repeat install")
                try verify(CapsuleSetup(home:home,executable:path+".moved").inspect(c).status == .recovery,"moved app must not show connected")
                let journal = url("Library/Application Support/AIQuota/capsule-setup/"+c.rawValue+".json")
                let record = try String(contentsOf:journal,encoding:.utf8)
                try verify(!record.contains("preserved") && !record.contains("AIQuota.app"),"redacted undo record")
                for file in c.files {
                    let text = try String(contentsOf:url(file),encoding:.utf8)
                    try verify(text.contains("AIQuota"),"owned block")
                    if file.hasSuffix(".json") { _ = try JSONSerialization.jsonObject(with:Data(text.utf8)) }
                    if file.hasSuffix("settings.json") && seeded { try verify(text.contains("1234567890123456789"),"lossless JSON") }
                    if file.hasSuffix(".toml") { try verify(text.components(separatedBy:"[mcp_servers.aiquota_island]").count == 2,"one table") }
                    if file.hasSuffix(".yml") { try verify(text.contains("AQ ''用量''") && text.contains("- insert:"),"quoted patch") }
                }
                try verify(try setup.apply(installed,undo:true).status == .available,"undo")
                for file in c.files {
                    if seeded { try verify(try Data(contentsOf:url(file)) == Data(seeds[file]!.utf8),"exact restore \(file)") }
                    else { try verify(!fm.fileExists(atPath:url(file).path),"new file removed") }
                }
            }
        }
        let custom = CapsuleSetup(home:home,executable:path,environment:["CODEX_HOME":"/other","DSH_HOME":home.appendingPathComponent(".dsh").path])
        try verify(custom.inspect(.codex).status == .conflict && custom.inspect(.deepseek).status == .available,"respect custom paths")
        let sample = ".claude/settings.json"
        let preview = setup.inspect(.claude)
        try put(sample,"{}")
        do { _ = try setup.apply(preview,undo:false); throw CapsuleSetup.Failure.write }
        catch CapsuleSetup.Failure.changed { }
        let owned = try setup.apply(setup.inspect(.claude),undo:false)
        let touched = try Data(contentsOf:url(sample)) + Data([10])
        try touched.write(to:url(sample))
        try verify(!setup.inspect(.claude).canUndo,"edited after install")
        do { _ = try setup.apply(owned,undo:true); throw CapsuleSetup.Failure.write }
        catch CapsuleSetup.Failure.changed { }
        try verify(try Data(contentsOf:url(sample)) == touched,"preserve new edits")
        let hooks = ".codex/hooks.json"
        for invalid in ["{","[]",#"{"disableAllHooks":true}"#,#"{"hooks":[]}"#,#"{"hooks":{},"hooks":{}}"#,#"{"hooks":{"Stop":"invalid"}}"#,
                        #"{"hooks":{"Stop":[{"hooks":[{"command":"/old/Island --hook codex"}]}]}}"#] {
            try put(hooks,invalid)
            try verify(setup.inspect(.codex).status == .conflict,"malformed or existing command")
        }
        try fm.removeItem(at:url(hooks))
        try fm.createSymbolicLink(at:url(hooks),withDestinationURL:url(sample))
        try verify(setup.inspect(.codex).reason == .protectedFile,"symlink blocked")
        try verify(try String(contentsOf:url(".codex/config.toml"),encoding:.utf8) == seeds[".codex/config.toml"],"no partial install")
        try put(".dsh/cordis.patch.yml","not: a patch\n")
        try verify(setup.inspect(.deepseek).status == .conflict,"YAML map refused")
        try put(".gemini/config/mcp_config.json",#"{"mcpServers":{"aiquota_island":{"command":"unrelated"}}}"#)
        try verify(setup.inspect(.antigravity).status == .conflict,"name conflict")
        print("CapsuleSetupTests PASSED · preview, install, repeat, byte-exact undo, stale edit, malformed input, ownership and conflicts")
    }
}
