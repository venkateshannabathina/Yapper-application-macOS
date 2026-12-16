import AppKit
import CoreText

private enum BarTypography {
    private static let registered: Void = {
        if let url=Bundle.main.url(forResource:"Figtree",withExtension:"ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL,.process,nil)
        }
    }()
    static let regular: NSFont = {
        _=registered
        return NSFont(name:"Figtree-Regular",size:14) ?? .systemFont(ofSize:14)
    }()
    static let bold: NSFont = {
        _=registered
        return NSFont(name:"Figtree-Bold",size:14) ?? .systemFont(ofSize:14,weight:.bold)
    }()
}

/// The layout grows inward from the chosen screen edge.
/// Icons and labels remain upright at every dock.
final class BarSurface: NSView {
    /// notice: a click on the open island; noticeButton: its button ("Switch", ↩).
    enum Action { case primary, secondary, teleprompter, finish, cancel, notice, noticeButton, none }
    enum Tooltip: Equatable { case dictate, secondary, teleprompter, finish, cancel }
    var edge: RecordingBar.Edge = .bottom
    var mode: RecordingBar.Mode = .resting { didSet { updateAccessibility() } }
    var visualStyle = BarAppearance.idle
    var nudge = BarMotion.Nudge()
    var heights = FlowBarEnvelope.floorHeights
    var meterBrightness = 1.0
    var progress = 0.0
    var tooltip: Tooltip?
    var tooltipAlpha = 0.0
    var shortcut = "fn"
    var hiddenForDrag = false
    /// How red the pill is: 1 while Live dictate is on (RecordingBar blinks it twice as Live starts).
    var liveTint = 0.0
    /// The teleprompter button, left of the mic: shown on hover, and kept (lit) while the prompter is open.
    var teleprompterOn = false
    /// The notice the pill is open for (IslandNotice.swift), its content's opacity, seconds since
    /// it opened (for its moving parts), and whether the pointer is on its button.
    var notice: IslandNotice? { didSet { noticeSerial += 1;updateAccessibility() } }
    var noticeAlpha = 0.0
    var noticeTime = 0.0
    var noticeHover = false
    private var noticeSerial = 0
    var pressed: Bool { initial != nil }
    var onAction: (Action)->Void = {_ in}
    var onDrag: (NSPoint)->Void = {_ in}
    var onDrop: (NSPoint)->Void = {_ in}
    private var initial: NSPoint?
    private var pressedAction = Action.none
    private var dragged = false
    private var lastRendering: Rendering?
    private let cancelButton = AccessibleBarButton(label:"Cancel recording")
    private let finishButton = AccessibleBarButton(label:"Finish and paste")
    private let noticeButton = AccessibleBarButton(label:"Switch")

    private struct Rendering: Equatable {
        var style: BarAppearance
        var nudge: BarMotion.Nudge
        var heights: [Double]
        var brightness: Double
        var tooltip: Tooltip?
        var alpha: Double
        var spinner: Double
        var hidden: Bool
        var edge: RecordingBar.Edge
        var notice: Int
        var noticeAlpha: Double
        var noticeClock: Double
        var noticeHover: Bool
        var liveTint: Double
        var teleprompterOn: Bool
    }
    /// Live dictate's red: the pill while Live is on, and the middle of the ring that turns it on.
    static let liveRed = NSColor(srgbRed:250/255.0,green:53/255.0,blue:50/255.0,alpha:1)   // Figma's #FA3532
    static let liveRim = NSColor(srgbRed:0.55,green:0.08,blue:0.06,alpha:1)
    override init(frame: NSRect) { super.init(frame:frame);setup() }
    required init?(coder: NSCoder) { super.init(coder:coder);setup() }
    private func setup() {
        setAccessibilityElement(true);setAccessibilityRole(.button);updateAccessibility()
        cancelButton.target=self;cancelButton.action=#selector(cancelClicked)
        finishButton.target=self;finishButton.action=#selector(finishClicked)
        noticeButton.target=self;noticeButton.action=#selector(noticeClicked)
        addSubview(cancelButton);addSubview(finishButton);addSubview(noticeButton)
        cancelButton.isHidden=true;finishButton.isHidden=true;noticeButton.isHidden=true
    }
    static let messageFont = NSFont.systemFont(ofSize:11,weight:.medium)
    /// The bar's length for a short note: the text plus room for the capsule's round ends.
    static func messageWidth(_ text: String) -> Double {
        max(116,Double(ceil((text as NSString).size(withAttributes:[.font:messageFont]).width))+28)
    }
    @objc private func noticeClicked() { onAction(.noticeButton) }
    @objc private func cancelClicked() { onAction(.cancel) }
    @objc private func finishClicked() { onAction(.finish) }

