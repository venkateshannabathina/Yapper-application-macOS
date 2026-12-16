import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import Speech
import os

/// What a dictation is doing, as Dictation reports it to the window and the teleprompter.
enum SpeechStatus {
    case idle, requesting, recording, processing, error
    /// The microphone is claimed: from the access check until the text is ready.
    var isBusy: Bool { self == .requesting || self == .recording || self == .processing }
}

/// All control methods and callbacks run on the application main queue.
/// The audio tap hands owned buffers to a continuous capture queue and a
/// reduced scalar level to the bar. Speech tasks can end independently.
/// Audio never goes to disk here.
final class Dictation: NSObject {
    var localeIdentifier = "en-US"
    var microphoneUID = ""
    var contextWords: [String] = []
    var showBar = true {
        didSet { recordingBar.setEnabled(showBar) }
    }
    private let onState: (SpeechStatus, String) -> Void
    /// Text, delivery id, and the mode it was dictated in (see DictationMode).
    private let onFinal: (String, UUID, DictationMode) -> Void
    /// Live turned on or off (Host mirrors it in the menu bar and Settings).
    var onLive: (Bool) -> Void = { _ in }
    /// Live on or off, or why it couldn't turn on: Host shows it on the pill (`notify`).
    var onLiveNotice: (LiveNotice) -> Void = { _ in }
    // Live's settings (Settings → Modes), set by Host.
    /// Press Return after Live pastes.
    var liveSends = true
    /// Press ⌘ Return instead of Return.
    var liveCommandReturn = false
    /// The start and stop ticks (Settings → Start and stop sounds), in every mode.
    var chimes = true
    private let cues = CuePlayer()
    /// Hands-free stops itself after this much quiet once you've spoken (0: never).
    var handsFreeSilence: TimeInterval = 0
    /// Settings → Voice → Also record this Mac's audio.
    var recordSystemAudio = false
    /// Live is on: earbud taps and the wired earphone button dictate. Off at every launch.
    private(set) var liveOn = false
    /// False while setup or the shortcut editor fills the window: Live's buttons are released.
    private var liveAllowed = false
    private var earbudTaps = true
    /// Settings is learning which command the earbuds send (`learnEarbudGesture`).
    private var learningEarbuds = false
    private var earphoneWatch: Timer?
    private var earphonesMissing = 0
    private var doublePress = DoublePress()
    /// Fn: hold to talk, double-tap for Hands-free (see HoldTaps).
    private var holdTaps = HoldTaps()
    /// The earphones Live turned on with, to name them if they disconnect.
    private var liveDevice: AudioOutput?
    private enum Phase { case idle, requesting, recording, processing, delivering }
    private enum Trigger { case button, hold, handsFree, headset, bluetoothEarbuds }
    private var trigger = Trigger.button
    /// Fixed for the whole recording, because the trigger is.
    private var mode: DictationMode {
        switch trigger {
        case .hold: .dictate
        case .button, .handsFree: .handsFree
        case .headset, .bluetoothEarbuds: .live
        }
    }
    private var phase = Phase.idle {
        didSet { if phase != oldValue { phaseSince = ProcessInfo.processInfo.systemUptime; armWatchdog() } }
    }
    /// When the current phase began, so a dictation that never finishes can't block the keys.
    private var phaseSince = ProcessInfo.processInfo.systemUptime
    private var watchdog: DispatchWorkItem?
    /// How long each phase may last before Yapper gives up on it and gets ready again. Recording
    /// has no limit (Hands-free and Live can run long); the waits after it do.
    private static func limit(_ phase: Phase) -> TimeInterval? {
        switch phase {
        case .idle, .recording: nil
        case .requesting: 12
        case .processing: 60
        case .delivering: 25
        }
    }
    private var generation = UUID()
    private var localMicrophone: LocalMicrophoneCapture?
    /// This Mac's own audio, mixed into the recording when Settings → Voice asks for it.
    private var systemAudio: AnyObject?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var finalDeadline: DispatchWorkItem?
    private var capture: SpeechSegments?
    private var pendingChunks: [SpeechSegments.Chunk] = []
    private var activeChunk: SpeechSegments.Chunk?
    private var chunkID: UUID?
    private var chunkAttempt = 0
    private var currentPartial = ""
    private var retryPartial = ""
    private var assembled = ""
    private var failedChunks = 0
    /// On this Mac or Apple's server, per try (see SpeechAttempts). Kept across recordings.
    private var attempts = SpeechAttempts()
    /// Whether the current try of `activeChunk` runs on this Mac, and whether its first try did.
    private var chunkOnDevice = false
    private var firstTryOnDevice = false
    /// Whether the first try's failure says something about the Mac's model (not "no speech").
    private var firstTryCounts = false
    /// The first real failure among the current piece's tries: a later "no speech" doesn't hide it.
    private var chunkFailure: String?
    /// Whether macOS 26's engine (ModernSpeech) already had its go at `activeChunk`.
    private var chunkModernTried = false
    private var modernTask: Task<Void, Never>?
    /// The recognizer's last failure in this recording: shown if no text came out of it.
    private var speechError: String?
    private var deliveryWarning = ""
    private var submitOnDelivery = false
    private let log=Logger(subsystem:"studio.yapper.local",category:"DictationAudio")
    private var target: TextDelivery.Target?
    private var deliveryID: UUID?
    private var recoveryText = ""
    private var lastTranscript = ""
    private var recoveryPanel: NSPanel?
    private let meter=AudioLevelMeter()
    private lazy var recordingBar=RecordingBar(meter:meter,primary:{[weak self] in self?.toggleHandsFree()},stop:{[weak self] in self?.stop()},
                                               cancel:{[weak self] in self?.cancel()},live:{[weak self] in self?.toggleLive()},
                                               teleprompter:{ MainActor.assumeIsolated { TeleprompterModel.shared.toggle() } })
    /// Where the pill is on screen, if it's showing.
    var pillRect: NSRect? { recordingBar.pillScreenRect }
    /// The pill's teleprompter button is lit while the prompter is open.
    func setTeleprompter(_ on: Bool) { recordingBar.setTeleprompter(on) }
    /// Ends an earbud-mic recording when the user stops talking (see `watchForSilence`).
    private var silenceWatch: Timer?
    private lazy var bluetoothEarbuds:BluetoothEarbuds={
        let monitor=BluetoothEarbuds()
        monitor.onToggle={ [weak self] in self?.toggleBluetoothEarbuds() }
        monitor.onDisconnect={ [weak self] in
            // The tap can no longer stop it: keep what was said instead of discarding it.
            guard let self, self.trigger == .bluetoothEarbuds else{return}
            if self.phase == .recording {self.stop()} else if self.phase == .requesting {self.cancel()}
        }
        return monitor
    }()
    private lazy var shortcuts:GlobalShortcutRouter={
        let router=GlobalShortcutRouter()
        router.onHoldDown={ [weak self] in self?.holdDown() ?? false }
        router.onHoldUp={ [weak self] in self?.holdUp() }
        router.onHeadsetPress={ [weak self] in self?.toggleWiredButton() }
        router.onToggle={ [weak self] in self?.handsFreeShortcut() }
        router.onCancel={ [weak self] in self?.cancel() }
        router.onRecover={ [weak self] in self?.pasteLastTranscript() }
        router.onChord={ [weak self] in self?.holdTaps.chorded() }
        router.onLiveDoublePress={ [weak self] in self?.toggleLive() }
        return router
    }()

