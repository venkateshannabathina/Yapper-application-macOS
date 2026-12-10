import AVFoundation
import CoreAudio
import os
import Speech
import SwiftUI

// The onboarding's real mic test and practice dictation: level meter and Apple Speech.

extension OB {
    /// The mic test, for real: the chosen microphone's level drives the meter, and Apple Speech writes
    /// down what it hears. It runs only while the mic card is showing.
    final class MicListener: ObservableObject {
        enum State: Equatable {
            case idle
            case listening
            /// Mic or Speech Recognition is off for this app; the clip says where to turn it on.
            case blocked(String)
            case failed
        }

        @Published private(set) var state: State = .idle
        /// The last dozen moments of loudness, 0…1, newest last: one per bar in the meter.
        @Published private(set) var levels = [Double](repeating: 0, count: 12)
        /// The words as Apple Speech hears them.
        @Published private(set) var heard = ""
        static let log = Logger(subsystem: "studio.yapper.local", category: "Onboarding")

        private var engine: AVAudioEngine?
        private var recognizer: SFSpeechRecognizer?
        /// Shared with the audio thread, so only touched under `lock`.
        private var request: SFSpeechAudioBufferRecognitionRequest? {
            get { lock.lock(); defer { lock.unlock() }; return _request }
            set { lock.lock(); _request = newValue; lock.unlock() }
        }
        private var _request: SFSpeechAudioBufferRecognitionRequest?
        private let lock = NSLock()
        private var task: SFSpeechRecognitionTask?
        private var generation = 0
        private var onDevice = true
        private var keepsWholePhrase = false
        /// Earlier phrases of this take, when a recognition task ended mid-hold.
        private var committed = ""
        /// Set while letting go: the last words are still arriving.
        private var finishing: ((String) -> Void)?
        // Loudness, gathered on the audio thread, handed to the meter about 12 times a second.
        private let meterLock = NSLock()
        private var peak: Float = 0
        private var buffersSincePush = 0

        // MARK: Start and stop

        /// - Parameter wholePhrase: keep everything said since start (hold-to-talk), rather than only
        ///   the latest phrase (the mic test shows what it hears right now).
        func start(deviceUID: String?, locale: String, wholePhrase: Bool = false) {
            stop()
            generation += 1
            let g = generation
            heard = ""
            committed = ""
            keepsWholePhrase = wholePhrase
            Self.askForAccess { [weak self] problem in
                guard let self, self.generation == g else { return }
                if let problem {
                    self.state = .blocked(problem)
                } else {
                    self.run(deviceUID: deviceUID, locale: locale)
                }
            }
        }

        /// Let go: stop listening, wait for the last words (up to 1.5 s), then hand over everything heard.
        func finish(_ done: @escaping (String) -> Void) {
            guard engine != nil else { let text = heard; stop(); done(text); return }
            if let engine {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
            engine = nil
            finishing = done
            request?.endAudio()
            let g = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                if self?.generation == g { self?.complete() }
            }
        }

        private func complete() {
            guard let done = finishing else { return }
            finishing = nil
            let text = heard.trimmingCharacters(in: .whitespaces)
            stop()
            done(text)
        }

