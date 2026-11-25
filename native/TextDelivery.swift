import AppKit
import ApplicationServices
import Carbon

/// Accessibility is used only during an explicitly initiated dictation. No
/// field contents, window titles, or surrounding text are collected.
struct TextDelivery {
    struct Target {
        let pid: pid_t
        let element: AXUIElement
        let selection: CFRange?
        let directWrite: Bool
        let prefersPaste: Bool
    }

    private static func string(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    private static func selection(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        var range = CFRange()
        return AXValueGetValue(axValue, .cfRange, &range) ? range : nil
    }

    static func capture() -> Target? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.35)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.35)
        let role = string(element, kAXRoleAttribute as CFString) ?? ""
        let subrole = string(element, kAXSubroleAttribute as CFString) ?? ""
        guard subrole != kAXSecureTextFieldSubrole, !role.localizedCaseInsensitiveContains("secure") else { return nil }
        var writable = DarwinBoolean(false)
        let direct = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &writable) == .success && writable.boolValue
        let range = selection(element)
        // A browser/Electron contenteditable may expose an editable text area
        // but reject AXSelectedText writes. Permit the standard paste path.
        let textRole = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
        var valueWritable = DarwinBoolean(false)
        let editableValue = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &valueWritable) == .success && valueWritable.boolValue
        var enabled: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabled) == .success,
           (enabled as? Bool) == false { return nil }
        guard direct || (textRole && (range != nil || editableValue)) else { return nil }
        return Target(pid: app.processIdentifier, element: element, selection: range,
                      directWrite: direct, prefersPaste: role == kAXTextAreaRole)
    }

    private static func stillFocused(_ target: Target) -> Bool {
        guard let current = capture(), current.pid == target.pid, CFEqual(current.element, target.element) else { return false }
        if let old = target.selection, let now = current.selection {
            return old.location == now.location && old.length == now.length
        }
        return target.selection == nil || current.selection != nil
    }

    /// Exactly one insertion strategy can report success. Never retry after a
    /// paste event was dispatched, because the receiving app may process it later.
    static func insert(_ text: String, into target: Target?, completion: @escaping (Bool) -> Void) {
        guard let target, !text.isEmpty, stillFocused(target) else { completion(false); return }
        if !target.prefersPaste && target.directWrite {
            let result = AXUIElementSetAttributeValue(target.element, kAXSelectedTextAttribute as CFString, text as CFString)
            if result == .success { completion(true); return }
            // A timeout is ambiguous: the app might have applied the edit.
            if result == .cannotComplete { completion(false); return }
        }
        let board = NSPasteboard.general
        // Keep the entire previous clipboard, not just its plain-text form.
        // Do not overwrite an unreadable or unusually large clipboard.
        guard let snapshot = ClipboardSnapshot(board), stillFocused(target),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            if target.prefersPaste && target.directWrite && stillFocused(target) {
                completion(AXUIElementSetAttributeValue(target.element, kAXSelectedTextAttribute as CFString, text as CFString) == .success)
            } else { completion(false) }
            return
        }
        guard stillFocused(target), board.changeCount == snapshot.changeCount else { completion(false); return }
        board.clearContents()
        guard board.setString(text, forType: .string) else { snapshot.restore(board); completion(false); return }
        let ownChange = board.changeCount
        // Avoid accidentally pasting into another app if focus changed while
        // preparing the clipboard. Send only Command-V, never Return.
        guard stillFocused(target) else { if board.changeCount == ownChange { snapshot.restore(board) }; completion(false); return }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.postToPid(target.pid); up.postToPid(target.pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            // A user/app clipboard change takes precedence over restoration.
            if board.changeCount == ownChange { snapshot.restore(board) }
            // If the app exposes the selection and it has not moved at all,
            // the keyboard event may have been rejected. Offer manual copy.
            // Never issue a second paste automatically.
            if let original = target.selection, let current = capture(),
               current.pid == target.pid, CFEqual(current.element, target.element), let after = current.selection,
               original.location == after.location && original.length == after.length {
                completion(false); return
            }
            completion(true)
        }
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
