import Foundation

@main struct NativeFormatCheck {
    static func main() {
        var profile: [String: Any] = [
            "dictionary": [["from":"foo", "word":"bar"], ["from":"bar", "word":"baz"]],
            "snippets": [["trigger":"say foo", "expansion":"Two lines\nHere"]],
            "settings": ["style":"formal"]
        ]
        assert(TranscriptProcessor.format("Foo bar; foobar. Say foo.", profile: profile) == "bar baz; foobar. Two lines\nHere.")
        profile["settings"] = ["style":"very-casual"]
        assert(TranscriptProcessor.format("HELLO SAY FOO.", profile: profile) == "hello Two lines\nHere")
        profile["settings"] = ["style":"excited"]
        assert(TranscriptProcessor.format("Hello.", profile: profile) == "Hello!")
        assert(TranscriptProcessor.format("Hello?", profile: profile) == "Hello?")
        assert(TranscriptProcessor.format("  ", profile: profile).isEmpty)
        print("PASS Swift native transcript formatting: replacements, literal snippets, case, punctuation and whitespace.")
    }
}
