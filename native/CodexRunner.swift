import Foundation
import os

/// "ChatGPT, …" runs in the background through the Codex CLI that ships inside the ChatGPT app
/// (the user's own ChatGPT sign-in), read-only, and comes back as a summary under the bubble.
/// ChatGPT's chat window can't reach a local MCP server, so this is how its answer returns.
enum CodexRunner {
    private static let log = Logger(subsystem: "studio.yapper.local", category: "CodexRunner")
    /// Long enough for a real task; a run past this is stopped and reported as unfinished.
    private static let timeLimit: TimeInterval = 10 * 60
    /// ChatGPT's fast everyday model (from Codex's model list).
    private static let fastModel = "gpt-6.2-sol"

    static var executable: URL? {
        let bundled = URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
        return FileManager.default.isExecutableFile(atPath: bundled.path) ? bundled : nil
    }

    private static let replyFormat = """


        Reply for someone listening hands-free, in exactly two lines. First line: one short sentence \
        covering what was done or the answer. Second line: start with "Suggestion: " and give one short \
        next step, or anything that needs the user (a permission, a decision). Plain text.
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
        // Speed: skip the user's Codex setup (plugins, MCP servers, memories, hooks: ~12 s of start-up
        // per run) and use the fast model at low effort. Measured: 22 s → 10 s for a short question.
        process.arguments = ["exec", "--ignore-user-config", "--ephemeral", "--skip-git-repo-check",
                             "-m", fastModel, "-c", "model_reasoning_effort=\"low\"", "-s", "read-only",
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

    /// Two lines: what was done, then a suggestion (stored as the reply's only bullet).
    /// Leading bullet marks and a "Suggestion:" label are removed.
    static func parse(_ text: String) -> [String: Any]? {
        let lines = text.split(whereSeparator: \.isNewline).map { line -> String in
            var s = line.trimmingCharacters(in: .whitespaces)
            if let r = s.range(of: #"^([-•*]|\d+[.)])\s+"#, options: .regularExpression) { s.removeSubrange(r) }
            return s
        }.filter { !$0.isEmpty }
        guard let summary = lines.first else { return nil }
        let suggestion = lines.dropFirst().first { $0.lowercased().hasPrefix("suggestion") } ?? lines.dropFirst().first
        let cleaned = suggestion.map { $0.replacingOccurrences(of: #"^suggestion\s*:\s*"#, with: "", options: [.regularExpression, .caseInsensitive]) }
        return ["summary": summary, "bullets": cleaned.map { [$0] } ?? [], "at": ProfileStore.stamp()]
    }

    private static func failure(_ why: String) -> [String: Any] {
        ["summary": why, "bullets": [], "at": ProfileStore.stamp(), "failed": true]
    }
}
