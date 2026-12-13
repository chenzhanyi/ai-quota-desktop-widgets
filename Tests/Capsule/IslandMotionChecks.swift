// Local synthetic AppKit views only. No screen capture or client access.
import AppKit

@main struct IslandMotionChecks {
    static func check(_ value:Bool, _ label:String) {
        guard value else { print("FAIL "+label); exit(1) }
        print("PASS "+label)
    }

    static func raster(_ width:Int,_ height:Int) -> CGContext {
        CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                  space:CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    }
    // Measure the rendered silhouette, including the transparent gap to the menu bar.
    static func extent(_ motion:MotionView, _ t:CGFloat) -> CGRect {
        let w = Int(motion.bounds.width), h = Int(motion.bounds.height)
        let c = raster(w,h)
        c.clear(motion.bounds)
        motion.fraction = t
        motion.paint(c)
        let raw = c.data!.assumingMemoryBound(to:UInt8.self)
        var l=w,r = -1,top=h,bottom = -1
        for y in 0..<h {
            for x in 0..<w where raw[(y*w+x)*4+3] > 5 {
                l=min(l,x); r=max(r,x); top=min(top,y); bottom=max(bottom,y)
            }
        }
        return r < 0 ? .zero : CGRect(x:l,y:top,width:r-l+1,height:bottom-top+1)
    }

