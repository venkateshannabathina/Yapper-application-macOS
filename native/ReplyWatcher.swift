import AppKit
import ApplicationServices
import os
#if canImport(FoundationModels)
import FoundationModels
#endif

/// After a hands-free message is sent into ChatGPT's or Claude's window, reads the answer off
/// that window through Accessibility once it has finished, and turns it into a short summary in
/// yapper-mcp's reply shape. Nothing leaves the Mac: the summary is made on-device.
enum ReplyWatcher {
    private static let queue = DispatchQueue(label: "studio.yapper.local.reply-watcher")
    private static let pollEvery: TimeInterval = 1
    /// Long enough for a real task (a Claude coding session can work for half an hour).
    private static let timeLimit: TimeInterval = 30 * 60

    /// Watches `pid`'s focused window for the answer to `sent`; `done` runs on the main queue
    /// with a reply, or a failed reply when no answer could be read.
    private static let log = Logger(subsystem: "studio.yapper.local", category: "ReplyWatcher")

    static func watch(pid: pid_t, sent: String, done: @escaping ([String: Any]) -> Void) {
        log.notice("Watching for the answer in pid \(pid)")
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        // Electron apps (Claude) expose their chat to Accessibility only when asked to.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let began = Date()
        var last: [String] = [], stableSince = Date(), sawWork = false
        func poll() {
            guard NSRunningApplication(processIdentifier: pid) != nil else { finish(nil); return }
            let page = read(app)
            let answer = page.flatMap { reply(in: $0.lines, after: sent) } ?? []
            let busy = page?.busy ?? false
            sawWork = sawWork || busy
            if answer != last { last = answer; stableSince = Date() }
            // Done when the app shows no Stop button and the answer has held still a few seconds
            // (longer if a Stop button was never seen, since text may pause between steps).
            let settle: TimeInterval = sawWork ? 1.5 : 4
            if !answer.isEmpty, !busy, Date().timeIntervalSince(stableSince) >= settle { finish(answer.joined(separator: "\n")); return }
            if Date().timeIntervalSince(began) > timeLimit { finish(answer.isEmpty ? nil : answer.joined(separator: "\n")); return }
            queue.asyncAfter(deadline: .now() + pollEvery, execute: poll)
        }
        func finish(_ text: String?) {
            log.notice("Answer read: \(text?.count ?? -1) characters, last page \(last.count) lines")
            guard let text, !text.isEmpty else {
                DispatchQueue.main.async { done(failure("Couldn't read the answer from the app.")) }
                return
            }
            summarize(text) { reply in DispatchQueue.main.async { done(reply) } }
        }
        queue.asyncAfter(deadline: .now() + pollEvery, execute: poll)
    }

    // MARK: Reading the window

    struct Page { var lines: [String]; var busy: Bool }   // lines end at the message box

