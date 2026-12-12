import AppKit
import SwiftUI

// MARK: - Palette
//
// The settings window is dressed in the Siri recreation's own theme: it reuses `Palette`
// (the measured Siri colours in Metrics.swift) and adds only the few card/control tones the
// main window doesn't expose. Everything is dark and warm, like the Siri window.

enum Ink {
    static let page = Palette.content                 // #2B2929 — same as the conversation pane
    static let sidebar = Palette.sidebar              // #332B29 — same as the Siri sidebar
    static let card = Palette.hex(0x343030)           // raised surface, one step above the page
    static let control = Palette.hex(0x4A4442)        // soft button fill
    static let controlHover = Palette.hex(0x544C4A)   // = Siri selection
    static let selection = Palette.selection          // #544C4A — sidebar selection capsule
    static let line = Color.white.opacity(0.06)       // hairline between rows
    static let edge = Palette.divider                 // #514A49 — sidebar trailing hairline
    static let text = Palette.hex(0xF2F1F0)
    static let muted = Palette.hex(0x9A938F)          // secondary text, lifted for card contrast
    static let danger = Palette.hex(0xFF6B5E)
}

// MARK: - Type (system font, matching the Siri window — no serif, no custom face)

enum Type {
    /// Kept so the app's launch code can call it; the settings UI uses the system font now.
    static func registerFonts() {}

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
    static let pageTitle = Font.system(size: 24, weight: .bold)
    static let sectionLabel = Font.system(size: 12.5, weight: .semibold)
    static let rowTitle = Font.system(size: 13.5, weight: .semibold)
    static let rowHint = Font.system(size: 12.5)
    static let sidebarItem = Font.system(size: 13.5, weight: .medium)
}

// MARK: - Building blocks

/// A page: title, optional intro, then a stack of cards. Content column is capped and left-aligned.
struct SettingsPage<Content: View>: View {
    let title: String
    var intro: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(Type.pageTitle)
                    .foregroundStyle(Ink.text)
                    .padding(.bottom, intro == nil ? 24 : 8)
                if let intro {
                    Text(intro)
                        .font(Type.rowHint)
                        .foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 22)
                }
                VStack(alignment: .leading, spacing: 22) { content }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 46)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .background(Ink.page)
    }
}

/// A titled group of rows on one rounded card.
struct SettingsCard<Content: View>: View {
    var label: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let label {
                Text(label)
                    .font(Type.sectionLabel)
                    .foregroundStyle(Ink.muted)
                    .padding(.leading, 4)
            }
            VStack(spacing: 0) {
                if #available(macOS 15.0, *) {
                    Group(subviews: content) { rows in
                        ForEach(rows.indices, id: \.self) { i in
                            rows[i]
                            if i < rows.count - 1 {
                                Rectangle().fill(Ink.line).frame(height: 1)
                            }
                        }
                    }
                } else {
                    content   // macOS 14: same rows, without the hairlines between them
                }
            }
            .padding(.horizontal, 18)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.04), lineWidth: 1)
            )
        }
    }
}

/// Title and short hint on the left, one native control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var hint: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Type.rowTitle).foregroundStyle(Ink.text)
                if let hint {
                    Text(hint)
                        .font(Type.rowHint)
                        .foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, 15)
        .accessibilityElement(children: .contain)
    }
}

/// Soft filled button (Change, Connect, Delete…), matching the Siri glass-button weight.
struct SoftButtonStyle: ButtonStyle {
    var role: ButtonRole? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Type.ui(13, .semibold))
            .foregroundStyle(role == .destructive ? Ink.danger : Ink.text)
            .padding(.horizontal, 15)
            .frame(minWidth: 100, minHeight: 30)
            .background(Ink.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
