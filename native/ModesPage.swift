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
        if learning { return "Press or tap your earphones the way you want to start talking in Live." }
        if let learned { return learned }
        guard let name = BluetoothEarbuds.connectedName() else {
            return "Connect Bluetooth earphones, then Learn picks up whichever button they send."
        }
        return "\(name): \(model.earbudGesture.label) starts and stops talking in Live. Earphones differ; Learn picks up yours."
    }

    private func learn() {
        learning = true; learned = nil
        model.onLearnEarbuds { gesture in
            learning = false
            if let gesture {
                model.setSetting("earbudGesture", gesture.rawValue)
                learned = "Learned: \(gesture.label) now starts and stops talking in Live."
            } else {
                learned = BluetoothEarbuds.connectedName() == nil
                    ? "No earphones found. Connect them to this Mac, then try again."
                    : "Nothing came through. Press or tap once more after choosing Learn."
            }
        }
    }

    private func names(_ list: [ShortcutBinding]) -> String {
        list.isEmpty ? "none" : list.map { $0.isFn ? "Fn" : $0.display }.joined(separator: " / ")
    }
    /// The first hands-free shortcut, for hints ("⌃⌥").
    private var handsFreeKey: String {
        model.shortcutConfig.handsFree.first.map { $0.isFn ? "Fn" : $0.display } ?? "the hands-free shortcut"
    }
    /// "Hold Fn to talk · double-tap Fn or press ⌃⌥ for hands-free", from Yapper's saved shortcuts.
    private var shortcutHint: String {
        let config = model.shortcutConfig
        let hold = names(config.hold)
        return "Hold \(hold) to talk · double-tap \(hold) or press \(names(config.handsFree)) for hands-free."
    }
    private var liveHint: String {
        if model.liveOn {
            return "On, and the pill is red. Double-tap your earbuds (or press the earphone button) to talk; answers are read in your ears. Click the pill's red button or press \(handsFreeKey) twice to turn it off."
        }
        if let earphones { return "Click the red button on the pill, or press \(handsFreeKey) twice, to turn it on. Uses \(earphones.displayName)." }
        return earphonesElsewhere ? "Earphones required: choose your earphones as the sound output."
                                  : "Earphones required. It reads answers aloud, so it never uses speakers."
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
                            hint: "Show the floating recording controls while you dictate.") {
                    Toggle("Recording bar", isOn: Binding(get: { model.showBar },
                                                          set: { model.setSetting("showBar", $0) }))
                        .labelsHidden().toggleStyle(.switch)
                }
            }

            SettingsCard(label: "Hands-free") {
                SettingsRow(title: "Stop after silence",
                            hint: "Double-tap \(names(model.shortcutConfig.hold)) or press \(handsFreeKey) to start; press either again to stop. This is a safety net if you forget to stop it.") {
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
                            hint: "While Live is on, \(model.earbudGesture.label) on your earbuds starts and stops talking. Off, it stays with your music.") {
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
                            hint: "Presses send for you once Live has pasted what you said.") {
                    Toggle("Send automatically", isOn: $settings.autoSend)
                        .labelsHidden().toggleStyle(.switch)
                }
                SettingsRow(title: "Send with",
                            hint: "Match the app you talk to. Most chats use Return; some use ⌘ Return.") {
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