    /// The focused window's text, top to bottom, and whether a Stop (generating) button is shown.
    static func read(_ app: AXUIElement) -> Page? {
        guard let window = attribute(app, kAXFocusedWindowAttribute) ?? attribute(app, kAXMainWindowAttribute) else { return nil }
        var page = Page(lines: [], busy: false), budget = 12_000, composer: Int?
        func visit(_ element: AXUIElement, depth: Int) {
            guard budget > 0, depth < 80 else { return }
            budget -= 1
            let role = string(element, kAXRoleAttribute) ?? ""
            if role == kAXStaticTextRole as String, let value = string(element, kAXValueAttribute) {
                let line = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !line.isEmpty { page.lines.append(line) }
                return
            }
            // The message box and the controls after it (model picker etc.) aren't the answer.
            if role == kAXTextAreaRole as String { composer = page.lines.count; return }
            if role == kAXButtonRole as String {
                let label = [string(element, kAXTitleAttribute), string(element, kAXDescriptionAttribute)].compactMap { $0 }.joined(separator: " ")
                if label.range(of: #"\bstop\b"#, options: [.regularExpression, .caseInsensitive]) != nil { page.busy = true }
                return
            }
            for child in children(element) { visit(child, depth: depth + 1) }
        }
        visit(window, depth: 0)
        if let composer { page.lines = Array(page.lines[..<composer]) }
        return page
    }

    /// The lines after the last appearance of the sent message: the newest answer.
    static func reply(in lines: [String], after sent: String) -> [String]? {
        let key = normalized(String(sent.prefix(60)))
        guard key.count >= 3 else { return nil }
        // The message may be split over several text runs: match on its opening words.
        guard let index = lines.lastIndex(where: { normalized($0).hasPrefix(key) || (key.hasPrefix(normalized($0)) && normalized($0).count >= 12) })
        else { return nil }
        var answer = Array(lines[(index + 1)...])
        // Stop where the user's next message starts (ChatGPT labels it "You said:").
        if let next = answer.firstIndex(where: { $0.hasPrefix("You said:") }) { answer = Array(answer[..<next]) }
        // A long message can continue over following runs; skip any that are part of it.
        let whole = normalized(sent)
        while let first = answer.first, whole.contains(normalized(first)) { answer.removeFirst() }
        return answer.filter { !isChrome($0) }
    }

    /// Labels the apps put around messages: times, "ChatGPT said:", "Latest response".
    private static func isChrome(_ line: String) -> Bool {
        line.range(of: #"^(\d{1,2}:\d{2}( ?[AaPp]\.? ?[Mm]\.?)?|Just now|\d+ (seconds?|minutes?) ago|(You|ChatGPT|Claude) said:|Claude responded:.*|Latest response|Thought for .*|Edited|Copy|Retry|in progress|not done|done|running|pending|completed|Thinking|Working|Chat mode|Stopped)$"#,
                   options: .regularExpression) != nil
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value as? String : nil
    }
    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    // MARK: Summary

    /// Apple's on-device model when it's ready; otherwise the answer's own opening sentences.
    static func summarize(_ text: String, done: @escaping ([String: Any]) -> Void) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            Task {
                let session = LanguageModelSession(instructions: """
                    Summarize an assistant's answer for someone listening hands-free, in exactly two \
                    lines. First line: one short sentence covering what was done or the answer. Second \
                    line: start with "Suggestion: " and give one short next step, or anything that needs \
                    the user (a permission, a decision). Plain text.
                    """)
                if let response = try? await session.respond(to: "Answer to summarize:\n" + String(text.prefix(12_000))),
                   let reply = CodexRunner.parse(response.content) {
                    done(reply); return
                }
                done(excerpt(text))
            }
            return
        }
        #endif
        done(excerpt(text))
    }

    /// First sentence as the summary; the answer's own bullet points, or its next sentences, below.
    static func excerpt(_ text: String) -> [String: Any] {
        var lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // A long, multi-step answer (an agent at work) states its outcome at the end.
        if lines.count > 8 { lines = Array(lines.suffix(6)) }
        var sentences: [String] = []
        let joined = lines.joined(separator: " ") as NSString
        joined.enumerateSubstrings(in: NSRange(location: 0, length: joined.length), options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty { sentences.append(s) }
        }
        // Line 1: the opening sentence. Line 2: a sentence that advises or asks something of the user.
        let summary = clip(sentences.first ?? text, 160)
        let advice = #"\b(suggest|recommend|consider|should|next|try|you (can|could|may|might|need)|want to|let me know|\?$)"#
        let suggestion = sentences.dropFirst().first { $0.range(of: advice, options: [.regularExpression, .caseInsensitive]) != nil }
        return ["summary": summary, "bullets": suggestion.map { [clip($0, 120)] } ?? [], "at": ProfileStore.stamp()]
    }

    private static func clip(_ s: String, _ n: Int) -> String { s.count <= n ? s : String(s.prefix(n - 1)) + "…" }

    private static func failure(_ why: String) -> [String: Any] {
        ["summary": why, "bullets": [], "at": ProfileStore.stamp(), "failed": true]
    }
}
