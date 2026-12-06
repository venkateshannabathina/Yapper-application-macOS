import Foundation

/// Where Yapper keeps its profile and agent replies, for both the app and yapper-mcp.
/// Development builds use a folder of their own, so a released Yapper on the same Mac opens
/// fresh, like it does for everyone else, and the two never share a profile.
enum DataFolder {
    static let developmentBundleID = "studio.yapper.local"

    static func name(bundleID: String?) -> String {
        bundleID == developmentBundleID ? "Yapper Dev" : "Yapper"
    }

    /// `YAPPER_DATA_DIR` (tests) wins; otherwise ~/Library/Application Support/<name>.
    static func url(bundleID: String? = Bundle.main.bundleIdentifier,
                    environment: [String: String] = ProcessInfo.processInfo.environment,
                    supportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) -> URL {
        if let dir = environment["YAPPER_DATA_DIR"] { return URL(fileURLWithPath: dir) }
        return supportRoot.appendingPathComponent(name(bundleID: bundleID))
    }

    /// Development builds once used the shared "Yapper" folder. The first time a development
    /// build starts after the split, that data moves to "Yapper Dev" (moved, never deleted).
    @discardableResult
    static func moveDevelopmentData(bundleID: String? = Bundle.main.bundleIdentifier,
                                    supportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                                    files: FileManager = .default) -> Bool {
        guard bundleID == developmentBundleID else { return false }
        let old = supportRoot.appendingPathComponent("Yapper"), new = supportRoot.appendingPathComponent(name(bundleID: bundleID))
        guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { return false }
        return (try? files.moveItem(at: old, to: new)) != nil
    }
}
