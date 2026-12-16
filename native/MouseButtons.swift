import AppKit
import Foundation
import os

/// Hears the extra buttons of any mouse (middle, back, forward and the rest; never the left or
/// right button) for GlobalShortcutRouter, through an event tap on its own thread.
///
/// With Accessibility the tap also keeps a bound button's click from reaching the app under the
/// pointer, so a "Mouse Back" shortcut doesn't also go back a page in the browser. Only the exact
/// button and modifiers of a shortcut are held back; every other click passes untouched. Without
/// Accessibility the tap only listens, and where no tap can be made at all, NSEvent monitors
/// (which need no permission for mouse buttons) stand in.
final class MouseButtonTap {
    struct Binding: Hashable { let button: Int; let modifiers: UInt32 }
    /// Called on the main thread: the button number, down or up, and the modifiers held.
    var onButton: (Int, Bool, NSEvent.ModifierFlags) -> Void = { _, _, _ in }

    private let lock = NSLock()
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private var monitors: [Any] = []
    // Read on the tap's thread, so only under the lock.
    private var bound: [Int: Set<UInt32>] = [:]
    /// Buttons whose press was held back from apps: their release is held back too.
    private var heldBack = Set<Int>()
    private var consuming = false
    private static let log = Logger(subsystem: "studio.yapper.local", category: "MouseButtons")

    var running: Bool { lock.lock(); defer { lock.unlock() }; return port != nil || !monitors.isEmpty }

    /// Listens for these bindings, starting, reviving or remaking the tap as needed. Safe to call
    /// often (GlobalShortcutRouter's health check does).
    func listen(for bindings: [Binding]) {
        var map: [Int: Set<UInt32>] = [:]
        for binding in bindings { map[binding.button, default: []].insert(binding.modifiers) }
        let consume = AXIsProcessTrusted()
        lock.lock()
        bound = map
        let port = self.port, mode = consuming, fallback = !monitors.isEmpty
        lock.unlock()
        if let port {
            // Remade when Accessibility was granted or taken away, or macOS let the tap go.
            if mode != consume || !CFMachPortIsValid(port) { stop() }
            else if !CGEvent.tapIsEnabled(tap: port) {
                Self.log.notice("Mouse button tap was off; turning it back on")
                CGEvent.tapEnable(tap: port, enable: true)
                if !CGEvent.tapIsEnabled(tap: port) { stop() }
            }
        } else if fallback, consume || CGPreflightListenEventAccess() {
            // Monitors stand in only until a tap can be made (permission granted later).
            stop()
        }
        if !running { start(consume: consume) }
    }

    private func start(consume: Bool) {
        let mask = (CGEventMask(1) << CGEventType.otherMouseDown.rawValue) | (CGEventMask(1) << CGEventType.otherMouseUp.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        var made: CFMachPort?
        var consumes = consume
        if consume {
            made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                     eventsOfInterest: mask, callback: MouseButtonTap.callback, userInfo: context)
        }
        if made == nil {
            consumes = false
            made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                     eventsOfInterest: mask, callback: MouseButtonTap.callback, userInfo: context)
        }
        guard let port = made, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            Self.log.notice("Mouse button tap unavailable; using NSEvent monitors")
            let types: NSEvent.EventTypeMask = [.otherMouseDown, .otherMouseUp]
            var list: [Any] = []
            if let global = NSEvent.addGlobalMonitorForEvents(matching: types, handler: { [weak self] in self?.deliver($0) }) { list.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: types, handler: { [weak self] in self?.deliver($0); return $0 }) { list.append(local) }
            lock.lock(); monitors = list; lock.unlock()
            return
        }
        lock.lock(); self.port = port; consuming = consumes; heldBack.removeAll(); lock.unlock()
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
        thread.name = "Yapper mouse buttons"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() {
        lock.lock()
        let port = self.port, loop = self.loop, list = monitors
        self.port = nil; self.loop = nil; monitors = []; heldBack.removeAll()
        lock.unlock()
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let loop { CFRunLoopStop(loop) }
        for monitor in list { NSEvent.removeMonitor(monitor) }
    }

    deinit { stop() }

    private func deliver(_ event: NSEvent) {
        let button = event.buttonNumber
        lock.lock(); let wanted = bound[button] != nil; lock.unlock()
        guard wanted else { return }
        onButton(button, event.type == .otherMouseDown, event.modifierFlags)
    }

    /// Whether the tap should keep this event from apps. Called on the tap's thread.
    private func holdBack(button: Int, down: Bool, flags: NSEvent.ModifierFlags) -> (wanted: Bool, holdBack: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let modifiers = bound[button] else { return (false, heldBack.remove(button) != nil && consuming) }
        if down {
            let match = consuming && modifiers.contains(ShortcutBinding.carbonModifiers(flags))
            if match { heldBack.insert(button) } else { heldBack.remove(button) }
            return (true, match)
        }
        return (true, heldBack.remove(button) != nil && consuming)
    }

    private static let callback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let tap = Unmanaged<MouseButtonTap>.fromOpaque(context).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            log.notice("Mouse button tap switched off by macOS (\(type.rawValue)); turning it back on")
            tap.lock.lock(); let port = tap.port; tap.lock.unlock()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .otherMouseDown || type == .otherMouseUp else { return Unmanaged.passUnretained(event) }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        let down = type == .otherMouseDown
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        let decision = tap.holdBack(button: button, down: down, flags: flags)
        if decision.wanted {
            DispatchQueue.main.async { [weak tap] in tap?.onButton(button, down, flags) }
        }
        return decision.holdBack ? nil : Unmanaged.passUnretained(event)
    }
}
