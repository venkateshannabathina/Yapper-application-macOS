import AVFoundation
import Speech
import SwiftUI

struct VoicePage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @EnvironmentObject private var model: FlowModel
    @State private var microphones: [MicrophoneDevice] = []
    @State private var languagesOpen = false

    private var busy: Bool { model.recording || model.waiting }
    private var micUID: String { model.settings["microphoneUID"] as? String ?? "" }
    private var selectedMicIsBluetooth: Bool {
        guard !micUID.isEmpty else { return false }
        return microphones.first { $0.uid == micUID }?.isBluetooth ?? false
    }

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Voice") {
            SettingsCard {
                SettingsRow(title: "Microphone",
                            hint: selectedMicIsBluetooth
                                ? "Earbud mics lower your audio quality while recording. Your Mac's mic sounds better; earbud taps still work."
                                : "Auto uses your Mac's microphone and keeps earbuds for listening and taps.") {
                    Picker("Microphone", selection: Binding(get: { micUID },
                                                            set: { model.setSetting("microphoneUID", $0) })) {
                        Text(Microphones.defaultName.map { "Auto (\($0))" } ?? "Auto").tag("")
                        if !microphones.isEmpty { Divider() }
                        ForEach(microphones) { mic in Text(mic.name).tag(mic.uid) }
                        if !micUID.isEmpty, !microphones.contains(where: { $0.uid == micUID }) {
                            Text("Disconnected").tag(micUID)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 220)
                    .fixedSize()
                    .disabled(busy)
                }
                SettingsRow(title: "Languages",
                            hint: model.preferredLanguages.map(Languages.name).joined(separator: " · ")) {
                    Button("Change") { languagesOpen = true }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy)
                }
                // Not connected to dictation yet (saved locally only).
                SettingsRow(title: "Start and stop sounds",
                            hint: "Your only cue in hands-free mode, when you're not looking at the screen.") {
                    Toggle("Start and stop sounds", isOn: $settings.sounds)
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        }
        .onAppear { microphones = Microphones.devices() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphones = Microphones.devices()
        }
        .sheet(isPresented: $languagesOpen) { LanguagesSheet(model: model) }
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
    @ObservedObject var model: FlowModel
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
            Text("Pick every language you speak. Yapper dictates in the first one; switch it any time.")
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
                Button("Done") {
                    // Keep the current dictation language if it's still chosen; otherwise use the first.
                    let active = chosen.contains(model.locale) ? model.locale : chosen[0]
                    model.saveLanguages(chosen, active: active)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear {
            chosen = model.preferredLanguages
            pinned = model.preferredLanguages
        }
    }
}
