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
                                ? "Saved only on this Mac."
                                : "Nothing is saved.") {
                    Toggle("Keep history", isOn: Binding(get: { model.saveHistory },
                                                         set: { model.setHistory($0) }))
                        .labelsHidden().toggleStyle(.switch)
                }
                SettingsRow(title: "Delete all history",
                            hint: count == 0
                                ? "Nothing saved."
                                : "Removes \(count) saved transcript\(count == 1 ? "" : "s").") {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(SoftButtonStyle(role: .destructive))
                        .disabled(count == 0)
                }
            }
            SettingsCard(label: "Permissions") {
                SettingsRow(title: model.permissionsReady ? "All permissions on" : "\(model.missingPermissions.count) of 4 off",
                            hint: model.permissionsReady
                                ? "Everything Yapper needs is on."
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
            Text("This can't be undone.")
        }
    }
}
