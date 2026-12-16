import SwiftUI

enum Presentation: Equatable {
    case pill, expanded, result(String, Bool)
    var expanded: Bool { self == .expanded }
    var isResult: Bool { if case .result = self { return true }; return false }
}
enum Retraction { case normal, cancel }
enum Intent { case expand, fold, next, dismiss(Retraction), submit, decline, handoff }

private let secondary = Color.white.opacity(0.72)
private let green = Color(hex:0x43DEAE)
private let amber = Color(hex:0xFFD37C)
private let divider = Color.white.opacity(0.105)

private struct BrandMark: View {
    let service: Service
    var body: some View {
        if let icon = AppIconLoader.shared.desktopIcon(bundleID:service.bundleID) {
            Image(nsImage:icon).renderingMode(.original).resizable().interpolation(.high)
                .scaledToFit().frame(width:32,height:32).accessibilityHidden(true)
        } else {
            Image(systemName:service.symbol)
                .scaleEffect(x:service == .grok ? -1 : 1,y:1)
                .font(.system(size:15,weight:.semibold))
                .foregroundStyle(service.tint).brightness(0.21)
                .frame(width:32,height:32)
                .background(service.tint.opacity(0.21),in:Circle())
                .overlay(Circle().strokeBorder(service.tint.opacity(0.25)))
        }
    }
}

