import AppKit

final class RecordingBar {
    enum Mode: Equatable { case resting, starting(handsFree: Bool), listening(handsFree: Bool), processing, message(String), preview }
    enum Edge: String, CaseIterable { case bottom, left, right, top }
    private enum DragPhase { case idle, dragging, returning }

    private let meter: AudioLevelMeter
    private let window = BarPanel()
    private let view = BarSurface(frame: .zero)
    private let dragWindow = BarPanel()
    private let dragView = BarDragSurface(frame: .zero)
    private let primary: () -> Void
    private let stop: () -> Void
    private let cancel: () -> Void
    private var timer: Timer?
    private var envelope = FlowBarEnvelope()
    private var mode: Mode = .resting
    private var enabled = false
    private var suppressed = false
    /// Where the bar is docked. Read once from its old FlowDesk-era key if the new one isn't set yet.
    static let edgeKey = "Yapper.RecordingBarEdge"
    private var edge = Edge(rawValue: (UserDefaults.standard.string(forKey: RecordingBar.edgeKey) ?? UserDefaults.standard.string(forKey: "FlowDesk.RecordingBarEdge")) ?? "bottom") ?? .bottom
    private var hoverBegan: TimeInterval?
    private var recordingBegan: TimeInterval = 0
    private var transition = BarTransition()
    private var tooltip: BarSurface.Tooltip?
    private var tooltipFrom = 0.0
    private var tooltipGoal = 0.0
    private var tooltipTime = 0.0
    private var processingBegan = 0.0
    private var processingSpinnerStarted = false
    private var deferredIdle = false
    private var dragPhase: DragPhase = .idle
    private var dragSince = 0.0
    private var dragPoint = NSPoint.zero
    private var dragOrigin = NSPoint.zero
    private var dragDestination = NSPoint.zero
    private var dragScreen: NSScreen?
    private var selectedEdge: Edge = .bottom
    private var selectedAt = 0.0
    private var targetStart = [Edge: Double]()
    private var dragOpacityAtRelease = 1.0

    init(meter: AudioLevelMeter, primary: @escaping () -> Void, stop: @escaping () -> Void,
         cancel: @escaping () -> Void) {
        self.meter=meter;self.primary=primary;self.stop=stop;self.cancel=cancel
        window.level = .floating
        dragWindow.level = .screenSaver
        window.contentView=view;dragWindow.contentView=dragView
        view.autoresizingMask=[.width,.height];dragView.autoresizingMask=[.width,.height]
        view.onAction={ [weak self] action in self?.perform(action) }
        view.onDrag={ [weak self] point in self?.drag(to:point) }
        view.onDrop={ [weak self] point in self?.drop(at:point) }
    }
    deinit { timer?.invalidate();window.orderOut(nil);dragWindow.orderOut(nil) }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var visible: Bool { enabled && !suppressed }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func setShortcutLabel(_ label: String) { view.shortcut=label;view.needsDisplay=true }
    func setEnabled(_ value: Bool) { guard value != enabled else{return};enabled=value;refreshVisibility() }
    func suppress(_ value: Bool) { guard value != suppressed else{return};suppressed=value;refreshVisibility() }

    func show(_ next: Mode) {
        guard next != mode || deferredIdle else { refreshVisibility();return }
        let time=now
        if next == .resting, mode == .processing, visible, !reduceMotion,
           time-processingBegan < BarMotion.processingDelay+BarMotion.resize {
            deferredIdle=true;return
        }
        deferredIdle=false
        let previous=mode
        mode=next;hoverBegan=nil;setTooltip(nil,at:time)
        if dragPhase != .idle { endDrag() }
        switch next {
        case .resting:
            if previous == .processing {
                var finished=transition.at(time)
                finished.spinner=0;finished.actions=0;finished.meterSpan=0.35
                transition.reset(to:finished,at:time)
            }
            animate(.idle,at:time)
        case .starting(let handsFree):
            recordingBegan=time;envelope.clear();beginRecordingAppearance(handsFree: handsFree, at: time)
        case .listening(let handsFree):
            if case .starting = previous {} else {
                recordingBegan=time;envelope.clear();beginRecordingAppearance(handsFree: handsFree, at: time)
            }
            animate(handsFree ? .recording : .hold,at:time,duration:0.150)
        case .preview:
            recordingBegan=time;envelope.clear();beginRecordingAppearance(handsFree:true,at:time)
        case .processing:
            processingBegan=time;processingSpinnerStarted=false
            tooltip=nil;tooltipGoal=0;tooltipFrom=0
            var dimmed=transition.goal
            dimmed.waveform=0.4;dimmed.microphone=0;dimmed.ring=0
            animate(dimmed,at:time)
        case .message(let text):
            animate(BarAppearance(length:max(116,Double(text.count*7+18)),thickness:30,darkness:1),at:time)
        }
        view.mode=next
        refreshVisibility()
    }

