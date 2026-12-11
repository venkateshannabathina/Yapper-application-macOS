import AppKit
import SwiftUI

// The left 40% of each onboarding card, and the footer with Back and Continue.

extension OB {
    // The left 40% of every card: one centred group with the fewest words that still work.
    // Back and Continue sit in one fixed footer (bottom right, side by side, as in Apple's setup
    // screens) that stays put while the cards change. Explanations live in the clip on the right.

    struct LeftSide: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(spacing: 0) {
                switch m.step {
                case .signIn: SignInLeft(m: m)
                case .browser: BrowserLeft()
                case .privacy: PrivacyLeft(m: m)
                case .listening: ListeningLeft(m: m)
                case .typing: TypingLeft(m: m)
                case .micTest: MicTestLeft(m: m)
                case .language: LanguageLeft()
                case .talkKey: TalkKeyLeft(m: m)
                case .holdToTalk: HoldToTalkLeft(m: m)
                case .handsFree: HandsFreeLeft(m: m)
                case .live: LiveLeft()
                case .speed: SpeedLeft(m: m)
                case .done: DoneLeft(m: m)
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Tone.ink)
            .frame(maxWidth: 280)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Centred between the title bar and the footer.
            .padding(.top, 28)
            .padding(.bottom, m.step == .signIn ? 0 : Footer.height)
        }
    }

    // MARK: - The footer: Back and Continue, same place on every card

    struct Footer: View {
        @ObservedObject var m: Model
        static let height: CGFloat = 78   // 34 buttons + 22 below + room above
        var body: some View {
            HStack(spacing: 8) {
                if let later = later {
                    Button(later.title, action: later.action)
                        .buttonStyle(LinkStyle())
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                Button("Back", action: backAction)
                    .buttonStyle(Pill(kind: .secondary, width: 84))
                    .opacity(m.canGoBack ? 1 : 0)
                    .disabled(!m.canGoBack)
                Button(continueLabel, action: m.next)
                    .buttonStyle(Pill(width: 112))
                    .disabled(!canContinue)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .disabled(!shown)
            .animation(.smooth(duration: 0.3), value: m.step)
            .animation(.smooth(duration: 0.3), value: canContinue)
        }

        private var shown: Bool { m.step != .signIn }

        /// On the browser card, Back stops waiting and returns to sign-in.
        private func backAction() {
            if m.step == .browser { MainActor.assumeIsolated { Account.shared.cancelSignIn() } } else { m.back() }
        }

        private var canContinue: Bool {
            switch m.step {
            case .signIn, .browser: return false            // the browser moves the flow on by itself
            case .privacy: return m.shareData != nil
            case .listening: return m.listeningDone
            case .typing: return m.typingDone
            case .holdToTalk: return m.talk == .done
            case .handsFree: return m.free == .done
            default: return true                             // Live needs earbuds, so it never blocks
            }
        }

        // Short enough for the same 112-point button, so Back never moves.
        private var continueLabel: String {
            guard m.path.next(after: m.step) == nil else { return "Continue" }
            return m.path.revisiting ? "Done" : "Get started"
        }

        /// The quiet way past a card, bottom left, where Apple puts "Set Up Later".
        private var later: (title: String, action: () -> Void)? {
            switch m.step {
            // Listening too: a Mac whose management blocks the mic or Speech Recognition would
            // otherwise never get past this card (the main window's banner covers it later).
            case .listening where !m.listeningDone: return ("Set up later", m.setUpLater)
            case .typing where !m.typingDone: return ("Set up later", m.setUpLater)
            case .holdToTalk, .handsFree: return ("Skip", m.next)
            default: return nil
            }
        }
    }

    // MARK: - Shared parts

    private struct Title: View {
        let text: String
        init(_ text: String) { self.text = text }
        var body: some View {
            Text(text).font(Face.ui(26, .bold)).tracking(-0.5).fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct Spoken: View {
        let text: String
        init(_ text: String) { self.text = text }
        var body: some View {
            Text(text).font(Face.spoken(25)).tracking(-0.2).lineSpacing(1).fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct Line: View {
        let text: String
        var small = false
        init(_ text: String, small: Bool = false) { self.text = text; self.small = small }
        var body: some View {
            Text(text)
                .font(Face.ui(small ? 12.5 : 14))
                .foregroundStyle(Tone.muted)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Hold [fn] and say it." with the real keycap inline.
    private struct KeyLine: View {
        let before: String
        let after: String
        @ObservedObject var m: Model
        var size: CGFloat = 14
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(before)
                Keycap(label: m.talkKey.label, lit: m.keyDown, size: size)
                Text(after)
            }
            .font(Face.ui(size))
            .foregroundStyle(Tone.muted)
        }
    }

    private struct Actions<Content: View>: View {
        @ViewBuilder let content: Content
        var body: some View {
            VStack(spacing: 14) { content }.padding(.top, 28)
        }
    }

    private struct Links: View {
        let items: [(String, () -> Void)]
        var body: some View {
            HStack(spacing: 20) {
                ForEach(items.indices, id: \.self) { i in
                    Button(items[i].0, action: items[i].1).buttonStyle(LinkStyle())
                }
            }
        }
    }

    /// Two answers in one track; the picked one turns ink.
    private struct Choice: View {
        let options: [String]
        let picked: Int?
        let pick: (Int) -> Void
        var body: some View {
            HStack(spacing: 3) {
                ForEach(options.indices, id: \.self) { i in
                    Button { pick(i) } label: {
                        Text(options[i])
                            .font(Face.ui(12.5, .semibold))
                            .foregroundStyle(picked == i ? Color.white : Tone.ink)
                            .frame(width: 82, height: 30)
                            .background(Capsule().fill(picked == i ? Tone.ink : Color.clear))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked == i ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Capsule().fill(Tone.soft))
            .animation(.smooth(duration: 0.25), value: picked)
        }
    }

    // MARK: - 1 Sign in

    private struct SignInLeft: View {
        @ObservedObject var m: Model
        @ObservedObject private var account = Account.shared
        @State private var copied = false
        var body: some View {
            VStack(spacing: 0) {
                FlipMark().frame(height: 56)
                Text("Build with voice").font(Face.ui(13)).foregroundStyle(Tone.muted).padding(.top, 12)
                Actions {
                    Button(action: signIn) {
                        HStack(spacing: 7) {
                            Image(systemName: "globe").font(.system(size: 12, weight: .semibold))
                            Text(account.user.map { _ in "Continue" } ?? "Sign in with browser")
                        }
                    }
                    .buttonStyle(Pill(width: 208))
                    .keyboardShortcut(.defaultAction)
                    .disabled(account.phase == .signingIn)
                    if case .failed(let message) = account.phase {
                        Text(message).font(Face.ui(11.5)).foregroundStyle(Tone.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Links(items: links)
                }
            }
        }
        private var links: [(String, () -> Void)] {
            var items: [(String, () -> Void)] = []
            if account.configured && !account.signedIn { items.append((copied ? "Copied" : "Copy sign-in link", copyLink)) }
            if let terms = Self.termsURL { items.append(("Terms and Privacy", { NSWorkspace.shared.open(terms) })) }
            return items
        }
        /// Info.plist's YapperTermsURL, once the website has the page; until then the link stays hidden.
        static let termsURL: URL? = (Bundle.main.object(forInfoDictionaryKey: "YapperTermsURL") as? String).flatMap(URL.init(string:))
        /// Opens the website's sign-in in the browser. Already signed in (development builds replay
        /// this card) or a build without sign-in: go straight on.
        private func signIn() {
            if account.signedIn || !account.configured { m.flow.leaveWelcome() } else { account.signIn() }
        }
        private func copyLink() {
            guard account.copySignInLink() else { return }
            withAnimation(.easeOut(duration: 0.15)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation(.easeOut(duration: 0.2)) { copied = false } }
        }
    }

    /// The Yapper name flips over to the hand and back, every six seconds.
    private struct FlipMark: View {
        var body: some View {
            Clock(period: 6) { t in
                let angle = 180 * ramp(t, 2.4, 3.0) + 180 * ramp(t, 5.4, 6.0)
                let showingBack = angle > 90 && angle < 270
                ZStack {
                    if showingBack {
                        hand.rotation3DEffect(.degrees(180), axis: (x: 1, y: 0, z: 0))
                    } else {
                        word
                    }
                }
                .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
            }
            .accessibilityLabel("Yapper")
        }
        private var word: some View {
            Group {
                if let image = Asset.wordmark {
                    Image(nsImage: image).renderingMode(.template).resizable().aspectRatio(contentMode: .fit)
                        .foregroundStyle(Tone.ink).frame(height: 50)
                } else {
                    Text("Yapper").font(Face.ui(44, .bold)).tracking(-1)
                }
            }
        }
        private var hand: some View {
            Group {
                if let image = Asset.hand {
                    Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(height: 56)
                }
            }
        }
    }

    // MARK: - 2 Browser

    private struct BrowserLeft: View {
        var body: some View {
            VStack(spacing: 14) {
                PillLoader()
                Text("Waiting for browser…").font(Face.ui(14)).foregroundStyle(Tone.muted)
            }
        }
    }

    /// Yapper's black pill with two short dashes circling inside it.
    struct PillLoader: View {
        var body: some View {
            ZStack {
                Capsule().fill(Tone.ink).frame(width: 64, height: 30)
                DashRing(size: 15)
            }
            .accessibilityLabel("Loading")
        }
    }

    /// Two short white dashes circling: "- -" going round.
    struct DashRing: View {
        var size: CGFloat = 15
        var body: some View {
            Clock { t in
                ZStack {
                    Circle().trim(from: 0, to: 0.14).stroke(.white, style: StrokeStyle(lineWidth: size * 0.15, lineCap: .round))
                    Circle().trim(from: 0.5, to: 0.64).stroke(.white, style: StrokeStyle(lineWidth: size * 0.15, lineCap: .round))
                }
                .frame(width: size, height: size)
                .rotationEffect(.degrees(spin(t)))
            }
        }
        /// One turn a second, slowing at the top of each turn.
        private func spin(_ t: Double) -> Double {
            let whole = t.rounded(.down), part = t - whole
            return (whole + 0.5 - cos(part * .pi) / 2) * 360
        }
    }

    // MARK: - 3 Privacy

    private struct PrivacyLeft: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(spacing: 0) {
                Title("Hi \(m.firstName)")
                Text("Share your data?").font(Face.ui(15, .semibold)).padding(.top, 8)
                Choice(options: ["No", "Yes"], picked: m.shareData.map { $0 ? 1 : 0 }) { i in
                    m.shareData = i == 1
                }
                .padding(.top, 22)
            }
        }
    }

    // MARK: - 4 Allow listening

    private struct ListeningLeft: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(spacing: 0) {
                Title("Allow listening")
                PermissionList(rows: [
                    .init(name: "Microphone", grant: m.microphone) { m.allow(.microphone) },
                    .init(name: "Speech Recognition", grant: m.speech) { m.allow(.speech) },
                ])
                .padding(.top, 18)
            }
        }
    }

    // MARK: - 5 Allow typing

    private struct TypingLeft: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(spacing: 0) {
                Title(m.typingDone ? "Thanks for trusting us." : "Allow typing")
                    .contentTransition(.opacity)
                PermissionList(rows: [
                    .init(name: "Accessibility", detail: "Types where your cursor is", grant: m.accessibility,
                          open: m.typingFocus == .accessibility && !m.typingDone) { m.allow(.accessibility) },
                    .init(name: "Input Monitoring", detail: "Notices when you hold \(m.talkKey.label)", grant: m.inputMonitoring,
                          open: m.typingFocus == .inputMonitoring && !m.typingDone) { m.allow(.inputMonitoring) },
                ])
                .padding(.top, 18)
            }
        }
    }

    /// Permission rows on the cream itself, a hairline between them. Only the open row's
    /// one-line reason sits in a small white capsule.
    private struct PermissionList: View {
        struct Row {
            let name: String
            var detail: String? = nil
            let grant: Grant
            var open = false
            let allow: () -> Void
        }
        let rows: [Row]
        var body: some View {
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { i in
                    if i > 0 { Rectangle().fill(Tone.hair).frame(height: 1) }
                    PermissionRow(row: rows[i])
                }
            }
            .frame(width: 252)
        }
    }

    private struct PermissionRow: View {
        let row: PermissionList.Row
        var body: some View {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.name).font(Face.ui(13, .medium))
                    if row.open, let detail = row.detail {
                        Text(detail)
                            .font(Face.ui(11, .medium))
                            .foregroundStyle(Tone.muted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white))
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 8)
                Group {
                    switch row.grant {
                    case .on:
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Tone.green)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                            .accessibilityLabel("\(row.name) allowed")
                    case .off, .asking:
                        // One black pill: "Allow" turns into the two circling dashes while it asks,
                        // so it's clear something is happening.
                        Button(action: { if row.grant == .off { row.allow() } }) {
                            if row.grant == .asking { DashRing(size: 11) } else { Text("Allow") }
                        }
                        .buttonStyle(SmallPill())
                        .accessibilityLabel(row.grant == .asking ? "Asking for \(row.name)" : "Allow \(row.name)")
                    }
                }
                .frame(width: 58, height: 24)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 2)
            .padding(.vertical, 10)
            .animation(.smooth(duration: 0.3), value: row.open)
            .animation(.smooth(duration: 0.3), value: row.grant)
        }
    }

    private struct SmallPill: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            // The black capsule sits beside the label, not on it, so when the label changes
            // ("Allow" to the dashes) only the label crossfades and the pill stays solid black.
            ZStack {
                Capsule().fill(Tone.ink)
                configuration.label
                    .font(Face.ui(11, .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 58, height: 24)
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
        }
    }

    // MARK: - 6 Mic test

    private struct MicTestLeft: View {
        @ObservedObject var m: Model
        @State private var picking = false
        var body: some View {
            VStack(spacing: 0) {
                Spoken("“1, 2, 3, mic testing”")
                Button("Change mic") { picking = true }
                    .buttonStyle(Pill(kind: .secondary, small: true))
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        ChoiceList(options: m.micNames, chosen: m.micName) { m.pickMic($0); picking = false }
                    }
                    .padding(.top, 22)
            }
        }
    }

    /// A short list in a popover, the chosen one ticked.
    private struct ChoiceList: View {
        let options: [String]
        let chosen: String
        let pick: (String) -> Void
        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(options, id: \.self) { option in
                    Button { pick(option) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(option == chosen ? 1 : 0)
                            Text(option).font(Face.ui(12.5))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .frame(minWidth: 200)
        }
    }

    // MARK: - 7 Language

    private struct LanguageLeft: View {
        var body: some View {
            VStack(spacing: 0) {
                Title("Your language")
                Line("Picked from your Mac.").padding(.top, 8)
            }
        }
    }

    // MARK: - 8 The talk key

    private struct TalkKeyLeft: View {
        @ObservedObject var m: Model
        @State private var helping = false
        var body: some View {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Hold")
                    Keycap(label: m.talkKey.label, lit: m.keyDown, size: 24)
                    Text("and talk")
                }
                .font(Face.ui(26, .bold)).tracking(-0.5)
                Line("Does it glow?").padding(.top, 10)
                HStack(spacing: 8) {
                    Button("No") { helping = true }
                        .buttonStyle(Pill(kind: .secondary, small: true))
                        .popover(isPresented: $helping, arrowEdge: .bottom) { KeyHelp(close: { helping = false; m.flow.editShortcuts() }) }
                    // Yapper's real shortcut editor (the same sheet as Settings → Modes).
                    Button("Change key") { m.flow.editShortcuts() }
                        .buttonStyle(Pill(kind: .secondary, small: true))
                }
                .padding(.top, 20)
            }
        }
    }

    /// Behind "No": the usual cause, and the two ways out.
    private struct KeyHelp: View {
        let close: () -> Void
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("macOS may be using fn").font(Face.ui(13, .semibold))
                Text("In Keyboard settings, set “Press 🌐 key to” Do Nothing.")
                    .font(Face.ui(12)).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Open Keyboard") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(Pill())
                    Button("Use another key", action: close).buttonStyle(Pill(kind: .secondary))
                }
            }
            .padding(16)
            .frame(width: 270)
        }
    }

    // MARK: - 9 Hold to talk

    private struct HoldToTalkLeft: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(spacing: 0) {
                Spoken("“Fix the login bug.\nMake no mistakes.”")
                KeyLine(before: "Hold", after: "and say it.", m: m).padding(.top, 12)
            }
        }
    }

    // MARK: - 10 Hands-free

    private struct HandsFreeLeft: View {
        @ObservedObject var m: Model
        static let prompt = "Add dark mode to the settings page, keep the layout the same, and write tests for every change."
        var body: some View {
            VStack(spacing: 0) {
                Title("Long prompt?")
                Line("Use hands-free mode.").padding(.top, 6)
                Text("“\(Self.prompt)”")
                    .font(Face.spoken(15))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white))
                    .padding(.top, 16)
                KeyLine(before: "Double-tap", after: "to start, tap to stop.", m: m, size: 13).padding(.top, 12)
                // Only once you've done it; it keeps its space so nothing jumps.
                Button("Try again", action: m.retryHandsFree)
                    .buttonStyle(Pill(kind: .secondary, small: true))
                    .padding(.top, 12)
                    .opacity(m.free == .done ? 1 : 0)
                    .allowsHitTesting(m.free == .done)
                    .animation(.smooth(duration: 0.25), value: m.free)
            }
        }
    }

    // MARK: - 11 Live

    private struct LiveLeft: View {
        var body: some View {
            VStack(spacing: 0) {
                Title("Try Live")
                Line("Double-tap your earbuds.\nHear the reply.").padding(.top, 10)
            }
        }
    }

    // MARK: - 12 Your speed

    private struct SpeedLeft: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(spacing: 0) {
                Title("Faster than typing")
                Line("\(m.wordsPerMinute) words a minute just now.").padding(.top, 8)
                Line("Typing averages about 40.", small: true).padding(.top, 4)
            }
        }
    }

    // MARK: - 13 Done

    private struct DoneLeft: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(spacing: 0) {
                Title("You’re ready.")
                KeyLine(before: "Hold", after: "in any app.", m: m).padding(.top, 10)
            }
        }
    }
}
