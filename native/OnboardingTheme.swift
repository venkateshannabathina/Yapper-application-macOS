import AppKit
import SwiftUI

// The new onboarding's look: one palette, one type scale, buttons, keycap and motion helpers.
// Everything lives in the `OB` namespace so its short names never meet the rest of Yapper.

extension OB {
    // One palette, one type scale, one spacing scale for every card.
    // Left side: warm cream with ink text. Right side: Yapper's sky (or the dark keyboard).

    enum Tone {
        static let cream = Color(hex: 0xFFF7EE)
        static let ink = Color(hex: 0x15171C)
        static let muted = Color(hex: 0x6B6257)        // 5.6:1 on cream
        static let hair = Color(hex: 0xEADCC9)
        static let soft = Color(hex: 0xF0E3D2)         // secondary button
        static let softHover = Color(hex: 0xE9D9C4)
        static let off = Color(hex: 0xDDD3C6)          // disabled primary
        static let keyEdge = Color(hex: 0xCFC3B3)
        static let green = Color(hex: 0x1F7A45)
        static let blue = Color(hex: 0x2F6FCA)
        static let navy = Color(hex: 0x171F30)
        static let red = Color(hex: 0xE5484D)
        static let skyTop = Color(hex: 0x4F8FE0)
        static let skyBottom = Color(hex: 0xA8CDF4)
        static let night = Color(hex: 0x181818)
        static let shadow = Color(red: 10 / 255, green: 30 / 255, blue: 70 / 255).opacity(0.18)
    }



    enum Face {
        static func register() {
            if let url = Bundle.main.url(forResource: "Figtree", withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        enum W: String { case regular = "Regular", medium = "Medium", semibold = "SemiBold", bold = "Bold" }
        /// Figtree for everything the app says.
        static func ui(_ size: CGFloat, _ w: W = .regular) -> Font {
            .custom("Figtree-\(w.rawValue)", size: size)
        }
        /// Apple's serif for words the person says out loud (Yapper's transcripts are serif).
        static func spoken(_ size: CGFloat) -> Font {
            .system(size: size, weight: .medium, design: .serif)
        }
    }

    enum Asset {
        static func image(_ name: String, _ ext: String) -> NSImage? {
            Bundle.main.url(forResource: name, withExtension: ext).flatMap { NSImage(contentsOf: $0) }
        }
        static let wordmark: NSImage? = {
            let mark = Asset.image("OnboardingWordmark", "svg")
            mark?.isTemplate = true
            return mark
        }()
        static let hand = image("OnboardingHand", "png")
        static var icon: NSImage? { NSApp.applicationIconImage }
        static let keyboard = image("OnboardingKeyboard", "jpg")
        static let claude = image("OnboardingClaude", "svg")
    }

    // MARK: - Buttons

    struct Pill: ButtonStyle {
        enum Kind { case primary, secondary }
        var kind: Kind = .primary
        var width: CGFloat? = nil
        /// Small: for choices inside a card (Change mic, Try again). Full size: Back, Continue, Sign in.
        var small = false
        func makeBody(configuration: Configuration) -> some View {
            PillBody(configuration: configuration, kind: kind, width: width, small: small)
        }
        private struct PillBody: View {
            let configuration: Configuration
            let kind: Kind
            let width: CGFloat?
            let small: Bool
            @Environment(\.isEnabled) private var enabled
            @State private var hover = false
            var body: some View {
                configuration.label
                    .font(Face.ui(small ? 11.5 : 12.5, .semibold))
                    .foregroundStyle(kind == .primary ? Color.white : Tone.ink)
                    .lineLimit(1)
                    .padding(.horizontal, small ? 14 : 18)
                    .frame(width: width, height: small ? 28 : 34)
                    .background(Capsule().fill(fill))
                    .contentShape(Capsule())
                    .scaleEffect(configuration.isPressed ? 0.97 : 1)
                    .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                    .animation(.easeOut(duration: 0.15), value: hover)
                    .onHover { hover = $0 }
            }
            private var fill: Color {
                switch kind {
                case .primary: return enabled ? (hover ? Color(hex: 0x2A2D35) : Tone.ink) : Tone.off
                case .secondary: return hover ? Tone.softHover : Tone.soft
                }
            }
        }
    }

    /// The small links under the buttons (Back, Skip, Terms…).
    struct LinkStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            LinkBody(configuration: configuration)
        }
        private struct LinkBody: View {
            let configuration: Configuration
            @State private var hover = false
            var body: some View {
                configuration.label
                    .font(Face.ui(11, .medium))
                    .foregroundStyle(hover ? Tone.ink : Tone.muted)
                    .underline(hover, color: Tone.ink.opacity(0.5))
                    .opacity(configuration.isPressed ? 0.6 : 1)
                    .contentShape(Rectangle())
                    .onHover { hover = $0 }
            }
        }
    }

