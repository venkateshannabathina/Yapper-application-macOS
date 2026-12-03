import Foundation
import os

/// "ChatGPT, …" runs in the background through the Codex CLI that ships inside the ChatGPT app
/// (the user's own ChatGPT sign-in), read-only, and comes back as a summary under the bubble.
/// ChatGPT's chat window can't reach a local MCP server, so this is how its answer returns.
enum CodexRunner {
    private static let log = Logger(subsystem: "studio.yapper.local", category: "CodexRunner")
    /// Long enough for a real task; a run past this is stopped and reported as unfinished.
    private static let timeLimit: TimeInterval = 10 * 60

    static var executable: URL? {
        let bundled = URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
        return FileManager.default.isExecutableFile(atPath: bundled.path) ? bundled : nil
    }

    private static let replyFormat = """


        Reply for someone listening hands-free: first line is one short sentence with the outcome; \
        then 2-4 very short bullets, each starting with "- ". Mention anything that needs the user \
        (a permission, a decision). Plain text, no headings.
        """

    /// Runs `message`, then calls `done` on the main queue with a reply in yapper-mcp's shape.
    static func run(_ message: String, workFolder: URL, done: @escaping ([String: Any]) -> Void) {
        guard let codex = executable else { done(failure("ChatGPT's Codex isn't installed.")); return }
        try? FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let answer = workFolder.appendingPathComponent("answer-\(UUID().uuidString).txt")
        let process = Process()
        process.executableURL = codex
        // read-only: it can look things up and read files, but never changes anything on the Mac.
        process.arguments = ["exec", "--skip-git-repo-check", "-s", "read-only",
                             "-C", FileManager.default.homeDirectoryForCurrentUser.path,
                             "-o", answer.path, message + replyFormat]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        // To a file, not a pipe: a full pipe would stall Codex before it exits.
        let errorLog = workFolder.appendingPathComponent("errors-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: errorLog.path, contents: nil)
        process.standardError = try? FileHandle(forWritingTo: errorLog)
        let deadline = DispatchWorkItem { if process.isRunning { log.info("Codex run timed out"); process.terminate() } }
        process.terminationHandler = { finished in
            deadline.cancel()
            let tail = String(decoding: ((try? Data(contentsOf: errorLog)) ?? Data()).suffix(400), as: UTF8.self)
            try? FileManager.default.removeItem(at: errorLog)
            let text = (try? String(contentsOf: answer, encoding: .utf8)) ?? ""
            try? FileManager.default.removeItem(at: answer)
            let reply: [String: Any]
            if finished.terminationReason == .uncaughtSignal { reply = failure("ChatGPT took too long and was stopped.") }
            else if let parsed = parse(text) { reply = parsed }
            else {
                log.info("Codex run failed: \(tail, privacy: .private)")
                reply = failure(tail.localizedCaseInsensitiveContains("login") || tail.localizedCaseInsensitiveContains("auth")
                                ? "ChatGPT needs you to sign in to Codex." : "ChatGPT couldn't finish this request.")
            }
            DispatchQueue.main.async { done(reply) }
        }
        do {
            try process.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit, execute: deadline)
            log.info("Codex run started")
        } catch {
            done(failure("ChatGPT's Codex couldn't start."))
        }
    }

    /// First plain line is the summary; "- " / "• " / "* " / "1." lines are bullets.
    static func parse(_ text: String) -> [String: Any]? {
        var summary = ""; var bullets: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let range = line.range(of: #"^([-•*]|\d+[.)])\s+"#, options: .regularExpression) {
                bullets.append(String(line[range.upperBound...]))
            } else if summary.isEmpty {
                summary = line
            }
        }
        if summary.isEmpty, let first = bullets.first { summary = first; bullets.removeFirst() }
        guard !summary.isEmpty else { return nil }
        return ["summary": summary, "bullets": Array(bullets.prefix(6)), "at": ProfileStore.stamp()]
    }

    private static func failure(_ why: String) -> [String: Any] {
        ["summary": why, "bullets": [], "at": ProfileStore.stamp(), "failed": true]
    }
}
