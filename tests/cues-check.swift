import AVFoundation

// Every cue has its sound in native/Assets (build.sh copies them into the app), and each is a
// short tick: long enough to hear, short enough not to end up in the recording.
@main struct CuesCheck {
    static func main() {
        for cue in Cue.allCases {
            let url = URL(fileURLWithPath: "native/Assets/\(cue.resource.name).\(cue.resource.ext)")
            guard let file = try? AVAudioFile(forReading: url) else {
                fatalError("Missing or unreadable \(url.path)")
            }
            let seconds = Double(file.length) / file.processingFormat.sampleRate
            assert(seconds > 0.05 && seconds < 0.3, "\(cue) lasts \(seconds) s")
        }
        let build = (try? String(contentsOfFile: "build.sh", encoding: .utf8)) ?? ""
        for cue in Cue.allCases {
            assert(build.contains("\(cue.resource.name).\(cue.resource.ext)"), "build.sh doesn't copy \(cue)")
        }
        assert(CuePlayer.volume > 0 && CuePlayer.volume <= 0.4, "Cues should stay quiet")
        print("\(Cue.allCases.count) cues present and short")
    }
}
