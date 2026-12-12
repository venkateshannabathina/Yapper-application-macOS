import AppKit

/// Yapper's own start and stop sounds: a short tick up when dictation starts listening and a tick
/// down when it stops ("Crisp tick", native/Assets/Cue*.wav, see Cues-LICENSE.txt).
enum Cue: String, CaseIterable {
    case start = "CueStart"
    case stop = "CueStop"

    /// The sound file in the app's Resources (copied there by build.sh).
    var resource: (name: String, ext: String) { (rawValue, "wav") }
}

/// Plays the cues, loaded once so the first tick isn't late.
final class CuePlayer {
    /// How loud a cue plays (0 to 1): a soft tick under whatever you're listening to, not an alert.
    static let volume: Float = 0.25

    private var sounds: [Cue: NSSound] = [:]

    init() {
        for cue in Cue.allCases {
            if let url = Bundle.main.url(forResource: cue.resource.name, withExtension: cue.resource.ext) {
                let sound = NSSound(contentsOf: url, byReference: true)
                sound?.volume = Self.volume
                sounds[cue] = sound
            }
        }
    }

    func play(_ cue: Cue) {
        guard let sound = sounds[cue] else { return }
        // A quick start-stop restarts the tick instead of skipping it.
        if sound.isPlaying { sound.stop() }
        sound.play()
    }
}
