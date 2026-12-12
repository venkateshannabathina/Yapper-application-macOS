import AppKit
import ApplicationServices
import Carbon
import os

/// User-initiated insertion only. No field text, window titles, or credentials are read.
enum TextDelivery {
    /// The app holding macOS Secure Input (a focused password field, often left on by a
    /// browser), which stops Yapper from typing anywhere. Nil when Secure Input is off.
    static func secureInputHolder() -> String? {
        guard IsSecureEventInputEnabled() else { return nil }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value ?? 0
        return NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Another app"
    }

    enum Result { case confirmed, dispatched, submissionSkipped, unavailable }
    enum FieldKind: Equatable { case editable, opaque, rejected }
    struct Target {
        let pid: pid_t
        let window: AXUIElement?
        let windowNumber: CGWindowID?
        let element: AXUIElement?
        let selection: CFRange?
        let role: String
        let identifier: String?
        let frame: CGRect?
        let kind: FieldKind
    }

    private static let log = Logger(subsystem: "studio.yapper.local", category: "TextDelivery")
    static let maximumClipboardHold: TimeInterval = 7
    private static var lease: PasteLease?

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private static func element(_ root: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(root, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    private static func selection(_ element: AXUIElement) -> CFRange? {
        guard let value = attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }
    private static func settable(_ element: AXUIElement, _ key: String) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, key as CFString, &writable) == .success && writable.boolValue
    }
    private static func isElectron(_ app: NSRunningApplication) -> Bool {
        guard let bundle = app.bundleURL else { return false }
        return FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
    }
    // Only numeric window metadata; no screenshots, titles or other contents.
    private static func foregroundWindowNumber(_ pid: pid_t) -> CGWindowID? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return windows.first(where: { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 }).flatMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
    }
    private static func focusedElement(_ root: AXUIElement, pid: pid_t) -> AXUIElement? {
        if let field = element(root, kAXFocusedUIElementAttribute) { return field }
        // Some native/WebKit hosts expose focus through the system-wide element
        // even when the application-level query is empty. Reject another PID.
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.22)
        guard let field = element(system, kAXFocusedUIElementAttribute) else { return nil }
        var fieldPID: pid_t = 0
        return AXUIElementGetPid(field, &fieldPID) == .success && fieldPID == pid ? field : nil
    }
    private static func bounds(_ focused: AXUIElement) -> CGRect? {
        guard let p = attribute(focused, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(focused, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    // Testable without accessibility permission or microphone input.
    static func classify(role: String, subrole: String, enabled: Bool?, explicitlyEditable: Bool?, direct: Bool, hasSelection: Bool, valueWritable: Bool, hasWindow: Bool) -> FieldKind {
        if enabled == false || subrole == kAXSecureTextFieldSubrole || role.localizedCaseInsensitiveContains("secure") || subrole.localizedCaseInsensitiveContains("secure") { return .rejected }
        let textRole = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField", "AXTextEntryArea"].contains(role)
        if textRole && explicitlyEditable == false { return .rejected }
        if ["AXButton", "AXLink", "AXMenu", "AXMenuItem", "AXStaticText", "AXImage", "AXToolbar", "AXRadioButton", "AXCheckBox", "AXSlider", "AXPopUpButton", "AXSwitch"].contains(role) { return .rejected }
        if direct || explicitlyEditable == true || (textRole && (hasSelection || valueWritable)) { return .editable }
        // A custom editor can expose only a container or no AX node at all.
        // The explicit dictation gesture + unchanged known window is the
        // fallback, independently of Electron, AppKit, SwiftUI or WebKit.
        let opaque = role.isEmpty || ["AXWindow", "AXWebArea", "AXGroup", "AXUnknown", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", "AXApplication"].contains(role) || textRole
        return hasWindow && opaque ? .opaque : .rejected
    }

    static func capture(requestElectronAX: Bool = true) -> Target? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.22)
        let electron = isElectron(app)
        var field = focusedElement(root, pid: app.processIdentifier)
        let window = element(root, kAXFocusedWindowAttribute) ?? element(root, kAXMainWindowAttribute)
        let number = foregroundWindowNumber(app.processIdentifier)
        func inspect(_ focused: AXUIElement?) -> Target? {
            if let focused { AXUIElementSetMessagingTimeout(focused, 0.22) }
            let role = focused.flatMap { attribute($0, kAXRoleAttribute) as? String } ?? ""
            let subrole = focused.flatMap { attribute($0, kAXSubroleAttribute) as? String } ?? ""
            let enabled = focused.flatMap { attribute($0, kAXEnabledAttribute) as? Bool }
            let editable = focused.flatMap { attribute($0, "AXEditable") as? Bool }
            let direct = focused.map { settable($0, kAXSelectedTextAttribute) } ?? false
            let range = focused.flatMap { selection($0) }
            let valueWritable = focused.map { settable($0, kAXValueAttribute) } ?? false
            let kind = classify(role: role, subrole: subrole, enabled: enabled, explicitlyEditable: editable, direct: direct, hasSelection: range != nil, valueWritable: valueWritable, hasWindow: window != nil || number != nil)
            guard kind != .rejected else { return nil }
            let identifier = focused.flatMap { attribute($0, kAXIdentifierAttribute) as? String }.flatMap { $0.isEmpty ? nil : $0 }
            return Target(pid: app.processIdentifier, window: window, windowNumber: number, element: focused, selection: range, role: role, identifier: identifier, frame: focused.flatMap { bounds($0) }, kind: kind)
        }
        let initial = inspect(field)
        // Electron's documented accessibility-support request. Existing user
        // permission is required; never request it on a known secure field.
        if requestElectronAX, electron, (field == nil || initial?.kind == .opaque),
           NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
           !IsSecureEventInputEnabled() {
            _ = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            field = focusedElement(root, pid: app.processIdentifier)
            return inspect(field)
        }
        return initial
    }

    private static func equal(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool {
        guard let a, let b else { return false }; return CFEqual(a, b)
    }
    private static func sameWindow(_ a: Target, _ b: Target) -> Bool {
        if let x = a.windowNumber, let y = b.windowNumber { return x == y }
        return equal(a.window, b.window)
    }
    private static func sameField(_ a: Target, _ b: Target) -> Bool {
        if equal(a.element, b.element) { return true }
        guard a.role == b.role, sameWindow(a, b) else { return false }
        if let x = a.identifier, let y = b.identifier { return x == y }
        if let x = a.frame, let y = b.frame {
            return abs(x.minX-y.minX) < 2 && abs(x.minY-y.minY) < 2 && abs(x.width-y.width) < 2 && abs(x.height-y.height) < 2
        }
        return false
    }
    private static func sameDestination(_ original: Target, _ now: Target, compareSelection: Bool) -> Bool {
        guard original.pid == now.pid else { return false }
        if original.window != nil || original.windowNumber != nil {
            guard sameWindow(original, now) else { return false }
        }
        if original.kind == .editable, now.kind == .editable {
            guard sameField(original, now) else { return false }
            if compareSelection, let old = original.selection, let new = now.selection {
                guard old.location == new.location, old.length == new.length else { return false }
            }
        } else {
            // An opaque editor may re-render or gain a real AX node between
            // activation and release. The window must still be the same.
            guard sameWindow(original, now) else { return false }
            // Some custom controls temporarily lose their editable AX node.
            // The opaque fallback remains restricted to the same window, and
            // explicitly non-editable/secure controls never reach this point.
        }
        return true
    }

    private static func sameSubmissionDestination(_ original:Target,_ current:Target)->Bool {
        if sameDestination(original,current,compareSelection:false){return true}
        // Multiline chat editors can recreate their AX field and grow when
        // paste inserts text. Accept a stable horizontal and vertical edge.
        guard original.pid==current.pid,sameWindow(original,current),original.role==current.role,
              original.kind == .editable,current.kind == .editable,
              let a=original.frame,let b=current.frame else{return false}
        if let x=original.identifier,let y=current.identifier,x != y{return false}
        return abs(a.minX-b.minX)<3 && abs(a.width-b.width)<3 &&
            (abs(a.minY-b.minY)<3 || abs(a.maxY-b.maxY)<3)
    }
    /// Lock on activation and reconcile at release. Never retarget a known field.
    static func atRelease(_ start: Target?) -> Target? {
        guard let start, let current = capture(), sameDestination(start, current, compareSelection: true) else { return nil }
        return current
    }
    private static func stillFocused(_ t: Target) -> Bool {
        guard let current = capture(requestElectronAX: false) else { return false }
        return sameDestination(t, current, compareSelection: true)
    }

    /// `commandReturn`: submit with ⌘ Return instead of Return (Settings → Modes → Send with).
    static func insert(_ text: String, into target: Target?, submit: Bool = false, commandReturn: Bool = false, completion: @escaping (Result) -> Void) {
        guard let target, !text.isEmpty, stillFocused(target) else { log.info("Destination unavailable"); completion(.unavailable); return }
        // Use the application's native Paste action for every framework. AX
        // selected-text writes can claim success without updating rich editors.
        paste(text, target: target, submit: submit, commandReturn: commandReturn, deadline: Date().addingTimeInterval(maximumClipboardHold + 1), completion: completion)
    }

    private static func modifiersReleased() -> Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty
    }
    private static func paste(_ text: String, target: Target, submit: Bool, commandReturn: Bool, deadline: Date, completion: @escaping (Result) -> Void) {
        guard stillFocused(target), Date() < deadline, CGPreflightPostEventAccess() else { completion(.unavailable); return }
        // Don't overwrite an earlier in-flight paste. Serialize clipboard leases.
        if let current = lease, NSPasteboard.general.changeCount != current.ownChange { finish(current, restore: false) }
        if lease != nil || !modifiersReleased() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { paste(text, target: target, submit: submit, commandReturn: commandReturn, deadline: deadline, completion: completion) }
            return
        }
        let board = NSPasteboard.general
        guard let snapshot = ClipboardSnapshot(board), stillFocused(target), board.changeCount == snapshot.changeCount,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { completion(.unavailable); return }
        board.clearContents()
        guard board.setString(text, forType: .string) else { snapshot.restore(board); completion(.unavailable); return }
        let own = board.changeCount
        guard stillFocused(target) else { if board.changeCount == own { snapshot.restore(board) }; completion(.unavailable); return }
        down.flags = .maskCommand; up.flags = .maskCommand
        let pending = PasteLease(snapshot: snapshot, ownChange: own, target: target)
        lease = pending
        // Exactly one paste pair to the captured foreground process.
        down.postToPid(target.pid); up.postToPid(target.pid)
        log.info("Paste dispatched; auto-submit requested: \(submit)")
        poll(pending)
        // Dispatch does not prove that the renderer processed the event yet.
        if submit {submitAfterPaste(pending, commandReturn: commandReturn, completion: completion)}
        else {completion(.dispatched)}
    }

    /// Give the editor time to process Paste, then recheck the original target.
    /// Some chat editors expose a caret through AX but never update it after
    /// a paste. Honor an explicit submit gesture after a short settling time
    /// if the original destination and clipboard transaction are still intact.
    static func submissionReady(confirmed:Bool,elapsed:TimeInterval)->Bool {
        confirmed || elapsed>=0.75
    }
    private static func submitAfterPaste(_ pending: PasteLease, commandReturn: Bool, completion: @escaping (Result) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let elapsed=Date().timeIntervalSince(pending.started)
            guard let current=capture(requestElectronAX:false) else {
                if elapsed<2,NSWorkspace.shared.frontmostApplication?.processIdentifier==pending.target.pid,!IsSecureEventInputEnabled() {
                    submitAfterPaste(pending,commandReturn:commandReturn,completion:completion)
                } else {log.info("Automatic Return skipped: destination unavailable");completion(.submissionSkipped)}
                return
            }
            guard sameSubmissionDestination(pending.target,current) else {
                log.info("Automatic Return skipped: destination changed")
                completion(.submissionSkipped);return
            }
            guard pending.confirmed || (lease === pending && NSPasteboard.general.changeCount==pending.ownChange) else {
                log.info("Automatic Return skipped: clipboard transaction changed")
                completion(.submissionSkipped);return
            }
            let ready=submissionReady(confirmed:pending.confirmed,elapsed:elapsed)
            guard ready,modifiersReleased() else {
                if elapsed<2 {submitAfterPaste(pending,commandReturn:commandReturn,completion:completion)}
                else {log.info("Automatic Return skipped: modifier still pressed");completion(.submissionSkipped)}
                return
            }
            guard CGPreflightPostEventAccess(),
                  let source=CGEventSource(stateID:.privateState),
                  let down=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_Return),keyDown:true),
                  let up=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_Return),keyDown:false) else {
                log.info("Automatic Return skipped: could not dispatch key event")
                completion(.submissionSkipped);return
            }
            let flags:CGEventFlags=commandReturn ? .maskCommand:[]
            down.flags=flags;up.flags=flags
            down.postToPid(pending.target.pid);up.postToPid(pending.target.pid)
            log.info("Return dispatched\(commandReturn ? " with Command":"")")
            completion(.dispatched)
        }
    }

    private static func poll(_ pending: PasteLease) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard lease === pending else { return }
            if NSPasteboard.general.changeCount != pending.ownChange { finish(pending, restore: false); return }
            if let original = pending.target.selection, let now = capture(requestElectronAX: false),
               sameDestination(pending.target, now, compareSelection: false), let after = now.selection,
               original.location != after.location || original.length != after.length {
                pending.confirmed=true
                log.info("Paste confirmed by selection change"); finish(pending, restore: true); return
            }
            if Date().timeIntervalSince(pending.started) >= maximumClipboardHold { finish(pending, restore: true); return }
            poll(pending)
        }
    }
    private static func finish(_ pending: PasteLease, restore: Bool) {
        guard lease === pending else { return }
        lease = nil
        let board = NSPasteboard.general
        if restore, board.changeCount == pending.ownChange { pending.snapshot.restore(board) }
    }
    static func restorePendingClipboard() { if let pending = lease { finish(pending, restore: true) } }

    private final class PasteLease {
        let snapshot: ClipboardSnapshot
        let ownChange: Int
        let target: Target
        let started = Date()
        var confirmed = false
        init(snapshot: ClipboardSnapshot, ownChange: Int, target: Target) { self.snapshot = snapshot; self.ownChange = ownChange; self.target = target }
    }
}

private struct ClipboardSnapshot {
    let changeCount: Int
    let items: [NSPasteboardItem]
    init?(_ board: NSPasteboard) {
        changeCount = board.changeCount
        var copies: [NSPasteboardItem] = []
        var bytes = 0
        for source in board.pasteboardItems ?? [] {
            let copy = NSPasteboardItem()
            for type in source.types {
                guard let data = source.data(forType: type) else { return nil }
                bytes += data.count
                guard bytes <= 16 * 1024 * 1024, copy.setData(data, forType: type) else { return nil }
            }
            copies.append(copy)
        }
        guard board.changeCount == changeCount else { return nil }
        items = copies
    }
    func restore(_ board: NSPasteboard) {
        board.clearContents()
        if !items.isEmpty { _ = board.writeObjects(items) }
    }
}
