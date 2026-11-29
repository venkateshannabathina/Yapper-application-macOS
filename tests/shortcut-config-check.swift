import Foundation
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
        print("PASS shortcut defaults, JSON round-trip, legacy Fn migration, duplicates, unmodified keys, and empty bindings")
    }
}
