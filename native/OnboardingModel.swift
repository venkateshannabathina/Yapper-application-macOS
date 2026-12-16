import AppKit
import AVFoundation
import Combine
import Speech
import SwiftUI

// The onboarding's own state: which card shows inside the sign-in and setup screens, the
// practice dictations, and the key and microphone used by the cards. Which *screen* shows is
// still AppFlow's job; permissions, language and microphone settings stay with FlowModel, and
// sign-in with Account. This model only reads them and calls their methods.

extension OB {
    enum Grant { case off, asking, on }
    enum Permission: Hashable { case microphone, speech, accessibility, inputMonitoring }

    /// The key you hold to talk, read from Yapper's own shortcut (Settings → Shortcuts).
    struct TalkKey: Equatable {
        var label: String
        var keyCode: UInt16
        /// Set for keys that arrive as modifier changes (fn, Option, Command…); nil for ordinary keys.
        var flag: NSEvent.ModifierFlags?
        var isFn: Bool
        /// Set when the key is an extra mouse button (see ShortcutBinding.mouseButton).
        var mouseButton: Int? = nil
        static let fn = TalkKey(label: "fn", keyCode: 63, flag: .function, isFn: true)

        init(label: String, keyCode: UInt16, flag: NSEvent.ModifierFlags?, isFn: Bool, mouseButton: Int? = nil) {
            self.label = label; self.keyCode = keyCode; self.flag = flag; self.isFn = isFn; self.mouseButton = mouseButton
        }
        init(_ binding: ShortcutBinding?) {
            guard let binding, !binding.isFn else { self = .fn; return }
            let label = binding.labels.joined(separator: " ")
            if let button = binding.mouseButton {
                self.init(label: label, keyCode: UInt16.max, flag: nil, isFn: false, mouseButton: button)
            } else if binding.modifierKeys.count == 1, let key = binding.modifierKeys.first {
                let flags: [UInt32: NSEvent.ModifierFlags] = [54: .command, 55: .command, 58: .option, 61: .option, 56: .shift, 60: .shift, 59: .control, 62: .control]
                self.init(label: label, keyCode: UInt16(key), flag: flags[key], isFn: false)
            } else {
                self.init(label: label, keyCode: UInt16(binding.keyCode), flag: nil, isFn: false)
            }
        }
        static func == (a: TalkKey, b: TalkKey) -> Bool { a.label == b.label && a.keyCode == b.keyCode && a.mouseButton == b.mouseButton }
    }

    /// A practice dictation: waiting for you, listening, finishing, typing, done.
    enum Practice: Equatable {
        /// Waiting: an empty box with a blinking cursor.
        case demo
        case listening(since: Date)
        /// Let go; the last words are still arriving from Apple Speech.
        case hearing
        case typing(since: Date)
        case done
    }

    final class Model: ObservableObject {
        let flow: FlowModel
        @Published private(set) var step: Step = .signIn
        @Published private(set) var forward = true
        @Published private(set) var path = Route()
        /// This onboarding began on the sign-in screen (first run, or a development replay), so
        /// setup is the whole tour even when it was finished once before.
        private var sawSignIn = false

        // Privacy
        @Published var shareData: Bool? {
            didSet { if let shareData { flow.setSetting("shareUsageData", shareData) } }
        }

        // Permissions: granted comes from FlowModel; "asking" is only this card's spinner.
        @Published private var asking: Set<Permission> = []

        // The talk key, live
        @Published private(set) var keyDown = false
        @Published private(set) var keyChangedAt = Date.distantPast
        /// The person held the key on the key card at least once: its clip follows the real key.
        @Published private(set) var keyTried = false
        private var lastKeyDown = Date.distantPast

        // Practice
        @Published var talk: Practice = .demo
        private var talkBeforePress: Practice = .demo
        @Published private(set) var said = ""
        @Published private(set) var typingFor = 0.9
        @Published private(set) var missed = false
        @Published var free: Practice = .demo
        @Published private(set) var freeSaid = ""
        @Published private(set) var freeTypingFor = 1.2
        @Published private(set) var freeMissed = false
        @Published var liveOn = false
        @Published var liveTried = false
        @Published private(set) var wordsPerMinute = 148