        func stop() {
            finishing = nil
            generation += 1
            task?.cancel()
            task = nil
            request?.endAudio()
            request = nil
            if let engine {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
            engine = nil
            levels = [Double](repeating: 0, count: 12)
            if case .listening = state { state = .idle }
        }

        private func run(deviceUID: String?, locale: String) {
            let engine = AVAudioEngine()
            let input = engine.inputNode
            // The chosen microphone, not just the Mac's default.
            if let uid = deviceUID, var device = Self.audioDevice(uid: uid), let unit = input.audioUnit {
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                     &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { state = .failed; return }

            // Yapper's dictation language (Settings → Voice), as Dictation.swift uses it.
            recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            onDevice = true
            startRecognition()

            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                self?.take(buffer)
            }
            engine.prepare()
            do {
                try engine.start()
                self.engine = engine
                state = .listening
            } catch {
                input.removeTap(onBus: 0)
                state = .failed
            }
        }

        /// A recognition task ends after a pause or about a minute; start the next one so the card keeps listening.
        /// After an error it waits a moment first, so a recognizer that can't start never spins.
        private func startRecognition() {
            let g = generation
            guard let recognizer, recognizer.isAvailable else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    if self?.generation == g { self?.startRecognition() }
                }
                return
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            request.addsPunctuation = true
            request.requiresOnDeviceRecognition = onDevice && recognizer.supportsOnDeviceRecognition
            self.request = request
            let began = Date()
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self, self.generation == g, self.request === request else { return }
                    if let text = result?.bestTranscription.formattedString, !text.isEmpty {
                        self.heard = self.keepsWholePhrase ? [self.committed, text].filter { !$0.isEmpty }.joined(separator: " ") : text
                    }
                    if self.finishing != nil && (error != nil || result?.isFinal == true) {
                        self.complete()
                        return
                    }
                    if result?.isFinal == true { self.committed = self.heard }
                    if let error {
                        MicListener.log.notice("Onboarding speech stopped: \(error.localizedDescription, privacy: .public)")
                        // Failing straight away on this Mac usually means no on-device model: use Apple's server.
                        if request.requiresOnDeviceRecognition && Date().timeIntervalSince(began) < 1.5 { self.onDevice = false }
                        request.endAudio()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                            if self?.generation == g { self?.startRecognition() }
                        }
                    } else if result?.isFinal == true {
                        request.endAudio()
                        self.startRecognition()
                    }
                }
            }
        }

        // MARK: Audio thread

        private func take(_ buffer: AVAudioPCMBuffer) {
            request?.append(buffer)
            guard let samples = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += samples[i] * samples[i] }
            let rms = n > 0 ? (sum / Float(n)).squareRoot() : 0
            meterLock.lock()
            peak = max(peak, rms)
            buffersSincePush += 1
            let push = buffersSincePush >= 4
            let value = peak
            if push { peak = 0; buffersSincePush = 0 }
            meterLock.unlock()
            guard push else { return }
            // -55 dB is a quiet room, -12 dB is talking close to the mic.
            let db = 20 * log10(max(Double(value), 1e-6))
            let level = min(max((db + 55) / 43, 0), 1)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.engine != nil else { return }
                self.levels = Array(self.levels.dropFirst()) + [level]
            }
        }

        // MARK: Access

        /// Asks for the microphone, then Speech Recognition. Calls back on the main queue with nil
        /// when both are on, or a short reason when one is off.
        static func askForAccess(_ done: @escaping (String?) -> Void) {
            func speech() {
                switch SFSpeechRecognizer.authorizationStatus() {
                case .authorized: DispatchQueue.main.async { done(nil) }
                case .notDetermined:
                    SFSpeechRecognizer.requestAuthorization { status in
                        DispatchQueue.main.async { done(status == .authorized ? nil : "Speech Recognition is off") }
                    }
                default: DispatchQueue.main.async { done("Speech Recognition is off") }
                }
            }
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: speech()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    if granted { speech() } else { DispatchQueue.main.async { done("Microphone is off") } }
                }
            default: DispatchQueue.main.async { done("Microphone is off") }
            }
        }

        /// The Core Audio device for a microphone's unique ID (AVCaptureDevice.uniqueID is the device UID).
        private static func audioDevice(uid: String) -> AudioDeviceID? {
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var cfUID = uid as CFString
            var device = AudioDeviceID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            let status = withUnsafeMutablePointer(to: &cfUID) { uidPointer in
                AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                           UInt32(MemoryLayout<CFString>.size), uidPointer, &size, &device)
            }
            return status == noErr && device != kAudioObjectUnknown ? device : nil
        }
    }
}
