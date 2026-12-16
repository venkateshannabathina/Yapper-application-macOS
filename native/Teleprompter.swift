import AppKit
import AVFoundation
import Combine
import Foundation
import SwiftUI
import os

/// The teleprompter: your scripts (newest first, up to 100), its few settings, and the one
/// prompter session at a time. The page (TeleprompterPage), the floating window
/// (PrompterWindow) and the pill's teleprompter button all read and drive this.
@MainActor
final class TeleprompterModel: ObservableObject {
    static let shared = TeleprompterModel()
    private static let log = Logger(subsystem: "studio.yapper.local", category: "Teleprompter")

    struct Script: Identifiable, Codable, Equatable {
        var id = UUID()
        var text: String
        var date: Date
        var words: Int { text.split(whereSeparator: { $0.isWhitespace }).count }
    }

    // MARK: Scripts

    @Published private(set) var scripts: [Script] = []
    static let limit = 100
    private var file: URL { DataFolder.url().appendingPathComponent("teleprompter.json") }

    private init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Script].self, from: data) { scripts = saved }
    }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(scripts).write(to: file, options: .atomic)
        } catch { Self.log.error("Couldn't save scripts: \(String(describing: error), privacy: .public)") }
    }
    func delete(_ script: Script) {
        scripts.removeAll { $0.id == script.id }
        save()
    }
    /// Puts the text at the top of the history (the same text moves up instead of repeating).
    private func remember(_ text: String) -> Script {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        scripts.removeAll { $0.text == clean }
        let script = Script(text: clean, date: Date())
        scripts.insert(script, at: 0)
        if scripts.count > Self.limit { scripts.removeLast(scripts.count - Self.limit) }
        save()
        return script
    }

    // MARK: Settings (kept in this build's own defaults)

    private let defaults = UserDefaults.standard
    @Published var followVoice: Bool = TeleprompterModel.value("followVoice", true) { didSet { defaults.set(followVoice, forKey: "Teleprompter.followVoice"); restartListening() } }
    @Published var speed: Double = TeleprompterModel.value("speed", 2.5) { didSet { defaults.set(speed, forKey: "Teleprompter.speed") } }
    @Published var fontSize: Double = TeleprompterModel.value("fontSize", 26.0) { didSet { defaults.set(fontSize, forKey: "Teleprompter.fontSize") } }
    @Published var pauseOnHover: Bool = TeleprompterModel.value("pauseOnHover", true) { didSet { defaults.set(pauseOnHover, forKey: "Teleprompter.pauseOnHover") } }
    @Published var followMouse: Bool = TeleprompterModel.value("followMouse", false) { didSet { defaults.set(followMouse, forKey: "Teleprompter.followMouse"); window.followMouse(followMouse) } }
    @Published var hideFromSharing: Bool = TeleprompterModel.value("hideFromSharing", true) { didSet { defaults.set(hideFromSharing, forKey: "Teleprompter.hideFromSharing"); window.applySharing() } }

    // Appearance: a solid card or frosted glass, how see-through it is, and its colour.
    @Published var solidBackground: Bool = TeleprompterModel.value("solidBackground", true) { didSet { defaults.set(solidBackground, forKey: "Teleprompter.solidBackground"); window.applyLook() } }
    @Published var backgroundOpacity: Double = TeleprompterModel.value("backgroundOpacity", 0.94) { didSet { defaults.set(backgroundOpacity, forKey: "Teleprompter.backgroundOpacity") } }
    @Published var cardColor: CardColor = CardColor(rawValue: TeleprompterModel.value("cardColor", CardColor.standard.rawValue)) ?? .standard { didSet { defaults.set(cardColor.rawValue, forKey: "Teleprompter.cardColor") } }

    enum CardColor: String, CaseIterable, Identifiable {
        case standard, white, black
        var id: Self { self }
        /// Standard is Yapper's warm charcoal; black and white are plain.
        var color: Color {
            switch self {
            case .standard: Color(red: 0.11, green: 0.10, blue: 0.095)
            case .white: .white
            case .black: .black
            }
        }
        var isLight: Bool { self == .white }
        var name: String {
            switch self { case .standard: "Standard"; case .white: "White"; case .black: "Black" }
        }
    }

    /// Ready-made looks. Changing any one setting by hand makes it "Custom".
    enum Look: String, CaseIterable, Identifiable {
        case custom, classic, glass, clearGlass, paper, midnight
        var id: Self { self }
        var name: String {
            switch self {
            case .custom: "Custom"
            case .classic: "Classic"
            case .glass: "Glass"
            case .clearGlass: "Clear glass"
            case .paper: "Paper (white)"
            case .midnight: "Midnight (black)"
            }
        }
        var values: (solid: Bool, opacity: Double, color: CardColor)? {
            switch self {
            case .custom: nil
            case .classic: (true, 0.94, .standard)
            case .glass: (false, 0.45, .black)
            case .clearGlass: (false, 0.15, .black)
            case .paper: (true, 1.0, .white)
            case .midnight: (true, 1.0, .black)
            }
        }
    }

    var look: Look {
        get {
            Look.allCases.first { look in
                guard let v = look.values else { return false }
                return v.solid == solidBackground && abs(v.opacity - backgroundOpacity) < 0.005 && v.color == cardColor
            } ?? .custom
        }
        set {
            guard let v = newValue.values else { return }
            solidBackground = v.solid; backgroundOpacity = v.opacity; cardColor = v.color
        }
    }

    /// Back to the original look: a solid charcoal card.
    func resetAppearance() { look = .classic }

    // MARK: The prompter

    @Published private(set) var isOpen = false { didSet { if isOpen != oldValue { onOpenChange(isOpen) } } }
    @Published private(set) var follower = ScriptFollower(text: "")
    @Published private(set) var running = false
    @Published var controlsShown = false
    @Published var hovering = false
    /// The last few words the microphone heard, shown in the controls.
    @Published private(set) var heard = ""
    @Published private(set) var listening = false
    @Published private(set) var problem: String?
    @Published private(set) var level = 0.0
    /// The script the editor sheet is open for (the prompter's ✎ button).
    @Published var editing: Script?
    /// Shows the main window on the Teleprompter page (set by Host).
    var showPage: () -> Void = {}
    /// Where the recording pill is on screen (nil when it's hidden).
    var pillRect: () -> NSRect? = { nil }
    /// Dictation is recording: the prompter stops listening (and Steady pauses) until it's done.
    var dictating = false { didSet { if dictating != oldValue { pausedForDictation = dictating && running; restartListening() } } }
    @Published private(set) var pausedForDictation = false
    var micName: String { AVCaptureDevice.default(for: .audio)?.localizedName ?? "Microphone" }
    private(set) var current: Script?
    /// The pill's teleprompter button shows whether the prompter is open.
    var onOpenChange: (Bool) -> Void = { _ in }
    /// The dictation language (FlowModel's), for speech recognition.
    var locale: () -> String = { "en-US" }

    private lazy var window = PrompterWindow(model: self)
    private let listener = PrompterListener()
    private var steady: Timer?

    func start(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { problem = "The script is empty."; return }
        open(remember(text))
    }
    func startFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            problem = "Copy some text first, then press Start from Clipboard."
            return
        }
        start(text)
    }
    func open(_ script: Script) {
        problem = nil
        current = script
        follower = ScriptFollower(text: script.text)
        controlsShown = true   // opens with the dock showing; the eye hides it
        isOpen = true
        window.show()
        play()
    }
    /// The pill's button: the prompter grows out of the pill with the latest script, or shrinks
    /// back into it.
    func toggle() {
        if isOpen { close(); return }
        if let latest = scripts.first { open(latest) } else { problem = nil; showPage(); editing = Script(text: "", date: Date()) }
    }
    func close() {
        pause()
        isOpen = false
        window.hide()
    }
    @Published private(set) var isBig = false
    func toggleFullScreen() { window.toggleBig(); isBig.toggle() }
    /// ✎: the script opens in the editor; saving continues from the same place.
    func edit() {
        guard let current else { return }
        pause()
        showPage()
        editing = current
    }
    func save(_ script: Script, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let i = scripts.firstIndex(where: { $0.id == script.id }) {
            scripts[i].text = clean
            save()
            let place = follower.current
            if current?.id == script.id && isOpen {
                current = scripts[i]
                follower = ScriptFollower(text: clean)
                follower.jump(to: min(place, follower.words.count - 1))
                play()
                return
            }
            open(scripts[i])
        } else {
            start(clean)
        }
    }
    func play() {
        if follower.finished { follower.jump(to: 0) }
        running = true
        restartListening()
    }
    func pause() {
        running = false
        steady?.invalidate(); steady = nil
        listener.stop(); listening = false
        heard = ""
        level = 0
    }
    func togglePlay() { running ? pause() : play() }
    func restart() { follower.jump(to: 0); if !running { play() } }
    func jump(to word: Int) { follower.jump(to: word) }
    func bigger() { fontSize = min(48, fontSize + 2) }
    func smaller() { fontSize = max(16, fontSize - 2) }

    private func restartListening() {
        steady?.invalidate(); steady = nil
        listener.stop(); listening = false
        guard running, isOpen, !dictating else { return }
        if followVoice {
            listener.onText = { [weak self] text in
                MainActor.assumeIsolated { self?.hear(text) }
            }
            listener.onLevel = { [weak self] value in
                MainActor.assumeIsolated { self?.level = value }
            }
            listener.onFailure = { [weak self] message in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Self.log.notice("Listening failed: \(message, privacy: .public)")
                    self.problem = message
                    self.listening = false
                }
            }
            listener.start(locale: locale())
            listening = true
        } else {
            steady = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.advanceSteadily() }
            }
        }
    }

    private func hear(_ text: String) {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        heard = words.suffix(4).joined(separator: " ")
        let moved = follower.hear(text)
        Self.log.debug("Heard \(text.suffix(80), privacy: .private) → word \(self.follower.current) moved=\(moved)")
        if follower.finished { pause() }
    }

    private var steadyCarry = 0.0
    private func advanceSteadily() {
        guard running, !(hovering && pauseOnHover) else { return }
        steadyCarry += speed * 0.05
        guard steadyCarry >= 1 else { return }
        steadyCarry -= 1
        follower.jump(to: follower.current + 1)
        if follower.finished { pause() }
    }

    /// A setting as this build saved it last time.
    nonisolated private static func value<T>(_ key: String, _ fallback: T) -> T {
        UserDefaults.standard.object(forKey: "Teleprompter." + key) as? T ?? fallback
    }
}
