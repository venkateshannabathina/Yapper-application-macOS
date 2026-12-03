import AppKit
import SwiftUI

// MARK: - Model

/// One shortcut: a set of modifier flags and an optional key. `keyLabel == nil` means a
/// modifier-only binding like "fn". Stored as its display pieces so it survives a relaunch
/// without needing the original event.
struct KeyCombo: Codable, Hashable, Identifiable {
    var id = UUID()
    var modifiers: UInt           // NSEvent.ModifierFlags raw value, device-independent subset
    var keyLabel: String?         // "Space", "Return", "A", … or nil for modifier-only

    enum CodingKeys: String, CodingKey { case modifiers, keyLabel }  // id is regenerated

    /// The key-caps to render, in Apple order: fn ⌃ ⌥ ⇧ ⌘, then the key.
    var caps: [String] {
        let f = NSEvent.ModifierFlags(rawValue: modifiers)
        var out: [String] = []
        if f.contains(.function) { out.append("fn") }
        if f.contains(.control)  { out.append("⌃") }
        if f.contains(.option)   { out.append("⌥") }
        if f.contains(.shift)    { out.append("⇧") }
        if f.contains(.command)  { out.append("⌘") }
        if let keyLabel { out.append(keyLabel) }
        return out.isEmpty ? ["—"] : out
    }

    var display: String { caps.joined(separator: " ") }

    static let function = KeyCombo(modifiers: NSEvent.ModifierFlags.function.rawValue, keyLabel: nil)
    static let functionSpace = KeyCombo(modifiers: NSEvent.ModifierFlags.function.rawValue, keyLabel: "Space")
}

// MARK: - Sheet

struct ShortcutsSheet: View {
    @Environment(YapperSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = settings
        VStack(spacing: 0) {
            // Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Shortcuts").font(Type.ui(20, .bold)).foregroundStyle(Ink.text)
                    Text("Choose how you start dictation in Yapper.")
                        .font(Type.rowHint).foregroundStyle(Ink.muted)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Ink.muted)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 26)
            .padding(.top, 24)
            .padding(.bottom, 18)

            ScrollView {
                VStack(spacing: 16) {
                    ShortcutSection(
                        title: "Hold to talk",
                        desc: "Press and hold, speak, then release to type it.",
                        combos: $settings.holdShortcuts)
                    ShortcutSection(
                        title: "Hands-free mode",
                        desc: "Tap to start, tap again to stop — Yapper sends it for you.",
                        combos: $settings.handsFreeShortcuts)
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.automatic)

            // Footer
            HStack {
                Button("Reset to Default") { settings.resetShortcuts() }
                    .buttonStyle(SoftButtonStyle())
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(ProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 18)
            .background(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        }
        .frame(width: 600, height: 560)
        .background(Ink.page)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Section (one action, a list of bindings)

private struct ShortcutSection: View {
    let title: String
    let desc: String
    @Binding var combos: [KeyCombo]

    private enum Mode: Equatable { case idle, editing(Int), adding }
    @State private var mode: Mode = .idle

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(Type.rowTitle).foregroundStyle(Ink.text)
                Text(desc).font(Type.rowHint).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 180, alignment: .leading)

            VStack(spacing: 8) {
                ForEach(combos.indices, id: \.self) { i in
                    bindingRow(i)
                }
                if mode == .adding {
                    RecorderField(label: nil) { commit($0) } onCancel: { mode = .idle }
                } else if combos.isEmpty {
                    emptyAddRow
                }
            }
        }
        .padding(16)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.04), lineWidth: 1))
    }

    @ViewBuilder private func bindingRow(_ i: Int) -> some View {
        if mode == .editing(i) {
            RecorderField(label: nil) { combos[i] = $0; mode = .idle } onCancel: { mode = .idle }
        } else {
            HStack(spacing: 8) {
                FieldShell {
                    HStack(spacing: 6) {
                        ForEach(combos[i].caps, id: \.self) { KeyCap(text: $0) }
                        Spacer(minLength: 8)
                        IconButton(symbol: "pencil") { mode = .editing(i) }
                        IconButton(symbol: "trash") {
                            combos.remove(at: i)
                            mode = .idle
                        }
                    }
                }
                // The last binding carries the "+" that adds another, like the reference sheet.
                if i == combos.count - 1 {
                    AddButton { mode = .adding }
                }
            }
        }
    }

    private var emptyAddRow: some View {
        HStack(spacing: 8) {
            Button { mode = .adding } label: {
                FieldShell {
                    HStack {
                        Text("Click to add a shortcut").font(Type.rowHint).foregroundStyle(Ink.muted)
                        Spacer()
                        Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(Ink.muted)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func commit(_ combo: KeyCombo) {
        combos.append(combo)
        mode = .idle
    }
}

// MARK: - Pieces

private let fieldFill = Palette.hex(0x3C3836)
private let recordingAccent = Palette.hex(0xE8B04B)   // warm amber, legible on the dark card

/// A key-cap chip ("fn", "⌘", "Space").
private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Ink.text)
            .padding(.horizontal, 8)
            .frame(minWidth: 26, minHeight: 24)
            .background(Ink.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

/// The rounded field that holds caps or a recording prompt.
private struct FieldShell<Content: View>: View {
    var recording: Bool = false
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 12)
            .frame(height: 42)
            .frame(maxWidth: .infinity)
            .background(fieldFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(recording ? recordingAccent : Color.white.opacity(0.07),
                                  lineWidth: recording ? 1.5 : 1)
            )
    }
}

private struct IconButton: View {
    let symbol: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5))
                .foregroundStyle(hovering ? Ink.text : Ink.muted)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct AddButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Ink.text)
                .frame(width: 42, height: 42)
                .background(Ink.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Add another shortcut")
        .accessibilityLabel("Add another shortcut")
    }
}

