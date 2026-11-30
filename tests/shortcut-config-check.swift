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
        router.suspend()
        router.handleModifier(code:right,flags:rightFlag)
        assert(started==1)
        let headset=HeadsetButtonMonitor()
        var headsetDown=0,headsetUp=0
        headset.onDown={headsetDown+=1};headset.onUp={headsetUp+=1}
        headset.receive(false)
        headset.receive(true)
        headset.receive(true)
        headset.receive(false)
        headset.receive(false)
        assert(headsetDown==1 && headsetUp==1)
        print("PASS shortcuts: legacy JSON, standalone left/right modifiers, aggregate external keyboard flags, live chord/release capture, registered hold/toggle and suspension")
        print("PASS headset: one start and stop for a complete press despite duplicate reports")
    }
}
