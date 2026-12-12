import AppKit
import Carbon
import ApplicationServices
import CoreAudio
import IOKit.hid
import os

/// What a HID device says about itself: enough to tell a headset remote from a mouse or keyboard.
struct HeadsetRemote: Equatable {
    struct Usage: Hashable { let page: Int; let usage: Int }
    let name: String
    let transport: String
    let usages: [Usage]

    /// A remote is claimed exclusively, so its buttons reach no other app. Only a dedicated
    /// earphone remote may be: the Mac's headphone-jack remote, or a wired USB headset or pair of
    /// USB-C earphones. Anything with a pointer, keys or a game pad (Generic Desktop, Keyboard,
    /// Digitizer pages) never is, even when it also has media keys, or it would stop working.
    /// `audioInputs` are the microphones connected now: USB-C earphones name theirs the same.
    func isHeadsetRemote(audioInputs: @autoclosure () -> [String]) -> Bool {
        guard usages.contains(Usage(page: 12, usage: 1)) else { return false }
        // Consumer, Telephony and LED collections and vendor ones only.
        guard usages.allSatisfy({ [8, 11, 12].contains($0.page) || $0.page >= 0xFF00 }) else { return false }
        switch transport {
        case "Audio": return true
        case "USB":
            if usages.contains(where: { $0.page == 11 }) { return true }   // a headset's call button
            return Self.sameProduct(name, audioInputs())
        default: return false   // Bluetooth earphones are handled by BluetoothEarbuds
        }
    }

    static func sameProduct(_ name: String, _ inputs: [String]) -> Bool {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let mine = key(name)
        guard mine.count >= 4 else { return false }
        return inputs.contains { input in
            let other = key(input)
            return other.count >= 4 && (other.contains(mine) || mine.contains(other))
        }
    }
}

extension HeadsetRemote {
    init(_ device: IOHIDDevice) {
        func property(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
        let pairs = property(kIOHIDDeviceUsagePairsKey) as? [[String: Any]] ?? []
        self.init(name: property(kIOHIDProductKey) as? String ?? "",
                  transport: property(kIOHIDTransportKey) as? String ?? "",
                  usages: pairs.compactMap { pair in
                      guard let page = pair[kIOHIDDeviceUsagePageKey] as? Int,
                            let usage = pair[kIOHIDDeviceUsageKey] as? Int else { return nil }
                      return Usage(page: page, usage: usage)
                  })
    }
}

/// Claim wired headset remotes so macOS does not invoke media or Siri for the middle button.
/// Relay the two volume buttons to macOS.
///
/// Every device is checked in code (`HeadsetRemote`) before it is claimed. IOKit's own matching
/// can't be trusted with that: it ignores the product name, so matching on "EarPods" used to
/// claim any USB mouse or keyboard with a media-key interface, and the mouse stopped working
/// for as long as Yapper ran.
final class HeadsetButtonMonitor {
    private let log=Logger(subsystem:"studio.yapper.local",category:"HeadsetButton")
    private var manager:IOHIDManager?
    private var claimed:[IOHIDDevice]=[]
    private var audioDevicesChanged:AudioObjectPropertyListenerBlock?
    private var pressed=Set<UInt64>()
    private var volumePressed=Set<UInt32>()
    private var volumeRepeat:Timer?
    var onDown:()->Void={}
    var onUp:()->Void={}
    var onDisconnect:()->Void={}
    private static let buttons=[205,207,233,234].map{[kIOHIDElementUsagePageKey:12,kIOHIDElementUsageKey:$0]}
    private static func devicesAddress()->AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    }

