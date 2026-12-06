import CoreAudio
import Foundation

/// A sound output as Yapper's notices describe it.
struct AudioOutput: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    /// A MacBook's built-in output with earphones in its headphone jack.
    var headphoneJack = false

    /// Set when this output is earphones (Live's rule, see Earphones.kind).
    var earphones: Earphones.Kind? {
        Earphones.kind(transport: transport, dataSource: headphoneJack ? Earphones.headphonesSource : nil, name: name)
    }
    /// The jack is "Headphones", not "MacBook Air Speakers".
    var displayName: String { transport == kAudioDeviceTransportTypeBuiltIn && headphoneJack ? "Headphones" : name }
    /// An SF Symbol for the device.
    var symbol: String {
        let n = displayName.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        switch earphones {
        case .bluetooth: return n.contains("headphone") ? "headphones" : "earbuds"
        case .wired, .usb: return "headphones"
        case nil: break
        }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return n.contains("macbook") ? "laptopcomputer" : "hifispeaker"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        default: return n.contains("display") ? "display" : "hifispeaker"
        }
    }
}

/// Every sound output and which one is playing, at one moment.
struct OutputSnapshot: Equatable {
    var outputs: [AudioOutput] = []
    var defaultUID: String?
    func output(_ uid: String?) -> AudioOutput? { uid.flatMap { u in outputs.first { $0.uid == u } } }
    var current: AudioOutput? { output(defaultUID) }
    var earphones: [AudioOutput] { outputs.filter { $0.earphones != nil } }
}

/// What changed between two snapshots, in the words of a notice.
enum DeviceEvent: Equatable {
    /// Earphones appeared; `movedFrom`: the sound came over to them from this output.
    case connected(AudioOutput, movedFrom: AudioOutput?)
    /// Earphones went away; `nowOn`: where the sound plays now.
    case disconnected(AudioOutput, nowOn: AudioOutput?)
    /// The sound output changed with no earphones coming or going. `from` is nil if it's gone.
    case soundMoved(from: AudioOutput?, to: AudioOutput)

    static func between(_ a: OutputSnapshot, _ b: OutputSnapshot) -> DeviceEvent? {
        let before = Set(a.earphones.map(\.uid)), after = Set(b.earphones.map(\.uid))
        let old = a.current, new = b.current
        // The jack keeps its device and changes source, so compare what the output is, not just its id.
        let outputChanged = new != nil && (old?.uid != new?.uid || (old?.earphones == nil) != (new?.earphones == nil))
        if let added = b.earphones.first(where: { !before.contains($0.uid) }) {
            let cameOver = outputChanged && new?.uid == added.uid
            return .connected(added, movedFrom: cameOver ? old : nil)
        }
        if let gone = a.earphones.first(where: { !after.contains($0.uid) }) {
            return .disconnected(gone, nowOn: outputChanged ? new : nil)
        }
        if outputChanged, let new { return .soundMoved(from: old, to: new) }
        return nil
    }

    /// macOS often adds a device and switches the sound to it a moment apart. When `later`
    /// completes the story `earlier` began, the two become one notice.
    static func merge(_ earlier: DeviceEvent, _ later: DeviceEvent) -> DeviceEvent? {
        switch (earlier, later) {
        case (.connected(let device, nil), .soundMoved(let from, let to)) where to.uid == device.uid:
            return .connected(device, movedFrom: from)
        case (.disconnected(let device, nil), .soundMoved(_, let to)):
            return .disconnected(device, nowOn: to)
        default:
            return nil
        }
    }
}

/// Reads and changes the Mac's sound outputs.
enum AudioOutputs {
    static func snapshot() -> OutputSnapshot { OutputSnapshot(outputs: all(), defaultUID: defaultOutput()?.uid) }

    static func all() -> [AudioOutput] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = address(kAudioHardwarePropertyDevices), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard !ids.isEmpty, AudioObjectGetPropertyData(system, &property, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap(output)
    }

