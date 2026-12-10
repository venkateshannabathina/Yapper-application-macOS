import AppKit
import AVFoundation
import SwiftUI

// The right 60% of each onboarding card: the clip that shows what the words mean.

extension OB {
    // The right 60% of every card: a short looping clip that shows what the left side means.
    // Each clip is drawn from real parts (the pill, keycaps, the keyboard) as a function of time,
    // so it stays sharp at any size. Practice cards switch from the demo to your own attempt.

    struct RightSide: View {
        @ObservedObject var m: Model
        var body: some View {
            ZStack {
                SkyBackground()
                // One welcome video across sign-in and the browser wait: it keeps rolling, never restarts.
                if m.step == .signIn || m.step == .browser {
                    SkyVideo(name: "OnboardingWelcome", stillAt: 0.4).transition(.opacity)
                }
                // Every other blue card sits on the same sky with the words left out, clouds drifting.
                // It's one video across them, so the clouds keep moving from card to card.
                if m.step.onSky {
                    SkyVideo(name: "OnboardingClouds", stillAt: 0).transition(.opacity)
                }
                if m.step == .talkKey {
                    Tone.night.transition(.opacity)
                }
                clip
                    .id(m.step)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
            .clipped()
        }

        @ViewBuilder private var clip: some View {
            switch m.step {
            case .signIn, .browser: Color.clear     // the welcome video is the clip
            case .privacy: PrivacyClip()
            case .listening: ListeningClip(m: m)
            case .typing: TypingClip(m: m)
            case .micTest: MicClip(mic: m.mic)
            case .language: LanguageClip(m: m)
            case .talkKey: KeyClip(m: m)
            case .holdToTalk: ChatClip(m: m, mic: m.mic)
            case .handsFree: NoteClip(m: m, mic: m.mic)
            case .live: LiveClip(m: m)
            case .speed: SpeedClip(m: m)
            case .done: DoneClip(m: m)
            }
        }
    }

    // MARK: - Sky

    private struct SkyBackground: View {
        var body: some View {
            LinearGradient(colors: [Tone.skyTop, Tone.skyBottom], startPoint: UnitPoint(x: 0.42, y: 0), endPoint: UnitPoint(x: 0.58, y: 1))
        }
    }

    /// White caption on the clip, for the one or two words a clip needs.
    private struct Caption: View {
        let text: String
        var body: some View {
            Text(text).font(Face.ui(12, .semibold)).foregroundStyle(.white).readableOnSky()
        }
    }

    /// Text that reveals left to right at a fixed width, with a caret while it types.
    private struct Reveal: View {
        let text: String
        let progress: Double
        var font: Font
        var color: Color = Tone.ink
        var caret: Color = Tone.blue
        var body: some View {
            ZStack(alignment: .leading) {
                Text(text).font(font).hidden()
                HStack(spacing: 1) {
                    Text(typed(text, progress)).font(font).foregroundStyle(color)
                    if progress > 0 && progress < 1 {
                        RoundedRectangle(cornerRadius: 1).fill(caret).frame(width: 2, height: 18)
                    }
                }
            }
        }
    }

