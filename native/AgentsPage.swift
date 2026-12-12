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
        case .notInstalled: return "Install the Claude app first."
        case .notConnected: return "Not connected."
        case .connected: return "Connected."
        case .moved: return "Reconnect needed."
        case .unreadable: return "Couldn't read Claude's settings."
        }
    }

    private func toggleClaude() {
        do {
            if claude == .connected {
                try ClaudeConnection.disconnect()
                claudeNote = "Disconnected. Reopen Claude."
            } else {
                try ClaudeConnection.connect()
                claudeNote = "Connected. Reopen Claude."
            }
        } catch {
            claudeNote = error.localizedDescription
        }
        claude = ClaudeConnection.state()
    }

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Agents",
                     intro: "Talk to your AI apps. Yapper brings back a short summary.") {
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
                                ? "Short and to the point."
                                : "Every step explained.") {
                    Picker("Summary style", selection: $settings.summaryStyle) {
                        ForEach(YapperSettingsStore.SummaryStyle.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SettingsRow(title: "Read summary aloud",
                            hint: "Reads answers in your earphones.") {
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