    init(onState: @escaping (SpeechStatus, String) -> Void, onFinal: @escaping (String, UUID, DictationMode) -> Void) {
        self.onState=onState;self.onFinal=onFinal
    }

    deinit { finalDeadline?.cancel();stopAudio();task?.cancel() }

    func start() { begin(.button) }
    func installShortcuts(_ config:ShortcutConfiguration,allowPartial:Bool=false)->String? {
        let status=shortcuts.configure(config,allowPartial:allowPartial)
        GlobeKey.apply(fnInUse:(config.hold+config.handsFree).contains{$0.isFn})
        if status==nil || allowPartial {
            recordingBar.setShortcutLabel((config.hold.first ?? config.handsFree.first)?.display ?? "")
        }
        return status
    }
    func suspendShortcuts(){shortcuts.suspend()}
    func refreshShortcutPermissions(){shortcuts.refreshPermissions()}
    /// `allowed`: the main window is showing (not setup or the shortcut editor).
    /// `earbudTaps`: Settings → Modes → Double-tap earbuds.
    func setLiveInputs(allowed:Bool,earbudTaps:Bool){
        liveAllowed=allowed;self.earbudTaps=earbudTaps
        applyLiveInputs()
    }
    /// The earbud gesture and the wired earphone button belong to Yapper only while Live is on
    /// (or for a moment while Settings learns the gesture); otherwise they keep controlling music.
    private func applyLiveInputs(){
        bluetoothEarbuds.setEnabled(learningEarbuds || (liveAllowed && liveOn && earbudTaps))
        shortcuts.setHeadsetEnabled(liveAllowed && liveOn)
    }
    func setEarbudGesture(_ gesture:BluetoothEarbuds.Gesture){bluetoothEarbuds.gesture=gesture}
    /// Settings' Learn button: the next command the earphones send becomes Live's gesture. The
    /// earbuds are listened to just for this, even while Live is off; nothing is dictated.
    func learnEarbudGesture(_ done:@escaping (BluetoothEarbuds.Gesture?)->Void){
        guard phase == .idle else{done(nil);return}
        learningEarbuds=true
        applyLiveInputs()
        bluetoothEarbuds.learn{ [weak self] gesture in
            self?.learningEarbuds=false
            self?.applyLiveInputs()
            done(gesture)
        }
    }
    func cancelEarbudLearning(){bluetoothEarbuds.cancelLearning()}

    private func toggleBluetoothEarbuds(){
        guard liveOn else{return}
        if phase == .idle {begin(.bluetoothEarbuds)}
        else if trigger == .bluetoothEarbuds {stop()}
    }

    /// The wired earphone button: press to start, press again to stop (some remotes only send a
    /// short click, so it is not held).
    private func toggleWiredButton(){
        guard liveOn else{return}
        if phase == .idle {begin(.headset)}
        else if trigger == .headset {stop()}
    }