    func updateDrawing() {
        let next=Rendering(style:visualStyle,nudge:nudge,heights:visualStyle.waveform>0 ? heights:[],
                           brightness:meterBrightness,tooltip:tooltip,alpha:tooltipAlpha,
                           spinner:visualStyle.spinner>0 ? progress:0,hidden:hiddenForDrag,edge:edge,
                           notice:notice == nil ? 0:noticeSerial,noticeAlpha:notice == nil ? 0:noticeAlpha,
                           noticeClock:notice?.animated == true && noticeAlpha>0 ? noticeTime:0,noticeHover:noticeHover,
                           liveTint:liveTint,teleprompterOn:teleprompterOn)
        if next != lastRendering { lastRendering=next;needsDisplay=true }
        let button=noticeAlpha>0.5 ? notice.flatMap { $0.buttonRect(in:noticeRect) }:nil
        noticeButton.isHidden=button == nil
        if let button {
            if noticeButton.frame != button { noticeButton.frame=button }
            noticeButton.setAccessibilityLabel(notice?.buttonLabel)
        }
        let actionsVisible=visualStyle.actions>0.8 && !hiddenForDrag && mode != .processing
        cancelButton.isHidden = !actionsVisible;finishButton.isHidden = !actionsVisible
        if actionsVisible {
            if cancelButton.frame != leftButton { cancelButton.frame=leftButton }
            if finishButton.frame != rightButton { finishButton.frame=rightButton }
        }
    }
    private func updateAccessibility() {
        if let notice { setAccessibilityLabel(notice.announcement);return }
        switch mode {
        case .resting: setAccessibilityLabel("Start dictation")
        case .starting: setAccessibilityLabel("Starting dictation")
        case .listening: setAccessibilityLabel("Recording")
        case .processing: setAccessibilityLabel("Processing dictation")
        case .preview: setAccessibilityLabel("Recording bar preview")
        case .message(let text): setAccessibilityLabel(text)
        }
    }
    override func accessibilityPerformPress() -> Bool { onAction(notice == nil ? .primary:.notice);return true }

