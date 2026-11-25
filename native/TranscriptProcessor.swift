import Foundation

/// Native formatting uses only the user's local vocabulary and style settings.
/// This service runs even when the dashboard is closed or its web view stalls.
enum TranscriptProcessor {
    static func format(_ raw: String, profile: [String: Any]) -> String {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return "" }
        var rules: [String: String] = [:]
        for entry in profile["dictionary"] as? [[String: Any]] ?? [] {
            guard let word = entry["word"] as? String, !word.isEmpty else { continue }
            let correction = entry["from"] as? String ?? ""
            let source = (correction.isEmpty ? word : correction).trimmingCharacters(in: .whitespacesAndNewlines)
            if !source.isEmpty { rules[source.lowercased()] = word }
        }
        for entry in profile["snippets"] as? [[String: Any]] ?? [] {
            guard let trigger = entry["trigger"] as? String, let expansion = entry["expansion"] as? String, !expansion.isEmpty else { continue }
            let source = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            if !source.isEmpty { rules[source.lowercased()] = expansion }
        }
        let style = (profile["settings"] as? [String: Any])?["style"] as? String ?? "formal"
        let keys = rules.keys.sorted { $0.utf16.count > $1.utf16.count }
        let ns = input as NSString
        var index = 0, output = ""
        func ordinary(_ value: String) -> String { style == "very-casual" ? value.lowercased() : value }
        if !keys.isEmpty {
            let pattern = "(?<![\\p{L}\\p{N}_])(?:" + keys.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")(?![\\p{L}\\p{N}_])"
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                for match in regex.matches(in: input, range: NSRange(location: 0, length: ns.length)) {
                    output += ordinary(ns.substring(with: NSRange(location: index, length: match.range.location - index)))
                    let spoken = ns.substring(with: match.range)
                    output += rules[spoken.lowercased()] ?? spoken
                    index = NSMaxRange(match.range)
                }
            }
        }
        var tail = ordinary(ns.substring(from: index))
        if (style == "casual" || style == "very-casual") && tail.hasSuffix(".") { tail.removeLast() }
        if style == "excited" && !tail.isEmpty && !tail.hasSuffix("!") && !tail.hasSuffix("?") {
            if tail.hasSuffix(".") { tail.removeLast() }; tail += "!"
        }
        return output + tail
    }
}
