import CoreAudio
import Foundation

/// How a recording was started, decided when it starts and kept to the end. Each mode has its own
/// rules (see HANDS_FREE_AND_LIVE.md); nothing else decides whether to send or read aloud.
enum DictationMode: String {
    /// Hold to talk (Fn): paste, no Return.
    case dictate
    /// The hands-free shortcut, pressed once (or the bar's ring): at the desk, paste, no Return.
    case handsFree
    /// Earbud double-tap or the wired earphone button, only while Live is on: away from the
    /// screen, sends, and the agent's answer is read in your ears.
    case live
}

/// Live needs earphones: it reads answers aloud, and through speakers the microphone would hear them.
enum Earphones {
    enum Kind: Equatable { case bluetooth, wired, usb }

    /// 'hdpn': a MacBook's built-in output when earphones are in its headphone jack.
    static let headphonesSource: UInt32 = 0x6864706E

    /// Which outputs count as earphones. HDMI, DisplayPort, AirPlay and virtual devices never do.
    static func kind(transport: UInt32, dataSource: UInt32?, name: String) -> Kind? {
        let lower = name.lowercased()
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeBuiltIn:
            // The jack shows up either as the built-in output's headphones source or as its own
            // "External Headphones" device; the built-in speakers are neither.
            return dataSource == headphonesSource || lower.contains("headphone") ? .wired : nil
        case kAudioDeviceTransportTypeUSB:
            // USB also carries speakers and displays (a Studio Display's speakers are USB), so only
            // a headset, EarPods or a headphone adapter counts.
            return ["headphone", "headset", "earphone", "earpod", "earbud", "airpods", "buds"].contains { lower.contains($0) } ? .usb : nil
        default: return nil
        }
    }

    /// The sound output, if it's earphones: where Live's answers will play.
    static func current() -> AudioOutput? { AudioOutputs.defaultOutput().flatMap { $0.earphones != nil ? $0 : nil } }

    /// Earphones connected, sound output or not.
    static func connected() -> [AudioOutput] { AudioOutputs.all().filter { $0.earphones != nil } }

    /// Live stays on through brief route changes (a Bluetooth headset switching to its microphone
    /// profile) and turns off when no earphones are left.
    static func anyConnected() -> Bool { !connected().isEmpty }
}

/// What Live tells you on the pill (Island.swift turns these into notices).
enum LiveNotice {
    /// `earbudTaps`: Settings → Modes → Double-tap earbuds.
    case on(AudioOutput, earbudTaps: Bool)
    case off
    case offDisconnected(AudioOutput?)
    case needsEarphones
    /// Earphones are connected but the sound plays elsewhere (`current`).
    case needsOutput(AudioOutput, current: AudioOutput?)
}

/// Two presses of the hands-free shortcut within `window` seconds turn Live on or off.
/// One press keeps its plain meaning (start or stop Hands-free).
struct DoublePress {
    var window: TimeInterval = 0.4
    private var first: TimeInterval?

    /// True when this press completes a double press. `canBegin`: whether this press may be the
    /// first of two. Only a press made while nothing was recording (or during a Live recording) may
    /// be; the press that stops a Hands-free recording never is.
    mutating func press(at time: TimeInterval, canBegin: Bool) -> Bool {
        if let first, time - first <= window { self.first = nil; return true }
        first = canBegin ? time : nil
        return false
    }
}

/// The hold shortcut (Fn) has two meanings: hold it to talk, or double-tap it for Hands-free.
/// Holding starts right away, with no added delay; a press shorter than `tapLength` is a tap, and
/// a second press within `window` of a tap makes it a double tap.
/// Fn (or whatever the hold shortcut is): hold it to talk, or tap it and let go for Hands-free.
/// A tap starts Hands-free at once, so there is nothing to hold; the next press stops it. A second
/// tap right after the first (the old double tap) is part of the same gesture and changes nothing.
/// A press with another key in it (Fn-Delete, Fn-arrow…) is a keyboard shortcut, not dictation.
struct HoldTaps {
    enum Release: Equatable { case held, tap, chord }
    /// Shorter than this, a press is a tap.
    var tapLength: TimeInterval = 0.3
    /// A press this soon after a tap is that tap's second half.
    var window: TimeInterval = 0.4
    /// A press with another key in it is dropped, unless it was held this long (real dictation
    /// that a stray key brushed against).
    var chordGrace: TimeInterval = 1.5
    private var down: TimeInterval?
    private var lastTap: TimeInterval?
    private var chord = false

    /// The key went down. True when it is the second press of a double tap.
    mutating func pressed(at time: TimeInterval) -> Bool {
        chord = false
        if let lastTap, time - lastTap <= window {
            self.lastTap = nil; down = nil
            return true
        }
        lastTap = nil; down = time
        return false
    }
    /// Another key went down while this one was held.
    mutating func chorded() { if down != nil { chord = true } }
    /// The key came up: a hold to stop, a tap that starts Hands-free, or a keyboard shortcut.
    mutating func released(at time: TimeInterval) -> Release {
        guard let down else { return .held }
        self.down = nil
        let length = time - down
        if chord { chord = false; return length < chordGrace ? .chord : .held }
        guard length < tapLength else { return .held }
        lastTap = time
        return .tap
    }
}
