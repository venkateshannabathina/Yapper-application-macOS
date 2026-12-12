import SwiftUI

/// Hold to talk, Hands-free and Live, each with only its own settings (HANDS_FREE_AND_LIVE.md).
struct ModesPage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @EnvironmentObject private var model: FlowModel
    /// The sound output, if it's earphones; Live needs them.
    @State private var earphones: AudioOutput?
    @State private var earphonesElsewhere = false

    private var busy: Bool { model.recording || model.waiting }
    @State private var learning = false
    @State private var learned: String?

    /// Which earphones are connected and which of their buttons dictates.
    private var earphonesHint: String {
        if learning { return "Press or tap your earphones now." }
        if let learned { return learned }
        guard let name = BluetoothEarbuds.connectedName() else {
            return "Connect earphones, then click Learn."
        }
        return "\(name): \(model.earbudGesture.label) talks in Live."
    }

    private func learn() {
        learning = true; learned = nil
        model.onLearnEarbuds { gesture in
            learning = false
            if let gesture {
                model.setSetting("earbudGesture", gesture.rawValue)
                learned = "Learned: \(gesture.label)."
            } else {
                learned = BluetoothEarbuds.connectedName() == nil
                    ? "No earphones found."
                    : "Nothing came through. Try again."
            }
        }
    }

    private func names(_ list: [ShortcutBinding]) -> String {
        list.isEmpty ? "none" : list.map { $0.isFn ? "Fn" : $0.display }.joined(separator: " / ")
    }
    /// "Hold Fn to talk · double-tap Fn or press ⌃⌥ for hands-free", from Yapper's saved shortcuts.
    private var shortcutHint: String {
        let config = model.shortcutConfig
        let hold = names(config.hold)
        return "Hold \(hold) to talk. Double-tap \(hold) for hands-free."
    }
    private var liveHint: String {
        if model.liveOn {
            return "On. Double-tap your earbuds to talk."
        }
        if earphones != nil { return "Press Control + Option twice to turn it on." }
        return earphonesElsewhere ? "Choose your earphones as the sound output." : "Needs earphones."
    }
    private func refreshEarphones() {
        earphones = Earphones.current()
        earphonesElsewhere = earphones == nil && Earphones.anyConnected()
    }

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Modes") {
            SettingsCard(label: "Dictate") {
                SettingsRow(title: "Shortcuts", hint: shortcutHint) {
                    Button("Change", action: model.editShortcuts)
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy)
                }
                SettingsRow(title: "Recording bar",
                            hint: "Show the pill while you dictate.") {
                    Toggle("Recording bar", isOn: Binding(get: { model.showBar },
                                                          set: { model.setSetting("showBar", $0) }))
                        .labelsHidden().toggleStyle(.switch)
                }
            }

            SettingsCard(label: "Hands-free") {
                SettingsRow(title: "Stop after silence",
                            hint: "Stops by itself when you go quiet.") {
                    Picker("Stop after silence", selection: $settings.silenceStop) {
                        ForEach(YapperSettingsStore.SilenceStop.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }

            SettingsCard(label: "Live dictate") {
                SettingsRow(title: "Live dictate", hint: liveHint) {
                    Toggle("Live dictate", isOn: Binding(get: { model.liveOn }, set: { _ in model.toggleLive(); refreshEarphones() }))
                        .labelsHidden().toggleStyle(.switch)
                        .disabled(!model.liveOn && earphones == nil)
                }
                SettingsRow(title: "Double-tap earbuds",
                            hint: "Use your earbuds to talk in Live.") {
                    Toggle("Double-tap earbuds", isOn: Binding(get: { model.bluetoothEarbudsEnabled },
                                                               set: { model.setSetting("bluetoothEarbudsEnabled", $0) }))
                        .labelsHidden().toggleStyle(.switch)
                        .disabled(busy)
                }
                SettingsRow(title: "Earphone button", hint: earphonesHint) {
                    Button(learning ? "Listening…" : "Learn", action: learn)
                        .buttonStyle(SoftButtonStyle())
                        .disabled(busy || learning || !model.bluetoothEarbudsEnabled)
                }
                SettingsRow(title: "Send automatically",
                            hint: "Sends the message for you.") {
                    Toggle("Send automatically", isOn: $settings.autoSend)
                        .labelsHidden().toggleStyle(.switch)
                }
                SettingsRow(title: "Send with",
                            hint: "Most apps use Return.") {
                    Picker("Send with", selection: $settings.sendKey) {
                        ForEach(YapperSettingsStore.SendKey.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(!settings.autoSend)
                }
            }
        }
        .onAppear(perform: refreshEarphones)
        .onChange(of: model.liveOn) { _, _ in refreshEarphones() }
        // Earphones plugged in or put away while this page is open.
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refreshEarphones() }
        .onDisappear { if learning { model.onCancelEarbudLearning() } }
        // Yapper's real editor: editShortcuts() suspends live shortcuts and opens this;
        // endShortcutEditing() restores them if the user closes without saving.
        .sheet(isPresented: $model.shortcutEditorOpen, onDismiss: model.endShortcutEditing) {
            ShortcutsSheet(model: model)
        }
    }
}
