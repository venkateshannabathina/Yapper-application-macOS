import AVFoundation
import SwiftUI

struct AgentsPage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @State private var speaker = Speaker()

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Agents",
                     intro: "Talk to your AI apps by voice. Yapper sends what you say and brings back a short summary of what they did.") {
            SettingsCard(label: "Apps") {
                ForEach(YapperSettingsStore.Agent.allCases) { agent in
                    let connected = settings.isConnected(agent)
                    SettingsRow(title: agent.name,
                                hint: connected ? "Connected" : "Not connected") {
                        Button(connected ? "Disconnect" : "Connect") {
                            settings.toggleConnection(agent)
                        }
                        .buttonStyle(SoftButtonStyle())
                    }
                }
            }

            SettingsCard(label: "Replies") {
                SettingsRow(title: "Summary style",
                            hint: settings.summaryStyle == .adhd
                                ? "Result first, short bullet lines, nothing extra."
                                : "Full explanation of every step.") {
                    Picker("Summary style", selection: $settings.summaryStyle) {
                        ForEach(YapperSettingsStore.SummaryStyle.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SettingsRow(title: "Read summary aloud",
                            hint: "Live only: reads the answer in your earphones when you talked through them; stays quiet at the desk.") {
                    HStack(spacing: 8) {
                        Button {
                            speaker.speak(Speaker.sample(for: settings.summaryStyle))
                        } label: {
                            Image(systemName: speaker.isSpeaking ? "stop.fill" : "play.fill")
                                .frame(width: 14)
                        }
                        .buttonStyle(.borderless)
                        .help("Hear a sample")
                        .accessibilityLabel(speaker.isSpeaking ? "Stop sample" : "Hear a sample")
                        .disabled(settings.readAloud == .never)

                        Picker("Read summary aloud", selection: $settings.readAloud) {
                            ForEach(YapperSettingsStore.ReadAloud.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                }
            }
        }
    }
}

/// Plays the sample summary with the system voice.
@MainActor @Observable
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// Reads agent summaries aloud (see Host); one voice at a time across the app.
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()
    private(set) var isSpeaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    func speak(_ text: String) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate); return }
        synth.speak(AVSpeechUtterance(string: text))
        isSpeaking = true
    }

    /// Speaks `text`, replacing anything already being read.
    func say(_ text: String) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        synth.speak(AVSpeechUtterance(string: text))
        isSpeaking = true
    }

    func stop() { if synth.isSpeaking { synth.stopSpeaking(at: .immediate) } }

    /// A reply as one passage: the summary, then each bullet.
    static func passage(_ reply: TranscriptEntry.Reply) -> String {
        ([reply.summary] + reply.bullets.prefix(1)).map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    static func sample(for style: YapperSettingsStore.SummaryStyle) -> String {
        switch style {
        case .adhd:
            "Done. Claude fixed the login bug. Two files changed. Tests pass."
        case .detailed:
            "Claude looked into the login bug. The session token was expiring early, so it updated the refresh logic in two files and added a test. All tests now pass."
        }
    }
}
