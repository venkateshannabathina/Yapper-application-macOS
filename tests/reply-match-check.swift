// Finding the answer to a Live message on a chat page (native/ReplyMatch.swift).

@main struct ReplyMatchCheck {
    static func main() {
        // A short message must not match an answer line that merely starts with the same word.
        let page = ["Delete the old branch", "Done. Want me to delete it?", "Yes", "Yes, I deleted the branch.", "Anything else?"]
        assert(ReplyMatch.reply(in: page, after: "Yes") == ["Yes, I deleted the branch.", "Anything else?"])
        assert(!ReplyMatch.isSent("Yes, I deleted the branch.", "Yes"))
        assert(ReplyMatch.isSent("  YES ", "Yes"))

        // A long message still matches on its opening words, and a split first run counts.
        let long = "Please look through the release script and tell me which steps can fail halfway through"
        assert(ReplyMatch.isSent(long, long))
        assert(ReplyMatch.isSent("Please look through the release", long))
        assert(ReplyMatch.reply(in: ["Please look through the release", "script and tell me which steps can fail halfway through", "Two steps can."], after: long) == ["Two steps can."])

        // A repeated message: the old answer, already on screen, isn't new...
        let sent = "What is the weather today in Paris"
        let before = [sent, "Sunny, 18 degrees."]
        let base = ReplyMatch.Baseline(answer: ReplyMatch.reply(in: before, after: sent)!, count: ReplyMatch.occurrences(in: before, of: sent))
        assert(base == .init(answer: ["Sunny, 18 degrees."], count: 1))
        assert(!ReplyMatch.isNew(["Sunny, 18 degrees."], count: 1, since: base, sawWork: false))
        // ...until the message shows again, the answer changes, or the app was seen working.
        let after = before + [sent, "Sunny, 18 degrees."]
        assert(ReplyMatch.occurrences(in: after, of: sent) == 2)
        assert(ReplyMatch.isNew(["Sunny, 18 degrees."], count: 2, since: base, sawWork: false))
        assert(ReplyMatch.isNew(["Cloudy, 15 degrees."], count: 1, since: base, sawWork: false))
        assert(ReplyMatch.isNew(["Sunny, 18 degrees."], count: 1, since: base, sawWork: true))

        // App labels around messages are dropped.
        assert(ReplyMatch.reply(in: ["Hello there", "Claude said:", "Hi!", "Copy"], after: "Hello there") == ["Hi!"])

        print("PASS reply match: short replies, repeats and split messages hold")
    }
}
