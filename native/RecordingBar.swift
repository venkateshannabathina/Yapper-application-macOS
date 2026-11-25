import AppKit

/// Independently implemented desktop overlay; no vendor artwork or code is bundled.
final class RecordingBar {
    enum Mode:Equatable {case resting,listening(handsFree:Bool),processing,message(String),preview}
    enum Edge:String {case bottom,left,right}
    private let meter:AudioLevelMeter
    private let window:BarPanel
    private let view:BarSurface
    private var timer:Timer?
    private var envelope=WaveformEnvelope()
    private var tick=0.0
    private var mode:Mode = .resting
    private var enabled=false
    private var suppressed=false
    private var moving=false
    private var edge=Edge(rawValue:UserDefaults.standard.string(forKey:"FlowDesk.RecordingBarEdge") ?? "bottom") ?? .bottom
    private var displayNumber:NSNumber?
    private var lastVisibleFrame:NSRect?
    private let primary:()->Void
    private let stop:()->Void
    private let cancel:()->Void

    init(meter:AudioLevelMeter,primary:@escaping()->Void,stop:@escaping()->Void,cancel:@escaping()->Void){
        self.meter=meter;self.primary=primary;self.stop=stop;self.cancel=cancel
        window=BarPanel(contentRect:NSRect(x:0,y:0,width:50,height:16),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.level = .floating;window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=true;window.hidesOnDeactivate=false
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle];window.isReleasedWhenClosed=false
        view=BarSurface(frame:window.contentView?.bounds ?? .zero);view.autoresizingMask=[.width,.height];window.contentView=view
        view.onPrimary={ [weak self] in self?.pressed() };view.onStop={ [weak self] in self?.finished() };view.onCancel={ [weak self] in self?.cancelled() }
        view.onDrag={ [weak self] point in self?.drag(to:point) };view.onDrop={ [weak self] point in self?.snap(to:point) }
    }
    deinit{timer?.invalidate();window.orderOut(nil)}
    func setEnabled(_ value:Bool){guard enabled != value else{return};enabled=value;refreshVisibility()}
    func suppress(_ value:Bool){guard suppressed != value else{return};suppressed=value;refreshVisibility()}
    func show(_ next:Mode){
        let changed=mode != next;mode=next
        if changed {if case .listening = next {envelope.clear()};view.mode=next;tick=0;refreshVisibility()}
        else if enabled && !suppressed && !window.isVisible {refreshVisibility()}
    }
    private func refreshVisibility(){
        timer?.invalidate();timer=nil
        guard enabled && !suppressed else{window.orderOut(nil);return}
        view.mode=mode;place(force:true)
        window.orderFrontRegardless()
        let interval:TimeInterval=mode == .resting ? 0.25:1.0/30.0
        let t=Timer(timeInterval:interval,repeats:true){[weak self] _ in self?.advance()}
        RunLoop.main.add(t,forMode:.common);timer=t
    }
    private func size()->NSSize {
        switch mode {
        case .resting:return NSSize(width:50,height:15)
        case .listening(let handsFree):return NSSize(width:handsFree ? 108:75,height:31)
        case .processing:return NSSize(width:76,height:29)
        case .message(let text):return NSSize(width:max(116,CGFloat(text.count*7+18)),height:31)
        case .preview:return NSSize(width:108,height:31)
        }
    }
    private func screen(at point:NSPoint)->NSScreen?{NSScreen.screens.first{$0.frame.contains(point)} ?? NSScreen.main}
    private func place(force:Bool=false){
        guard !moving,let screen=screen(at:NSEvent.mouseLocation) else{return}
        let number=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        guard force || number != displayNumber || lastVisibleFrame != screen.visibleFrame else{return};displayNumber=number;lastVisibleFrame=screen.visibleFrame
        let b=screen.visibleFrame;let s=size();let gap:CGFloat=6;let origin:NSPoint
        switch edge{
        case .bottom:origin=NSPoint(x:b.midX-s.width/2,y:b.minY+gap)
        case .left:origin=NSPoint(x:b.minX+gap,y:b.midY-s.height/2)
        case .right:origin=NSPoint(x:b.maxX-s.width-gap,y:b.midY-s.height/2)
        }
        window.setFrame(NSRect(origin:origin,size:s),display:true);view.needsDisplay=true
    }
    private func advance(){
        guard enabled && !suppressed else{return}
        place()
        switch mode{
        case .resting:return
        case .listening: view.waveform=envelope.advance(meter.sample())
        case .preview:tick+=1.0/30.0;view.waveform=envelope.advance(0.30+0.60*abs(sin(tick*6.5)*sin(tick*2.3)))
        case .processing:tick+=1.0/30.0;view.progress=tick
        case .message:return
        }
        view.needsDisplay=true
    }
    private func pressed(){switch mode{case .resting:primary();case .listening:stop();case .preview:show(.resting);default:break}}
    private func finished(){if mode == .preview {show(.resting)}else if case .listening = mode {stop()}}
    private func cancelled(){if mode == .preview {show(.resting)}else if case .listening = mode {cancel()}}
    private func drag(to point:NSPoint){guard mode == .resting else{return};moving=true;let s=window.frame.size;window.setFrameOrigin(NSPoint(x:point.x-s.width/2,y:point.y-s.height/2))}
    private func snap(to point:NSPoint){
        guard moving,let s=screen(at:point) else{moving=false;return};moving=false;let b=s.visibleFrame
        let distances:[(Edge,CGFloat)]=[(.bottom,abs(point.y-b.minY)),(.left,abs(point.x-b.minX)),(.right,abs(point.x-b.maxX))]
        edge=distances.min{$0.1<$1.1}?.0 ?? .bottom;UserDefaults.standard.set(edge.rawValue,forKey:"FlowDesk.RecordingBarEdge");place(force:true)
    }
}

