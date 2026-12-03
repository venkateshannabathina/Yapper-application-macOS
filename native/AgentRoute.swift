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

    func running(at url: URL) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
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
