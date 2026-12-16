import AppKit
import SwiftUI

enum Transition {
    case appear, leave, cancel, morph
    var isExit:Bool { self == .leave || self == .cancel }
}

enum Geometry {
    static let capsule = CGSize(width:280,height:50)
    static func size(for mode: Presentation, card: TaskCard, available: CGSize) -> CGSize {
        guard mode.expanded else { return CGSize(width:min(available.width-16,capsule.width),height:capsule.height) }
        let e = card.event
        let lines = e.questions.map { q in
            66 + (q.mode == "text" ? 48 : (q.options.count + (q.allowOther ? 1 : 0)) * 36) +
            (q.question.count > 22 ? 22 : 0) + q.options.filter { !$0.description.isEmpty }.count * 17
        }.reduce(0,+)
        // Keep the panel still when Other opens or a warning replaces the instructions.
        let extra: Int
        if e.codexForm {
            let writeIn = e.questions.contains { $0.allowOther && $0.mode != "text" }
            extra = (e.detail.isEmpty ? 0 : 28) + (writeIn ? 52 : 0)
        } else {
            extra = e.grokRoute != nil && e.questions.first?.allowOther == true ? 60 : 0
        }
        let noticeHeight = e.grokRoute?.isForm == true ? 256 : 296
        let height = e.questions.isEmpty ? noticeHeight : max(342,214+lines+extra)
        return CGSize(width:min(402,available.width-20),height:min(CGFloat(height), available.height-26))
    }
    static func landing(screen: NSRect, visible: NSRect, notch: CGFloat) -> CGFloat {
        min(visible.maxY,screen.maxY-notch)-9
    }
    static func frame(center:CGFloat,top:CGFloat,size:CGSize) -> NSRect {
        NSRect(x:(center-size.width/2).rounded(),y:(top-size.height).rounded(),width:size.width,height:size.height)
    }
}

private final class IslandHost: NSHostingView<IslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

func hosting(_ card:TaskCard,_ mode: Presentation,_ size:CGSize,_ intent:@escaping (Intent)->Void) -> NSHostingView<IslandView> {
    let v = IslandHost(rootView:IslandView(card:card,mode:mode,size:size,action:intent))
    v.sizingOptions = []
    v.frame = CGRect(origin:.zero,size:size)
    v.layoutSubtreeIfNeeded()
    return v
}

// Read only this app's own view. No window-server capture or desktop screenshots.
func imageOfView(_ view: NSView) -> CGImage? {
    view.layoutSubtreeIfNeeded()
    let size = view.bounds.size
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(size.width*2),
                                        pixelsHigh:Int(size.height*2),bitsPerSample:8,samplesPerPixel:4,
                                        hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { return nil }
    bitmap.size = size
    view.cacheDisplay(in:view.bounds,to:bitmap)
    return bitmap.cgImage
}

private func smooth(_ v:CGFloat)->CGFloat {
    let t = max(0,min(1,v))
    return t*t*(3-2*t)
}

// Apply the alpha mask to the assembled view, leaving the desktop intact.
private let edgeMask = CGGradient(colorSpace:CGColorSpaceCreateDeviceGray(),
                                  colorComponents:[1,0, 1,0.08, 1,0.92, 1,1],
                                  locations:[0,0.2,0.8,1],count:4)

