import Foundation
import os

/// Connects Yapper's report server (yapper-mcp, inside the app) to the Claude app, so Claude can
/// report back when it finishes a request Yapper sent it. Claude reads its local MCP servers from
/// claude_desktop_config.json when it starts. Yapper writes only its own "yapper" entry: every
/// other setting in the file is kept, and the file as it was is saved next to it as a backup.
/// A file Yapper can't read as JSON is never touched.
enum ClaudeConnection {
    enum State: Equatable { case notInstalled, notConnected, connected, moved, unreadable }

    private static let log = Logger(subsystem: "studio.yapper.local", category: "ClaudeConnection")
    static let entry = "yapper"

    /// Claude's own file; a test points this at a copy.
    static var configFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")

    /// The report server shipped inside this copy of Yapper.
    static var server: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/yapper-mcp")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    static func state() -> State {
        guard Agent.claude.appURL != nil else { return .notInstalled }
        guard let config = try? read() else { return .unreadable }
        let servers = config["mcpServers"] as? [String: Any] ?? [:]
        guard let command = (servers[entry] as? [String: Any])?["command"] as? String else { return .notConnected }
        return FileManager.default.isExecutableFile(atPath: command) ? .connected : .moved
    }

    /// Adds Yapper's entry, or points it at this copy of Yapper. Claude uses it from its next start.
    static func connect() throws {
        guard let server else { throw failure("This copy of Yapper has no report server.") }
        var config = try read()
        var servers = config["mcpServers"] as? [String: Any] ?? [:]
        var mine = servers[entry] as? [String: Any] ?? [:]
        mine["command"] = server.path
        // A test profile keeps its own replies folder; the installed app uses the default one.
        if let folder = ProcessInfo.processInfo.environment["YAPPER_DATA_DIR"] { mine["env"] = ["YAPPER_DATA_DIR": folder] }
        else { mine.removeValue(forKey: "env") }
        servers[entry] = mine
        config["mcpServers"] = servers
        try write(config)
        log.notice("Connected to Claude: \(server.path, privacy: .public)")
    }

    static func disconnect() throws {
        var config = try read()
        guard var servers = config["mcpServers"] as? [String: Any], servers[entry] != nil else { return }
        servers.removeValue(forKey: entry)
        config["mcpServers"] = servers
        try write(config)
        log.notice("Disconnected from Claude")
    }

    /// At launch: if Yapper was moved since it connected, its entry points at a server that's
    /// gone, and Claude's reports would silently stop. Point it at this copy instead.
    static func repairIfMoved() {
        guard state() == .moved else { return }
        do { try connect(); log.notice("Claude connection repaired after Yapper moved") }
        catch { log.error("Claude connection repair failed: \(error.localizedDescription, privacy: .public)") }
    }

    // MARK: The file

    private static func read() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: configFile.path) else { return [:] }
        let data = try Data(contentsOf: configFile)
        if data.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) { return [:] }
        guard let config = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw failure("Claude's settings file isn't in a format Yapper can safely change.")
        }
        return config
    }

    private static func write(_ config: [String: Any]) throws {
        let manager = FileManager.default
        let folder = configFile.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if manager.fileExists(atPath: configFile.path) {
            let backup = folder.appendingPathComponent("claude_desktop_config.json.yapper-backup")
            try? manager.removeItem(at: backup)
            try manager.copyItem(at: configFile, to: backup)
        }
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: configFile, options: .atomic)
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configFile.path)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "Yapper.ClaudeConnection", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
