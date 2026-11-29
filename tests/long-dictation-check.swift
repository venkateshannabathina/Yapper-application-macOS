import Foundation
import AVFoundation

@main struct LongDictationCheck {
    static func main() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
        input.frameLength = 1600
        let capture = SpeechSegments()
        var chunks: [SpeechSegments.Chunk] = []
        var index = 0
        // 185 seconds, including a long pause, and speech well past the
        // original recognizer's first final result.
        for i in 0..<1850 {
            let value: Float = (i >= 330 && i < 390) ? 0 : Float(i + 1) / 10000 + 0.012
            let data = input.floatChannelData![0]
            for j in 0..<1600 { data[j] = value }
            if capture.append(input) { chunks.append(contentsOf: capture.drain()) }
            index += 1
        }
        capture.finish()
        chunks.append(contentsOf: capture.drain())
        var samples = 0
        var lastValue: Float = 0
        var expectedIndex = 0
        for chunk in chunks {
            assert(chunk.seconds <= 18.101)
            var skip = chunk.overlap
            for piece in chunk.pieces {
                if skip > 0.0001 { skip -= piece.seconds; continue }
                let expected: Float = (expectedIndex >= 330 && expectedIndex < 390) ? 0 : Float(expectedIndex + 1) / 10000 + 0.012
                let value = piece.buffer.floatChannelData![0][0]
                assert(abs(value - expected) < 0.00001, "Buffer missing, duplicated, out of order, or overwritten at \(expectedIndex)")
                lastValue = value
                expectedIndex += 1
                samples += Int(piece.buffer.frameLength)
            }
        }
        assert(index == 1850 && expectedIndex == index && samples == 2_960_000)
        assert(lastValue > 0.19)
        assert(chunks.count > 10)
        assert(SegmentTranscript.merge("The first idea.", "The second idea.", overlapping: false) == "The first idea. The second idea.")
        assert(SegmentTranscript.merge("We need a blue garden.", "blue garden in the morning.", overlapping: true) == "We need a blue garden. in the morning.")
        assert(SegmentTranscript.merge("Yes.", "Yes.", overlapping: false) == "Yes. Yes.")
        assert(SegmentTranscript.merge("", "A final segment.", overlapping: false) == "A final segment.")
        assert(capture.drain().isEmpty && !capture.append(input))
        print("PASS: 185 seconds (2,960,000 samples) preserved in \(chunks.count) ordered chunks, including silence, overlap, final flush and buffer ownership.")
    }
}
