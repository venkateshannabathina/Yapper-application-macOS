import AVFoundation
import Speech
import os

/// The teleprompter's ears: the microphone, streamed into speech recognition with partial
/// results, so ScriptFollower hears each word as you say it. macOS 26's on-device engine
/// (SpeechAnalyzer) is used when it has the language; otherwise SFSpeechRecognizer, restarted
/// quietly every 50 seconds so long scripts never run into its time limit.
/// Callbacks arrive on the main queue.
final class PrompterListener {
    private static let log = Logger(subsystem: "studio.yapper.local", category: "Teleprompter")
    var onText: (String) -> Void = { _ in }
    var onFailure: (String) -> Void = { _ in }
    /// The microphone's loudness, 0…1, about 20 times a second.
    var onLevel: (Double) -> Void = { _ in }
    private var lastLevel: CFAbsoluteTime = 0

    private var engine: AVAudioEngine?
    private var modern: Task<Void, Never>?
    private var failures = 0
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var renew: Timer?
    private var generation = 0
    private var locale = "en-US"

    func start(locale: String) {
        stop()
        self.locale = locale
        generation += 1
        let mine = generation
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                Self.log.notice("Speech authorization: \(status.rawValue)")
                guard status == .authorized else {
                    self.onFailure("Yapper needs Speech Recognition to follow your voice. Allow it in System Settings → Privacy & Security, or switch to Steady.")
                    return
                }
                if #available(macOS 26.0, *), SpeechTranscriber.isAvailable { Self.log.notice("Listening with SpeechAnalyzer (\(self.locale, privacy: .public))"); self.startModern(mine) }
                else { Self.log.notice("Listening with SFSpeechRecognizer"); self.startClassic() }
            }
        }
    }

    func stop() {
        generation += 1
        renew?.invalidate(); renew = nil
        modern?.cancel(); modern = nil
        failures = 0
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        if let engine { engine.inputNode.removeTap(onBus: 0); engine.stop() }
        engine = nil
    }

    /// Starts the microphone and hands every buffer to `deliver` (on the audio thread).
    private func startMicrophone(_ deliver: @escaping (AVAudioPCMBuffer) -> Void) -> Bool {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onFailure("No microphone is available.")
            return false
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            deliver(buffer)
            self?.measure(buffer)
        }
        do { engine.prepare(); try engine.start() } catch {
            input.removeTap(onBus: 0)
            onFailure("The microphone couldn't start. Allow Yapper in System Settings → Privacy & Security → Microphone.")
            Self.log.error("Microphone: \(String(describing: error), privacy: .public)")
            return false
        }
        self.engine = engine
        return true
    }

    private func measure(_ buffer: AVAudioPCMBuffer) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastLevel > 0.05, let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        lastLevel = now
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        let level = Double(max(0, min(1, (20 * log10(max(rms, 1e-6)) + 55) / 45)))
        DispatchQueue.main.async { [weak self] in self?.onLevel(level) }
    }

    // MARK: macOS 26: SpeechAnalyzer with volatile (as-you-speak) results

    @available(macOS 26.0, *)
    private func startModern(_ mine: Int) {
        let identifier = locale
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        modern = Task { [weak self] in
            do {
                guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else { throw CancellationError() }
                let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
                let installed = await SpeechTranscriber.installedLocales
                if !installed.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
                    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                        Task { try? await request.downloadAndInstall() }
                    }
                    throw CancellationError()
                }
                guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw CancellationError() }
                let analyzer = SpeechAnalyzer(modules: [transcriber])
                let ok = await MainActor.run { [weak self] () -> Bool in
                    guard let self, self.generation == mine else { return false }
                    var converter: AVAudioConverter?
                    return self.startMicrophone { buffer in
                        if converter == nil || converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: target) }
                        guard let converter, let out = Self.convert(buffer, with: converter, to: target) else { return }
                        continuation.yield(AnalyzerInput(buffer: out))
                    }
                }
                guard ok else { continuation.finish(); return }
                try await analyzer.start(inputSequence: stream)
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    await MainActor.run { [weak self] in
                        guard let self, self.generation == mine else { return }
                        self.onText(text)
                    }
                }
            } catch {
                continuation.finish()
                Self.log.notice("SpeechAnalyzer stopped: \(String(describing: error), privacy: .public); using SFSpeechRecognizer")
                // No model for this language yet (it downloads in the background), or the new
                // engine can't run: the older one takes over.
                await MainActor.run { [weak self] in
                    guard let self, self.generation == mine, !Task.isCancelled else { return }
                    if let engine = self.engine { engine.inputNode.removeTap(onBus: 0); engine.stop(); self.engine = nil }
                    self.startClassic()
                }
            }
        }
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if fed { outStatus.pointee = .noDataNow; return nil }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        return status == .error || output.frameLength == 0 ? nil : output
    }

    // MARK: SFSpeechRecognizer, partial results

    private func startClassic() {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            onFailure("Speech recognition isn't available for this language. Turn on Dictation in System Settings → Keyboard, or switch to Steady.")
            return
        }
        self.recognizer = recognizer
        if engine == nil {
            guard startMicrophone({ [weak self] buffer in self?.request?.append(buffer) }) else { return }
        }
        beginRequest()
        renew = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in self?.beginRequest() }
    }

    private func beginRequest() {
        guard let recognizer else { return }
        task?.finish(); request?.endAudio()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        let mine = generation
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                if let result { self.failures = 0; self.onText(result.bestTranscription.formattedString) }
                if let result, result.isFinal, self.request === request { self.beginRequest() }
                else if error != nil, self.request === request {
                    self.failures += 1
                    if self.failures > 6 {
                        self.stop()
                        self.onFailure("Speech recognition keeps failing. Turn on Siri or Dictation in System Settings, or switch to Steady.")
                        return
                    }
                    // A pause long enough to end the request: start a fresh one.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        guard let self, self.generation == mine, self.request === request else { return }
                        self.beginRequest()
                    }
                }
            }
        }
    }
}
