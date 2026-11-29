import AVFoundation
import Accelerate
import Foundation

/// The microphone is independent of the lifetimes of Speech recognition tasks.
/// Each PCM buffer owns its memory; the audio engine is free to reuse its tap
/// buffers. The lock only protects short in-memory queue operations.
final class SpeechSegments {
    struct Piece {
        let buffer: AVAudioPCMBuffer
        let seconds: Double
        let rms: Float
    }
    struct Chunk {
        let pieces: [Piece]
        let overlap: Double
        var meaningful: Bool { pieces.contains { $0.rms > 0.004 } }
        var seconds: Double { pieces.reduce(0) { $0 + $1.seconds } }
    }
    private let lock = NSLock()
    private var current: [Piece] = []
    private var finished: [Chunk] = []
    private var duration = 0.0
    private var overlap = 0.0
    private var quiet = 0.0
    private var closed = false
    private let maxSeconds: Double
    private let minSeconds: Double
    private let overlapSeconds: Double

    init(maxSeconds: Double = 18, minSeconds: Double = 4, overlapSeconds: Double = 0.8) {
        self.maxSeconds = maxSeconds
        self.minSeconds = minSeconds
        self.overlapSeconds = overlapSeconds
    }

    /// Returns true when a completed chunk can be drained on the main thread.
    func append(_ source: AVAudioPCMBuffer) -> Bool {
        guard source.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else { return false }
        copy.frameLength = source.frameLength
        let src = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for i in 0..<min(src.count, dst.count) {
            if let from = src[i].mData, let to = dst[i].mData {
                memcpy(to, from, min(Int(src[i].mDataByteSize), Int(dst[i].mDataByteSize)))
            }
        }
        var meanSquare: Float = 0
        if let samples = source.floatChannelData?[0] {
            vDSP_measqv(samples, 1, &meanSquare, vDSP_Length(source.frameLength))
        }
        let piece = Piece(buffer: copy, seconds: Double(source.frameLength) / source.format.sampleRate, rms: sqrt(max(0, meanSquare)))
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return false }
        current.append(piece)
        duration += piece.seconds
        quiet = piece.rms < 0.008 ? quiet + piece.seconds : 0
        let atPause = duration >= minSeconds && quiet >= 0.65
        let atLimit = duration >= maxSeconds
        guard atPause || atLimit else { return false }
        seal(keepOverlap: atLimit && !atPause)
        return true
    }

    /// Call only after stopping/removing the audio tap.
    func finish() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        if duration > overlap + 0.0001 { seal(keepOverlap: false) }
        else { current.removeAll(); duration = 0; overlap = 0 }
    }

    func drain() -> [Chunk] {
        lock.lock(); defer { lock.unlock() }
        let ready = finished
        finished.removeAll(keepingCapacity: true)
        return ready
    }

    private func seal(keepOverlap: Bool) {
        finished.append(Chunk(pieces: current, overlap: overlap))
        var tail: [Piece] = []
        var tailDuration = 0.0
        if keepOverlap {
            for p in current.reversed() {
                tail.append(p); tailDuration += p.seconds
                if tailDuration >= overlapSeconds { break }
            }
        }
        current = Array(tail.reversed())
        duration = tailDuration
        overlap = tailDuration
        quiet = 0
    }
}

/// Join adjacent independently decoded chunks. Only hard boundaries have
/// overlapping audio; natural pauses never deduplicate repeated phrases.
enum SegmentTranscript {
    static func merge(_ earlier: String, _ next: String, overlapping: Bool) -> String {
        let left = earlier.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !left.isEmpty else { return right }
        guard !right.isEmpty else { return left }
        guard overlapping else { return left + " " + right }
        let a = left.split(whereSeparator: \.isWhitespace)
        let b = right.split(whereSeparator: \.isWhitespace)
        func normalize(_ word: Substring) -> String {
            word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        }
        let limit = min(8, a.count, b.count)
        if limit > 0 {
            for count in stride(from: limit, through: 1, by: -1) {
                let suffix = a.suffix(count).map(normalize), prefix = b.prefix(count).map(normalize)
                guard suffix == prefix, suffix.allSatisfy({ !$0.isEmpty }) else { continue }
                // Preserve the first recognition's text; remove only overlap.
                let remainder = b.dropFirst(count).joined(separator: " ")
                return remainder.isEmpty ? left : left + " " + remainder
            }
        }
        return left + " " + right
    }
}
