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
    private var sounds: [Cue: NSSound] = [:]

    init() {
        for cue in Cue.allCases {
            if let url = Bundle.main.url(forResource: cue.resource.name, withExtension: cue.resource.ext) {
                sounds[cue] = NSSound(contentsOf: url, byReference: true)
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
