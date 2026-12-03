import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import Speech
import os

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
    private let onState: (String, String) -> Void
    /// Text, delivery id, and whether it was dictated hands-free (earbud double-tap or the
    /// hands-free shortcut), when the user may be away from the screen.
    private let onFinal: (String, UUID, Bool) -> Void
    private enum Phase { case idle, requesting, recording, processing, delivering }
    private enum Trigger { case button, hold, handsFree, headset, bluetoothEarbuds }
    private var trigger = Trigger.button
    private var phase = Phase.idle
    private var generation = UUID()
    private var localMicrophone: LocalMicrophoneCapture?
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
    private var deliveryWarning = ""
    private var submitOnDelivery = false
    private let log=Logger(subsystem:"studio.yapper.local",category:"DictationAudio")
    private var target: TextDelivery.Target?
    private var deliveryID: UUID?
    private var recoveryText = ""
    private var lastTranscript = ""
    private var recoveryPanel: NSPanel?
    private let meter=AudioLevelMeter()
    private lazy var recordingBar=RecordingBar(meter:meter,primary:{[weak self] in self?.toggleHandsFree()},stop:{[weak self] in self?.stop()},cancel:{[weak self] in self?.cancel()})
    private var previewWork:DispatchWorkItem?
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
        router.onHoldDown={ [weak self] in guard let self,self.phase == .idle else{return false};self.begin(.hold);return true }
        router.onHoldUp={ [weak self] in if self?.trigger == .hold{self?.stop()} }
        router.onHeadsetDown={ [weak self] in guard let self,self.phase == .idle else{return false};self.begin(.headset);return true }
        router.onHeadsetUp={ [weak self] in if self?.trigger == .headset{self?.stop()} }
        router.onToggle={ [weak self] in self?.toggleHandsFree() }
        router.onCancel={ [weak self] in self?.cancel() }
        router.onRecover={ [weak self] in self?.pasteLastTranscript() }
        return router
    }()

    init(onState: @escaping (String, String) -> Void, onFinal: @escaping (String, UUID, Bool) -> Void) {
        self.onState=onState;self.onFinal=onFinal
    }

    deinit { finalDeadline?.cancel();stopAudio();task?.cancel() }

    func start() { begin(.button) }
    func installShortcuts(_ config:ShortcutConfiguration,allowPartial:Bool=false)->String? {
        let status=shortcuts.configure(config,allowPartial:allowPartial)
        if status==nil || allowPartial {
            recordingBar.setShortcutLabel((config.hold.first ?? config.handsFree.first)?.display ?? "")
        }
        return status
    }
    func suspendShortcuts(){shortcuts.suspend()}
    func refreshShortcutPermissions(){shortcuts.refreshPermissions()}
    func setBluetoothEarbudsEnabled(_ enabled:Bool){bluetoothEarbuds.setEnabled(enabled)}

    private func toggleBluetoothEarbuds(){
        if phase == .idle {begin(.bluetoothEarbuds)}
        else if trigger == .bluetoothEarbuds {stop()}
    }

    func toggleHandsFree() {
        if phase == .idle { begin(.handsFree) }
        else if trigger == .handsFree { stop() }
    }

    private func begin(_ source: Trigger) {
        guard phase == .idle else { return }
        previewWork?.cancel();previewWork=nil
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
        recordingBar.show(.starting(handsFree:source == .button || source == .handsFree || source == .bluetoothEarbuds))
        onState("requesting", "Checking microphone and speech access…")
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: checkMicrophone(id)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    guard let self, self.generation == id else { return }
                    if status == .authorized { self.checkMicrophone(id) }
                    else { self.fail("Allow Speech Recognition in System Settings, then try again.") }
                }
            }
        default: fail("Allow Speech Recognition in System Settings, then try again.")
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
                    else { self.fail("Allow Microphone in System Settings, then try again.") }
                }
            }
        default: fail("Allow Microphone in System Settings, then try again.")
        }
    }

    private func beginRecording(_ id: UUID) {
        guard let service = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
              service.isAvailable else {
            fail("Speech recognition is unavailable. Check the language and network, then try again.")
            return
        }
        let segments = SpeechSegments()
        recognizer = service
        capture = segments
        meter.reset()
        let levelMeter=meter
        let receive:(AVAudioPCMBuffer)->Void={ [weak self] buffer in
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
            fail("The selected microphone is unavailable. Choose another microphone in Settings.")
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
            fail("The microphone could not start. Check the input device and try again.")
            return
        }
        phase = .recording
        showHUD("Listening")
        onState("recording", "Listening…")
        if trigger == .bluetoothEarbuds && !tapOnLocalMic { watchForSilence(id)
        }
    }

    /// Stops after 2 s of quiet once speech was heard; cancels if nothing is said within 10 s.
    private func watchForSilence(_ id: UUID) {
        let began = ProcessInfo.processInfo.systemUptime
        var lastVoice: TimeInterval?
        silenceWatch?.invalidate()
        silenceWatch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self, self.generation == id, self.phase == .recording else { timer.invalidate(); return }
            let now = ProcessInfo.processInfo.systemUptime
            if self.meter.sample() > 0.35 { lastVoice = now }   // about -40 dB: speech, not room noise
            if let heard = lastVoice, now - heard > 2.0 { timer.invalidate(); self.stop() }
            else if lastVoice == nil, now - began > 10 { timer.invalidate(); self.cancel() }
        }
    }

    private func drainChunks() {
        guard phase == .recording || phase == .processing else { return }
        if let capture { pendingChunks.append(contentsOf: capture.drain()) }
        processNextChunk()
    }

    private func processNextChunk() {
        guard phase == .recording || phase == .processing, activeChunk == nil else { return }
        guard !pendingChunks.isEmpty else {
            if phase == .processing { deliverAssembled() }
            return
        }
        activeChunk = pendingChunks.removeFirst()
        chunkAttempt = 0
        currentPartial = ""
        retryPartial = ""
        recognizeChunk()
    }

    private func recognizeChunk() {
        guard let chunk = activeChunk, let service = recognizer else { return }
        let id = generation, token = UUID()
        chunkID = token
        currentPartial = ""
        let stream = SFSpeechAudioBufferRecognitionRequest()
        stream.shouldReportPartialResults = true
        stream.requiresOnDeviceRecognition = service.supportsOnDeviceRecognition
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
                        self.onState("recording", joined)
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

    private func completeChunk(error: Error?) {
        guard let chunk = activeChunk else { return }
        // Invalidate this callback before cancelling or starting the next task.
        chunkID = nil
        finalDeadline?.cancel(); finalDeadline = nil
        task?.cancel(); task = nil; request = nil
        let partial = currentPartial.trimmingCharacters(in: .whitespacesAndNewlines)
        if error != nil && chunk.meaningful && chunkAttempt == 0 {
            retryPartial = partial
            chunkAttempt = 1
            recognizeChunk()
            return
        }
        let text = partial.isEmpty || (error != nil && retryPartial.count > partial.count) ? retryPartial : partial
        if !text.isEmpty {
            assembled = SegmentTranscript.merge(assembled, text, overlapping: chunk.overlap > 0)
        }
        if chunk.meaningful && (error != nil || text.isEmpty) { failedChunks += 1 }
        activeChunk = nil
        currentPartial = ""; retryPartial = ""
        if phase == .recording && !assembled.isEmpty { onState("recording", assembled) }
        processNextChunk()
    }

    private func deliverAssembled() {
        guard phase == .processing else { return }
        let text = assembled
        let id = generation
        let missing = failedChunks
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail("No speech was recognized. Try again.")
            return
        }
        resetSession()
        submitOnDelivery = trigger == .bluetoothEarbuds || (trigger == .headset && missing == 0)
        log.notice("Transcript completed; unavailable chunks: \(missing), auto-submit: \(self.submitOnDelivery)")
        if missing > 0 {
            deliveryWarning = "Some audio could not be recognized. The available transcript was saved."
        }
        phase = .delivering
        deliveryID = id
        showHUD("Processing")
        onFinal(text, id, trigger == .bluetoothEarbuds || trigger == .handsFree)
    }

    func stop() {
        if phase == .requesting { cancel(); return }
        guard phase == .recording else { return }
        silenceWatch?.invalidate(); silenceWatch = nil
        phase = .processing
        target = TextDelivery.atRelease(target)
        stopAudio()
        capture?.finish()
        showHUD("Processing")
        onState("processing", "Processing…")
        drainChunks()
    }

    func cancel() {
        guard phase != .idle && phase != .delivering else { return }
        resetSession()
        target = nil
        recordingBar.show(.resting)
        onState("idle", "Cancelled.")
    }

    private func stopAudio() {
        if let localMicrophone {localMicrophone.stop();self.localMicrophone=nil}
    }

    private func resetSession() {
        generation = UUID()
        silenceWatch?.invalidate(); silenceWatch = nil
        finalDeadline?.cancel()
        finalDeadline = nil
        stopAudio()
        if phase == .recording { request?.endAudio() }
        task?.cancel()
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
        phase = .idle
        shortcuts.releaseEscape()
    }

    private func fail(_ detail: String) {
        resetSession()
        target = nil
        recordingBar.show(.resting)
        onState("error", detail)
    }

    private func reserveEscape() {
        shortcuts.reserveEscape()
    }

    func finishInHub(_ id: UUID) {
        guard phase == .delivering, deliveryID == id else { return }
        deliveryID = nil; target = nil; phase = .idle
        submitOnDelivery = false
        let warning = deliveryWarning; deliveryWarning = ""
        recordingBar.show(.resting); onState("idle", warning)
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
    func deliverTyped(_ text: String, handsFree: Bool = false) {
        guard phase == .idle else { return }
        let id = UUID()
        submitOnDelivery = false
        target = TextDelivery.capture()
        phase = .delivering; deliveryID = id
        onFinal(text, id, handsFree)
    }

    /// The delivery ID protects against a callback from an earlier recording.
    /// `completion(accepted, submitted)`: whether the text landed, and whether Return was pressed.
    func insert(_ text: String, id: UUID, completion: @escaping (Bool, Bool) -> Void) {
        guard phase == .delivering, deliveryID == id else { return }
        let destination = target
        target = nil
        let submit = submitOnDelivery
        TextDelivery.insert(text, into: destination, submit: submit) { [weak self] outcome in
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
        let label = NSTextField(labelWithString: "Could not insert at cursor")
        label.toolTip = "Select a text field, then press Control–Command–V to paste your last transcript."
        label.font = .systemFont(ofSize: 13, weight: .medium); label.textColor = .white
        label.frame = NSRect(x: 14, y: 17, width: 191, height: 20)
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

    private func showHUD(_ message: String) {
        if message=="Listening" {recordingBar.show(.listening(handsFree:trigger == .handsFree || trigger == .button || trigger == .bluetoothEarbuds))}
        else if message=="Processing" {recordingBar.show(.processing)}
        else {recordingBar.show(.message(message))}
    }
    /// An explicit visual preview. No microphone or speech-recognition request.
    func previewBar(){
        guard phase == .idle,showBar else{return}
        previewWork?.cancel();recordingBar.suppress(false);recordingBar.show(.preview)
        let work=DispatchWorkItem{[weak self] in guard let self,self.phase == .idle else{return};self.recordingBar.show(.resting)}
        previewWork=work;DispatchQueue.main.asyncAfter(deadline:.now()+8,execute:work)
    }
}

private final class RecordingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class RecordingButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
