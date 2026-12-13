import AppKit
import SwiftUI

@MainActor
enum ShotRunner {
    struct Options {
        var outputPath: String = "shot.png"
        var useDemo: Bool = false
        var sizesTarget: String? = nil
        var showGallery: Bool = false
        var editMode: Bool = false
        var summarySpec: String? = nil
        var settingsSpec: String? = nil
        var langCode: String? = nil
        var waitSeconds: Double = 0
        var actions: [String] = []
    }

    /// 截圖模式沒有執行中的膠囊，填入合成狀態以呈現「任務膠囊」設定頁。
    static func seedCapsuleSettings(_ m: CapsuleSettingsModel) {
        m.receiver = .ready
        m.channelPath = "~/Library/Caches/AIQuota-Island"
        m.sources = [
            .init(id: "codex", title: "Codex", detail: L("監看未啟用 · 程式未執行", "监看未启用 · 程序未运行", "Not watching · App not running"), ok: true),
            .init(id: "claude", title: "Claude Code", detail: L("監看未啟用 · 程式執行中", "监看未启用 · 程序运行中", "Not watching · App running"), ok: true),
            .init(id: "deepseek", title: "DeepSeek Harness", detail: L("監看未啟用 · 程式未執行", "监看未启用 · 程序未运行", "Not watching · App not running"), ok: true),
            .init(id: "antigravity", title: "Antigravity", detail: L("未找到本機紀錄 · 程式未執行", "未找到本地记录 · 程序未运行", "No local history · App not running"), ok: false),
        ]
        m.displays = [.init(id: nil, name: L("跟隨滑鼠所在螢幕", "跟随鼠标所在屏幕", "Follow the pointer"))]
        m.cues = [("done", L("任務完成", "任务完成", "Task done")), ("review", L("需要審核", "需要审核", "Needs review")),
                  ("question", L("等待作答", "等待作答", "Waiting for answers")), ("submitted", L("已提交", "已提交", "Submitted"))]
            .map { .init(id: $0.0, label: $0.1, enabled: true) }
        m.volumeLevels = [L("輕柔", "轻柔", "Soft"), L("標準", "标准", "Normal"), L("清晰", "清晰", "Clear")]
        m.pending = [.init(id: "demo", title: "Claude · " + L("等待作答", "等待作答", "Waiting for answers") + " · " + L("本機示範", "本地示范", "Local demo"), front: true)]
    }

    static func parse(_ raw: String) -> Options {
        var opts = Options()
        let tokens = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for (idx, tok) in tokens.enumerated() {
            if idx == 0 && !tok.contains("=") && tok != "demo" && tok != "gallery" && tok != "edit" && tok != "summary" && tok != "settings" {
                opts.outputPath = tok
                continue
            }
            if tok == "demo" {
                opts.useDemo = true
            } else if tok == "gallery" {
                opts.showGallery = true
            } else if tok == "edit" {
                opts.editMode = true
            } else if tok == "summary" {
                opts.summarySpec = "usage:30d"
            } else if tok.hasPrefix("summary=") {
                opts.summarySpec = String(tok.dropFirst("summary=".count))
            } else if tok == "settings" {
                opts.settingsSpec = "general"
            } else if tok.hasPrefix("settings=") {
                opts.settingsSpec = String(tok.dropFirst("settings=".count))
            } else if tok.hasPrefix("sizes=") {
                opts.sizesTarget = String(tok.dropFirst("sizes=".count))
            } else if tok.hasPrefix("lang=") {
                opts.langCode = String(tok.dropFirst("lang=".count))
            } else if tok.hasPrefix("wait=") {
                opts.waitSeconds = Double(tok.dropFirst("wait=".count)) ?? 0
            } else if tok.hasPrefix("do=") {
                let rawOps = String(tok.dropFirst("do=".count))
                opts.actions.append(contentsOf: rawOps.split(separator: ";").map(String.init))
            } else if tok.hasSuffix(".png") {
                opts.outputPath = tok
            }
        }
        return opts
    }