    private func animate(_ style: BarAppearance, at time: TimeInterval, duration: Double=BarMotion.resize) {
        transition.move(to:style,at:time,duration:reduceMotion ? 0 : duration)
    }
    private func beginRecordingAppearance(handsFree: Bool, at time: TimeInterval) {
        tooltip=nil;tooltipFrom=0;tooltipGoal=0
        var start=transition.at(time)
        start.microphone=0;start.ring=0;start.waveform=1;start.meterSpan=1
        transition.reset(to:start,at:time)
        animate(handsFree ? .recording:.hold,at:time,duration:0.150)
    }
    private func tooltipAlpha(at time: TimeInterval) -> Double {
        BarMotion.mix(tooltipFrom,tooltipGoal,BarMotion.ease((time-tooltipTime)/(reduceMotion ? 0.001:BarMotion.tooltip)))
    }
    private func setTooltip(_ next: BarSurface.Tooltip?, at time: TimeInterval) {
        if next == nil && tooltipGoal == 0 { return }
        if next == tooltip && tooltipGoal == 1 { return }
        tooltipFrom=tooltipAlpha(at:time);tooltipTime=time
        if let next { tooltip=next;tooltipGoal=1 } else { tooltipGoal=0 }
    }

    private func refreshVisibility() {
        guard visible else {
            timer?.invalidate();timer=nil
            hoverBegan=nil;tooltip=nil;tooltipFrom=0;tooltipGoal=0
            if mode == .resting { transition.reset(to:.idle,at:now) }
            view.resetGesture()
            endDrag();window.orderOut(nil);return
        }
        if !window.isVisible {
            place(on:screen(at:NSEvent.mouseLocation))
            window.orderFrontRegardless()
        }
        if timer == nil {
            let timer=Timer(timeInterval:BarMotion.frameInterval,repeats:true) { [weak self] _ in self?.advance() }
            RunLoop.main.add(timer,forMode:.common);self.timer=timer
        }
        advance()
    }
    private func screen(at point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }
    private func place(on screen: NSScreen?) {
        guard let screen else{return}
        let b=BarDragSurface.workArea(for:screen)
        let size: NSSize, origin: NSPoint
        switch edge {
        case .bottom:
            size=NSSize(width:min(520,b.width),height:110)
            origin=NSPoint(x:b.midX-size.width/2,y:b.minY+13)
        case .top:
            size=NSSize(width:min(520,screen.frame.width),height:110)
            origin=NSPoint(x:screen.frame.midX-size.width/2,y:b.maxY-size.height-5)
        case .left:
            size=NSSize(width:200,height:min(520,b.height))
            origin=NSPoint(x:b.minX+5,y:b.midY-size.height/2)
        case .right:
            size=NSSize(width:200,height:min(520,b.height))
            origin=NSPoint(x:b.maxX-size.width-5,y:b.midY-size.height/2)
        }
        let frame=NSRect(origin:origin,size:size)
        view.edge=edge
        if window.frame != frame { window.setFrame(frame,display:true);view.needsDisplay=true }
    }

