import AppKit
import SwiftUI

private func check(_ ok:Bool,_ label:String) {
    guard ok else { print("FAIL "+label); exit(1) }
    print("PASS "+label)
}

@MainActor private func render(_ card:TaskCard,_ mode:Presentation) -> CGImage {
    let size = Geometry.size(for:mode,card:card,available:CGSize(width:900,height:820))
    let view = hosting(card,mode,size) { _ in }
    guard imageOfView(view) != nil else { fatalError("unrenderable native view") }
    let scene=IslandView(card:card,mode:mode,size:size,action:{ _ in },staticPreview:true)
    let r=ImageRenderer(content:scene)
    r.scale=2
    return r.cgImage!
}
private func save(_ image:CGImage, _ file:URL) throws {
    let data = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
    try data.write(to:file)
}

@main struct IslandChecks {
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let locked: [String:Any] = [kCGSessionOnConsoleKey as String:true, kCGSessionLoginDoneKey as String:true,
                                   kCGSessionUserIDKey as String:getuid(), "CGSSessionScreenIsLocked":true]
        check(NativeFormAccess.isLockedConsole(locked), "鎖屏作答只接受目前已登入的主控台使用者")
        for key in locked.keys {
            var missing = locked
            missing.removeValue(forKey:key)
            check(!NativeFormAccess.isLockedConsole(missing), "缺少主控台欄位時停止背景作答")
        }
        var other = locked
        other[kCGSessionUserIDKey as String] = getuid() + 1
        check(!NativeFormAccess.isLockedConsole(other) && !NativeFormAccess.isLockedConsole(nil) &&
              !NativeFormAccess.isLockedConsole(locked.merging(["CGSSessionScreenIsLocked":false]) { _, v in v }),
              "使用者切換、狀態不明及解鎖時中止鎖屏作答")
        let burst = Inbox()
        var snapshots = [Int]()
        burst.didChange = { [weak burst] in snapshots.append(burst?.cards.filter { $0.event.kind != .done }.count ?? -1) }
        let first = IslandEvent.sample(.ask,.claude)
        let second = IslandEvent.sample(.ask,.deepseek)
        let third = IslandEvent.sample(.approval,.codex)
        check(burst.add(first) && burst.add(second) && burst.add(third) && snapshots == [1,2,3],
              "settings receive every queued item without a manual refresh")
        let base = Date()
        burst.first?.pick(0,0)
        burst.previewNext(at:base)
        check(burst.first?.recent?.id == second.id,"second question is announced without stealing editing")
        burst.add(.sample(.done,.grok))
        burst.add(.sample(.done,.antigravity))
        burst.previewNext(at:base.addingTimeInterval(3))
        check(burst.first?.recent?.id == third.id,"third arrival gets its own preview")
        burst.previewNext(at:base.addingTimeInterval(6))
        check(burst.first?.recent?.provider == .grok,"first completion survives a burst")
        burst.previewNext(at:base.addingTimeInterval(9))
        check(burst.first?.recent?.provider == .antigravity && burst.cards.count == 3 &&
              burst.first?.event.id == first.id && burst.first?.drafts[0].selected == [0],
              "all five providers surface in order without disturbing the draft")
        check(burst.beginRetraction() && snapshots.last == 2,"retraction removes the pending row immediately")
        let sampleTree:[(String,String?,[Int])] = [
            ("AXWindow",nil,[1,2,3]), ("AXGroup","AXApplicationLog",[98]),
            ("AXTextArea",nil,[99]), ("AXSheet",nil,[4,5]),
            ("AXButton",nil,[]), ("AXButton",nil,[])
        ]
        var inspected = Set<Int>()
        let group = NativeDecision.find(0,node:{ sampleTree[$0] },label:{ i in
            inspected.insert(i); return i == 4 ? "拒絕" : "允許一次"
        },cancelled:{ false })
        check(group == 3 && inspected == [4,5],"native review matches sibling buttons only, skips the log and editor")
        check(!NativeDecision.matches(["Cancel","OK"]) && !NativeDecision.matches(["Allow"]) &&
              NativeDecision.matches(["Deny","Allow once"]) && NativeDecision.matches(["拒绝","允许一次"]),
              "an isolated button or a generic dialog is never a permission signal")
        check(NativeDecision.matches(["Allow once","Reject once"]) &&
              NativeDecision.matches(["拒絕一次（Esc）","允許一次"]) && NativeDecision.matches(["Deny once (Esc)","Allow once"]),
              "DeepSeek and Grok localized deny controls are recognized without pressing them")
        check(NativeDecision.find(0,node:{ sampleTree[$0] },label:{ _ in nil },cancelled:{ true }) == nil,
              "native attention scan honours cancellation")
        let inbox = Inbox()
        let done = IslandEvent.sample(.done,.codex)
        check(inbox.add(done) && !inbox.add(done),"one event per id")
        let ask = IslandEvent.sample(.ask)
        let interrupted = Inbox()
        check(interrupted.add(done) && interrupted.beginRetraction() && interrupted.add(ask)
              && interrupted.cards.count == 1 && interrupted.first?.event.id == ask.id,
              "interrupted retraction leaves only the newly arrived question")
        check(inbox.add(ask) && inbox.first?.event.id==ask.id,"waiting question has priority over a completion")
        let card = inbox.first!
        check(card.submission("answers")==nil && card.submission("decline")==nil,"no defaults, partial answer or approval crossover")
        card.pick(0,1); card.pick(0,0)
        card.pick(1,0); card.pick(1,1); card.pick(1,2); card.pick(1,2)
        check(card.drafts[0].selected==[0] && card.drafts[1].selected==[0,1],"single replacement, add and remove multiple choices")
        card.drafts[2].text = "   "
        check(card.answered==2 && card.submission("answers")==nil,"blank answer does not complete a batch")
        let approval = IslandEvent.sample(.approval,.claude)
        check(inbox.add(approval) && inbox.first === card && card.count==2,"unrelated approval does not interrupt current editing")
        inbox.next()
        let pending = inbox.first!
        check(pending.event.id == approval.id && pending.submission("allow")==nil,"cannot approve an operation")
        inbox.next()
        check(inbox.first === card && card.answered==2,"queued drafts persist")
        inbox.remove(approval.id)
        card.drafts[2].text="AQ"
        check(card.answered==3 && card.count==1,"ready once all questions answered")
        let one = TaskCard(.sample(.ask,.antigravity,single:true))
        one.pick(0,0)
        var stale = IslandEvent.sample(.ask)
        stale.expires = 1
        check(!inbox.add(stale) && TaskCard(stale).submission("answers")==nil,"expired event rejected")
        let screen = CGRect(x:-1728,y:40,width:1728,height:1100)
        let y = Geometry.landing(screen:screen,visible:screen,notch:38)
        let f = Geometry.frame(center:screen.midX,top:y,size:Geometry.capsule)
        check(f.midX==screen.midX && f.maxY < screen.maxY-38,"notch and negative-origin second display")
        let limited = Geometry.size(for:.expanded,card:card,available:CGSize(width:340,height:400))
        check(limited.width<=320 && limited.height<=375,"small display bounds")
        let args=CommandLine.arguments
        if args.count > 1 {
            let root = URL(fileURLWithPath:args[1],isDirectory:true)
            for service in Service.allCases {
                let icon = AppIconLoader.shared.desktopIcon(bundleID:service.bundleID)
                if let icon {
                    check(icon.size.width == 64 && icon.size.height == 64 &&
                          icon === AppIconLoader.shared.desktopIcon(bundleID:service.bundleID),
                          service.title+" native app icon cached at 64 px")
                } else { print("Using system symbol for",service.title) }
                let pill = render(TaskCard(.sample(.done,service)),.pill)
                try save(pill,root.appendingPathComponent("icon-"+service.rawValue+".png"))
            }
            check(AppIconLoader.shared.desktopIcon(bundleID:"invalid.aiquota.uninstalled") == nil,
                  "uninstalled application keeps the symbol fallback")
            let finished = TaskCard(done)
            let snapshots:[(TaskCard,Presentation,String)] = [
                (finished,.pill,"done"), (card,.pill,"waiting"), (card,.expanded,"questions"),
                (card,.result("已提交",true),"submitted"), (pending,.expanded,"approval"),(one,.expanded,"single")]
            var images = [CGImage]()
            for (item,mode,name) in snapshots {
                let image = render(item,mode)
                try save(image,root.appendingPathComponent(name+".png"))
                images.append(image)
            }
            check(images[2].height > 800 && images[0].height==100,"native offscreen panels rendered")
            let question = Question(id:"q1",header:"",question:"這次更新要處理哪些問題？請選擇一項，或在下方輸入其他需求。",
                                    mode:"single",options:["修正問卷提交失敗，並改善提示與輸入框的顯示",
                                    "只修正問卷提交","只調整介面","先保留草稿"].map { Choice(label:$0) },allowOther:true)
            let codex = TaskCard(IslandEvent(id:"test",provider:.codex,kind:.notice,source:"唯讀",session:"example",
                                              questions:[question],codexThread:UUID(),codexDesktopQuestion:true)
                                    .forDisplay(hasAccess:true))
            codex.pick(0,0)
            let before = render(codex,.expanded)
            codex.handoffFailure = .codexRow
            try save(render(codex,.expanded),root.appendingPathComponent("codex-selection.png"))
            codex.pick(0,nil)
            codex.drafts[0].text = "保留已輸入的回答"
            codex.handoffFailure = .codexTitle
            let warning = render(codex,.expanded)
            try save(warning,root.appendingPathComponent("codex-other.png"))
            check(warning.height == before.height && codex.answered == 1 && codex.drafts[0].custom &&
                  codex.drafts[0].text == "保留已輸入的回答","Codex keeps the write-in draft and panel size after a failed handoff")
            let small = Geometry.size(for:.expanded,card:codex,available:CGSize(width:340,height:400))
            check(small.width <= 320 && small.height <= 374 && imageOfView(hosting(codex,.expanded,small) { _ in }) != nil,
                  "Codex warning and scrollable form fit a small display")
            let grok = TaskCard(.sample(.ask,.grok))
            grok.pick(0,0); grok.pick(1,0); grok.pick(1,1)
            grok.drafts[2].text = "AQ"
            try save(render(grok,.expanded),root.appendingPathComponent("grok.png"))
            var tasks = GrokTasks()
            _ = tasks.update([GrokTask(button:"開啟任務 B",window:1,salt:"demo")!])
            guard case .show(let alert) = tasks.update([GrokTask(button:"開啟任務 B，需要注意",window:1,salt:"demo")!]).first else { fatalError() }
            let notice = TaskCard(alert)
            try save(render(notice,.pill),root.appendingPathComponent("grok-pill.png"))
            try save(render(notice,.expanded),root.appendingPathComponent("grok-notice.png"))
            check(grok.answered == 3 && !alert.isInteractive && notice.submission("decline") == nil,
                  "Grok questionnaire, read-only pill and handoff rendered separately")
            var bot = GrokTask(bot:"B",window:2,salt:"demo")!
            bot.view = .questionnaire; bot.message = 1; bot.state = .attention
            var native = GrokTasks()
            guard case .show(let source) = native.update([bot],native:true).first, var route = source.grokRoute else { fatalError() }
            try save(render(TaskCard(source),.expanded),root.appendingPathComponent("grok-choice.png"))
            route.step = 2; route.total = 3
            let page = TaskCard(IslandEvent(id:source.id,provider:.grok,kind:.ask,source:source.source,
                session:source.session,questions:[Question(id:"step2",header:"Grok Bot",question:"報告內容",mode:"multiple",
                options:["摘要","圖表","附錄"].map { Choice(label:$0) },allowOther:false)],grokRoute:route))
            page.pick(0,0); page.pick(0,1)
            try save(render(page,.expanded),root.appendingPathComponent("grok-step.png"))
            check(page.answered == 1 && source.grokRoute?.isForm == true,"native entry and step controls rendered")
            if args.count > 2 {
                let work=TaskCard(ask)
                images.append(render(work,.expanded))
                work.pick(0,0); images.append(render(work,.expanded))
                work.pick(1,0); images.append(render(work,.expanded))
                work.pick(1,1); images.append(render(work,.expanded))
                work.drafts[2].text="A"; images.append(render(work,.expanded))
                try sequence(images,URL(fileURLWithPath:args[2],isDirectory:true))
            }
        }
        check(one.submission("answers") != nil && one.submission("answers")==nil,"one-shot single question")
        let answer = card.submission("answers")
        let rows = answer?["answers"] as? [[String:Any]]
        check(rows?.count==3 && rows?[1]["selected"] as? [Int]==[0,1] && rows?[2]["other"] as? String=="AQ" &&
              answer?["id"] as? String==ask.id && card.submission("answers")==nil,"one batch bound to original request")
        check(pending.submission("decline") != nil && pending.submission("decline")==nil,"single explicit denial")
    }

    // Render with the same native views and geometry as the panel, on a neutral synthetic desktop.
    static func sequence(_ images:[CGImage],_ dir:URL) throws {
        var index = 0
        let bounds=CGRect(x:0,y:0,width:530,height:730)
        func size(_ image:CGImage) -> CGSize { CGSize(width:image.width/2,height:image.height/2) }
        func cursor(_ c:CGContext) {
            let stops:[(Int,CGFloat,CGFloat)]=[(78,430,245),(110,365,59),(125,365,59),
                (145,101,222),(162,101,365),(178,101,400),(199,107,549),
                (216,107,549),(240,338,638),(251,338,638),(272,530,711)]
            guard let j=stops.firstIndex(where:{$0.0>=index}),j>0 else { return }
            let a=stops[j-1],b=stops[j]
            let t=CGFloat(index-a.0)/CGFloat(b.0-a.0)
            let u=t*t*(3-2*t)
            c.translateBy(x:a.1+(b.1-a.1)*u,y:730-a.2-(b.2-a.2)*u)
            if let click=[112,146,163,179,200,242].first(where:{index >= $0-2 && index <= $0+8}) {
                let p=CGFloat(index-click+2)/10, radius=5+17*p
                c.setStrokeColor(NSColor.white.withAlphaComponent((1-p)*0.8).cgColor)
                c.setLineWidth(2);c.strokeEllipse(in:CGRect(x:-radius,y:-radius,width:2*radius,height:2*radius))
            }
            c.setShadow(offset:CGSize(width:0,height:-1),blur:3,color:NSColor.black.cgColor)
            c.setLineJoin(.round); c.setLineWidth(1.25)
            c.setFillColor(NSColor.black.cgColor); c.setStrokeColor(NSColor.white.cgColor)
            c.move(to:.zero)
            for (x,y) in [(0,17),(4,13),(7,20),(10,19),(7,12),(13,12)] {
                c.addLine(to:CGPoint(x:x,y:-y))
            }
            c.closePath(); c.drawPath(using:.fillStroke)
        }
        func frame(_ first:Int,_ last:Int,_ kind:Transition?,_ t:CGFloat) throws {
            let c=CGContext(data:nil,width:1060,height:1460,bitsPerComponent:8,bytesPerRow:0,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x:2,y:2)
            let colors=[NSColor(srgbRed:0.22,green:0.265,blue:0.35,alpha:1).cgColor,NSColor(srgbRed:0.10,green:0.116,blue:0.16,alpha:1).cgColor]
            let g=CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:colors as CFArray,locations:[0,1])!
            c.drawLinearGradient(g,start:CGPoint(x:0,y:730),end:CGPoint(x:530,y:0),options:[])
            let img=images[first], other=images[last], s=size(img), s2=size(other)
            c.setFillColor(NSColor.black.cgColor)
            c.addPath(CGPath(roundedRect:CGRect(x:199,y:703,width:132,height:54),cornerWidth:13,cornerHeight:13,transform:nil));c.fillPath()
            c.saveGState()
            if let kind {
                let motion=MotionView(kind,before:kind == .appear ? nil : img,after:kind == .leave ? nil : other,
                                      from:s,to:s2,gap:kind == .morph ? 0 : 36,reduce:false)
                motion.fraction=t
                NSGraphicsContext.saveGraphicsState()
                let ctx=NSGraphicsContext(cgContext:c,flipped:false)
                NSGraphicsContext.current=ctx
                c.translateBy(x:bounds.midX-motion.frame.width/2,y:694+motion.gap-motion.frame.height)
                motion.paint(c)
                NSGraphicsContext.restoreGraphicsState()
            } else {
                c.draw(img,in:Geometry.frame(center:265,top:694,size:s))
            }
            c.restoreGState()
            cursor(c)
            try save(c.makeImage()!,dir.appendingPathComponent(String(format:"%04d.png",index)))
            index += 1
        }
        func stage(_ a:Int,_ b:Int,_ k:Transition?,_ frames:Int) throws {
            for i in 0..<frames { try frame(a,b,k,CGFloat(i)/CGFloat(frames-1)) }
        }
        try stage(0,0,.appear,14); try stage(0,0,nil,36); try stage(0,0,.leave,14)
        try stage(1,1,.appear,14); try stage(1,1,nil,36); try stage(1,6,.morph,10)
        try stage(6,6,nil,23); try stage(7,7,nil,17); try stage(8,8,nil,16); try stage(9,9,nil,22)
        try stage(10,10,nil,6); try stage(2,2,nil,35)
        try stage(2,3,.morph,10); try stage(3,3,nil,44); try stage(3,3,.leave,14)
    }
}