    // Sample the center line from the top edge down, in physical pixels.
    static func alpha(_ motion:MotionView, _ t:CGFloat, scale:Int, backdrop:Bool = false) -> [Int] {
        let w = Int(motion.bounds.width)*scale, h = Int(motion.bounds.height)*scale
        let c = raster(w,h)
        c.scaleBy(x:CGFloat(scale),y:CGFloat(scale))
        if backdrop {
            c.setFillColor(NSColor.white.cgColor)
            c.fill(motion.bounds)
        } else {
            c.clear(motion.bounds)
        }
        motion.fraction = t
        motion.paint(c)
        let raw = c.data!.assumingMemoryBound(to:UInt8.self)
        return (0..<h).map { Int(raw[($0*w+w/2)*4+3]) }
    }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let card = TaskCard(.sample(.ask))
        let size = Geometry.size(for:.expanded,card:card,available:CGSize(width:900,height:820))
        let expanded = imageOfView(hosting(card,.expanded,size){_ in})!
        let compact = imageOfView(hosting(card,.pill,Geometry.capsule){_ in})!
        let motion = MotionView.departure(expanded,size:size,gap:43,reduce:false,card:card,fadeAtTop:false)
        check(motion.last == Geometry.capsule && motion.after != nil,"removing a reminder keeps its pill snapshot")
        let start = extent(motion,0), middle = extent(motion,0.2)
        let bridge = extent(motion,0.4), tail = extent(motion,0.84)
        check(start.size == size && start.minY == 43,"first frame preserves sheet position")
        check(start.height > middle.height && middle.height > bridge.height,"sheet collapses before exit")
        check(bridge.size == Geometry.capsule && bridge.minY == 43,"handoff is a full-size pill at the original top")
        check(abs(bridge.midX-start.midX) <= 1 && abs(tail.midX-start.midX) <= 1,"both stages stay centered")
        check(!tail.isEmpty && tail.minY < bridge.minY && tail.maxY < bridge.maxY,"visible late frame moves toward the top")
        check((0...19).allSatisfy { !extent(motion,CGFloat($0)/20).isEmpty },"no blank frames across both phases")
        check(extent(motion,1).isEmpty,"terminal frame is transparent")
        motion.fraction = 0.5
        motion.advance(by:0.180)
        check(motion.fraction > 0.5 && motion.fraction < 0.56,"180 ms stall cannot skip the second half")
        for _ in 0..<24 { motion.advance(by:1.0/60) }
        check(motion.fraction == 1,"late ticks finish at exactly one")
        let pill = MotionView.departure(compact,size:Geometry.capsule,gap:43,reduce:false,card:card,fadeAtTop:false)
        check(pill.duration == 0.44 && pill.after == nil && !extent(pill,0.8).isEmpty && extent(pill,1).isEmpty,
              "ordinary pill exit retains original duration and movement")
        let reduced = MotionView.departure(expanded,size:size,gap:43,reduce:true,card:card,fadeAtTop:true,style:.cancel)
        check(reduced.duration == 0.14 && reduced.after == nil && extent(reduced,0.5) == start &&
              extent(reduced,1).isEmpty,"reduced motion fades in place")
        let short = CGSize(width:300,height:266)
        let sheet = imageOfView(hosting(card,.expanded,short){_ in})!
        let noGap = MotionView.departure(sheet,size:short,gap:0,reduce:false,card:card,fadeAtTop:true,style:.cancel)
        check(extent(noGap,0.4).minY == 0 && !extent(noGap,0.85).isEmpty,"no-notch short sheet")
        let fallback = MotionView.departure(expanded,size:size,gap:43,reduce:false,card:nil,fadeAtTop:true)
        check(fallback.transition == .leave && !extent(fallback,0.8).isEmpty && extent(fallback,1).isEmpty,
              "missing pill snapshot retains the ordinary exit")
        let receipt = imageOfView(hosting(card,.result("已提交",true),Geometry.capsule){_ in})!
        let submitted = MotionView.departure(receipt,size:Geometry.capsule,gap:39,reduce:false,card:card,fadeAtTop:true)
        check(submitted.transition == .leave && submitted.before === receipt && submitted.after == nil && submitted.duration == 0.44 &&
              extent(submitted,0).size == Geometry.capsule,"submitted result retracts as a pill")
        let direct = MotionView.departure(expanded,size:size,gap:43,reduce:false,card:card,fadeAtTop:false,style:.cancel)
        check(direct.transition == .cancel && direct.before === expanded && direct.after == nil &&
              direct.duration == 0.50 && extent(direct,0) == start,
              "cancel uses only the original sheet snapshot")
        let samples = (0...30).map { extent(direct,CGFloat($0)/30) }
        check(samples[12].height > size.height*0.5 && samples[12].minY < start.minY &&
              samples[12].maxY < start.maxY,"cancel already moving upward at the former handoff")
        check(zip(samples,samples.dropFirst()).allSatisfy { $0.maxY >= $1.maxY } &&
              samples.prefix(29).allSatisfy { !$0.isEmpty && abs($0.midX-start.midX) <= 1 } &&
              samples.last!.isEmpty,"continuous centered cancellation through the final fade")
        direct.fraction = 0.5
        direct.advance(by:0.180)
        check(direct.fraction > 0.5 && direct.fraction < 0.57,"direct cancellation limits late ticks too")
        let displays: [(CGFloat,Int)] = [(39,2),(39,1),(9,2),(9,1)]
        for (gap,scale) in displays {
            let name = "gap \(gap) pt @\(scale)x "
            let flat = MotionView.departure(compact,size:Geometry.capsule,gap:gap,reduce:false,card:card,fadeAtTop:true)
            let old = MotionView.departure(compact,size:Geometry.capsule,gap:gap,reduce:false,card:card,fadeAtTop:false)
            let removal = MotionView.departure(expanded,size:size,gap:gap,reduce:false,card:card,fadeAtTop:true)
            let cancel = MotionView.departure(expanded,size:size,gap:gap,reduce:false,card:card,fadeAtTop:true,style:.cancel)
            let early = extent(flat,0.40), reference = extent(old,0.40)
            check(early.insetBy(dx:-1,dy:-1).contains(reference) &&
                  reference.insetBy(dx:-1,dy:-1).contains(early) && removal.duration == 0.60,
                  name+"original early movement and timing")
            let body = alpha(flat,0.40,scale:scale)
            let core = body.drop(while: { $0 <= 128 }).reversed().drop(while: { $0 <= 128 })
            check(core.count > 40*scale && core.dropFirst().dropLast().allSatisfy { $0 >= 250 },
                  name+"no transparent seams between slices")
            let profile = alpha(flat,0.68,scale:scale)
            let samples = [0,4,8,12,16].map { profile[$0*scale] }
            let peaks = [0.68,0.80,0.86,0.92,1].map { alpha(flat,$0,scale:scale).max()! }
            print(name,"edge alpha",samples,"peak alpha",peaks)
            check(samples[0] < 16 && samples[4] > 220 && zip(samples,samples.dropFirst()).allSatisfy(<),
                  name+"transparent tip, smooth gradient, dark lower edge")
            check(alpha(old,0.68,scale:scale)[0] > 180,name+"original unmasked tip preserved")
            check(peaks.last == 0 && zip(peaks,peaks.dropFirst()).allSatisfy(>),name+"tail fades to zero")
            let afterCollapse = alpha(removal,0.4+0.6*0.68,scale:scale)
            check(afterCollapse[0] < 16 && afterCollapse[16*scale] > 220 && extent(removal,1).isEmpty,
                  name+"removing a reminder still goes through the pill")
            let tip = alpha(cancel,0.68,scale:scale)
            check(tip[0] < 16 && tip[16*scale] > 220 && !extent(cancel,0.90).isEmpty && extent(cancel,1).isEmpty,
                  name+"direct cancellation retains soft top edge and clear final frame")
            check(alpha(flat,0.68,scale:scale,backdrop:true).allSatisfy { $0 == 255 },
                  name+"mask leaves background opaque")
        }
        if CommandLine.arguments.count == 2 {
            let flat = MotionView.departure(expanded,size:size,gap:39,reduce:false,card:card,fadeAtTop:true,style:.cancel)
            try preview(flat,to:URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true))
        }
    }

    // Native views on a synthetic, flat display with a translucent menu bar.
    static func preview(_ motion:MotionView,to folder:URL) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let frames = Int((motion.duration*60).rounded())
        for i in 0...frames {
            let c = raster(1080,1440)
            c.scaleBy(x:2,y:2)
            let colors = [NSColor(srgbRed:0.65,green:0.73,blue:0.82,alpha:1).cgColor,
                          NSColor(srgbRed:0.24,green:0.30,blue:0.42,alpha:1).cgColor]
            c.drawLinearGradient(CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:colors as CFArray,
                                 locations:[0,1])!,start:CGPoint(x:0,y:720),end:CGPoint(x:540,y:0),options:[])
            c.setFillColor(gray:1,alpha:0.15)
            c.fill(CGRect(x:0,y:690,width:540,height:30))
            c.translateBy(x:270-motion.bounds.midX,y:720-motion.bounds.maxY)
            motion.fraction = CGFloat(i)/CGFloat(frames)
            motion.paint(c)
            let data = NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!
            try data.write(to:folder.appendingPathComponent(String(format:"%03d.png",i)))
        }
    }
}