    static func run(spec: String) async {
        let opts = parse(spec)
        let state = AppState(ephemeralShotMode: true)
        if let code = opts.langCode {
            switch code.lowercased() {
            case "en", "english": state.setLanguage(.en)
            case "zh-hans", "zh_cn", "cn", "sc": state.setLanguage(.zhHans)
            case "zh-hant", "zh_tw", "tw", "tc": state.setLanguage(.zhHant)
            default: break
            }
        }

        if opts.useDemo {
            state.loadDemoData()
        } else {
            // 載入真實本機資料（不寫入磁碟設定）
            await state.refreshAll()
        }

        if opts.waitSeconds > 0 {
            try? await Task.sleep(nanoseconds: UInt64(opts.waitSeconds * 1_000_000_000))
        }

        // 套用模擬動作 do=...
        var clickedPopoverProvider: ProviderKind? = nil
        for act in opts.actions {
            let parts = act.split(separator: ":").map(String.init)
            guard let cmd = parts.first else { continue }
            switch cmd {
            case "add":
                if parts.count >= 3,
                   let prov = ProviderKind(rawValue: parts[1]),
                   let sz = WidgetSize(rawValue: parts[2]) {
                    state.addWidget(provider: prov, size: sz)
                }
            case "remove":
                if parts.count >= 2, let idx = Int(parts[1]), state.settings.widgets.indices.contains(idx) {
                    let id = state.settings.widgets[idx].id
                    state.removeWidget(id: id)
                }
            case "resize":
                if parts.count >= 3, let idx = Int(parts[1]),
                   state.settings.widgets.indices.contains(idx),
                   let sz = WidgetSize(rawValue: parts[2]) {
                    let id = state.settings.widgets[idx].id
                    state.resizeWidget(id: id, to: sz)
                }
            case "move":
                if parts.count >= 3, let idx = Int(parts[1]),
                   state.settings.widgets.indices.contains(idx) {
                    let xy = parts[2].split(separator: ",").compactMap { Double($0) }
                    if xy.count == 2 {
                        let id = state.settings.widgets[idx].id
                        state.updateWidgetGlobalTopLeft(id: id, globalTopLeft: CGPoint(x: xy[0], y: xy[1]))
                    }
                }
            case "click":
                if parts.count >= 2, let idx = Int(parts[1]), state.settings.widgets.indices.contains(idx) {
                    clickedPopoverProvider = state.settings.widgets[idx].provider
                }
            case "lowdeepseek":
                // 模擬剛綁定 API Key、尚無扣費紀錄且餘額低於門檻（¥4.83）的真實場景，供離屏排版驗收
                state.deepSeekSnapshot = DeepSeekSnapshot(
                    accountName: "DeepSeek",
                    isConfigured: true,
                    isAvailable: true,
                    currency: "CNY",
                    totalBalance: 4.83,
                    toppedUpBalance: 4.83,
                    grantedBalance: 0.00,
                    referenceTank: 25.0,
                    hasManualReferenceTank: false,
                    lowBalanceThreshold: 10.0,
                    todaySpend: 0.0,
                    spend7d: 0.0,
                    spend30d: 0.0,
                    dailySpends30d: [],
                    updatedAt: Date(),
                    isStale: false,
                    errorMessage: nil
                )
            case "grokbotregular":
                // 模擬常態無加贈餘額（或加贈已過期／用完）的 Grok Bot 場景
                state.grokBotSnapshot.trialCreditsRemainingCents = nil
                state.grokBotSnapshot.trialCreditsTotalCents = nil
                state.grokBotSnapshot.trialCreditsExpiresAt = nil
            case "claudereadyrisk":
                // 模擬高危情境：出口漂移至受限地區 HK + 機房 ASN + 觸發 Cloudflare 盾
                let now = Date()
                let base = ClaudeReadyEgressRecord(
                    timestamp: now.addingTimeInterval(-3600),
                    ip: "73.162.48.109",
                    countryCode: "US",
                    colo: "SJC",
                    asn: "AS7922",
                    orgName: "Comcast Cable",
                    category: .residentialISP
                )
                var inp = ClaudeReadyProbeInput()
                inp.egressIP = "47.242.88.14"
                inp.countryCode = "HK"
                inp.colo = "HKG"
                inp.claudeLatencyMs = 46
                inp.claudeHTTPStatus = 403
                inp.cfChallenged = true
                inp.apiReachable = true
                inp.apiLatencyMs = 52
                inp.generalEgressIP = "1.1.1.1"
                inp.generalCountryCode = "SG"
                inp.asn = "AS45102"
                inp.orgName = "Alibaba Cloud"
                inp.ipv6Addresses = ["2408:8207:1234::1"]
                inp.systemDNSServers = ["223.5.5.5"]
                inp.systemProxyEnabled = true
                inp.tunActive = false
                inp.shellProxyConfigured = false
                inp.proxySummary = "HTTP 127.0.0.1:7890"
                inp.anthropicStatusIndicator = "none"
                state.claudeReadySnapshot = ClaudeReadyEvaluator.evaluate(
                    input: inp,
                    history: [base],
                    pinnedBaseline: base,
                    now: now
                )
            case "claudereadycaution":
                // 模擬謹慎情境：US 機房 VPS + IPv6 開啟
                let now = Date()
                var inp = ClaudeReadyProbeInput()
                inp.egressIP = "142.93.120.44"
                inp.countryCode = "US"
                inp.colo = "SJC"
                inp.claudeLatencyMs = 118
                inp.claudeHTTPStatus = 200
                inp.cfChallenged = false
                inp.apiReachable = true
                inp.apiLatencyMs = 112
                inp.generalEgressIP = "142.93.120.44"
                inp.generalCountryCode = "US"
                inp.asn = "AS14061"
                inp.orgName = "DigitalOcean, LLC"
                inp.ipv6Addresses = ["240e:390::42"]
                inp.tunActive = true
                inp.proxySummary = "TUN"
                inp.anthropicStatusIndicator = "none"
                state.claudeReadySnapshot = ClaudeReadyEvaluator.evaluate(
                    input: inp,
                    history: [],
                    pinnedBaseline: nil,
                    now: now
                )
            case "codexplus":
                // 模擬 Codex Plus：同時回傳 5 小時與每週兩個限額視窗
                let now = Date()
                state.codexQuota.planLabel = "PLUS"
                state.codexQuota.windows = [
                    QuotaWindow(label: "5 小時限額", usedPercent: 38, windowMinutes: 300,
                                resetsAt: now.addingTimeInterval(2.4 * 3600),
                                depletionEstimate: "按目前速度可撐過重置"),
                    QuotaWindow(label: "每週限額", usedPercent: 61, windowMinutes: 10080,
                                resetsAt: now.addingTimeInterval(3 * 86400),
                                depletionEstimate: nil)
                ]
            case "codex1win":
                // 模擬 Codex 僅回傳單一每週限額的真實場景
                if let first = state.codexQuota.windows.last {
                    var win = first
                    win.usedPercent = 92.0
                    win.depletionEstimate = "按目前速度約 12.6 小時用完"
                    state.codexQuota.windows = [win]
                }
            default:
                break
            }
        }

        if opts.editMode {
            state.isEditMode = true
        }

        // 決定要渲染的畫面
        let image: NSImage?
        if opts.showGallery {
            image = renderSwiftUIView(
                FakeWallpaperFrame(padding: 28) {
                    WidgetGalleryView(state: state)
                        .frame(width: 820, height: 600)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 1))
                },
                size: CGSize(width: 880, height: 660)
            )
        } else if let sumSpec = opts.summarySpec {
            let comps = sumSpec.split(separator: ":").map(String.init)
            let tab: SummaryTab = (comps.first == "sessions") ? .sessions : .usage
            let rangeStr = comps.count > 1 ? comps[1] : (comps.first.flatMap { SummaryTimeRange(rawValue: $0) != nil ? $0 : nil } ?? "30d")
            let range = SummaryTimeRange(rawValue: rangeStr) ?? .days30
            image = renderSwiftUIView(
                FakeWallpaperFrame(padding: 24) {
                    UsageSummaryView(state: state, initialTab: tab, initialRange: range)
                        .frame(width: 980, height: 760)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 1))
                },
                size: CGSize(width: 1030, height: 810)
            )
        } else if opts.settingsSpec == "setup" {
            seedCapsuleSettings(state.capsuleSettings)
            image = renderAutoSizedSwiftUIView(CapsuleSetupView(model:state.capsuleSettings,demo:true))
        } else if let setSpec = opts.settingsSpec {
            let base = setSpec.hasSuffix("-watching") ? String(setSpec.dropLast("-watching".count)) : setSpec
            let tab = SettingsTab(rawValue:base) ?? .general
            if tab == .capsule || tab == .access { seedCapsuleSettings(state.capsuleSettings) }
            if setSpec == "access-watching" || setSpec == "capsule-watching" {
                state.capsuleSettings.monitoring = true
                state.capsuleSettings.grokReminders = true
                state.capsuleSettings.grokForms = true
                state.capsuleSettings.sources = state.capsuleSettings.sources.map { source in
                    guard source.ok else { return source }
                    return .init(id:source.id, title:source.title, detail:L("唯讀監看中", "只读监看中", "Watching read-only"), ok:true)
                }
            }
            image = renderAutoSizedSwiftUIView(
                FakeWallpaperFrame(padding: 24) {
                    SettingsView(state: state, onEnterEditMode: {}, onOpenGallery: {}, selectedTab: tab)
                        .fixedSize(horizontal: false, vertical: true)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 1))
                }
            )
        } else if let sizesTarget = opts.sizesTarget {
            image = renderSizesCanvas(state: state, target: sizesTarget)
        } else {
            image = renderDesktopCanvas(state: state, editMode: opts.editMode, clickedPopover: clickedPopoverProvider)
        }

        if let image {
            savePNG(image: image, to: opts.outputPath)
            print("QUOTA_SHOT saved -> \(opts.outputPath)")
        } else {
            fputs("QUOTA_SHOT failed to render image\n", stderr)
            exit(1)
        }
    }

    private static func renderSizesCanvas(state: AppState, target: String) -> NSImage? {
        if target == "all" {
            let view = FakeWallpaperFrame(padding: 28) {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(ProviderKind.allCases) { prov in
                        HStack(alignment: .top, spacing: 16) {
                            WidgetCardView(state: state, instance: WidgetInstance(provider: prov, size: .small), isPreview: false)
                            WidgetCardView(state: state, instance: WidgetInstance(provider: prov, size: .medium), isPreview: false)
                            WidgetCardView(state: state, instance: WidgetInstance(provider: prov, size: .large), isPreview: false)
                        }
                    }
                }
            }
            return renderAutoSizedSwiftUIView(view)
        }

        let prov = ProviderKind(rawValue: target) ?? .claude
        let view = FakeWallpaperFrame(padding: 32) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    WidgetCardView(state: state, instance: WidgetInstance(provider: prov, size: .small), isPreview: false)
                    WidgetCardView(state: state, instance: WidgetInstance(provider: prov, size: .medium), isPreview: false)
                }
                WidgetCardView(state: state, instance: WidgetInstance(provider: prov, size: .large), isPreview: false)
            }
        }
        return renderAutoSizedSwiftUIView(view)
    }

    private static func renderDesktopCanvas(state: AppState, editMode: Bool, clickedPopover: ProviderKind?) -> NSImage? {
        let view = FakeWallpaperFrame(padding: 28) {
            VStack(alignment: .leading, spacing: 18) {
                if editMode {
                    HStack {
                        Spacer()
                        HStack(spacing: 10) {
                            Image(systemName: "square.grid.2x2").foregroundColor(.white.opacity(0.8))
                            Text(L("編輯模式：拖曳調整位置（按住 ⌥ 取消磁吸），點左上「−」移除，按 Esc 退出",
                                   "编辑模式：拖拽调整位置（按住 ⌥ 取消磁吸），点左上「−」移除，按 Esc 退出",
                                   "Edit Mode: Drag to move (hold ⌥ to unsnap), click “−” to remove, press Esc to exit"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white)
                            Text(L("完成", "完成", "Done"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.white)
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color(hex: 0x1D1D24))
                        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                        .clipShape(Capsule())
                        Spacer()
                    }
                }

                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(state.settings.widgets.prefix(3)) { inst in
                                WidgetCardView(state: state, instance: inst, isPreview: false)
                            }
                        }
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(state.settings.widgets.dropFirst(3)) { inst in
                                WidgetCardView(state: state, instance: inst, isPreview: false)
                            }
                        }
                    }

                    if let popProv = clickedPopover, popProv != .overview {
                        ProviderDetailPopover(state: state, provider: popProv, onOpenSummary: {}, onOpenSettings: {})
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                }
            }
        }
        return renderAutoSizedSwiftUIView(view)
    }

    private static func renderAutoSizedSwiftUIView<V: View>(_ view: V) -> NSImage? {
        let host = NSHostingView(rootView: view.preferredColorScheme(.dark))
        host.appearance = NSAppearance(named: .darkAqua)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let clamped = CGSize(width: max(200, ceil(size.width)), height: max(200, ceil(size.height)))
        return renderSwiftUIView(view, size: clamped)
    }

    private static func renderSwiftUIView<V: View>(_ view: V, size: CGSize) -> NSImage? {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).preferredColorScheme(.dark))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: size)

        // 放入離屏 NSWindow 以確保 SwiftUI 完整版面與 Retina 渲染
        let win = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.isOpaque = true
        win.backgroundColor = NSColor(red: 0.05, green: 0.055, blue: 0.07, alpha: 1.0)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        win.displayIfNeeded()

        let scale: CGFloat = 2.0
        let pixelW = Int(size.width * scale)
        let pixelH = Int(size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)

        let img = NSImage(size: size)
        img.addRepresentation(rep)
        win.orderOut(nil)
        return img
    }

    private static func savePNG(image: NSImage, to path: String) {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            return
        }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: url, options: .atomic)
    }
}

private struct FakeWallpaperFrame<Content: View>: View {
    var padding: CGFloat = 28
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            // 純淨深灰假桌布，模擬真實 macOS 深色桌面
            Color(hex: 0x0B0C10)
            content()
                .padding(padding)
        }
    }
}
