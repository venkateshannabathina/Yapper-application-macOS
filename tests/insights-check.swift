import Foundation

@main struct InsightsCheck {
    static func main() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-12T15:00:00Z")!
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
        let none = DictationStats([], now: now, calendar: calendar)
        assert(none == DictationStats([], now: now, calendar: calendar) && none.dictations == 0 && none.streak == 0)
        let stats = DictationStats([(ago(0.1), "hello there world"), (ago(1), "two  words"), (ago(2), "one"), (ago(10), "old words here now")],
                                   now: now, calendar: calendar)
        assert(stats.dictations == 4)
        assert(stats.totalWords == 10)
        assert(stats.weekWords == 6)          // the 10-day-old one is outside the week
        assert(stats.streak == 3)             // today, yesterday, the day before
        // Nothing yet today: the streak still counts up to yesterday.
        let yesterday = DictationStats([(ago(1), "a"), (ago(2), "b")], now: now, calendar: calendar)
        assert(yesterday.streak == 2)
        let gap = DictationStats([(ago(0), "a"), (ago(2), "b")], now: now, calendar: calendar)
        assert(gap.streak == 1)
        // The ledger keeps the same counts, and keeps them when the history is gone.
        var ledger = InsightsLedger.seeded(from: [(ago(0.1), "hello there world"), (ago(1), "two  words"), (ago(2), "one"), (ago(10), "old words here now")], calendar: calendar)
        assert(DictationStats(ledger, now: now, calendar: calendar) == stats)
        ledger.add("three more words", at: now, calendar: calendar)
        let after = DictationStats(ledger, now: now, calendar: calendar)
        assert(after.dictations == 5 && after.totalWords == 13 && after.streak == 3)
        let saved = try! JSONDecoder().decode(InsightsLedger.self, from: JSONEncoder().encode(ledger))
        assert(saved == ledger)
        print("PASS insights: dictations, words, last 7 days and streak; ledger survives without history")
    }
}
