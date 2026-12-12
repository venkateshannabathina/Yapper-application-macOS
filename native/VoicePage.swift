import AVFoundation
import Speech
import SwiftUI

struct VoicePage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @EnvironmentObject private var model: FlowModel
    @State private var microphones: [MicrophoneDevice] = []
    @State private var languagesOpen = false
    @StateObject private var micTest = MicrophoneTest()
    @State private var voices: [AVSpeechSynthesisVoice] = []

    private var busy: Bool { model.recording || model.waiting }
    private var micUID: String { model.settings["microphoneUID"] as? String ?? "" }
    /// Which input an earbud double-tap would use with the current choice.
    private var earbudTapHint: String {
        guard model.bluetoothEarbudsEnabled, let mic = Microphones.earbudTapInput(preferredUID: micUID) else {
            return "Check which microphone Yapper actually hears."
        }
        return "Check which microphone Yapper actually hears. Earbud double-taps record from \(mic.name)."
    }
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
                                ? "Every way of dictating records from your earbuds. After a double-tap, just stop talking: it ends by itself after 2 seconds of quiet (a second double-tap would open Siri while the earbud mic is on)."
                                : "Auto uses your earphones' mic whenever they're connected, otherwise your Mac's mic. After an earbud double-tap, just stop talking: it ends by itself after 2 seconds of quiet.") {
                    Picker("Microphone", selection: Binding(get: { micUID },
                                                            set: { model.setSetting("microphoneUID", $0) })) {
                        Text(Microphones.resolve("").map { "Auto (\($0.name))" } ?? "Auto").tag("")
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
                SettingsRow(title: "Test microphone", hint: micTest.status ?? earbudTapHint) {
                    MicrophoneTestRow(test: micTest, uid: micUID, disabled: busy)
                }
                SettingsRow(title: "Languages",
                            hint: model.preferredLanguages.map(Languages.name).joined(separator: " · ")) {
                    Button("Change") { languagesOpen = true }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy)
                }
                SettingsRow(title: "Device notices",
                            hint: "The recording pill opens with a short notice when earphones connect or disconnect, or the sound moves to another device.") {
                    Toggle("Device notices", isOn: Binding(get: { model.deviceNotices },
                                                           set: { model.setSetting("deviceNotices", $0) }))
                        .labelsHidden().toggleStyle(.switch)
                }
                SettingsRow(title: "Start and stop sounds",
                            hint: "A soft tick when Yapper starts listening and another when it stops: your cue when you're not looking at the screen.") {
                    Toggle("Start and stop sounds", isOn: $settings.sounds)
                        .labelsHidden().toggleStyle(.switch)
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                Text("Reading voice")
                    .font(Type.sectionLabel)
                    .foregroundStyle(Ink.muted)
                    .padding(.leading, 4)
                ReadingVoiceBox(voices: voices)
            }
        }
        .onAppear { microphones = Microphones.devices(); voices = ReadingVoice.voices() }
        .onDisappear { micTest.stop() }
        .onChange(of: micUID) { _, _ in micTest.stop() }
        .onChange(of: busy) { _, nowBusy in if nowBusy { micTest.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphones = Microphones.devices()
            voices = ReadingVoice.voices()   // back from downloading a voice in System Settings
        }
        // Earbuds connected or put away while this page is open: keep the list and Auto's name current.
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
            microphones = Microphones.devices()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
            microphones = Microphones.devices()
        }
        .sheet(isPresented: $languagesOpen) { LanguagesSheet(model: model) }
    }
}

/// The voice agent summaries are read in, and how it sounds: one compact box laid out like the
/// voice panel in System Settings › Accessibility. Every change is heard at once (the sample
/// is read with it), and the box always names the voice that will actually read.
private struct ReadingVoiceBox: View {
    @Environment(YapperSettingsStore.self) private var settings
    let voices: [AVSpeechSynthesisVoice]