/// A field that is actively recording a key press.
private struct RecorderField: View {
    let label: String?
    let onCapture: (KeyCombo) -> Void
    let onCancel: () -> Void

    var body: some View {
        FieldShell(recording: true) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .font(.system(size: 12)).foregroundStyle(recordingAccent)
                Text("Press keys…  (Esc to cancel)")
                    .font(Type.rowHint).foregroundStyle(recordingAccent)
                Spacer()
            }
        }
        .background(ShortcutRecorder(onCapture: onCapture, onCancel: onCancel).frame(width: 0, height: 0))
    }
}

// MARK: - Native key capture

private struct ShortcutRecorder: NSViewRepresentable {
    let onCapture: (KeyCombo) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> RecorderNSView {
        let v = RecorderNSView()
        v.onCapture = onCapture
        v.onCancel = onCancel
        return v
    }
    func updateNSView(_ v: RecorderNSView, context: Context) {
        v.onCapture = onCapture
        v.onCancel = onCancel
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
    }
}

final class RecorderNSView: NSView {
    var onCapture: ((KeyCombo) -> Void)?
    var onCancel: (() -> Void)?
    private var armed: UInt = 0
    private var keyFired = false

    override var acceptsFirstResponder: Bool { true }

    private func indep(_ event: NSEvent) -> NSEvent.ModifierFlags {
        event.modifierFlags.intersection([.function, .control, .option, .shift, .command])
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?(); return }   // Escape
        keyFired = true
        onCapture?(KeyCombo(modifiers: indep(event).rawValue, keyLabel: Self.label(for: event)))
    }

    override func flagsChanged(with event: NSEvent) {
        let mods = indep(event).rawValue
        if mods != 0 {
            armed = mods
            keyFired = false
        } else {
            if !keyFired, armed != 0 { onCapture?(KeyCombo(modifiers: armed, keyLabel: nil)) }
            armed = 0
        }
    }

    private static let special: [UInt16: String] = [
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 117: "Fwd Del",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
    ]
    static func label(for event: NSEvent) -> String {
        if let s = special[event.keyCode] { return s }
        if let c = event.charactersIgnoringModifiers, !c.isEmpty {
            return c.uppercased()
        }
        return "Key \(event.keyCode)"
    }
}

// MARK: - Prominent (Done) button, high-contrast on the dark sheet

struct ProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Type.ui(13, .semibold))
            .foregroundStyle(Ink.page)
            .padding(.horizontal, 20)
            .frame(minHeight: 32)
            .background(Ink.text, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
