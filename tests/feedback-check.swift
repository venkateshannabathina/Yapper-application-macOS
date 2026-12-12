import Foundation

// The feedback email: the person's words first, then versions; the mailto fallback keeps them intact.
@main struct FeedbackCheck {
    static func main() {
        assert(!FeedbackReport(message: "  \n ").canSend)
        var report = FeedbackReport(kind: .bug, message: "Holding Fn did nothing\nafter lunch", appVersion: "0.9", build: "13",
                                    system: "macOS 26.1", machine: "Mac15,12")
        assert(report.canSend)
        assert(report.subject == "Yapper 0.9 Bug: Holding Fn did nothing")
        assert(report.body.hasPrefix("Holding Fn did nothing\nafter lunch\n\n—\nYapper 0.9 (13)\nmacOS 26.1\nMac15,12"))
        assert(!report.body.contains("Log attached"))
        report.logName = "Yapper-0.9-log.txt"
        assert(report.body.hasSuffix("Log attached: Yapper-0.9-log.txt"))

        let long = FeedbackReport(kind: .idea, message: String(repeating: "a", count: 80), appVersion: "0.9")
        assert(long.subject == "Yapper 0.9 Idea: " + String(repeating: "a", count: 57) + "…")

        let tricky = FeedbackReport(kind: .other, message: "1+1 & more?", appVersion: "0.9", build: "13")
        let link = tricky.mailto(to: "help@example.com")!.absoluteString
        assert(link.hasPrefix("mailto:help@example.com?subject="))
        assert(link.contains("1%2B1") && link.contains("%26") && !link.contains("Log attached"))
        assert(FeedbackReport.recipient(["YapperFeedbackEmail": " help@example.com "]) == "help@example.com")
        assert(FeedbackReport.recipient([:]) == "")
        let row = tricky.row(log: String(repeating: "x", count: 30), logLimit: 10)
        assert(row["kind"] == "other" && row["message"] == "1+1 & more?" && row["app_version"] == "0.9" && row["build"] == "13")
        assert(row["log"] == "…" + String(repeating: "x", count: 10))
        assert(tricky.row(log: nil)["log"] == nil && report.row(log: "")["kind"] == "bug")
        assert(FeedbackReport.Destination([:]) == nil)
        assert(FeedbackReport.Destination(["YapperSupabaseURL": "http://x.supabase.co", "YapperSupabaseKey": "k"]) == nil)
        let place = FeedbackReport.Destination(["YapperSupabaseURL": "https://abc.supabase.co", "YapperSupabaseKey": " eyJanon "])!
        let request = place.request(row)
        assert(request.url?.absoluteString == "https://abc.supabase.co/rest/v1/feedback" && request.httpMethod == "POST")
        assert(request.value(forHTTPHeaderField: "apikey") == "eyJanon" && request.value(forHTTPHeaderField: "Authorization") == "Bearer eyJanon")
        let publishable = FeedbackReport.Destination(["YapperSupabaseURL": "https://abc.supabase.co", "YapperSupabaseKey": "sb_publishable_x"])!.request(row)
        assert(publishable.value(forHTTPHeaderField: "apikey") == "sb_publishable_x" && publishable.value(forHTTPHeaderField: "Authorization") == nil)
        assert(request.value(forHTTPHeaderField: "Prefer") == "return=minimal")
        let sent = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
        assert(sent == row)
        print("PASS feedback: subject, body, log note, mailto encoding, recipient, Supabase row and request")
    }
}
