import Foundation

/// What "Send Feedback" puts in the email: the person's own words first, then the facts that
/// help find a glitch (app version, macOS, Mac model). Kept free of AppKit so it is tested
/// (tests/feedback-check.swift); Settings → About sends it (FeedbackSender in AboutPage.swift).
struct FeedbackReport: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case bug = "Something's glitching"
        case idea = "Idea"
        case other = "Other"
        var id: Self { self }
        var tag: String {
            switch self {
            case .bug: "Bug"
            case .idea: "Idea"
            case .other: "Feedback"
            }
        }
    }

    var kind: Kind = .bug
    var message = ""
    var appVersion = ""
    var build = ""
    var system = ""
    var machine = ""
    /// Name of the attached log file, when one is attached.
    var logName: String?

    var canSend: Bool { !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var subject: String {
        let first = message.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let short = first.count > 60 ? String(first.prefix(57)) + "…" : first
        return "Yapper \(appVersion) \(kind.tag)" + (short.isEmpty ? "" : ": \(short)")
    }

    var body: String {
        var lines = [message.trimmingCharacters(in: .whitespacesAndNewlines), "", "—"]
        lines.append("Yapper \(appVersion) (\(build))")
        if !system.isEmpty { lines.append(system) }
        if !machine.isEmpty { lines.append(machine) }
        if let logName { lines.append("Log attached: \(logName)") }
        return lines.joined(separator: "\n")
    }

    /// A mailto: link, for Macs where Mail isn't set up. It can't carry the log.
    func mailto(to recipient: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = recipient
        var copy = self
        copy.logName = nil
        parts.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: copy.body)]
        // URLComponents leaves "+" alone, which mail apps read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// The JSON sent to the feedback form service (Web3Forms: it emails the message to the
    /// inbox its access key belongs to, so no address is written into the app). The log goes
    /// in the message, after the details, cut to its last `logLimit` characters.
    func formFields(accessKey: String, log: String?, logLimit: Int = 20_000) -> [String: String] {
        var text = body
        if let log, !log.isEmpty {
            let tail = log.count > logLimit ? "…" + String(log.suffix(logLimit)) : log
            text += "\n\nRecent log:\n" + tail
        }
        return ["access_key": accessKey, "subject": subject, "from_name": "Yapper \(appVersion)", "message": text]
    }

    /// Info.plist `YapperFeedbackKey`: the form service's access key. Empty: Send opens Mail.
    static func formKey(_ info: [String: Any]) -> String {
        (info["YapperFeedbackKey"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// The feedback address from Info.plist (`YapperFeedbackEmail`); empty means the person
    /// types one in their mail app.
    static func recipient(_ info: [String: Any]) -> String {
        (info["YapperFeedbackEmail"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
    }
}