        /// The real mic test and practice dictation (OnboardingMic.swift).
        let mic = MicListener()

        private var generation = 0
        private var monitor: Any?
        private var watching: AnyCancellable?

        init(flow: FlowModel) {
            self.flow = flow
            // Permissions, language and the chosen mic live in FlowModel: redraw when it changes.
            watching = flow.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        }

        // MARK: Moving between cards

        /// The sign-in screen: card 1, or card 2 while the browser is open.
        func showSignIn(waiting: Bool) {
            sawSignIn = true
            let next: Step = waiting ? .browser : .signIn
            guard next != step else { return }
            forward = next.rawValue > step.rawValue
            withAnimation(.smooth(duration: 0.42)) { step = next }
        }
        /// The setup screen opened: the whole tour the first time, the permission cards when revisiting.
        func beginSetup(finishedBefore: Bool) {
            let revisiting = finishedBefore && !sawSignIn
            path = Route(revisiting: revisiting)
            guard step.rawValue < path.first.rawValue || (revisiting && ![.listening, .typing].contains(step)) else { return }
            go(path.first)
        }
        func go(_ next: Step) {
            guard next != step else { return }
            if [.micTest, .holdToTalk, .handsFree].contains(step) { mic.stop() }
            generation += 1
            forward = next.rawValue > step.rawValue
            enter(next)
            withAnimation(.smooth(duration: 0.42)) { step = next }
        }
        func next() {
            if let s = path.next(after: step) { go(s) } else { finish() }
        }
        func back() {
            if let s = path.back(from: step) { go(s) }
        }
        var canGoBack: Bool { step == .browser || path.back(from: step) != nil }
        func setUpLater() {
            if let s = path.later(from: step) { go(s) } else { finish() }
        }
        /// The last card's button: setup is recorded as finished and the main window opens (AppFlow).
        func finish() {
            mic.stop()
            flow.refreshPermissions()
            flow.finishSetup()
        }

        private func enter(_ s: Step) {
            switch s {
            case .language: pickLanguageFromMac()
            case .holdToTalk:
                if talk != .done { talk = .demo }
                missed = false
            case .handsFree:
                if free != .done { free = .demo }
                freeMissed = false
            case .talkKey: keyTried = false
            case .micTest: mic.start(deviceUID: micUID, locale: flow.locale)
            default: break
            }
        }

        // MARK: Who's here

        var firstName: String {
            let name = MainActor.assumeIsolated { Account.shared.user?.name } ?? NSFullUserName()
            let first = name.split(separator: " ").first.map(String.init) ?? ""
            return first.isEmpty ? "there" : first
        }

        // MARK: Permissions

        func grant(_ p: Permission) -> Grant {
            if granted(p) { return .on }
            return asking.contains(p) ? .asking : .off
        }
        private func granted(_ p: Permission) -> Bool {
            switch p {
            case .microphone: return flow.microphone
            case .speech: return flow.speech
            case .accessibility: return flow.accessibility
            case .inputMonitoring: return flow.inputMonitoring
            }
        }
        var microphone: Grant { grant(.microphone) }
        var speech: Grant { grant(.speech) }
        var accessibility: Grant { grant(.accessibility) }
        var inputMonitoring: Grant { grant(.inputMonitoring) }
        var listeningDone: Bool { flow.microphone && flow.speech }
        var typingDone: Bool { flow.accessibility && flow.inputMonitoring }
        /// The permission the clip on the current card is about.
        var listeningFocus: Permission { flow.microphone ? .speech : .microphone }
        var typingFocus: Permission { flow.accessibility ? .inputMonitoring : .accessibility }

