import SwiftUI

/// Settings → Account: who is signed in, and signing out. Signing out takes the window back to
/// the sign-in page by itself (AppFlow); this page only calls Account.
struct AccountPage: View {
    @ObservedObject private var account = Account.shared
    @State private var confirmSignOut = false

    var body: some View {
        SettingsPage(title: "Account") {
            if account.signedIn {
                SettingsCard {
                    SettingsRow(title: displayName, hint: account.user?.email.flatMap { $0 == displayName ? nil : $0 }) {
                        Text(initial)
                            .font(Type.ui(13, .semibold))
                            .foregroundStyle(Ink.text)
                            .frame(width: 32, height: 32)
                            .background(Ink.control, in: Circle())
                            .accessibilityHidden(true)
                    }
                    SettingsRow(title: "Sign out", hint: "Your dictation history stays on this Mac.") {
                        Button("Sign Out…") { confirmSignOut = true }
                            .buttonStyle(SoftButtonStyle())
                    }
                }
            } else {
                SettingsCard {
                    SettingsRow(title: "Not signed in",
                                hint: account.configured ? "Sign in on Yapper's website, in your browser."
                                                         : "Sign-in isn't set up in this build.") {
                        Button("Sign In") { account.signIn() }
                            .buttonStyle(SoftButtonStyle())
                            .disabled(!account.configured)
                    }
                }
            }
        }
        .confirmationDialog("Sign out of Yapper?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { account.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll need to sign in again to use Yapper. Your dictation history stays on this Mac.")
        }
    }

    private var displayName: String { account.user?.name ?? account.user?.email ?? "Signed in" }
    private var initial: String { displayName.first.map { String($0).uppercased() } ?? "?" }
}
