import Foundation

@main struct SavedFileCheck {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("yapper-saved-file-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("teleprompter.json")

        guard case .missing = SavedFile.load([String].self, from: file) else { fatalError("No file yet: missing") }
        try JSONEncoder().encode(["one", "two"]).write(to: file)
        guard case .loaded(let saved) = SavedFile.load([String].self, from: file), saved == ["one", "two"] else { fatalError("Loads what was saved") }

        // A damaged file is kept aside, byte for byte, so the next save can't overwrite it.
        try Data("{not json".utf8).write(to: file)
        guard case .unreadable(let kept?, _) = SavedFile.load([String].self, from: file, now: Date(timeIntervalSince1970: 42)) else { fatalError("Unreadable") }
        assert(kept.lastPathComponent == "teleprompter.unreadable-42.json")
        let keptBytes = try Data(contentsOf: kept); assert(keptBytes == Data("{not json".utf8))
        assert(!FileManager.default.fileExists(atPath: file.path))
        guard case .missing = SavedFile.load([String].self, from: file) else { fatalError("Starts fresh after") }
        print("PASS saved file: loads, starts empty, and keeps an unreadable file instead of losing it")
    }
}
