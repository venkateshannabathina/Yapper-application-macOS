import Foundation

/// Where each piece of a recording is recognized, and what a recording that produced no text says.
///
/// Apple's on-device model is tried first wherever the Mac reports one for the language. A Mac
/// can report one that fails every time, though: a model that isn't downloaded, or a language
/// such as English (India) that onboarding's language card picked from the Mac's settings. Then
/// every piece failed twice on the Mac, and a recording with plenty of speech ended as "Didn't
/// catch that". So the retry goes to Apple's server (as onboarding's mic test does). If that
/// fails too (offline, say), a third try goes back to this Mac, so dictation without internet
/// works as before. Once the server has recognized audio that the Mac's model failed on twice,
/// that language skips the Mac's model until Yapper quits; one slow or silent piece doesn't.
struct SpeechAttempts {
    /// Mac-model failures the server then recognized, before a language moves to the server.
    static let strikesBeforeServer = 2

    /// Languages whose on-device model failed this run while Apple's server recognized the same audio.
    private(set) var serverOnly: Set<String> = []
    private var strikes: [String: Int] = [:]

    /// Whether `attempt` (0 the first try, 1 the retry, 2 the last try) of a piece runs on this Mac.
    func onDevice(locale: String, supported: Bool, attempt: Int) -> Bool {
        supported && attempt != 1 && !serverOnly.contains(locale)
    }

    /// Whether a piece gets another try after `attempt` gave `failed` (an error) or no text.
    /// The first try is retried on either; the server retry only on an error, and only when the
    /// first try ran on this Mac, so the last try goes back to it.
    static func shouldRetry(attempt: Int, failed: Bool, empty: Bool, firstTryOnDevice: Bool) -> Bool {
        switch attempt {
        case 0: return failed || empty
        case 1: return failed && firstTryOnDevice
        default: return false
        }
    }

    /// The retry recognized text after the first try failed on this Mac. `counts` is false for
    /// failures that say nothing about the Mac's model ("no speech"). After
    /// `strikesBeforeServer` such failures the language uses the server from now on; returns
    /// true when that is new.
    @discardableResult
    mutating func retryRecognized(locale: String, firstTryOnDevice: Bool, counts: Bool = true) -> Bool {
        guard firstTryOnDevice, counts else { return false }
        strikes[locale, default: 0] += 1
        guard strikes[locale, default: 0] >= Self.strikesBeforeServer else { return false }
        return serverOnly.insert(locale).inserted
    }

    /// Apple's "No speech detected" (kAFAssistantErrorDomain 1110): the recognizer heard no
    /// words. That is an empty result, not a failure to report.
    static func isNoSpeech(domain: String, code: Int) -> Bool {
        domain == "kAFAssistantErrorDomain" && code == 1110
    }

    /// Apple's "Siri and Dictation are disabled" (kLSRErrorDomain 201): macOS's own Dictation is
    /// off in System Settings → Keyboard, and Apple Speech refuses every request, on this Mac or
    /// its server, until it is turned on. Retrying is pointless.
    static func isDictationOff(domain: String, code: Int) -> Bool {
        domain == "kLSRErrorDomain" && code == 201
    }

    /// What a recording says when macOS Dictation is off: how to turn it on.
    static let dictationOff = "Dictation is turned off in macOS. Turn it on in System Settings → Keyboard → Dictation, then try again."

    /// What the pill and Yapper's window say when a recording with speech in it gave no text.
    /// `error` is the recognizer's last failure, if it failed: that is shown instead of blaming
    /// the speaker, so the real reason is visible.
    static func emptyResult(error: String?) -> (pill: String, detail: String) {
        guard let reason = error?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else {
            return ("Didn't catch that", "No speech was recognized. Try again.")
        }
        if reason == dictationOff { return ("Turn on Dictation", dictationOff) }
        return ("Couldn't transcribe", "Speech recognition failed: \(reason)")
    }
}

/// One piece of a recording through its tries (see SpeechAttempts): where the current try runs,
/// what it heard, and the first real failure. Every piece starts with a fresh value.
struct ChunkTries {
    /// A recognizer failure, reduced to what the retry rules read.
    struct Failure { let domain: String; let code: Int; let message: String }

    enum Outcome: Equatable {
        /// Run `recognize` again: `attempt` has moved on.
        case retry
        /// The piece is finished with `text` (possibly empty). `serverRecovered` is true when
        /// Apple's server recognized it after this Mac's first try really failed: one strike
        /// for `SpeechAttempts.retryRecognized`.
        case done(text: String, serverRecovered: Bool)
    }

    /// 0 the first try, 1 the retry, 2 the last try.
    private(set) var attempt = 0
    /// Whether the current try runs on this Mac.
    var onDevice = false
    /// Whether macOS 26's engine (ModernSpeech) already had its go at this piece.
    var modernTried = false
    /// What the current try has recognized so far.
    var partial = ""
    /// The first real failure among the tries: a later "no speech" doesn't hide it.
    private(set) var failure: String?
    /// The longest text an earlier try heard, kept in case a later one fails with less.
    private var earlierText = ""
    private var firstTryOnDevice = false
    /// Whether the first try's failure says something about the Mac's model (not "no speech").
    private var firstTryCounts = false

    /// Ends the current try with `error` (nil when it finished cleanly). `meaningful` is false
    /// for a piece that is only silence, which is never retried.
    mutating func finish(error: Failure?, meaningful: Bool) -> Outcome {
        let text = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        let noSpeech = error.map { SpeechAttempts.isNoSpeech(domain: $0.domain, code: $0.code) } ?? false
        let dictationOff = error.map { SpeechAttempts.isDictationOff(domain: $0.domain, code: $0.code) } ?? false
        if let error, !noSpeech, failure == nil {
            failure = dictationOff ? SpeechAttempts.dictationOff : error.message
        }
        if meaningful, !dictationOff,
           SpeechAttempts.shouldRetry(attempt: attempt, failed: error != nil, empty: text.isEmpty,
                                      firstTryOnDevice: attempt == 0 ? onDevice : firstTryOnDevice) {
            if text.count > earlierText.count { earlierText = text }
            if attempt == 0 {
                firstTryOnDevice = onDevice
                firstTryCounts = error != nil && !noSpeech
            }
            attempt += 1
            return .retry
        }
        let recovered = attempt == 1 && !onDevice && error == nil && !text.isEmpty && firstTryOnDevice && firstTryCounts
        let best = text.isEmpty || (error != nil && earlierText.count > text.count) ? earlierText : text
        return .done(text: best, serverRecovered: recovered)
    }
}
