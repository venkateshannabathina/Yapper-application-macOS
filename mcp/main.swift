import Foundation

// yapper-mcp: a minimal MCP server (JSON-RPC 2.0 over stdio, one message per line).
// Agents (Claude, Codex) call its `report` tool when they finish a request Yapper sent them.
// Each report is written as a small JSON file to Yapper's replies folder; the running app
// picks it up and shows it under the matching dictation bubble.

// The same folder as the app that contains this helper (native/DataFolder.swift).
let dataDir = DataFolder.url()
let repliesDir = dataDir.appendingPathComponent("replies")

let instructions = """
Yapper is the user's voice dictation app. Messages it sends you end with a tag like "(Yapper #7F3A)". \
When you finish a request that carries such a tag, call the `report` tool once with that id, a one-sentence \
summary of what you did, and one short suggestion (a next step, or anything that needs the user, such as a \
permission or a decision). The user may be away from the screen, so keep both brief and plain.
"""

let reportTool: [String: Any] = [
    "name": "report",
    "description": "Send the user a short summary of what you did for a Yapper request. Whenever a user message ends with a tag like (Yapper #7F3A), call this once when that request is finished or blocked: the user may be away from the screen and only hears back through this.",
    "inputSchema": [
        "type": "object",
        "properties": [
            "request_id": ["type": "string", "description": "The id from the message's (Yapper #id) tag, e.g. 7F3A."],
            "summary": ["type": "string", "description": "One short sentence covering what was done or the answer."],
            "suggestion": ["type": "string", "description": "One short next step, or anything that needs the user (a permission, a decision)."],
        ],
        "required": ["request_id", "summary"],
    ] as [String: Any],
]

func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}
func result(_ id: Any, _ value: [String: Any]) { send(["jsonrpc": "2.0", "id": id, "result": value]) }
func failure(_ id: Any, _ code: Int, _ message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}
func toolText(_ id: Any, _ text: String, isError: Bool = false) {
    result(id, ["content": [["type": "text", "text": text]], "isError": isError])
}

/// The id from the tag, however the agent passed it: "7F3A", "#7f3a", "Yapper #7F3A", or a
/// number. Ids are short hex strings Yapper generated; anything else can't name a file safely.
func requestID(_ value: Any?) -> String? {
    let text: String
    if let string = value as? String { text = string }
    else if let number = value as? NSNumber { text = number.stringValue }
    else { return nil }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let tagged = trimmed.range(of: #"#\s*[0-9A-Fa-f]{4,16}\b"#, options: .regularExpression)
        .map { String(trimmed[$0]).filter(\.isHexDigit) }
    let id = tagged ?? trimmed
    guard (4...16).contains(id.count), id.allSatisfy(\.isHexDigit) else { return nil }
    return id.uppercased()
}

func report(_ args: [String: Any]) throws -> String {
    guard let raw = requestID(args["request_id"]) else {
        throw NSError(domain: "yapper", code: 1, userInfo: [NSLocalizedDescriptionKey: "request_id must be the id from the message's (Yapper #id) tag, e.g. 7F3A. Call report again with it."])
    }
    let summary = (args["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !summary.isEmpty else { throw NSError(domain: "yapper", code: 2, userInfo: [NSLocalizedDescriptionKey: "summary is required"]) }
    let suggestion = (args["suggestion"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    // Yapper stores the suggestion as the reply's single bullet.
    let reply: [String: Any] = ["requestID": raw.uppercased(), "summary": summary, "bullets": suggestion.isEmpty ? [] : [suggestion],
                                "at": ISO8601DateFormatter().string(from: Date())]
    try FileManager.default.createDirectory(at: repliesDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let file = repliesDir.appendingPathComponent("\(raw.uppercased())-\(UUID().uuidString.prefix(8)).json")
    try JSONSerialization.data(withJSONObject: reply).write(to: file, options: .atomic)
    return "Shown to the user in Yapper."
}

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    let method = message["method"] as? String ?? ""
    guard let id = message["id"] else { continue }   // notifications need no answer
    let params = message["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        result(id, ["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "yapper", "version": "0.2.0"],
                    "instructions": instructions])
    case "ping": result(id, [:])
    case "tools/list": result(id, ["tools": [reportTool]])
    // Some clients ask for these even though only tools are offered; an empty list is quieter
    // than an error in their logs.
    case "resources/list": result(id, ["resources": []])
    case "resources/templates/list": result(id, ["resourceTemplates": []])
    case "prompts/list": result(id, ["prompts": []])
    case "tools/call":
        guard params["name"] as? String == "report" else { failure(id, -32602, "Unknown tool"); break }
        do { toolText(id, try report(params["arguments"] as? [String: Any] ?? [:])) }
        catch { toolText(id, error.localizedDescription, isError: true) }
    default: failure(id, -32601, "Method not found")
    }
}
