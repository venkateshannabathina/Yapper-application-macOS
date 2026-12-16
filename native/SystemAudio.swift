import AVFoundation
import CoreAudio
import os

/// Records what this Mac is playing (the other side of a call, a video) so a dictation can hear it
/// along with the microphone. Settings → Voice → "Also record this Mac's audio".
///
/// Uses a Core Audio process tap (macOS 14.2 and later): it asks only for "System Audio Recording"
/// permission (NSAudioCaptureUsageDescription), not screen recording. Yapper's own sounds are
/// left out. Nothing is kept here: samples go straight to the mixer.
@available(macOS 14.2, *)
final class SystemAudioTap {
    /// Called on the tap's queue with mono samples at `sampleRate`.
    private let receive: (UnsafeBufferPointer<Float>, Double) -> Void
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "studio.yapper.local.system-audio", qos: .userInteractive)
    private static let log = Logger(subsystem: "studio.yapper.local", category: "SystemAudio")

    init(receive: @escaping (UnsafeBufferPointer<Float>, Double) -> Void) { self.receive = receive }

    /// False when macOS refused (permission not given) or there is no output device.
    func start() -> Bool {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcess.map { [$0] } ?? [])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr, tapID != kAudioObjectUnknown else {
            Self.log.notice("System audio tap refused (permission not given?)")
            return false
        }
        guard let outputUID = Self.defaultOutputUID() else { stop(); return false }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Yapper system audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID) == noErr else {
            Self.log.error("Could not make the system audio device"); stop(); return false
        }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format) == noErr, format.mSampleRate > 0 else { stop(); return false }
        let rate = format.mSampleRate
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let channels = max(1, Int(format.mChannelsPerFrame))
        let receive = self.receive
        var mono: [Float] = []
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, let data = first.mData else { return }
            if interleaved {
                let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels)
                let p = data.assumingMemoryBound(to: Float.self)
                if mono.count < frames { mono = [Float](repeating: 0, count: frames) }
                for f in 0..<frames {
                    var sum: Float = 0
                    for c in 0..<channels { sum += p[f * channels + c] }
                    mono[f] = sum / Float(channels)
                }
                mono.withUnsafeBufferPointer { receive(UnsafeBufferPointer(rebasing: $0[0..<frames]), rate) }
            } else {
                let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                if mono.count < frames { mono = [Float](repeating: 0, count: frames) }
                for f in 0..<frames { mono[f] = 0 }
                for buffer in buffers {
                    guard let d = buffer.mData else { continue }
                    let p = d.assumingMemoryBound(to: Float.self)
                    for f in 0..<min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) { mono[f] += p[f] }
                }
                let scale = 1 / Float(buffers.count)
                for f in 0..<frames { mono[f] *= scale }
                mono.withUnsafeBufferPointer { receive(UnsafeBufferPointer(rebasing: $0[0..<frames]), rate) }
            }
        }
        guard status == noErr, procID != nil, AudioDeviceStart(aggregateID, procID) == noErr else {
            Self.log.error("System audio could not start"); stop(); return false
        }
        Self.log.notice("Recording this Mac's audio too")
        return true
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID { AudioDeviceStop(aggregateID, procID); AudioDeviceDestroyIOProcID(aggregateID, procID) }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil; aggregateID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown)
        queue.sync {}
    }

    deinit { stop() }

    /// Yapper's own audio object, so its chimes and read-aloud answers stay out of the recording.
    private static var ownProcess: AudioObjectID? {
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputUID() -> String? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }
}

/// Mixes this Mac's audio into the microphone's buffers. The microphone keeps time: each mic
/// buffer takes as many system samples as it has frames, resampled to the mic's rate, so the
/// two stay together however their clocks drift.
final class SystemAudioMixer {
    private let lock = NSLock()
    private var pending: [Float] = []
    /// Resampler state: the rate pending is at, and where between input samples we are.
    private var targetRate: Double = 0
    private var position: Double = 0
    private var last: Float = 0
    /// Never more than this much waits, so a stall can't put the call audio behind the voice.
    private let maxSeconds = 0.4
    /// The other side of a call comes in quieter than your own voice at the mic.
    var gain: Float = 1.0

    /// From the tap: mono samples at `rate`.
    func push(_ samples: UnsafeBufferPointer<Float>, rate: Double) {
        lock.lock(); defer { lock.unlock() }
        guard targetRate > 0 else { return }   // no mic buffer yet: nothing to line up with
        let step = rate / targetRate
        for s in samples {
            // Linear resampling from `rate` to the mic's rate.
            while position < 1 {
                pending.append(last + (s - last) * Float(position))
                position += step
            }
            position -= 1
            last = s
        }
        let cap = Int(maxSeconds * targetRate)
        if pending.count > cap { pending.removeFirst(pending.count - cap) }
    }

    /// Adds the waiting system audio into `buffer` (float, non-interleaved), in place.
    func mix(into buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        lock.lock()
        if targetRate != buffer.format.sampleRate { targetRate = buffer.format.sampleRate; pending.removeAll(); position = 0 }
        let take = min(frames, pending.count)
        let system = Array(pending.prefix(take))
        pending.removeFirst(take)
        lock.unlock()
        guard take > 0 else { return }
        for c in 0..<Int(buffer.format.channelCount) {
            let p = channels[c]
            for i in 0..<take { p[i] = max(-1, min(1, p[i] + system[i] * gain)) }
        }
    }
}
