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
    /// The ring's red button: Live dictate on or off.
    private let live: () -> Void
    /// The teleprompter button, left of the mic: opens or closes the prompter.
    private let teleprompter: () -> Void
    /// The pill on screen (nil while it's hidden): the prompter grows out of it and melts back in.
    var pillScreenRect: NSRect? {
        guard visible, window.isVisible else { return nil }
        return window.convertToScreen(view.convert(view.bodyRect,to:nil))
    }
    private var timer: Timer?
    private var tickInterval = BarMotion.frameInterval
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
    // The island: a notice opens the resting pill into a bubble (IslandNotice.swift).
    private var notices = NoticeQueue()
    /// When the current notice's content appeared, and how long it waits before fading in.
    private var noticeShown = 0.0
    private var noticeDelay = 0.0
    /// When the bubble starts folding; hovering it pushes this back.
    private var noticeCloses = 0.0
    /// When folding began, while the bubble folds back into the pill.
    private var noticeFolding: TimeInterval?
    private var noticeResume: DispatchWorkItem?
    static let noticeOpening = 0.55
    static let noticeFolding = 0.32
    // Live dictate: the pill is red while it's on, and blinks twice as it starts.
    private var liveOn = false
    private var liveBlinkSince: TimeInterval?
    private var tintFrom = 0.0
    private var tintGoal = 0.0
    private var tintTime = 0.0

    init(meter: AudioLevelMeter, primary: @escaping () -> Void, stop: @escaping () -> Void,
         cancel: @escaping () -> Void, live: @escaping () -> Void = {}, teleprompter: @escaping () -> Void = {}) {
        self.meter=meter;self.primary=primary;self.stop=stop;self.cancel=cancel;self.live=live;self.teleprompter=teleprompter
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
    /// A notice shows even with the bar turned off: the pill appears for it, then goes.
    private var visible: Bool { (enabled || notices.showing != nil) && !suppressed }
    /// The pill can open for a notice: it rests, with no recording, processing or message on it.
    private var free: Bool { mode == .resting && !deferredIdle && !suppressed && dragPhase == .idle && !blinking(at:now) }

    /// Live dictate on or off. On, the pill turns red and blinks twice; Live's notice opens after.
    func setLive(_ on: Bool) {
        guard on != liveOn else{return}
        liveOn=on
        let time=now
        liveBlinkSince=on && visible && !reduceMotion ? time:nil
        if on { resumeNotices(after:Self.blinkLength+0.05) }
        refreshVisibility()
    }
    /// Lights the teleprompter button while the prompter is open.
    func setTeleprompter(_ on: Bool) {
        guard on != view.teleprompterOn else{return}
        view.teleprompterOn=on
        view.updateDrawing()
        refreshVisibility()
    }
    /// Red, off, red, off, red: two blinks, then it stays red.
    static let blinkLength = 0.84
    static func blink(_ elapsed: Double) -> Double {
        BarMotion.keyframes(BarMotion.clamp(elapsed/blinkLength),
                            [(0,0),(0.14,1),(0.36,0.12),(0.57,1),(0.79,0.12),(1,1)],curve:BarMotion.ease)
    }
    private func blinking(at time: TimeInterval) -> Bool {
        liveBlinkSince.map { time-$0 < Self.blinkLength } ?? false
    }
    /// How red the pill is now: the blink, then a short fade whenever the goal changes (a notice's
    /// bubble is black; Live off fades the red away).
    private func liveTint(at time: TimeInterval) -> Double {
        let goal=liveOn && notices.showing == nil ? 1.0:0.0
        if let since=liveBlinkSince, time-since < Self.blinkLength { tintFrom=goal;tintGoal=goal;return Self.blink(time-since) }
        if goal != tintGoal { tintFrom=BarMotion.mix(tintFrom,tintGoal,BarMotion.ease((time-tintTime)/0.2));tintGoal=goal;tintTime=time }
        return reduceMotion ? goal:BarMotion.mix(tintFrom,tintGoal,BarMotion.ease((time-tintTime)/0.2))
    }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func setShortcutLabel(_ label: String) { view.shortcut=label;view.needsDisplay=true }
    func setEnabled(_ value: Bool) { guard value != enabled else{return};enabled=value;refreshVisibility() }
    func suppress(_ value: Bool) {
        guard value != suppressed else{return}
        suppressed=value
        if value { cutNotice() } else { resumeNotices(after:0.4) }
        refreshVisibility()
    }

    /// The pill opens into a bubble for the notice, holds it, then folds back. While the pill is busy
    /// (a recording, processing, a message) the notice waits until it rests (NoticeQueue).
    func notify(_ notice: IslandNotice) {
        let time=now
        switch notices.offer(notice,at:time,free:free) {
        case .show: open(notice,at:time,replacing:false)
        case .replace: open(notice,at:time,replacing:noticeFolding == nil)
        case .wait, .drop: break
        }
    }
    /// Folds the open notice away now.
    func dismissNotice() { if notices.showing != nil,noticeFolding == nil { fold(at:now) } }

    /// The open bubble for each dock: the island's size, upright. On a side dock the pill grows
    /// outward from the edge, so the bubble's length runs along the edge and it is one row tall.
    static func bubble(_ edge: Edge) -> BarAppearance {
        let size=IslandNotice.size, alongEdge=edge == .bottom || edge == .top
        return BarAppearance(length:alongEdge ? size.width:size.height,thickness:alongEdge ? size.height:size.width,darkness:1)
    }
    private func open(_ notice: IslandNotice,at time: TimeInterval,replacing: Bool) {
        NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,
                             userInfo:[.announcement:notice.announcement,.priority:NSAccessibilityPriorityLevel.high.rawValue])
        noticeResume?.cancel()
        // A replacement fades straight in; a fresh notice waits for the pill to grow around it.
        noticeShown=time;noticeDelay=replacing ? 0:0.08
        noticeFolding=nil;noticeCloses=time+notice.duration
        hoverBegan=nil;tooltip=nil;tooltipGoal=0;tooltipFrom=0
        if !window.isVisible { transition.reset(to:.idle,at:time) }
        view.notice=notice
        transition.move(to:Self.bubble(edge),at:time,duration:reduceMotion ? 0:Self.noticeOpening,curve:.spring)
        refreshVisibility()
    }
    private func fold(at time: TimeInterval) {
        noticeFolding=time
        transition.move(to:.idle,at:time,duration:reduceMotion ? 0:Self.noticeFolding,curve:.ease)
    }
    /// A recording (or the recovery panel) takes the pill: the notice goes at once.
    private func cutNotice() {
        guard notices.showing != nil else{return}
        notices.finish();noticeFolding=nil;view.notice=nil;view.noticeHover=false
    }
    private func resumeNotices(after delay: TimeInterval) {
        noticeResume?.cancel()
        let work=DispatchWorkItem { [weak self] in
            guard let self,self.notices.showing == nil else{return}
            if let since=self.liveBlinkSince,self.blinking(at:self.now) {
                self.resumeNotices(after:Self.blinkLength-(self.now-since)+0.05);return
            }
            guard self.free,let next=self.notices.resume(at:self.now) else{return}
            self.open(next,at:self.now,replacing:false)
        }
        noticeResume=work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    /// Holds the bubble open while the pointer is on it, then folds it. True once it has folded.
    private func advanceNotice(at time: TimeInterval,pointer local: NSPoint) -> Bool {
        if let folding=noticeFolding {
            guard time-folding >= (reduceMotion ? 0:Self.noticeFolding) else{return false}
            cutNotice();transition.reset(to:.idle,at:time)
            resumeNotices(after:0.25)
            return true
        }
        if view.interactionContains(local) { noticeCloses=max(noticeCloses,time+1.2) }
        view.noticeHover=view.action(at:local) == .noticeButton
        if time >= noticeCloses,!view.pressed { fold(at:time) }
        return false
    }
    private func noticeAlpha(at time: TimeInterval) -> Double {
        if reduceMotion { return noticeFolding == nil ? 1:0 }
        if let folding=noticeFolding { return IslandNotice.contentAlpha(folding:time-folding) }
        return IslandNotice.contentAlpha(opening:time-noticeShown,delay:noticeDelay)
    }

    /// Shows a short note on the bar ("Didn't catch that"), then returns it to rest, unless
    /// something else (a new dictation) has taken the bar over in the meantime.
    /// A short message on the pill. `restoring` goes back to what the pill showed before
    /// (a dictation still processing) instead of resting.
    func flash(_ text: String, for seconds: Double = 1.8, restoring: Bool = false) {
        let before = restoring ? mode : .resting
        show(.message(text))
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds) { [weak self] in
            guard let self, self.mode == .message(text) else{return}
            self.show(before)
        }
    }

    func show(_ next: Mode) {
        guard next != mode || deferredIdle else { refreshVisibility();return }
        let time=now
        if next == .resting, mode == .processing, visible, !reduceMotion,
           time-processingBegan < BarMotion.processingDelay+BarMotion.resize {
            deferredIdle=true;return
        }
        deferredIdle=false
        if next != .resting { cutNotice() } else { resumeNotices(after:0.4) }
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
            // The text is always upright, so on a side dock the bar grows outward from the edge.
            let width=BarSurface.messageWidth(text)
            let alongEdge=edge == .bottom || edge == .top
            animate(BarAppearance(length:alongEdge ? width:30,thickness:alongEdge ? 30:width,darkness:1),at:time)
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
        if timer == nil { tick(every:BarMotion.frameInterval) }
        advance()
    }
    /// Animating, the bar redraws every frame. At rest it only watches for the pointer, which
    /// 20 checks a second does without keeping the Mac awake 60 times a second for nothing.
    private func tick(every interval: TimeInterval) {
        guard timer == nil || interval != tickInterval else{return}
        timer?.invalidate()
        tickInterval=interval
        let timer=Timer(timeInterval:interval,repeats:true) { [weak self] _ in self?.advance() }
        RunLoop.main.add(timer,forMode:.common);self.timer=timer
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
            // Wide enough for a notice's bubble, which grows outward from the edge.
            size=NSSize(width:380,height:min(520,b.height))
            origin=NSPoint(x:b.minX+5,y:b.midY-size.height/2)
        case .right:
            size=NSSize(width:380,height:min(520,b.height))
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
        if dragPhase != .idle { tick(every:BarMotion.frameInterval);advanceDrag(at:time);return }
        let mouse=NSEvent.mouseLocation
        if !view.pressed && hoverBegan == nil && notices.showing == nil { place(on:screen(at:mouse)) }
        let local=window.convertPoint(fromScreen:mouse)
        view.visualStyle=transition.at(time)
        let inside=view.interactionContains(local)
        if notices.showing != nil {
            if advanceNotice(at:time,pointer:local) { refreshVisibility();return }
        } else if mode == .resting {
            let canHover=hoverBegan != nil ? inside : transition.settled(at:time) && view.idleContains(local)
            if canHover || view.pressed {
                if hoverBegan == nil { hoverBegan=time;animate(.hover,at:time) }
                if let began=hoverBegan, time-began >= BarMotion.resize {
                    let pointed=view.action(at:local)
                    setTooltip(pointed == .secondary ? .secondary : pointed == .teleprompter ? .teleprompter : .dictate,at:time)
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
        view.noticeAlpha=noticeAlpha(at:time);view.noticeTime=time-noticeShown
        view.liveTint=liveTint(at:time)
        view.tooltipAlpha=tooltipAlpha(at:time);view.tooltip=tooltip
        if tooltipGoal == 0 && view.tooltipAlpha < 0.001 { tooltip=nil;view.tooltip=nil }
        let hit=notices.showing == nil && mode == .resting && hoverBegan == nil
            ? transition.settled(at:time) && view.idleContains(local)
            : view.interactionContains(local)
        let ignore = !view.pressed && !hit
        if window.ignoresMouseEvents != ignore { window.ignoresMouseEvents=ignore }
        view.updateDrawing()
        // A notice, Live's blink and the red fading in or out animate while the pill rests.
        let resting=mode == .resting && hoverBegan == nil && !view.pressed && !deferredIdle
            && tooltip == nil && transition.settled(at:time)
            && notices.showing == nil && !blinking(at:time) && time-tintTime >= 0.2
        tick(every:resting ? 1.0/20 : BarMotion.frameInterval)
    }
    private var interactiveRecording: Bool {
        if case .listening(let handsFree)=mode { return handsFree }
        return mode == .preview
    }
    private func perform(_ action: BarSurface.Action) {
        // While a notice is open, a click folds it (and runs its button first).
        if let notice=notices.showing {
            if action == .noticeButton { notice.buttonAction?() }
            if action != .none { dismissNotice() }
            return
        }
        switch mode {
        case .resting:
            if action == .secondary { live() } else if action == .teleprompter { teleprompter() } else if action == .primary { primary() }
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
        guard mode == .resting,notices.showing == nil,dragPhase != .returning,let screen=screen(at:point) else{return}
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
