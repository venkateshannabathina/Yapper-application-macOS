import Foundation

/// Where each piece of a recording is recognized, and what a recording that produced no text says.
///
/// Apple's on-device model is tried first wherever the Mac reports one for the language. A Mac
/// can report one that fails every time, though: a model that isn't downloaded, or a language
/// such as English (India) that onboarding's language card picked from the Mac's settings. Then
/// every piece failed twice on the Mac, and a recording with plenty of speech ended as "Didn't
/// catch that". The retry now goes to Apple's server (as onboarding's mic test does), and once
/// the server has recognized audio that the Mac's model failed on, that language skips the Mac's
/// model until Yapper quits.
struct SpeechAttempts {
    /// Languages whose on-device model failed this run while Apple's server recognized the same audio.
    private(set) var serverOnly: Set<String> = []

    /// Whether `attempt` (0 the first try, 1 the retry) of a piece must stay on this Mac.
    func onDevice(locale: String, supported: Bool, attempt: Int) -> Bool {
        supported && attempt == 0 && !serverOnly.contains(locale)
    }

    /// The retry recognized text. If the first try failed on this Mac, use the server for this
    /// language from now on. Returns true when that is new.
    @discardableResult
    mutating func retryRecognized(locale: String, firstTryOnDevice: Bool) -> Bool {
        guard firstTryOnDevice else { return false }
        return serverOnly.insert(locale).inserted
    }

    /// Apple's "No speech detected" (kAFAssistantErrorDomain 1110): the recognizer heard no
    /// words. That is an empty result, not a failure to report.
    static func isNoSpeech(domain: String, code: Int) -> Bool {
        domain == "kAFAssistantErrorDomain" && code == 1110
    }

    /// What the pill and Yapper's window say when a recording with speech in it gave no text.
    /// `error` is the recognizer's last failure, if it failed: that is shown instead of blaming
    /// the speaker, so the real reason is visible.
    static func emptyResult(error: String?) -> (pill: String, detail: String) {
        guard let reason = error?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else {
            return ("Didn't catch that", "No speech was recognized. Try again.")
        }
        return ("Couldn't transcribe", "Speech recognition failed: \(reason)")
    }
}
