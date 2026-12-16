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
        guard let key=ShortcutModifier.find(code) else{
            // Not a modifier key code at all, yet a modifier change (a remapped key such as
            // Caps Lock made Control): read it from the flags alone.
            let old=pressed;reconcile(flags:flags,except:[])
            return old==pressed ? nil : !pressed.isSubset(of:old)
        }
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
        if old==pressed {reconcile(flags:flags,except:key.flag)}
        if old==pressed{return nil}
        // Down when a key joined in, up when one was let go.
        return !pressed.isSubset(of:old)
    }
    /// A modifier change the key code doesn't explain: the key is swapped for another one
    /// (System Settings → Keyboard → Modifier Keys for that keyboard, Karabiner, a keyboard's own
    /// Windows/Mac switch), so the event names one key while the flags say another changed.
    /// Every other modifier is read again from the flags, which say what macOS will act on.
    /// Fn is left alone: it can be heard from the keyboard hardware when macOS's flags miss it.
    private mutating func reconcile(flags:NSEvent.ModifierFlags,except changed:NSEvent.ModifierFlags){
        for flag in [NSEvent.ModifierFlags.control,.option,.shift,.command] where flag != changed {
            let family=ShortcutModifier.keys.filter{$0.flag==flag}
            if !flags.contains(flag) {for member in family {pressed.remove(member.code)};continue}
            if family.contains(where:{flags.rawValue & $0.deviceMask != 0}) {
                for member in family {
                    if flags.rawValue & member.deviceMask != 0 {pressed.insert(member.code)} else {pressed.remove(member.code)}
                }
            } else if !family.contains(where:{pressed.contains($0.code)}), let left=family.first {
                pressed.insert(left.code)
            }
        }
    }
    mutating func clear(){pressed.removeAll()}
    /// The key is already held according to this state, yet this event says it went down
    /// again: either a duplicate, or its release never arrived (the Mac slept or locked, or a
    /// password field had the keyboard). Without handling it, the next press after a lost
    /// release did nothing.
    func missedRelease(code:UInt32,flags:NSEvent.ModifierFlags)->Bool {
        guard pressed.contains(code),let key=ShortcutModifier.find(code),flags.contains(key.flag) else{return false}
        return key.deviceMask==0 || flags.rawValue & key.deviceMask != 0
    }
    /// Lets go of every key macOS says is no longer down (`flags` is the keyboard's real
    /// state, from CGEventSource). True when something was let go.
    @discardableResult mutating func sync(flags:NSEvent.ModifierFlags)->Bool {
        let old=pressed
        for code in pressed {
            guard let key=ShortcutModifier.find(code) else{pressed.remove(code);continue}
            if !flags.contains(key.flag) {pressed.remove(code)}
        }
        return old != pressed
    }
}

/// Control and Option pressed together and let go, twice in quick succession, with nothing else
/// in between: Live dictate on or off. Left or right keys both count; a third modifier or any
/// other key (Control-Option-arrow, a VoiceOver command…) makes it something else.
struct ModifierDoubleTap {
    var tapLength: TimeInterval = 0.4
    var window: TimeInterval = 0.5
    private var downAt: TimeInterval?
    private var lastTap: TimeInterval?
    private var spoiled = false
    private static let families: [NSEvent.ModifierFlags] = [.control, .option]

    private static func flags(_ pressed: Set<UInt32>) -> [NSEvent.ModifierFlags]? {
        var seen: [NSEvent.ModifierFlags] = []
        for code in pressed {
            guard let key = ShortcutModifier.find(code), families.contains(key.flag) else { return nil }
            if !seen.contains(key.flag) { seen.append(key.flag) }
        }
        return seen
    }
    /// The held modifiers changed. True when this completes a double press.
    mutating func changed(_ pressed: Set<UInt32>, at time: TimeInterval) -> Bool {
        guard let held = Self.flags(pressed) else { spoil(); return false }
        if held.count == 2 {
            if downAt == nil { downAt = time; spoiled = false }
            return false
        }
        guard pressed.isEmpty, let down = downAt else { return false }
        downAt = nil
        guard !spoiled, time - down < tapLength else { lastTap = nil; return false }
        if let lastTap, down - lastTap <= window { self.lastTap = nil; return true }
        lastTap = time
        return false
    }
    /// Another key or modifier joined in.
    mutating func spoil() { spoiled = true; lastTap = nil }
}

