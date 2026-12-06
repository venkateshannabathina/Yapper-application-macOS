import AppKit
import CoreAudio

// The island's notices: what each one says, and which notice the pill shows when (NoticeQueue).
@main struct IslandNoticeCheck {
    static func main() {
        _ = NSApplication.shared
        let buds = AudioOutput(id: 1, uid: "buds", name: "headsu", transport: kAudioDeviceTransportTypeBluetooth)
        let speakers = AudioOutput(id: 2, uid: "speakers", name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn)
        let device = IslandNotice.device(.connected(buds, movedFrom: speakers), undo: { _ in })
        let plain = IslandNotice.device(.connected(buds, movedFrom: nil), undo: { _ in })
        let liveOn = IslandNotice.live(.on(buds, earbudTaps: true), useEarphones: { _ in })
        let liveOff = IslandNotice.live(.off, useEarphones: { _ in })
        let needsOutput = IslandNotice.live(.needsOutput(buds, current: speakers), useEarphones: { _ in })

        // Wording, and which Figma banner each notice copies.
        if case .moved(_, let line, let undo) = device.layout {
            // The sound moved to the earphones as they connected: "Moved to iPhone", ↩ back to the speakers.
            assert(line == "Moved to headsu")
            assert((undo == nil) == !AudioOutputs.all().contains { $0.uid == speakers.uid })
        } else { assertionFailure("connect with a sound move copies Moved to iPhone") }
        if case .device(_, false, "Connected", "headsu", .check) = plain.layout {} else { assertionFailure("plain connect shows the check") }
        let charged = IslandNotice.device(.connected(buds, movedFrom: nil), battery: 75, undo: { _ in })
        if case .device(_, _, _, _, .battery(75)) = charged.layout {} else { assertionFailure("battery shows the ring") }
        assert(charged.animated && !plain.animated && charged.announcement.contains("75 percent"))
        if case .device(_, true, "Disconnected", "headsu", .none) = IslandNotice.device(.disconnected(buds, nowOn: speakers), undo: { _ in }).layout {}
        else { assertionFailure("disconnect is the dimmed device banner without an end") }
        if case .live(true, "Live dictate on", "Double-tap headsu to talk", _) = liveOn.layout {} else { assertionFailure("Live on") }
        if case .live(false, "Live dictate off", _, _) = liveOff.layout {} else { assertionFailure("Live off") }
        // The X on "Live dictate on" turns it off; it is Figma's 52.2 pt X button from "Timer".
        var stopped = false
        let stoppable = IslandNotice.live(.on(buds, earbudTaps: true), useEarphones: { _ in }, stopLive: { stopped = true })
        assert(stoppable.buttonLabel == "Turn off Live dictate" && liveOn.buttonLabel == nil)
        stoppable.buttonAction?()
        assert(stopped)
        assert(liveOn.priority == 1 && device.priority == 0)
        assert(liveOff.duration == 3.2 && liveOff.buttonLabel == nil)
        assert(needsOutput.buttonLabel == "Switch" && needsOutput.duration == 5 && needsOutput.title == "headsu")
        let none = IslandNotice.live(.needsEarphones, useEarphones: { _ in })
        assert(none.buttonLabel == nil && none.caption == "Live dictate" && none.title == "Earphones required")
        assert(needsOutput.caption == "Earphones required")

        // The bubble is Figma's 367 × 86 banner at 30/38, so the pill grows exactly as the island does.
        let scale = 30.0 / 38.0
        assert(abs(IslandNotice.size.width - 367 * scale) < 0.001 && abs(IslandNotice.size.height - 86 * scale) < 0.001)
        assert(abs(IslandNotice.size.height / 30 - 86.0 / 38) < 0.0001)
        let bubble = NSRect(origin: .zero, size: IslandNotice.size)
        // Figma's buttons: "Unmute" 79 × 34 at (264, 26); ↩ 70 × 34 at (276, 26).
        let button = needsOutput.buttonRect(in: bubble)!
        assert(abs(button.minX - 264 * scale) < 0.001 && abs(button.width - 79 * scale) < 0.001)
        assert(abs(button.maxY - (86 - 26) * scale) < 0.001 && abs(button.height - 34 * scale) < 0.001)
        let undo = IslandNotice(layout: .moved(symbol: "laptopcomputer", line: "Moved to MacBook Air Speakers", undo: {}), announcement: "")
        let back = undo.buttonRect(in: bubble)!
        assert(abs(back.minX - 276 * scale) < 0.001 && abs(back.width - 70 * scale) < 0.001 && undo.buttonLabel == "Switch back")
        assert(liveOff.buttonRect(in: bubble) == nil && plain.buttonRect(in: bubble) == nil)
        let x = stoppable.buttonRect(in: bubble)!
        assert(abs(x.width - 52.16 * scale) < 0.001 && abs(x.maxX - (323.3 + 26.08) * scale) < 0.001)
        // A sound move whose old output is gone has nothing to switch back to.
        let moved = IslandNotice.device(.soundMoved(from: AudioOutput(id: 9, uid: "gone", name: "Gone", transport: kAudioDeviceTransportTypeBluetooth), to: speakers), undo: { _ in })
        assert(moved.buttonLabel == nil && moved.title == "Moved to MacBook Air Speakers")

        // Earphone battery, from System Information's Bluetooth report.
        let report = """
        {"SPBluetoothDataType":[{"device_connected":[
          {"Ladislav’s AirPods":{"device_batteryLevelLeft":"80 %","device_batteryLevelRight":"75 %","device_batteryLevelCase":"40 %"}},
          {"Studio Buds":{"device_batteryLevelMain":"62%"}},
          {"headsu":{"device_minorType":"Headset"}}],
          "device_not_connected":[{"Old Buds":{"device_batteryLevelMain":"10%"}}]}]}
        """.data(using: .utf8)!
        assert(EarphoneBattery.level(in: report, named: "Ladislav’s AirPods") == 75)
        assert(EarphoneBattery.level(in: report, named: "Studio Buds") == 62)
        assert(EarphoneBattery.level(in: report, named: "headsu") == nil)
        assert(EarphoneBattery.level(in: report, named: "Old Buds") == nil)
        assert(EarphoneBattery.level(in: Data("not json".utf8), named: "headsu") == nil)

        // The spring opening and the content fades.
        assert(BarMotion.spring(0) == 0 && BarMotion.spring(1) == 1)
        let peak = stride(from: 0.0, through: 1, by: 0.002).map(BarMotion.spring).max()!
        assert(peak > 1.05 && peak < 1.08)
        assert(IslandNotice.contentAlpha(opening: 0) == 0 && IslandNotice.contentAlpha(opening: 0.3) == 1)
        assert(IslandNotice.contentAlpha(opening: 0.1, delay: 0) > 0)
        assert(IslandNotice.contentAlpha(folding: 0) == 1 && IslandNotice.contentAlpha(folding: 0.1) == 0)

        // The pill opens at once when it rests.
        var queue = NoticeQueue()
        assert(queue.offer(device, at: 0, free: true) == .show && queue.showing?.title == "Moved to headsu")
        // Live's notice replaces a device notice on screen; a device notice never covers Live's.
        assert(queue.offer(liveOn, at: 1, free: true) == .replace && queue.showing?.priority == 1)
        assert(queue.offer(plain, at: 1.5, free: true) == .drop && queue.showing?.priority == 1)
        assert(queue.offer(liveOff, at: 2, free: true) == .replace && queue.showing?.caption == "Live dictate off")
        queue.finish()
        assert(queue.showing == nil && queue.resume(at: 3) == nil)

        // During a recording a notice waits; only the most important one waits.
        assert(queue.offer(plain, at: 10, free: false) == .wait)
        assert(queue.offer(liveOff, at: 11, free: false) == .wait && queue.waiting?.priority == 1)
        assert(queue.offer(device, at: 12, free: false) == .drop && queue.waiting?.caption == "Live dictate off")
        assert(queue.offer(liveOn, at: 13, free: false) == .wait && queue.waiting?.caption == "Live dictate on")
        // The pill rests: the waiting notice shows, once.
        assert(queue.resume(at: 20)?.caption == "Live dictate on" && queue.showing?.caption == "Live dictate on")
        assert(queue.resume(at: 20) == nil)
        queue.finish()
        // A notice that waited too long is stale.
        assert(queue.offer(plain, at: 30, free: false) == .wait)
        assert(queue.resume(at: 30 + NoticeQueue.patience + 1) == nil && queue.showing == nil)
        // A stale waiting notice doesn't block a newer, less important one.
        assert(queue.offer(liveOff, at: 100, free: false) == .wait)
        assert(queue.offer(plain, at: 200, free: false) == .wait && queue.waiting?.priority == 0)
        // Free again with one waiting: the new notice shows and the waiting one goes.
        assert(queue.offer(device, at: 201, free: true) == .show && queue.waiting == nil)

        print("PASS island notices: Figma banners at 30/38, wording, buttons, battery, spring, show / replace / wait / drop")
    }
}
