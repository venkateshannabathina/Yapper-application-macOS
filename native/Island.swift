import AppKit

// What the island says. The island is the recording pill: RecordingBar opens it into a bubble for
// each notice, and IslandNotice.swift draws it as one of the Figma file's compact banners. Device
// notices come from SoundOutputWatcher (AudioOutputs.swift); Live's come from Dictation
// (LiveNotice in LiveMode.swift).

extension IslandNotice {
    /// Earphones came or went, or the sound moved. `battery`: the earphones' charge, when macOS
    /// reports it (EarphoneBattery). `undo` switches the sound back.
    static func device(_ event: DeviceEvent, battery: Int? = nil, undo: @escaping (AudioOutput) -> Void) -> IslandNotice {
        /// ↩ only while the old output is still there to go back to.
        func back(to old: AudioOutput?) -> (() -> Void)? {
            guard let old, AudioOutputs.all().contains(where: { $0.uid == old.uid }) else { return nil }
            return { undo(old) }
        }
        switch event {
        case .connected(let device, nil):
            return IslandNotice(layout: .device(symbol: device.symbol, dimmed: false, caption: "Connected", name: device.displayName,
                                                end: battery.map { .battery($0) } ?? .check),
                                announcement: "\(device.displayName) connected" + (battery.map { ", battery \($0) percent" } ?? ""))
        case .connected(let device, let from?):
            // macOS moved the sound to the earphones as they connected: Figma's "Moved to iPhone".
            return IslandNotice(layout: .moved(symbol: device.symbol, line: "Moved to \(device.displayName)", undo: back(to: from)),
                                announcement: "\(device.displayName) connected. Sound moved from \(from.displayName)")
        case .disconnected(let device, let now):
            return IslandNotice(layout: .device(symbol: device.symbol, dimmed: true, caption: "Disconnected", name: device.displayName, end: .none),
                                announcement: "\(device.displayName) disconnected" + (now.map { ". Sound on \($0.displayName)" } ?? ""))
        case .soundMoved(let from, let to):
            return IslandNotice(layout: .moved(symbol: to.symbol, line: "Moved to \(to.displayName)", undo: back(to: from)),
                                announcement: "Sound now on \(to.displayName)")
        }
    }

    /// Live on, off, or why it can't turn on. `useEarphones` switches the sound to them and turns Live on;
    /// `stopLive`, the X on "Live dictate on", turns it off.
    static func live(_ notice: LiveNotice, useEarphones: @escaping (AudioOutput) -> Void, stopLive: (() -> Void)? = nil) -> IslandNotice {
        switch notice {
        case .on(let device, let taps):
            let how = device.earphones == .bluetooth
                ? (taps ? "Double-tap \(device.displayName) to talk" : "Earbud taps are off in Settings")
                : "Press the earphone button to talk"
            return IslandNotice(layout: .live(on: true, caption: "Live dictate on", title: how, stop: stopLive),
                                priority: 1, announcement: "Live dictate on. \(how)")
        case .off:
            return IslandNotice(layout: .live(on: false, caption: "Live dictate off", title: "Earphones control music again", stop: nil),
                                priority: 1, announcement: "Live dictate off")
        case .offDisconnected(let device):
            let name = device?.displayName ?? "Earphones"
            return IslandNotice(layout: .live(on: false, caption: "Live dictate off", title: "\(name) disconnected", stop: nil),
                                priority: 1, announcement: "Live dictate off. \(name) disconnected")
        case .needsEarphones:
            return IslandNotice(layout: .action(symbol: "headphones", caption: "Live dictate", title: "Earphones required",
                                                button: nil, run: nil),
                                priority: 1, announcement: "Live dictate needs earphones. Connect earphones to use it")
        case .needsOutput(let device, let current):
            // Connected but the sound plays elsewhere: Figma's "SilentMode · On · Unmute", with Switch.
            let where_ = current?.displayName ?? "another output"
            return IslandNotice(layout: .action(symbol: device.symbol, caption: "Earphones required", title: device.displayName,
                                                button: "Switch", run: { useEarphones(device) }),
                                priority: 1, announcement: "Live dictate needs earphones. Sound is on \(where_). Switch to \(device.displayName)?")
        }
    }
}
