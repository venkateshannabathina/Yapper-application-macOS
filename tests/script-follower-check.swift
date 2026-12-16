// Following a reader through a teleprompter script (native/ScriptFollower.swift).

@main struct ScriptFollowerCheck {
    static func main() {
        let script = "Hi, I'm Venkatesh, and this is Yapper. [smile at the camera] Yapper lets you talk to your Mac instead of typing. Press a key and say what you mean."
        var f = ScriptFollower(text: script)
        assert(f.words[f.current].text == "Hi,")

        // Reading moves it to the next word to say.
        assert(f.hear("hi I'm Venkatesh and this is Yapper"))
        // The note is skipped: next comes "Yapper" after the brackets.
        assert(f.words[f.current].text == "Yapper", "skips notes, got \(f.words[f.current].text)")

        // An ad-lib that isn't in the script leaves it where it is.
        let before = f.current
        assert(!f.hear("oh sorry let me start that again"))
        assert(f.current == before)

        // A single short common word doesn't move it.
        assert(!f.hear("to"))
        assert(f.current == before)

        // Recognisers write words their own way: one letter off still counts.
        assert(f.hear("Yapper lets you talk to your Mac"))
        assert(f.words[f.current].text == "instead")

        // A misheard small word ("the" for "that") doesn't hold it back at the next long word.
        var m = ScriptFollower(text: "you know made that fluidic flow of voice")
        assert(m.hear("you know made"))
        assert(m.hear("you know made the fluidic"))
        assert(m.words[m.current].text == "flow", "got \(m.words[m.current].text)")

        // Skipping a sentence: it catches up when you read further ahead.
        assert(f.hear("press a key and say what"))
        assert(f.words[f.current].text == "you")

        // Re-reading an earlier passage clearly (several words) moves it back.
        assert(f.hear("lets you talk to your Mac"))
        assert(f.words[f.current].text == "instead")

        // A phrase repeated far ahead isn't jumped to.
        let long = (["one two three four five six seven eight nine ten"] + Array(repeating: "filler words here and there", count: 20) + ["one two three four"]).joined(separator: " ")
        var g = ScriptFollower(text: long)
        assert(g.hear("one two three four"))
        assert(g.words[g.current].text == "five", "stays near the start, got \(g.current)")

        // Clicking a word jumps there; jumping into a note lands after it.
        f.jump(to: 0)
        assert(f.current == 0)
        let noteIndex = f.words.firstIndex(where: { $0.note })!
        f.jump(to: noteIndex)
        assert(f.words[f.current].text == "Yapper")

        // The end of the script finishes it.
        var h = ScriptFollower(text: "Thank you all for watching today")
        assert(h.hear("thank you all for watching today"))
        assert(h.finished)

        print("PASS script follower")
    }
}