    /// The macOS pointer, drawn.
    private struct Pointer: View {
        var body: some View {
            PointerShape()
                .fill(Color.black)
                .overlay(PointerShape().stroke(.white, lineWidth: 1.4))
                .frame(width: 17, height: 24)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        }
        private struct PointerShape: Shape {
            func path(in r: CGRect) -> Path {
                var p = Path()
                let w = r.width, h = r.height
                p.move(to: CGPoint(x: 0, y: 0))
                p.addLine(to: CGPoint(x: 0, y: h * 0.86))
                p.addLine(to: CGPoint(x: w * 0.27, y: h * 0.64))
                p.addLine(to: CGPoint(x: w * 0.47, y: h))
                p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.93))
                p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.58))
                p.addLine(to: CGPoint(x: w * 0.86, y: h * 0.58))
                p.closeSubpath()
                return p
            }
        }
    }

    // MARK: - The Yapper pill

    /// Yapper's pill, sized like the real one (BarAppearance in Yapper's BarMotion.swift).
    /// At rest: a thin 40 × 8 bar, see-through black with a faint white rim, nothing inside.
    /// Listening: it grows to 30 tall and solid black with live bars; hands-free adds ✕ and ✓.
    struct YapperPill: View {
        var listening: Bool
        var red = false
        var handsFree = false
        var t: Double
        var body: some View {
            let on = listening || red
            ZStack {
                Capsule().fill(red ? Tone.red : Color.black.opacity(on ? 1 : 0.55))
                Capsule().strokeBorder(on ? Color(white: 0.157) : Color.white.opacity(0.5), lineWidth: 1)
                if on {
                    HStack(spacing: 8) {
                        if handsFree { circleIcon("xmark", fill: .white.opacity(0.18)) }
                        HStack(spacing: 2.5) {
                            ForEach(0..<7, id: \.self) { i in
                                Capsule().fill(.white).frame(width: 2.5, height: 4 + 12 * level(i))
                            }
                        }
                        .frame(height: 18)
                        if handsFree { circleIcon("checkmark", fill: .white, ink: Tone.ink) }
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: on ? (handsFree ? 108 : 64) : 40, height: on ? 30 : 8)
            .shadow(color: .black.opacity(on ? 0.22 : 0.12), radius: on ? 10 : 3, y: on ? 4 : 1)
            .animation(.smooth(duration: 0.3), value: on)
        }
        private func level(_ i: Int) -> Double {
            let a = sin(t * 9.1 + Double(i) * 1.7), b = sin(t * 3.3 + Double(i) * 0.8)
            return abs(a * 0.65 + b * 0.35)
        }
        private func circleIcon(_ symbol: String, fill: Color, ink: Color = .white) -> some View {
            Image(systemName: symbol).font(.system(size: 9, weight: .heavy))
                .foregroundStyle(ink)
                .frame(width: 22, height: 22)
                .background(Circle().fill(fill))
        }
    }

    // MARK: - 1 Sign in: a line types itself on the sky

    /// A sky video filling this side, in Yapper's own sky colours, 1104 × 1000 (552 × 500 points at 2x):
    /// welcome.mp4 is "welcome" in English, then in eleven Indian languages (8 s);
    /// sky.mp4 is the same sky with no words, clouds drifting on a seamless 12 s loop.
    private struct SkyVideo: View {
        let name: String
        /// The frame to hold on when Reduce Motion is on.
        let stillAt: Double
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            if let url = Bundle.main.url(forResource: name, withExtension: "mp4") {
                if reduceMotion {
                    VideoStill(url: url, seconds: stillAt)
                } else {
                    LoopingVideo(url: url)
                }
            }
        }
    }

    /// A silent video that loops without a seam, filling its frame.
    private struct LoopingVideo: NSViewRepresentable {
        let url: URL
        func makeNSView(context: Context) -> PlayerView { PlayerView(url: url) }
        func updateNSView(_ view: PlayerView, context: Context) {}
        static func dismantleNSView(_ view: PlayerView, coordinator: ()) { view.stop() }

        final class PlayerView: NSView {
            private let player = AVQueuePlayer()
            private var looper: AVPlayerLooper?
            private let playerLayer = AVPlayerLayer()
            init(url: URL) {
                super.init(frame: .zero)
                wantsLayer = true
                layer = CALayer()
                playerLayer.player = player
                playerLayer.videoGravity = .resizeAspectFill
                layer?.addSublayer(playerLayer)
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
                player.play()
            }
            required init?(coder: NSCoder) { nil }
            override func layout() {
                super.layout()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                playerLayer.frame = bounds
                CATransaction.commit()
            }
            func stop() { player.pause(); looper = nil }
        }
    }

    /// One frame of a video, held still under Reduce Motion.
    private struct VideoStill: View {
        let url: URL
        let seconds: Double
        var body: some View {
            if let image = frame() {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill)
            }
        }
        private func frame() -> CGImage? {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
        }
    }

    // MARK: - 3 Privacy: what each answer means

    private struct PrivacyClip: View {
        var body: some View {
            Clock { t in
                VStack(spacing: 18) {
                    Image(systemName: "lock.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 54, height: 54).background(Circle().fill(Tone.navy))
                        .scaleEffect(pop(t, 0.15))
                    VStack(alignment: .leading, spacing: 0) {
                        row(t, 0.45, key: "Yes", "Helps make Yapper better")
                        Rectangle().fill(Color(hex: 0xEEF1F5)).frame(height: 1)
                        row(t, 0.7, key: "No", "Nothing is shared with us")
                        Rectangle().fill(Color(hex: 0xEEF1F5)).frame(height: 1)
                        row(t, 0.95, key: nil, "Change it any time in Settings")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                    .frame(width: 300)
                    .surface(14)
                }
            }
        }
        private func row(_ t: Double, _ at: Double, key: String?, _ text: String) -> some View {
            HStack(spacing: 10) {
                if let key {
                    Text(key).font(Face.ui(11, .semibold)).foregroundStyle(Tone.navy)
                        .frame(width: 34, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(hex: 0xEEF2F7)))
                }
                Text(text).font(Face.ui(12.5)).foregroundStyle(key == nil ? Tone.muted : Tone.navy)
                Spacer(minLength: 0)
            }
            .frame(height: 44)
            .opacity(ramp(t, at, at + 0.3))
            .offset(y: 6 * (1 - ramp(t, at, at + 0.3)))
        }
    }

    // MARK: - 4 Allow listening: the exact macOS prompt, and a click on Allow

    private struct ListeningClip: View {
        @ObservedObject var m: Model
        var body: some View {
            Group {
                if m.listeningDone {
                    AllSet(rows: ["Microphone", "Speech Recognition"])
                } else {
                    Clock(period: 4.6) { t in
                        SystemAlert(
                            title: m.listeningFocus == .microphone
                                ? "“Yapper” would like to access the microphone."
                                : "“Yapper” would like to access Speech Recognition.",
                            message: m.listeningFocus == .microphone
                                ? "So it can hear what you say."
                                : "So it can turn your voice into text.",
                            t: t)
                    }
                    .id(m.listeningFocus)
                    .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.35), value: m.listeningDone)
            .animation(.smooth(duration: 0.35), value: m.listeningFocus)
        }
    }

    private struct SystemAlert: View {
        let title: String
        let message: String
        let t: Double
        var body: some View {
            let press = hold(t, 2.15, 2.25, 2.3, 2.45)
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let icon = Asset.icon {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 48, height: 48)
                    } else {
                        RoundedRectangle(cornerRadius: 11).fill(Tone.ink).frame(width: 48, height: 48)
                    }
                }
                Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.black).padding(.top, 12)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message).font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.7)).padding(.top, 5)
                HStack(spacing: 8) {
                    Text("Don’t Allow").frame(maxWidth: .infinity, minHeight: 28)
                        .background(Capsule().fill(Color.black.opacity(0.07)))
                    Text("Allow").foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 28)
                        .background(Capsule().fill(Color(hex: 0x0A84FF)))
                        .scaleEffect(1 - 0.06 * press)
                        .overlay(alignment: .center) {
                            Pointer()
                                .offset(x: 14 + 90 * (1 - ramp(t, 0.9, 1.9)), y: 12 + 70 * (1 - ramp(t, 0.9, 1.9)))
                                .opacity(ramp(t, 0.7, 0.9) * (1 - ramp(t, 3.4, 3.7)))
                        }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.black)
                .padding(.top, 16)
            }
            .padding(18)
            .frame(width: 268)
            .surface(20)
            .opacity(1 - ramp(t, 3.6, 4.1) + ramp(t, 4.3, 4.6))
            .scaleEffect(1 - 0.03 * ramp(t, 3.6, 4.1))
        }
    }

    private struct AllSet: View {
        let rows: [String]
        var body: some View {
            Clock { t in
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        if i > 0 { Rectangle().fill(Color(hex: 0xEEF1F5)).frame(height: 1) }
                        HStack {
                            Text(rows[i]).font(Face.ui(13, .medium)).foregroundStyle(Tone.navy)
                            Spacer()
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(Tone.green)
                                .scaleEffect(pop(t, 0.1 + 0.15 * Double(i)))
                        }
                        .frame(height: 46)
                    }
                }
                .padding(.horizontal, 18)
                .frame(width: 280)
                .surface(14)
            }
        }
    }

    // MARK: - 5 Allow typing: System Settings, and Yapper switched on

    private struct TypingClip: View {
        @ObservedObject var m: Model
        var body: some View {
            Group {
                if m.typingDone {
                    AllSet(rows: ["Accessibility", "Input Monitoring"])
                } else {
                    Clock(period: 4.4) { t in
                        VStack(spacing: 14) {
                            SettingsWindow(pane: m.typingFocus == .accessibility ? "Accessibility" : "Input Monitoring", t: t)
                            Caption(text: "Switch Yapper on").opacity(ramp(t, 0.3, 0.6))
                        }
                    }
                    .id(m.typingFocus)
                    .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.35), value: m.typingDone)
            .animation(.smooth(duration: 0.35), value: m.typingFocus)
        }
    }

    private struct SettingsWindow: View {
        let pane: String
        let t: Double
        var body: some View {
            let on = ramp(t, 1.85, 2.05) * (1 - ramp(t, 3.9, 4.2))
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 4) {
                        ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { c in Circle().fill(Color(hex: UInt32(c))).frame(width: 7, height: 7) }
                    }
                    .padding(.bottom, 6)
                    ForEach(0..<7, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4).fill(i == 3 ? Color(hex: 0x9CBDE8) : Color(hex: 0xDFE4EA))
                            .frame(width: i == 3 ? 70 : CGFloat(48 + (i * 13) % 22), height: 8)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(width: 98, alignment: .leading)
                .frame(maxHeight: .infinity)
                .background(Color(hex: 0xF1F3F6))
                VStack(alignment: .leading, spacing: 10) {
                    Text(pane).font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                    HStack(spacing: 8) {
                        Group {
                            if let icon = Asset.icon { Image(nsImage: icon).resizable().interpolation(.high) }
                        }
                        .frame(width: 18, height: 18)
                        Text("Yapper").font(.system(size: 12)).foregroundStyle(.black)
                        Spacer()
                        Toggle(on: on)
                            .overlay(alignment: .center) {
                                Pointer()
                                    .offset(x: 10 + 70 * (1 - ramp(t, 0.6, 1.6)), y: 12 + 60 * (1 - ramp(t, 0.6, 1.6)))
                                    .opacity(ramp(t, 0.5, 0.7) * (1 - ramp(t, 3.4, 3.7)))
                            }
                    }
                    .padding(.horizontal, 10).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0xF6F8FB)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.blue, lineWidth: 2).opacity(0.9))
                    ForEach(0..<2, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0xEEF1F5)).frame(width: CGFloat(140 - i * 40), height: 8)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 340, height: 196)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .windowShadow()
        }
        private struct Toggle: View {
            let on: Double
            var body: some View {
                Capsule()
                    .fill(Color(hex: 0xCFD4DC).blend(Color(hex: 0x34C759), on))
                    .frame(width: 32, height: 19)
                    .overlay(alignment: .leading) {
                        Circle().fill(.white).frame(width: 15, height: 15)
                            .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                            .offset(x: 2 + 13 * on)
                    }
            }
        }
    }

    // MARK: - 6 Mic test: the real meter, the real words

    /// Live: the bars follow the chosen mic and Apple Speech writes down what it hears.
    private struct MicClip: View {
        @ObservedObject var mic: MicListener
        let line = "1, 2, 3, mic testing"
        var body: some View { live }

        private var live: some View {
            VStack(spacing: 16) {
                HStack(spacing: 7) {
                    ForEach(0..<12, id: \.self) { i in
                        let level = mic.levels[i]
                        Capsule().fill(level > 0.12 ? Tone.blue : Color(hex: 0xDBE5F3))
                            .frame(width: 10, height: 16 + 30 * level)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: mic.levels)
                .frame(width: 300, height: 84)
                .surface(16)
                words
                if case .blocked(let reason) = mic.state {
                    VStack(spacing: 10) {
                        Caption(text: reason)
                        Button("Open System Settings") {
                            Model.openPrivacy(reason.hasPrefix("Microphone") ? "Privacy_Microphone" : "Privacy_SpeechRecognition")
                        }
                        .buttonStyle(.plain)
                        .font(Face.ui(12, .semibold)).foregroundStyle(Tone.ink)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(Capsule().fill(.white))
                    }
                } else if mic.state == .failed {
                    Caption(text: "No microphone found")
                }
            }
            .padding(.horizontal, 64)   // long sentences wrap here; short ones hug their words
        }

        /// What it heard, in the same serif as the line to say. Until then, that line waits in grey.
        private var words: some View {
            let said = mic.heard
            let enough = said.split(separator: " ").count >= 2
            return HStack(spacing: 8) {
                Text(said.isEmpty ? line : said)
                    .font(Face.spoken(19))
                    .foregroundStyle(said.isEmpty ? Color(hex: 0xB4BFD0) : Tone.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                if enough {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20).background(Circle().fill(Tone.green))
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .surface(14)
            .animation(.smooth(duration: 0.25), value: said)
            .animation(.smooth(duration: 0.25), value: enough)
        }
    }

    // MARK: - 7 Language: chips, yours picked

    private struct LanguageClip: View {
        @ObservedObject var m: Model
        var body: some View {
            Clock { t in
                VStack(spacing: 20) {
                    Flow(spacing: 8) {
                        ForEach(m.languages.indices, id: \.self) { i in
                            chip(m.languages[i], on: m.languages[i] == m.language).scaleEffect(pop(t, 0.12 * Double(i)))
                                .opacity(ramp(t, 0.12 * Double(i), 0.12 * Double(i) + 0.15))
                        }
                        Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tone.navy)
                            .frame(width: 34, height: 34).background(Circle().fill(.white.opacity(0.72)))
                            .scaleEffect(pop(t, 0.12 * Double(m.languages.count)))
                    }
                    .frame(width: 330)
                    HStack(spacing: 6) {
                        Image(systemName: "wifi.slash").font(.system(size: 11, weight: .semibold))
                        Text("Works offline")
                    }
                    .font(Face.ui(12, .semibold)).foregroundStyle(.white).readableOnSky()
                    .opacity(ramp(t, 1.0, 1.4))
                }
            }
        }
        private func chip(_ name: String, on: Bool) -> some View {
            Button {
                withAnimation(.smooth(duration: 0.25)) { m.pickLanguage(name) }
            } label: {
                HStack(spacing: 6) {
                    Text(name).font(Face.ui(13, on ? .semibold : .medium))
                    if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                }
                .foregroundStyle(Tone.navy)
                .padding(.horizontal, 15).frame(height: 34)
                .background(Capsule().fill(.white.opacity(on ? 1 : 0.72)))
                .overlay(Capsule().strokeBorder(Tone.navy, lineWidth: on ? 2 : 0))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// Left-to-right wrapping row, centred line by line.
    private struct Flow: Layout {
        var spacing: CGFloat = 8
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let rows = lines(proposal.width ?? 400, subviews)
            let h = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
            return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: h)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            var y = bounds.minY
            for row in lines(bounds.width, subviews) {
                var x = bounds.minX + (bounds.width - row.width) / 2
                for i in row.items {
                    let s = subviews[i].sizeThatFits(.unspecified)
                    subviews[i].place(at: CGPoint(x: x, y: y + (row.height - s.height) / 2), proposal: .unspecified)
                    x += s.width + spacing
                }
                y += row.height + spacing
            }
        }
        private func lines(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
            var out: [(items: [Int], width: CGFloat, height: CGFloat)] = []
            var cur: [Int] = [], w: CGFloat = 0, h: CGFloat = 0
            for i in subviews.indices {
                let s = subviews[i].sizeThatFits(.unspecified)
                if !cur.isEmpty && w + spacing + s.width > width {
                    out.append((cur, w, h)); cur = []; w = 0; h = 0
                }
                w += (cur.isEmpty ? 0 : spacing) + s.width
                h = max(h, s.height)
                cur.append(i)
            }
            if !cur.isEmpty { out.append((cur, w, h)) }
            return out
        }
    }

    // MARK: - 8 The talk key: a camera move onto fn

    private struct KeyClip: View {
        @ObservedObject var m: Model
        @State private var triedAt = Date.distantFuture
        var body: some View {
            Clock(period: 8) { t in
                GeometryReader { g in
                    if m.talkKey == .fn, let image = Asset.keyboard {
                        keyboard(image, g.size, t)
                    } else {
                        bigKey(t)
                    }
                }
            }
            .onChange(of: m.keyTried) { _, tried in
                if tried { triedAt = Date() }
            }
        }

        // fn sits at 6.484% / 90.66% of the image; its cap spans 2.385…10.584% × 83.51…97.8%.
        private func keyboard(_ image: NSImage, _ size: CGSize, _ t: Double) -> some View {
            let w = size.width, h = w * image.size.height / image.size.width
            let loopZoom = hold(t, 0.96, 2.56, 6.24, 7.68)
            let live = m.keyTried
            let since = Date().timeIntervalSince(triedAt)
            let zoom = live ? max(loopZoom, ramp(since, 0, 0.7)) : loopZoom
            let glow = live ? keyGlow() : hold(t, 3.36, 3.6, 5.7, 5.92)
            let outline = live ? 0 : hold(t, 0.1, 0.4, 0.7, 0.9)
            let fn = CGPoint(x: 0.06484, y: 0.9066)
            let scale = 1 + 3.4 * zoom
            return ZStack {
                ZStack(alignment: .topLeading) {
                    Image(nsImage: image).resizable().interpolation(.high).frame(width: w, height: h)
                    RoundedRectangle(cornerRadius: w * 0.0082 * 0.9, style: .continuous)
                        .fill(.white.opacity(0.34 * glow))
                        .overlay(RoundedRectangle(cornerRadius: w * 0.0082 * 0.9, style: .continuous)
                            .strokeBorder(.white, lineWidth: 1.2 / scale + 1.5 * outline))
                        .shadow(color: .white.opacity(0.9 * glow), radius: 10 / scale)
                        .opacity(max(glow, outline))
                        .frame(width: w * 0.08199, height: h * 0.1429)
                        .offset(x: w * 0.02385, y: h * 0.8351)
                }
                .frame(width: w, height: h)
                .scaleEffect(scale, anchor: UnitPoint(x: fn.x, y: fn.y))
                .offset(x: (0.5 - fn.x) * w * zoom, y: (0.5 - fn.y) * h * zoom)
                .frame(width: w, height: size.height)

                // No label on the keyboard: the camera move and the glow say it.
                VStack {
                    Spacer()
                    YapperPill(listening: true, t: t)
                        .opacity(live ? (m.keyDown ? 1 : 0) : hold(t, 3.68, 3.9, 5.7, 5.92))
                        .offset(y: 8 * (1 - (live ? (m.keyDown ? 1 : 0) : hold(t, 3.68, 3.9, 5.7, 5.92))))
                        .animation(.smooth(duration: 0.2), value: m.keyDown)
                }
                .padding(16)
            }
        }

        private func keyGlow() -> Double {
            let since = Date().timeIntervalSince(m.keyChangedAt)
            return m.keyDown ? ramp(since, 0, 0.12) : 1 - ramp(since, 0, 0.3)
        }
        /// Keyboards without fn: the chosen key, large.
        private func bigKey(_ t: Double) -> some View {
            let lit = m.keyTried ? keyGlow() : hold(t, 2.0, 2.2, 4.6, 4.8)
            return VStack(spacing: 26) {
                Text(m.talkKey.label)
                    .font(Face.ui(26, .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 150, height: 96)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0x2A2A2A).blend(Tone.blue, lit))
                        .shadow(color: Tone.blue.opacity(0.7 * lit), radius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18 + 0.6 * lit), lineWidth: 1.5))
                YapperPill(listening: true, t: t).opacity(lit)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 9 Hold to talk: the prompt types itself into an AI chat box while the pill listens

    /// Most people will talk to Claude or ChatGPT with Yapper, so the practice is a prompt box:
    /// the Claude mark centred on top, one clean box. It waits with a blinking cursor until you hold
    /// the key and talk; letting go types what you actually said and lights the send arrow. Nothing is
    /// sent: hold-to-talk pastes, you press Return.
    private struct ChatClip: View {
        @ObservedObject var m: Model
        @ObservedObject var mic: MicListener
        var body: some View {
            Clock { t in
                // The mark and the box stay put; the pill grows and shrinks on its own layer below them.
                ZStack {
                    VStack(spacing: 18) {
                        ClaudeMark().frame(width: 34, height: 34)
                        box(t)
                            .overlay(alignment: .bottom) {
                                Caption(text: note ?? "")
                                    .offset(y: 30)
                                    .opacity(note == nil ? 0 : 1)
                                    .animation(.smooth(duration: 0.25), value: note)
                            }
                    }
                    .offset(y: -12)
                    VStack {
                        Spacer()
                        PressablePill(m: m, listening: listening, t: t).padding(.bottom, 18)
                    }
                }
            }
        }

        private var listening: Bool {
            if case .listening = m.talk { return true }
            return false
        }

        /// One line under the box, only when something needs saying.
        private var note: String? {
            if case .blocked(let reason) = mic.state { return reason }
            if m.missed { return "Didn’t catch that. Hold \(m.talkKey.label) and try again." }
            return nil
        }

        private func box(_ t: Double) -> some View {
            PromptBox(practice: m.talk, said: m.said, typingFor: m.typingFor, t: t)
        }
    }

    /// The AI prompt box both practice cards type into. It waits empty with a blinking cursor; while
    /// typing, the cursor holds steady at the end of the words; once typed, the send arrow lights.
    /// `detailed` is the taller box for a long prompt, with a + button like a real composer.
    private struct PromptBox: View {
        let practice: Practice
        let said: String
        let typingFor: Double
        var detailed = false
        let t: Double
        static let accent = Color(hex: 0xD97757)          // the Claude mark's own colour
        var body: some View {
            var shown = ""
            var typing = false
            switch practice {
            case .typing(let since):
                let p = min(max(Date().timeIntervalSince(since) / typingFor, 0), 1)
                shown = typed(said, p)
                typing = true
            case .done:
                shown = said
            default:
                break
            }
            let ready = practice == .done
            let blinkOn = typing || t.truncatingRemainder(dividingBy: 1.06) < 0.53
            let caret = Text("|").font(.system(size: 17, weight: .light)).foregroundColor(Self.accent.opacity(blinkOn ? 1 : 0))
            let line: Text = shown.isEmpty
                ? caret + Text(" Ask anything").foregroundColor(Color(hex: 0x9AA3B2))
                : Text(shown).foregroundColor(Tone.ink) + caret
            return VStack(alignment: .leading, spacing: detailed ? 14 : 18) {
                line
                    .font(Face.ui(15))
                    .lineSpacing(3)
                    .lineLimit(detailed ? 6 : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: detailed ? 92 : 20, alignment: .topLeading)
                HStack(spacing: 8) {
                    if detailed {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x6B7280))
                            .frame(width: 28, height: 28)
                            .overlay(Circle().strokeBorder(Color(hex: 0xE3E6EB), lineWidth: 1))
                    }
                    Spacer()
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(ready ? Color.white : Color(hex: 0xA9B0BC))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(ready ? Self.accent : Color(hex: 0xEEF0F3)))
                        .animation(.smooth(duration: 0.25), value: ready)
                }
            }
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
            .frame(width: detailed ? 380 : 360)
            .surface(20)
        }
    }

    /// The Claude mark, from the SVG the user supplied (Assets/claude.svg).
    private struct ClaudeMark: View {
        var body: some View {
            if let image = Asset.claude {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "sparkle").resizable().aspectRatio(contentMode: .fit).foregroundStyle(PromptBox.accent)
            }
        }
    }

    /// The pill you can also hold with the mouse, for keyboards without the key.
    private struct PressablePill: View {
        @ObservedObject var m: Model
        var listening: Bool
        var handsFree = false
        var t: Double
        @State private var pressed = false
        var body: some View {
            YapperPill(listening: listening, handsFree: handsFree, t: t)
                .padding(12)                      // the resting bar is thin; keep it easy to grab
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in if !pressed { pressed = true; m.setKey(true) } }
                        .onEnded { _ in pressed = false; m.setKey(false) }
                )
                .accessibilityLabel("Yapper pill. Hold to talk.")
        }
    }

    // MARK: - 10 Hands-free: a long prompt, said in one go

    /// Same box as card 9, taller. Double-tap the key and Apple Speech listens for as long as you
    /// talk (the pill shows ✕ and ✓); tap once and what you said types into the box.
    private struct NoteClip: View {
        @ObservedObject var m: Model
        @ObservedObject var mic: MicListener
        var body: some View {
            Clock { t in
                ZStack {
                    VStack(spacing: 18) {
                        ClaudeMark().frame(width: 34, height: 34)
                        PromptBox(practice: m.free, said: m.freeSaid, typingFor: m.freeTypingFor, detailed: true, t: t)
                            .overlay(alignment: .bottom) {
                                Caption(text: note ?? "")
                                    .offset(y: 30)
                                    .opacity(note == nil ? 0 : 1)
                                    .animation(.smooth(duration: 0.25), value: note)
                            }
                    }
                    .offset(y: -14)
                    VStack {
                        Spacer()
                        PressablePill(m: m, listening: listening, handsFree: listening, t: t).padding(.bottom, 18)
                    }
                }
            }
        }
        private var listening: Bool {
            if case .listening = m.free { return true }
            return false
        }
        private var note: String? {
            if case .blocked(let reason) = mic.state { return reason }
            if m.freeMissed { return "Didn’t catch that. Double-tap \(m.talkKey.label) and try again." }
            return nil
        }
    }

    // MARK: - 11 Live: the pill turns red and opens up

    private struct LiveClip: View {
        @ObservedObject var m: Model
        var body: some View {
            Clock(period: 6) { t in
                let on = m.liveTried ? (m.liveOn ? 1.0 : 0.0) : hold(t, 1.6, 1.8, 4.6, 4.8)
                let island = m.liveTried ? on : hold(t, 2.2, 2.6, 4.4, 4.7)
                VStack(spacing: 0) {
                    Spacer()
                    HStack(spacing: 9) {
                        Circle().fill(Tone.red).frame(width: 9, height: 9)
                        Text("Live dictate on").font(Face.ui(14, .semibold)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 20).frame(height: 44)
                    .background(Capsule().fill(Color.black).shadow(color: .black.opacity(0.22), radius: 12, y: 5))
                    .scaleEffect(x: 0.4 + 0.6 * island, y: 0.6 + 0.4 * island)
                    .opacity(island)
                    Caption(text: "Only with earphones").padding(.top, 12).opacity(island)
                    Spacer()
                    LivePill(on: on > 0.5, hint: !m.liveTried, t: t, toggle: m.toggleLive)
                    .padding(.bottom, 30)
                }
            }
        }
    }

    /// The pill with its Live button at the right end: black with a red dot, red with a white one.
    private struct LivePill: View {
        let on: Bool
        let hint: Bool
        let t: Double
        let toggle: () -> Void
        var body: some View {
            HStack(spacing: 10) {
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { i in
                        Capsule().fill(.white).frame(width: 3, height: on ? 4 + 13 * abs(sin(t * 8.3 + Double(i) * 1.9)) : 3)
                    }
                }
                .frame(height: 20)
                Button(action: toggle) {
                    Circle().fill(on ? Color.white : Tone.red).frame(width: 10, height: 10)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.white.opacity(on ? 0.22 : 0.12)))
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5).scaleEffect(1 + 0.35 * pulse).opacity(hint ? 1 - pulse : 0))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(on ? "Turn Live off" : "Turn Live on")
            }
            .padding(.leading, 16).padding(.trailing, 6)
            .frame(height: 36)
            .background(
                Capsule().fill(on ? Tone.red : Color.black)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            )
            .animation(.smooth(duration: 0.3), value: on)
        }
        private var pulse: Double { (t * 0.8).truncatingRemainder(dividingBy: 1) }
    }

    // MARK: - 12 Your speed: two bars race

    private struct SpeedClip: View {
        @ObservedObject var m: Model
        var body: some View {
            let times = Double(m.wordsPerMinute) / 40
            Clock { t in
                VStack(spacing: 22) {
                    Text(String(format: "%.1f×", times))
                        .font(Face.ui(88, .bold)).tracking(-3).foregroundStyle(.white).readableOnSky()
                        .scaleEffect(0.7 + 0.3 * pop(t, 0.9, 0.5))
                        .opacity(ramp(t, 0.9, 1.1))
                    VStack(spacing: 10) {
                        bar("You", "\(m.wordsPerMinute)", fill: 1, t: t)
                        bar("Typing", "40", fill: 40 / Double(m.wordsPerMinute), t: t)
                    }
                    .frame(width: 300)
                }
            }
        }
        private func bar(_ who: String, _ value: String, fill: Double, t: Double) -> some View {
            HStack(spacing: 10) {
                Text(who).frame(width: 52, alignment: .leading)
                GeometryReader { g in
                    Capsule().fill(.white).frame(width: max(g.size.width * fill * ramp(t, 0.1, 1.0), 12), height: 12)
                }
                .frame(height: 12)
                Text(value).frame(width: 30, alignment: .trailing).monospacedDigit()
            }
            .font(Face.ui(12, .semibold)).foregroundStyle(.white).readableOnSky()
        }
    }

    // MARK: - 13 Done: the four ways to use Yapper

    private struct DoneClip: View {
        @ObservedObject var m: Model
        var body: some View {
            Clock { t in
                VStack(spacing: 0) {
                    row(t, 0, HStack(spacing: 5) { Text("Hold").font(Face.ui(12, .medium)).foregroundStyle(Tone.muted); Keycap(label: m.talkKey.label, size: 14) }, "Talk")
                    divider
                    row(t, 1, HStack(spacing: 4) { Keycap(label: m.talkKey.label, size: 14); Keycap(label: m.talkKey.label, size: 14) }, "Hands-free")
                    divider
                    row(t, 2, Keycap(label: "esc", size: 14), "Cancel")
                    divider
                    row(t, 3, HStack(spacing: 2) {
                        ForEach(0..<5, id: \.self) { i in Capsule().fill(.white).frame(width: 2, height: [4, 8, 6, 9, 5][i]) }
                    }
                    .frame(width: 40, height: 20).background(Capsule().fill(Tone.red)), "Live, with earphones")
                }
                .padding(.horizontal, 18).padding(.vertical, 6)
                .frame(width: 310)
                .surface(16)
            }
        }
        private var divider: some View { Rectangle().fill(Color(hex: 0xEEF1F5)).frame(height: 1) }
        private func row(_ t: Double, _ i: Int, _ key: some View, _ text: String) -> some View {
            let at = 0.25 + 0.3 * Double(i)
            return HStack(spacing: 14) {
                key.frame(width: 74, alignment: .leading)
                Text(text).font(Face.ui(13, .medium)).foregroundStyle(Tone.navy)
                Spacer(minLength: 0)
            }
            .frame(height: 48)
            .opacity(ramp(t, at, at + 0.3))
            .offset(x: 10 * (1 - ramp(t, at, at + 0.3)))
        }
    }
}
