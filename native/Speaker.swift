import AVFoundation
import os

/// Reads agent summaries aloud (see Host), in the voice chosen in Settings: one of Microsoft
/// Edge's natural online voices, or a voice on this Mac. If Edge can't be reached, the same text
/// is read by the best voice on this Mac, so a summary is never lost. One voice at a time across
/// the app.
@MainActor @Observable
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = Speaker()

    /// From the moment reading is asked for (Edge audio takes a moment to arrive) until it ends.
    private(set) var isSpeaking = false

    private let synth = AVSpeechSynthesizer()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var utterance: AVSpeechUtterance?
    @ObservationIgnored private var fetch: Task<Void, Never>?
    /// The last few Edge clips, so replaying a sample is instant and costs no network.
    @ObservationIgnored private var recent: [(key: String, audio: Data)] = []
    private static let log = Logger(subsystem: "studio.yapper.local", category: "Speaker")

    private override init() {
        super.init()
        synth.delegate = self
    }

    /// Play/stop, for the preview buttons.
    func speak(_ text: String) {
        if isSpeaking { stop() } else { say(text) }
    }

    /// Reads `text`, replacing anything already being read.
    func say(_ text: String) {
        stop()
        isSpeaking = true
        let settings = YapperSettingsStore.shared
        switch ReadingVoice.choice(settings.readingVoice) {
        case .mac(let voice):
            speakOnMac(text, voice: voice)
        case .edge(let voice):
            let prosody = EdgeVoice.Prosody(rate: settings.readingRate, pitch: settings.readingPitch)
            let key = "\(voice.id) \(prosody.rateValue) \(prosody.pitchValue)\n\(text)"
            if let audio = recent.first(where: { $0.key == key })?.audio { play(audio, text: text); return }
            fetch = Task { [weak self] in
                do {
                    let audio = try await EdgeVoice.synthesize(text, voice: voice.id, prosody: prosody)
                    guard let self, !Task.isCancelled else { return }
                    self.remember(key, audio)
                    self.play(audio, text: text)
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    Self.log.error("Edge voice unavailable, reading on this Mac: \(error.localizedDescription, privacy: .public)")
                    self.speakOnMac(text, voice: ReadingVoice.resolve(""))
                }
            }
        }
    }

    func stop() {
        fetch?.cancel()
        fetch = nil
        player?.stop()
        player = nil
        utterance = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        isSpeaking = false
    }

    /// Loudness of whatever is reading now, as the Speech volume slider moves.
    func setVolume(_ volume: Double) {
        player?.volume = Float(volume)
    }

    /// The Rate, Pitch and Speech volume settings, mapped onto the Mac's own speech: rate as a
    /// share of the normal speed, and pitch as a multiplier matching Edge's Hz shift (about
    /// ±25% at the ends of the slider).
    private func speakOnMac(_ text: String, voice: AVSpeechSynthesisVoice?) {
        let settings = YapperSettingsStore.shared
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = (AVSpeechUtteranceDefaultSpeechRate * (1 + Float(settings.readingRate) / 100))
            .clamped(to: AVSpeechUtteranceMinimumSpeechRate...AVSpeechUtteranceMaximumSpeechRate)
        utterance.pitchMultiplier = (1 + Float(settings.readingPitch) / 200).clamped(to: 0.5...2)
        utterance.volume = Float(settings.readingVolume)
        self.utterance = utterance
        synth.speak(utterance)
    }

    private func play(_ audio: Data, text: String) {
        do {
            let player = try AVAudioPlayer(data: audio)
            player.delegate = self
            player.volume = Float(YapperSettingsStore.shared.readingVolume)
            self.player = player
            guard player.play() else { throw EdgeVoice.Failure.noAudio }
            Self.log.notice("Reading with Edge (\(audio.count, privacy: .public) bytes)")
        } catch {
            Self.log.error("Edge audio didn't play, reading on this Mac: \(error.localizedDescription, privacy: .public)")
            player = nil
            speakOnMac(text, voice: ReadingVoice.resolve(""))
        }
    }

    private func remember(_ key: String, _ audio: Data) {
        recent.removeAll { $0.key == key }
        recent.append((key, audio))
        if recent.count > 6 { recent.removeFirst() }
    }

    /// Only the reading still current ends the speaking state; a late callback from one that
    /// was replaced is ignored.
    private func ended(utterance done: AVSpeechUtterance? = nil, player finished: AVAudioPlayer? = nil) {
        if let done, done !== utterance { return }
        if let finished, finished !== player { return }
        utterance = nil
        player = nil
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.ended(utterance: u) }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.ended(utterance: u) }
    }
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.ended(player: p) }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ p: AVAudioPlayer, error: Error?) {
        Task { @MainActor in self.ended(player: p) }
    }

    /// A reply as one passage: the summary, then each bullet.
    static func passage(_ reply: TranscriptEntry.Reply) -> String {
        ([reply.summary] + reply.bullets.prefix(1)).map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }

    static func sample(for style: YapperSettingsStore.SummaryStyle) -> String {
        switch style {
        case .adhd:
            "Done. Claude fixed the login bug. Two files changed. Tests pass."
        case .detailed:
            "Claude looked into the login bug. The session token was expiring early, so it updated the refresh logic in two files and added a test. All tests now pass."
        }
    }
}

/// The voices summaries can be read in. The setting holds "" (Automatic: Edge's most natural
/// voice), "edge:<Edge short name>", or the identifier of a voice on this Mac.
enum ReadingVoice {
    enum Choice { case edge(EdgeVoice.Voice), mac(AVSpeechSynthesisVoice?) }

    static func tag(_ voice: EdgeVoice.Voice) -> String { "edge:" + voice.id }

    static func choice(_ setting: String) -> Choice {
        if setting.isEmpty { return .edge(EdgeVoice.automatic) }
        if setting.hasPrefix("edge:") { return .edge(EdgeVoice.voice(String(setting.dropFirst(5))) ?? EdgeVoice.automatic) }
        return .mac(resolve(setting))
    }

    /// English voices on this Mac, most natural first: Premium, then Enhanced, then the standard
    /// ones. Among equals, the user's own region comes first (an Indian English voice in India).
    static func voices() -> [AVSpeechSynthesisVoice] {
        let region = Locale.current.region?.identifier ?? ""
        func local(_ voice: AVSpeechSynthesisVoice) -> Bool { voice.language.hasSuffix("-" + region) }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .filter { !$0.identifier.contains(".siri.") }   // Siri's voices aren't for other apps
            .sorted { a, b in
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                if local(a) != local(b) { return local(a) }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            .reduce(into: []) { kept, voice in   // one entry per name and region
                if !kept.contains(where: { label($0) == label(voice) }) { kept.append(voice) }
            }
    }

    /// The saved Mac voice if it is still installed, otherwise the best one.
    static func resolve(_ identifier: String) -> AVSpeechSynthesisVoice? {
        if !identifier.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: identifier) { return voice }
        return voices().first
    }

    /// "Ava (Premium) · US": Apple's own name (it carries the quality) and the region.
    static func label(_ voice: AVSpeechSynthesisVoice) -> String {
        let region = voice.language.split(separator: "-").dropFirst().first.map(String.init) ?? ""
        return region.isEmpty ? voice.name : "\(voice.name) · \(region)"
    }
}
