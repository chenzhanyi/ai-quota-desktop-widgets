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
    let mode: Presentation
    let size: CGSize
    let action: (Intent) -> Void
    var staticPreview = false
    private var e: IslandEvent { card.event }
    private var native: Bool { e.provider == .grok && e.grokRoute != nil }
    private var grokNotice: Bool { e.provider == .grok && e.kind == .notice }
    private var identifier: String {
        if e.source == "原生視窗" { return "視窗 " + e.session }
        if e.provider == .grok && e.source == "唯讀" { return "任務 " + e.session }
        return (e.source == "MCP" ? "通道 " : "會話 ")+e.session
    }
    private var brand: Color { e.provider.tint }
    private var success: Bool { e.kind == .done }
    private var caption: String {
        if case let .result(s,_) = mode { return s }
        if success { return card.handoffFailed ? "請手動開啟" : e.completionText }
        if card.busy { return "等待確認" }
        if native || e.kind == .ask || !e.questions.isEmpty { return "等待作答" }
        return grokNotice ? "需要處理" : "需要裁定"
    }
    private var heading: String {
        if native { return grokNotice ? "選擇作答方式" : "回覆問題" }
        if grokNotice { return "請核對原對話" }
        if e.kind == .approval { return "權限裁定" }
        return e.kind == .notice ? (e.questions.isEmpty ? "請核對原會話" : "請在原會話作答") : "回覆問題"
    }
    private func updateLabel(_ event:IslandEvent) -> some View {
        let finished = event.kind == .done
        let text = finished ? event.completionText : (event.kind == .ask ? "等待作答" : "需要處理")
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
                    Text(verbatim:e.demo ? "本機示範" : identifier)
                        .font(.system(size:10,weight:.medium, design:.rounded)).foregroundStyle(secondary)
                }.lineLimit(1)
                Spacer(minLength:2)
                if let recent = card.recent, !mode.isResult {
                    updateLabel(recent)
                } else {
                    Image(systemName:status.0).font(.system(size:15,weight:.semibold)).foregroundStyle(status.1)
                    Text(caption).font(.system(size:14,weight:.semibold))
                    if success && !e.demo && !mode.isResult {
                        Image(systemName:"arrow.up.forward.app").accessibilityLabel(native || e.codexThread != nil ? "開啟原生對話" : "開啟原程式")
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
                Chip(label:e.source,color:brand)
                Spacer()
                if card.count > 1 {
                    Text("\(card.count) 項").font(.caption).foregroundStyle(secondary)
                    TinyButton(name:"arrow.right",label:"下一項",run:{action(.next)})
                }
                if native || e.nativeForm { TinyButton(name:"xmark",label:"移除這份提醒",run:{action(.dismiss(.normal))}) }
                TinyButton(name:"chevron.up",label:"收回膠囊，保留作答",run:{action(.fold)})
            }.disabled(card.busy)
            if let recent = card.recent {
                updateLabel(recent).padding(.top,6)
            }
            HStack(alignment:.lastTextBaseline) {
                Text(heading)
                    .font(.system(size:20,weight:.bold))
                Spacer()
                if let route = e.grokRoute, route.step > 0 {
                    Text("第 \(route.step) / \(route.total) 題").font(.system(size:13,weight:.semibold,design:.rounded))
                        .monospacedDigit().foregroundStyle(secondary)
                } else if e.kind == .ask {
                    Text("已答 \(card.answered) / \(card.drafts.count)").font(.system(size:13,weight:.semibold,design:.rounded))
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
                    if !e.detail.isEmpty {
                        Text(verbatim:e.detail).font(e.kind == .approval ? .system(size:13,design:.monospaced) : .system(size:13))
                            .lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .padding(12).background(Color.white.opacity(0.07),in:RoundedRectangle(cornerRadius:11))
                    }
                    ForEach(e.questions.indices,id:\.self) { i in
                        if i > 0 { divider.frame(height:1).padding(.top,14) }
                        question(e.questions[i],i)
                    }
                }.padding(.bottom,10).frame(maxWidth:.infinity,alignment:.leading)
            }.disabled(card.busy)
            if card.handoffFailed {
                Text(e.provider == .codex ? "無法唯一核對原對話或問卷。請在 Codex 打開原對話並檢查作答進度。" : native ? "未能核對原問卷。請檢查 Grok 視窗或回原對話處理。" : "無法切換到原程式，請手動開啟並核對會話。")
                    .font(.caption).foregroundStyle(amber).padding(.bottom,8)
            }
            divider.frame(height:1)
            HStack(spacing:10) {
                if native || e.nativeForm {
                    Button { action(.handoff) } label: {
                        Label(grokNotice ? "原生對話" : "回原對話",systemImage:grokNotice ? "macwindow.badge.plus" : "arrow.up.forward.app")
                            .font(.system(size:14,weight:.medium)).frame(minWidth:113,minHeight:39)
                            .background(Color.white.opacity(0.085),in:RoundedRectangle(cornerRadius:11))
                    }.buttonStyle(.plain)
                } else if e.kind == .notice {
                    Button("移除提醒") { action(.dismiss(.normal)) }
                        .buttonStyle(.plain).foregroundStyle(secondary).frame(height:38)
                } else if e.kind == .ask || e.kind == .approval {
                    Button(e.demo ? "取消" : "回原程式") { action(e.demo ? .dismiss(.cancel) : .handoff) }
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
            }.padding(.top,11).disabled(card.busy)
        }.padding(17)
    }
    @ViewBuilder private func scroller<C:View>(@ViewBuilder content:() -> C) -> some View {
        if staticPreview {
            content().frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).clipped()
        } else { ScrollView { content() } }
    }
    private var ready: Bool { !card.busy && (e.kind != .ask || card.answered == card.drafts.count) }
    private var filled: Int {
        if let route = e.grokRoute, route.total > 0 {
            return (route.step-1+card.answered)*28/route.total
        }
        return Int((Double(card.answered)*28/Double(max(1,card.drafts.count))).rounded())
    }
    private var buttonLabel: String {
        if card.busy { return "等待確認…" }
        if let route = e.grokRoute {
            if e.kind == .notice { return "膠囊作答" }
            return route.step == route.total ? "提交至 Grok" : "下一題"
        }
        if e.source == "原生視窗" { return "開啟原生視窗" }
        if e.codexForm { return "提交至 Codex" }
        if e.clientForm { return "提交至 "+e.provider.title }
        if e.kind == .notice { return e.codexThread != nil ? "開啟 Codex 原對話" : "開啟 "+e.provider.title+" 處理" }
        if e.kind == .approval { return "拒絕本次操作" }
        return card.drafts.count > 1 ? "提交全部回答" : "提交回答"
    }
    @ViewBuilder private func question(_ q: Question,_ i: Int) -> some View {
        let draft = card.drafts[i]
        HStack(alignment:.firstTextBaseline,spacing:6) {
            Text(String(format:"%02d",e.grokRoute?.step ?? (i+1))).foregroundStyle(brand).brightness(0.19)
            Text(verbatim:q.header)
            Spacer()
            Text(q.mode == "text" ? "文字" : q.mode == "single" ? "單選" : "多選").fixedSize()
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
                    row(Choice(label:"其他"),i,nil,draft.custom,q.mode == "multiple")
                }
            }.background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:11))
            if q.mode == "text" || draft.custom {
                Group {
                    if staticPreview {
                        Text(verbatim:draft.text.isEmpty ? "輸入你的回答" : draft.text)
                            .foregroundStyle(draft.text.isEmpty ? secondary : .white)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    } else {
                        TextField("輸入你的回答",text:$card.drafts[i].text,axis:.vertical)
                            .textFieldStyle(.plain).lineLimit(1...5)
                    }
                }.font(.system(size:14))
                    .accessibilityLabel(q.question).padding(11).frame(minHeight:44)
                    .background(Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:11))
                    .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(divider))
                    .padding(.top,q.mode == "text" ? 0 : 8)
                if !draft.clean.isEmpty && !draft.valid(q) {
                    Text("請勿重複已有選項，文字上限 500 字。").font(.caption).foregroundStyle(amber)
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
                if opt.recommended { Chip(label:"推薦",color:brand) }
                Spacer(minLength:0)
            }.padding(.horizontal,11).padding(.vertical,7).frame(minHeight:35).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(checked ? "已選取" : "未選取")
    }
}