    private func point(_ u: Double,_ v: Double) -> NSPoint {
        switch edge {
        case .bottom: return NSPoint(x:bounds.midX+u,y:v)
        case .top: return NSPoint(x:bounds.midX+u,y:bounds.height-v)
        case .left: return NSPoint(x:v,y:bounds.midY-u)
        case .right: return NSPoint(x:bounds.width-v,y:bounds.midY-u)
        }
    }
    private func rect(_ u: Double,_ v: Double,_ length: Double,_ thickness: Double) -> NSRect {
        let a=point(u-length/2,v-thickness/2), b=point(u+length/2,v+thickness/2)
        return NSRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
    }
    var bodyRect: NSRect { rect(0,visualStyle.thickness/2+1,visualStyle.length,visualStyle.thickness) }
    /// The notice's content: the open island's size, upright, centred on the pill as it grows.
    var noticeRect: NSRect {
        let body=bodyRect,size=IslandNotice.size
        return NSRect(x:body.midX-size.width/2,y:body.midY-size.height/2,width:size.width,height:size.height)
    }
    func idleContains(_ p: NSPoint) -> Bool {
        let idle=BarAppearance.idle
        return rect(0,idle.thickness/2+1,idle.length,idle.thickness).insetBy(dx:-4,dy:-4).contains(p)
    }
    var ringRect: NSRect {
        let size=30*visualStyle.ring
        let center=point(visualStyle.length/2+2+size/2,visualStyle.thickness/2+1)
        let lift=edge == .top ? -nudge.lift:nudge.lift
        return NSRect(x:center.x-size*nudge.width/2,y:center.y-size*nudge.height/2+lift,
                      width:size*nudge.width,height:size*nudge.height)
    }
    /// How much of the teleprompter button shows: with the Live ring, on hover only.
    var teleAlpha: Double { visualStyle.ring }
    /// The teleprompter button: the Live ring's mirror image, on the mic's other side.
    var teleRect: NSRect {
        let size=30*BarMotion.clamp(visualStyle.ring)
        let center=point(-(visualStyle.length/2+2+size/2),visualStyle.thickness/2+1)
        let lift=visualStyle.ring>0.5 ? (edge == .top ? -nudge.lift:nudge.lift):0
        let w=visualStyle.ring>0.5 ? nudge.width:1, h=visualStyle.ring>0.5 ? nudge.height:1
        return NSRect(x:center.x-size*w/2,y:center.y-size*h/2+lift,width:size*w,height:size*h)
    }
    private var buttonOffset: Double { max(0,min(36,visualStyle.length/2-11)) }
    var leftButton: NSRect { rect(-buttonOffset,visualStyle.thickness/2+1,18*visualStyle.actions,18*visualStyle.actions) }
    var rightButton: NSRect { rect(buttonOffset,visualStyle.thickness/2+1,18*visualStyle.actions,18*visualStyle.actions) }
    private func text(for kind: Tooltip) -> String {
        switch kind {
        case .dictate: return shortcut.isEmpty ? "Dictate" : "Dictate "+shortcut
        case .secondary: return "Live dictate"
        case .teleprompter: return teleprompterOn ? "Close teleprompter":"Teleprompter"
        case .finish: return "Finish and paste"
        case .cancel: return "Cancel"
        }
    }
    func tooltipRect(_ kind: Tooltip) -> NSRect {
        let target: NSRect
        switch kind {
        case .dictate: target=bodyRect
        case .secondary: target=ringRect
        case .teleprompter: target=teleRect
        case .finish: target=rightButton
        case .cancel: target=leftButton
        }
        let textWidth=(text(for:kind) as NSString).size(withAttributes:[.font:BarTypography.regular]).width
        let width=max(kind == .dictate ? 93:kind == .finish ? 131:50,textWidth+24)
        let height=34.0
        switch edge {
        case .bottom: return NSRect(x:target.midX-width/2,y:max(target.maxY,bodyRect.maxY)+4,width:width,height:height)
        case .top: return NSRect(x:target.midX-width/2,y:min(target.minY,bodyRect.minY)-4-height,width:width,height:height)
        case .left: return NSRect(x:max(target.maxX,bodyRect.maxX)+4,y:target.midY-height/2,width:width,height:height)
        case .right: return NSRect(x:min(target.minX,bodyRect.minX)-4-width,y:target.midY-height/2,width:width,height:height)
        }
    }
    func action(at p: NSPoint) -> Action {
        if let notice {
            if let button=notice.buttonRect(in:noticeRect),button.insetBy(dx:-3,dy:-3).contains(p) { return .noticeButton }
            return bodyRect.insetBy(dx:-4,dy:-4).contains(p) ? .notice:.none
        }
        if visualStyle.actions>0.8 {
            if leftButton.insetBy(dx:-2,dy:-2).contains(p) { return .cancel }
            if rightButton.insetBy(dx:-2,dy:-2).contains(p) { return .finish }
        }
        if visualStyle.ring>0.5,ringRect.insetBy(dx:-2,dy:-2).contains(p) { return .secondary }
        if teleAlpha>0.5,teleRect.insetBy(dx:-2,dy:-2).contains(p) { return .teleprompter }
        if bodyRect.insetBy(dx:-4,dy:-4).contains(p) { return visualStyle.actions>0.8 ? .none:.primary }
        return .none
    }
    func interactionContains(_ p: NSPoint) -> Bool {
        guard !hiddenForDrag else{return false}
        if bodyRect.insetBy(dx:-4,dy:-4).contains(p) { return true }
        if visualStyle.ring>0.05,ringRect.insetBy(dx:-4,dy:-4).contains(p) { return true }
        if teleAlpha>0.05,teleRect.insetBy(dx:-4,dy:-4).contains(p) { return true }
        if mode == .resting,let tooltip,tooltipAlpha>0.05 {
            return tooltipRect(tooltip).insetBy(dx:-4,dy:-4).contains(p)
        }
        return false
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func resetGesture() { initial=nil;dragged=false;pressedAction = .none }
    override func mouseDown(with event: NSEvent) {
        pressedAction=action(at:convert(event.locationInWindow,from:nil))
        initial=NSEvent.mouseLocation;dragged=false
    }
    override func mouseDragged(with event: NSEvent) {
        guard mode == .resting,let initial else{return}
        let p=NSEvent.mouseLocation
        if hypot(p.x-initial.x,p.y-initial.y)>4 || dragged { dragged=true;onDrag(p) }
    }
    override func mouseUp(with event: NSEvent) {
        let action=pressedAction,wasDragged=dragged
        initial=nil;dragged=false;pressedAction = .none
        if wasDragged { onDrop(NSEvent.mouseLocation) }
        else if action != .none { onAction(action) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !hiddenForDrag,let context=NSGraphicsContext.current?.cgContext else{return}
        let a=visualStyle,body=bodyRect
        let growth=BarMotion.clamp(a.darkness/0.83)
        let black=BarMotion.clamp((a.darkness-0.83)/0.17)
        let rim=NSColor(white:1-0.69*growth-0.153*black,alpha:0.5+0.5*growth)
        let fill=NSColor(white:0.157*(1-black)*growth,alpha:0.55+0.45*growth)
        // Live dictate on: the pill is red (a notice's bubble stays black).
        let tint=BarMotion.clamp(liveTint)
        capsule(body,fill:tint>0.001 ? fill.blended(withFraction:tint,of:Self.liveRed) ?? fill:fill,
                border:tint>0.001 ? rim.blended(withFraction:tint,of:Self.liveRim) ?? rim:rim,line:1)
        if a.microphone>0.001 { drawMic(at:body.center,alpha:a.microphone) }
        if a.ring>0.001 { drawRing() }
        if teleAlpha>0.001 { drawTeleprompter() }
        if a.waveform>0.001 {
            let stride=4*a.meterSpan
            for i in heights.indices {
                let position=(Double(i)-4.5)*stride-7*a.spinner
                let r=rect(position,a.thickness/2+1,2*min(1,a.meterSpan+0.25),max(1,heights[i]))
                capsule(r,fill:NSColor(white:1,alpha:a.waveform*meterBrightness),border:nil,cornerRadius:0.5)
            }
        }
        if a.actions>0.001 {
            let opacity=mode == .processing ? a.actions:min(1,a.actions*2)
            capsule(leftButton,fill:NSColor(srgbRed:0.29,green:0.27,blue:0.25,alpha:opacity),border:nil)
            capsule(rightButton,fill:NSColor(white:1,alpha:opacity),border:nil)
            drawAction(at:leftButton.center,check:false,scale:a.actions,opacity:opacity)
            drawAction(at:rightButton.center,check:true,scale:a.actions,opacity:opacity)
        }
        if a.spinner>0.001 {
            let center=point(29,a.thickness/2+1)
            for i in 0..<8 {
                let angle=Double(i)*Double.pi/4
                let phase=Double(i)-progress*8
                let opacity=0.15+0.85*(1-(phase-8*floor(phase/8))/8)
                stroke([NSPoint(x:center.x+cos(angle)*3,y:center.y+sin(angle)*3),
                        NSPoint(x:center.x+cos(angle)*6,y:center.y+sin(angle)*6)],
                       color:NSColor(white:1,alpha:opacity*a.spinner*0.52),width:1.5)
            }
        }
        if case .message(let message)=mode {
            drawText(message,center:body.center,font:Self.messageFont)
        }
        if let notice,noticeAlpha>0.001 {
            // Clipped to the pill, so the growing shape reveals the content.
            context.saveGState()
            let radius=min(body.width,body.height)/2
            NSBezierPath(roundedRect:body,xRadius:radius,yRadius:radius).addClip()
            context.setAlpha(noticeAlpha)
            notice.draw(in:noticeRect,time:noticeTime,buttonHover:noticeHover)
            context.restoreGState()
        }
        if let tooltip,tooltipAlpha>0.001 {
            context.saveGState();context.setAlpha(tooltipAlpha)
            context.setShouldSmoothFonts(false)
            context.setAllowsFontSmoothing(false)
            let r=tooltipRect(tooltip)
            capsule(r,fill:.black,border:NSColor(white:0.24,alpha:1),line:1)
            if tooltip == .dictate {
                let string=NSMutableAttributedString(string:shortcut.isEmpty ? "Dictate":"Dictate ",attributes:[.font:BarTypography.regular,.foregroundColor:NSColor.white])
                string.append(NSAttributedString(string:shortcut,attributes:[.font:BarTypography.bold,.foregroundColor:NSColor.white]))
                let s=string.size();string.draw(at:NSPoint(x:r.midX-s.width/2,y:r.midY-s.height/2))
            } else { drawText(text(for:tooltip),center:r.center,font:BarTypography.regular) }
            context.restoreGState()
        }
    }
    private func drawMic(at p: NSPoint,alpha: Double) {
        let white=NSColor(white:1,alpha:alpha)
        capsule(NSRect(x:p.x-2.5,y:p.y-1,width:5,height:10),fill:white,border:nil)
        let path=NSBezierPath()
        path.move(to:NSPoint(x:p.x-5,y:p.y+0.5))
        path.curve(to:NSPoint(x:p.x+5,y:p.y+0.5),controlPoint1:NSPoint(x:p.x-5,y:p.y-6.5),controlPoint2:NSPoint(x:p.x+5,y:p.y-6.5))
        white.setStroke();path.lineWidth=1.6;path.lineCapStyle = .round;path.stroke()
        stroke([NSPoint(x:p.x,y:p.y-4.5),NSPoint(x:p.x,y:p.y-8)],color:white,width:1.6)
    }
    private func drawRing() {
        let r=ringRect,alpha=visualStyle.ring
        let shadowY=edge == .top ? r.maxY+nudge.lift-6:r.minY-nudge.lift-2
        let shadowRect=NSRect(x:r.midX-12*nudge.shadowWidth,y:shadowY,width:24*nudge.shadowWidth,height:8)
        NSGradient(starting:NSColor(white:0,alpha:nudge.shadow*alpha),ending:NSColor(white:0,alpha:0))?
            .draw(in:NSBezierPath(ovalIn:shadowRect),relativeCenterPosition:.zero)
        capsule(r,fill:NSColor(white:0.18,alpha:alpha),border:NSColor(white:0.47,alpha:0.8*alpha),line:1)
        let diameter=11*alpha
        let circle=NSBezierPath(ovalIn:NSRect(x:r.midX-diameter/2,y:r.midY-diameter/2,width:diameter,height:diameter))
        NSColor(white:1,alpha:alpha).setStroke();circle.lineWidth=1.6;circle.stroke()
        // Live dictate: a red middle, like a record button.
        capsule(NSRect(x:r.midX-2.8*alpha,y:r.midY-2.8*alpha,width:5.6*alpha,height:5.6*alpha),
                fill:Self.liveRed.withAlphaComponent(alpha),border:nil)
    }
    /// A page of lines; lit (white, dark lines) while the prompter is open.
    private func drawTeleprompter() {
        let r=teleRect,alpha=teleAlpha
        if teleprompterOn {
            capsule(r,fill:NSColor(white:0.96,alpha:alpha),border:NSColor(white:1,alpha:alpha),line:1)
        } else {
            capsule(r,fill:NSColor(white:0.18,alpha:alpha),border:NSColor(white:0.47,alpha:0.8*alpha),line:1)
        }
        let ink=NSColor(white:teleprompterOn ? 0.1:1,alpha:alpha)
        let s=r.width/30, c=NSPoint(x:r.midX,y:r.midY)
        let page=NSRect(x:c.x-6*s,y:c.y-5*s,width:12*s,height:10*s)
        let path=NSBezierPath(roundedRect:page,xRadius:2*s,yRadius:2*s)
        ink.setStroke();path.lineWidth=1.3;path.stroke()
        for (i,w) in [7.0,7,4.5].enumerated() {
            let y=c.y+2.4*s-Double(i)*2.4*s
            stroke([NSPoint(x:c.x-3.5*s,y:y),NSPoint(x:c.x-3.5*s+w*s,y:y)],color:ink,width:1.1)
        }
    }
    private func drawAction(at p: NSPoint,check: Bool,scale: Double,opacity: Double) {
        func pt(_ x:Double,_ y:Double)->NSPoint { NSPoint(x:p.x+x*scale,y:p.y+y*scale) }
        let color=NSColor(white:check ? 0.1:1,alpha:opacity)
        if check { stroke([pt(-4,0),pt(-1.3,-3),pt(4.8,3.6)],color:color,width:1.5*scale) }
        else {
            stroke([pt(-3,-3),pt(3,3)],color:color,width:1.5*scale)
            stroke([pt(-3,3),pt(3,-3)],color:color,width:1.5*scale)
        }
    }
}

private final class AccessibleBarButton: NSButton {
    init(label:String) {
        super.init(frame:.zero);title="";isBordered=false
        setAccessibilityLabel(label)
    }
    required init?(coder:NSCoder) { super.init(coder:coder) }
    override func draw(_ dirtyRect:NSRect) {} // Surface draws the matching animated glyph.
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
}

final class BarDragSurface: NSView {
    var workArea=NSRect.zero
    var topCenterX: CGFloat?
    var ghost=NSPoint.zero
    var veil=0.0
    var highlights=[RecordingBar.Edge:Double]()

    static func workArea(for screen: NSScreen) -> NSRect {
        workArea(visible:screen.visibleFrame,frame:screen.frame,safeTopInset:screen.safeAreaInsets.top)
    }
    static func workArea(visible: NSRect,frame: NSRect,safeTopInset: CGFloat) -> NSRect {
        // The notch remains unavailable when the menu bar is auto-hidden.
        let top=min(visible.maxY,frame.maxY-safeTopInset)
        return NSRect(x:visible.minX,y:visible.minY,width:visible.width,height:max(0,top-visible.minY))
    }
    static func anchor(_ edge: RecordingBar.Edge,in area: NSRect,topCenterX: CGFloat?=nil) -> NSPoint {
        switch edge {
        case .bottom: return NSPoint(x:area.midX,y:area.minY+23)
        case .top: return NSPoint(x:topCenterX ?? area.midX,y:area.maxY-18)
        case .left: return NSPoint(x:area.minX+18,y:area.midY)
        case .right: return NSPoint(x:area.maxX-18,y:area.midY)
        }
    }
    static func nearest(to point:NSPoint,in area:NSRect,topCenterX: CGFloat?=nil) -> RecordingBar.Edge {
        RecordingBar.Edge.allCases.min { a,b in
            let ap=anchor(a,in:area,topCenterX:topCenterX),bp=anchor(b,in:area,topCenterX:topCenterX)
            return pow(ap.x-point.x,2)+pow(ap.y-point.y,2)<pow(bp.x-point.x,2)+pow(bp.y-point.y,2)
        } ?? .bottom
    }
    static func targetRect(_ edge:RecordingBar.Edge,in area:NSRect,highlight:Double,topCenterX: CGFloat?=nil) -> NSRect {
        let scale=1+0.08*highlight
        let horizontal=edge == .bottom || edge == .top
        let width=horizontal ? 124.0:86.0, height=horizontal ? 86.0:124.0
        let center:NSPoint
        switch edge {
        case .bottom: center=NSPoint(x:area.midX,y:area.minY+10+height/2)
        case .top: center=NSPoint(x:topCenterX ?? area.midX,y:area.maxY-10-height/2)
        case .left: center=NSPoint(x:area.minX+10+width/2,y:area.midY)
        case .right: center=NSPoint(x:area.maxX-10-width/2,y:area.midY)
        }
        return NSRect(x:center.x-width*scale/2,y:center.y-height*scale/2,width:width*scale,height:height*scale)
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor(srgbRed:0.02,green:0.028,blue:0.035,alpha:veil*0.6).setFill();bounds.fill()
        for edge in RecordingBar.Edge.allCases {
            let v=highlights[edge] ?? 0
            capsule(Self.targetRect(edge,in:workArea,highlight:v,topCenterX:topCenterX),fill:NSColor(white:0.98,alpha:veil*(0.4+0.4*v)),border:nil)
        }
        let r=NSRect(x:ghost.x-15,y:ghost.y-15,width:30,height:30)
        NSGraphicsContext.saveGraphicsState()
        let shadow=NSShadow();shadow.shadowBlurRadius=12;shadow.shadowOffset=NSSize(width:0,height:-2);shadow.shadowColor=NSColor(white:0,alpha:0.4);shadow.set()
        capsule(r,fill:.black,border:NSColor(white:0.2,alpha:1))
        NSGraphicsContext.restoreGraphicsState()
        // Yapper's own mark, white on the black disc.
        if let mark=YapperMark.white { mark.draw(in:NSRect(x:ghost.x-9,y:ghost.y-9,width:18,height:18)) }
    }
}

private extension NSRect { var center:NSPoint { NSPoint(x:midX,y:midY) } }
private func capsule(_ rect:NSRect,fill:NSColor,border:NSColor?,line:CGFloat=0.8,cornerRadius:CGFloat?=nil) {
    guard rect.width>0,rect.height>0 else{return}
    let radius=min(cornerRadius ?? .greatestFiniteMagnitude,min(rect.width,rect.height)/2)
    fill.setFill();NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
    if let border {
        let inset=rect.insetBy(dx:line/2,dy:line/2)
        guard inset.width>0,inset.height>0 else{return}
        let path=NSBezierPath(roundedRect:inset,xRadius:max(0,radius-line/2),yRadius:max(0,radius-line/2))
        border.setStroke();path.lineWidth=line;path.stroke()
    }
}
private func stroke(_ points:[NSPoint],color:NSColor,width:CGFloat) {
    guard let first=points.first else{return}
    let path=NSBezierPath();path.move(to:first);points.dropFirst().forEach { path.line(to:$0) }
    path.lineWidth=width;path.lineCapStyle = .round;path.lineJoinStyle = .round;color.setStroke();path.stroke()
}
private func drawText(_ text:String,center:NSPoint,font:NSFont) {
    let attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:NSColor.white]
    let size=(text as NSString).size(withAttributes:attributes)
    (text as NSString).draw(at:NSPoint(x:center.x-size.width/2,y:center.y-size.height/2),withAttributes:attributes)
}

/// Yapper's logo (the hand, Assets/YapperLogo.png) for the places that showed a stock symbol:
/// the menu bar item and the pill you drag.
enum YapperMark {
    private static let source: NSImage? = Bundle.main.image(forResource: "YapperLogo")
    /// The hand without the file's empty margin (it sits in the middle ~150 of 256 points).
    private static func drawHand(in rect: NSRect) {
        guard let source else { return }
        let scale = source.size.width / 256
        source.draw(in: rect, from: NSRect(x: 53 * scale, y: 50 * scale, width: 150 * scale, height: 150 * scale), operation: .sourceOver, fraction: 1)
    }
    /// A template image, so macOS draws it in the menu bar's own colour (light or dark).
    static let menuBar: NSImage? = {
        guard source != nil else { return NSImage(systemSymbolName: "hand.raised", accessibilityDescription: "Yapper") }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in drawHand(in: rect); return true }
        image.isTemplate = true
        image.accessibilityDescription = "Yapper"
        return image
    }()
    /// The mark in white, for dark surfaces.
    static let white: NSImage? = {
        guard source != nil else { return nil }
        return NSImage(size: NSSize(width: 36, height: 36), flipped: false) { rect in
            drawHand(in: rect)
            NSColor.white.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }()
}
