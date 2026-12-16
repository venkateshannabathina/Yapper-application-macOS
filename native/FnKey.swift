import AppKit
import Foundation
import IOKit.hid
import os

/// Reads Fn, and whether any other key goes down, straight from the keyboard hardware
/// (IOHIDManager, covered by the Input Monitoring permission Yapper already asks for).
///
/// macOS's event stream is not enough for Fn on its own: while an app holds Secure Input (a
/// password field, often one Chrome or another app forgot to let go of) global key monitors stop
/// seeing keys, and another app's event tap can swallow Fn before Yapper hears it. The keyboard's
/// own reports still arrive here. Nothing is recorded: only "Fn down/up" and "some key went down"
/// leave this class.
final class FnKeyReader {
    var onFn: (Bool) -> Void = { _ in }
    var onOtherKey: () -> Void = {}
    private var manager: IOHIDManager?
    private static let log = Logger(subsystem: "studio.yapper.local", category: "FnKey")

    /// Apple keyboards report Fn as a vendor usage: the MacBook's built-in keyboard on the
    /// "top case" page, Magic Keyboards on the Apple keyboard page.
    static func isFn(page: UInt32, usage: UInt32) -> Bool { (page == 0xFF || page == 0xFF01) && usage == 0x03 }
    /// Letters, digits, arrows, F-keys and the rest of the keyboard page; not its modifiers
    /// (those come through flags) nor its roll-over error codes.
    static func isOtherKey(page: UInt32, usage: UInt32) -> Bool { page == 0x07 && (0x04...0xDF).contains(usage) }

    static var permitted: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    var running: Bool { manager != nil }

