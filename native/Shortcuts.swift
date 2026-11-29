import AppKit
import Carbon
import ApplicationServices

enum ShortcutRole: String, CaseIterable { case hold, handsFree }

/// A physical key plus Carbon modifier mask, or the Fn modifier by itself.
struct ShortcutBinding: Hashable {
    let keyCode: UInt32
    let modifiers: UInt32
    let isFn: Bool
    let keyName: String
    var identity: String { isFn ? "fn" : "\(keyCode):\(modifiers)" }
    var labels: [String] {
        if isFn { return ["fn"] }
        var result: [String] = []
        for (mask,label) in [(UInt32(controlKey),"⌃"),(UInt32(optionKey),"⌥"),(UInt32(shiftKey),"⇧"),(UInt32(cmdKey),"⌘")] where modifiers & mask != 0 { result.append(label) }
        result.append(keyName);return result
    }
    var display: String { labels.joined(separator:" ") }
    var json: [String:Any] { ["keyCode":Int(keyCode),"modifiers":Int(modifiers),"fn":isFn,"name":keyName] }
    init(keyCode:UInt32,modifiers:UInt32,name:String,isFn:Bool=false){self.keyCode=keyCode;self.modifiers=modifiers;self.keyName=name;self.isFn=isFn}
    init?(_ raw:[String:Any]){
        guard let code=raw["keyCode"] as? Int,let mods=raw["modifiers"] as? Int,let name=raw["name"] as? String,code>=0,code<=127,mods>=0,mods<=65535,!name.isEmpty else{return nil}
        self.init(keyCode:UInt32(code),modifiers:UInt32(mods),name:name,isFn:raw["fn"] as? Bool ?? false)
        guard validationError==nil else{return nil}
    }
    static let fn=ShortcutBinding(keyCode:UInt32(kVK_Function),modifiers:0,name:"fn",isFn:true)
    var validationError:String? {
        if isFn{return keyCode==UInt32(kVK_Function) && modifiers==0 ? nil:"Invalid Fn shortcut."}
        let allowed=UInt32(controlKey|optionKey|shiftKey|cmdKey)
        if modifiers & ~allowed != 0 {return "Unsupported modifier."}
        if keyCode==UInt32(kVK_Escape) {return "Escape is reserved for cancelling dictation."}
        if keyCode==UInt32(kVK_Function) {return "Use Fn as its own shortcut."}
        let functionKeys:Set<UInt32>=[UInt32(kVK_F1),UInt32(kVK_F2),UInt32(kVK_F3),UInt32(kVK_F4),UInt32(kVK_F5),UInt32(kVK_F6),UInt32(kVK_F7),UInt32(kVK_F8),UInt32(kVK_F9),UInt32(kVK_F10),UInt32(kVK_F11),UInt32(kVK_F12),UInt32(kVK_F13),UInt32(kVK_F14),UInt32(kVK_F15),UInt32(kVK_F16),UInt32(kVK_F17),UInt32(kVK_F18),UInt32(kVK_F19),UInt32(kVK_F20)]
        if modifiers & UInt32(controlKey|optionKey|cmdKey)==0 && !functionKeys.contains(keyCode){return "Use Control, Option, or Command with a key, or a function key."}
        if modifiers==UInt32(cmdKey) && [UInt32(kVK_ANSI_Q),UInt32(kVK_ANSI_W),UInt32(kVK_ANSI_C),UInt32(kVK_ANSI_V),UInt32(kVK_Tab),UInt32(kVK_Space)].contains(keyCode){return "That shortcut is reserved for common macOS actions."}
        return nil
    }
    static func capture(_ event:NSEvent)->ShortcutBinding? {
        let f=event.modifierFlags;var m:UInt32=0
        if f.contains(.control){m |= UInt32(controlKey)};if f.contains(.option){m |= UInt32(optionKey)};if f.contains(.shift){m |= UInt32(shiftKey)};if f.contains(.command){m |= UInt32(cmdKey)}
        let key=UInt32(event.keyCode)
        let special:[UInt32:String]=[UInt32(kVK_Space):"Space",UInt32(kVK_Return):"Return",UInt32(kVK_Tab):"Tab",UInt32(kVK_Delete):"Delete",UInt32(kVK_ForwardDelete):"Forward Delete",UInt32(kVK_LeftArrow):"←",UInt32(kVK_RightArrow):"→",UInt32(kVK_UpArrow):"↑",UInt32(kVK_DownArrow):"↓",UInt32(kVK_Home):"Home",UInt32(kVK_End):"End",UInt32(kVK_PageUp):"Page Up",UInt32(kVK_PageDown):"Page Down"]
        let fs:[Int]=[kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
        let name=special[key] ?? fs.firstIndex(of:Int(key)).map{"F\($0+1)"} ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(key)"
        return ShortcutBinding(keyCode:key,modifiers:m,name:name)
    }
}

struct ShortcutConfiguration: Equatable {
    var hold:[ShortcutBinding];var handsFree:[ShortcutBinding]
    static let defaults=ShortcutConfiguration(hold:[.fn],handsFree:[ShortcutBinding(keyCode:UInt32(kVK_ANSI_D),modifiers:UInt32(controlKey|optionKey|shiftKey),name:"D")])
    init(hold:[ShortcutBinding],handsFree:[ShortcutBinding]){self.hold=hold;self.handsFree=handsFree}
    init(settings:[String:Any]){
        if let raw=settings["shortcuts"] as? [String:Any],let h=raw["hold"] as? [[String:Any]],let f=raw["handsFree"] as? [[String:Any]] {
            let candidate=ShortcutConfiguration(hold:h.compactMap(ShortcutBinding.init),handsFree:f.compactMap(ShortcutBinding.init))
            if candidate.validationError==nil && candidate.hold.count==h.count && candidate.handsFree.count==f.count {self=candidate;return}
        }
        self=Self.defaults;if settings["functionKey"] as? Bool == true && !hold.contains(.fn) {hold.append(.fn)}
    }
    var json:[String:Any]{["hold":hold.map(\.json),"handsFree":handsFree.map(\.json)]}
    subscript(role:ShortcutRole)->[ShortcutBinding]{get{role == .hold ? hold:handsFree}set{if role == .hold{hold=newValue}else{handsFree=newValue}}}
    var validationError:String?{
        if hold.count>4 || handsFree.count>4{return "Use up to four shortcuts for each mode."}
        var seen=Set<String>()
        for item in hold+handsFree {if let error=item.validationError{return error};if !seen.insert(item.identity).inserted{return "\(item.display) is already assigned. Choose a different shortcut."}}
        return nil
    }
}

/// Only registered chords are observed globally. Fn is an opt-in modifier-only monitor.
final class GlobalShortcutRouter {
    private var config=ShortcutConfiguration.defaults
    private var handler:EventHandlerRef?
    private var refs:[UInt32:EventHotKeyRef]=[:]
    private var roles:[UInt32:ShortcutRole]=[:]
    private var pressed=Set<UInt32>();private var activeHold:UInt32?
    private var fnGlobal:Any?;private var fnLocal:Any?
    private var escape:EventHotKeyRef?
    private var suspended=false
    private static let signature:OSType=0x46444B31
    private static let escapeID:UInt32=2
    private static let fnID:UInt32=3
    private static let recoverID:UInt32=4
    var onHoldDown:()->Bool={false};var onHoldUp:()->Void={};var onToggle:()->Void={};var onCancel:()->Void={}
    var onRecover:()->Void={}
    deinit{clear();releaseEscape();if let handler{RemoveEventHandler(handler)}}
    private func installHandler()->Bool{
        if handler != nil{return true}
        let kinds=[UInt32(kEventHotKeyPressed),UInt32(kEventHotKeyReleased)].map{EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:$0)}
        return InstallEventHandler(GetApplicationEventTarget(),{_,event,owner in
            guard let event,let owner else{return OSStatus(eventNotHandledErr)}
            var id=EventHotKeyID();guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&id)==noErr,id.signature==GlobalShortcutRouter.signature else{return OSStatus(eventNotHandledErr)}
            let router=Unmanaged<GlobalShortcutRouter>.fromOpaque(owner).takeUnretainedValue()
            router.receive(id.id,down:GetEventKind(event)==UInt32(kEventHotKeyPressed));return noErr
        },kinds.count,kinds,Unmanaged.passUnretained(self).toOpaque(),&handler)==noErr
    }
    func suspend(){suspended=true;clear()}
    func configure(_ next:ShortcutConfiguration)->String?{
        if let error=next.validationError{return error}
        guard installHandler() else{return "Could not register global shortcuts."}
        clear();suspended=false
        var id:UInt32=10
        for role in ShortcutRole.allCases {for binding in next[role] {
            if binding.isFn{roles[Self.fnID]=role;continue}
            var ref:EventHotKeyRef?
            let result=RegisterEventHotKey(binding.keyCode,binding.modifiers,EventHotKeyID(signature:Self.signature,id:id),GetApplicationEventTarget(),0,&ref)
            guard result==noErr,let ref else {clear();suspended=true;return "\(binding.display) is unavailable. It may be used by another app or macOS."}
            refs[id]=ref;roles[id]=role;id+=1
        }}
        // If another app or an existing binding owns the recovery chord,
        // leave that binding intact and keep ordinary dictation working.
        let recoveryCode=UInt32(kVK_ANSI_V), recoveryModifiers=UInt32(controlKey|cmdKey)
        if !(next.hold+next.handsFree).contains(where:{$0.keyCode==recoveryCode && $0.modifiers==recoveryModifiers}) {
            var recovery:EventHotKeyRef?
            if RegisterEventHotKey(recoveryCode,recoveryModifiers,EventHotKeyID(signature:Self.signature,id:Self.recoverID),GetApplicationEventTarget(),0,&recovery)==noErr, let recovery {refs[Self.recoverID]=recovery}
        }
        config=next;refreshPermissions();return nil
    }
    func refreshPermissions(){
        guard !suspended,roles[Self.fnID] != nil,AXIsProcessTrusted() else {removeFn();return}
        if fnGlobal != nil{return}
        fnGlobal=NSEvent.addGlobalMonitorForEvents(matching:.flagsChanged){[weak self] event in self?.receiveFn(event)}
        fnLocal=NSEvent.addLocalMonitorForEvents(matching:.flagsChanged){[weak self] event in self?.receiveFn(event);return event}
    }
    private func receiveFn(_ event:NSEvent){guard event.keyCode==UInt16(kVK_Function) else{return};receive(Self.fnID,down:event.modifierFlags.contains(.function))}
    private func receive(_ id:UInt32,down:Bool){
        if id==Self.escapeID {if down{onCancel()};return}
        if id==Self.recoverID {if !suspended && !down{onRecover()};return}
        guard !suspended,let role=roles[id] else{return}
        if down {guard pressed.insert(id).inserted else{return};if role == .hold {if activeHold==nil,onHoldDown(){activeHold=id}}else{onToggle()}}
        else {pressed.remove(id);if activeHold==id{activeHold=nil;onHoldUp()}}
    }
    func reserveEscape(){guard escape==nil,installHandler() else{return};RegisterEventHotKey(UInt32(kVK_Escape),0,EventHotKeyID(signature:Self.signature,id:Self.escapeID),GetApplicationEventTarget(),0,&escape)}
    func releaseEscape(){if let escape{UnregisterEventHotKey(escape);self.escape=nil}}
    private func removeFn(){if let fnGlobal{NSEvent.removeMonitor(fnGlobal)};if let fnLocal{NSEvent.removeMonitor(fnLocal)};fnGlobal=nil;fnLocal=nil;pressed.remove(Self.fnID);if activeHold==Self.fnID{activeHold=nil;onHoldUp()}}
    private func clear(){for ref in refs.values{UnregisterEventHotKey(ref)};refs.removeAll();roles.removeAll();removeFn();pressed.removeAll();activeHold=nil}
}