    /// A key as it looks on the keyboard: white cap, heavier bottom edge. Lit = held down.
    struct Keycap: View {
        let label: String
        var lit = false
        var size: CGFloat = 13
        var body: some View {
            Text(label)
                .font(Face.ui(size * 0.82, .semibold))
                .foregroundStyle(lit ? Color.white : Tone.ink)
                .padding(.horizontal, size * 0.36)
                .padding(.vertical, size * 0.06)
                .background(
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .fill(lit ? Tone.blue : Color.white)
                        .shadow(color: lit ? Tone.blue.opacity(0.45) : Tone.keyEdge, radius: lit ? size * 0.4 : 0, y: lit ? 0 : 1.5)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .strokeBorder(lit ? Tone.blue : Tone.keyEdge, lineWidth: 1)
                )
                .animation(.easeOut(duration: 0.12), value: lit)
        }
    }

    // MARK: - Motion helpers (every clip is a pure function of time)

    static func ease(_ x: Double) -> Double {
        let c = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }
    /// 0 before a, 1 after b, eased between.
    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { ease((t - a) / (b - a)) }
    /// Rises over a…b, falls over c…d.
    static func hold(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        ramp(t, a, b) * (1 - ramp(t, c, d))
    }
    /// A small overshoot, for things that pop in.
    static func pop(_ t: Double, _ a: Double, _ duration: Double = 0.45) -> Double {
        let x = min(max((t - a) / duration, 0), 1)
        let c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }
    static func typed(_ s: String, _ p: Double) -> String {
        String(s.prefix(Int((Double(s.count) * min(max(p, 0), 1)).rounded(.down))))
    }

    /// Time since this view appeared, looping when a period is given.
    struct Clock<Content: View>: View {
        var period: Double? = nil
        @ViewBuilder let content: (Double) -> Content
        @State private var start = Date()
        var body: some View {
            TimelineView(.animation) { ctx in
                let raw = max(ctx.date.timeIntervalSince(start), 0)
                content(period.map { raw.truncatingRemainder(dividingBy: $0) } ?? raw)
            }
        }
    }
}


extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

extension Color {
    /// Straight sRGB blend; works back to macOS 14 (Color.mix needs 15).
    func blend(_ other: Color, _ f: Double) -> Color {
        guard let a = NSColor(self).usingColorSpace(.sRGB), let b = NSColor(other).usingColorSpace(.sRGB) else { return self }
        let k = CGFloat(min(max(f, 0), 1))
        return Color(.sRGB,
                     red: Double(a.redComponent + (b.redComponent - a.redComponent) * k),
                     green: Double(a.greenComponent + (b.greenComponent - a.greenComponent) * k),
                     blue: Double(a.blueComponent + (b.blueComponent - a.blueComponent) * k),
                     opacity: 1)
    }
}

extension View {
    /// The white surface every clip object sits on.
    func surface(_ radius: CGFloat = 16, fill: Color = .white) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
                .shadow(color: OB.Tone.shadow, radius: 16, y: 6)
        )
    }
    /// White words on the sky: a soft navy shadow keeps them readable over the clouds.
    func readableOnSky() -> some View {
        shadow(color: Color(hex: 0x0B2350).opacity(0.35), radius: 6, y: 1)
    }
    /// A shadow for a finished window-like group: drawn once, from its outline.
    func windowShadow() -> some View {
        compositingGroup().shadow(color: OB.Tone.shadow, radius: 16, y: 6)
    }
}