    private func advance() {
        guard visible else{return}
        let time=now
        if deferredIdle, time-processingBegan >= BarMotion.processingDelay+BarMotion.resize { show(.resting);return }
        if mode == .processing, !processingSpinnerStarted, time-processingBegan >= (reduceMotion ? 0:BarMotion.processingDelay) {
            processingSpinnerStarted=true
            animate(.processing,at:time)
        }
        if dragPhase != .idle { advanceDrag(at:time);return }
        let mouse=NSEvent.mouseLocation
        if !view.pressed && hoverBegan == nil { place(on:screen(at:mouse)) }
        let local=window.convertPoint(fromScreen:mouse)
        view.visualStyle=transition.at(time)
        let inside=view.interactionContains(local)
        if mode == .resting {
            let canHover=hoverBegan != nil ? inside : transition.settled(at:time) && view.idleContains(local)
            if canHover || view.pressed {
                if hoverBegan == nil { hoverBegan=time;animate(.hover,at:time) }
                if let began=hoverBegan, time-began >= BarMotion.resize {
                    setTooltip(view.action(at:local) == .secondary ? .secondary : .dictate,at:time)
                }
            } else if hoverBegan != nil {
                hoverBegan=nil;tooltip=nil;tooltipGoal=0;tooltipFrom=0
                var collapsed=transition.at(time)
                collapsed.microphone=0;collapsed.ring=0;collapsed.darkness=1
                transition.reset(to:collapsed,at:time)
                animate(.idle,at:time)
            }
        } else if interactiveRecording {
            switch view.action(at:local) {
            case .finish: setTooltip(.finish,at:time)
            case .cancel: setTooltip(.cancel,at:time)
            default: setTooltip(nil,at:time)
            }
        }
        let activeTime=max(0,time-recordingBegan)
        switch mode {
        case .listening: view.heights=envelope.advance(meter.sample(),time:activeTime)
        case .preview:
            let sample=0.16+0.45*abs(sin(activeTime*4.8)*sin(activeTime*2.1))
            view.heights=envelope.advance(sample,time:activeTime)
        case .starting: view.heights=FlowBarEnvelope.floorHeights
        default: break // Processing freezes the existing bars.
        }
        view.visualStyle=transition.at(time)
        switch mode {
        case .starting(let free), .listening(let free):
            if free { view.visualStyle.actions=reduceMotion ? 1:BarMotion.growth((activeTime-0.033)/BarMotion.resize) }
        case .preview: view.visualStyle.actions=reduceMotion ? 1:BarMotion.growth((activeTime-0.033)/BarMotion.resize)
        default: break
        }
        if case .starting = mode { view.meterBrightness=0.4 }
        else { view.meterBrightness=activeTime < 0.50 && mode != .processing ? 0.4:1 }
        view.progress=time-processingBegan
        view.nudge=hoverBegan.map { reduceMotion ? BarMotion.Nudge(dot:1) : BarMotion.ringNudge(time-$0) } ?? BarMotion.Nudge()
        view.tooltipAlpha=tooltipAlpha(at:time);view.tooltip=tooltip
        if tooltipGoal == 0 && view.tooltipAlpha < 0.001 { tooltip=nil;view.tooltip=nil }
        let hit=mode == .resting && hoverBegan == nil
            ? transition.settled(at:time) && view.idleContains(local)
            : view.interactionContains(local)
        window.ignoresMouseEvents = !view.pressed && !hit
        view.updateDrawing()
    }
    private var interactiveRecording: Bool {
        if case .listening(let handsFree)=mode { return handsFree }
        return mode == .preview
    }
    private func perform(_ action: BarSurface.Action) {
        switch mode {
        case .resting: if action == .secondary || action == .primary { primary() }
        case .starting: if action == .cancel || action == .finish { cancel() }
        case .listening:
            if action == .cancel { cancel() } else if action == .finish || action == .primary { stop() }
        case .preview:
            if action == .finish {
                show(.processing)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.30) { [weak self] in
                    guard self?.mode == .processing else{return};self?.show(.resting)
                }
            } else if action == .cancel || action == .primary { show(.resting) }
        default: break
        }
    }

    private func selection(at time: TimeInterval) -> [Edge: Double] {
        let t=BarMotion.ease((time-selectedAt)/BarMotion.target)
        return Dictionary(uniqueKeysWithValues:Edge.allCases.map { e in
            (e,BarMotion.mix(targetStart[e] ?? 0,e == selectedEdge ? 1:0,t))
        })
    }
    private func drag(to point: NSPoint) {
        guard mode == .resting,dragPhase != .returning,let screen=screen(at:point) else{return}
        let time=now
        if dragPhase == .idle {
            dragPhase = .dragging;dragSince=time;view.hiddenForDrag=true;view.needsDisplay=true
            tooltip=nil;tooltipGoal=0;tooltipFrom=0
            selectedEdge=edge;selectedAt=time;targetStart=[edge:1]
        }
        dragScreen=screen
        if dragWindow.frame != screen.frame { dragWindow.setFrame(screen.frame,display:true) }
        let area=BarDragSurface.workArea(for:screen)
        dragView.workArea=area.offsetBy(dx:-screen.frame.minX,dy:-screen.frame.minY)
        dragView.topCenterX=screen.frame.width/2
        dragPoint=point
        let chosen=BarDragSurface.nearest(to:point,in:area,topCenterX:screen.frame.midX)
        if chosen != selectedEdge {
            targetStart=selection(at:time);selectedAt=time;selectedEdge=chosen
        }
        advanceDrag(at:time)
        if !dragWindow.isVisible { dragWindow.orderFrontRegardless() }
    }
    private func drop(at point: NSPoint) {
        guard dragPhase == .dragging,let screen=dragScreen else{return}
        let time=now
        let area=BarDragSurface.workArea(for:screen)
        let chosen=BarDragSurface.nearest(to:point,in:area,topCenterX:screen.frame.midX)
        if chosen != selectedEdge { targetStart=selection(at:time);selectedAt=time;selectedEdge=chosen }
        dragOrigin=point;dragDestination=BarDragSurface.anchor(selectedEdge,in:area,topCenterX:screen.frame.midX)
        dragOpacityAtRelease=BarMotion.easeIn((time-dragSince)/BarMotion.veilIn)
        dragSince=time;dragPhase = .returning
        advanceDrag(at:time)
    }
    private func advanceDrag(at time: TimeInterval) {
        guard let screen=dragScreen else { endDrag();return }
        let elapsed=time-dragSince
        var ghost=dragPoint
        switch dragPhase {
        case .idle: return
        case .dragging: dragView.veil=BarMotion.easeIn(elapsed/BarMotion.veilIn)
        case .returning:
            if elapsed >= BarMotion.snap || reduceMotion {
                edge=selectedEdge;UserDefaults.standard.set(edge.rawValue,forKey:Self.edgeKey);UserDefaults.standard.removeObject(forKey:"FlowDesk.RecordingBarEdge")
                hoverBegan=nil;transition.reset(to:.idle,at:time);view.visualStyle = .idle
                place(on:screen);endDrag();window.ignoresMouseEvents=true;return
            }
            dragView.veil=dragOpacityAtRelease*(1-BarMotion.easeOut(elapsed/BarMotion.veilOut))
            let t=BarMotion.returning(elapsed/BarMotion.snap)
            ghost=NSPoint(x:BarMotion.mix(dragOrigin.x,dragDestination.x,t),y:BarMotion.mix(dragOrigin.y,dragDestination.y,t))
        }
        dragView.ghost=NSPoint(x:ghost.x-screen.frame.minX,y:ghost.y-screen.frame.minY)
        dragView.highlights=selection(at:time);dragView.needsDisplay=true
    }
    private func endDrag() {
        dragPhase = .idle;dragScreen=nil;dragWindow.orderOut(nil);view.hiddenForDrag=false;view.needsDisplay=true
    }
}

private final class BarPanel: NSPanel {
    init() {
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isOpaque=false;backgroundColor = .clear;hasShadow=false;hidesOnDeactivate=false
        collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        isReleasedWhenClosed=false;ignoresMouseEvents=true
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
