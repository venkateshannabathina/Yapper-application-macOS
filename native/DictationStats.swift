import Foundation

/// Totals over (date, text) pairs. Pure, so it is tested without the app (dev.sh TESTS).
struct DictationStats: Equatable {
    var dictations = 0, totalWords = 0, weekWords = 0, streak = 0

    init(_ entries: [(Date, String)], now: Date = Date(), calendar: Calendar = .current) {
        let weekAgo = now.addingTimeInterval(-7 * 86400)
        var days = Set<Date>()
        for (date, text) in entries {
            let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
            dictations += 1; totalWords += words
            if date >= weekAgo && date <= now { weekWords += words }
            days.insert(calendar.startOfDay(for: date))
        }
        // Days in a row with a dictation, up to today (or yesterday, before today's first one).
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        while days.contains(day) {
            streak += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
    }
}
