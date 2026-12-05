// The window's screen rules (native/AppFlow.swift), as people meet them.

@main struct AppFlowCheck {
    static func main() {
        func flow(_ edit: (inout AppFlow) -> Void) -> AppFlow { var f = AppFlow(); edit(&f); return f }

        // A returning user goes straight to the main window, whatever their permissions are now:
        // permissions aren't part of the rules, so setup never reopens on launch by itself.
        assert(flow { $0.signInRequired = true; $0.signedIn = true }.screen == .main)
        assert(AppFlow().screen == .main)   // a build without sign-in

        // Signed out: the sign-in page, before anything else.
        assert(flow { $0.signInRequired = true }.screen == .signIn)
        assert(flow { $0.signInRequired = true; $0.setupDone = false }.screen == .signIn)
        assert(flow { $0.signInRequired = true; $0.setupRequested = true }.screen == .signIn)
        // Builds without sign-in never show it.
        assert(flow { $0.setupDone = false }.screen == .setup)

        // First run: sign in, then setup once, then the main window.
        var first = flow { $0.signInRequired = true; $0.setupDone = false }
        assert(first.screen == .signIn)
        first.signedIn = true
        assert(first.screen == .setup)
        first.setupDone = true   // Continue or "Set up later"
        assert(first.screen == .main)

        // Asked for from the banner or menu: the permissions page, then back.
        var later = flow { $0.signInRequired = true; $0.signedIn = true }
        later.setupRequested = true
        assert(later.screen == .setup)
        later.setupRequested = false   // Done
        assert(later.screen == .main)

        // Signing out from anywhere returns to the sign-in page; signing back in skips setup.
        later.setupRequested = true
        later.signedIn = false
        assert(later.screen == .signIn)
        later.signedIn = true
        later.setupRequested = false
        assert(later.screen == .main)

        // Development builds' "Run onboarding…": the welcome page even when signed in, then
        // the permissions page, then back to the main window.
        var replay = flow { $0.signInRequired = true; $0.signedIn = true }
        replay.replayWelcome = true
        assert(replay.screen == .signIn)
        replay.replayWelcome = false; replay.setupRequested = true   // FlowModel.leaveWelcome
        assert(replay.screen == .setup)
        replay.setupRequested = false
        assert(replay.screen == .main)

        print("PASS app flow: sign-in, first-run setup and main window rules hold")
    }
}
