import Foundation

// Development and released copies keep separate data, and the one-time move never loses any.
@main struct DataFolderCheck {
    static func main() {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yapper-data-\(UUID().uuidString)")
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        try! files.createDirectory(at: root, withIntermediateDirectories: true)

        assert(DataFolder.name(bundleID: "studio.yapper.local") == "Yapper Dev")
        assert(DataFolder.name(bundleID: "org.mightystar.yapper") == "Yapper")
        assert(DataFolder.name(bundleID: nil) == "Yapper")
        assert(DataFolder.url(bundleID: "org.mightystar.yapper", environment: [:], supportRoot: root).lastPathComponent == "Yapper")
        assert(DataFolder.url(bundleID: "studio.yapper.local", environment: ["YAPPER_DATA_DIR": "/tmp/x"], supportRoot: root).path == "/tmp/x")

        // Released copies never move anything.
        let shared = root.appendingPathComponent("Yapper"), dev = root.appendingPathComponent("Yapper Dev")
        try! files.createDirectory(at: shared, withIntermediateDirectories: true)
        try! Data("{\"history\":[1]}".utf8).write(to: shared.appendingPathComponent("profile.json"))
        assert(!DataFolder.moveDevelopmentData(bundleID: "org.mightystar.yapper", supportRoot: root, files: files))
        assert(files.fileExists(atPath: shared.path) && !files.fileExists(atPath: dev.path))

        // A development build moves the old shared data once, intact.
        assert(DataFolder.moveDevelopmentData(bundleID: "studio.yapper.local", supportRoot: root, files: files))
        assert(!files.fileExists(atPath: shared.path))
        assert((try? String(contentsOf: dev.appendingPathComponent("profile.json"), encoding: .utf8)) == "{\"history\":[1]}")

        // Never again, and never over existing development data.
        try! files.createDirectory(at: shared, withIntermediateDirectories: true)
        assert(!DataFolder.moveDevelopmentData(bundleID: "studio.yapper.local", supportRoot: root, files: files))
        assert(files.fileExists(atPath: shared.path) && files.fileExists(atPath: dev.appendingPathComponent("profile.json").path))

        print("PASS data folder: development and released copies keep separate data; the one-time move keeps it intact")
    }
}
