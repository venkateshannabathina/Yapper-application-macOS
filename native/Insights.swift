import Foundation
import os

/// Each account's insights ledger (DictationStats.swift), saved in Yapper's data folder as
/// insights.json. The words, dictations and streak come from here, not from the history, so
/// they stay with the account when dictations are deleted or history is off.
final class InsightsStore {
    private let file: URL
    private var ledgers: [String: InsightsLedger]
    private static let log = Logger(subsystem: "studio.yapper.local", category: "Insights")

    init(folder: URL) {
        file = folder.appendingPathComponent("insights.json")
        ledgers = (try? JSONDecoder().decode([String: InsightsLedger].self, from: Data(contentsOf: file))) ?? [:]
    }

    /// The account's ledger. The very first one is started from the history already on this Mac,
    /// so nobody's counts drop to zero when this arrives.
    func ledger(for account: String, history: () -> [(Date, String)]) -> InsightsLedger {
        if let ledger = ledgers[account] { return ledger }
        let first = ledgers.isEmpty ? InsightsLedger.seeded(from: history()) : InsightsLedger()
        ledgers[account] = first
        save()
        return first
    }

    func add(_ text: String, at date: Date, account: String, history: () -> [(Date, String)]) {
        var ledger = self.ledger(for: account, history: history)
        ledger.add(text, at: date)
        ledgers[account] = ledger
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(ledgers).write(to: file, options: .atomic)
        } catch { Self.log.error("Couldn't save insights: \(String(describing: error), privacy: .public)") }
    }
}