    /// The hold shortcut (Fn) went down. Held, it dictates; double-tapped, it starts Hands-free;
    /// pressed during Hands-free, it stops it. True when this press is a hold (its release stops it).
    private func holdDown() -> Bool {
        recoverIfStuck()
        let busy = phase == .requesting || phase == .recording
        if busy && (trigger == .handsFree || trigger == .button) { stop(); return false }
        guard phase == .idle else {
            // Still transcribing or pasting the last dictation: say so rather than ignore the key.
            if phase == .processing || phase == .delivering { recordingBar.flash("Still finishing the last one", restoring: true) }
            log.notice("Shortcut pressed while \(String(describing: self.phase), privacy: .public) for \(Int(ProcessInfo.processInfo.systemUptime - self.phaseSince))s")
            return false
        }
        if holdTaps.pressed(at: ProcessInfo.processInfo.systemUptime) { begin(.handsFree); return false }
        begin(.hold)
        return true
    }
    private func holdUp() {
        guard trigger == .hold else { return }
        let live = phase == .requesting || phase == .recording
        switch holdTaps.released(at: ProcessInfo.processInfo.systemUptime) {
        // A tap is the first half of a double tap (or a slip); Fn with another key is a keyboard
        // shortcut. Either way its blip is dropped rather than pasting nothing.
        case .tap where live, .chord where live: discard()
        default: stop()
        }
    }

    /// The pill's body, and one press of the hands-free shortcut.
    func toggleHandsFree() {
        if phase == .idle { begin(.handsFree) }
        else if trigger == .handsFree { stop() }
    }

    /// The hands-free shortcut: one press starts or stops Hands-free; two quick presses turn Live
    /// on or off.
    private func handsFreeShortcut() {
        let liveRecording = mode == .live && (phase == .requesting || phase == .recording)
        if doublePress.press(at: ProcessInfo.processInfo.systemUptime, canBegin: phase == .idle || liveRecording) {
            // The first press started Hands-free a moment ago (nothing said yet), or a Live
            // recording is under way. Either way it is dropped, never pasted or sent.
            if phase == .requesting || phase == .recording { discard() }
            toggleLive()
            return
        }
        toggleHandsFree()
    }

    // MARK: Live

    func toggleLive() {
        if liveOn { setLive(false, notice: .off) } else { turnLiveOn() }
    }
    /// The X on the "Live dictate on" notice.
    func turnLiveOff() { if liveOn { setLive(false, notice: .off) } }

    /// Turns Live on if the sound plays through earphones; otherwise says why it can't.
    func turnLiveOn() {
        guard liveAllowed, !liveOn else { return }
        guard let earphones = Earphones.current() else {
            chime("Basso")
            onLiveNotice(Earphones.connected().first.map { .needsOutput($0, current: AudioOutputs.defaultOutput()) } ?? .needsEarphones)
            return
        }
        log.notice("Live on with \(earphones.name, privacy: .public)")
        liveDevice = earphones
        setLive(true, notice: .on(earphones, earbudTaps: earbudTaps))
    }

    private func setLive(_ on: Bool, notice: LiveNotice) {
        guard on != liveOn else { return }
        // Turning Live off mid-sentence drops that recording rather than sending half of it.
        if !on && mode == .live && (phase == .requesting || phase == .recording) { discard() }
        liveOn = on
        if !on { log.notice("Live off") }
        applyLiveInputs()
        watchEarphones()
        chime(on ? "Glass" : "Bottle")
        // The pill turns red and blinks first; the notice opens once it has.
        recordingBar.setLive(on)
        onLiveNotice(notice)
        onLive(on)
    }