        /// The real macOS requests. Turned down before: the right Privacy page opens instead.
        /// Accessibility and Input Monitoring also open Yapper's drag tile (PermissionDragHelper).
        func allow(_ p: Permission) {
            asking.insert(p)
            let settle: () -> Void = { [weak self] in
                DispatchQueue.main.async {
                    self?.flow.refreshPermissions()
                    _ = withAnimation(.smooth(duration: 0.3)) { self?.asking.remove(p) }
                }
            }
            switch p {
            case .microphone:
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    AVCaptureDevice.requestAccess(for: .audio) { _ in settle() }
                } else { Self.openPrivacy("Privacy_Microphone"); settle() }
            case .speech:
                if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                    SFSpeechRecognizer.requestAuthorization { _ in settle() }
                } else { Self.openPrivacy("Privacy_SpeechRecognition"); settle() }
            case .accessibility:
                flow.requestAccessibility()
                MainActor.assumeIsolated { PermissionDragHelper.shared.open(.accessibility) }
                // Switched on in System Settings while this card waits; the spinner gives up after a while.
                after(8) { [weak self] in _ = self?.asking.remove(p) }
            case .inputMonitoring:
                flow.requestInputMonitoring()
                MainActor.assumeIsolated { PermissionDragHelper.shared.open(.inputMonitoring) }
                after(8) { [weak self] in _ = self?.asking.remove(p) }
            }
        }

        static func openPrivacy(_ anchor: String) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
                NSWorkspace.shared.open(url)
            }
        }

        // MARK: Microphone (Settings → Voice keeps the choice)

        /// "" means the Mac's current input.
        var micUID: String? {
            let uid = flow.settings["microphoneUID"] as? String ?? ""
            return uid.isEmpty ? nil : uid
        }
        private var micDevices: [MicrophoneDevice] { Microphones.devices() }
        var micNames: [String] { ["Mac default"] + micDevices.map(\.name) }
        var micName: String {
            guard let uid = micUID else { return "Mac default" }
            return micDevices.first { $0.uid == uid }?.name ?? "Mac default"
        }
        func pickMic(_ name: String) {
            let uid = micDevices.first { $0.name == name }?.uid ?? ""
            flow.setSetting("microphoneUID", uid)
            if step == .micTest { mic.start(deviceUID: micUID, locale: flow.locale) }
        }

        // MARK: Language (Settings → Voice keeps the choice)

        var languages: [String] {
            var ids = flow.preferredLanguages
            for extra in ["en-US", "hi-IN", "es-ES", "ja-JP", "fr-FR"] where !ids.contains(extra) && ids.count < 5 { ids.append(extra) }
            return ids.map(Self.languageName)
        }
        var language: String { Self.languageName(flow.locale) }
        /// A chip on the language card: becomes Yapper's dictation language (Settings → Voice).
        func pickLanguage(_ name: String) {
            var ids = flow.preferredLanguages
            for extra in ["en-US", "hi-IN", "es-ES", "ja-JP", "fr-FR"] where !ids.contains(extra) { ids.append(extra) }
            guard let id = ids.first(where: { Self.languageName($0) == name }) else { return }
            flow.saveLanguages([id] + flow.preferredLanguages.filter { $0 != id }, active: id)
        }
        static func languageName(_ id: String) -> String {
            Locale.current.localizedString(forIdentifier: id) ?? id
        }
        /// The first time through, Yapper's language follows the Mac's when Apple Speech supports it,
        /// so the card's "Picked from your Mac." is true. A language chosen before is kept.
        private func pickLanguageFromMac() {
            guard !path.revisiting, flow.settings["locale"] == nil else { return }
            let supported = SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") }
            let mac = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
            let language = Locale.current.language.languageCode?.identifier ?? "en"
            guard let id = supported.first(where: { $0 == mac }) ?? supported.first(where: { $0.hasPrefix(language + "-") }) else { return }
            flow.saveLanguages([id], active: id)
        }

        // MARK: The talk key

        var talkKey: TalkKey { TalkKey(flow.shortcutConfig[.hold].first) }

        /// While the onboarding shows, Yapper's own shortcuts are off (Host), so the cards watch the
        /// key themselves, only in this window.
        func startKeyMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp, .otherMouseDown, .otherMouseUp]) { [weak self] event in
                guard let self, !self.flow.shortcutEditorOpen else { return event }
                let key = self.talkKey
                // Mouse events have no key code (reading one raises an exception): sort them first.
                if event.type == .otherMouseDown || event.type == .otherMouseUp {
                    guard let button = key.mouseButton, event.buttonNumber == button else { return event }
                    self.setKey(event.type == .otherMouseDown)
                    return nil
                }
                guard key.mouseButton == nil else { return event }
                guard event.keyCode == key.keyCode else { return event }
                if let flag = key.flag {
                    guard event.type == .flagsChanged else { return event }
                    self.setKey(event.modifierFlags.contains(flag))
                    return event
                }
                guard event.type != .flagsChanged else { return event }
                if event.type == .keyDown, event.isARepeat { return nil }
                self.setKey(event.type == .keyDown)
                return nil
            }
        }
        func stopKeyMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            mic.stop()
        }

        /// The real key, or the pill pressed with the mouse, both land here.
        func setKey(_ down: Bool) {
            guard down != keyDown else { return }
            let now = Date()
            keyDown = down
            keyChangedAt = now
            switch step {
            case .talkKey:
                if down { keyTried = true }
            case .holdToTalk:
                // Real dictation: hold to listen, let go and what you said types into the box.
                if down {
                    if talk == .hearing { break }
                    talkBeforePress = talk
                    missed = false
                    talk = .listening(since: now)
                    mic.start(deviceUID: micUID, locale: flow.locale, wholePhrase: true)
                } else if case .listening(let since) = talk {
                    let held = now.timeIntervalSince(since)
                    if held < 0.3 { mic.stop(); talk = talkBeforePress == .done ? .done : .demo; break }
                    talk = .hearing
                    mic.finish { [weak self] text in
                        guard let self, self.step == .holdToTalk, self.talk == .hearing else { return }
                        let words = text.split(separator: " ").count
                        guard words > 0 else {
                            self.talk = self.talkBeforePress == .done ? .done : .demo
                            self.missed = true
                            self.after(2.4) { [weak self] in self?.missed = false }
                            return
                        }
                        // Your speed for card 12: your own words over how long you held the key.
                        self.wordsPerMinute = min(max(Int((Double(words) / held * 60).rounded()), 90), 230)
                        self.said = text
                        self.typingFor = min(max(Double(text.count) * 0.025, 0.5), 1.6)
                        self.talk = .typing(since: Date())
                        self.after(self.typingFor + 0.05) { [weak self] in if case .typing = self?.talk { self?.talk = .done } }
                    }
                }
            case .handsFree:
                // Real hands-free: double-tap starts listening for as long as you talk; one tap stops.
                guard down else { break }
                if case .listening = free {
                    free = .hearing
                    mic.finish { [weak self] text in
                        guard let self, self.step == .handsFree, self.free == .hearing else { return }
                        guard !text.isEmpty else {
                            self.free = .demo
                            self.freeMissed = true
                            self.after(2.4) { [weak self] in self?.freeMissed = false }
                            return
                        }
                        self.freeSaid = text
                        self.freeTypingFor = min(max(Double(text.count) * 0.018, 0.6), 2.4)
                        self.free = .typing(since: Date())
                        self.after(self.freeTypingFor + 0.05) { [weak self] in if case .typing = self?.free { self?.free = .done } }
                    }
                } else if free != .hearing, now.timeIntervalSince(lastKeyDown) < 0.45 {
                    freeMissed = false
                    free = .listening(since: now)
                    mic.start(deviceUID: micUID, locale: flow.locale, wholePhrase: true)
                }
                lastKeyDown = now
            default:
                break
            }
        }

        func retryHandsFree() {
            mic.stop()
            withAnimation(.smooth(duration: 0.25)) { free = .demo; freeSaid = "" }
        }
        func toggleLive() {
            liveTried = true
            withAnimation(.smooth(duration: 0.35)) { liveOn.toggle() }
        }

        private func after(_ seconds: Double, _ work: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }
}
