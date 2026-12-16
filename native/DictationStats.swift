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

/// The counts behind the insights pills, kept apart from the dictation history: deleting
/// dictations, turning history off or starting with an empty history never resets your words,
/// dictations or streak. One ledger per account (InsightsStore).
struct InsightsLedger: Codable, Equatable {
    var dictations = 0
    var words = 0
    /// Words per day ("2026-12-14"), for the streak and the last 7 days.
    var days: [String: Int] = [:]

    static func dayKey(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    mutating func add(_ text: String, at date: Date, calendar: Calendar = .current) {
        let count = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        dictations += 1; words += count
        days[Self.dayKey(date, calendar), default: 0] += count
    }

    /// A first ledger, from the history that's on this Mac.
    static func seeded(from entries: [(Date, String)], calendar: Calendar = .current) -> InsightsLedger {
        var ledger = InsightsLedger()
        for (date, text) in entries { ledger.add(text, at: date, calendar: calendar) }
        return ledger
    }
}

extension DictationStats {
    init(_ ledger: InsightsLedger, now: Date = Date(), calendar: Calendar = .current) {
        dictations = ledger.dictations
        totalWords = ledger.words
        for back in 0..<7 {
            if let day = calendar.date(byAdding: .day, value: -back, to: now) { weekWords += ledger.days[InsightsLedger.dayKey(day, calendar)] ?? 0 }
        }
        var day = now
        if ledger.days[InsightsLedger.dayKey(day, calendar)] == nil { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        while ledger.days[InsightsLedger.dayKey(day, calendar)] != nil {
            streak += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
    }
}
