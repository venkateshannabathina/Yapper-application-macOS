import AVFoundation
import SwiftUI

struct AgentsPage: View {
    @Environment(YapperSettingsStore.self) private var settings
    private var speaker: Speaker { .shared }
    @State private var claude = ClaudeConnection.state()
    @State private var claudeNote: String?

    private var claudeHint: String {
        if let claudeNote { return claudeNote }
        switch claude {
        case .notInstalled: return "Install the Claude app to send it requests by voice."
        case .notConnected: return "Not connected. Connect so Claude reports back here when it finishes."
        case .connected: return "Connected. Claude reports back here when it finishes a request."
        case .moved: return "Yapper moved since it connected. Reconnect so Claude can report back."
        case .unreadable: return "Claude's settings file couldn't be read, so Yapper left it alone."
        }
    }

    private func toggleClaude() {
        do {
            if claude == .connected {
                try ClaudeConnection.disconnect()
                claudeNote = "Disconnected. Quit and reopen Claude to finish."
            } else {
                try ClaudeConnection.connect()
                claudeNote = "Connected. Quit and reopen Claude to finish."
            }
        } catch {
            claudeNote = error.localizedDescription
        }
        claude = ClaudeConnection.state()
    }

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Agents",
                     intro: "Talk to your AI apps by voice. Yapper sends what you say and brings back a short summary of what they did.") {
            SettingsCard(label: "Apps") {
                SettingsRow(title: "Claude", hint: claudeHint) {
                    Button(claude == .connected ? "Disconnect" : claude == .moved ? "Reconnect" : "Connect", action: toggleClaude)
                        .buttonStyle(SoftButtonStyle())
                        .disabled(claude == .notInstalled || claude == .unreadable)
                }
                ForEach(YapperSettingsStore.Agent.allCases.filter { $0 != .claude }) { agent in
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
        .onAppear { claude = ClaudeConnection.state(); claudeNote = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            claude = ClaudeConnection.state()
        }
    }
}

