import AVFoundation
import Speech
import os

/// macOS 26's speech engine (SpeechAnalyzer with SpeechTranscriber). It runs on this Mac with a
/// model the system downloads and keeps up to date, and it doesn't go through macOS Dictation:
/// it works with Siri and Dictation turned off, where the older SFSpeechRecognizer fails every
/// request ("Siri and Dictation are disabled"). Dictation tries it first for each piece of a
/// recording and falls back to SFSpeechRecognizer (SpeechAttempts) when it can't be used.
enum ModernSpeech {
    private static let log = Logger(subsystem: "studio.yapper.local", category: "ModernSpeech")
    /// Languages this run found it can't handle (no model for them): asked once.
    nonisolated(unsafe) private static var unsupported: Set<String> = []   // main queue only
    /// Languages whose model is being downloaded in the background.
    nonisolated(unsafe) private static var installing: Set<String> = []    // main queue only

    /// Whether to try it for `locale` at all: macOS 26 or later, and not already found wanting.
    static func usable(locale: String) -> Bool {
        guard #available(macOS 26.0, *) else { return false }
        return SpeechTranscriber.isAvailable && !unsupported.contains(locale)
    }

    /// Transcribes one piece of a recording. `done` runs on the main queue with the text, or an
    /// error when the piece should go to the older engine instead. Returns a way to cancel.
    @discardableResult
    static func transcribe(_ buffers: [AVAudioPCMBuffer], locale: String, contextWords: [String],
                           done: @escaping (Result<String, Error>) -> Void) -> Task<Void, Never>? {
        guard #available(macOS 26.0, *) else {
            DispatchQueue.main.async { done(.failure(Unavailable.system)) }
            return nil
        }
        let input = Buffers(list: buffers)
        return Task {
            let result: Result<String, Error>
            do { result = .success(try await run(input.list, locale: locale, contextWords: contextWords)) }
            catch { result = .failure(error) }
            if case .failure(let error) = result { log.notice("Modern speech couldn't take \(locale, privacy: .public): \(String(describing: error), privacy: .public)") }
            await MainActor.run {
                if case .failure(Unavailable.language) = result { unsupported.insert(locale) }
                done(result)
            }
        }
    }

    enum Unavailable: Error { case system, language, modelDownloading }

    /// AVAudioPCMBuffer isn't Sendable; these are copies nobody else writes to (SpeechSegments).
    private struct Buffers: @unchecked Sendable { let list: [AVAudioPCMBuffer] }

    @available(macOS 26.0, *)
    private static func run(_ buffers: [AVAudioPCMBuffer], locale identifier: String, contextWords: [String]) async throws -> String {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else {
            throw Unavailable.language
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        // The first time a language is used its model may need downloading: start that in the
        // background and let the older engine take this piece, rather than keep the user waiting.
        let installed = await SpeechTranscriber.installedLocales
        if !installed.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                let key = locale.identifier
                let start = await MainActor.run { installing.insert(key).inserted }
                if start {
                    Task {
                        do { try await request.downloadAndInstall(); log.notice("Speech model for \(key, privacy: .public) installed") }
                        catch { log.notice("Speech model for \(key, privacy: .public) didn't install: \(String(describing: error), privacy: .public)") }
                        _ = await MainActor.run { installing.remove(key) }
                    }
                }
                throw Unavailable.modelDownloading
            }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Unavailable.system
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let words = Array(contextWords.filter { !$0.isEmpty }.prefix(100))
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try? await analyzer.setContext(context)
        }
        let collect = Task {
            var text = ""
            for try await result in transcriber.results where result.isFinal {
                text += String(result.text.characters)
            }
            return text
        }
        // One conversion for the whole piece, so resampling has no seams between buffers.
        guard let joined = join(buffers), let converted = convert(joined, to: format) else { throw Unavailable.system }
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        feed.yield(AnalyzerInput(buffer: converted))
        feed.finish()
        do {
            try await analyzer.start(inputSequence: stream)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            collect.cancel()
            throw error
        }
        return try await collect.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The piece's buffers as one (they share the microphone's format).
    static func join(_ buffers: [AVAudioPCMBuffer]) -> AVAudioPCMBuffer? {
        guard let first = buffers.first else { return nil }
        let total = buffers.reduce(AVAudioFrameCount(0)) { $0 + $1.frameLength }
        guard total > 0, let joined = AVAudioPCMBuffer(pcmFormat: first.format, frameCapacity: total) else { return nil }
        let bytesPerFrame = Int(first.format.streamDescription.pointee.mBytesPerFrame)
        let destination = UnsafeMutableAudioBufferListPointer(joined.mutableAudioBufferList)
        var offset = 0
        for buffer in buffers {
            guard buffer.format == first.format else { return nil }
            let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            let bytes = Int(buffer.frameLength) * bytesPerFrame
            for (channel, src) in source.enumerated() where channel < destination.count {
                guard let from = src.mData, let to = destination[channel].mData else { continue }
                (to + offset).copyMemory(from: from, byteCount: bytes)
            }
            offset += bytes
        }
        joined.frameLength = total
        return joined
    }

    /// The buffer in the engine's format (usually 16 kHz mono); unchanged when it already is.
    static func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        guard let converter = AVAudioConverter(from: buffer.format, to: format) else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if fed { outStatus.pointee = .endOfStream; return nil }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        return status == .error || output.frameLength == 0 ? nil : output
    }
}