    func start() {
        guard manager==nil else{return}
        // Do not claim a headset if we cannot relay its volume keys.
        guard CGPreflightPostEventAccess() else{return}
        // Candidates only: every device with a media-control collection. Nothing is opened here;
        // `consider` opens the ones that are really headset remotes.
        let hid=IOHIDManagerCreate(kCFAllocatorDefault,IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(hid,[kIOHIDDeviceUsagePageKey:12,kIOHIDDeviceUsageKey:1] as CFDictionary)
        let context=Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(hid,{ context,_,_,device in
            guard let context else{return}
            Unmanaged<HeadsetButtonMonitor>.fromOpaque(context).takeUnretainedValue().consider(device)
        },context)
        IOHIDManagerRegisterDeviceRemovalCallback(hid,{ context,_,_,device in
            guard let context else{return}
            Unmanaged<HeadsetButtonMonitor>.fromOpaque(context).takeUnretainedValue().removed(device)
        },context)
        IOHIDManagerScheduleWithRunLoop(hid,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
        manager=hid
        // USB-C earphones' microphone can register a moment after their buttons: look again then.
        let listener:AudioObjectPropertyListenerBlock={ [weak self] _,_ in self?.reconsider() }
        var address=Self.devicesAddress()
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&address,.main,listener)==noErr {
            audioDevicesChanged=listener
        }
    }

    private func consider(_ device:IOHIDDevice) {
        guard !claimed.contains(where:{CFEqual($0,device)}) else{return}
        let remote=HeadsetRemote(device)
        guard remote.isHeadsetRemote(audioInputs:Microphones.devices().map(\.name)) else{return}
        let status=IOHIDDeviceOpen(device,IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard status==kIOReturnSuccess else {
            log.error("Headset remote \(remote.name,privacy:.public) could not be opened: \(status)")
            return
        }
        IOHIDDeviceSetInputValueMatchingMultiple(device,Self.buttons as CFArray)
        IOHIDDeviceRegisterInputValueCallback(device,{ context,result,_,value in
            guard result==kIOReturnSuccess,let context else{return}
            let element=IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(element)==12 else{return}
            let usage=IOHIDElementGetUsage(element)
            let source=IOHIDDeviceGetService(IOHIDElementGetDevice(element))
            Unmanaged<HeadsetButtonMonitor>.fromOpaque(context).takeUnretainedValue().handle(usage:usage,down:IOHIDValueGetIntegerValue(value) != 0,source:source)
        },Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
        claimed.append(device)
        log.info("Headset remote claimed: \(remote.name,privacy:.public) (\(remote.transport,privacy:.public))")
    }

    private func reconsider() {
        guard let manager else{return}
        for device in IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? [] {consider(device)}
    }

    private func release(_ device:IOHIDDevice) {
        IOHIDDeviceUnscheduleFromRunLoop(device,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device,IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func removed(_ device:IOHIDDevice) {
        guard let index=claimed.firstIndex(where:{CFEqual($0,device)}) else{return}
        release(claimed.remove(at:index))
        log.info("Headset remote disconnected")
        disconnected()
    }

    func handle(usage:UInt32,down:Bool,source:UInt32=0) {
        log.info("Headset button usage \(usage): \(down ? "down":"up",privacy:.public)")
        switch usage {
        case 205,207:
            receive(down,source:UInt64(source)<<32|UInt64(usage))
        case 233,234:
            relayVolume(usage,down:down)
        default: break
        }
    }

    func receive(_ down:Bool,source:UInt64=0) {
        let wasPressed = !pressed.isEmpty
        if down {pressed.insert(source)} else {pressed.remove(source)}
        let isPressed = !pressed.isEmpty
        guard wasPressed != isPressed else{return}
        if isPressed {onDown()} else {onUp()}
    }

    private func postVolume(_ usage:UInt32,down:Bool,repeatKey:Bool=false) {
        // NX_KEYTYPE_SOUND_UP = 0, NX_KEYTYPE_SOUND_DOWN = 1.
        let code=usage==233 ? 0:1
        let state=down ? 0x0a00:0x0b00
        let flags=state|(repeatKey ? 1:0)
        let event=NSEvent.otherEvent(with:.systemDefined,location:.zero,modifierFlags:NSEvent.ModifierFlags(rawValue:UInt(state)),timestamp:0,windowNumber:0,context:nil,subtype:8,data1:(code<<16)|flags,data2:-1)
        event?.cgEvent?.post(tap:.cghidEventTap)
    }

    private func relayVolume(_ usage:UInt32,down:Bool) {
        if down {
            guard volumePressed.insert(usage).inserted else{return}
            postVolume(usage,down:true)
            volumeRepeat?.invalidate()
            volumeRepeat=Timer.scheduledTimer(withTimeInterval:0.4,repeats:false){[weak self] _ in
                guard let self,!self.volumePressed.isEmpty else{return}
                self.volumeRepeat=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){[weak self] _ in
                    guard let self else{return}
                    for key in self.volumePressed {self.postVolume(key,down:true,repeatKey:true)}
                }
            }
        } else {
            guard volumePressed.remove(usage) != nil else{return}
            postVolume(usage,down:false)
            if volumePressed.isEmpty {volumeRepeat?.invalidate();volumeRepeat=nil}
        }
    }

    private func disconnected() {
        volumeRepeat?.invalidate();volumeRepeat=nil
        for key in volumePressed {postVolume(key,down:false)}
        volumePressed.removeAll()
        guard !pressed.isEmpty else{return}
        pressed.removeAll();onDisconnect()
    }

    func stop() {
        guard let manager else{return}
        disconnected()
        claimed.forEach(release);claimed.removeAll()
        IOHIDManagerUnscheduleFromRunLoop(manager,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
        if let audioDevicesChanged {
            var address=Self.devicesAddress()
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&address,.main,audioDevicesChanged)
        }
        audioDevicesChanged=nil
        self.manager=nil
    }

    deinit {stop()}
}

enum ShortcutRole: String, CaseIterable { case hold, handsFree }

enum KeyboardDevices {
    static func names()->[String] {
        // Inventory only: no HID device is opened and no input values are read.
        let manager=IOHIDManagerCreate(kCFAllocatorDefault,0)
        IOHIDManagerSetDeviceMatching(manager,[kIOHIDDeviceUsagePageKey:1,kIOHIDDeviceUsageKey:6] as CFDictionary)
        let devices=IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let names=devices.compactMap{ device -> String? in
            guard let name=IOHIDDeviceGetProperty(device,kIOHIDProductKey as CFString) as? String,!name.isEmpty else{return nil}
            return name.contains("Apple Internal Keyboard") ? "MacBook keyboard":name
        }
        return Set(names).sorted { a,b in
            if a=="MacBook keyboard"{return b != a}
            if b=="MacBook keyboard"{return false}
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
    }
}

/// Physical modifier keys have distinct macOS virtual key codes even when
/// the aggregate modifier flag is shared by their left and right versions.
struct ShortcutModifier {
    let code: UInt32
    let label: String
    let flag: NSEvent.ModifierFlags
    let deviceMask: UInt

    static let keys: [ShortcutModifier] = [
        .init(code:UInt32(kVK_Control),label:"Left Control",flag:.control,deviceMask:0x0001),
        .init(code:UInt32(kVK_RightControl),label:"Right Control",flag:.control,deviceMask:0x2000),
        .init(code:UInt32(kVK_Shift),label:"Left Shift",flag:.shift,deviceMask:0x0002),
        .init(code:UInt32(kVK_RightShift),label:"Right Shift",flag:.shift,deviceMask:0x0004),
        .init(code:UInt32(kVK_Option),label:"Left Option",flag:.option,deviceMask:0x0020),
        .init(code:UInt32(kVK_RightOption),label:"Right Option",flag:.option,deviceMask:0x0040),
        .init(code:UInt32(kVK_Command),label:"Left Command",flag:.command,deviceMask:0x0008),
        .init(code:UInt32(kVK_RightCommand),label:"Right Command",flag:.command,deviceMask:0x0010),
        .init(code:UInt32(kVK_Function),label:"fn",flag:.function,deviceMask:0)
    ]
    static func find(_ code:UInt32)->ShortcutModifier? { keys.first{$0.code==code} }
}

/// Tracks only the supported modifier flags. The device-dependent bits are
/// the left/right flag masks defined in macOS IOKit's IOLLEvent.h.
struct ShortcutModifierState {
    private(set) var pressed=Set<UInt32>()
    @discardableResult mutating func update(code:UInt32,flags:NSEvent.ModifierFlags)->Bool? {
        guard let key=ShortcutModifier.find(code) else{return nil}
        let family=ShortcutModifier.keys.filter{$0.flag==key.flag}
        let old=pressed
        if !flags.contains(key.flag) {
            for member in family {pressed.remove(member.code)}
        } else if key.deviceMask==0 {
            pressed.insert(code)
        } else if family.contains(where:{flags.rawValue & $0.deviceMask != 0}) {
            for member in family {
                if flags.rawValue & member.deviceMask != 0 {pressed.insert(member.code)}
                else {pressed.remove(member.code)}
            }
        } else if pressed.contains(code) {
            // Some keyboards report only the aggregate flag on a side change.
            pressed.remove(code)
        } else {
            pressed.insert(code)
        }
        if old==pressed{return nil}
        return pressed.contains(code)
    }
    mutating func clear(){pressed.removeAll()}
}

/// A physical key plus Carbon modifier mask, a set of standalone modifiers, or an extra mouse
/// button (middle, back, forward and other side buttons) with optional modifiers.
struct ShortcutBinding: Hashable {
    let keyCode: UInt32
    let modifiers: UInt32
    let isFn: Bool
    let keyName: String
    let modifierKeys: [UInt32]
    /// AppKit/CoreGraphics button number: 2 is the middle button, 3 and 4 the usual side buttons.
    /// Left (0) and right (1) are never allowed. nil for keyboard shortcuts.
    let mouseButton: Int?
    var physicalModifiers: [UInt32] { isFn ? [UInt32(kVK_Function)]:modifierKeys }
    var isModifierOnly: Bool { !physicalModifiers.isEmpty }
    var isMouse: Bool { mouseButton != nil }
    static let mouseButtons=2...31
    static func mouseName(_ button:Int)->String {
        switch button {
        case 2: return "Middle Click"
        case 3: return "Mouse Back"
        case 4: return "Mouse Forward"
        default: return "Mouse \(button+1)"
        }
    }
    var identity: String {
        if isFn{return "fn"}
        if let mouseButton{return "mouse:\(mouseButton):\(modifiers)"}
        if isModifierOnly{return "mods:"+physicalModifiers.map(String.init).joined(separator:",")}
        return "\(keyCode):\(modifiers)"
    }
    var labels: [String] {
        if isModifierOnly { return physicalModifiers.compactMap{ShortcutModifier.find($0)?.label} }
        var result: [String] = []
        for (mask,label) in [(UInt32(controlKey),"⌃"),(UInt32(optionKey),"⌥"),(UInt32(shiftKey),"⇧"),(UInt32(cmdKey),"⌘")] where modifiers & mask != 0 { result.append(label) }
        result.append(keyName);return result
    }
    var display: String { labels.joined(separator:" ") }
    var json: [String:Any] {
        var value:[String:Any]=["keyCode":Int(keyCode),"modifiers":Int(modifiers),"fn":isFn,"name":keyName]
        if !modifierKeys.isEmpty {value["modifierKeys"]=modifierKeys.map(Int.init)}
        if let mouseButton {value["mouseButton"]=mouseButton}
        return value
    }
    init(keyCode:UInt32,modifiers:UInt32,name:String,isFn:Bool=false,modifierKeys:[UInt32]=[],mouseButton:Int?=nil){
        self.keyCode=keyCode;self.modifiers=modifiers;self.keyName=name;self.isFn=isFn;self.modifierKeys=modifierKeys.sorted();self.mouseButton=mouseButton
    }
    static func mouse(_ button:Int,modifiers:UInt32=0)->ShortcutBinding {
        ShortcutBinding(keyCode:0,modifiers:modifiers,name:mouseName(button),mouseButton:button)
    }
    init?(_ raw:[String:Any]){
        guard let code=raw["keyCode"] as? Int,let mods=raw["modifiers"] as? Int,let name=raw["name"] as? String,code>=0,code<=127,mods>=0,mods<=65535,!name.isEmpty else{return nil}
        let keys=raw["modifierKeys"] as? [Int] ?? []
        guard keys.allSatisfy({(0...127).contains($0)}) else{return nil}
        let button=raw["mouseButton"] as? Int
        self.init(keyCode:UInt32(code),modifiers:UInt32(mods),name:name,isFn:raw["fn"] as? Bool ?? false,modifierKeys:keys.map(UInt32.init),mouseButton:button)
        guard validationError==nil else{return nil}
    }
    static let fn=ShortcutBinding(keyCode:UInt32(kVK_Function),modifiers:0,name:"fn",isFn:true)
    static func modifierOnly(_ keys:Set<UInt32>)->ShortcutBinding? {
        let ordered=keys.sorted()
        guard let first=ordered.first,ordered.allSatisfy({ShortcutModifier.find($0) != nil}) else{return nil}
        if ordered==[UInt32(kVK_Function)] {return .fn}
        return ShortcutBinding(keyCode:first,modifiers:0,name:ordered.compactMap{ShortcutModifier.find($0)?.label}.joined(separator:" + "),modifierKeys:ordered)
    }
    static let rightOption=modifierOnly([UInt32(kVK_RightOption)])!
    static let rightControl=modifierOnly([UInt32(kVK_RightControl)])!
    static let controlSpace=ShortcutBinding(keyCode:UInt32(kVK_Space),modifiers:UInt32(controlKey),name:"Space")

    /// Keys used for typing: one of these alone would steal it from every app, so it needs
    /// Control, Option or Command. Every other key (F1–F20, keypad, Insert/Help, Home, End,
    /// Page Up/Down, Forward Delete, the PC Menu key, extra keys on external keyboards) may be
    /// used on its own.
    static func isTypingKey(_ code:UInt32)->Bool {
        code<=51 || code==UInt32(kVK_Escape) || code==UInt32(kVK_JIS_Yen) || code==UInt32(kVK_JIS_Underscore) || (UInt32(kVK_LeftArrow)...UInt32(kVK_UpArrow)).contains(code)
    }

    var validationError:String? {
        if let mouseButton {
            if !Self.mouseButtons.contains(mouseButton){return "Use the middle button or a side button on your mouse."}
            if isFn || !modifierKeys.isEmpty || keyCode != 0 {return "Invalid mouse shortcut."}
            if modifiers & ~UInt32(controlKey|optionKey|shiftKey|cmdKey) != 0 {return "Unsupported modifier."}
            return nil
        }
        if isFn{return keyCode==UInt32(kVK_Function) && modifiers==0 && modifierKeys.isEmpty ? nil:"Invalid Fn shortcut."}
        if isModifierOnly {
            let keys=modifierKeys.compactMap(ShortcutModifier.find)
            if keys.count != modifierKeys.count || Set(modifierKeys).count != keys.count || modifiers != 0 || keyCode != modifierKeys.first {return "Invalid modifier shortcut."}
            if keys.count>3{return "Use three keys or fewer."}
            if modifierKeys==[UInt32(kVK_Function)]{return "Use Fn as its own shortcut."}
            if Set(keys.map{$0.flag.rawValue}).count != keys.count{return "Choose either the left or right version of a modifier."}
            return nil
        }
        let allowed=UInt32(controlKey|optionKey|shiftKey|cmdKey)
        if modifiers & ~allowed != 0 {return "Unsupported modifier."}
        if keyCode==UInt32(kVK_Escape) {return "Escape is reserved for cancelling dictation."}
        if ShortcutModifier.find(keyCode) != nil {return "Click the shortcut field and press and release the modifier key."}
        if modifiers & UInt32(controlKey|optionKey|cmdKey)==0 && Self.isTypingKey(keyCode){return "Letters, numbers and typing keys need Control, Option or Command. Function keys, keypad keys and extra keys work on their own."}
        if modifiers==UInt32(cmdKey) && [UInt32(kVK_ANSI_Q),UInt32(kVK_ANSI_W),UInt32(kVK_ANSI_C),UInt32(kVK_ANSI_V),UInt32(kVK_Tab),UInt32(kVK_Space)].contains(keyCode){return "That shortcut is reserved for common macOS actions."}
        return nil
    }
    static func capture(_ event:NSEvent)->ShortcutBinding? {
        let f=event.modifierFlags;var m:UInt32=0
        if f.contains(.control){m |= UInt32(controlKey)};if f.contains(.option){m |= UInt32(optionKey)};if f.contains(.shift){m |= UInt32(shiftKey)};if f.contains(.command){m |= UInt32(cmdKey)}
        let key=UInt32(event.keyCode)
        let special:[UInt32:String]=[UInt32(kVK_Help):"Insert",UInt32(kVK_ContextualMenu):"Menu",UInt32(kVK_ANSI_KeypadEnter):"Keypad Enter",UInt32(kVK_ANSI_KeypadClear):"Keypad Clear",UInt32(kVK_ANSI_KeypadDecimal):"Keypad .",UInt32(kVK_ANSI_KeypadMultiply):"Keypad *",UInt32(kVK_ANSI_KeypadPlus):"Keypad +",UInt32(kVK_ANSI_KeypadDivide):"Keypad /",UInt32(kVK_ANSI_KeypadMinus):"Keypad -",UInt32(kVK_ANSI_KeypadEquals):"Keypad =",UInt32(kVK_ANSI_Keypad0):"Keypad 0",UInt32(kVK_ANSI_Keypad1):"Keypad 1",UInt32(kVK_ANSI_Keypad2):"Keypad 2",UInt32(kVK_ANSI_Keypad3):"Keypad 3",UInt32(kVK_ANSI_Keypad4):"Keypad 4",UInt32(kVK_ANSI_Keypad5):"Keypad 5",UInt32(kVK_ANSI_Keypad6):"Keypad 6",UInt32(kVK_ANSI_Keypad7):"Keypad 7",UInt32(kVK_ANSI_Keypad8):"Keypad 8",UInt32(kVK_ANSI_Keypad9):"Keypad 9",UInt32(kVK_JIS_Eisu):"Eisu",UInt32(kVK_JIS_Kana):"Kana",UInt32(kVK_Space):"Space",UInt32(kVK_Return):"Return",UInt32(kVK_Tab):"Tab",UInt32(kVK_Delete):"Delete",UInt32(kVK_ForwardDelete):"Forward Delete",UInt32(kVK_LeftArrow):"←",UInt32(kVK_RightArrow):"→",UInt32(kVK_UpArrow):"↑",UInt32(kVK_DownArrow):"↓",UInt32(kVK_Home):"Home",UInt32(kVK_End):"End",UInt32(kVK_PageUp):"Page Up",UInt32(kVK_PageDown):"Page Down"]
        let fs:[Int]=[kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
        let typed=event.charactersIgnoringModifiers?.trimmingCharacters(in:.whitespacesAndNewlines.union(.controlCharacters)).uppercased() ?? ""
        let name=special[key] ?? fs.firstIndex(of:Int(key)).map{"F\($0+1)"} ?? (typed.isEmpty || typed.unicodeScalars.contains{$0.properties.generalCategory == .privateUse} ? "Key \(key)":typed)
        return ShortcutBinding(keyCode:key,modifiers:m,name:name)
    }
    static func carbonModifiers(_ flags:NSEvent.ModifierFlags)->UInt32 {
        var mask:UInt32=0
        if flags.contains(.control){mask |= UInt32(controlKey)}
        if flags.contains(.option){mask |= UInt32(optionKey)}
        if flags.contains(.shift){mask |= UInt32(shiftKey)}
        if flags.contains(.command){mask |= UInt32(cmdKey)}
        return mask
    }
    func withFlags(_ flags:NSEvent.ModifierFlags)->ShortcutBinding {
        if let mouseButton {return .mouse(mouseButton,modifiers:Self.carbonModifiers(flags))}
        return ShortcutBinding(keyCode:keyCode,modifiers:Self.carbonModifiers(flags),name:keyName)
    }
}

/// Only active while the shortcut editor is listening. The complete chord is
/// shown while down and accepted on the first participating key release.
struct ShortcutCaptureReader {
    enum Result { case none, changed([String]), complete(ShortcutBinding), cancel, error(String) }
    private var modifiers=ShortcutModifierState()
    private var base:ShortcutBinding?
    private var candidate:ShortcutBinding?

    mutating func event(_ event:NSEvent)->Result {
        let code=UInt32(event.keyCode)
        if event.type == .flagsChanged {return modifier(code:code,flags:event.modifierFlags)}
        if event.type == .keyDown {
            if code==UInt32(kVK_Escape){return .cancel}
            if event.isARepeat{return .none}
            guard let binding=ShortcutBinding.capture(event) else{return .none}
            if event.modifierFlags.contains(.function),modifiers.pressed.contains(UInt32(kVK_Function)) {
                return .error("Use Fn alone or another modifier with this key.")
            }
            return keyDown(binding)
        }
        if event.type == .keyUp {return keyUp(code)}
        if event.type == .otherMouseDown {return mouseDown(event.buttonNumber,flags:event.modifierFlags)}
        if event.type == .otherMouseUp {return mouseUp(event.buttonNumber)}
        return .none
    }
    /// An extra mouse button (middle or side). Left and right clicks never reach here.
    mutating func mouseDown(_ button:Int,flags:NSEvent.ModifierFlags)->Result {
        guard ShortcutBinding.mouseButtons.contains(button) else{return .none}
        if modifiers.pressed.contains(UInt32(kVK_Function)) {
            return .error("Fn can't be combined with a mouse button. Use Control, Option, Shift or Command.")
        }
        if let base,base.mouseButton != button {
            return .error("Use one mouse button with your modifiers.")
        }
        let binding=ShortcutBinding.mouse(button,modifiers:ShortcutBinding.carbonModifiers(flags))
        base=binding;candidate=binding
        return .changed(binding.labels)
    }
    mutating func mouseUp(_ button:Int)->Result {
        guard base?.mouseButton==button,let candidate else{return .none}
        return .complete(candidate)
    }
    mutating func modifier(code:UInt32,flags:NSEvent.ModifierFlags)->Result {
        guard let down=modifiers.update(code:code,flags:flags) else{return .none}
        if !down {
            if let candidate {return .complete(candidate)}
            return .none
        }
        candidate=base?.withFlags(flags) ?? ShortcutBinding.modifierOnly(modifiers.pressed)
        return .changed(candidate?.labels ?? [])
    }
    mutating func keyDown(_ binding:ShortcutBinding)->Result {
        if let base,base.isMouse || base.keyCode != binding.keyCode {
            return .error("Use one regular key with your modifiers.")
        }
        base=binding;candidate=binding
        return .changed(binding.labels)
    }
    mutating func keyUp(_ code:UInt32)->Result {
        guard let base,!base.isMouse,base.keyCode==code,let candidate else{return .none}
        return .complete(candidate)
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
        var standalone=[Set<UInt32>]()
        for item in hold+handsFree {
            if let error=item.validationError{return error}
            if !seen.insert(item.identity).inserted{return "\(item.display) is already assigned. Choose a different shortcut."}
            if item.isModifierOnly {
                let keys=Set(item.physicalModifiers)
                if standalone.contains(where:{$0.isSubset(of:keys) || keys.isSubset(of:$0)}) {
                    return "These modifier shortcuts overlap. Choose different keys for each action."
                }
                standalone.append(keys)
            }
        }
        return nil
    }
}

/// Which mouse shortcut a button press belongs to. A press matches only with exactly the bound
/// modifiers; its release always ends the shortcut it started, even if modifiers changed.
struct MouseShortcutMatcher {
    private(set) var bindings=[UInt32:ShortcutBinding]()
    private var held=[Int:UInt32]()
    var isEmpty:Bool{bindings.isEmpty}
    var buttons:Set<Int>{Set(bindings.values.compactMap(\.mouseButton))}
    mutating func add(_ id:UInt32,_ binding:ShortcutBinding){bindings[id]=binding}
    /// The shortcut id this press starts, or nil when it is not a shortcut (let it through).
    mutating func down(button:Int,flags:NSEvent.ModifierFlags)->UInt32? {
        let mask=ShortcutBinding.carbonModifiers(flags)
        guard let id=bindings.first(where:{$0.value.mouseButton==button && $0.value.modifiers==mask})?.key else{return nil}
        held[button]=id;return id
    }
    /// The shortcut id this release ends, or nil when its press wasn't one.
    mutating func up(button:Int)->UInt32? {held.removeValue(forKey:button)}
    /// Ids still held, for a release when monitoring stops.
    mutating func releaseAll()->[UInt32] {defer{held.removeAll()};return Array(held.values)}
    mutating func removeAll(){bindings.removeAll();held.removeAll()}
}

/// Registered Carbon chords handle ordinary keyboard shortcuts on every
/// keyboard. The optional flags-only monitor resolves standalone modifiers.
/// Extra mouse buttons go through an event tap that swallows bound clicks (so Back doesn't also
/// go back in the browser); without Accessibility it falls back to a plain monitor.
final class GlobalShortcutRouter {
    private var config=ShortcutConfiguration.defaults
    private var handler:EventHandlerRef?
    private var refs:[UInt32:EventHotKeyRef]=[:]
    private var roles:[UInt32:ShortcutRole]=[:]
    private var pressed=Set<UInt32>();private var activeHold:UInt32?
    private var modifierGlobal:Any?;private var modifierLocal:Any?
    private var modifierBindings=[UInt32:Set<UInt32>]()
    private var modifierState=ShortcutModifierState()
    private var mouse=MouseShortcutMatcher()
    private var mouseTap:CFMachPort?;private var mouseTapSource:CFRunLoopSource?
    private var mouseGlobal:Any?;private var mouseLocal:Any?
    private let headset=HeadsetButtonMonitor()
    /// The wired earphone button is claimed only while Live is on; otherwise it controls music.
    private var headsetEnabled=false
    private var escape:EventHotKeyRef?
    private var suspended=false
    private static let signature:OSType=0x46444B31
    private static let escapeID:UInt32=2
    private static let recoverID:UInt32=4
    var onHoldDown:()->Bool={false};var onHoldUp:()->Void={};var onToggle:()->Void={};var onCancel:()->Void={}
    var onRecover:()->Void={}
    /// The wired earphone button was pressed (Live: press to start, press again to stop).
    var onHeadsetPress:()->Void={}
    init(){
        headset.onDown={[weak self] in
            guard let self,!self.suspended,self.headsetEnabled,self.activeHold==nil else{return}
            self.onHeadsetPress()
        }
    }
    func setHeadsetEnabled(_ enabled:Bool){
        guard enabled != headsetEnabled else{return}
        headsetEnabled=enabled;refreshPermissions()
    }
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
    func configure(_ next:ShortcutConfiguration,allowPartial:Bool=false)->String?{
        if let error=next.validationError{return error}
        guard installHandler() else{return "Could not register global shortcuts."}
        clear();suspended=false
        var unavailable:[String]=[]
        var id:UInt32=10
        for role in ShortcutRole.allCases {for binding in next[role] {
            if binding.isModifierOnly {
                modifierBindings[id]=Set(binding.physicalModifiers)
                roles[id]=role;id+=1;continue
            }
            if binding.isMouse {
                mouse.add(id,binding)
                roles[id]=role;id+=1;continue
            }
            var ref:EventHotKeyRef?
            let result=RegisterEventHotKey(binding.keyCode,binding.modifiers,EventHotKeyID(signature:Self.signature,id:id),GetApplicationEventTarget(),0,&ref)
            guard result==noErr,let ref else {
                if allowPartial{unavailable.append(binding.display);continue}
                clear();suspended=true;return "\(binding.display) is unavailable. It may be used by another app or macOS."
            }
            refs[id]=ref;roles[id]=role;id+=1
        }}
        // If another app or an existing binding owns the recovery chord,
        // leave that binding intact and keep ordinary dictation working.
        let recoveryCode=UInt32(kVK_ANSI_V), recoveryModifiers=UInt32(controlKey|cmdKey)
        if !(next.hold+next.handsFree).contains(where:{$0.keyCode==recoveryCode && $0.modifiers==recoveryModifiers}) {
            var recovery:EventHotKeyRef?
            if RegisterEventHotKey(recoveryCode,recoveryModifiers,EventHotKeyID(signature:Self.signature,id:Self.recoverID),GetApplicationEventTarget(),0,&recovery)==noErr, let recovery {refs[Self.recoverID]=recovery}
        }
        config=next;refreshPermissions()
        return unavailable.isEmpty ? nil:"Unavailable: \(unavailable.joined(separator:" · ")). Other shortcuts are still enabled."
    }
    func refreshPermissions(){
        if !suspended,headsetEnabled,CGPreflightPostEventAccess() {headset.start()} else {headset.stop()}
        refreshMouseMonitoring()
        guard !suspended,!modifierBindings.isEmpty else {removeModifierMonitoring();return}
        if modifierLocal==nil {
            modifierLocal=NSEvent.addLocalMonitorForEvents(matching:.flagsChanged){[weak self] event in
                self?.receiveModifier(event);return event
            }
        }
        guard AXIsProcessTrusted() || CGPreflightListenEventAccess() else {
            if let modifierGlobal{NSEvent.removeMonitor(modifierGlobal);self.modifierGlobal=nil;releaseModifiers()}
            return
        }
        if modifierGlobal==nil {
            modifierGlobal=NSEvent.addGlobalMonitorForEvents(matching:.flagsChanged){[weak self] event in self?.receiveModifier(event)}
        }
    }
    // MARK: Mouse buttons

    private func refreshMouseMonitoring(){
        guard !suspended,!mouse.isEmpty else {removeMouseMonitoring();return}
        if let mouseTap {
            if !CGEvent.tapIsEnabled(tap:mouseTap) {CGEvent.tapEnable(tap:mouseTap,enable:true)}
            return
        }
        // An active tap needs Accessibility. It is the only way to keep a bound side button from
        // also doing Back/Forward in the frontmost app.
        if AXIsProcessTrusted(),installMouseTap() {removeMouseMonitors();return}
        if mouseLocal==nil {
            mouseLocal=NSEvent.addLocalMonitorForEvents(matching:[.otherMouseDown,.otherMouseUp]){[weak self] event in
                guard let self else{return event}
                return self.handleMouse(button:event.buttonNumber,down:event.type == .otherMouseDown,flags:event.modifierFlags) ? nil:event
            }
        }
        if mouseGlobal==nil {
            mouseGlobal=NSEvent.addGlobalMonitorForEvents(matching:[.otherMouseDown,.otherMouseUp]){[weak self] event in
                _=self?.handleMouse(button:event.buttonNumber,down:event.type == .otherMouseDown,flags:event.modifierFlags)
            }
        }
    }
    private func installMouseTap()->Bool{
        let mask=(1<<CGEventType.otherMouseDown.rawValue)|(1<<CGEventType.otherMouseUp.rawValue)
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:CGEventMask(mask),callback:{_,type,event,owner in
            guard let owner else{return Unmanaged.passUnretained(event)}
            let router=Unmanaged<GlobalShortcutRouter>.fromOpaque(owner).takeUnretainedValue()
            switch type {
            case .tapDisabledByTimeout,.tapDisabledByUserInput:
                if let tap=router.mouseTap{CGEvent.tapEnable(tap:tap,enable:true)}
                return Unmanaged.passUnretained(event)
            case .otherMouseDown,.otherMouseUp:
                let button=Int(event.getIntegerValueField(.mouseEventButtonNumber))
                let flags=NSEvent.ModifierFlags(rawValue:UInt(event.flags.rawValue))
                return router.handleMouse(button:button,down:type == .otherMouseDown,flags:flags) ? nil:Unmanaged.passUnretained(event)
            default:
                return Unmanaged.passUnretained(event)
            }
        },userInfo:Unmanaged.passUnretained(self).toOpaque()) else{return false}
        let source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0)
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
        mouseTap=tap;mouseTapSource=source
        return true
    }
    /// Returns true when the click belongs to a shortcut and should not reach other apps.
    @discardableResult func handleMouse(button:Int,down:Bool,flags:NSEvent.ModifierFlags)->Bool{
        guard !suspended else{return false}
        if down {
            guard let id=mouse.down(button:button,flags:flags) else{return false}
            receive(id,down:true);return true
        }
        guard let id=mouse.up(button:button) else{return false}
        receive(id,down:false);return true
    }
    private func removeMouseMonitors(){
        if let mouseGlobal{NSEvent.removeMonitor(mouseGlobal)}
        if let mouseLocal{NSEvent.removeMonitor(mouseLocal)}
        mouseGlobal=nil;mouseLocal=nil
    }
    private func removeMouseMonitoring(){
        removeMouseMonitors()
        if let mouseTap {
            CGEvent.tapEnable(tap:mouseTap,enable:false)
            if let mouseTapSource{CFRunLoopRemoveSource(CFRunLoopGetMain(),mouseTapSource,.commonModes)}
            CFMachPortInvalidate(mouseTap)
        }
        mouseTap=nil;mouseTapSource=nil
        for id in mouse.releaseAll() {
            pressed.remove(id)
            if activeHold==id{activeHold=nil;onHoldUp()}
        }
    }

    private func receiveModifier(_ event:NSEvent){
        handleModifier(code:UInt32(event.keyCode),flags:event.modifierFlags)
    }
    func handleModifier(code:UInt32,flags:NSEvent.ModifierFlags){
        guard !suspended,let down=modifierState.update(code:code,flags:flags) else{return}
        // Release existing modifier shortcuts first. Never start a subset
        // merely because a larger combination is being released.
        for (id,keys) in modifierBindings where pressed.contains(id) && keys != modifierState.pressed {
            receive(id,down:false)
        }
        if down,let match=modifierBindings.first(where:{$0.value==modifierState.pressed}) {
            receive(match.key,down:true)
        }
    }
    private func receive(_ id:UInt32,down:Bool){
        if id==Self.escapeID {if down{onCancel()};return}
        if id==Self.recoverID {if !suspended && !down{onRecover()};return}
        guard !suspended,let role=roles[id] else{return}
        if down {guard pressed.insert(id).inserted else{return};if role == .hold {if activeHold==nil,onHoldDown(){activeHold=id}}else{onToggle()}}
        else {pressed.remove(id);if activeHold==id{activeHold=nil;onHoldUp()}}
    }
    func reserveEscape(){guard escape==nil,installHandler() else{return};RegisterEventHotKey(UInt32(kVK_Escape),0,EventHotKeyID(signature:Self.signature,id:Self.escapeID),GetApplicationEventTarget(),0,&escape)}
    func releaseEscape(){if let escape{UnregisterEventHotKey(escape);self.escape=nil}}
    private func releaseModifiers(){
        modifierState.clear()
        for id in modifierBindings.keys {
            pressed.remove(id)
            if activeHold==id{activeHold=nil;onHoldUp()}
        }
    }
    private func removeModifierMonitoring(){
        if let modifierGlobal{NSEvent.removeMonitor(modifierGlobal)}
        if let modifierLocal{NSEvent.removeMonitor(modifierLocal)}
        modifierGlobal=nil;modifierLocal=nil;releaseModifiers()
    }
    private func clear(){
        headset.stop()
        for ref in refs.values{UnregisterEventHotKey(ref)}
        refs.removeAll();removeModifierMonitoring();modifierBindings.removeAll()
        removeMouseMonitoring();mouse.removeAll()
        roles.removeAll();pressed.removeAll();activeHold=nil
    }
}
