import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import Speech

/// All control methods and callbacks run on the application main queue.
/// The audio tap hands buffers to Speech and a reduced scalar level to the bar.
/// Audio never goes to disk here.
final class Dictation: NSObject {
    var localeIdentifier = "en-US"
    var microphoneUID = ""
    var contextWords: [String] = []
    var showBar = true {
        didSet { recordingBar.setEnabled(showBar) }
    }
    private let onState: (String, String) -> Void
    private let onFinal: (String, UUID) -> Void
    private enum Phase { case idle, requesting, recording, processing, delivering }
    private enum Trigger { case button, hold, handsFree }
    private var trigger = Trigger.button
    private var phase = Phase.idle
    private var generation = UUID()
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var finalDeadline: DispatchWorkItem?
    private var target: TextDelivery.Target?
    private var deliveryID: UUID?
    private var recoveryText = ""
    private var recoveryPanel: NSPanel?
    private let meter=AudioLevelMeter()
    private lazy var recordingBar=RecordingBar(meter:meter,primary:{[weak self] in self?.toggleHandsFree()},stop:{[weak self] in self?.stop()},cancel:{[weak self] in self?.cancel()})
    private var previewWork:DispatchWorkItem?
    private lazy var shortcuts:GlobalShortcutRouter={
        let router=GlobalShortcutRouter()
        router.onHoldDown={ [weak self] in guard let self,self.phase == .idle else{return false};self.begin(.hold);return true }
        router.onHoldUp={ [weak self] in if self?.trigger == .hold{self?.stop()} }
        router.onToggle={ [weak self] in self?.toggleHandsFree() }
        router.onCancel={ [weak self] in self?.cancel() }
        return router
    }()

    init(onState: @escaping (String, String) -> Void, onFinal: @escaping (String, UUID) -> Void) {
        self.onState=onState;self.onFinal=onFinal
    }

    deinit { finalDeadline?.cancel();stopAudio();task?.cancel() }

    func start() { begin(.button) }
    func installShortcuts(_ config:ShortcutConfiguration)->String? { shortcuts.configure(config) }
    func suspendShortcuts(){shortcuts.suspend()}
    func refreshShortcutPermissions(){shortcuts.refreshPermissions()}

    func toggleHandsFree() {
        if phase == .idle { begin(.handsFree) }
        else if trigger == .handsFree { stop() }
    }

    private func begin(_ source: Trigger) {
        guard phase == .idle else { return }
        previewWork?.cancel();previewWork=nil
        recoveryPanel?.orderOut(nil)
        recoveryText = ""
        recordingBar.suppress(false)
        trigger = source
        let id = UUID()
        generation = id
        phase = .requesting
        target = nil
        reserveEscape()
        recordingBar.show(.processing)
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
        let audio = AVAudioEngine()
        let input = audio.inputNode
        guard Microphones.select(microphoneUID, on:input) else {
            fail("The selected microphone is unavailable. Choose another microphone in Settings.")
            return
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("No microphone input is available. Select an input in System Settings.")
            return
        }
        let stream = SFSpeechAudioBufferRecognitionRequest()
        stream.shouldReportPartialResults = true
        stream.requiresOnDeviceRecognition = service.supportsOnDeviceRecognition
        stream.contextualStrings = Array(contextWords.filter { !$0.isEmpty }.prefix(100))
        stream.taskHint = .dictation
        if #available(macOS 13.0, *) { stream.addsPunctuation = true }
        engine = audio
        recognizer = service
        request = stream
        meter.reset()
        let levelMeter=meter
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            stream.append(buffer);levelMeter.ingest(buffer)
        }
        do {
            audio.prepare()
            try audio.start()
        } catch {
            fail("The microphone could not start. Check the input device and try again.")
            return
        }
        phase = .recording
        showHUD("Listening")
        onState("recording", "Listening…")
        task = service.recognitionTask(with: stream) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                let text = result?.bestTranscription.formattedString ?? ""
                if result?.isFinal == true {
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        self.fail("No speech was recognized. Try again.")
                        return
                    }
                    if self.phase == .recording {
                        self.target = TextDelivery.capture()
                        self.onState("processing", "Processing…")
                    }
                    self.resetSession()
                    self.phase = .delivering
                    self.deliveryID = id
                    self.showHUD("Processing")
                    self.onFinal(text, id)
                } else if let error {
                    self.fail("Speech recognition stopped. " + error.localizedDescription)
                } else if self.phase == .recording, !text.isEmpty {
                    self.onState("recording", text)
                }
            }
        }
    }

    func stop() {
        if phase == .requesting { cancel(); return }
        guard phase == .recording else { return }
        phase = .processing
        target = TextDelivery.capture()
        stopAudio()
        request?.endAudio()
        showHUD("Processing")
        onState("processing", "Processing…")
        let id = generation
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id else { return }
            self.fail("Speech recognition timed out. Try a shorter recording.")
        }
        finalDeadline = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeout)
    }

    func cancel() {
        guard phase != .idle && phase != .delivering else { return }
        resetSession()
        target = nil
        recordingBar.show(.resting)
        onState("idle", "Cancelled.")
    }

    private func stopAudio() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
        }
    }

    private func resetSession() {
        generation = UUID()
        finalDeadline?.cancel()
        finalDeadline = nil
        stopAudio()
        if phase == .recording { request?.endAudio() }
        task?.cancel()
        request = nil
        task = nil
        recognizer = nil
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
        recordingBar.show(.resting); onState("idle", "")
    }

    /// The delivery ID protects against a callback from an earlier recording.
    func insert(_ text: String, id: UUID, completion: @escaping (Bool) -> Void) {
        guard phase == .delivering, deliveryID == id else { return }
        let destination = target
        target = nil
        TextDelivery.insert(text, into: destination) { [weak self] delivered in
            guard let self, self.deliveryID == id else { return }
            self.finishInHub(id)
            if !delivered { self.showRecovery(text) }
            completion(delivered)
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
        if !AXIsProcessTrusted() { showRecovery(text); return }
        phase = .delivering
        let id = UUID(); deliveryID = id
        showHUD("Select a text field")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.deliveryID == id else { return }
            self.target = TextDelivery.capture()
            self.insert(text, id: id) { _ in }
        }
    }

    private func showHUD(_ message: String) {
        if message=="Listening" {recordingBar.show(.listening(handsFree:trigger == .handsFree || trigger == .button))}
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
