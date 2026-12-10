import Foundation

@main struct SpeechAttemptsCheck {
    static func main() {
        var attempts = SpeechAttempts()

        // First try on this Mac where it reports a model; the retry always may use Apple's server.
        assert(attempts.onDevice(locale: "en-IN", supported: true, attempt: 0))
        assert(!attempts.onDevice(locale: "en-IN", supported: true, attempt: 1))
        assert(!attempts.onDevice(locale: "en-IN", supported: false, attempt: 0))

        // The server recognized what the Mac's model failed on: that language goes to the server.
        assert(attempts.retryRecognized(locale: "en-IN", firstTryOnDevice: true))
        assert(!attempts.onDevice(locale: "en-IN", supported: true, attempt: 0))
        assert(!attempts.retryRecognized(locale: "en-IN", firstTryOnDevice: true), "Already on the server")
        // Other languages still try this Mac first.
        assert(attempts.onDevice(locale: "en-US", supported: true, attempt: 0))
        // A retry after a server failure changes nothing.
        assert(!attempts.retryRecognized(locale: "en-US", firstTryOnDevice: false))
        assert(attempts.onDevice(locale: "en-US", supported: true, attempt: 0))
        assert(attempts.serverOnly == ["en-IN"])
        print("PASS: the retry uses Apple's server, and a language whose Mac model failed stays there.")

        // Apple's "No speech detected" is an empty result, not a failure to report.
        assert(SpeechAttempts.isNoSpeech(domain: "kAFAssistantErrorDomain", code: 1110))
        assert(!SpeechAttempts.isNoSpeech(domain: "kAFAssistantErrorDomain", code: 1101))
        assert(!SpeechAttempts.isNoSpeech(domain: "kLSRErrorDomain", code: 1110))

        // With speech heard but no text, the pill blames the recognizer when it failed.
        let empty = SpeechAttempts.emptyResult(error: nil)
        assert(empty.pill == "Didn't catch that" && empty.detail == "No speech was recognized. Try again.")
        assert(SpeechAttempts.emptyResult(error: "  ").pill == "Didn't catch that")
        let failed = SpeechAttempts.emptyResult(error: "Siri and Dictation are disabled")
        assert(failed.pill == "Couldn't transcribe")
        assert(failed.detail == "Speech recognition failed: Siri and Dictation are disabled")
        print("PASS: a recognizer failure says so; only an empty result says \"Didn't catch that\".")
    }
}
