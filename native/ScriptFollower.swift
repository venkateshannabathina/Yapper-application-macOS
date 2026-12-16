import Foundation

/// Follows a reader through a script by matching what the speech recogniser hears against the
/// words ahead. Pure logic, no audio: PrompterListener feeds it text, the prompter reads `current`.
///
/// - It only looks a short way ahead (`lookahead` words), so a phrase repeated later in the
///   script can't pull it forward.
/// - It needs several words in a row to agree before it moves, and more for short common words,
///   so ad-libs and background talk leave it where it is.
/// - It moves back only on a strict match of several words, when you clearly re-read a passage.
/// - Notes in [square brackets] are shown but never spoken: it skips over them.
struct ScriptFollower {
    struct Word: Equatable {
        /// As written, punctuation included.
        let text: String
        /// Lowercased letters and digits only; empty inside [notes].
        let key: String
        let note: Bool
    }

    let words: [Word]
    /// The next word to say. Everything before it is history.
    private(set) var current = 0
    var lookahead = 40
    var finished: Bool { current >= words.count }

    /// Indices of words that can be spoken (not notes, not punctuation-only).
    private let spoken: [Int]

    init(text: String) {
        var list: [Word] = [], inNote = false
        for raw in text.split(whereSeparator: { $0.isWhitespace }) {
            let token = String(raw)
            if token.hasPrefix("[") { inNote = true }
            let note = inNote
            if token.hasSuffix("]") || token.contains("]") { inNote = false }
            list.append(Word(text: token, key: note ? "" : Self.normalize(token), note: note))
        }
        words = list
        spoken = list.indices.filter { !list[$0].key.isEmpty }
        current = spoken.first ?? 0
    }

    static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    static let shortWords: Set<String> = ["a", "an", "the", "and", "or", "but", "in", "on", "at", "to", "of", "is", "it", "i", "you", "we", "so", "for", "with", "this", "that", "be", "are", "was", "my", "me", "uh", "um", "yeah", "ok", "okay"]

    /// Moves to `index` (a click on a word, or Restart), skipping notes.
    mutating func jump(to index: Int) {
        current = spoken.first(where: { $0 >= index }) ?? words.count
    }

    /// Feeds the latest recognised text (a whole utterance or just its newest part). Returns true
    /// when the reading position moved.
    @discardableResult
    mutating func hear(_ recognised: String) -> Bool {
        let heard = recognised.split(whereSeparator: { $0.isWhitespace }).map { Self.normalize(String($0)) }.filter { !$0.isEmpty }
        guard !heard.isEmpty, !spoken.isEmpty else { return false }
        let tail = Array(heard.suffix(6))
        // Where we are in the list of speakable words.
        let here = spoken.firstIndex(where: { $0 >= current }) ?? spoken.count
        let from = max(0, here - 30), to = min(spoken.count - 1, here + lookahead)
        guard from <= to else { return false }

        var best: (end: Int, score: Int)?
        for end in from...to {
            let score = Self.score(tail, against: spoken, words: words, endingAt: end)
            guard score > 0 else { continue }
            let last = words[spoken[end]].key
            let short = Self.shortWords.contains(last) || last.count <= 3
            let backwards = end < here - 1
            // A lone longer word right where you are (the start of a new phrase) is enough;
            // anything else needs words in a row to agree.
            // A distinctive word (5+ letters) that is exactly the next one, or one after it, also
            // counts on its own: the recogniser often gets the small word before it wrong.
            let loneWord = !short && ((score == tail.count && (0...2).contains(end - here))
                                      || (last.count >= 5 && (0...1).contains(end - here)))
            guard score >= (backwards ? 4 : short ? 3 : 2) || (!backwards && loneWord) else { continue }
            if let b = best {
                // Prefer more agreement, then the spot closest ahead of where we are.
                if score > b.score || (score == b.score && abs(end - here) < abs(b.end - here)) { best = (end, score) }
            } else { best = (end, score) }
        }
        guard let match = best else { return false }
        let next = match.end + 1 < spoken.count ? spoken[match.end + 1] : words.count
        guard next != current else { return false }
        current = next
        return true
    }

    /// How many of the heard words, read backwards from the last, line up with the script ending
    /// at spoken[end]. One extra or missing word in between is forgiven.
    private static func score(_ tail: [String], against spoken: [Int], words: [Word], endingAt end: Int) -> Int {
        var t = tail.count - 1, s = end, score = 0, slack = 1
        while t >= 0 && s >= 0 {
            if same(tail[t], words[spoken[s]].key) { score += 1; t -= 1; s -= 1 }
            else if slack > 0, t > 0, same(tail[t - 1], words[spoken[s]].key) { slack -= 1; t -= 1 }      // an extra word was heard
            else if slack > 0, s > 0, same(tail[t], words[spoken[s - 1]].key) { slack -= 1; s -= 1 }      // a word was skipped
            else { break }
            if score == 0 { break }
        }
        return score
    }

    /// Equal, or close enough for a recogniser's spelling (one letter off in longer words, or a
    /// word still being said).
    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if a.count >= 4 && b.hasPrefix(a) { return true }
        guard a.count >= 5, b.count >= 5, abs(a.count - b.count) <= 1 else { return false }
        return distance(a, b) <= 1
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var row = Array(0...y.count)
        for i in 1...x.count {
            var prev = row[0]; row[0] = i
            for j in 1...y.count {
                let temp = row[j]
                row[j] = x[i - 1] == y[j - 1] ? prev : min(prev, row[j], row[j - 1]) + 1
                prev = temp
            }
        }
        return row[y.count]
    }
}