private struct Chip: View {
    let label: String
    var color: Color
    var body: some View {
        Text(verbatim:label).font(.system(size:11,weight:.semibold,design:.rounded))
            .foregroundStyle(color).brightness(0.16).padding(.horizontal,8).padding(.vertical,3)
            .background(color.opacity(0.15),in:Capsule()).fixedSize()
    }
}
private struct TinyButton: View {
    let name: String
    let label: String
    let run: () -> Void
    var body: some View {
        Button(action:run) {
            Image(systemName:name).font(.system(size:11,weight:.bold)).foregroundStyle(secondary)
                .frame(width:27,height:27).background(Color.white.opacity(0.085),in:Circle())
        }.buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}
struct IslandView: View {
    @ObservedObject var card: TaskCard
    @FocusState private var focusedAnswer: Int?
    let mode: Presentation
    let size: CGSize
    let action: (Intent) -> Void
    var staticPreview = false
    private var e: IslandEvent { card.event }
    private var native: Bool { e.provider == .grok && e.grokRoute != nil }
    private var grokNotice: Bool { e.provider == .grok && e.kind == .notice }
    private func localizedSource(_ raw: String) -> String {
        switch raw {
        case "原生視窗": return L("原生視窗", "原生窗口", "Native")
        case "原生問卷": return L("原生問卷", "原生问卷", "Native")
        case "唯讀": return L("唯讀", "只读", "Read-only")
        case "示範": return L("示範", "示范", "Demo")
        case "隔離測試": return L("隔離測試", "隔离测试", "Test")
        default: return raw
        }
    }
    private func localizedCompletion(_ event: IslandEvent) -> String {
        if event.completionText == "回合已結束" {
            return L("回合已結束", "回合已结束", "Turn ended")
        }
        return L("任務已完成", "任务已完成", "Task done")
    }
    private var identifier: String {
        if e.source == "原生視窗" { return L("視窗 ", "窗口 ", "Win ") + e.session }
        if e.provider == .grok && e.source == "唯讀" { return L("任務 ", "任务 ", "Task ") + e.session }
        return (e.source == "MCP" ? L("通道 ", "通道 ", "Ch ") : L("會話 ", "会话 ", "Chat ")) + e.session
    }
    private var brand: Color { e.provider.tint }
    private var success: Bool { e.kind == .done }
    private var caption: String {
        if case let .result(s,_) = mode { return s }
        if success { return card.handoffFailure != nil ? L("請手動開啟", "请手动打开", "Open manually") : localizedCompletion(e) }
        if card.busy { return L("等待確認", "等待确认", "Confirming") }
        if native || e.kind == .ask || !e.questions.isEmpty { return L("等待作答", "等待作答", "Reply needed") }
        return grokNotice ? L("需要處理", "需要处理", "Needs action") : L("需要裁定", "需要裁定", "Review needed")
    }
    private var heading: String {
        if native { return grokNotice ? L("選擇作答方式", "选择作答方式", "Choose how to reply") : L("回覆問題", "回复问题", "Reply to questions") }
        if grokNotice { return L("請核對原對話", "请核对原对话", "Check original chat") }
        if e.kind == .approval { return L("權限裁定", "权限裁定", "Permission review") }
        return e.kind == .notice
            ? (e.questions.isEmpty ? L("請核對原會話", "请核对原会话", "Check original session") : L("請在原會話作答", "请在原会话作答", "Reply in original session"))
            : L("回覆問題", "回复问题", "Reply to questions")
    }
    private func updateLabel(_ event:IslandEvent) -> some View {
        let finished = event.kind == .done
        let text = finished ? localizedCompletion(event) : (event.kind == .ask ? L("等待作答", "等待作答", "Reply needed") : L("需要處理", "需要处理", "Needs action"))
        return HStack(spacing:4) {
            if let icon = AppIconLoader.shared.desktopIcon(bundleID:event.provider.bundleID) {
                Image(nsImage:icon).renderingMode(.original).resizable().scaledToFit()
                    .frame(width:18,height:18).accessibilityLabel(event.provider.title)
            } else {
                Text(event.provider.title)
            }
            Text(text)
        }.font(.system(size:12,weight:.medium)).foregroundStyle(finished ? green : amber)
    }
    private var status: (String,Color) {
        if case let .result(_,ok) = mode { return ok ? ("checkmark.circle.fill",green) : ("info.circle.fill",amber) }
        if success { return ("checkmark.circle.fill",green) }
        return (e.kind == .approval ? "lock.shield.fill" : "questionmark.circle.fill",amber)
    }
    var body: some View {
        Group {
            if mode.expanded { expanded }
            else { pill }
        }
        .frame(width:size.width,height:size.height)
        .background(LinearGradient(colors:[Color(hex: mode.expanded ? 0x16161A : 0x101013),.black],
                                   startPoint:.top,endPoint:.bottom))
        .clipShape(RoundedRectangle(cornerRadius:mode.expanded ? 22 : size.height/2,style:mode.expanded ? .continuous : .circular))
        .overlay(RoundedRectangle(cornerRadius:mode.expanded ? 22 : size.height/2,style:mode.expanded ? .continuous : .circular)
                      .strokeBorder(Color.white.opacity(0.17), lineWidth:0.9))
        .foregroundColor(.white).environment(\.colorScheme,.dark)
    }
    private var pill: some View {
        Button {
            if !mode.isResult { action(success ? (e.demo ? .dismiss(.normal) : .handoff) : .expand) }
        } label: {
            HStack(spacing:9) {
                BrandMark(service:e.provider)
                VStack(alignment:.leading,spacing:1) {
                    Text(e.provider.title).font(.system(size:13, weight:.semibold))
                    Text(verbatim:e.demo ? L("本機示範", "本地示范", "Local demo") : identifier)
                        .font(.system(size:10,weight:.medium, design:.rounded)).foregroundStyle(secondary)
                }.lineLimit(1)
                Spacer(minLength:2)
                if let recent = card.recent, !mode.isResult {
                    updateLabel(recent)
                } else {
                    Image(systemName:status.0).font(.system(size:15,weight:.semibold)).foregroundStyle(status.1)
                    Text(caption).font(.system(size:14,weight:.semibold))
                    if success && !e.demo && !mode.isResult {
                        Image(systemName:"arrow.up.forward.app").accessibilityLabel(native || e.codexThread != nil ? L("開啟原生對話", "打开原生对话", "Open native chat") : L("開啟原程式", "打开原程序", "Open original app"))
                    }
                }
                if !success && !mode.isResult {
                    if card.count > 1 { Chip(label:String(card.count),color:brand) }
                    else { Image(systemName:"chevron.down").font(.system(size:11,weight:.bold)).foregroundStyle(secondary) }
                }
            }.padding(.leading,10).padding(.trailing,17).frame(maxWidth:.infinity,maxHeight:.infinity)
                .contentShape(Capsule()).lineLimit(1).minimumScaleFactor(0.8)
        }.buttonStyle(.plain).disabled(mode.isResult || card.busy)
    }
    private var expanded: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                BrandMark(service:e.provider)
                VStack(alignment:.leading,spacing:1) {
                    Text(e.provider.title).font(.system(size:14,weight:.semibold))
                    Text(verbatim:identifier).font(.system(size:11,weight:.medium,design:.rounded)).foregroundStyle(secondary)
                }
                Chip(label:localizedSource(e.source),color:brand)
                if !staticPreview, let exp = e.expires {
                    TimelineView(.periodic(from:.now,by:1)) { ctx in
                        let rem = Int(ceil(exp - ctx.date.timeIntervalSince1970))
                        if rem > 0 && rem <= 60 {
                            Chip(label:String(format:"0:%02d",rem),color:amber)
                        }
                    }
                }
                Spacer()
                if card.count > 1 {
                    Text(L("\(card.count) 項", "\(card.count) 项", "\(card.count) items")).font(.caption).foregroundStyle(secondary)
                    TinyButton(name:"arrow.right",label:L("下一項", "下一项", "Next item"),run:{action(.next)})
                }
                if native || e.nativeForm { TinyButton(name:"xmark",label:L("移除這份提醒", "移除这份提醒", "Dismiss alert"),run:{action(.dismiss(.normal))}) }
                TinyButton(name:"chevron.up",label:L("收回膠囊，保留作答", "收回胶囊，保留作答", "Fold capsule & keep draft"),run:{action(.fold)})
            }.disabled(card.busy)
            if let recent = card.recent {
                updateLabel(recent).padding(.top,6)
            }
            HStack(alignment:.lastTextBaseline) {
                Text(heading)
                    .font(.system(size:20,weight:.bold))
                Spacer()
                if let route = e.grokRoute, route.step > 0 {
                    Text(L("第 \(route.step) / \(route.total) 題", "第 \(route.step) / \(route.total) 题", "Step \(route.step) / \(route.total)")).font(.system(size:13,weight:.semibold,design:.rounded))
                        .monospacedDigit().foregroundStyle(secondary)
                } else if e.kind == .ask {
                    Text(L("已答 \(card.answered) / \(card.drafts.count)", "已答 \(card.answered) / \(card.drafts.count)", "\(card.answered) / \(card.drafts.count) answered")).font(.system(size:13,weight:.semibold,design:.rounded))
                        .monospacedDigit().foregroundStyle(secondary)
                }
            }.padding(.top,15).padding(.bottom,10)
            if e.kind == .ask {
                HStack(spacing:3) {
                    ForEach(0..<28,id:\.self) { i in
                        RoundedRectangle(cornerRadius:2).fill(i < filled ? brand : Color.white.opacity(0.11)).frame(height:7)
                    }
                }.padding(.bottom,5).animation(.easeOut(duration:0.16),value:filled)
            }
            scroller {
                VStack(alignment:.leading,spacing:0) {
                    if !e.detail.isEmpty && !(e.codexForm && card.handoffFailure != nil) {
                        Text(verbatim:e.detail).font(e.kind == .approval ? .system(size:13,design:.monospaced) : .system(size:13))
                            .lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .padding(12).background(Color.white.opacity(0.07),in:RoundedRectangle(cornerRadius:11))
                    }
                    ForEach(e.questions.indices,id:\.self) { i in
                        if i > 0 { divider.frame(height:1).padding(.top,14) }
                        VStack(alignment:.leading,spacing:0) { question(e.questions[i],i) }
                            .padding(.bottom,i == e.questions.indices.last ? 10 : 0)
                            .id(i)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.disabled(card.busy)
            if let failure = card.handoffFailure {
                HStack(alignment:.firstTextBaseline,spacing:7) {
                    Image(systemName:"exclamationmark.circle.fill").accessibilityHidden(true)
                    Text(failureMessage(failure)).fixedSize(horizontal:false,vertical:true)
                }
                .font(.system(size:12,weight:.medium)).foregroundStyle(amber)
                .padding(.horizontal,10).padding(.vertical,8)
                .frame(maxWidth:.infinity,alignment:.leading)
                .background(amber.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
                .padding(.vertical,6).layoutPriority(1)
            }
            divider.frame(height:1)
            HStack(spacing:10) {
                if native || e.nativeForm {
                    Button { action(.handoff) } label: {
                        Label(grokNotice ? L("原生對話", "原生对话", "Native chat") : L("回原對話", "回原对话", "Open chat"),systemImage:grokNotice ? "macwindow.badge.plus" : "arrow.up.forward.app")
                            .font(.system(size:14,weight:.medium)).frame(minWidth:113,minHeight:39)
                            .background(Color.white.opacity(0.085),in:RoundedRectangle(cornerRadius:11))
                    }.buttonStyle(.plain)
                } else if e.kind == .notice {
                    Button(L("移除提醒", "移除提醒", "Dismiss")) { action(.dismiss(.normal)) }
                        .buttonStyle(.plain).foregroundStyle(secondary).frame(height:38)
                } else if e.kind == .ask || e.kind == .approval {
                    Button(e.demo ? L("取消", "取消", "Cancel") : L("回原程式", "回原程序", "Open app")) { action(e.demo ? .dismiss(.cancel) : .handoff) }
                        .buttonStyle(.plain).foregroundStyle(secondary).frame(height:38)
                }
                Button {
                    action(e.kind == .notice && !native ? .handoff : e.kind == .approval ? .decline : .submit)
                } label: {
                    HStack(spacing:7) {
                        if card.busy { ProgressView().controlSize(.small) }
                        Text(buttonLabel).font(.system(size:14,weight:.semibold))
                        if !card.busy {
                            Image(systemName:e.kind == .notice && !native ? "arrow.up.forward" : e.kind == .approval ? "xmark.shield" : "arrow.right")
                        }
                    }.frame(maxWidth:.infinity,minHeight:39)
                        .foregroundStyle(ready ? (e.provider == .grok ? Color.black : Color.white) : Color.white.opacity(0.45))
                        .background(ready ? (e.kind == .approval ? Color(hex:0xAE313A) : brand.opacity(0.89)) : Color.white.opacity(0.10),
                                    in:RoundedRectangle(cornerRadius:11))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!ready)
                    .keyboardShortcut(.return, modifiers: .command)
            }.padding(.top,11).disabled(card.busy)
        }.padding(17)
    }
    @ViewBuilder private func scroller<C:View>(@ViewBuilder content:() -> C) -> some View {
        let body = content()
        if staticPreview {
            body.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).clipped()
        } else {
            ScrollViewReader { proxy in
                ScrollView { body }
                    .onChange(of:card.drafts) { old, new in
                        guard old.count == new.count, let i = new.indices.first(where:{
                            (new[$0].custom && !old[$0].custom) || new[$0].text != old[$0].text
                        }) else { return }
                        if new[i].custom && !old[i].custom { focusedAnswer = i }
                        proxy.scrollTo(i,anchor:.bottom)
                    }
                    .onChange(of:card.handoffFailure) { _, failure in
                        guard failure != nil, e.kind == .ask,
                              let i = focusedAnswer ?? card.drafts.indices.last else { return }
                        proxy.scrollTo(i,anchor:.bottom)
                    }
            }
        }
    }
    private func failureMessage(_ failure:HandoffFailure) -> String {
        switch failure {
        case .accessibility:
            return L("請在「系統設定」為「AI 額度」開啟「輔助使用」。", "请在“系统设置”为“AI 额度”开启“辅助功能”。", "Allow AIQuota in System Settings → Accessibility.")
        case .codexTitle:
            return L("請在 Codex 為原對話取個不重複的名稱再試。", "请在 Codex 为原对话设置不重复的名称再试。", "Give the original Codex chat a unique name and try again.")
        case .codexWindow:
            return L("請只保留一個 Codex 主視窗，並確認視窗已展開。", "请只保留一个 Codex 主窗口，并确认窗口已展开。", "Keep one Codex window open and restore it if minimized.")
        case .codexRow:
            return L("請展開 Codex 側欄，選取原對話後再試。", "请展开 Codex 侧栏，选中原对话后再试。", "Show the Codex sidebar, select the original chat and try again.")
        case .codexDraft:
            return L("Codex 已有作答內容。請回原問卷繼續填寫。", "Codex 已有作答内容。请回原问卷继续填写。", "Codex already has a draft. Continue in the original form.")
        case .codexField:
            return L("無法填入文字。請回 Codex 原問卷輸入回答。", "无法填入文字。请回 Codex 原问卷输入回答。", "Enter your text in the original Codex form.")
        case .codexQuestion:
            return L("無法核對題目或進度。請回 Codex 原問卷確認。", "无法核对题目或进度。请回 Codex 原问卷确认。", "Check the questions and progress in the original Codex form.")
        case .app:
            return native
                ? L("未能核對原問卷。請檢查 Grok 視窗或回原對話處理。", "未能核对原问卷。请检查 Grok 窗口或回原对话处理。", "Could not verify the original Grok form. Check the Grok window or original chat.")
                : L("無法切換到原程式，請手動開啟並核對會話。", "无法切换到原程序，请手动打开并核对会话。", "Could not switch to the original app. Open it manually to check the session.")
        }
    }
    private var ready: Bool { !card.busy && (e.kind != .ask || card.answered == card.drafts.count) }
    private var filled: Int {
        if let route = e.grokRoute, route.total > 0 {
            return (route.step-1+card.answered)*28/route.total
        }
        return Int((Double(card.answered)*28/Double(max(1,card.drafts.count))).rounded())
    }
    private var buttonLabel: String {
        if card.busy { return L("等待確認…", "等待确认…", "Confirming…") }
        if let route = e.grokRoute {
            if e.kind == .notice { return L("膠囊作答", "胶囊作答", "Reply in capsule") }
            return route.step == route.total ? L("提交至 Grok", "提交至 Grok", "Submit to Grok") : L("下一題", "下一题", "Next")
        }
        if e.source == "原生視窗" { return L("開啟原生視窗", "打开原生窗口", "Open native window") }
        if e.codexForm { return L("提交至 Codex", "提交至 Codex", "Submit to Codex") }
        if e.clientForm { return L("提交至 \(e.provider.title)", "提交至 \(e.provider.title)", "Submit to \(e.provider.title)") }
        if e.kind == .notice { return e.codexThread != nil ? L("開啟 Codex 原對話", "打开 Codex 原对话", "Open Codex chat") : L("開啟 \(e.provider.title) 處理", "打开 \(e.provider.title) 处理", "Open \(e.provider.title)") }
        if e.kind == .approval { return L("拒絕本次操作", "拒绝本次操作", "Deny once") }
        return card.drafts.count > 1 ? L("提交全部回答", "提交全部回答", "Submit all") : L("提交回答", "提交回答", "Submit")
    }
    @ViewBuilder private func question(_ q: Question,_ i: Int) -> some View {
        let draft = card.drafts[i]
        HStack(alignment:.firstTextBaseline,spacing:6) {
            Text(String(format:"%02d",e.grokRoute?.step ?? (i+1))).foregroundStyle(brand).brightness(0.19)
            Text(verbatim:q.header)
            Spacer()
            Text(q.mode == "text" ? L("文字", "文字", "Text") : q.mode == "single" ? L("單選", "单选", "Single") : L("多選", "多选", "Multi")).fixedSize()
        }.font(.system(size:12,weight:.medium,design:.rounded)).foregroundStyle(secondary).padding(.top,12)
        Text(verbatim:q.question).font(.system(size:15,weight:.semibold)).lineSpacing(2)
            .fixedSize(horizontal:false,vertical:true).padding(.top,4).padding(.bottom,8)
        if e.kind == .notice {
            ForEach(q.options.indices,id:\.self) { j in
                Text(verbatim:"·  "+q.options[j].label).font(.system(size:13)).foregroundStyle(secondary).padding(.vertical,2)
            }
        } else {
            VStack(spacing:0) {
                ForEach(q.options.indices,id:\.self) { j in
                    if j > 0 { divider.frame(height:1).padding(.leading,38).padding(.trailing,9) }
                    row(q.options[j],i,j,draft.selected.contains(j),q.mode == "multiple")
                }
                if q.allowOther && q.mode != "text" {
                    divider.frame(height:1).padding(.leading,38).padding(.trailing,9)
                    row(Choice(label:L("其他", "其他", "Other")),i,nil,draft.custom,q.mode == "multiple")
                }
            }.background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:11))
            if q.mode == "text" || draft.custom {
                Group {
                    if staticPreview {
                        Text(verbatim:draft.text.isEmpty ? L("輸入你的回答", "输入你的回答", "Type your answer") : draft.text)
                            .foregroundStyle(draft.text.isEmpty ? secondary : .white)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    } else {
                        TextField(L("輸入你的回答", "输入你的回答", "Type your answer"),text:$card.drafts[i].text,axis:.vertical)
                            .textFieldStyle(.plain).lineLimit(1...5).focused($focusedAnswer,equals:i)
                    }
                }.font(.system(size:14))
                    .accessibilityLabel(q.question).padding(11).frame(minHeight:44)
                    .background(Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:11))
                    .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(divider))
                    .padding(.top,q.mode == "text" ? 0 : 8)
                if !draft.clean.isEmpty && !draft.valid(q) {
                    Text(L("請勿重複已有選項，文字上限 500 字。", "请勿重复已有选项，文字上限 500 字。", "Avoid duplicating options; max 500 characters.")).font(.caption).foregroundStyle(amber)
                }
            }
        }
    }
    private func row(_ opt: Choice,_ i: Int,_ j: Int?,_ checked: Bool,_ multi: Bool) -> some View {
        Button { card.pick(i,j) } label: {
            HStack(spacing:10) {
                Image(systemName:multi ? (checked ? "checkmark.square.fill" : "square") :
                                      (checked ? "largecircle.fill.circle" : "circle"))
                    .font(.system(size:17,weight:.semibold)).foregroundStyle(checked ? brand : Color.white.opacity(0.45))
                    .brightness(checked ? 0.1 : 0).frame(width:18)
                VStack(alignment:.leading,spacing:3) {
                    Text(verbatim:opt.label).font(.system(size:14,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                    if !opt.description.isEmpty {
                        Text(verbatim:opt.description).font(.system(size:12)).foregroundStyle(secondary)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }
                if opt.recommended { Chip(label:L("推薦", "推荐", "Recommended"),color:brand) }
                Spacer(minLength:0)
            }.padding(.horizontal,11).padding(.vertical,7).frame(minHeight:35).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(checked ? L("已選取", "已选取", "Selected") : L("未選取", "未选取", "Unselected"))
    }
}
