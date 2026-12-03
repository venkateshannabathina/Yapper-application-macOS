import SwiftUI

struct PrivacyPage: View {
    @Environment(YapperSettingsStore.self) private var settings
    @State private var confirmDelete = false

    var body: some View {
        @Bindable var settings = settings
        SettingsPage(title: "Privacy") {
            SettingsCard {
                SettingsRow(title: "Keep history",
                            hint: settings.keepHistory
                                ? "Your transcripts stay on this Mac. Nothing is uploaded."
                                : "New transcripts aren't saved anywhere.") {
                    Toggle("Keep history", isOn: $settings.keepHistory)
                        .labelsHidden().toggleStyle(.switch)
                }
                SettingsRow(title: "Delete all history",
                            hint: "Permanently removes every saved transcript from this Mac.") {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(SoftButtonStyle(role: .destructive))
                }
            }
        }
        .confirmationDialog("Delete all history?", isPresented: $confirmDelete) {
            Button("Delete All", role: .destructive) { settings.deleteAllHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every saved transcript will be removed from this Mac. This can't be undone.")
        }
    }
}
