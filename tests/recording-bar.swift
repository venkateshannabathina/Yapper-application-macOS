import AppKit
import CoreText

@main struct RecordingBarCheck {
    static func main() throws {
        _ = NSApplication.shared
        let font=URL(fileURLWithPath:"native/Assets/Figtree.ttf")
        CTFontManagerRegisterFontsForURL(font as CFURL,.process,nil)
        assert(NSFont(name:"Figtree-Regular",size:14) != nil)
        var motion=BarTransition()
        motion.move(to:.hover,at:1)
        assert(motion.at(1) == .idle)
        assert(abs(motion.at(1.1).length-50)<0.0001)
        assert(motion.at(1.05).length>47)
        let before=motion.at(1.06)
        motion.move(to:.recording,at:1.06,duration:0.15)
        assert(motion.at(1.06) == before)
        assert(abs(motion.at(1.21).length-102.5)<0.0001)
        motion.move(to:.processing,at:1.21)
        assert(abs(motion.at(1.31).length-84)<0.0001)
        motion.move(to:.idle,at:1.31)
        assert(abs(motion.at(1.41).thickness-8)<0.0001)

        let surface=BarSurface(frame:NSRect(x:0,y:0,width:200,height:200))
        assert(surface.bodyRect.size == NSSize(width:40,height:8))
        surface.visualStyle = .hover
        assert(surface.bodyRect.size == NSSize(width:50,height:30))
        assert(surface.ringRect.size == NSSize(width:30,height:30))
        assert(surface.ringRect.minX-surface.bodyRect.maxX == 2)
        assert(surface.tooltipRect(.dictate).size == NSSize(width:93,height:34))
        assert(surface.tooltipRect(.dictate).minY-surface.bodyRect.maxY == 4)
        assert(surface.action(at:NSPoint(x:surface.ringRect.midX,y:surface.ringRect.midY)) == .secondary)
        assert(!surface.interactionContains(NSPoint(x:10,y:180)))
        surface.visualStyle = .recording
        assert(surface.bodyRect.size == NSSize(width:102.5,height:30))
        assert(surface.leftButton.size == NSSize(width:18,height:18))
        assert(surface.action(at:NSPoint(x:surface.leftButton.midX,y:surface.leftButton.midY)) == .cancel)
        assert(surface.action(at:NSPoint(x:surface.rightButton.midX,y:surface.rightButton.midY)) == .finish)
        for edge in [RecordingBar.Edge.left,.right] {
            surface.edge=edge
            surface.visualStyle = .hover
            assert(surface.bodyRect.size == NSSize(width:30,height:50))
            assert(surface.ringRect.maxY<surface.bodyRect.minY)
            assert(surface.tooltipRect(.dictate).width == 93)
            surface.visualStyle = .recording
            assert(surface.bodyRect.size == NSSize(width:30,height:102.5))
        }
        surface.edge = .top
        surface.visualStyle = .idle
        let top=surface.bodyRect.maxY
        assert(top == surface.bounds.maxY-1)
        assert(surface.idleContains(NSPoint(x:surface.bodyRect.midX,y:surface.bodyRect.midY)))
        surface.visualStyle = .hover
        assert(surface.bodyRect.size == NSSize(width:50,height:30))
        assert(surface.bodyRect.maxY==top)
        assert(surface.tooltipRect(.dictate).maxY == surface.bodyRect.minY-4)
        assert(surface.ringRect.minX-surface.bodyRect.maxX==2)
        let ringCenter=surface.ringRect.midY
        surface.nudge=BarMotion.ringNudge(0.22*BarMotion.nudge)
        assert(abs(surface.ringRect.midY-(ringCenter-6))<0.001)
        assert(surface.bounds.contains(surface.ringRect))
        surface.nudge=BarMotion.Nudge()
        surface.visualStyle = .recording
        assert(surface.bodyRect.size==NSSize(width:102.5,height:30))
        assert(surface.bodyRect.maxY==top)
        assert(surface.tooltipRect(.finish).maxY == surface.bodyRect.minY-4)
        assert(surface.action(at:NSPoint(x:surface.leftButton.midX,y:surface.leftButton.midY)) == .cancel)
        assert(surface.action(at:NSPoint(x:surface.rightButton.midX,y:surface.rightButton.midY)) == .finish)
        let screen=NSRect(x:0,y:0,width:1470,height:900)
        assert(BarDragSurface.nearest(to:NSPoint(x:20,y:420),in:screen) == .left)
        assert(BarDragSurface.nearest(to:NSPoint(x:1450,y:420),in:screen) == .right)
        assert(BarDragSurface.nearest(to:NSPoint(x:735,y:20),in:screen) == .bottom)
        assert(BarDragSurface.nearest(to:NSPoint(x:735,y:880),in:screen) == .top)
        let safe=BarDragSurface.workArea(visible:screen,frame:screen,safeTopInset:32)
        assert(safe.maxY==868)
        let shifted=NSRect(x:80,y:0,width:1390,height:868)
        let target=BarDragSurface.targetRect(.top,in:shifted,highlight:1,topCenterX:735)
        assert(target.midX==735 && target.maxY<safe.maxY)
        assert(abs(target.width-133.92)<0.001 && abs(target.height-92.88)<0.001)
        assert(BarDragSurface.targetRect(.bottom,in:screen,highlight:0).size == NSSize(width:124,height:86))
        assert(abs(BarDragSurface.targetRect(.left,in:screen,highlight:1).height-133.92)<0.001)
        assert(abs(BarMotion.ringNudge(3.2*0.22).lift-6)<0.001)
        assert(abs(BarMotion.ringNudge(3.2*0.18).height-0.90)<0.001)
        assert(abs(BarMotion.ringNudge(3.2*0.24).dot-1.35)<0.001)
        assert(BarMotion.ringNudge(3.2).dot==1)
        // The island: the pill springs open into a bubble for a notice, on every dock.
        var opening=BarTransition()
        opening.move(to:RecordingBar.bubble(.bottom),at:0,duration:RecordingBar.noticeOpening,curve:.spring)
        let peak=stride(from:0.0,through:0.55,by:0.005).map { opening.at($0).length }.max() ?? 0
        let wide=IslandNotice.size.width
        assert(peak>wide*1.04 && peak<wide*1.08)
        assert(abs(opening.at(RecordingBar.noticeOpening).length-wide)<0.0001)
        // The pill grows from 30 to the banner's height exactly as Figma's island grows 38 → 86.
        assert(abs(RecordingBar.bubble(.bottom).thickness/BarAppearance.recording.thickness-86.0/38)<0.0001)
        let switchBack=IslandNotice(layout:.moved(symbol:"laptopcomputer",line:"Moved to MacBook Air Speakers",undo:{}),
                                    announcement:"Sound now on MacBook Air Speakers")
        let island=BarSurface(frame:NSRect(x:0,y:0,width:520,height:110))
        island.visualStyle=RecordingBar.bubble(.bottom);island.notice=switchBack;island.noticeAlpha=1
        func same(_ a: NSSize,_ b: NSSize) -> Bool { abs(a.width-b.width)<0.001 && abs(a.height-b.height)<0.001 }
        assert(same(island.bodyRect.size,IslandNotice.size) && abs(island.bodyRect.minY-1)<0.001)
        assert(same(island.noticeRect.size,island.bodyRect.size) && abs(island.noticeRect.midX-island.bodyRect.midX)<0.001)
        let button=switchBack.buttonRect(in:island.noticeRect)!
        assert(island.bodyRect.contains(button))
        assert(island.action(at:NSPoint(x:button.midX,y:button.midY)) == .noticeButton)
        assert(island.action(at:NSPoint(x:island.bodyRect.minX+30,y:island.bodyRect.midY)) == .notice)
        assert(island.action(at:NSPoint(x:island.bodyRect.midX,y:island.bodyRect.maxY+20)) == .none)
        assert(island.interactionContains(NSPoint(x:island.bodyRect.minX+30,y:island.bodyRect.midY)))
        for edge in [RecordingBar.Edge.left,.right] {
            // Side docks: the bubble grows outward from the edge and stays one upright row.
            island.edge=edge;island.frame=NSRect(x:0,y:0,width:380,height:300)
            island.visualStyle=RecordingBar.bubble(edge)
            assert(same(island.bodyRect.size,IslandNotice.size))
            assert(edge == .left ? abs(island.bodyRect.minX-1)<0.001 : abs(island.bodyRect.maxX-379)<0.001)
            assert(island.bounds.contains(island.bodyRect))
        }
        island.edge = .top;island.frame=NSRect(x:0,y:0,width:520,height:110);island.visualStyle=RecordingBar.bubble(.top)
        assert(abs(island.bodyRect.maxY-109)<0.001 && same(island.bodyRect.size,IslandNotice.size))
        island.notice=nil
        assert(island.action(at:NSPoint(x:island.bodyRect.midX,y:island.bodyRect.midY)) == .primary)
        // Live dictate's blink: red, off, red, off, red, and it stays red.
        assert(RecordingBar.blink(0) == 0 && RecordingBar.blink(RecordingBar.blinkLength) == 1)
        let wave=stride(from:0.0,through:RecordingBar.blinkLength,by:0.01).map(RecordingBar.blink)
        let dips=zip(wave.dropFirst(),zip(wave,wave.dropFirst(2))).filter { b,ac in b<ac.0 && b<ac.1 && b<0.3 }.count
        assert(dips == 2)
        assert(surface.tooltipRect(.secondary).width >= 80)
        print("PASS recording bar: geometry, reversible transitions, all four docks, notch safe area, nudge keyframes, island bubble, Live dictate")

        if CommandLine.arguments.count > 1 && !CommandLine.arguments[1].hasPrefix("--") {
            let folder=URL(fileURLWithPath:CommandLine.arguments[1])
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try renderReferenceSamples(folder)
        }
        if CommandLine.arguments.contains("--window-smoke") { checkWindow() }
    }

