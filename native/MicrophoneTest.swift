import AVFoundation
import Accelerate
import SwiftUI

/// Settings › Voice › Test microphone: opens the chosen input the same way dictation does and
/// reports which device is really being heard, with a live level. Nothing is recorded or kept.
final class MicrophoneTest: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var level = 0.0
    @Published private(set) var device: MicrophoneDevice?
    @Published private(set) var problem = ""
    private var microphone: LocalMicrophoneCapture?
    private var autoStop: DispatchWorkItem?

    func start(uid: String) {
        stop(); problem = ""
        // Same choice and same way of opening it as dictation, so the test shows what dictation hears.
        guard let chosen = Microphones.resolve(uid) else { problem = "The selected microphone isn't connected."; return }
        guard let capture = LocalMicrophoneCapture(uid: chosen.uid, receive: { [weak self] buffer in
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var meanSquare: Float = 0
            vDSP_measqv(samples, 1, &meanSquare, vDSP_Length(buffer.frameLength))
            let now = AudioLevelMeter.normalizedRMS(Double(sqrt(meanSquare)))
            DispatchQueue.main.async { guard let self, self.running else { return }; self.level = max(now, self.level * 0.85) }
        }), capture.start() else { problem = "The microphone couldn't start."; return }
        capture.onLost = { [weak self] in self?.stop(); self?.problem = "\(chosen.name) disconnected. Test again to use what's connected now." }
        microphone = capture
        device = chosen
        running = true
        let job = DispatchWorkItem { [weak self] in self?.stop() }
        autoStop = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: job)
    }

    func stop() {
        autoStop?.cancel(); autoStop = nil
        microphone?.stop(); microphone = nil
        running = false; level = 0
    }

    deinit { stop() }

    /// The row's hint while testing: which device is live, or why the test couldn't start.
    var status: String? {
        if running, let device { return "Hearing from \(device.name) · \(Self.kind(device)). Speak — the bar should move. Stops after 15 seconds." }
        return problem.isEmpty ? nil : problem
    }

    static func kind(_ device: MicrophoneDevice) -> String {
        switch device.transport {
        case kAudioDeviceTransportTypeBuiltIn: "Built-in (this Mac)"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "Bluetooth"
        case kAudioDeviceTransportTypeUSB: "USB"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: "Virtual"
        default: "External"
        }
    }
}

/// The row's content: a live level bar while listening, then Test / Stop.
struct MicrophoneTestRow: View {
    @ObservedObject var test: MicrophoneTest
    let uid: String
    let disabled: Bool

    var body: some View {
        HStack(spacing: 12) {
            if test.running {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule().fill(Color.green.opacity(0.85))
                            .frame(width: max(6, geo.size.width * test.level))
                            .animation(.linear(duration: 0.08), value: test.level)
                    }
                }
                .frame(width: 90, height: 6)
                .accessibilityLabel("Input level")
            }
            Button(test.running ? "Stop" : "Test") { test.running ? test.stop() : test.start(uid: uid) }
                .buttonStyle(SoftButtonStyle())
                .disabled(disabled && !test.running)
        }
    }
}