    func start() {
        guard manager == nil else { return }
        guard Self.permitted else { Self.log.notice("Fn hardware reader off: Input Monitoring not granted"); return }
        let hid = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let devices: [[String: Int]] = [
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard],
            [kIOHIDDeviceUsagePageKey: 0xFF],
            [kIOHIDDeviceUsagePageKey: 0xFF01],
        ]
        let inputs: [[String: Int]] = [
            [kIOHIDElementUsagePageKey: 0xFF, kIOHIDElementUsageKey: 0x03],
            [kIOHIDElementUsagePageKey: 0xFF01, kIOHIDElementUsageKey: 0x03],
            [kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(hid, devices as CFArray)
        IOHIDManagerSetInputValueMatchingMultiple(hid, inputs as CFArray)
        IOHIDManagerRegisterInputValueCallback(hid, { context, _, _, value in
            guard let context else { return }
            Unmanaged<FnKeyReader>.fromOpaque(context).takeUnretainedValue().receive(value)
        }, Unmanaged.passUnretained(self).toOpaque())
        // Non-exclusive: the keys keep working everywhere else exactly as before.
        IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        guard IOHIDManagerOpen(hid, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            Self.log.error("Fn hardware reader could not open the keyboard")
            return
        }
        manager = hid
        Self.log.notice("Fn hardware reader on")
    }

    func stop() {
        guard let hid = manager else { return }
        manager = nil
        IOHIDManagerRegisterInputValueCallback(hid, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(hid, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    deinit { stop() }

    private func receive(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element), usage = IOHIDElementGetUsage(element)
        let down = IOHIDValueGetIntegerValue(value) != 0
        if Self.isFn(page: page, usage: usage) { onFn(down) }
        else if down, Self.isOtherKey(page: page, usage: usage) { onOtherKey() }
    }
}

/// Fn arrives from two places, the keyboard hardware and macOS's flags-changed events, usually
/// both, sometimes only one. This turns them into one clean press and release.
struct FnSources {
    /// A report from the other source this soon after an edge is that edge arriving late.
    var echo: TimeInterval = 0.06
    private(set) var down = false
    private var last: (time: TimeInterval, hardware: Bool)?

    /// True when this report changes Fn's state (a real press or release).
    mutating func report(down now: Bool, hardware: Bool, at time: TimeInterval) -> Bool {
        guard now != down else { return false }
        if let last, last.hardware != hardware, time - last.time < echo { return false }
        down = now; last = (time, hardware)
        return true
    }
    /// macOS says Fn is up (after sleep, or a release both sources missed).
    mutating func reset() { down = false; last = nil }
}

/// macOS's own "Press 🌐 key to" setting (System Settings → Keyboard). Out of the box it opens
/// the emoji picker, so double-tapping Fn for Hands-free also popped up emoji. While Fn is one
/// of Yapper's shortcuts it is set to Do Nothing; the previous choice is remembered and put
/// back when Fn stops being a shortcut.
enum GlobeKey {
    private static let domain = "com.apple.HIToolbox" as CFString
    private static let key = "AppleFnUsageType" as CFString
    /// What it was before Yapper changed it; -1 when it was never set (macOS's default).
    private static let savedKey = "YapperGlobeKeyBefore"

    /// 0 Do Nothing, 1 Change Input Source, 2 Show Emoji & Symbols, 3 Start Dictation.
    static var current: Int? { CFPreferencesCopyAppValue(key, domain) as? Int }

    static func apply(fnInUse: Bool) {
        let defaults = UserDefaults.standard
        if fnInUse {
            guard current != 0 else { return }
            if defaults.object(forKey: savedKey) == nil { defaults.set(current ?? -1, forKey: savedKey) }
            write(0)
        } else if let before = defaults.object(forKey: savedKey) as? Int {
            defaults.removeObject(forKey: savedKey)
            write(before < 0 ? nil : before)
        }
    }

    private static func write(_ value: Int?) {
        CFPreferencesSetValue(key, value.map { $0 as NSNumber }, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        // Have macOS reread its keyboard settings now rather than at the next login.
        let reload = Process()
        reload.executableURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
        reload.arguments = ["-u"]
        try? reload.run()
    }
}

/// Hears modifier changes and key presses anywhere on the Mac through a listen-only event tap,
/// on its own thread so a busy main thread can't make macOS switch it off.
///
/// This replaces a global NSEvent monitor, which macOS could drop after Yapper had been running
/// a while (a slow moment, sleep, a Secure Input field), leaving Fn dead until a relaunch with no
/// way to notice. A tap can be checked: macOS tells it when it was switched off, and `alive`
/// says whether it still is, so GlobalShortcutRouter's health check turns it back on.
final class KeyEventTap {
    /// Called on the main thread with the flags-changed or key-down event.
    var onEvent: (NSEvent) -> Void = { _ in }
    private let lock = NSLock()
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private static let log = Logger(subsystem: "studio.yapper.local", category: "FnKey")

    var running: Bool { lock.lock(); defer { lock.unlock() }; return port != nil }
    /// False when macOS switched the tap off or invalidated it.
    var alive: Bool {
        lock.lock(); let port = self.port; lock.unlock()
        guard let port else { return false }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

    func start() -> Bool {
        guard !running else { return true }
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue) | (CGEventMask(1) << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                           eventsOfInterest: mask, callback: KeyEventTap.callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            Self.log.notice("Key event tap unavailable; using the NSEvent monitor")
            return false
        }
        lock.lock(); self.port = port; lock.unlock()
        let thread = Thread { [self] in
            guard let current = CFRunLoopGetCurrent() else { return }
            lock.lock()
            guard self.port == port else { lock.unlock(); return }
            loop = current
            lock.unlock()
            CFRunLoopAddSource(current, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Yapper shortcut keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func stop() {
        lock.lock()
        let port = self.port, loop = self.loop
        self.port = nil; self.loop = nil
        lock.unlock()
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let loop { CFRunLoopStop(loop) }
    }

    /// Turns a tap macOS switched off back on. False when it is gone and must be made again.
    func revive() -> Bool {
        lock.lock(); let port = self.port; lock.unlock()
        guard let port, CFMachPortIsValid(port) else { return false }
        if !CGEvent.tapIsEnabled(tap: port) {
            Self.log.notice("Key event tap was off; turning it back on")
            CGEvent.tapEnable(tap: port, enable: true)
        }
        return CGEvent.tapIsEnabled(tap: port)
    }

    deinit { stop() }

    private static let callback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let tap = Unmanaged<KeyEventTap>.fromOpaque(context).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            log.notice("Key event tap switched off by macOS (\(type.rawValue)); turning it back on")
            tap.lock.lock(); let port = tap.port; tap.lock.unlock()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .flagsChanged || type == .keyDown, let copy = event.copy() else { return Unmanaged.passUnretained(event) }
        DispatchQueue.main.async { [weak tap] in
            guard let tap, let ns = NSEvent(cgEvent: copy) else { return }
            tap.onEvent(ns)
        }
        return Unmanaged.passUnretained(event)
    }
}