    static func checkWindow() {
        guard let screen=NSScreen.main else { fatalError("The native window check requires a display") }
        let defaults=UserDefaults.standard,key="Yapper.RecordingBarEdge"
        let original=defaults.object(forKey:key)
        defaults.set("bottom",forKey:key)
        defer {
            if let original { defaults.set(original,forKey:key) } else { defaults.removeObject(forKey:key) }
        }
        var started=0,stopped=0,cancelled=0,lived=0
        let bar=RecordingBar(meter:AudioLevelMeter(),primary:{started+=1},stop:{stopped+=1},
                             cancel:{cancelled+=1},live:{lived+=1})
        func wait(_ seconds:Double) { RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds)) }
        bar.setEnabled(true)
        defer { bar.setEnabled(false) }
        let panel=NSApp.windows.first { $0.contentView is BarSurface }!
        let surface=panel.contentView as! BarSurface
        assert(panel.isVisible && !panel.canBecomeKey && !panel.canBecomeMain)
        // The body starts Hands-free; the ring's red button is Live dictate.
        surface.onAction(.primary);surface.onAction(.secondary)
        assert(started==1 && lived==1)
        bar.show(.starting(handsFree:true))
        wait(0.16)
        bar.show(.listening(handsFree:true))
        wait(0.52)
        assert(surface.visualStyle == .recording && surface.heights.count == 10)
        surface.onAction(.cancel);surface.onAction(.finish)
        assert(cancelled==1 && stopped==1)
        bar.show(.processing)
        wait(0.30)
        assert(surface.visualStyle == .processing)
        bar.show(.resting)
        wait(0.15)
        assert(surface.mode == .resting && surface.visualStyle.spinner == 0)
        for edge in [RecordingBar.Edge.left,.right,.bottom,.top] {
            let point=BarDragSurface.anchor(edge,in:BarDragSurface.workArea(for:screen),topCenterX:screen.frame.midX)
            surface.onDrag(point)
            wait(0.15)
            let overlay=NSApp.windows.first { $0.contentView is BarDragSurface }!
            assert(overlay.isVisible && overlay.ignoresMouseEvents)
            surface.onDrop(point)
            wait(0.36)
            assert(!overlay.isVisible && surface.edge == edge)
            assert(defaults.string(forKey:key)==edge.rawValue)
            if edge == .top,let display=panel.screen {
                assert(abs(panel.frame.midX-display.frame.midX)<1)
                assert(panel.frame.maxY<=BarDragSurface.workArea(for:display).maxY-5)
            }
        }
        bar.suppress(true)
        assert(!panel.isVisible)
        bar.suppress(false)
        assert(panel.isVisible)

        // The island in the live window: open, click, button, a recording cutting in, waiting, timing out.
        var switched=0
        let device=IslandNotice(layout:.device(symbol:"airpods",dimmed:false,caption:"Connected",name:"headsu",end:.check),
                                announcement:"headsu connected")
        let live=IslandNotice(layout:.live(on:true,caption:"Live on",title:"Double-tap headsu to talk",stop:nil),
                              priority:1,announcement:"Live on")
        let ask=IslandNotice(layout:.action(symbol:"airpods",caption:"Live needs earphones",title:"headsu",button:"Switch",run:{switched+=1}),
                             priority:1,announcement:"Live needs earphones")
        bar.notify(device)
        wait(0.6)
        assert(surface.notice?.title == "headsu" && surface.noticeAlpha == 1)
        assert(abs(surface.bodyRect.width-IslandNotice.size.width)<0.001 && abs(surface.bodyRect.height-IslandNotice.size.height)<0.001)
        // A click on the open bubble folds it, and never starts a dictation.
        surface.onAction(.notice)
        wait(0.45)
        assert(surface.notice == nil && surface.visualStyle == .idle && started == 1 && lived == 1)
        // The button runs its action, then the bubble folds.
        bar.notify(ask)
        wait(0.6)
        surface.onAction(.noticeButton)
        wait(0.45)
        assert(switched == 1 && surface.notice == nil)
        // A recording takes the pill at once; a notice during it waits until the pill rests.
        bar.notify(device)
        wait(0.2)
        bar.show(.starting(handsFree:true))
        assert(surface.notice == nil)
        wait(0.2)
        bar.show(.listening(handsFree:true))
        bar.notify(live)
        wait(0.3)
        assert(surface.notice == nil && surface.mode == .listening(handsFree:true))
        bar.show(.resting)
        wait(1.05)
        assert(surface.notice?.caption == "Live on" && surface.noticeAlpha == 1)
        // It folds by itself.
        wait(live.duration)
        assert(surface.notice == nil)
        // With the bar turned off, the pill appears for a notice and goes with it.
        bar.setEnabled(false)
        assert(!panel.isVisible)
        bar.notify(device)
        wait(0.1)
        assert(panel.isVisible)
        bar.dismissNotice()
        wait(0.45)
        assert(!panel.isVisible)
        bar.setEnabled(true)
        // Live dictate on: the pill turns red and blinks twice, then Live's notice opens (in black).
        bar.setLive(true)
        bar.notify(live)
        wait(0.1)
        assert(surface.notice == nil && surface.liveTint > 0.5)
        wait(1.3)
        assert(surface.notice?.title == live.title && surface.liveTint < 0.01)
        bar.dismissNotice()
        wait(0.7)
        assert(surface.notice == nil && surface.liveTint > 0.99)
        bar.setLive(false)
        wait(0.3)
        assert(surface.liveTint < 0.01)
        print("PASS live window: nonactivating panel, functional controls, recording/processing/idle transitions, four overlay snaps, suppression, island notices")
    }

    /// Fixed reference timestamps exercise the production bar renderer with a
    /// silent synthetic signal. This is safe to run without microphone access.
    static func renderReferenceSamples(_ folder:URL) throws {
        func image(_ surface:NSView, width:Int,height:Int,x:Double,y:Double,name:String) throws {
            let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                                  space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            let old=NSGraphicsContext.current
            NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
            NSColor(srgbRed:238/255,green:216/255,blue:194/255,alpha:1).setFill()
            NSRect(x:0,y:0,width:width,height:height).fill()
            context.scaleBy(x:2,y:2);context.translateBy(x:x,y:y)
            surface.draw(surface.bounds)
            NSGraphicsContext.current=old
            let bitmap=NSBitmapImageRep(cgImage:context.makeImage()!)
            try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
        }
        let a=BarSurface(frame:NSRect(x:0,y:0,width:168,height:114))
        func first(_ name:String,_ style:BarAppearance,nudge:Double=0,tooltip:Double=0) throws {
            a.visualStyle=style;a.nudge=BarMotion.ringNudge(nudge)
            a.tooltip=tooltip>0 ? .dictate:nil;a.tooltipAlpha=tooltip
            try image(a,width:336,height:228,x:-5,y:10,name:"hover-"+name)
        }
        try first("idle",.idle)
        var transition=BarTransition()
        transition.move(to:.hover,at:0)
        for n in 1...6 { try first("expand-\(n)",transition.at(Double(n)/60)) }
        try first("tooltip",.hover,nudge:0.2,tooltip:1)
        try first("badge",.hover,nudge:0.617,tooltip:1)
        var collapse=BarAppearance.hover;collapse.ring=0;collapse.microphone=0;collapse.darkness=1
        transition.reset(to:collapse,at:1);transition.move(to:.idle,at:1)
        for n in 0...6 { try first("collapse-\(n)",transition.at(1+Double(n)/60)) }
        let b=BarSurface(frame:NSRect(x:0,y:0,width:231,height:95))
        func recording(_ name:String,_ style:BarAppearance,brightness:Double=1,finish:Bool=false,progress:Double=0) throws {
            b.visualStyle=style;b.meterBrightness=brightness;b.tooltip=finish ? .finish:nil;b.tooltipAlpha=finish ? 1:0;b.progress=progress
            try image(b,width:462,height:190,x:-16.5,y:10,name:"record-"+name)
        }
        var start=BarAppearance.hover;start.microphone=0;start.ring=0;start.waveform=1;start.meterSpan=1
        transition.reset(to:start,at:2);transition.move(to:.recording,at:2,duration:0.15)
        for n in 0...9 {
            var style=transition.at(2+Double(n)/60)
            style.actions=BarMotion.growth((Double(n)/60-0.033)/BarMotion.resize)
            try recording("expand-\(n)",style,brightness:0.4)
        }
        try recording("dim",.recording,brightness:0.4)
        var wave=FlowBarEnvelope();b.heights=wave.advance(0,time:0.55)
        try recording("active",.recording)
        try recording("finish",.recording,finish:true)
        var dim=BarAppearance.recording;dim.waveform=0.4
        transition.reset(to:.recording,at:3);transition.move(to:dim,at:3)
        for n in 1...6 { try recording("freeze-\(n)",transition.at(3+Double(n)/60)) }
        transition.move(to:.processing,at:3+BarMotion.processingDelay)
        for n in 1...6 { try recording("process-\(n)",transition.at(3+BarMotion.processingDelay+Double(n)/60),progress:Double(n)/60) }
        var finished=BarAppearance.processing;finished.spinner=0;finished.meterSpan=0.35
        transition.reset(to:finished,at:4)
        transition.move(to:.idle,at:4)
        for n in 0...6 { try recording("settle-\(n)",transition.at(4+Double(n)/60)) }
        let drag=BarDragSurface(frame:NSRect(x:0,y:0,width:1470,height:956))
        drag.workArea=NSRect(x:0,y:67,width:1470,height:853)
        drag.ghost=NSPoint(x:18,y:493.5)
        drag.highlights=[.left:1]
        drag.veil=1
        try image(drag,width:2940,height:1912,x:0,y:0,name:"drag-left")
        drag.ghost=BarDragSurface.anchor(.top,in:drag.workArea)
        drag.highlights=[.top:1]
        try image(drag,width:2940,height:1912,x:0,y:0,name:"drag-top")
        let top=BarSurface(frame:NSRect(x:0,y:0,width:231,height:95))
        top.edge = .top
        top.visualStyle = .hover
        top.tooltip = .dictate
        top.tooltipAlpha=1
        try image(top,width:462,height:190,x:0,y:-5,name:"top-hover")
        print("Rendered native Retina frame samples to \(folder.path)")
    }
}
