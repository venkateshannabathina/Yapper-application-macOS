import CoreAudio
import Foundation

// The two rules that keep Hands-free and Live apart: what counts as earphones, and when two
// presses of the hands-free shortcut mean "turn Live on or off".

@main struct LiveModeCheck {
    static func main() {
        // Earphones: Bluetooth, the headphone jack and USB headsets count; speakers and displays don't.
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeBluetooth, dataSource: nil, name: "AirPods Pro") == .bluetooth)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeBluetoothLE, dataSource: nil, name: "Buds") == .bluetooth)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: Earphones.headphonesSource, name: "MacBook Pro Speakers") == .wired)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: nil, name: "External Headphones") == .wired)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: 0x6973706B, name: "MacBook Pro Speakers") == nil)  // 'ispk'
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeUSB, dataSource: nil, name: "USB-C to 3.5mm Headphone Jack Adapter") == .usb)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeHDMI, dataSource: nil, name: "LG Monitor") == nil)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeDisplayPort, dataSource: nil, name: "Studio Display") == nil)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeAirPlay, dataSource: nil, name: "Living Room") == nil)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeVirtual, dataSource: nil, name: "Headphones (virtual)") == nil)
        // USB also carries speakers and displays: only a headset by name counts.
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeUSB, dataSource: nil, name: "Studio Display Speakers") == nil)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeUSB, dataSource: nil, name: "USB Audio Device") == nil)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeUSB, dataSource: nil, name: "Jabra Headset") == .usb)
        assert(Earphones.kind(transport: kAudioDeviceTransportTypeUSB, dataSource: nil, name: "EarPods") == .usb)

        // Two presses within 0.4 s from idle: a double press.
        var press = DoublePress()
        assert(!press.press(at: 10.0, canBegin: true))
        assert(press.press(at: 10.3, canBegin: false))
        // A third quick press starts over; it doesn't complete another double press.
        assert(!press.press(at: 10.5, canBegin: true))

        // Too slow: two single presses (start, then stop Hands-free).
        press = DoublePress()
        assert(!press.press(at: 20.0, canBegin: true))
        assert(!press.press(at: 20.5, canBegin: false))

        // The press that stops a Hands-free recording can't begin a double press, so a quick press
        // right after stopping is just a press.
        press = DoublePress()
        assert(!press.press(at: 30.0, canBegin: false))
        assert(!press.press(at: 30.2, canBegin: true))
        // ...but it can begin the next one.
        assert(press.press(at: 30.4, canBegin: false))

        // Exactly at the window still counts; just past it doesn't.
        press = DoublePress()
        assert(!press.press(at: 40.0, canBegin: true))
        assert(press.press(at: 40.4, canBegin: false))
        press = DoublePress()
        assert(!press.press(at: 50.0, canBegin: true))
        assert(!press.press(at: 50.41, canBegin: false))

        // Device notices: what changed between two moments.
        let speakers = AudioOutput(id: 1, uid: "speakers", name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn)
        let buds = AudioOutput(id: 2, uid: "buds", name: "headsu", transport: kAudioDeviceTransportTypeBluetooth)
        let monitor = AudioOutput(id: 3, uid: "hdmi", name: "BenQ GW2490", transport: kAudioDeviceTransportTypeHDMI)
        let jack = AudioOutput(id: 1, uid: "speakers", name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn, headphoneJack: true)
        let alone = OutputSnapshot(outputs: [speakers, monitor], defaultUID: "speakers")
        let budsIn = OutputSnapshot(outputs: [speakers, monitor, buds], defaultUID: "speakers")
        let budsPlaying = OutputSnapshot(outputs: [speakers, monitor, buds], defaultUID: "buds")
        assert(DeviceEvent.between(alone, alone) == nil)
        // Plugged in and the sound moved to them at once.
        assert(DeviceEvent.between(alone, budsPlaying) == .connected(buds, movedFrom: speakers))
        // Plugged in, sound still on the speakers.
        assert(DeviceEvent.between(alone, budsIn) == .connected(buds, movedFrom: nil))
        // ...and a moment later the sound moves: one notice, merged.
        let later = DeviceEvent.between(budsIn, budsPlaying)!
        assert(later == .soundMoved(from: speakers, to: buds))
        assert(DeviceEvent.merge(.connected(buds, movedFrom: nil), later) == .connected(buds, movedFrom: speakers))
        // Taken out: the sound falls back to the speakers.
        assert(DeviceEvent.between(budsPlaying, alone) == .disconnected(buds, nowOn: speakers))
        // Taken out while the sound was elsewhere: nothing moved.
        assert(DeviceEvent.between(budsIn, alone) == .disconnected(buds, nowOn: nil))
        // A display is not earphones: switching to it is just the sound moving.
        assert(DeviceEvent.between(alone, OutputSnapshot(outputs: [speakers, monitor], defaultUID: "hdmi")) == .soundMoved(from: speakers, to: monitor))
        // The headphone jack keeps the device and changes its source.
        let jackIn = OutputSnapshot(outputs: [jack, monitor], defaultUID: "speakers")
        assert(DeviceEvent.between(alone, jackIn) == .connected(jack, movedFrom: speakers))
        assert(DeviceEvent.between(jackIn, alone) == .disconnected(jack, nowOn: speakers))
        assert(jack.displayName == "Headphones" && jack.earphones == .wired && speakers.earphones == nil)
        // Unrelated events don't merge.
        assert(DeviceEvent.merge(.connected(buds, movedFrom: nil), .soundMoved(from: speakers, to: monitor)) == nil)

        // Fn: hold to talk, double-tap for Hands-free; a press with another key is a shortcut.
        var taps = HoldTaps()
        assert(!taps.pressed(at: 10))                    // a hold begins at once
        assert(taps.released(at: 12) == .held)           // held 2 s: a dictation
        assert(!taps.pressed(at: 12.2))                  // so the next press is a plain hold
        assert(taps.released(at: 12.35) == .tap)         // 0.15 s: a tap (its blip is dropped)
        assert(taps.pressed(at: 12.6))                   // a second press 0.25 s later: double tap
        assert(taps.released(at: 12.7) == .held)         // the double tap's own release is nothing
        assert(!taps.pressed(at: 20))
        assert(taps.released(at: 20.1) == .tap)
        assert(!taps.pressed(at: 20.6))                  // too late (0.5 s): a new hold
        assert(taps.released(at: 21.5) == .held)
        assert(!taps.pressed(at: 21.6))                  // after a hold, never a double tap
        taps.chorded()                                   // Fn-Delete: another key during the press
        assert(taps.released(at: 21.7) == .chord)        // dropped, not dictated
        assert(!taps.pressed(at: 21.9))                  // and never half of a double tap
        assert(taps.released(at: 22) == .tap)
        assert(!taps.pressed(at: 30)); taps.chorded()
        assert(taps.released(at: 33) == .held)           // a key brushed during a long dictation keeps it


        // The Live switch: on only with earphones playing, inputs only while on, off when they go.
        let airPods = AudioOutput(id: 1, uid: "buds", name: "AirPods", transport: kAudioDeviceTransportTypeBluetooth)
        var playing: AudioOutput? = nil, connected = true
        var events: [String] = [], inputs = (earbuds: false, headset: false)
        let live = LiveSwitch()
        live.earphones = { playing }; live.anyEarphones = { connected }; live.refusal = { .needsEarphones }
        live.inputs = { inputs = ($0, $1) }
        live.chime = { events.append("chime \($0)") }
        live.willTurnOff = { events.append("drop") }
        live.earphonesGone = { events.append("gone") }
        live.changed = { on, _ in events.append(on ? "on" : "off") }
        live.refused = { _ in events.append("refused") }
        live.turnOn(); assert(!live.isOn && events.isEmpty, "Not until the main window shows")
        live.setInputs(allowed: true, earbudTaps: true); assert(inputs == (false, false))
        live.turnOn(); assert(!live.isOn && events == ["chime Basso", "refused"], "No earphones playing")
        events = []; playing = airPods
        live.toggle(); assert(live.isOn && inputs == (true, true) && events == ["chime Glass", "on"])
        live.setInputs(allowed: true, earbudTaps: false); assert(inputs == (false, true), "Earbud taps off: the wired button still works")
        events = []; connected = false
        live.checkEarphones(); assert(live.isOn, "One missed check is a route change")
        connected = true; live.checkEarphones(); connected = false; live.checkEarphones(); assert(live.isOn)
        live.checkEarphones(); assert(!live.isOn && events == ["gone", "drop", "chime Bottle", "off"] && inputs == (false, false))
        live.setLearning(true); assert(inputs == (true, false), "Learning listens to the earbuds with Live off")
        live.setLearning(false); assert(inputs == (false, false))
        connected = true; live.setInputs(allowed: false, earbudTaps: true); events = []
        live.toggle(); assert(!live.isOn && events.isEmpty)

        print("PASS live mode: earphone rule, double press, Fn hold and double tap, device notices, Live switch")
    }
}
