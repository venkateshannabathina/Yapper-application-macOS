// The onboarding cards' order (native/OnboardingPath.swift), as people meet them.

@main struct OnboardingPathCheck {
    static func main() {
        typealias S = OB.Step

        // First run: every setup card in order, from Privacy to Done, then setup finishes.
        let first = OB.Route()
        assert(first.first == .privacy && first.last == .done)
        var step = first.first, seen: [S] = [step]
        while let next = first.next(after: step) { step = next; seen.append(next) }
        assert(seen == [.privacy, .listening, .typing, .micTest, .language, .talkKey, .holdToTalk, .handsFree, .live, .speed, .done])
        assert(first.next(after: .done) == nil)   // "Get started" finishes setup

        // No Back on Privacy: signing in is done. Back everywhere after it.
        assert(first.back(from: .privacy) == nil)
        assert(first.back(from: .listening) == .privacy)
        assert(first.back(from: .done) == .speed)

        // "Set up later" on Allow typing skips to the last card, which finishes setup.
        assert(first.later(from: .typing) == .done)
        assert(first.later(from: .listening) == .done)   // a blocked mic never traps setup

        // Opened again from the permission banner or the menu: only the two permission cards.
        let again = OB.Route(revisiting: true)
        assert(again.first == .listening && again.last == .typing)
        assert(again.next(after: .listening) == .typing)
        assert(again.next(after: .typing) == nil)   // "Done" closes setup
        assert(again.back(from: .listening) == nil)
        assert(again.later(from: .typing) == nil)   // closes setup too
        assert(again.later(from: .listening) == nil)

        // The sky video sits behind every card but sign-in, the browser wait and the keyboard.
        assert(S.allCases.filter { !$0.onSky } == [.signIn, .browser, .talkKey])

        print("PASS onboarding path: first run, Back, Set up later and revisiting hold")
    }
}
