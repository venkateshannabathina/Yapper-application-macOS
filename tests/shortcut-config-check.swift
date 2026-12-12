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

        // External keyboards: extra keys (keypad, Insert, PC Menu key, F13+) work alone; typing keys don't.
        let keypad=ShortcutBinding(keyCode:UInt32(kVK_ANSI_Keypad0),modifiers:0,name:"Keypad 0")
        let insert=ShortcutBinding(keyCode:UInt32(kVK_Help),modifiers:0,name:"Insert")
        let menu=ShortcutBinding(keyCode:UInt32(kVK_ContextualMenu),modifiers:0,name:"Menu")
        let f13=ShortcutBinding(keyCode:UInt32(kVK_F13),modifiers:0,name:"F13")
        let pageDown=ShortcutBinding(keyCode:UInt32(kVK_PageDown),modifiers:0,name:"Page Down")
        assert([keypad,insert,menu,f13,pageDown].allSatisfy{$0.validationError==nil})
        for code in [kVK_ANSI_1,kVK_Space,kVK_Return,kVK_Tab,kVK_Delete,kVK_LeftArrow,kVK_UpArrow,kVK_ANSI_Grave] {
            assert(ShortcutBinding(keyCode:UInt32(code),modifiers:UInt32(shiftKey),name:"x").validationError != nil)
        }
        assert(ShortcutBinding(keyCode:UInt32(kVK_ANSI_Keypad0),modifiers:UInt32(cmdKey),name:"Keypad 0").validationError==nil)

        // Extra mouse buttons: middle and side buttons, alone or with modifiers; never left/right.
        let back=ShortcutBinding.mouse(3), optForward=ShortcutBinding.mouse(4,modifiers:UInt32(optionKey))
        assert(back.validationError==nil && optForward.validationError==nil && ShortcutBinding.mouse(2).validationError==nil)
        assert(ShortcutBinding.mouse(0).validationError != nil && ShortcutBinding.mouse(1).validationError != nil)
        assert(back.labels==["Mouse Back"] && optForward.labels==["⌥","Mouse Forward"] && ShortcutBinding.mouse(5).display=="Mouse 6")
        assert(ShortcutBinding(back.json)==back && ShortcutBinding(optForward.json)==optForward)
        assert(ShortcutBinding(ShortcutBinding.mouse(1).json)==nil)
        let withMouse=ShortcutConfiguration(hold:[.fn,back],handsFree:[optForward])
        assert(withMouse.validationError==nil && ShortcutConfiguration(settings:["shortcuts":withMouse.json])==withMouse)
        assert(ShortcutConfiguration(hold:[back],handsFree:[.mouse(3)]).validationError != nil)
        assert(back.identity != ShortcutBinding(keyCode:0,modifiers:0,name:"A").identity)
        // A legacy binding without "mouseButton" is still a key.
        assert(ShortcutBinding(["keyCode":Int(kVK_F13),"modifiers":0,"name":"F13"])==f13)

        reader=ShortcutCaptureReader()
        if case .changed(let labels)=reader.mouseDown(3,flags:[]){assert(labels==["Mouse Back"])}else{fatalError("Expected mouse preview")}
        if case .complete(let captured)=reader.mouseUp(3){assert(captured==back)}else{fatalError("Expected mouse capture")}
        reader=ShortcutCaptureReader()
        if case .none=reader.mouseDown(0,flags:[]){}else{fatalError("Left click must not be captured")}
        _=reader.modifier(code:UInt32(kVK_Option),flags:.option)
        _=reader.mouseDown(4,flags:.option)
        if case .complete(let captured)=reader.mouseUp(4){assert(captured==optForward)}else{fatalError("Expected modifier + mouse capture")}
        reader=ShortcutCaptureReader()
        _=reader.mouseDown(3,flags:[])
        if case .error=reader.keyDown(.controlSpace){}else{fatalError("Expected error mixing mouse and key")}
        reader=ShortcutCaptureReader()
        _=reader.modifier(code:UInt32(kVK_Function),flags:.function)
        if case .error=reader.mouseDown(3,flags:.function){}else{fatalError("Expected Fn + mouse to be refused")}

        var matcher=MouseShortcutMatcher()
        matcher.add(10,back);matcher.add(11,optForward)
        assert(matcher.down(button:3,flags:[])==10 && matcher.up(button:3)==10)
        assert(matcher.down(button:4,flags:[])==nil && matcher.up(button:4)==nil)   // needs Option
        assert(matcher.down(button:3,flags:.command)==nil)                           // extra modifier
        assert(matcher.down(button:4,flags:.option)==11 && matcher.up(button:4)==11) // release after letting go of Option
        assert(matcher.down(button:2,flags:[])==nil)
        _=matcher.down(button:3,flags:[]);assert(matcher.releaseAll()==[10] && matcher.up(button:3)==nil)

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
        assert(router.configure(ShortcutConfiguration(hold:[back],handsFree:[optForward]))==nil)
        assert(router.handleMouse(button:3,down:true,flags:[]) && started==2)
        assert(router.handleMouse(button:3,down:false,flags:[]) && ended==2)
        assert(!router.handleMouse(button:4,down:true,flags:[]) && toggled==1)
        _=router.handleMouse(button:4,down:false,flags:[])
        assert(router.handleMouse(button:4,down:true,flags:.option) && toggled==2)
        _=router.handleMouse(button:4,down:false,flags:.option)
        assert(router.configure(ShortcutConfiguration(hold:[rightAlt],handsFree:[rightCtrl]))==nil)
        router.suspend()
        assert(!router.handleMouse(button:3,down:true,flags:[]))
        router.handleModifier(code:right,flags:rightFlag)
        assert(started==2)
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
        print("PASS shortcuts: legacy JSON, standalone left/right modifiers, aggregate external keyboard flags, live chord/release capture, registered hold/toggle and suspension")
        print("PASS external devices: keypad, Insert, Menu and F13+ keys alone; mouse middle/side buttons with or without modifiers, captured, saved and routed")
        print("PASS headset: one start and stop for a complete press despite duplicate reports")
    }
}
