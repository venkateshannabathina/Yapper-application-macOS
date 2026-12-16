import Foundation
import AppKit
import Carbon

@main struct ShortcutCheck {
    static func main(){
        let defaults=ShortcutConfiguration.defaults
        assert(defaults.validationError==nil)
        assert(defaults.hold==[.fn])
        assert(ShortcutConfiguration(settings:["shortcuts":defaults.json])==defaults)
        let legacy=ShortcutConfiguration(settings:["functionKey":true]);assert(legacy.hold == [.fn] && legacy.validationError == nil)
        let duplicate=ShortcutConfiguration(hold:defaults.hold,handsFree:defaults.hold);assert(duplicate.validationError != nil)
        let bad=ShortcutBinding(keyCode:UInt32(kVK_ANSI_A),modifiers:0,name:"A");assert(bad.validationError != nil)
        let fn=ShortcutConfiguration(hold:[.fn],handsFree:defaults.handsFree);assert(fn.validationError==nil)
        let none=ShortcutConfiguration(hold:[],handsFree:[]);assert(ShortcutConfiguration(settings:["shortcuts":none.json])==none)
        let rightAlt=ShortcutBinding.rightOption, rightCtrl=ShortcutBinding.rightControl
        assert(rightAlt.validationError==nil && rightCtrl.validationError==nil)
        assert(rightAlt.labels==["Right Option"] && rightCtrl.labels==["Right Control"])
        assert(ShortcutBinding(rightAlt.json)==rightAlt)
        let modifiers=ShortcutBinding.modifierOnly([UInt32(kVK_RightOption),UInt32(kVK_RightControl)])!
        assert(modifiers.validationError==nil)
        assert(ShortcutBinding(modifiers.json)==modifiers)
        assert(ShortcutConfiguration(hold:[rightAlt],handsFree:[modifiers]).validationError != nil)
        let bothSides=ShortcutBinding.modifierOnly([UInt32(kVK_Option),UInt32(kVK_RightOption)])!
        assert(bothSides.validationError != nil)
        let configured=ShortcutConfiguration(hold:[.fn,rightAlt,.controlSpace],handsFree:[rightCtrl])
        assert(configured.validationError==nil && ShortcutConfiguration(settings:["shortcuts":configured.json])==configured)

        // Fn from the keyboard hardware and from macOS's events: one press, one release.
        assert(FnKeyReader.isFn(page:0xFF,usage:3) && FnKeyReader.isFn(page:0xFF01,usage:3))
        assert(!FnKeyReader.isFn(page:0x07,usage:3) && !FnKeyReader.isFn(page:0xFF,usage:4))
        assert(FnKeyReader.isOtherKey(page:0x07,usage:0x2A))        // Delete
        assert(!FnKeyReader.isOtherKey(page:0x07,usage:0xE3))       // Command comes through flags
        assert(!FnKeyReader.isOtherKey(page:0x07,usage:0x01))       // roll-over error, not a key
        var fnState=FnSources()
        assert(fnState.report(down:true,hardware:true,at:1.000))    // hardware sees it first
        assert(!fnState.report(down:true,hardware:false,at:1.004))  // macOS's copy of the press
        assert(fnState.report(down:false,hardware:true,at:1.080))   // a quick tap's release
        assert(!fnState.report(down:true,hardware:false,at:1.090))  // macOS's late press: an echo
        assert(!fnState.report(down:false,hardware:false,at:1.095))
        assert(fnState.report(down:true,hardware:false,at:2.0))     // only macOS hears this one
        assert(fnState.report(down:false,hardware:false,at:2.5))
        assert(fnState.report(down:true,hardware:true,at:3.0)); fnState.reset()
        assert(!fnState.down && fnState.report(down:true,hardware:false,at:3.01))  // after a reset

        // Control-Option pressed twice quickly: Live dictate.
        let lc=UInt32(kVK_Control), lo=UInt32(kVK_Option), rc=UInt32(kVK_RightControl), sh=UInt32(kVK_Shift)
        var live=ModifierDoubleTap()
        assert(!live.changed([lc],at:1.00) && !live.changed([lc,lo],at:1.02))
        assert(!live.changed([lo],at:1.10) && !live.changed([],at:1.12))          // first press
        assert(!live.changed([lo],at:1.30) && !live.changed([lo,rc],at:1.32))      // either side counts
        assert(!live.changed([rc],at:1.40) && live.changed([],at:1.42))            // second press: Live
        assert(!live.changed([lc,lo],at:2.0) && !live.changed([],at:2.1))
        assert(!live.changed([lc,lo],at:3.0) && !live.changed([],at:3.1))          // 0.9 s apart: no
        assert(!live.changed([lc,lo],at:4.0) && !live.changed([],at:4.1))
        live.spoil()                                                                // a key typed between
        assert(!live.changed([lc,lo],at:4.3) && !live.changed([],at:4.4))
        assert(!live.changed([lc,lo],at:5.0) && !live.changed([lc,lo,sh],at:5.05)) // a third modifier
        assert(!live.changed([],at:5.1) && !live.changed([lc,lo],at:5.3) && !live.changed([],at:5.4))
        assert(!live.changed([lc,lo],at:6.0) && !live.changed([],at:6.8))          // held, not pressed
        assert(!live.changed([lc,lo],at:7.0) && !live.changed([],at:7.1))
        assert(!live.changed([lc,lo],at:7.3) && live.changed([],at:7.4))

        // An external keyboard may deliver the same aggregate flag without
        // the optional side-specific bits. Test both formats.
        let right=UInt32(kVK_RightOption), left=UInt32(kVK_Option)
        let rightFlag=NSEvent.ModifierFlags(rawValue:NSEvent.ModifierFlags.option.rawValue|0x0040)
        let bothFlag=NSEvent.ModifierFlags(rawValue:NSEvent.ModifierFlags.option.rawValue|0x0060)
        let leftFlag=NSEvent.ModifierFlags(rawValue:NSEvent.ModifierFlags.option.rawValue|0x0020)
        var state=ShortcutModifierState()
        assert(state.update(code:right,flags:rightFlag)==true)
        assert(state.pressed==[right])
        assert(state.update(code:left,flags:bothFlag)==true && state.pressed==[right,left])
        assert(state.update(code:right,flags:leftFlag)==false && state.pressed==[left])
        assert(state.update(code:left,flags:[])==false && state.pressed.isEmpty)
        assert(state.update(code:right,flags:.option)==true)
        assert(state.update(code:right,flags:[])==false && state.pressed.isEmpty)

        var reader=ShortcutCaptureReader()
        if case .changed(let labels)=reader.modifier(code:right,flags:rightFlag){assert(labels==["Right Option"])}else{fatalError("Expected live key")}
        if case .complete(let captured)=reader.modifier(code:right,flags:[]){assert(captured==rightAlt)}else{fatalError("Expected release to capture")}
        reader=ShortcutCaptureReader()
        let ctrl=UInt32(kVK_Control)
        _=reader.modifier(code:ctrl,flags:.control)
        if case .changed(let labels)=reader.keyDown(.controlSpace){assert(labels==["⌃","Space"])}else{fatalError("Expected chord preview")}
        if case .complete(let captured)=reader.keyUp(UInt32(kVK_Space)){assert(captured == .controlSpace)}else{fatalError("Expected completed chord")}
        reader=ShortcutCaptureReader()
        let space=ShortcutBinding(keyCode:UInt32(kVK_Space),modifiers:0,name:"Space")
        _=reader.keyDown(space)
        _=reader.modifier(code:ctrl,flags:.control)
        if case .complete(let captured)=reader.modifier(code:ctrl,flags:[]){assert(captured == .controlSpace)}else{fatalError("Expected chord when modifier was pressed second")}

        // Keys swapped in System Settings → Keyboard → Modifier Keys (common on Windows-layout
        // keyboards) or by Karabiner: the event names the physical key, the flags the new one.
        let lcmd=UInt32(kVK_Command), lopt=UInt32(kVK_Option)
        let cmdLeftFlag=NSEvent.ModifierFlags(rawValue:NSEvent.ModifierFlags.command.rawValue|0x0008)
        var swapped=ShortcutModifierState()
        assert(swapped.update(code:lopt,flags:cmdLeftFlag)==true && swapped.pressed==[lcmd])
        assert(swapped.update(code:lopt,flags:[])==false && swapped.pressed.isEmpty)
        assert(swapped.update(code:lopt,flags:.command)==true && swapped.pressed==[lcmd])   // no side bits
        assert(swapped.update(code:lopt,flags:[])==false && swapped.pressed.isEmpty)
        assert(swapped.update(code:57,flags:.control)==true && swapped.pressed==[ctrl])      // Caps Lock made Control
        assert(swapped.update(code:57,flags:[])==false && swapped.pressed.isEmpty)
        // An ordinary press still reads as before, and Fn is never taken from other keys' flags.
        var plain=ShortcutModifierState()
        assert(plain.update(code:UInt32(kVK_Function),flags:.function)==true)
        assert(plain.update(code:lopt,flags:.option)==true && plain.pressed==[UInt32(kVK_Function),lopt])
        assert(plain.update(code:lopt,flags:.function)==false && plain.pressed==[UInt32(kVK_Function)])
        var swapReader=ShortcutCaptureReader()
        if case .changed(let labels)=swapReader.modifier(code:lopt,flags:cmdLeftFlag){assert(labels==["Left Command"])}else{fatalError("Expected swapped key")}
        if case .complete(let captured)=swapReader.modifier(code:lopt,flags:[]){assert(captured.modifierKeys==[lcmd])}else{fatalError("Expected swapped capture")}

        // Mouse buttons: middle, back, forward and more, alone or with modifiers; never left/right.
        let back=ShortcutBinding.mouse(3), optForward=ShortcutBinding.mouse(4,modifiers:UInt32(optionKey))
        assert(back.validationError==nil && optForward.validationError==nil && ShortcutBinding.mouse(2).validationError==nil)
        assert(ShortcutBinding.mouse(0).validationError != nil && ShortcutBinding.mouse(1).validationError != nil)
        assert(back.labels==["Mouse Back"] && optForward.labels==["⌥","Mouse Forward"] && ShortcutBinding.mouse(5).labels==["Mouse Button 6"])
        assert(ShortcutBinding(back.json)==back && ShortcutBinding(optForward.json)==optForward)
        assert(back.identity != ShortcutBinding.mouse(3,modifiers:UInt32(optionKey)).identity)
        let mouseConfig=ShortcutConfiguration(hold:[back],handsFree:[optForward])
        assert(mouseConfig.validationError==nil && ShortcutConfiguration(settings:["shortcuts":mouseConfig.json])==mouseConfig)
        assert(ShortcutConfiguration(hold:[back],handsFree:[back]).validationError != nil)
        var mouseReader=ShortcutCaptureReader()
        assert({if case .none=mouseReader.mouse(button:0,down:true,flags:[]){return true};return false}())
        if case .changed(let labels)=mouseReader.mouse(button:3,down:true,flags:[]){assert(labels==["Mouse Back"])}else{fatalError("Expected mouse preview")}
        if case .complete(let captured)=mouseReader.mouse(button:3,down:false,flags:[]){assert(captured==back)}else{fatalError("Expected mouse capture")}
        mouseReader=ShortcutCaptureReader()
        _=mouseReader.modifier(code:lopt,flags:.option)
        _=mouseReader.mouse(button:4,down:true,flags:.option)
        if case .complete(let captured)=mouseReader.mouse(button:4,down:false,flags:.option){assert(captured==optForward)}else{fatalError("Expected modifier + mouse")}
        mouseReader=ShortcutCaptureReader()
        _=mouseReader.mouse(button:4,down:true,flags:[])
        if case .changed(let labels)=mouseReader.modifier(code:lopt,flags:.option){assert(labels==["⌥","Mouse Forward"])}else{fatalError("Expected modifier joining mouse")}
        if case .error=mouseReader.keyDown(.controlSpace){}else{fatalError("A key with a mouse button is refused")}

        // Plain keys that type nothing (F13, Page Up…), which mice and macro pads send, are allowed.
        assert(ShortcutBinding(keyCode:UInt32(kVK_F13),modifiers:0,name:"F13").validationError==nil)
        assert(ShortcutBinding(keyCode:UInt32(kVK_PageUp),modifiers:0,name:"Page Up").validationError==nil)
        assert(ShortcutBinding(keyCode:UInt32(kVK_ANSI_5),modifiers:0,name:"5").validationError != nil)

        _=NSApplication.shared
        var started=0,ended=0,toggled=0
        let router=GlobalShortcutRouter()
        router.onHoldDown={started+=1;return true};router.onHoldUp={ended+=1};router.onToggle={toggled+=1}
        assert(router.configure(ShortcutConfiguration(hold:[rightAlt],handsFree:[rightCtrl]))==nil)
        router.handleModifier(code:left,flags:leftFlag)
        router.handleModifier(code:left,flags:[])
        assert(started==0)
        router.handleModifier(code:right,flags:rightFlag)
        router.handleModifier(code:right,flags:rightFlag)
        router.handleModifier(code:right,flags:[])
        assert(started==1 && ended==1)
        router.handleModifier(code:UInt32(kVK_RightControl),flags:.control)
        router.handleModifier(code:UInt32(kVK_RightControl),flags:[])
        assert(toggled==1)

        // A release lost while nothing recorded (Yapper was busy, then the Mac slept): the
        // next press still starts a dictation instead of being ignored.
        var busy=true
        router.onHoldDown={if busy{return false};started+=1;return true}
        router.handleModifier(code:right,flags:rightFlag)          // press while busy: ignored
        busy=false                                                 // its release never arrives
        router.handleModifier(code:right,flags:rightFlag)          // next press
        assert(started==2)
        router.handleModifier(code:right,flags:[])
        assert(ended==2)
        router.onHoldDown={started+=1;return true}

        // After wake: keys macOS says are up are let go, ending a hold whose release was lost.
        router.handleModifier(code:right,flags:rightFlag)
        assert(started==3)
        router.syncModifiers(flags:[])
        assert(ended==3)
        var synced=ShortcutModifierState()
        synced.update(code:UInt32(kVK_Function),flags:.function)
        assert(synced.missedRelease(code:UInt32(kVK_Function),flags:.function))
        assert(!synced.sync(flags:.function) && synced.pressed==[UInt32(kVK_Function)])
        assert(synced.sync(flags:[]) && synced.pressed.isEmpty)
        // Mouse shortcuts through the router: exact modifiers, release ends the hold, a lost
        // release is let go once macOS says the button is up.
        let mouseRouter=GlobalShortcutRouter()
        var mStarted=0,mEnded=0,mToggled=0
        mouseRouter.onHoldDown={mStarted+=1;return true};mouseRouter.onHoldUp={mEnded+=1};mouseRouter.onToggle={mToggled+=1}
        assert(mouseRouter.configure(mouseConfig)==nil)
        mouseRouter.handleMouse(button:3,down:true,flags:.option)      // wrong modifiers: not Back
        mouseRouter.handleMouse(button:3,down:false,flags:.option)
        assert(mStarted==0)
        mouseRouter.handleMouse(button:3,down:true,flags:[])
        mouseRouter.handleMouse(button:3,down:true,flags:[])           // duplicate press
        assert(mStarted==1 && mEnded==0)
        mouseRouter.handleMouse(button:3,down:false,flags:[])
        assert(mEnded==1)
        mouseRouter.handleMouse(button:4,down:true,flags:.option)
        mouseRouter.handleMouse(button:4,down:false,flags:[])         // Option let go first: still ends
        assert(mToggled==1)
        mouseRouter.handleMouse(button:3,down:true,flags:[])
        mouseRouter.syncMouse(pressedButtons:1<<3)                      // still held
        assert(mEnded==1)
        mouseRouter.syncMouse(pressedButtons:0)                         // its release was lost
        assert(mEnded==2)
        mouseRouter.suspend()
        mouseRouter.handleMouse(button:3,down:true,flags:[])
        assert(mStarted==2)

        router.suspend()
        router.handleModifier(code:right,flags:rightFlag)
        assert(started==3)
        let headset=HeadsetButtonMonitor()
        var headsetDown=0,headsetUp=0
        headset.onDown={headsetDown+=1};headset.onUp={headsetUp+=1}
        headset.receive(false)
        headset.receive(true)
        headset.receive(true)
        headset.receive(false)
        headset.receive(false)
        assert(headsetDown==1 && headsetUp==1)

        // Only real earphone remotes are claimed. The first two are this Mac's USB mouse and the
        // media-key interface of its USB keyboard, which the old matching seized (mouse froze).
        typealias U=HeadsetRemote.Usage
        let mics=["MacBook Pro Microphone","EarPods"]
        let mouse=HeadsetRemote(name:"",transport:"USB",usages:[U(page:1,usage:2),U(page:1,usage:1),U(page:1,usage:6),U(page:12,usage:1),U(page:0xFF00,usage:1)])
        let keyboard=HeadsetRemote(name:"USB Keyboard",transport:"USB",usages:[U(page:1,usage:128),U(page:12,usage:1),U(page:0xFF00,usage:1),U(page:1,usage:6)])
        assert(!mouse.isHeadsetRemote(audioInputs:mics) && !keyboard.isHeadsetRemote(audioInputs:mics))
        let jack=HeadsetRemote(name:"Headset",transport:"Audio",usages:[U(page:12,usage:1)])
        assert(jack.isHeadsetRemote(audioInputs:[]))
        let earPods=HeadsetRemote(name:"EarPods",transport:"USB",usages:[U(page:12,usage:1),U(page:0xFF00,usage:3)])
        assert(earPods.isHeadsetRemote(audioInputs:mics) && !earPods.isHeadsetRemote(audioInputs:["MacBook Pro Microphone"]))
        let usbHeadset=HeadsetRemote(name:"Jabra Evolve 20",transport:"USB",usages:[U(page:12,usage:1),U(page:11,usage:5)])
        assert(usbHeadset.isHeadsetRemote(audioInputs:[]))
        let typeC=HeadsetRemote(name:"USB-C Earphones",transport:"USB",usages:[U(page:12,usage:1)])
        assert(typeC.isHeadsetRemote(audioInputs:["USB-C Earphones (Microphone)"]))
        let knob=HeadsetRemote(name:"Volume Knob",transport:"USB",usages:[U(page:12,usage:1)])
        assert(!knob.isHeadsetRemote(audioInputs:mics))
        let bluetooth=HeadsetRemote(name:"headsu",transport:"Bluetooth",usages:[U(page:12,usage:1)])
        assert(!bluetooth.isHeadsetRemote(audioInputs:["headsu"]))
        print("PASS headset remotes: mouse and keyboard never claimed; jack, USB headsets and USB-C earphones are")
        print("PASS shortcuts: mouse buttons, swapped modifier keys, plain F13/Page Up; legacy JSON, standalone left/right modifiers, aggregate external keyboard flags, live chord/release capture, registered hold/toggle and suspension")
        print("PASS headset: one start and stop for a complete press despite duplicate reports")
    }
}