/// A physical key plus Carbon modifier mask, or a set of standalone modifiers.
struct ShortcutBinding: Hashable {
    let keyCode: UInt32
    let modifiers: UInt32
    let isFn: Bool
    let keyName: String
    let modifierKeys: [UInt32]
    /// An extra mouse button (2 middle, 3 back, 4 forward, 5 and up: more side buttons), with
    /// `modifiers` held. Never 0 or 1, the left and right buttons. nil for keyboard shortcuts.
    let mouseButton: Int?
    var physicalModifiers: [UInt32] { isFn ? [UInt32(kVK_Function)]:modifierKeys }
    var isModifierOnly: Bool { !physicalModifiers.isEmpty }
    var identity: String {
        if isFn{return "fn"}
        if isModifierOnly{return "mods:"+physicalModifiers.map(String.init).joined(separator:",")}
        if let mouseButton{return "mouse:\(mouseButton):\(modifiers)"}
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
        self.keyCode=keyCode;self.modifiers=modifiers;self.keyName=name;self.isFn=isFn;self.modifierKeys=modifierKeys.sorted()
        self.mouseButton=mouseButton
    }
    init?(_ raw:[String:Any]){
        guard let code=raw["keyCode"] as? Int,let mods=raw["modifiers"] as? Int,let name=raw["name"] as? String,code>=0,code<=127,mods>=0,mods<=65535,!name.isEmpty else{return nil}
        let keys=raw["modifierKeys"] as? [Int] ?? []
        guard keys.allSatisfy({(0...127).contains($0)}) else{return nil}
        self.init(keyCode:UInt32(code),modifiers:UInt32(mods),name:name,isFn:raw["fn"] as? Bool ?? false,modifierKeys:keys.map(UInt32.init),mouseButton:raw["mouseButton"] as? Int)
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
    static func mouse(_ button:Int,modifiers:UInt32=0)->ShortcutBinding {
        let name:String
        switch button {
        case 2: name="Middle Click"
        case 3: name="Mouse Back"
        case 4: name="Mouse Forward"
        default: name="Mouse Button \(button+1)"
        }
        return ShortcutBinding(keyCode:0,modifiers:modifiers,name:name,mouseButton:button)
    }
    /// The Carbon modifier mask (what RegisterEventHotKey and the saved shortcuts use) for flags.
    static func carbonModifiers(_ flags:NSEvent.ModifierFlags)->UInt32 {
        var mask:UInt32=0
        if flags.contains(.control){mask |= UInt32(controlKey)}
        if flags.contains(.option){mask |= UInt32(optionKey)}
        if flags.contains(.shift){mask |= UInt32(shiftKey)}
        if flags.contains(.command){mask |= UInt32(cmdKey)}
        return mask
    }
    /// Keys that type nothing, so they can be a shortcut without a modifier. Mice, macro pads and
    /// keyboards' extra keys often send these (F13–F20 above all).
    static let standaloneKeys:Set<UInt32>=Set([kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20,kVK_Help,kVK_Home,kVK_End,kVK_PageUp,kVK_PageDown].map{UInt32($0)})

    var validationError:String? {
        let allowed=UInt32(controlKey|optionKey|shiftKey|cmdKey)
        if let mouseButton {
            if isFn || !modifierKeys.isEmpty || keyCode != 0 || modifiers & ~allowed != 0 {return "Invalid mouse shortcut."}
            if mouseButton<2 {return "The left and right mouse buttons can't be shortcuts. Use another button on your mouse."}
            if mouseButton>31 {return "Invalid mouse shortcut."}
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
        if modifiers & ~allowed != 0 {return "Unsupported modifier."}
        if keyCode==UInt32(kVK_Escape) {return "Escape is reserved for cancelling dictation."}
        if ShortcutModifier.find(keyCode) != nil {return "Click the shortcut field and press and release the modifier key."}
        if modifiers & UInt32(controlKey|optionKey|cmdKey)==0 && !Self.standaloneKeys.contains(keyCode){return "Use a modifier on its own, Control/Option/Command with a key, a function key or a mouse button."}
        if modifiers==UInt32(cmdKey) && [UInt32(kVK_ANSI_Q),UInt32(kVK_ANSI_W),UInt32(kVK_ANSI_C),UInt32(kVK_ANSI_V),UInt32(kVK_Tab),UInt32(kVK_Space)].contains(keyCode){return "That shortcut is reserved for common macOS actions."}
        return nil
    }
    static func capture(_ event:NSEvent)->ShortcutBinding? {
        let m=carbonModifiers(event.modifierFlags)
        let key=UInt32(event.keyCode)
        let special:[UInt32:String]=[UInt32(kVK_Help):"Insert",UInt32(kVK_Space):"Space",UInt32(kVK_Return):"Return",UInt32(kVK_Tab):"Tab",UInt32(kVK_Delete):"Delete",UInt32(kVK_ForwardDelete):"Forward Delete",UInt32(kVK_LeftArrow):"←",UInt32(kVK_RightArrow):"→",UInt32(kVK_UpArrow):"↑",UInt32(kVK_DownArrow):"↓",UInt32(kVK_Home):"Home",UInt32(kVK_End):"End",UInt32(kVK_PageUp):"Page Up",UInt32(kVK_PageDown):"Page Down"]
        let fs:[Int]=[kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
        let name=special[key] ?? fs.firstIndex(of:Int(key)).map{"F\($0+1)"} ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(key)"
        return ShortcutBinding(keyCode:key,modifiers:m,name:name)
    }
    func withFlags(_ flags:NSEvent.ModifierFlags)->ShortcutBinding {
        ShortcutBinding(keyCode:keyCode,modifiers:Self.carbonModifiers(flags),name:keyName,mouseButton:mouseButton)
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
        // A mouse event has no key code (reading one raises an exception): handle it first.
        if event.type == .otherMouseDown || event.type == .otherMouseUp {
            return mouse(button:event.buttonNumber,down:event.type == .otherMouseDown,flags:event.modifierFlags)
        }
        guard [.keyDown,.keyUp,.flagsChanged].contains(event.type) else{return .none}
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
        return .none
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
    /// An extra mouse button, with whatever modifiers are held. The left and right buttons are
    /// ignored: they click the editor itself.
    mutating func mouse(button:Int,down:Bool,flags:NSEvent.ModifierFlags)->Result {
        guard button>=2 else{return .none}
        if down {
            if let base,base.mouseButton != button {return .error("Use one mouse button, on its own or with modifiers.")}
            let binding=ShortcutBinding.mouse(button,modifiers:ShortcutBinding.carbonModifiers(flags))
            base=binding;candidate=binding
            return .changed(binding.labels)
        }
        guard base?.mouseButton==button,let candidate else{return .none}
        return .complete(candidate)
    }
    mutating func keyDown(_ binding:ShortcutBinding)->Result {
        if base?.mouseButton != nil {return .error("Use a mouse button on its own or with modifiers, not with another key.")}
        if let base,base.keyCode != binding.keyCode {
            return .error("Use one regular key with your modifiers.")
        }
        base=binding;candidate=binding
        return .changed(binding.labels)
    }
    mutating func keyUp(_ code:UInt32)->Result {
        guard let base,base.mouseButton==nil,base.keyCode==code,let candidate else{return .none}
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

/// Registered Carbon chords handle ordinary keyboard shortcuts on every
/// keyboard. The optional flags-only monitor resolves standalone modifiers, and
/// MouseButtonTap the extra buttons of any mouse.
final class GlobalShortcutRouter {
    private var config=ShortcutConfiguration.defaults
    private var handler:EventHandlerRef?
    private var refs:[UInt32:EventHotKeyRef]=[:]
    private var roles:[UInt32:ShortcutRole]=[:]
    private var pressed=Set<UInt32>();private var activeHold:UInt32?
    private var modifierGlobal:Any?;private var modifierLocal:Any?
    private var modifierBindings=[UInt32:Set<UInt32>]()
    private var modifierState=ShortcutModifierState()
    private let headset=HeadsetButtonMonitor()
    /// Fn read from the keyboard hardware, so it still works under Secure Input or when another
    /// app's event tap swallows it (see FnKeyReader).
    private let fnReader=FnKeyReader()
    /// Modifier changes and key presses from every app (see KeyEventTap). Falls back to a global
    /// NSEvent monitor where a tap can't be made.
    private let keyTap=KeyEventTap()
    /// Extra mouse buttons bound as shortcuts (see MouseButtonTap), by shortcut id.
    private let mouseTap=MouseButtonTap()
    private var mouseBindings=[UInt32:MouseButtonTap.Binding]()
    /// The shortcut each held mouse button started, so its release ends that one.
    private var mouseHeld=[Int:UInt32]()
    /// When the keyboard listeners were last made afresh (see refreshPermissions).
    private var listenersSince=ProcessInfo.processInfo.systemUptime
    private var fnSources=FnSources()
    /// The wired earphone button is claimed only while Live is on; otherwise it controls music.
    private var headsetEnabled=false
    private var escape:EventHotKeyRef?
    private var suspended=false
    /// While a held modifier shortcut records, checks the keyboard's real state, so a lost
    /// release can't leave a recording running.
    private var holdWatch:Timer?
    /// Re-checks the key listener now and then, and after the Mac wakes or unlocks.
    private var health:Timer?
    private var wakeObservers:[(NotificationCenter,NSObjectProtocol)]=[]
    private static let signature:OSType=0x46444B31
    private static let escapeID:UInt32=2
    private static let recoverID:UInt32=4
    var onHoldDown:()->Bool={false};var onHoldUp:()->Void={};var onToggle:()->Void={};var onCancel:()->Void={}
    var onRecover:()->Void={}
    /// Another key went down while Fn was held (Fn-Delete, Fn-arrow, an F-key…): not dictation.
    var onChord:()->Void={}
    /// Control-Option pressed twice quickly (see ModifierDoubleTap).
    var onLiveDoublePress:()->Void={}
    private var liveTap=ModifierDoubleTap()
    /// The wired earphone button was pressed (Live: press to start, press again to stop).
    var onHeadsetPress:()->Void={}
    init(){
        fnReader.onFn={[weak self] down in self?.fn(down,hardware:true)}
        fnReader.onOtherKey={[weak self] in self?.otherKey()}
        keyTap.onEvent={[weak self] event in
            if event.type == .keyDown {self?.otherKey()} else {self?.receiveModifier(event)}
        }
        mouseTap.onButton={[weak self] button,down,flags in self?.handleMouse(button:button,down:down,flags:flags)}
        headset.onDown={[weak self] in
            guard let self,!self.suspended,self.headsetEnabled,self.activeHold==nil else{return}
            self.onHeadsetPress()
        }
        let workspace=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            wakeObservers.append((workspace,workspace.addObserver(forName:name,object:nil,queue:.main){[weak self] _ in self?.recover()}))
        }
        let distributed=DistributedNotificationCenter.default()
        wakeObservers.append((distributed,distributed.addObserver(forName:Notification.Name("com.apple.screenIsUnlocked"),object:nil,queue:.main){[weak self] _ in self?.recover()}))
        let timer=Timer(timeInterval:10,repeats:true){[weak self] _ in self?.refreshPermissions()}
        timer.tolerance=2;RunLoop.main.add(timer,forMode:.common);health=timer
    }
    /// After sleep, screen lock or a user switch: forget keys whose release was lost and listen
    /// afresh, because macOS can drop a key listener while the Mac sleeps.
    func recover(){
        syncModifiers()
        syncMouse()
        mouseTap.stop()
        restartListeners()
    }
    /// Makes the keyboard listeners afresh. A listener macOS quietly stopped feeding is never
    /// reported, so this also runs every few minutes while nothing is held.
    private func restartListeners(){
        if let modifierGlobal{NSEvent.removeMonitor(modifierGlobal);self.modifierGlobal=nil}
        keyTap.stop();fnReader.stop()
        listenersSince=ProcessInfo.processInfo.systemUptime
        refreshPermissions()
    }
    /// Lets go of held modifier shortcuts whose keys macOS says are up.
    func syncModifiers(flags:NSEvent.ModifierFlags=NSEvent.ModifierFlags(rawValue:UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))){
        if !flags.contains(.function) {fnSources.reset()}
        guard modifierState.sync(flags:flags) else{return}
        for (id,keys) in modifierBindings where pressed.contains(id) && keys != modifierState.pressed {
            receive(id,down:false)
        }
    }
    /// Lets go of held mouse shortcuts whose button macOS says is up (a release that was lost).
    func syncMouse(pressedButtons:Int=GlobalShortcutRouter.heldMouseButtons()){
        for (button,id) in mouseHeld where pressedButtons & (1<<button) == 0 {
            mouseHeld[button]=nil;receive(id,down:false)
        }
    }
    /// The mouse buttons held, from the hardware's state: a click the mouse tap kept from apps
    /// still counts as held (the session's own state may not see it).
    static func heldMouseButtons()->Int {
        (0..<32).reduce(0){mask,button in
            guard let id=CGMouseButton(rawValue:UInt32(button)),CGEventSource.buttonState(.hidSystemState,button:id) else{return mask}
            return mask | 1<<button
        }
    }
    func handleMouse(button:Int,down:Bool,flags:NSEvent.ModifierFlags){
        guard !suspended else{return}
        if down {
            let modifiers=ShortcutBinding.carbonModifiers(flags)
            guard mouseHeld[button]==nil,
                  let id=mouseBindings.first(where:{$0.value.button==button && $0.value.modifiers==modifiers})?.key else{return}
            mouseHeld[button]=id;receive(id,down:true)
        } else if let id=mouseHeld.removeValue(forKey:button) {
            receive(id,down:false)
        }
    }
    func setHeadsetEnabled(_ enabled:Bool){
        guard enabled != headsetEnabled else{return}
        headsetEnabled=enabled;refreshPermissions()
    }
    deinit{
        clear();releaseEscape();health?.invalidate()
        for (center,observer) in wakeObservers {center.removeObserver(observer)}
        if let handler{RemoveEventHandler(handler)}
    }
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
            if let button=binding.mouseButton {
                mouseBindings[id]=MouseButtonTap.Binding(button:button,modifiers:binding.modifiers)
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
        if !suspended,!mouseBindings.isEmpty {
            mouseTap.listen(for:Array(mouseBindings.values))
            if activeHold==nil {syncMouse()}
        } else {
            mouseTap.stop();releaseMouse()
        }
        guard !suspended,!modifierBindings.isEmpty else {removeModifierMonitoring();return}
        if modifierBindings.values.contains(where:{$0.contains(UInt32(kVK_Function))}) {fnReader.start()} else {fnReader.stop()}
        guard AXIsProcessTrusted() || CGPreflightListenEventAccess() else {
            keyTap.stop()
            if modifierLocal==nil {
                modifierLocal=NSEvent.addLocalMonitorForEvents(matching:.flagsChanged){[weak self] event in
                    self?.receiveModifier(event);return event
                }
            }
            if let modifierGlobal{NSEvent.removeMonitor(modifierGlobal);self.modifierGlobal=nil;releaseModifiers()}
            return
        }
        // Nothing held: forget presses whose release was lost, and every few minutes make the
        // listeners afresh, so a listener macOS stopped feeding can't leave Fn dead for good.
        if activeHold==nil,pressed.isEmpty {
            syncModifiers()
            if ProcessInfo.processInfo.systemUptime-listenersSince>=Self.listenerLifetime,
               !NSEvent.modifierFlags.contains(.function) {
                if let modifierGlobal{NSEvent.removeMonitor(modifierGlobal);self.modifierGlobal=nil}
                keyTap.stop();fnReader.stop()
                listenersSince=ProcessInfo.processInfo.systemUptime
                if modifierBindings.values.contains(where:{$0.contains(UInt32(kVK_Function))}) {fnReader.start()}
            }
        }
        if keyTap.running, !keyTap.revive() {keyTap.stop()}
        if !keyTap.running, keyTap.start() {
            if let modifierGlobal{NSEvent.removeMonitor(modifierGlobal);self.modifierGlobal=nil}
        }
        // The tap also sees Yapper's own keys; without it, a local monitor covers them.
        if keyTap.running, let modifierLocal {NSEvent.removeMonitor(modifierLocal);self.modifierLocal=nil}
        if !keyTap.running, modifierLocal==nil {
            modifierLocal=NSEvent.addLocalMonitorForEvents(matching:.flagsChanged){[weak self] event in
                self?.receiveModifier(event);return event
            }
        }
        if !keyTap.running, modifierGlobal==nil {
            modifierGlobal=NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged,.keyDown]){[weak self] event in
                if event.type == .keyDown {self?.otherKey()} else {self?.receiveModifier(event)}
            }
        }
    }
    private static let listenerLifetime:TimeInterval=300
    private func receiveModifier(_ event:NSEvent){
        if event.keyCode==UInt16(kVK_Function) {fn(event.modifierFlags.contains(.function),hardware:false);return}
        handleModifier(code:UInt32(event.keyCode),flags:event.modifierFlags)
    }
    /// Fn from either source; the second report of the same press is dropped.
    private func fn(_ down:Bool,hardware:Bool){
        guard !suspended,fnSources.report(down:down,hardware:hardware,at:ProcessInfo.processInfo.systemUptime) else{return}
        var flags=NSEvent.modifierFlags
        if down {flags.insert(.function)} else {flags.remove(.function)}
        handleModifier(code:UInt32(kVK_Function),flags:flags)
    }
    private func otherKey(){
        liveTap.spoil()
        // Only a modifier-only hold (Fn, Right Option…): a held key shortcut's own key is not a chord.
        guard !suspended,activeHold.map({modifierBindings[$0] != nil}) ?? fnSources.down else{return}
        onChord()
    }
    func handleModifier(code:UInt32,flags:NSEvent.ModifierFlags){
        guard !suspended else{return}
        if activeHold==nil,modifierState.missedRelease(code:code,flags:flags) {
            // Nothing is recording, so the earlier press is stale: forget it and take this as
            // a new press. (While a hold records, a repeated "down" is only a duplicate.)
            modifierState.clear()
            for id in modifierBindings.keys where pressed.contains(id) {receive(id,down:false)}
        }
        guard let down=modifierState.update(code:code,flags:flags) else{return}
        if liveTap.changed(modifierState.pressed,at:ProcessInfo.processInfo.systemUptime) {onLiveDoublePress()}
        // Release existing modifier shortcuts first. Never start a subset
        // merely because a larger combination is being released.
        for (id,keys) in modifierBindings where pressed.contains(id) && keys != modifierState.pressed {
            // Another modifier joined in (Control, then Option for Live): that's a different
            // shortcut, so this press is a chord, never a tap or half of a double tap.
            if keys.isStrictSubset(of:modifierState.pressed) && activeHold==id {onChord()}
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
        if down {guard pressed.insert(id).inserted else{return};if role == .hold {if activeHold==nil,onHoldDown(){activeHold=id;watchHold()}}else{onToggle()}}
        else {pressed.remove(id);if activeHold==id{activeHold=nil;stopHoldWatch();onHoldUp()}}
    }
    private func watchHold(){
        guard let id=activeHold else{return}
        if let button=mouseBindings[id]?.button {
            // A held mouse button: same idea, from the mouse's real state.
            stopHoldWatch()
            // Only after macOS has seen the button down, so a mouse whose state it doesn't report
            // never cuts a recording short.
            var seenDown=false,upReadings=0
            let timer=Timer(timeInterval:0.25,repeats:true){[weak self] _ in
                guard let self,self.activeHold != nil else{self?.stopHoldWatch();return}
                let buttons=Self.heldMouseButtons()
                if buttons & (1<<button) != 0 {seenDown=true;upReadings=0;return}
                guard seenDown else{return}
                upReadings+=1
                if upReadings>=2 {self.syncMouse(pressedButtons:buttons)}
            }
            RunLoop.main.add(timer,forMode:.common);holdWatch=timer
            return
        }
        guard modifierBindings[id] != nil else{return}
        stopHoldWatch()
        let keys=modifierBindings[id] ?? []
        // Acts only after macOS has reported these keys down during this hold, then up twice in
        // a row, so a keyboard whose state macOS doesn't report never cuts a recording short.
        var seenDown=false,upReadings=0
        let timer=Timer(timeInterval:0.25,repeats:true){[weak self] _ in
            guard let self,self.activeHold != nil else{self?.stopHoldWatch();return}
            let flags=NSEvent.ModifierFlags(rawValue:UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
            let down=keys.allSatisfy{code in ShortcutModifier.find(code).map{flags.contains($0.flag)} ?? true}
            if down {seenDown=true;upReadings=0;return}
            guard seenDown else{return}
            upReadings+=1
            if upReadings>=2 {self.syncModifiers(flags:flags)}
        }
        RunLoop.main.add(timer,forMode:.common);holdWatch=timer
    }
    private func stopHoldWatch(){holdWatch?.invalidate();holdWatch=nil}
    func reserveEscape(){guard escape==nil,installHandler() else{return};RegisterEventHotKey(UInt32(kVK_Escape),0,EventHotKeyID(signature:Self.signature,id:Self.escapeID),GetApplicationEventTarget(),0,&escape)}
    func releaseEscape(){if let escape{UnregisterEventHotKey(escape);self.escape=nil}}
    private func releaseModifiers(){
        modifierState.clear()
        for id in modifierBindings.keys {
            pressed.remove(id)
            if activeHold==id{activeHold=nil;stopHoldWatch();onHoldUp()}
        }
    }
    private func releaseMouse(){
        for id in mouseHeld.values {
            pressed.remove(id)
            if activeHold==id{activeHold=nil;stopHoldWatch();onHoldUp()}
        }
        mouseHeld.removeAll()
    }
    private func removeModifierMonitoring(){
        fnReader.stop();keyTap.stop();fnSources.reset()
        if let modifierGlobal{NSEvent.removeMonitor(modifierGlobal)}
        if let modifierLocal{NSEvent.removeMonitor(modifierLocal)}
        modifierGlobal=nil;modifierLocal=nil;releaseModifiers()
    }
    private func clear(){
        headset.stop()
        for ref in refs.values{UnregisterEventHotKey(ref)}
        refs.removeAll();removeModifierMonitoring();modifierBindings.removeAll()
        mouseTap.stop();releaseMouse();mouseBindings.removeAll()
        roles.removeAll();pressed.removeAll();activeHold=nil;stopHoldWatch()
    }
}
