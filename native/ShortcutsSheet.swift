import AppKit
import SwiftUI

/// The Siri-themed Shortcuts sheet, driving Yapper's real shortcut editor: the draft, live key
/// capture (including Fn), validation and saving all live in FlowModel.
struct ShortcutsSheet: View {
    @ObservedObject var model: FlowModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Shortcuts").font(Type.ui(20, .bold)).foregroundStyle(Ink.text)
                    Text("Choose how you start dictation in Yapper.")
                        .font(Type.rowHint).foregroundStyle(Ink.muted)
                }
                Spacer()
                Button { model.shortcutEditorOpen = false } label: {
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
            .padding(.horizontal, 26).padding(.top, 24).padding(.bottom, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ShortcutSection(model: model, role: .hold, title: "Hold to talk",
                                    desc: "Press and hold, speak, then release to type it. Double-tap it for hands-free.")
                    ShortcutSection(model: model, role: .handsFree, title: "Hands-free mode",
                                    desc: "Press once to start, again to stop. Press twice quickly to turn Live dictate on or off (earphones needed).")
                    if model.shortcutCapture != nil {
                        Text("Press your keys together, or a mouse side or middle button, then release to confirm. Esc cancels.")
                            .font(Type.rowHint).foregroundStyle(Ink.muted)
                    }
                    if !model.shortcutError.isEmpty {
                        Text(model.shortcutError).font(Type.rowHint).foregroundStyle(Ink.danger)
                    }
                    if !model.shortcutStatus.isEmpty {
                        Text(model.shortcutStatus).font(Type.rowHint).foregroundStyle(recordingAccent)
                    }
                }
                .padding(.horizontal, 26).padding(.bottom, 20)
            }

            HStack {
                Button("Reset to Default", action: model.resetShortcuts).buttonStyle(SoftButtonStyle())
                Spacer()
                Button("Done", action: model.applyShortcutDraft)
                    .buttonStyle(ProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.shortcutCapture != nil)
            }
            .padding(.horizontal, 26).padding(.vertical, 18)
            .background(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        }
        .frame(width: 600, height: 560)
        .background(Ink.page)
        .preferredColorScheme(.dark)
    }
}

// MARK: - One action (Hold to talk / Hands-free) and its bindings

private struct ShortcutSection: View {
    @ObservedObject var model: FlowModel
    let role: ShortcutRole
    let title: String
    let desc: String

    private var bindings: [ShortcutBinding] { model.shortcutDraft[role] }
    private func capturing(_ index: Int?) -> Bool {
        model.shortcutCapture == FlowModel.CaptureTarget(role: role, index: index)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(Type.rowTitle).foregroundStyle(Ink.text)
                Text(desc).font(Type.rowHint).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 180, alignment: .leading)

            VStack(spacing: 8) {
                ForEach(bindings.indices, id: \.self) { i in row(i) }
                if capturing(nil) {
                    RecordingField(labels: model.shortcutLiveLabels, cancel: model.stopCapture)
                } else if bindings.isEmpty {
                    Button { model.captureShortcut(role, index: nil) } label: {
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
        }
        .padding(16)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.04), lineWidth: 1))
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        if capturing(i) {
            RecordingField(labels: model.shortcutLiveLabels, cancel: model.stopCapture)
        } else {
            HStack(spacing: 8) {
                FieldShell {
                    HStack(spacing: 6) {
                        ForEach(bindings[i].labels.indices, id: \.self) { k in KeyCap(text: bindings[i].labels[k]) }
                        Spacer(minLength: 8)
                        IconButton(symbol: "pencil") { model.captureShortcut(role, index: i) }
                            .accessibilityLabel("Edit \(title) shortcut \(i + 1)")
                        IconButton(symbol: "trash") { model.removeShortcut(role, index: i) }
                            .accessibilityLabel("Remove \(title) shortcut \(i + 1)")
                    }
                }
                // The last binding carries the "+" that adds another (Yapper allows up to four).
                if i == bindings.count - 1, bindings.count < 4, !capturing(nil) {
                    AddButton { model.captureShortcut(role, index: nil) }
                }
            }
        }
    }
}

// MARK: - Pieces

private let fieldFill = Palette.hex(0x3C3836)
private let recordingAccent = Palette.hex(0xE8B04B)   // warm amber, legible on the dark card

private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Ink.text)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minWidth: 26, minHeight: 24)
            .background(Ink.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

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
                    .strokeBorder(recording ? recordingAccent : Color.white.opacity(0.07), lineWidth: recording ? 1.5 : 1)
            )
    }
}

/// A field that is listening for keys; shows them live as the user presses.
private struct RecordingField: View {
    let labels: [String]
    let cancel: () -> Void
    var body: some View {
        FieldShell(recording: true) {
            HStack(spacing: 6) {
                if labels.isEmpty {
                    Image(systemName: "keyboard.badge.ellipsis").font(.system(size: 12)).foregroundStyle(recordingAccent)
                    Text("Press keys or a mouse button…").font(Type.rowHint).foregroundStyle(recordingAccent)
                } else {
                    ForEach(labels.indices, id: \.self) { KeyCap(text: labels[$0]) }
                }
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(.plain)
                    .font(Type.ui(12, .medium)).foregroundStyle(Ink.muted)
            }
        }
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

/// High-contrast "Done" pill on the dark sheet.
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
