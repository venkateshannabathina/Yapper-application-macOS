import Foundation

/// What "Send Feedback" puts in the email: the person's own words first, then the facts that
/// help find a glitch (app version, macOS, Mac model). Kept free of AppKit so it is tested
/// (tests/feedback-check.swift); Settings → About sends it (FeedbackSender in AboutPage.swift).
struct FeedbackReport: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case bug = "Bug"
        case idea = "Idea"
        case other = "Other"
        var id: Self { self }
        /// The `kind` column's value.
        var column: String {
            switch self {
            case .bug: "bug"
            case .idea: "idea"
            case .other: "other"
            }
        }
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

    /// One row for the Supabase `feedback` table (supabase/feedback.sql). The log is cut to its
    /// last `logLimit` characters to stay under the table's limit.
    func row(log: String?, logLimit: Int = 50_000) -> [String: String] {
        var row = ["kind": kind.column, "message": String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(5000)),
                   "app_version": appVersion, "build": build, "os_version": system, "machine": machine]
        if let log, !log.isEmpty { row["log"] = log.count > logLimit ? "…" + String(log.suffix(logLimit)) : log }
        return row
    }

    /// Where feedback goes: Info.plist `YapperSupabaseURL` and `YapperSupabaseKey` (the
    /// project's public anon key, which can only add feedback). Nil: Send opens an email.
    struct Destination: Equatable {
        let endpoint: URL
        let key: String
        init?(_ info: [String: Any]) {
            let base = (info["YapperSupabaseURL"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let key = (info["YapperSupabaseKey"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, let url = URL(string: base), url.scheme == "https", url.host != nil else { return nil }
            self.endpoint = url.appendingPathComponent("rest/v1/feedback")
            self.key = key
        }
        func request(_ row: [String: String]) -> URLRequest {
            var request = URLRequest(url: endpoint, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(key, forHTTPHeaderField: "apikey")
            // A legacy anon key is a JWT and goes in both headers; a newer publishable key
            // (sb_publishable_…) only in apikey.
            if key.hasPrefix("eyJ") { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
            request.httpBody = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
            return request
        }
    }

    /// The feedback address from Info.plist (`YapperFeedbackEmail`); empty means the person
    /// types one in their mail app.
    static func recipient(_ info: [String: Any]) -> String {
        (info["YapperFeedbackEmail"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
    }
}