private final class BarPanel:NSPanel {
    override var canBecomeKey:Bool{false}
    override var canBecomeMain:Bool{false}
}

private final class BarButton:NSButton {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
}

private final class BarSurface:NSView {
    var mode:RecordingBar.Mode = .resting {didSet{updateControls();needsDisplay=true}}
    var waveform=Array(repeating:0.0,count:11)
    var progress=0.0
    var onPrimary:()->Void={};var onStop:()->Void={};var onCancel:()->Void={}
    var onDrag:(NSPoint)->Void={_ in};var onDrop:(NSPoint)->Void={_ in}
    private var initial:NSPoint?
    private var dragged=false
    private let cancelButton=BarButton(frame:.zero)
    private let stopButton=BarButton(frame:.zero)
    override init(frame:NSRect){super.init(frame:frame);setup()}
    required init?(coder:NSCoder){super.init(coder:coder);setup()}
    private var interactive:Bool{if case .listening(let free)=mode{return free};return mode == .preview}
    private func setup(){
        setAccessibilityElement(true);setAccessibilityRole(.group);setAccessibilityLabel("Yapper recording bar")
        configure(cancelButton,symbol:"xmark",label:"Cancel recording",color:NSColor(white:0.45,alpha:1),action:#selector(cancelPressed))
        configure(stopButton,symbol:"stop.fill",label:"Finish recording",color:NSColor(red:0.96,green:0.40,blue:0.41,alpha:1),action:#selector(stopPressed))
        addSubview(cancelButton);addSubview(stopButton);updateControls()
    }
    private func configure(_ button:NSButton,symbol:String,label:String,color:NSColor,action:Selector){
        button.isBordered=false;button.bezelStyle = .regularSquare;button.image=NSImage(systemSymbolName:symbol,accessibilityDescription:label)?.withSymbolConfiguration(.init(pointSize:10,weight:.semibold));button.imagePosition = .imageOnly;button.contentTintColor = .white;button.toolTip=label;button.setAccessibilityLabel(label);button.target=self;button.action=action;button.wantsLayer=true;button.layer?.backgroundColor=color.cgColor;button.layer?.cornerRadius=9
    }
    private func updateControls(){
        cancelButton.isHidden = !interactive;stopButton.isHidden = !interactive
        let label:String
        switch mode{case .resting:label="Start hands-free dictation";case .listening:label="Listening";case .processing:label="Processing dictation";case .message(let text):label=text;case .preview:label="Recording bar preview"}
        setAccessibilityLabel(label);needsLayout=true
        toolTip=mode == .resting ? "Click to dictate · drag to move":nil
    }
    override func layout(){super.layout();let d:CGFloat=18;let y=(bounds.height-d)/2;cancelButton.frame=NSRect(x:6,y:y,width:d,height:d);stopButton.frame=NSRect(x:bounds.width-d-6,y:y,width:d,height:d)}
    @objc private func cancelPressed(){onCancel()}
    @objc private func stopPressed(){onStop()}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func mouseDown(with event:NSEvent){initial=NSEvent.mouseLocation;dragged=false}
    override func mouseDragged(with event:NSEvent){guard mode == .resting,let initial else{return};let p=NSEvent.mouseLocation;if hypot(p.x-initial.x,p.y-initial.y)>4 || dragged{dragged=true;onDrag(p)}}
    override func mouseUp(with event:NSEvent){if dragged{onDrop(NSEvent.mouseLocation)}else{onPrimary()};initial=nil;dragged=false}
    override func draw(_ dirtyRect:NSRect){
        super.draw(dirtyRect)
        let rect=bounds.insetBy(dx:0.8,dy:0.8);let path=NSBezierPath(roundedRect:rect,xRadius:rect.height/2,yRadius:rect.height/2)
        NSColor.black.setFill();path.fill();NSColor(red:0.29,green:0.28,blue:0.31,alpha:1).setStroke();path.lineWidth=1.2;path.stroke()
        switch mode {
        case .resting:
            for i in 0..<5 {let x=bounds.midX+CGFloat(i-2)*5;dot(x:x,y:bounds.midY,diameter:2.1,alpha:0.43)}
        case .listening,.preview:
            let available:CGFloat=interactive ? 44:49;let stride=available/CGFloat(waveform.count);let barWidth:CGFloat=2.1
            for (i,level) in waveform.enumerated(){let h=2.5+CGFloat(level)*18.5;let x=bounds.midX-available/2+CGFloat(i)*stride+(stride-barWidth)/2;let r=NSRect(x:x,y:bounds.midY-h/2,width:barWidth,height:h);NSColor(white:0.98,alpha:1).setFill();NSBezierPath(roundedRect:r,xRadius:barWidth/2,yRadius:barWidth/2).fill()}
        case .processing:
            for i in 0..<5 {let phase=progress*5.6-Double(i)*0.72;let a=0.28+0.72*max(0,sin(phase));dot(x:bounds.midX+CGFloat(i-2)*7,y:bounds.midY,diameter:3.0,alpha:a)}
        case .message(let text):
            let attributes:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:11,weight:.medium),.foregroundColor:NSColor.white];let s=(text as NSString).size(withAttributes:attributes);(text as NSString).draw(at:NSPoint(x:bounds.midX-s.width/2,y:bounds.midY-s.height/2),withAttributes:attributes)
        }
    }
    private func dot(x:CGFloat,y:CGFloat,diameter:CGFloat,alpha:Double){NSColor(white:1,alpha:CGFloat(alpha)).setFill();NSBezierPath(ovalIn:NSRect(x:x-diameter/2,y:y-diameter/2,width:diameter,height:diameter)).fill()}
}
