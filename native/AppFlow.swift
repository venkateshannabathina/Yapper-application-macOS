/// Which screen fills Yapper's window. Launch, sign-in, sign-out and finishing setup all
/// go through `AppFlow.screen`, so the rules live in one place (tests/app-flow-check.swift):
///
/// 1. Sign-in is set up and nobody is signed in → `.signIn`, the welcome page.
/// 2. First-run setup isn't finished → `.setup`, the permissions page. It shows once.
/// 3. Otherwise → `.main`. A permission switched off later shows a banner in the main window
///    instead of taking it over; the banner and "Set up permissions…" open `.setup` on request.
enum AppScreen: Equatable { case signIn, setup, main }

struct AppFlow: Equatable {
    /// The website's sign-in is configured (Info.plist), so using Yapper needs an account.
    var signInRequired = false
    var signedIn = false
    /// First-run setup was finished once, by granting everything or choosing "Set up later".
    var setupDone = true
    /// The permissions page, asked for from the banner or menu.
    var setupRequested = false
    /// Development builds' "Run onboarding…": the welcome page even when signed in.
    var replayWelcome = false

    var screen: AppScreen {
        if replayWelcome || (signInRequired && !signedIn) { return .signIn }
        if !setupDone || setupRequested { return .setup }
        return .main
    }
}
