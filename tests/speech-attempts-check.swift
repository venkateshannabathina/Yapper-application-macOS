import Foundation

@main struct SpeechAttemptsCheck {
    static func main() {
        var attempts = SpeechAttempts()

        // First try on this Mac where it reports a model, the retry on Apple's server, and a
        // last try back on this Mac, so dictation offline still works.
        assert(attempts.onDevice(locale: "en-IN", supported: true, attempt: 0))
        assert(!attempts.onDevice(locale: "en-IN", supported: true, attempt: 1))
        assert(attempts.onDevice(locale: "en-IN", supported: true, attempt: 2))
        assert(!attempts.onDevice(locale: "en-IN", supported: false, attempt: 0))

        // Retries: the first try on a failure or no text; the server try only on a failure after
        // a first try on this Mac; never more than three tries.
        assert(SpeechAttempts.shouldRetry(attempt: 0, failed: true, empty: false, firstTryOnDevice: true))
        assert(SpeechAttempts.shouldRetry(attempt: 0, failed: false, empty: true, firstTryOnDevice: true))
        assert(!SpeechAttempts.shouldRetry(attempt: 0, failed: false, empty: false, firstTryOnDevice: true))
        assert(SpeechAttempts.shouldRetry(attempt: 1, failed: true, empty: true, firstTryOnDevice: true), "Offline: back to this Mac")
        assert(!SpeechAttempts.shouldRetry(attempt: 1, failed: true, empty: true, firstTryOnDevice: false))
        assert(!SpeechAttempts.shouldRetry(attempt: 1, failed: false, empty: true, firstTryOnDevice: true))
        assert(!SpeechAttempts.shouldRetry(attempt: 2, failed: true, empty: true, firstTryOnDevice: true))

        // One failure the server then recognized doesn't move a language; a second does.
        assert(!attempts.retryRecognized(locale: "en-IN", firstTryOnDevice: true))
        assert(attempts.onDevice(locale: "en-IN", supported: true, attempt: 0), "One slow piece changes nothing")
        assert(attempts.retryRecognized(locale: "en-IN", firstTryOnDevice: true))
        assert(!attempts.onDevice(locale: "en-IN", supported: true, attempt: 0))
        assert(!attempts.onDevice(locale: "en-IN", supported: true, attempt: 2))
        assert(!attempts.retryRecognized(locale: "en-IN", firstTryOnDevice: true), "Already on the server")
        // "No speech" says nothing about the model, and a retry after a server failure changes nothing.
        for _ in 0..<3 { assert(!attempts.retryRecognized(locale: "en-US", firstTryOnDevice: true, counts: false)) }
        for _ in 0..<3 { assert(!attempts.retryRecognized(locale: "en-US", firstTryOnDevice: false)) }
        assert(attempts.onDevice(locale: "en-US", supported: true, attempt: 0))
        assert(attempts.serverOnly == ["en-IN"])
        print("PASS: the retry uses Apple's server, offline falls back to this Mac, and only repeated Mac failures move a language.")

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
        // macOS Dictation switched off: say how to turn it on instead of "Didn't catch that".
        assert(SpeechAttempts.isDictationOff(domain: "kLSRErrorDomain", code: 201))
        assert(!SpeechAttempts.isDictationOff(domain: "kAFAssistantErrorDomain", code: 201))
        let off = SpeechAttempts.emptyResult(error: SpeechAttempts.dictationOff)
        assert(off.pill == "Turn on Dictation" && off.detail.contains("System Settings → Keyboard → Dictation"))
        print("PASS: a recognizer failure says so; only an empty result says \"Didn't catch that\".")

        // One piece through its tries: a failed Mac try is retried on the server, whose text wins
        // and counts as a strike against the Mac's model.
        let macFailed = ChunkTries.Failure(domain: "kAFAssistantErrorDomain", code: 1101, message: "Model failed")
        var piece = ChunkTries(); piece.onDevice = true
        assert(piece.finish(error: macFailed, meaningful: true) == .retry && piece.attempt == 1)
        piece.onDevice = false; piece.partial = " Hello there "
        assert(piece.finish(error: nil, meaningful: true) == .done(text: "Hello there", serverRecovered: true))
        assert(piece.failure == "Model failed")
        // "No speech" on the Mac isn't a strike; silence is never retried.
        var quiet = ChunkTries(); quiet.onDevice = true
        assert(quiet.finish(error: .init(domain: "kAFAssistantErrorDomain", code: 1110, message: "No speech"), meaningful: true) == .retry)
        quiet.onDevice = false; quiet.partial = "Hi"
        assert(quiet.finish(error: nil, meaningful: true) == .done(text: "Hi", serverRecovered: false))
        assert(quiet.failure == nil)
        var silence = ChunkTries()
        assert(silence.finish(error: nil, meaningful: false) == .done(text: "", serverRecovered: false))
        // The server fails offline: the last try goes back to the Mac, and the longer earlier text wins over a failure.
        var offline = ChunkTries(); offline.onDevice = true; offline.partial = "partial words here"
        assert(offline.finish(error: macFailed, meaningful: true) == .retry)
        offline.onDevice = false
        assert(offline.finish(error: macFailed, meaningful: true) == .retry && offline.attempt == 2)
        offline.onDevice = true; offline.partial = "partial"
        assert(offline.finish(error: macFailed, meaningful: true) == .done(text: "partial words here", serverRecovered: false))
        // macOS Dictation off: no retry, and the piece says how to turn it on.
        var turnedOff = ChunkTries(); turnedOff.onDevice = true
        assert(turnedOff.finish(error: .init(domain: "kLSRErrorDomain", code: 201, message: "disabled"), meaningful: true) == .done(text: "", serverRecovered: false))
        assert(turnedOff.failure == SpeechAttempts.dictationOff)
        print("PASS: a piece's tries: server retry, offline fallback, no-speech, silence and Dictation off.")
    }
}
