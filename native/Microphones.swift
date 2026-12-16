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
    static func devices() -> [MicrophoneDevice] {
        AudioHardware.deviceIDs().compactMap { id in
            var input = AudioHardware.address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput), bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &input, 0, nil, &bytes) == noErr, bytes > 0,
                  let uid = AudioHardware.string(id, kAudioDevicePropertyDeviceUID), let name = AudioHardware.string(id, kAudioObjectPropertyName) else { return nil }
            // macOS's private wrapper around the default input (made by AVAudioEngine) isn't a real mic.
            guard !uid.hasPrefix("CADefaultDeviceAggregate"), !name.hasPrefix("CADefaultDeviceAggregate") else { return nil }
            return MicrophoneDevice(id: id, uid: uid, name: name, transport: AudioHardware.uint32(id, kAudioDevicePropertyTransportType) ?? 0)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private static var defaultID: AudioDeviceID? {
        var property = AudioHardware.address(kAudioHardwarePropertyDefaultInputDevice), id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr else { return nil }
        return id
    }
    /// Auto: connected earphones first (Bluetooth, then any other headset/USB mic the Mac made its
    /// default), otherwise the Mac's default input. A mic the user picked by name always wins.
    static func resolve(_ uid: String) -> MicrophoneDevice? {
        let all = devices()
        if !uid.isEmpty { return all.first { $0.uid == uid } }
        if let earphones = all.first(where: { $0.isBluetooth }) { return earphones }
        return defaultID.flatMap { d in all.first { $0.id == d } }
    }
    /// What an earbud double-tap records from: the same mic as every other trigger, or a local
    /// mic when the chosen one is missing (see Dictation.beginRecording).
    static func earbudTapInput(preferredUID: String) -> MicrophoneDevice? {
        resolve(preferredUID) ?? bluetoothGestureInput(preferredUID: preferredUID)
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
}
