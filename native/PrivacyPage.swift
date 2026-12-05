import SwiftUI

struct PrivacyPage: View {
    @EnvironmentObject private var model: FlowModel
    @State private var confirmDelete = false

    var body: some View {
        let count = model.history.count
        SettingsPage(title: "Privacy") {
            SettingsCard {
                SettingsRow(title: "Keep history",
                            hint: model.saveHistory
                                ? "Your transcripts stay on this Mac. Nothing is uploaded."
                                : "New transcripts aren't saved anywhere.") {
                    Toggle("Keep history", isOn: Binding(get: { model.saveHistory },
                                                         set: { model.setHistory($0) }))
                        .labelsHidden().toggleStyle(.switch)
                }
                SettingsRow(title: "Delete all history",
                            hint: count == 0
                                ? "No saved transcripts on this Mac."
                                : "Permanently removes \(count) saved transcript\(count == 1 ? "" : "s") from this Mac.") {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(SoftButtonStyle(role: .destructive))
                        .disabled(count == 0)
                }
            }
            SettingsCard(label: "Permissions") {
                SettingsRow(title: model.permissionsReady ? "All permissions on" : "\(model.missingPermissions.count) of 4 off",
                            hint: model.permissionsReady
                                ? "Microphone, Speech Recognition, Accessibility and Input Monitoring."
                                : "Off: \(model.missingPermissions.joined(separator: ", ")).") {
                    Button("Review…") { model.requestSetup() }
                        .buttonStyle(SoftButtonStyle())
                }
            }
        }
        .confirmationDialog("Delete all history?", isPresented: $confirmDelete) {
            // Clears Yapper's saved transcripts; the Keep history setting stays as it is.
            Button("Delete All", role: .destructive) { model.setHistory(model.saveHistory, clear: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every saved transcript will be removed from this Mac. This can't be undone.")
        }
    }
}
