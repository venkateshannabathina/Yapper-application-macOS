// macOS 26's speech engine (native/ModernSpeech.swift): pieces are joined and converted without
// losing audio, and, where this Mac has the engine and an English model, a spoken sentence comes
// back as text. That part doesn't depend on macOS Dictation being on.
import AVFoundation
import Foundation

@main struct ModernSpeechCheck {
    static func main() {
        // Joining: three microphone-sized pieces become one buffer with every sample in order.
        let mic = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        var pieces: [AVAudioPCMBuffer] = []
        var next: Float = 0
        for size in [480, 1024, 333] {
            let b = AVAudioPCMBuffer(pcmFormat: mic, frameCapacity: AVAudioFrameCount(size))!
            b.frameLength = AVAudioFrameCount(size)
            for i in 0..<size { b.floatChannelData![0][i] = next; next += 1 }
            pieces.append(b)
        }
        let joined = ModernSpeech.join(pieces)!
        assert(joined.frameLength == 1837)
        assert((0..<1837).allSatisfy { joined.floatChannelData![0][$0] == Float($0) })
        assert(ModernSpeech.join([]) == nil)

        // Converting 48 kHz to the engine's usual 16 kHz keeps the duration.
        let engine = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let second = AVAudioPCMBuffer(pcmFormat: mic, frameCapacity: 48_000)!
        second.frameLength = 48_000
        for i in 0..<48_000 { second.floatChannelData![0][i] = sin(Float(i) * 0.05) * 0.3 }
        let converted = ModernSpeech.convert(second, to: engine)!
        assert(abs(Int(converted.frameLength) - 16_000) < 200, "\(converted.frameLength)")
        assert(ModernSpeech.convert(converted, to: engine) === converted)
        print("PASS modern speech: pieces joined in order, converted to 16 kHz")

        // End to end, where the engine and its English model are on this Mac.
        guard ModernSpeech.usable(locale: "en-US") else { print("PASS modern speech: joined and converted (engine not on this Mac, end-to-end skipped)"); return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("s.aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", file.path, "Please send the report to the team by Friday morning"]
        try! say.run(); say.waitUntilExit()
        let audio = try! AVAudioFile(forReading: file)
        let all = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
        try! audio.read(into: all)
        var result: Result<String, Error>?
        ModernSpeech.transcribe([all], locale: "en-US", contextWords: ["Yapper"]) { result = $0 }
        let until = Date().addingTimeInterval(40)
        while result == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        switch result {
        case .success(let text)?:
            assert(text.lowercased().contains("report") && text.lowercased().contains("friday"), text)
            print("PASS modern speech: joined, converted, and \"\(text)\" heard on this Mac")
        case .failure(ModernSpeech.Unavailable.modelDownloading)?:
            print("PASS modern speech: joined and converted (English model downloading, end-to-end skipped)")
        case .failure(let error)?: fatalError("transcription failed: \(error)")
        case nil: fatalError("transcription timed out")
        }
    }
}
