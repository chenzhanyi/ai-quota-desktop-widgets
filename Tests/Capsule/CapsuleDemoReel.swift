// Offscreen demo reel: synthetic cards, app's own views only, no screen capture.
// 用法：見 README「開發者測試」；以 run-capsule-tests.sh 相同的 Capsule{Model,Protocol,GrokTasks,Motion,Panel,Views}.swift 編譯，
// 執行時給輸出資料夾，再用 ffmpeg 以 30 fps 合成 docs/images/capsule/capsule-demo.gif。
import AppKit

@main struct CapsuleDemoReel {
    static let W:CGFloat = 520, H:CGFloat = 430, scale:CGFloat = 2, fps = 30, gap:CGFloat = 39
    static var index = 0
    static var out = URL(fileURLWithPath:"")

    static func background(_ c:CGContext) {
        let colors = [NSColor(srgbRed:0.36,green:0.30,blue:0.62,alpha:1).cgColor,
                      NSColor(srgbRed:0.10,green:0.36,blue:0.52,alpha:1).cgColor,
                      NSColor(srgbRed:0.05,green:0.07,blue:0.16,alpha:1).cgColor]
        c.drawLinearGradient(CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:colors as CFArray,locations:[0,0.45,1])!,
                             start:CGPoint(x:0,y:H),end:CGPoint(x:W,y:0),options:[])
        c.setFillColor(gray:1,alpha:0.13)
        c.fill(CGRect(x:0,y:H-30,width:W,height:30))
        // notch
        c.setFillColor(gray:0,alpha:1)
        c.addPath(CGPath(roundedRect:CGRect(x:W/2-92,y:H-32,width:184,height:44),cornerWidth:12,cornerHeight:12,transform:nil)); c.fillPath()
    }
    static func frame(_ draw:(CGContext)->Void) {
        let c = CGContext(data:nil,width:Int(W*scale),height:Int(H*scale),bitsPerComponent:8,bytesPerRow:0,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x:scale,y:scale)
        background(c)
        draw(c)
        let data = NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!
        try! data.write(to:out.appendingPathComponent(String(format:"%04d.png",index)))
        index += 1
    }
    static func hold(_ img:CGImage?, _ size:CGSize, _ seconds:Double) {
        for _ in 0..<Int(seconds*Double(fps)) {
            frame { c in
                guard let img else { return }
                c.draw(img,in:Geometry.frame(center:W/2,top:H-gap,size:size))
            }
        }
    }
    static func play(_ m:MotionView, atScreenTop:Bool) {
        let n = max(1,Int((m.duration*Double(fps)).rounded()))
        for i in 0...n {
            frame { c in
                let top = atScreenTop ? H : H-gap
                c.translateBy(x:W/2-m.bounds.midX,y:top-m.bounds.maxY)
                m.fraction = CGFloat(i)/CGFloat(n)
                m.paint(c)
            }
        }
    }
    static func img(_ card:TaskCard,_ mode:Presentation,_ size:CGSize) -> CGImage { imageOfView(hosting(card,mode,size){_ in})! }
    static func appear(_ image:CGImage,_ size:CGSize) {
        play(MotionView(.appear,before:nil,after:image,from:size,to:size,gap:gap,reduce:false),atScreenTop:true)
    }
    static func morph(_ a:CGImage,_ sa:CGSize,_ b:CGImage,_ sb:CGSize) {
        play(MotionView(.morph,before:a,after:b,from:sa,to:sb,gap:0,reduce:false),atScreenTop:false)
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try? FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let avail = CGSize(width:W,height:H)
        let pill = Geometry.capsule
        hold(nil,.zero,0.5)

        // 1. Task done reminders from several platforms
        for svc in [Service.claude, .codex, .deepseek] {
            let card = TaskCard(.sample(.done,svc))
            let p = img(card,.pill,pill)
            appear(p,pill); hold(p,pill,0.9)
            play(MotionView.departure(p,size:pill,gap:gap,reduce:false,card:card,fadeAtTop:false),atScreenTop:true)
            hold(nil,.zero,0.15)
        }
        hold(nil,.zero,0.3)

        // 2. Questionnaire: pill -> expanded -> submitted receipt
        let ask = TaskCard(.sample(.ask,.claude,single:true))
        let askPill = img(ask,.pill,pill)
        let askSize = Geometry.size(for:.expanded,card:ask,available:avail)
        appear(askPill,pill); hold(askPill,pill,0.7)
        let sheet = img(ask,.expanded,askSize)
        morph(askPill,pill,sheet,askSize); hold(sheet,askSize,0.6)
        ask.drafts[0].selected = [0]
        let picked = img(ask,.expanded,askSize)
        hold(picked,askSize,1.2)
        let receipt = img(ask,.result("已提交",true),pill)
        morph(picked,askSize,receipt,pill); hold(receipt,pill,0.9)
        play(MotionView.departure(receipt,size:pill,gap:gap,reduce:false,card:ask,fadeAtTop:true),atScreenTop:true)
        hold(nil,.zero,0.4)

        // 3. Approval: deny-only card, then cancel genie
        let ap = TaskCard(.sample(.approval,.codex))
        let apPill = img(ap,.pill,pill)
        let apSize = Geometry.size(for:.expanded,card:ap,available:avail)
        appear(apPill,pill); hold(apPill,pill,0.6)
        let apSheet = img(ap,.expanded,apSize)
        morph(apPill,pill,apSheet,apSize); hold(apSheet,apSize,1.6)
        play(MotionView.departure(apSheet,size:apSize,gap:gap,reduce:false,card:ap,fadeAtTop:true,style:.cancel),atScreenTop:true)
        hold(nil,.zero,0.6)
        print("frames",index)
    }
}
