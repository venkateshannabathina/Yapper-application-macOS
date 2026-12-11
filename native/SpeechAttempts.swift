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
