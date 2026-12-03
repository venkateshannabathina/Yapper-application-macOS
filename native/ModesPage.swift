import SwiftUI

struct ModesPage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @EnvironmentObject private var model: FlowModel

    private var busy: Bool { model.recording || model.waiting }

    /// "Hold Fn to talk · press ⌃⌥⇧D for hands-free", from Yapper's saved shortcuts.
    private var shortcutHint: String {
        func names(_ list: [ShortcutBinding]) -> String {
            list.isEmpty ? "none" : list.map { $0.isFn ? "Fn" : $0.display }.joined(separator: " / ")
        }
        let config = model.shortcutConfig
        return "Hold \(names(config.hold)) to talk · press \(names(config.handsFree)) for hands-free."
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
                SettingsRow(title: "Double-tap earbuds",
                            hint: "Play/Pause on your earbuds starts and submits dictation.") {
                    Toggle("Double-tap earbuds", isOn: Binding(get: { model.bluetoothEarbudsEnabled },
                                                               set: { model.setSetting("bluetoothEarbudsEnabled", $0) }))
                        .labelsHidden().toggleStyle(.switch)
                        .disabled(busy)
                }
                // Not connected to dictation yet (saved locally only).
                SettingsRow(title: "Send automatically",
                            hint: "Presses send for you when you stop. You get \(settings.cancelWindow.formatted())s to cancel with another double-tap.") {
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
                SettingsRow(title: "Stop after silence",
                            hint: "A safety net if you forget to double-tap.") {
                    Picker("Stop after silence", selection: $settings.silenceStop) {
                        ForEach(YapperSettingsStore.SilenceStop.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
        }
        // Yapper's real editor: editShortcuts() suspends live shortcuts and opens this;
        // endShortcutEditing() restores them if the user closes without saving.
        .sheet(isPresented: $model.shortcutEditorOpen, onDismiss: model.endShortcutEditing) {
            ShortcutsSheet(model: model)
        }
    }
}
