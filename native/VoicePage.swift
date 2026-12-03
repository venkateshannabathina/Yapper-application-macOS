import AVFoundation
import Speech
import SwiftUI

struct VoicePage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @State private var microphones: [Microphone] = []
    @State private var languagesOpen = false

    private var selectedMicIsBluetooth: Bool {
        guard !settings.microphoneUID.isEmpty else { return false }
        return microphones.first { $0.id == settings.microphoneUID }?.isBluetooth ?? false
    }

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Voice") {
            SettingsCard {
                SettingsRow(title: "Microphone",
                            hint: selectedMicIsBluetooth
                                ? "Earbud mics lower your audio quality while recording. Your Mac's mic sounds better; earbud taps still work."
                                : "Auto uses your Mac's microphone and keeps earbuds for listening and taps.") {
                    Picker("Microphone", selection: $settings.microphoneUID) {
                        Text("Auto").tag("")
                        if !microphones.isEmpty { Divider() }
                        ForEach(microphones) { mic in
                            Text(mic.name).tag(mic.id)
                        }
                        if !settings.microphoneUID.isEmpty,
                           !microphones.contains(where: { $0.id == settings.microphoneUID }) {
                            Text("Disconnected").tag(settings.microphoneUID)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 220)
                    .fixedSize()
                }
                SettingsRow(title: "Languages",
                            hint: settings.languages.map(Languages.name).joined(separator: " · ")) {
                    Button("Change") { languagesOpen = true }
                        .buttonStyle(SoftButtonStyle())
                }
                SettingsRow(title: "Start and stop sounds",
                            hint: "Your only cue in hands-free mode, when you're not looking at the screen.") {
                    Toggle("Start and stop sounds", isOn: $settings.sounds)
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        }
        .onAppear { microphones = Microphone.all() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in microphones = Microphone.all() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in microphones = Microphone.all() }
        .sheet(isPresented: $languagesOpen) { LanguagesSheet() }
    }
}

struct Microphone: Identifiable, Hashable {
    let id: String
    let name: String
    let isBluetooth: Bool

    static func all() -> [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                         mediaType: .audio, position: .unspecified)
            .devices
            .map { device in
                let bluetooth = device.transportType == Int32(bitPattern: 0x626C7565) // 'blue'
                return Microphone(id: device.uniqueID, name: device.localizedName, isBluetooth: bluetooth)
            }
    }
}

enum Languages {
    static func name(_ id: String) -> String {
        let canonical = id.replacingOccurrences(of: "_", with: "-")
        if canonical.hasPrefix("te") { return "Telugu (తెలుగు)" }
        if canonical.hasPrefix("ja") { return "Japanese (日本語)" }
        return Locale(identifier: "en").localizedString(forIdentifier: canonical) ?? canonical
    }

    static var available: [String] {
        let speech = SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") }
        return Array(Set(speech + ["en-US", "te-IN", "ja-JP"])).sorted { name($0) < name($1) }
    }
}

private struct LanguagesSheet: View {
    @Environment(YapperSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [String] = []
    @State private var query = ""

    /// Languages already chosen (as of opening the sheet) come first, then the rest A–Z.
    @State private var pinned: [String] = []

    private var filtered: [String] {
        let all = pinned + Languages.available.filter { !pinned.contains($0) }
        return query.isEmpty ? all : all.filter { Languages.name($0).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Languages").font(Type.ui(20, .semibold))
            Text("Pick every language you speak. Yapper listens for all of them.")
                .font(Type.rowHint).foregroundStyle(Ink.muted)
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            List(filtered, id: \.self) { lang in
                Toggle(Languages.name(lang), isOn: Binding(
                    get: { chosen.contains(lang) },
                    set: { on in
                        if on { chosen.append(lang) }
                        else if chosen.count > 1 { chosen.removeAll { $0 == lang } }
                    }))
                .toggleStyle(.checkbox)
                .disabled(chosen == [lang])
            }
            .frame(height: 240)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Done") { settings.languages = chosen; dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear {
            chosen = settings.languages
            pinned = settings.languages
        }
    }
}
