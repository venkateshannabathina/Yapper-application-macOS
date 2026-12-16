import Foundation

/// Reads a JSON file Yapper saved. A file that exists but can't be read is set aside next to it
/// (name-unreadable-<time>.json) instead of being overwritten by the next save, so nothing in
/// it is lost.
enum SavedFile {
    enum Result<Value> {
        case loaded(Value)
        /// No file yet: start empty.
        case missing
        /// The file couldn't be read; it was moved to `keptAt` (nil if even that failed).
        case unreadable(keptAt: URL?, error: Error)
    }

    static func load<Value: Decodable>(_ type: Value.Type, from file: URL, now: Date = Date()) -> Result<Value> {
        guard FileManager.default.fileExists(atPath: file.path) else { return .missing }
        do {
            return .loaded(try JSONDecoder().decode(Value.self, from: Data(contentsOf: file)))
        } catch {
            let stamp = Int(now.timeIntervalSince1970)
            let kept = file.deletingPathExtension()
                .appendingPathExtension("unreadable-\(stamp)").appendingPathExtension(file.pathExtension)
            let moved = (try? FileManager.default.moveItem(at: file, to: kept)) != nil
            return .unreadable(keptAt: moved ? kept : nil, error: error)
        }
    }
}