func genie(_ context:CGContext, image:CGImage, size:CGSize, top:CGFloat, gap:CGFloat, progress:CGFloat,
           reduce:Bool, fadeAtTop:Bool, direct:Bool = false) {
    guard progress < 1 else { return }
    context.saveGState()
    defer { context.restoreGState() }
    // Avoid expensive resampling of the full sheet on every draw.
    context.interpolationQuality = direct ? .low : .medium
    let w = size.width, h = size.height
    if reduce || progress <= 0 {
        context.setAlpha(1-progress)
        context.draw(image,in:CGRect(x:0,y:top-gap-h,width:w,height:h))
        return
    }
    // The sheet starts moving immediately. Its top edge leads the trailing corners.
    let envelope = direct ? smooth(progress) : smooth((progress-0.2)/0.8)
    let head = smooth(progress/(direct ? 0.58 : 0.65))
    let tail = smooth((progress-0.08)/0.92)
    let start = top-gap*(1-head)
    let end = top-(gap+h)*(1-envelope)
    let height = max(0.1,start-end)
    // Keep the draw count bounded even for a tall Retina sheet.
    let strips = direct ? min(384,max(1,Int(ceil(height*abs(context.ctm.d))))) : max(1,min(100,Int(h*2)))
    let depth = fadeAtTop ? 16*smooth((progress-0.45)/0.22) : 0
    let mask = depth > 0.5 ? edgeMask : nil
    let fadeStart:CGFloat = fadeAtTop ? 0.68 : 0.77
    context.setAlpha(1-smooth((progress-fadeStart)/(1-fadeStart)))
    if mask != nil {
        // Composite the strips before fading. Limit the layer to the moving image.
        context.beginTransparencyLayer(in:CGRect(x:0,y:floor(end),width:w,height:top-floor(end)),auxiliaryInfo:nil)
    }
    // On a clear display edge a partially covered pixel between slices leaves a stripe.
    // Give each device row to exactly one slice before applying the soft mask.
    let grid = context.ctm, align = direct || fadeAtTop
    func boundary(_ y:CGFloat) -> CGFloat {
        guard align, grid.d != 0 else { return y }
        return ((y*grid.d+grid.ty).rounded()-grid.ty)/grid.d
    }
    var upper = boundary(start)
    for i in 0..<strips {
        let lower = boundary(start-height*CGFloat(i+1)/CGFloat(strips))
        guard upper > lower else { continue }
        let fraction = (CGFloat(i)+(direct ? 0.5 : 0))/CGFloat(strips)
        let pinch = direct ? head+(tail-head)*smooth(fraction) : smooth((progress-smooth(fraction)*0.41)/0.55)
        let width = w*(1-0.966*pinch)
        context.saveGState()
        context.clip(to:CGRect(x:0,y:lower,width:w,height:upper-lower+(align ? 0 : 0.18)))
        context.draw(image,in:CGRect(x:(w-width)/2,y:end,width:width,height:height))
        context.restoreGState()
        upper = lower
    }
    if let mask {
        context.setBlendMode(.destinationIn)
        context.drawLinearGradient(mask,start:CGPoint(x:0,y:top),end:CGPoint(x:0,y:top-depth),
                                   options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        context.endTransparencyLayer()
    }
}

final class MotionView: NSView {
    let transition: Transition
    let before: CGImage?, after: CGImage?
    let first: CGSize, last: CGSize
    let gap: CGFloat
    let reduce: Bool
    let fadeAtTop: Bool
    var fraction: CGFloat = 0 { didSet { needsDisplay = true } }
    override var isOpaque: Bool { false }
    init(_ kind:Transition, before:CGImage?, after:CGImage?, from:CGSize, to:CGSize, gap:CGFloat, reduce:Bool,
         fadeAtTop:Bool = false) {
        self.before=before; self.after=after; self.first=from; self.last=to
        self.gap=gap; self.reduce=reduce; self.transition=kind
        self.fadeAtTop = kind.isExit && !reduce && fadeAtTop
        let size = CGSize(width:max(from.width,to.width),height:max(from.height,to.height)+gap)
        super.init(frame:NSRect(origin:.zero,size:size))
    }
    required init?(coder:NSCoder) { fatalError() }
    // Only an explicit cancel skips the intermediate status pill.
    static func departure(_ image:CGImage, size:CGSize, gap:CGFloat, reduce:Bool, card:TaskCard?,
                          fadeAtTop:Bool, style:Retraction = .normal) -> MotionView {
        let pill = CGSize(width:min(size.width,Geometry.capsule.width),height:Geometry.capsule.height)
        let direct = style == .cancel && size.height > pill.height
        var compact:CGImage?
        if !direct, !reduce, size.height > pill.height, let card {
            let label = card.event.demo ? "已取消" : "已收起"
            compact = imageOfView(hosting(card,.result(label,false),pill) { _ in })
        }
        return MotionView(direct ? .cancel : .leave,before:image,after:compact,from:size,to:compact == nil ? size : pill,
                          gap:gap,reduce:reduce,fadeAtTop:fadeAtTop)
    }
    private var collapses:Bool { transition == .leave && after != nil && !reduce }
    var duration:TimeInterval {
        if reduce { return 0.14 }
        switch transition {
        case .appear: return 0.43
        case .morph: return 0.29
        case .cancel: return 0.50
        case .leave: return collapses ? 0.60 : 0.44
        }
    }

    func advance(by elapsed:TimeInterval) {
        // A delayed run-loop tick should not skip the entire end of a dismissal.
        let delta = transition.isExit && !reduce ? min(elapsed,1.0/30.0) : elapsed
        fraction = min(1,fraction + max(0,delta)/duration)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.clear(bounds)
        paint(c)
    }
    func paint(_ c:CGContext) {
        let t = fraction
        if collapses, let compact = after {
            let split:CGFloat = 0.4
            if t < split {
                morph(c,progress:t/split,top:bounds.maxY-gap)
            } else {
                c.saveGState()
                c.translateBy(x:(bounds.width-last.width)/2,y:0)
                genie(c,image:compact,size:last,top:bounds.maxY,gap:gap,progress:(t-split)/(1-split),
                      reduce:false,fadeAtTop:fadeAtTop)
                c.restoreGState()
            }
            return
        }
        if transition != .morph, let img = before ?? after {
            genie(c,image:img,size:transition == .appear ? last : first,top:bounds.height,gap:gap,
                  progress:transition == .appear ? 1-t : t,reduce:reduce,fadeAtTop:fadeAtTop,direct:transition == .cancel && !reduce)
            return
        }
        morph(c,progress:t,top:bounds.maxY)
    }
    private func morph(_ c:CGContext, progress:CGFloat, top:CGFloat) {
        c.saveGState()
        defer { c.restoreGState() }
        let p = smooth(progress), w = first.width+(last.width-first.width)*p, h = first.height+(last.height-first.height)*p
        let target = Geometry.frame(center:bounds.midX,top:top,size:CGSize(width:w,height:h))
        if !reduce {
            let clip = CGPath(roundedRect:target,cornerWidth:23,cornerHeight:23,transform:nil)
            c.addPath(clip); c.clip(); c.setFillColor(NSColor.black.cgColor); c.fill(target)
        }
        // Keep the two sets of labels separate when removing a reminder.
        let outgoing = collapses ? 1-smooth(p/0.55) : 1-p
        let incoming = collapses ? smooth((p-0.45)/0.55) : p
        for (img,size,opacity) in [(before,first,outgoing),(after,last,incoming)] {
            guard let img, opacity > 0 else { continue }
            c.setAlpha(opacity)
            c.draw(img,in:Geometry.frame(center:bounds.midX,top:top,size:size))
        }
    }
}
