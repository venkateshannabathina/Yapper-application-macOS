/// Namespace for the onboarding cards (Onboarding*.swift), so their short names (Title, Pill,
/// Step…) never meet the rest of Yapper.
enum OB {}

// The order of the onboarding cards and how Back, Continue and "Set up later" move between
// them. Kept free of AppKit so tests/onboarding-path-check.swift can run it on its own.
extension OB {
    /// The thirteen cards, in order. Cards 1–2 fill the sign-in screen, 3–13 the setup screen.
    enum Step: Int, CaseIterable, Identifiable {
        case signIn, browser, privacy, listening, typing, micTest, language, talkKey, holdToTalk, handsFree, live, speed, done
        var id: Int { rawValue }
        /// Cards whose right side is the drifting sky (sign-in and browser have the welcome video;
        /// the key card is the dark keyboard).
        var onSky: Bool { ![.signIn, .browser, .talkKey].contains(self) }
    }

    /// Moving between the setup cards (tests/onboarding-path-check.swift).
    struct Route: Equatable {
        /// Setup opened again later, from the permission banner or the menu: only the two
        /// permission cards, then back to the main window.
        var revisiting = false
        var first: Step { revisiting ? .listening : .privacy }
        var last: Step { revisiting ? .typing : .done }
        /// nil: the last card, whose button finishes setup.
        func next(after step: Step) -> Step? {
            step == last ? nil : Step(rawValue: step.rawValue + 1)
        }
        /// nil: no Back. The first setup card has none, since signing in is done (Sign Out lives in Settings).
        func back(from step: Step) -> Step? {
            step == first ? nil : Step(rawValue: step.rawValue - 1)
        }
        /// "Set up later" on Allow listening or Allow typing: the first time it skips to the last
        /// card; revisiting, it closes setup.
        func later(from step: Step) -> Step? { revisiting ? nil : .done }
    }
}
