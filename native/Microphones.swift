import AVFoundation
import CoreAudio
import AudioToolbox

struct MicrophoneDevice: Identifiable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    var isBluetooth: Bool {transport==kAudioDeviceTransportTypeBluetooth || transport==kAudioDeviceTransportTypeBluetoothLE}
}

enum Microphones {
    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector), result: Unmanaged<CFString>? = nil
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }
    private static func transport(_ id: AudioDeviceID) -> UInt32 {
        var property=address(kAudioDevicePropertyTransportType), value:UInt32=0
        var size=UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id,&property,0,nil,&size,&value)==noErr else{return 0}
        return value
    }
    static func devices() -> [MicrophoneDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard !ids.isEmpty, AudioObjectGetPropertyData(system, &property, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var input = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput), bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &input, 0, nil, &bytes) == noErr, bytes > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID), let name = string(id, kAudioObjectPropertyName) else { return nil }
            // macOS's private wrapper around the default input (made by AVAudioEngine) isn't a real mic.
            guard !uid.hasPrefix("CADefaultDeviceAggregate"), !name.hasPrefix("CADefaultDeviceAggregate") else { return nil }
            return MicrophoneDevice(id: id, uid: uid, name: name, transport:transport(id))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private static var defaultID: AudioDeviceID? {
        var property = address(kAudioHardwarePropertyDefaultInputDevice), id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr else { return nil }
        return id
    }
    static var defaultName: String? {defaultID.flatMap{string($0,kAudioObjectPropertyName)}}
    /// True when `uid` names a connected Bluetooth microphone (false for Auto / "").
    static func isBluetooth(_ uid: String) -> Bool {
        !uid.isEmpty && devices().first { $0.uid == uid }?.isBluetooth == true
    }
    /// The device an engine's input is actually reading from right now.
    static func current(on input: AVAudioInputNode) -> MicrophoneDevice? {
        guard let unit = input.audioUnit else { return nil }
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size) == noErr else { return nil }
        let all = devices()
        // With Auto the engine reads through a hidden aggregate of the default input; report that input.
        return all.first { $0.id == id } ?? defaultID.flatMap { d in all.first { $0.id == d } }
    }
    /// Auto: connected earphones first (Bluetooth, then any other headset/USB mic the Mac made its
    /// default), otherwise the Mac's default input. A mic the user picked by name always wins.
    static func resolve(_ uid: String) -> MicrophoneDevice? {
        let all = devices()
        if !uid.isEmpty { return all.first { $0.uid == uid } }
        if let earphones = all.first(where: { $0.isBluetooth }) { return earphones }
        return defaultID.flatMap { d in all.first { $0.id == d } }
    }
    /// What an earbud double-tap records from with this setting (see Dictation.beginRecording).
    static func earbudTapInput(preferredUID: String) -> MicrophoneDevice? {
        let chosen = resolve(preferredUID)
        return chosen?.isBluetooth == true ? chosen : bluetoothGestureInput(preferredUID: preferredUID)
    }

    /// Opening a Bluetooth microphone switches classic headsets into HFP,
    /// where the next gesture may invoke Siri instead of sending Play/Pause.
    static func bluetoothGestureInput(preferredUID:String)->MicrophoneDevice? {
        bluetoothGestureInput(preferredUID:preferredUID,devices:devices(),defaultID:defaultID)
    }

    static func bluetoothGestureInput(preferredUID:String,devices:[MicrophoneDevice],defaultID:AudioDeviceID?)->MicrophoneDevice? {
        let local=devices.filter{!$0.isBluetooth}
        if !preferredUID.isEmpty,let preferred=local.first(where:{$0.uid==preferredUID}){return preferred}
        if preferredUID.isEmpty,let defaultID,let standard=local.first(where:{$0.id==defaultID}){return standard}
        return local.first(where:{$0.transport==kAudioDeviceTransportTypeBuiltIn}) ?? local.first
    }
    /// Select an input on this engine only; never change the Mac's default input.
    static func select(_ uid: String, on input: AVAudioInputNode) -> Bool {
        if uid.isEmpty { return true }
        guard let device = devices().first(where: { $0.uid == uid }), let unit = input.audioUnit else { return false }
        var id = device.id
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }
}