    /// While Live is on, checks every second that earphones are still connected.
    private func watchEarphones() {
        earphoneWatch?.invalidate(); earphoneWatch = nil; earphonesMissing = 0
        guard liveOn else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if Earphones.anyConnected() { self.earphonesMissing = 0; return }
            self.earphonesMissing += 1
            // Two checks in a row, so a momentary route change doesn't end Live.
            if self.earphonesMissing >= 2 { self.earphonesGone() }
        }
        RunLoop.main.add(timer, forMode: .common)
        earphoneWatch = timer
    }

    /// Earphones out: a Live recording keeps what was said so far, and Live turns off.
    private func earphonesGone() {
        if mode == .live && phase == .recording {
            deliveryWarning = "Earphones disconnected, so recording stopped there."
            stop()
        } else if mode == .live && phase == .requesting { cancel() }
        setLive(false, notice: .offDisconnected(liveDevice))
    }

    /// macOS's own alert sounds, played to the sound output (your earphones while Live is on).
    private func chime(_ name: String) { NSSound(named: NSSound.Name(name))?.play() }

    private func begin(_ source: Trigger) {
        guard phase == .idle else { return }
        recoveryPanel?.orderOut(nil)
        recoveryText = ""
        deliveryWarning = ""
        submitOnDelivery = false
        recordingBar.suppress(false)
        trigger = source
        let id = UUID()
        generation = id
        phase = .requesting
        target = TextDelivery.capture()
        reserveEscape()
        // Your cue that Yapper is listening, even when you're not looking at the screen.
        if chimes { cues.play(.start) }
        recordingBar.show(.starting(handsFree: source != .hold))
        onState(.requesting, "Checking microphone and speech access…")
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: checkMicrophone(id)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    guard let self, self.generation == id else { return }
                    if status == .authorized { self.checkMicrophone(id) }
                    else { self.fail("Allow Speech Recognition in System Settings, then try again.", pill: "Allow speech access") }
                }
            }
        default: fail("Allow Speech Recognition in System Settings, then try again.", pill: "Allow speech access")
        }
    }

    private func checkMicrophone(_ id: UUID) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: beginRecording(id)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] permitted in
                DispatchQueue.main.async {
                    guard let self, self.generation == id else { return }
                    if permitted { self.beginRecording(id) }
                    else { self.fail("Allow Microphone in System Settings, then try again.", pill: "Allow mic access") }
                }
            }
        default: fail("Allow Microphone in System Settings, then try again.", pill: "Allow mic access")
        }
    }

    private func beginRecording(_ id: UUID) {
        let service = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
        guard service?.isAvailable == true || ModernSpeech.usable(locale: localeIdentifier) else {
            fail("Speech recognition is unavailable. Check the language and network, then try again.", pill: "Speech unavailable")
            return
        }
        let segments = SpeechSegments()
        recognizer = service
        capture = segments
        meter.reset()
        let levelMeter=meter
        // Also this Mac's audio (the other side of a call): mixed into the mic's buffers.
        var mixer: SystemAudioMixer?
        if recordSystemAudio, #available(macOS 14.2, *) {
            let mix = SystemAudioMixer()
            let tap = SystemAudioTap { samples, rate in mix.push(samples, rate: rate) }
            if tap.start() { mixer = mix; systemAudio = tap }
            else { log.notice("Recording without this Mac's audio: System Audio Recording not allowed") }
        }
        let receive:(AVAudioPCMBuffer)->Void={ [weak self] buffer in
            mixer?.mix(into: buffer)
            levelMeter.ingest(buffer)
            if segments.append(buffer) {
                DispatchQueue.main.async {
                    guard let self, self.generation == id else { return }
                    self.drainChunks()
                }
            }
        }
        // Every trigger records from `chosen` (Auto prefers connected earphones), opened directly:
        // AVAudioEngine reports a Bluetooth mic as selected but delivers no audio from it.
        // The earbud mic puts the earbuds in call mode, where a second double-tap goes to Siri,
        // so an earbud-tap recording on the earbud mic ends itself when the user stops talking.
        let chosen = Microphones.resolve(microphoneUID)
        let tapOnLocalMic = trigger == .bluetoothEarbuds && chosen?.isBluetooth != true
        guard let device = tapOnLocalMic ? Microphones.bluetoothGestureInput(preferredUID: microphoneUID) : chosen,
              let microphone = LocalMicrophoneCapture(uid: device.uid, receive: receive) else {
            fail("The selected microphone is unavailable. Choose another microphone in Settings.", pill: "Mic unavailable")
            return
        }
        // Mic gone mid-sentence (earbuds back in the case, a USB mic unplugged): transcribe what
        // was heard so far. The next recording resolves the mic afresh, so Auto picks what's there.
        microphone.onLost = { [weak self] in
            guard let self, self.generation == id, self.phase == .recording else { return }
            self.log.info("Microphone disconnected during dictation")
            self.deliveryWarning = "\(device.name) disconnected, so recording stopped there."
            self.stop()
        }
        localMicrophone = microphone
        log.notice("Dictation recording from \(device.name, privacy: .public)")
        guard microphone.start() else {
            fail("The microphone could not start. Check the input device and try again.", pill: "Mic didn't start")
            return
        }
        phase = .recording
        showHUD("Listening")
        onState(.recording, "Listening…")
        // Live on the earbuds' own mic ends itself after 2 s of quiet: with that mic on, a second
        // double-tap would go to Siri. Hands-free can stop itself too, if set in Settings.
        if mode == .live && device.isBluetooth { watchForSilence(id, quiet: 2, giveUp: 10) }
        else if mode == .handsFree && handsFreeSilence > 0 { watchForSilence(id, quiet: handsFreeSilence, giveUp: nil) }
    }

    /// Stops after `quiet` seconds without speech, once speech was heard. With `giveUp`, cancels
    /// if nothing is said by then; without it, a recording where no speech was heard keeps going.
    private func watchForSilence(_ id: UUID, quiet: TimeInterval, giveUp: TimeInterval?) {
        let began = ProcessInfo.processInfo.systemUptime
        var lastVoice: TimeInterval?
        silenceWatch?.invalidate()
        silenceWatch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self, self.generation == id, self.phase == .recording else { timer.invalidate(); return }
            let now = ProcessInfo.processInfo.systemUptime
            if self.meter.sample() > 0.35 { lastVoice = now }   // about -40 dB: speech, not room noise
            if let heard = lastVoice, now - heard > quiet { timer.invalidate(); self.stop() }
            else if lastVoice == nil, let giveUp, now - began > giveUp { timer.invalidate(); self.cancel() }
        }
    }

    private func drainChunks() {
        guard phase == .recording || phase == .processing else { return }
        if let capture { pendingChunks.append(contentsOf: capture.drain()) }
        processNextChunk()
    }

    private func processNextChunk() {
        guard phase == .recording || phase == .processing, activeChunk == nil else { return }
        // Silence never reaches the recognizer: on a quiet room it invents a word ("No").
        while let next = pendingChunks.first, !next.meaningful { pendingChunks.removeFirst() }
        guard !pendingChunks.isEmpty else {
            if phase == .processing { deliverAssembled() }
            return
        }
        activeChunk = pendingChunks.removeFirst()
        chunkAttempt = 0
        firstTryOnDevice = false
        firstTryCounts = false
        chunkFailure = nil
        chunkModernTried = false
        currentPartial = ""
        retryPartial = ""
        recognizeChunk()
    }

    private func recognizeChunk() {
        guard let chunk = activeChunk else { return }
        // macOS 26's engine first: it doesn't depend on macOS Dictation being on. Anything it
        // can't do goes to SFSpeechRecognizer below, as before.
        if !chunkModernTried, ModernSpeech.usable(locale: localeIdentifier) {
            chunkModernTried = true
            recognizeModern(chunk)
            return
        }
        guard let service = recognizer else {
            completeChunk(error: NSError(domain: "Yapper.Speech", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Speech recognition is unavailable"]))
            return
        }
        let id = generation, token = UUID()
        chunkID = token
        currentPartial = ""
        let stream = SFSpeechAudioBufferRecognitionRequest()
        stream.shouldReportPartialResults = true
        // On this Mac first where it has a model; the retry uses Apple's server, and a last try
        // comes back to this Mac if the server failed too (SpeechAttempts).
        chunkOnDevice = attempts.onDevice(locale: service.locale.identifier,
                                          supported: service.supportsOnDeviceRecognition, attempt: chunkAttempt)
        stream.requiresOnDeviceRecognition = chunkOnDevice
        stream.contextualStrings = Array((Agent.allCases.map(\.name) + contextWords.filter { !$0.isEmpty }).prefix(100))
        stream.taskHint = .dictation
        if #available(macOS 13.0, *) { stream.addsPunctuation = true }
        request = stream
        task = service.recognitionTask(with: stream) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == id, self.chunkID == token else { return }
                if let text = result?.bestTranscription.formattedString, !text.isEmpty {
                    self.currentPartial = text
                    if self.phase == .recording {
                        let joined = SegmentTranscript.merge(self.assembled, text, overlapping: chunk.overlap > 0)
                        self.onState(.recording, joined)
                    }
                }
                if result?.isFinal == true {
                    self.completeChunk(error: nil)
                } else if let error {
                    self.completeChunk(error: error)
                }
            }
        }
        // Existing PCM can be fed as fast as Speech accepts it. The next
        // microphone chunk continues recording even while this task decodes.
        for piece in chunk.pieces { stream.append(piece.buffer) }
        stream.endAudio()
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id, self.chunkID == token else { return }
            self.completeChunk(error: NSError(domain: "Yapper.Speech", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "A speech segment timed out"]))
        }
        finalDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 35, execute: deadline)
    }

    private func recognizeModern(_ chunk: SpeechSegments.Chunk) {
        let id = generation, token = UUID()
        chunkID = token
        currentPartial = ""
        let fallBack = { [weak self] in
            guard let self, self.generation == id, self.chunkID == token else { return }
            self.modernTask?.cancel(); self.modernTask = nil
            self.finalDeadline?.cancel(); self.finalDeadline = nil
            self.chunkID = nil
            self.recognizeChunk()   // the older engine
        }
        modernTask = ModernSpeech.transcribe(chunk.pieces.map(\.buffer), locale: localeIdentifier,
                                             contextWords: Agent.allCases.map(\.name) + contextWords) { [weak self] result in
            guard let self, self.generation == id, self.chunkID == token else { return }
            switch result {
            case .success(let text) where !text.isEmpty:
                self.modernTask = nil
                self.currentPartial = text
                self.completeChunk(error: nil)
            default:
                fallBack()
            }
        }
        // Same limit as the older engine; past it, that engine gets the piece instead.
        let deadline = DispatchWorkItem { fallBack() }
        finalDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 35, execute: deadline)
    }

    private func completeChunk(error: Error?) {
        guard let chunk = activeChunk else { return }
        // Invalidate this callback before cancelling or starting the next task.
        chunkID = nil
        finalDeadline?.cancel(); finalDeadline = nil
        task?.cancel(); task = nil; request = nil
        modernTask?.cancel(); modernTask = nil
        let partial = currentPartial.trimmingCharacters(in: .whitespacesAndNewlines)
        let failure = error.map { $0 as NSError }
        if let failure {
            let place = chunkOnDevice ? "on this Mac" : "on Apple's server"
            log.notice("Speech try \(self.chunkAttempt + 1) failed \(place, privacy: .public): \(failure.domain, privacy: .public) \(failure.code) \(failure.localizedDescription, privacy: .public)")
        }
        let noSpeech = failure.map { SpeechAttempts.isNoSpeech(domain: $0.domain, code: $0.code) } ?? false
        let dictationOff = failure.map { SpeechAttempts.isDictationOff(domain: $0.domain, code: $0.code) } ?? false
        if let failure, !noSpeech, chunkFailure == nil {
            chunkFailure = dictationOff ? SpeechAttempts.dictationOff : failure.localizedDescription
        }
        if chunk.meaningful, !dictationOff,
           SpeechAttempts.shouldRetry(attempt: chunkAttempt, failed: error != nil, empty: partial.isEmpty,
                                      firstTryOnDevice: chunkAttempt == 0 ? chunkOnDevice : firstTryOnDevice) {
            if partial.count > retryPartial.count { retryPartial = partial }
            if chunkAttempt == 0 {
                firstTryOnDevice = chunkOnDevice
                firstTryCounts = error != nil && !noSpeech
            }
            chunkAttempt += 1
            recognizeChunk()
            return
        }
        let locale = recognizer?.locale.identifier ?? localeIdentifier
        if chunkAttempt == 1, !chunkOnDevice, error == nil, !partial.isEmpty,
           attempts.retryRecognized(locale: locale, firstTryOnDevice: firstTryOnDevice, counts: firstTryCounts) {
            log.notice("On-device speech failed for \(locale, privacy: .public) and Apple's server worked: using the server for it until Yapper quits")
        }
        let text = partial.isEmpty || (error != nil && retryPartial.count > partial.count) ? retryPartial : partial
        if !text.isEmpty {
            assembled = SegmentTranscript.merge(assembled, text, overlapping: chunk.overlap > 0)
        }
        if chunk.meaningful && (error != nil || text.isEmpty) { failedChunks += 1 }
        if chunk.meaningful, text.isEmpty, let chunkFailure { speechError = chunkFailure }
        activeChunk = nil
        currentPartial = ""; retryPartial = ""
        if phase == .recording && !assembled.isEmpty { onState(.recording, assembled) }
        processNextChunk()
    }

    private func deliverAssembled() {
        guard phase == .processing else { return }
        let text = assembled
        let id = generation
        let missing = failedChunks
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if capture?.heardSpeech == true {
                let message = SpeechAttempts.emptyResult(error: speechError)
                fail(message.detail, pill: message.pill)
            } else { endUnheard() }
            return
        }
        resetSession()
        // Only Live sends by itself; Hold to talk and Hands-free leave the text for you to check.
        submitOnDelivery = mode == .live && liveSends
        log.notice("Transcript completed; unavailable chunks: \(missing), auto-submit: \(self.submitOnDelivery)")
        if missing > 0 {
            deliveryWarning = "Some audio could not be recognized. The available transcript was saved."
        }
        phase = .delivering
        deliveryID = id
        showHUD("Processing")
        onFinal(text, id, mode)
    }

    func stop() {
        if phase == .requesting { cancel(); return }
        guard phase == .recording else { return }
        silenceWatch?.invalidate(); silenceWatch = nil
        if chimes { cues.play(.stop) }
        phase = .processing
        target = TextDelivery.atRelease(target)
        stopAudio()
        capture?.finish()
        showHUD("Processing")
        onState(.processing, "Processing…")
        drainChunks()
    }

    func cancel() {
        guard phase != .idle && phase != .delivering else { return }
        resetSession()
        target = nil
        recordingBar.show(.resting)
        onState(.idle, "Cancelled.")
    }

    /// Drops the recording without a "Cancelled." notice: it was only the first of two presses,
    /// or Live was turned off mid-sentence.
    private func discard() {
        guard phase != .idle && phase != .delivering else { return }
        resetSession()
        target = nil
        recordingBar.show(.resting)
        onState(.idle, "")
    }

    private func stopAudio() {
        if let localMicrophone {localMicrophone.stop();self.localMicrophone=nil}
        if #available(macOS 14.2, *), let tap = systemAudio as? SystemAudioTap { tap.stop() }
        systemAudio = nil
    }

    private func resetSession() {
        generation = UUID()
        silenceWatch?.invalidate(); silenceWatch = nil
        finalDeadline?.cancel()
        finalDeadline = nil
        stopAudio()
        if phase == .recording { request?.endAudio() }
        task?.cancel()
        modernTask?.cancel(); modernTask = nil
        request = nil
        task = nil
        recognizer = nil
        capture = nil
        pendingChunks.removeAll()
        activeChunk = nil
        chunkID = nil
        assembled = ""
        currentPartial = ""
        retryPartial = ""
        failedChunks = 0
        speechError = nil
        phase = .idle
        shortcuts.releaseEscape()
    }

    /// `pill` is the short reason shown on the recording bar for a moment; the bar is the only
    /// place a failed dictation is visible when Yapper's window isn't in front.
    /// A phase that outlived its limit (a recogniser or paste that never called back, often after
    /// Bluetooth audio switched): end it, keep any text for copying, and be ready for the next
    /// press. Without this, the shortcut stayed dead until Yapper was restarted.
    private func armWatchdog() {
        watchdog?.cancel(); watchdog = nil
        guard let limit = Self.limit(phase) else { return }
        let stuck = phase, id = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == stuck, self.generation == id || stuck == .delivering else { return }
            self.recoverIfStuck(force: true)
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: work)
    }

    private func recoverIfStuck(force: Bool = false) {
        guard let limit = Self.limit(phase) else { return }
        let age = ProcessInfo.processInfo.systemUptime - phaseSince
        guard force || age >= limit else { return }
        log.error("Dictation stuck in \(String(describing: self.phase), privacy: .public) for \(Int(age))s; resetting")
        switch phase {
        case .delivering:
            let text = lastTranscript
            if let id = deliveryID { finishInHub(id) } else { deliveryID = nil; target = nil; phase = .idle; recordingBar.show(.resting); onState(.idle, "") }
            if !text.isEmpty { showRecovery(text) }
        case .processing where !assembled.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            let text = assembled
            fail("Transcribing took too long. What was heard is ready to copy.", pill: "Took too long")
            showRecovery(text)
        default:
            fail("Yapper stopped waiting and is ready again.", pill: "Try again")
        }
    }

    private func fail(_ detail: String, pill: String) {
        log.notice("Dictation failed: \(detail, privacy: .public)")
        resetSession()
        target = nil
        recordingBar.flash(pill)
        onState(.error, detail)
    }

    /// Nothing was said: an accidental tap, or the shortcut held in silence. Type nothing.
    /// A quick tap just ends; a longer silent hold says why nothing was typed.
    private func endUnheard() {
        let brief = (capture?.recordedSeconds ?? 0) < 0.6
        // Speech counts from VoiceActivity.speechLevel (about -44 dBFS): the loudest level shows
        // whether the microphone was simply too quiet.
        let loudest = capture.map { 20 * log10(Double(max($0.loudestLevel, 0.000_001))) } ?? -120
        log.notice("No speech heard (loudest \(loudest, format: .fixed(precision: 1)) dBFS); nothing typed")
        resetSession()
        target = nil
        if brief { recordingBar.show(.resting) } else { recordingBar.flash("Didn't catch that") }
        onState(.idle, "")
    }

    private func reserveEscape() {
        shortcuts.reserveEscape()
    }

    func finishInHub(_ id: UUID) {
        guard phase == .delivering, deliveryID == id else { return }
        deliveryID = nil; target = nil; phase = .idle
        submitOnDelivery = false
        let warning = deliveryWarning; deliveryWarning = ""
        recordingBar.show(.resting); onState(.idle, warning)
    }

    func rememberTranscript(_ text: String) { if !text.isEmpty { lastTranscript = text } }
    func copyLastTranscript() {
        guard !lastTranscript.isEmpty else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lastTranscript, forType: .string)
    }
    /// Explicit recovery uses the destination selected now, not the old field.
    func pasteLastTranscript() {
        guard phase == .idle, !lastTranscript.isEmpty else { return }
        let text = lastTranscript, id = UUID()
        submitOnDelivery = false
        recoveryPanel?.orderOut(nil); recoveryText = ""; recordingBar.suppress(false)
        target = TextDelivery.capture()
        phase = .delivering; deliveryID = id
        showHUD("Processing")
        insert(text, id: id) { _, _ in }
    }

    /// Test hook: treat typed text as a just-finished dictation (see YAPPER_TEST_SEND in Host).
    func deliverTyped(_ text: String, mode: DictationMode = .dictate) {
        guard phase == .idle else { return }
        let id = UUID()
        submitOnDelivery = false
        target = TextDelivery.capture()
        phase = .delivering; deliveryID = id
        onFinal(text, id, mode)
    }

    /// The delivery ID protects against a callback from an earlier recording.
    /// `completion(accepted, submitted)`: whether the text landed, and whether Return was pressed.
    func insert(_ text: String, id: UUID, completion: @escaping (Bool, Bool) -> Void) {
        guard phase == .delivering, deliveryID == id else { return }
        let destination = target
        target = nil
        let submit = submitOnDelivery
        TextDelivery.insert(text, into: destination, submit: submit, commandReturn: submit && liveCommandReturn) { [weak self] outcome in
            guard let self, self.deliveryID == id else { return }
            if outcome == .submissionSkipped {self.deliveryWarning = "Text pasted. Press Enter to submit."}
            self.finishInHub(id)
            let accepted = outcome != .unavailable
            if !accepted { self.showRecovery(text) }
            completion(accepted, accepted && submit && outcome != .submissionSkipped)
        }
    }

    /// "ChatGPT, …": bring the assistant's app forward (launching it if needed), then paste into
    /// its focused message box and press Return, through the same checked paste path as above.
    func send(_ text: String, to agent: Agent, id: UUID, completion: @escaping (Bool) -> Void) {
        guard phase == .delivering, deliveryID == id else { return }
        target = nil
        guard let url = agent.appURL else {
            deliveryWarning = "\(agent.name) isn't installed. Your text is ready to copy."
            finishInHub(id); showRecovery(text); completion(false); return
        }
        // Already open: the message continues the chat on screen. Only a freshly launched app
        // gets a new chat, so the message doesn't land in whatever chat it restored.
        let newChat = agent.running(at: url) == nil
        bringForward(agent, url: url)
        // A freshly launched app needs a few seconds before its message box exists.
        waitForAgent(agent, url: url, text: text, id: id, newChat: newChat, deadline: Date().addingTimeInterval(8),
                     nudge: Date().addingTimeInterval(1), completion: completion)
    }

    /// Launch Services activation, as the Dock does. NSRunningApplication.activate() alone can be
    /// ignored by macOS (Claude stayed behind Yapper in testing).
    private func bringForward(_ agent: Agent, url: URL) {
        agent.running(at: url)?.unhide()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    private func waitForAgent(_ agent: Agent, url: URL, text: String, id: UUID, newChat: Bool, deadline: Date, nudge: Date, completion: @escaping (Bool) -> Void) {
        guard phase == .delivering, deliveryID == id else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleURL?.standardizedFileURL == url.standardizedFileURL,
           TextDelivery.capture() != nil {
            let paste = { [weak self] in
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.phase == .delivering, self.deliveryID == id else { return }
                TextDelivery.insert(text, into: TextDelivery.capture(), submit: true) { [weak self] outcome in
                    guard let self, self.deliveryID == id else { return }
                    if outcome == .submissionSkipped { self.deliveryWarning = "Text pasted in \(agent.name). Press Return to send." }
                    self.finishInHub(id)
                    if outcome == .unavailable { self.showRecovery(text) }
                    completion(outcome != .unavailable)
                }
              }
            }
            guard newChat else { paste(); return }
            agent.openNewChat(pid: front.processIdentifier) { [weak self] opened in
                if !opened { self?.log.info("\(agent.name, privacy: .public): new chat unavailable; using the open chat") }
                paste()
            }
            return
        }
        guard Date() < deadline else {
            log.info("\(agent.name, privacy: .public) did not come forward in time")
            deliveryWarning = "Couldn't reach \(agent.name). Your text is ready to copy."
            finishInHub(id); showRecovery(text); completion(false); return
        }
        // Still not in front after a second: ask again.
        var nextNudge = nudge
        if Date() >= nudge { bringForward(agent, url: url); nextNudge = Date().addingTimeInterval(1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.waitForAgent(agent, url: url, text: text, id: id, newChat: newChat, deadline: deadline, nudge: nextNudge, completion: completion)
        }
    }

    private func showRecovery(_ text: String) {
        guard !text.isEmpty, let screen = NSScreen.main else { return }
        if let holder = TextDelivery.secureInputHolder() {
            log.notice("Couldn't type: Secure Input is held by \(holder, privacy: .public); text copied")
            // Copy it now, so ⌘V works as soon as the password field lets go.
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        }
        recoveryText = text
        recordingBar.suppress(true)
        let size = NSSize(width: 340, height: 54)
        let badge = recoveryPanel ?? RecordingPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        badge.level = .floating; badge.isOpaque = false; badge.backgroundColor = .clear
        badge.hasShadow = true; badge.hidesOnDeactivate = false
        badge.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        badge.setContentSize(size)
        let card = NSView(frame: NSRect(origin: .zero, size: size))
        card.wantsLayer = true; card.layer?.cornerRadius = 13
        card.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.97).cgColor
        // A password field (often one a browser forgot to let go of) blocks typing everywhere;
        // say who has it, since nothing else on screen explains why the words didn't appear.
        let holder = TextDelivery.secureInputHolder()
        let label = NSTextField(labelWithString: holder.map { "Blocked by \($0) · copied" } ?? "Could not insert at cursor")
        label.toolTip = holder.map { "A password field in \($0) has the keyboard, so macOS stops other apps from typing. Your text is copied: click out of the password field (or quit and reopen \($0)), then press ⌘V." }
            ?? "Select a text field, then press Control–Command–V to paste your last transcript."
        label.lineBreakMode = .byWordWrapping
        label.font = .systemFont(ofSize: holder == nil ? 13 : 12, weight: .medium); label.textColor = .white
        // A long app name wraps onto a second line rather than hiding "copied".
        label.maximumNumberOfLines = 2
        label.frame = holder == nil ? NSRect(x: 14, y: 17, width: 191, height: 20) : NSRect(x: 14, y: 9, width: 191, height: 36)
        card.addSubview(label)
        let copy = RecordingButton(frame: NSRect(x: 207, y: 10, width: 82, height: 34))
        copy.title = "Copy text"; copy.bezelStyle = .rounded; copy.target = self; copy.action = #selector(copyRecovery)
        card.addSubview(copy)
        let close = RecordingButton(frame: NSRect(x: 300, y: 12, width: 30, height: 30))
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss")
        close.contentTintColor = .white; close.isBordered = false; close.target = self; close.action = #selector(dismissRecovery)
        card.addSubview(close)
        badge.contentView = card
        badge.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 12))
        badge.orderFrontRegardless(); recoveryPanel = badge
    }

    @objc private func copyRecovery() {
        guard !recoveryText.isEmpty else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(recoveryText, forType: .string)
        dismissRecovery()
    }
    @objc private func dismissRecovery() { recoveryPanel?.orderOut(nil); recoveryText = ""; recordingBar.suppress(false) }

    /// Explicit, synthetic test through the same delivery path; no audio is recorded.
    func testInsertion() {
        guard phase == .idle else { return }
        let text = "Yapper insertion test."
        submitOnDelivery = false
        if !AXIsProcessTrusted() { showRecovery(text); return }
        phase = .delivering
        let id = UUID(); deliveryID = id
        showHUD("Select a text field")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.deliveryID == id else { return }
            self.target = TextDelivery.capture()
            self.insert(text, id: id) { _, _ in }
        }
    }

    /// Opens the recording pill into a bubble for a notice (Live, earphones, sound output). It waits
    /// while a recording is on the pill, so dictation is never covered.
    func notify(_ notice: IslandNotice) { recordingBar.notify(notice) }
    func dismissNotice() { recordingBar.dismissNotice() }

    private func showHUD(_ message: String) {
        if message=="Listening" {recordingBar.show(.listening(handsFree: trigger != .hold))}
        else if message=="Processing" {recordingBar.show(.processing)}
        else {recordingBar.show(.message(message))}
    }
    /// An explicit visual preview. No microphone or speech-recognition request.
}

private final class RecordingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class RecordingButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
