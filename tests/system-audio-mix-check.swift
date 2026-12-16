// Mixing this Mac's audio into the microphone's buffers (native/SystemAudio.swift).
import AVFoundation

@main struct SystemAudioMixCheck {
    static func buffer(rate: Double, frames: Int, value: Float) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, frameCapacity: AVAudioFrameCount(frames))!
        b.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames { b.floatChannelData![0][i] = value }
        return b
    }
    static func main() {
        let mixer = SystemAudioMixer()
        // Before the mic has spoken, system audio has nothing to line up with and is dropped.
        [Float](repeating: 0.5, count: 480).withUnsafeBufferPointer { mixer.push($0, rate: 48_000) }
        let first = buffer(rate: 16_000, frames: 160, value: 0.1)
        mixer.mix(into: first)
        assert(first.floatChannelData![0][0] == 0.1)

        // 48 kHz system audio is resampled to the mic's 16 kHz: 4,800 samples become ~1,600.
        [Float](repeating: 0.5, count: 4_800).withUnsafeBufferPointer { mixer.push($0, rate: 48_000) }
        let mic = buffer(rate: 16_000, frames: 1_600, value: 0.1)
        mixer.mix(into: mic)
        let p = mic.floatChannelData![0]
        assert(abs(p[800] - 0.6) < 0.001, "mixed: \(p[800])")
        assert(abs(p[1_590] - 0.6) < 0.001 || abs(p[1_590] - 0.1) < 0.001)

        // Loud audio is clipped, never wrapped.
        [Float](repeating: 0.9, count: 960).withUnsafeBufferPointer { mixer.push($0, rate: 48_000) }
        let loud = buffer(rate: 16_000, frames: 320, value: 0.9)
        mixer.mix(into: loud)
        assert(loud.floatChannelData![0][100] == 1)

        // A stall never lets call audio fall far behind the voice: at most 0.4 s waits.
        [Float](repeating: 0.2, count: 48_000 * 3).withUnsafeBufferPointer { mixer.push($0, rate: 48_000) }
        let after = buffer(rate: 16_000, frames: 16_000, value: 0)
        mixer.mix(into: after)
        assert(after.floatChannelData![0][6_400 + 10] == 0, "backlog capped")
        print("PASS system audio mix: lines up with the mic, resamples, clips and caps backlog")
    }
}
