import SwiftUI

struct ModesPage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @State private var showShortcuts = false

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Modes") {
            SettingsCard(label: "Dictate") {
                SettingsRow(title: "Shortcuts",
                            hint: "Hold \(settings.holdSummary) to talk · tap \(settings.handsFreeSummary) for hands-free.") {
                    Button("Change") { showShortcuts = true }
                        .buttonStyle(SoftButtonStyle())
                }
            }

            SettingsCard(label: "Hands-free") {
                SettingsRow(title: "Double-tap earbuds",
                            hint: "Double-tap to start listening, double-tap again to stop.") {
                    Toggle("Double-tap earbuds", isOn: $settings.earbudDoubleTap)
                        .labelsHidden().toggleStyle(.switch)
                }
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
        .sheet(isPresented: $showShortcuts) {
            ShortcutsSheet().environment(settings)
        }
    }
}