    var body: some View {
        VStack(spacing: 0) {
            row("Voice") { voiceMenu }
            divider
            row("Rate") {
                tuning(whole(\.readingRate), YapperSettingsStore.readingRates, step: 10,
                       low: "tortoise.fill", high: "hare.fill",
                       value: settings.readingRate == 0 ? "Normal speed" : "\(signed(settings.readingRate))%")
            }
            divider
            row("Pitch") {
                tuning(whole(\.readingPitch), YapperSettingsStore.readingPitches, step: 10,
                       low: "alternatingcurrent", high: "waveform.path",
                       value: settings.readingPitch == 0 ? "Normal pitch" : "\(signed(settings.readingPitch)) Hz")
            }
            divider
            row("Speech Volume") {
                tuning(volume, YapperSettingsStore.readingVolumes, step: 0.1,
                       low: "speaker.fill", high: "speaker.wave.3.fill",
                       value: "\(Int((settings.readingVolume * 100).rounded()))%")
            }
        }
        .padding(.horizontal, 12)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.04), lineWidth: 1))
    }

    // MARK: Voice

    /// What reads now: an Edge voice ("Ava (Edge)") or a Mac voice by its own name ("Ava (Premium)").
    private var current: String {
        switch ReadingVoice.choice(settings.readingVoice) {
        case .edge(let voice): "\(voice.name) (Edge)"
        case .mac(let voice): voice?.name ?? "None"
        }
    }

    private var voiceMenu: some View {
        Menu {
            Picker("Voice", selection: Binding(
                get: { settings.readingVoice.isEmpty ? ReadingVoice.tag(EdgeVoice.automatic) : settings.readingVoice },
                set: { choice in
                    guard choice != settings.readingVoice else { return }
                    settings.readingVoice = choice
                    preview()
                })) {
                Section("Microsoft Edge · online") {
                    ForEach(EdgeVoice.voices) { Text($0.label).tag(ReadingVoice.tag($0)) }
                }
                if !voices.isEmpty {
                    Section("On this Mac · offline") {
                        ForEach(voices, id: \.identifier) { Text(ReadingVoice.label($0)).tag($0.identifier) }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(current)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 13))
            .foregroundStyle(Ink.muted)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(isEdge ? "Edge voices are online: summaries are sent to Microsoft to be spoken. Offline, a voice on this Mac reads them."
                     : "Reads on this Mac. Nothing leaves it.")
    }

    private var isEdge: Bool {
        if case .edge = ReadingVoice.choice(settings.readingVoice) { return true }
        return false
    }

    // MARK: Tuning

    private func tuning<V: BinaryFloatingPoint>(_ binding: Binding<V>, _ range: ClosedRange<V>, step: V.Stride,
                                                low: String, high: String, value: String) -> some View
    where V.Stride: BinaryFloatingPoint {
        HStack(spacing: 8) {
            Image(systemName: low).frame(width: 20)
            Slider(value: binding, in: range, step: step) { editing in
                if !editing { preview() }   // hear the change when the slider is let go
            }
            .labelsHidden()
            .frame(width: 160)
            .help(value)
            .accessibilityValue(value)
            Image(systemName: high).frame(width: 20)
        }
        .font(.system(size: 12))
        .foregroundStyle(Ink.muted)
    }

    private func tuning(_ binding: Binding<Double>, _ range: ClosedRange<Int>, step: Double,
                        low: String, high: String, value: String) -> some View {
        tuning(binding, Double(range.lowerBound)...Double(range.upperBound), step: step, low: low, high: high, value: value)
    }

    /// A whole-number setting as a slider value; only real changes are saved.
    private func whole(_ key: ReferenceWritableKeyPath<YapperSettingsStore, Int>) -> Binding<Double> {
        Binding(get: { Double(settings[keyPath: key]) },
                set: { value in
                    let rounded = Int(value.rounded())
                    if rounded != settings[keyPath: key] { settings[keyPath: key] = rounded }
                })
    }

    private var volume: Binding<Double> {
        Binding(get: { settings.readingVolume },
                set: { value in
                    let rounded = (value * 10).rounded() / 10
                    guard rounded != settings.readingVolume else { return }
                    settings.readingVolume = rounded
                    Speaker.shared.setVolume(rounded)   // heard at once if something is being read
                })
    }

    /// Reads the sample with the settings as they are now.
    private func preview() { Speaker.shared.say(Speaker.sample(for: settings.summaryStyle)) }

    private func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }

    private func row<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13)).foregroundStyle(Ink.text)
            Spacer(minLength: 12)
            control()
        }
        .frame(height: 38)
    }

    private var divider: some View { Rectangle().fill(Ink.line).frame(height: 1) }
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
