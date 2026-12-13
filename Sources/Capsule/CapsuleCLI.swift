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
        case "--setup":
            umask(0o077)
            setup(Array(args.dropFirst(2)))
        case "--call":
            guard args.count == 4, let provider = Service(rawValue:args[2]),
                  ["aq_ask","aq_done"].contains(args[3]) else { usage(2) }
            signal(SIGPIPE,SIG_IGN)
            ToolServer(provider).runOnce(args[3])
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
        case "--ax-outline":
            // Development builds only: a structural outline for adapting native forms.
            guard AppVariant.isDevelopment, args.count == 4, let provider = Service(rawValue:args[2]),
                  [.deepseek,.antigravity,.codex].contains(provider) else { exit(2) }
            exit(AXOutline.write(provider,to:URL(fileURLWithPath:args[3])) ? 0 : 1)
        case "--probe-form":
            guard AppVariant.isDevelopment, args.count == 4, let provider = Service(rawValue:args[2]),
                  [.deepseek,.antigravity].contains(provider) else { exit(2) }
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier:provider.bundleID)
            guard apps.count == 1, let app = apps.first else { exit(1) }
            let key = provider == .deepseek ? (ProcessInfo.processInfo.environment["AQ_FORM_KEY"] ?? "x") : "probe"
            let line = NativeForm(app:app,provider:provider,key:key,token:Progress(totalUnitCount:1)).probe()
            FileManager.default.createFile(atPath:args[3],contents:Data((line+"\n").utf8),attributes:[.posixPermissions:0o600])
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

    private static func usage(_ code: Int32) -> Never {
        print("""
        AIQuota --setup [status|install|undo] [all|codex claude deepseek antigravity grok] [--json] [--yes]
        安裝、復原預設只預覽。加 --yes 才寫入。install all 僅選擇偵測到的桌面程式。
        AIQuota --call <平台> aq_done
        AIQuota --call <平台> aq_ask  < questions.json
        """)
        exit(code)
    }

    private static func setup(_ args: [String]) -> Never {
        if args == ["--help"] { usage(0) }
        let json = args.contains("--json")
        let apply = args.contains("--yes")
        var words = args.filter { !["--yes","--json"].contains($0) }
        let verb = words.isEmpty ? "status" : words.removeFirst()
        guard ["status","install","undo"].contains(verb), !apply || verb != "status",
              !apply || !words.isEmpty else { usage(2) }
        let all = words.isEmpty || words == ["all"]
        let clients = all ? CapsuleClient.allCases : words.compactMap(CapsuleClient.init(rawValue:))
        guard all || (clients.count == words.count && Set(clients).count == clients.count) else { usage(2) }
        let engine = CapsuleSetup(home:Connect.home,executable:CapsuleSetup.current.executable,
                                  environment:ProcessInfo.processInfo.environment)
        let preview = clients.map { engine.inspect($0) }
        var results = [Packet]()
        var failed = false
        for row in preview {
            let client = row.client
            let skip = all && verb == "install" && row.status == .available && !client.detected
            var state = row.status.rawValue
            var issue = row.reason
            if skip { state = "notDetected" }
            else if row.status == .conflict || (row.status == .recovery && verb == "install") {
                failed = true
            } else if verb == "undo" && row.reason == .changed {
                failed = true
            } else if apply && ((verb == "install" && row.status == .available) || (verb == "undo" && row.canUndo)) {
                do {
                    let after = try engine.apply(row,undo:verb == "undo")
                    state = verb == "undo" ? "restored" : after.status.rawValue
                } catch {
                    issue = error as? CapsuleSetup.Failure ?? .write
                    state = "failed"
                    failed = true
                }
            }
            var result: Packet = ["client":client.rawValue,"status":state,"files":client.files.map { "~/"+$0 }]
            if let issue { result["reason"] = issue.rawValue }
            results.append(result)
            if !json {
                print("\(client.name)  \(state) \(issue?.rawValue ?? "")  " + client.files.map { "~/"+$0 }.joined(separator:"  "))
            }
        }
        if json {
            do { try Connect.write(["action":verb,"applied":apply,"clients":results,"ok":!failed]) }
            catch { exit(1) }
        } else if verb != "status" && !apply {
            print("預覽完成。確認後指定平台或 all，並加 --yes。")
        } else if verb == "install" {
            print("重新載入客戶端設定。Codex Hook 需自行檢閱信任。Grok Bot 的原生問卷在「任務膠囊」開啟，輔助使用請到「授權中心」。")
        }
        exit(failed ? 1 : 0)
    }
}

/// Roles, DOM ids and classes of a client's windows, plus labels of controls only.
/// Static text, field values and window titles are never written.
enum AXOutline {
    static func write(_ provider:Service,to url:URL) -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:provider.bundleID)
        guard AXIsProcessTrusted(), consoleUnlocked(), apps.count == 1, let app = apps.first else {
            try? "AX \(AXIsProcessTrusted()) apps \(apps.count)\n".write(to:url,atomically:true,encoding:.utf8); return false
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        Thread.sleep(forTimeInterval:0.6)
        func attr<T>(_ e:AXUIElement,_ k:String) -> T? {
            AXUIElementSetMessagingTimeout(e,0.2)
            var out:CFTypeRef?
            guard AXUIElementCopyAttributeValue(e,k as CFString,&out) == .success else { return nil }
            return out as? T
        }
        let labelled: Set<String> = ["AXButton","AXRadioButton","AXCheckBox","AXMenuItem","AXTab","AXPopUpButton"]
        var lines = [String](), count = 0
        func visit(_ e:AXUIElement,_ depth:Int) {
            count += 1
            guard count < 9000, depth < 80 else { return }
            let role:String = attr(e,kAXRoleAttribute) ?? "?"
            var line = String(repeating:" ",count:depth) + role
            if let sub:String = attr(e,kAXSubroleAttribute) { line += " /" + sub }
            if let id:String = attr(e,"AXDOMIdentifier"), !id.isEmpty { line += " #" + String(id.prefix(80)) }
            if let cls:[String] = attr(e,"AXDOMClassList"), !cls.isEmpty { line += " ." + cls.prefix(6).joined(separator:".") }
            if labelled.contains(role) {
                let t:String = attr(e,kAXTitleAttribute) ?? ""
                let d:String = attr(e,kAXDescriptionAttribute) ?? ""
                let n = (t.isEmpty ? d : t).replacingOccurrences(of:"\n",with:" ")
                if !n.isEmpty { line += " \"" + String(n.prefix(40)) + "\"" }
                if let v:Int = attr(e,kAXValueAttribute) { line += " =\(v)" }
                if let en:Bool = attr(e,kAXEnabledAttribute), !en { line += " disabled" }
            }
            if ["AXTextArea","AXTextField"].contains(role) {
                let v:String = attr(e,kAXValueAttribute) ?? ""
                line += " len=\(v.count)"
            }
            lines.append(line)
            for c:AXUIElement in attr(e,kAXChildrenAttribute) ?? [] { visit(c,depth+1) }
        }
        for w:AXUIElement in attr(root,kAXWindowsAttribute) ?? [] { visit(w,0) }
        let data = Data(lines.joined(separator:"\n").utf8)
        return FileManager.default.createFile(atPath:url.path,contents:data,attributes:[.posixPermissions:0o600])
    }
}