    static func defaultOutput() -> AudioOutput? {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device) == noErr else { return nil }
        return output(device)
    }

    /// Plays the Mac's sound through `id` (the same as choosing it in Control Center).
    @discardableResult static func makeDefault(_ id: AudioDeviceID) -> Bool {
        var device = id
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil,
                                          UInt32(MemoryLayout<AudioDeviceID>.size), &device) == noErr
    }

    static func output(_ id: AudioDeviceID) -> AudioOutput? {
        guard id != 0, hasOutput(id), let uid = string(id, kAudioDevicePropertyDeviceUID),
              // macOS's private wrapper around the default devices (made by AVAudioEngine) isn't a real output.
              !uid.hasPrefix("CADefaultDeviceAggregate"),
              let transport = uint32(id, kAudioDevicePropertyTransportType) else { return nil }
        let source = uint32(id, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput)
        return AudioOutput(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Sound output",
                           transport: transport, headphoneJack: source == Earphones.headphonesSource)
    }

    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var property = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput), bytes = UInt32(0)
        return AudioObjectGetPropertyDataSize(id, &property, 0, nil, &bytes) == noErr && bytes > 0
    }
    private static func uint32(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var property = address(selector, scope: scope), value = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(id, &property), AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector), result: Unmanaged<CFString>? = nil
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }
}

/// Tells Yapper when earphones connect or go, or the sound moves to another output.
/// Changes settle for a second before they're described, so one plug-in is one notice.
final class SoundOutputWatcher {
    var onEvent: (DeviceEvent) -> Void = { _ in }
    private var last = OutputSnapshot()
    private var recent: (event: DeviceEvent, at: Date)?
    private var pending: DispatchWorkItem?
    private var watchedSource: AudioDeviceID?
    private var running = false
    private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed() }

    func setEnabled(_ enabled: Bool) {
        guard enabled != running else { return }
        running = enabled
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var property = AudioOutputs.address(selector)
            if enabled { AudioObjectAddPropertyListenerBlock(system, &property, .main, listener) }
            else { AudioObjectRemovePropertyListenerBlock(system, &property, .main, listener) }
        }
        pending?.cancel(); pending = nil; recent = nil
        if enabled { last = AudioOutputs.snapshot() }
        watchJack(enabled ? last.current?.id : nil)
    }

    /// Earphones in the headphone jack change the built-in output's source, not the device list.
    private func watchJack(_ device: AudioDeviceID?) {
        guard device != watchedSource else { return }
        var property = AudioOutputs.address(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput)
        if let old = watchedSource { AudioObjectRemovePropertyListenerBlock(old, &property, .main, listener) }
        watchedSource = nil
        if let device, AudioObjectHasProperty(device, &property),
           AudioObjectAddPropertyListenerBlock(device, &property, .main, listener) == noErr { watchedSource = device }
    }

    private func changed() {
        guard running else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func settle() {
        let next = AudioOutputs.snapshot()
        defer { last = next; watchJack(next.current?.id) }
        guard var event = DeviceEvent.between(last, next) else { return }
        if let recent, Date().timeIntervalSince(recent.at) < 4, let merged = DeviceEvent.merge(recent.event, event) { event = merged }
        recent = (event, Date())
        onEvent(event)
    }

    deinit { setEnabled(false) }
}

/// Earphones' charge, for the "Connected" notice's ring. macOS reports it for AirPods and some
/// other headsets (in System Information's Bluetooth section); many headsets report nothing.
enum EarphoneBattery {
    /// The charge of the Bluetooth device called `name` in `system_profiler -json SPBluetoothDataType`
    /// output: its main battery, or the lower of left and right (AirPods).
    static func level(in report: Data, named name: String) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: report) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        for controller in controllers {
            for device in controller["device_connected"] as? [[String: Any]] ?? [] {
                guard let info = device[name] as? [String: Any] else { continue }
                func percent(_ key: String) -> Int? {
                    (info[key] as? String).flatMap { Int($0.filter(\.isNumber)) }
                }
                if let main = percent("device_batteryLevelMain") { return main }
                let buds = [percent("device_batteryLevelLeft"), percent("device_batteryLevelRight")].compactMap { $0 }
                return buds.min()
            }
        }
        return nil
    }

    /// Looks the charge up off the main queue and answers on it, nil after `timeout`.
    static func lookUp(_ name: String, timeout: TimeInterval = 1.5, then answer: @escaping (Int?) -> Void) {
        /// Answers once, on the main queue: the lookup or the timeout, whichever comes first.
        final class Once { var done = false }
        let once = Once()
        let reply: (Int?) -> Void = { level in
            DispatchQueue.main.async { guard !once.done else { return }; once.done = true; answer(level) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { reply(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            process.arguments = ["-json", "-detailLevel", "basic", "SPBluetoothDataType"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { reply(nil); return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            reply(level(in: data, named: name))
        }
    }
}
