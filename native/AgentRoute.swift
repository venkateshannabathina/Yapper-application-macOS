import AppKit
import Foundation

/// "ChatGPT, …" / "Hey Claude, …": a dictation that starts with an assistant's name is sent to
/// that app instead of the field under the cursor.
enum Agent: CaseIterable {
    case chatGPT, claude

    var name: String { self == .chatGPT ? "ChatGPT" : "Claude" }

    /// Bundle IDs in order of preference. The current ChatGPT Mac app ships as com.openai.codex.
    private var bundleIDs: [String] {
        self == .chatGPT ? ["com.openai.chat", "com.openai.codex"] : ["com.anthropic.claudefordesktop"]
    }

    /// The installed app, preferring one actually named after the assistant.
    var appURL: URL? {
        let all = bundleIDs.flatMap { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) }
        return all.first { $0.deletingPathExtension().lastPathComponent == name } ?? all.first
    }

    /// The assistant whose app this is, if any.
    static func owning(_ app: NSRunningApplication) -> Agent? {
        allCases.first { $0.bundleIDs.contains(app.bundleIdentifier ?? "") }
    }

    func running(at url: URL) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    /// Menu items that open an empty chat, pressed in order through the app's own menus.
    /// Claude's app also hosts Code, whose File menu offers "New Session"; switching to its
    /// Claude (chat) view first keeps messages out of coding sessions.
    private var newChatMenus: [[String]] {
        self == .chatGPT ? [["File", "New Chat"]] : [["Go", "Claude"], ["File", "New Chat"]]
    }

    /// Opens a new chat, then calls back with whether every step was found. A missing step stops
    /// the sequence, so nothing else is pressed (and the message then goes to the open chat).
    func openNewChat(pid: pid_t, completion: @escaping (Bool) -> Void) {
        func step(_ remaining: ArraySlice<[String]>) {
            guard let path = remaining.first else { completion(true); return }
            guard MenuPress.press(pid: pid, path: path) else { completion(false); return }
            // Give the app time to switch views or open the chat before the next step / paste.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { step(remaining.dropFirst()) }
        }
        step(newChatMenus[...])
    }
}

/// Presses a menu item by its titles ("File" → "New Chat") through Accessibility.
enum MenuPress {
    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }
    private static func title(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) == .success ? value as? String : nil
    }
    private static func enabled(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &value) != .success || (value as? Bool ?? true)
    }

    static func press(pid: pid_t, path: [String]) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar) == .success,
              let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return false }
        // Menu bar → bar item → its menu → menu item, and so on for deeper paths.
        var items = children(bar as! AXUIElement)
        var found: AXUIElement?
        for (depth, name) in path.enumerated() {
            guard let match = items.first(where: { title($0) == name }) else { return false }
            found = match
            if depth < path.count - 1 { items = children(match).flatMap(children) }
        }
        guard let found, enabled(found) else { return false }
        return AXUIElementPerformAction(found, kAXPressAction as CFString) == .success
    }
}

enum AgentRoute {
    /// Speech recognition spells the names several ways; "cloud" only counts after "hey".
    private static let patterns: [(Agent, String)] = [
        (.chatGPT, #"^(?:(?:hey|hi|ok|okay)[\s,]+)?chat\s*-?\s*g\.?\s*[pb]\.?\s*t\.?"#),
        (.claude, #"^(?:(?:hey|hi|ok|okay)[\s,]+)?(?:claude|claud|clod)\b(?!['’])"#),
        (.claude, #"^(?:hey|hi|ok|okay)[\s,]+cloud\b(?!['’])"#),
    ]

    /// Returns the assistant and the message without its name, or nil for ordinary dictation.
    static func parse(_ raw: String) -> (agent: Agent, message: String)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for (agent, pattern) in patterns {
            guard let match = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
            var rest = text[match.upperBound...].drop { " ,.:;!-–—".contains($0) }
            rest = rest.drop { $0.isWhitespace }
            guard !rest.isEmpty else { return nil }
            return (agent, rest.prefix(1).uppercased() + rest.dropFirst())
        }
        return nil
    }
}
