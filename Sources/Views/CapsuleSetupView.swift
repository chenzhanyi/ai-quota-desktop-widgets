import AppKit
import SwiftUI

/// Shared by Access and Task Capsule. Inspect files only after opening this sheet.
struct CapsuleSetupButton: View {
    @ObservedObject var model: CapsuleSettingsModel
    let demo: Bool
    @State private var presented = false
    var body: some View {
        Button(L("接入助手…","接入助手…","Connect apps…")) { presented = true }
            .buttonStyle(.borderedProminent)
            .tint(ProviderKind.overview.brandColor)
            .sheet(isPresented:$presented) { CapsuleSetupView(model:model,demo:demo) }
    }
}

@MainActor
struct CapsuleSetupView: View {
    @ObservedObject var model: CapsuleSettingsModel
    let demo: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [CapsuleSetup.Row] = []
    @State private var selection: Set<CapsuleClient> = []
    @State private var undo = false
    @State private var working = false
    @State private var feedback = ""
    @State private var hasError = false
    private let engine = CapsuleSetup.current
    private var tint: Color { ProviderKind.overview.brandColor }
    private var preview: [CapsuleSetup.Row] {
        if demo {
            return CapsuleClient.allCases.map { .init($0,$0 == .grok ? .native : .available) }
        }
        return rows
    }
    private var chosen: [CapsuleSetup.Row] { preview.filter { selection.contains($0.client) && editable($0) } }
    private func editable(_ row: CapsuleSetup.Row) -> Bool { undo ? row.canUndo : row.status == .available }

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:10) {
                Image(systemName:"link").font(.system(size:16,weight:.semibold)).foregroundStyle(tint)
                    .frame(width:32,height:32).background(tint.opacity(0.14),in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:3) {
                    Text(L("接入助手","接入助手","Connect apps")).font(.system(size:16,weight:.semibold))
                    Text(L("任務膠囊 · 本機接入","任务胶囊 · 本地接入","Task Capsule · Local connections"))
                        .font(.system(size:11)).foregroundStyle(HUDTheme.textSecondary)
                }
                Spacer()
                Picker("",selection:$undo) {
                    Text(L("安裝","安装","Install")).tag(false)
                    Text(L("復原","还原","Undo")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width:150)
                    .onChange(of:undo) { _,_ in selectDefaults() }
            }
            note(undo
                ? L("只復原由助手加入、之後未變更的設定。其他項目與 macOS 授權會保留。","只还原由助手加入、之后未变更的设置。其他项目与 macOS 授权会保留。","Undo only changes made here if the files are unchanged. Other settings and macOS permissions stay in place.")
                : L("勾選要接入的客戶端。安裝會更新下列使用者設定，適用於所有專案。","勾选要接入的客户端。安装会更新下列用户设置，适用于所有项目。","Select the apps to connect. These user settings apply to all projects."))
            VStack(spacing:0) {
                if preview.isEmpty { ProgressView().controlSize(.small).frame(height:330) }
                ForEach(preview) { row in
                    if row.client != .codex { Divider().background(HUDTheme.hairlineBorder).padding(.leading,65) }
                    clientRow(row).padding(.horizontal,13).padding(.vertical,10)
                }
            }
            .frame(maxWidth:.infinity)
            .background(HUDTheme.cardBackground,in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).stroke(HUDTheme.hairlineBorder))
            HStack(alignment:.top,spacing:7) {
                Image(systemName:hasError ? "exclamationmark.circle" : "info.circle")
                    .foregroundStyle(hasError ? Color.orange : tint)
                note(footer)
            }.frame(minHeight:32,alignment:.top)
            HStack(spacing:10) {
                Button(L("重新檢查","重新检查","Refresh")) { refresh() }
                Button(L("複製指令","复制命令","Copy command")) { copyCommand() }
                    .disabled(!demo && chosen.isEmpty)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button(L("關閉","关闭","Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(undo ? L("復原所選","还原所选","Undo selected") : L("安裝所選","安装所选","Install selected")) {
                    apply()
                }
                .buttonStyle(.borderedProminent).tint(tint).disabled(!demo && (chosen.isEmpty || AppVariant.isDevelopment))
            }.controlSize(.regular)
        }
        .padding(20).frame(width:624)
        .background(HUDTheme.windowBackground).preferredColorScheme(.dark)
        .disabled(working).interactiveDismissDisabled(working)
        .onAppear { if !demo { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if !demo { model.refresh() }
        }
    }

    private var footer: String {
        if !feedback.isEmpty { return feedback }
        if AppVariant.isDevelopment { return L("開發版只供預覽。","开发版仅供预览。","Development builds are preview only.") }
        if undo { return L("若安裝後曾編輯檔案，助手會保留現狀，請自行核對。","若安装后曾编辑文件，助手会保留现状，请自行核对。","Files edited since installation are left untouched.") }
        return L("安裝後請重新載入客戶端。Codex 的 Hook 需在 /hooks 檢閱。已寫入只表示設定就緒，實際連線取決於客戶端。","安装后请重新加载客户端。Codex 的 Hook 需在 /hooks 审阅。已写入只表示设置就绪，实际连接取决于客户端。","Reload clients after installation. Review Codex hooks in /hooks. Saved settings do not confirm a live connection.")
    }

    private func clientRow(_ row: CapsuleSetup.Row) -> some View {
        let client = row.client
        let kind = ProviderKind(rawValue:client.rawValue) ?? .grokbot
        let native = client == .grok
        let right = status(row)
        return HStack(spacing:10) {
            if native {
                Image(systemName:"macwindow").font(.system(size:12)).foregroundStyle(HUDTheme.textMuted).frame(width:16)
            } else {
                Toggle(client.name,isOn:Binding(get:{ demo || selection.contains(client) },set:{ on in
                    if on { selection.insert(client) } else { selection.remove(client) }
                })).toggleStyle(.checkbox).labelsHidden().disabled(!editable(row)).frame(width:16)
            }
            if let icon = AppIconLoader.shared.nsImage(for:kind) {
                Image(nsImage:icon).resizable().scaledToFit().frame(width:31,height:31)
            } else {
                Image(systemName:"app").font(.title2).foregroundStyle(kind.brandColor).frame(width:31)
            }
            VStack(alignment:.leading,spacing:3) {
                Text(client.name).font(.system(size:12.5,weight:.semibold))
                note(detail(row))
                if !native {
                    Text(client.files.map { "~/"+$0 }.joined(separator:"   "))
                        .font(.system(size:10,design:.monospaced)).foregroundStyle(HUDTheme.textMuted)
                        .lineLimit(2).textSelection(.enabled)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if native && !model.accessibilityGranted {
                Button(L("前往授權","前往授权","Grant access")) {
                    guard !demo else { return }
                    model.openAccessibilitySettings()
                }.controlSize(.small)
            } else if native && !model.grokForms {
                Button(L("啟用問卷","启用问卷","Enable forms")) { if !demo { model.setGrokForms(true) } }
                    .controlSize(.small).disabled(model.receiver != .ready)
            } else {
                Text(right.0).font(.system(size:11,weight:.medium)).foregroundStyle(right.1)
                    .padding(.horizontal,8).padding(.vertical,4)
                    .background(right.1.opacity(0.11),in:Capsule()).fixedSize()
            }
        }
    }

    private func status(_ row: CapsuleSetup.Row) -> (String,Color) {
        switch row.status {
        case .native: return (L("原生問卷","原生问卷","Native"),.mint)
        case .available:
            return !demo && !row.client.detected
                ? (L("未偵測到","未检测到","Not detected"),HUDTheme.textSecondary)
                : (L("可安裝","可安装","Available"),.blue)
        case .installed: return (L("已寫入","已写入","Saved"),.mint)
        case .existing: return (L("已有設定","已有设置","Existing"),HUDTheme.textSecondary)
        case .conflict: return (L("需核對","需核对","Check file"),.orange)
        case .recovery: return (L("待復原","待还原","Undo needed"),.orange)
        }
    }
    private func detail(_ row: CapsuleSetup.Row) -> String {
        if let reason = row.reason { return reason.message }
        switch row.client {
        case .codex: return L("原生與 MCP 問卷 · 完成提醒 · 單次拒絕","原生与 MCP 问卷 · 完成提醒 · 单次拒绝","Native and MCP questions · Completion · Deny once")
        case .claude: return L("原生問卷 Hook · 完成提醒 · 單次拒絕","原生问卷 Hook · 完成提醒 · 单次拒绝","Native question hook · Completion · Deny once")
        case .deepseek: return L("透過 Harness 載入本機 MCP 問卷與完成工具","通过 Harness 加载本地 MCP 问卷与完成工具","Local MCP questions and completion tools")
        case .antigravity: return L("MCP 問卷 · 完成提醒 Hook","MCP 问卷 · 完成提醒 Hook","MCP questions · Completion hook")
        case .grok: return L("授予「輔助使用」後即可回覆原生問卷。","授予“辅助功能”后即可回复原生问卷。","Uses Accessibility and native forms. No file needed.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size:11.5)).foregroundStyle(HUDTheme.textSecondary)
            .fixedSize(horizontal:false,vertical:true)
    }
    private func selectDefaults() {
        selection = undo ? [] : Set(rows.filter { editable($0) && $0.client.detected }.map(\.client))
        feedback = ""
        hasError = false
    }
    private func refresh() {
        guard !demo && !working else { return }
        working = true
        Task {
            rows = await Task.detached(priority:.userInitiated) { [engine] in
                CapsuleClient.allCases.map { engine.inspect($0) }
            }.value
            selectDefaults()
            working = false
        }
    }
    private func copyCommand() {
        guard !demo && !chosen.isEmpty else { return }
        let path = CapsuleFragments(executable:engine.executable).shellPath
        let list = chosen.map { $0.client.rawValue }.joined(separator:" ")
        let command = "\(path) --setup \(undo ? "undo" : "install") \(list) --yes"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command,forType:.string)
        feedback = L("已複製所選平台的指令，執行後會直接套用。","已复制所选平台的命令，执行后会直接应用。","Command copied. Running it applies the selected changes.")
        hasError = false
    }

    private func apply() {
        let chosen = chosen
        guard !demo && !working && !chosen.isEmpty else { return }
        working = true
        Task {
            let errors = await Task.detached(priority:.userInitiated) { [engine,undo] in
                chosen.compactMap { entry -> (CapsuleClient,CapsuleSetup.Failure)? in
                    do { _ = try engine.apply(entry,undo:undo); return nil }
                    catch { return (entry.client,error as? CapsuleSetup.Failure ?? .write) }
                }
            }.value
            rows = await Task.detached { [engine] in CapsuleClient.allCases.map { engine.inspect($0) } }.value
            selection.removeAll()
            working = false
            hasError = !errors.isEmpty
            if hasError {
                feedback = errors.map { $0.0.name + " · " + $0.1.message }.joined(separator:"\n")
            } else {
                feedback = undo
                    ? L("已復原。請重新載入相關客戶端。","已还原。请重新加载相关客户端。","Restored. Reload the affected clients.")
                    : L("已寫入所選設定。請重新載入客戶端。Codex 請在 /hooks 檢閱新 Hook。","已写入所选配置。请重新加载客户端。Codex 请在 /hooks 审阅新 Hook。","Saved. Reload clients and review new Codex hooks in /hooks.")
            }
        }
    }
}

private extension CapsuleConfigPatch.Failure {
    var message: String {
        switch self {
        case .format: return L("格式不支援，請手動合併。","格式不支持，请手动合并。","Unsupported format. Merge manually.")
        case .conflict: return L("已有同名或舊版設定，請核對。","已有同名或旧版配置，请核对。","Check an existing entry or old configuration.")
        case .protectedFile: return L("檔案受保護或連結至其他位置。","文件受保护或链接至其他位置。","Protected file or linked path.")
        case .changed: return L("檔案已變更，保留目前內容。","文件已更改，保留当前内容。","File changed. Current contents preserved.")
        case .busy: return L("另一個安裝正在進行。","另一个安装正在进行。","Another installation is in progress.")
        case .unavailable: return L("請核對安裝路徑或自訂設定目錄。","请核对安装路径或自定义配置目录。","Check the app or custom configuration path.")
        case .interrupted: return L("復原記錄不一致，請手動核對。","还原记录不一致，请手动核对。","Check the recovery record manually.")
        case .write: return L("未能寫入，請檢查目錄權限。","未能写入，请检查目录权限。","Check folder permissions.")
        }
    }
}
