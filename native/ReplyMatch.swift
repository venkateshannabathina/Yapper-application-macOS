import Foundation

/// Finding the answer to a sent message among the lines read off a chat window (ReplyWatcher).
/// Kept free of AppKit and Accessibility so tests/reply-match-check.swift can run it on its own.
enum ReplyMatch {
    /// How many characters of the sent message identify it on the page.
    static let keyLength = 60

    /// Whether a line on the page is (the start of) the sent message.
    static func isSent(_ line: String, _ sent: String) -> Bool {
        let line = normalized(line), whole = normalized(sent)
        guard whole.count >= 3, !line.isEmpty else { return false }
        // A long message: its opening words are distinctive enough to match on.
        if whole.count > keyLength { return line.hasPrefix(normalized(String(sent.prefix(keyLength)))) || splitRun(line, of: whole) }
        // A short one ("Yes") must match whole, or an answer starting "Yes, I deleted…" would count.
        return line == whole || splitRun(line, of: whole)
    }

    /// The message may be split over several text runs: a long enough opening run counts.
    private static func splitRun(_ line: String, of whole: String) -> Bool {
        line.count >= 12 && whole.hasPrefix(line)
    }

    /// How many times the sent message appears on the page.
    static func occurrences(in lines: [String], of sent: String) -> Int {
        lines.filter { isSent($0, sent) }.count
    }

    /// The lines after the last appearance of the sent message: the newest answer.
    static func reply(in lines: [String], after sent: String) -> [String]? {
        guard let index = lines.lastIndex(where: { isSent($0, sent) }) else { return nil }
        var answer = Array(lines[(index + 1)...])
        // Stop where the user's next message starts (ChatGPT labels it "You said:").
        if let next = answer.firstIndex(where: { $0.hasPrefix("You said:") }) { answer = Array(answer[..<next]) }
        // A long message can continue over following runs; skip any that are part of it.
        let whole = normalized(sent)
        while let first = answer.first, whole.contains(normalized(first)) { answer.removeFirst() }
        return answer.filter { !isChrome($0) }
    }

    /// What the window showed on the watcher's first look, before the new message could have
    /// been answered.
    struct Baseline: Equatable {
        var answer: [String]
        var count: Int
    }

    /// Whether `answer` can belong to the message just sent rather than to an earlier copy of it:
    /// the app was seen working, the answer differs from the one already on screen, or the
    /// message now appears more often than at first.
    static func isNew(_ answer: [String], count: Int, since baseline: Baseline, sawWork: Bool) -> Bool {
        sawWork || answer != baseline.answer || count > baseline.count
    }

    /// Labels the apps put around messages: times, "ChatGPT said:", "Latest response".
    static func isChrome(_ line: String) -> Bool {
        line.range(of: #"^(\d{1,2}:\d{2}( ?[AaPp]\.? ?[Mm]\.?)?|Just now|\d+ (seconds?|minutes?) ago|(You|ChatGPT|Claude) said:|Claude responded:.*|Latest response|Thought for .*|Edited|Copy|Retry|in progress|not done|done|running|pending|completed|Thinking|Working|Chat mode|Stopped)$"#,
                   options: .regularExpression) != nil
    }

    static func normalized(_ text: String) -> String {
        text.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
