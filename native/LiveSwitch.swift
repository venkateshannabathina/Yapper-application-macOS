import Foundation
import os

/// Live's switch: it turns on only while earphones play the sound, decides which inputs belong
/// to Yapper (the earbud gesture and the wired earphone button), and turns itself off when the
/// earphones go. Dictation runs the recordings; this owns only the switch. All on the main queue.
final class LiveSwitch {
    /// Live is on. Off at every launch.
    private(set) var isOn = false
    /// False while setup or the shortcut editor fills the window: Live's buttons are released.
    private var allowed = false
    /// Settings → Modes → Double-tap earbuds.
    private var earbudTaps = true
    /// Settings is learning which command the earbuds send.
    private var learning = false
    /// The earphones Live turned on with, to name them if they disconnect.
    private var device: AudioOutput?
    private var watch: Timer?
    private var missing = 0
    private let log = Logger(subsystem: "studio.yapper.local", category: "DictationAudio")

    // The Mac's sound outputs. Tests replace them.
    /// The earphones the sound plays through now, if it does.
    var earphones: () -> AudioOutput? = { Earphones.current() }
    /// Whether any earphones are connected, playing or not.
    var anyEarphones: () -> Bool = { Earphones.anyConnected() }
    /// Why Live can't turn on: earphones connected but not playing the sound, or none at all.
    var refusal: () -> LiveNotice = {
        Earphones.connected().first.map { .needsOutput($0, current: AudioOutputs.defaultOutput()) } ?? .needsEarphones
    }

    // What Live does to the rest of Yapper (Dictation sets these).
    /// Whether the earbud gesture and the wired earphone button go to Yapper.
    var inputs: (_ earbuds: Bool, _ headset: Bool) -> Void = { _, _ in }
    /// Plays one of macOS's alert sounds.
    var chime: (String) -> Void = { _ in }
    /// Live is about to turn off: a Live recording under way is dropped, not sent half-said.
    var willTurnOff: () -> Void = {}
    /// The earphones went: a Live recording keeps what was said so far.
    var earphonesGone: () -> Void = {}
    /// Live turned on or off, with the notice the pill shows.
    var changed: (Bool, LiveNotice) -> Void = { _, _ in }
    /// Live couldn't turn on, and why.
    var refused: (LiveNotice) -> Void = { _ in }

    /// `allowed`: the main window is showing. `earbudTaps`: Settings → Modes → Double-tap earbuds.
    func setInputs(allowed: Bool, earbudTaps: Bool) {
        self.allowed = allowed; self.earbudTaps = earbudTaps
        applyInputs()
    }
    /// While Settings learns the earbud gesture, the earbuds are listened to even with Live off.
    func setLearning(_ on: Bool) { learning = on; applyInputs() }

    func toggle() { if isOn { set(false, notice: .off) } else { turnOn() } }
    /// The X on the "Live dictate on" notice.
    func turnOff() { if isOn { set(false, notice: .off) } }
    /// Turns Live on if the sound plays through earphones; otherwise says why it can't.
    func turnOn() {
        guard allowed, !isOn else { return }
        guard let earphones = earphones() else {
            chime("Basso")
            refused(refusal())
            return
        }
        log.notice("Live on with \(earphones.name, privacy: .public)")
        device = earphones
        set(true, notice: .on(earphones, earbudTaps: earbudTaps))
    }

    /// One earphone check; the watch runs it every second while Live is on. Two misses in a
    /// row end Live, so a momentary route change doesn't.
    func checkEarphones() {
        guard isOn else { return }
        if anyEarphones() { missing = 0; return }
        missing += 1
        guard missing >= 2 else { return }
        earphonesGone()
        set(false, notice: .offDisconnected(device))
    }

    /// The earbud gesture and the wired earphone button belong to Yapper only while Live is on
    /// (or for a moment while Settings learns the gesture); otherwise they keep controlling music.
    private func applyInputs() {
        inputs(learning || (allowed && isOn && earbudTaps), allowed && isOn)
    }

    private func set(_ on: Bool, notice: LiveNotice) {
        guard on != isOn else { return }
        if !on { willTurnOff() }
        isOn = on
        if !on { log.notice("Live off") }
        applyInputs()
        watchEarphones()
        chime(on ? "Glass" : "Bottle")
        changed(on, notice)
    }

    private func watchEarphones() {
        watch?.invalidate(); watch = nil; missing = 0
        guard isOn else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkEarphones() }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    deinit { watch?.invalidate() }
}
