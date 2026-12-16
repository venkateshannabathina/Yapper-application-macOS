import SwiftUI

/// Teleprompter: in the toolbar band a compose button, a grid / list switch and Quick settings;
/// below them every script you've read, as cards or as Home-style rows grouped by day.
/// Click a script to read it again.
struct TeleprompterPage: View {
    @ObservedObject private var prompter = TeleprompterModel.shared
    @State private var composing = false
    @AppStorage("Teleprompter.grid") private var grid = false

    private var days: [(String, [TeleprompterModel.Script])] {
        var order: [String] = [], groups: [String: [TeleprompterModel.Script]] = [:]
        for script in prompter.scripts {
            let day = Self.day(script.date)
            if groups[day] == nil { order.append(day) }
            groups[day, default: []].append(script)
        }
        return order.map { ($0, groups[$0]!) }
    }
    private static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    var body: some View {
        Group {
            if prompter.scripts.isEmpty {
                VStack(spacing: 6) {
                    Text("Teleprompter").font(Fonts.answer).foregroundStyle(Palette.answerText)
                    Text("Press the pencil to add a script. Yapper follows your voice as you read.")
                        .font(Fonts.chip).foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if grid {
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 18, alignment: .top)], alignment: .leading, spacing: 18) {
                        ForEach(prompter.scripts) { script in
                            ScriptCard(script: script, reading: prompter.isOpen && prompter.current?.id == script.id)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.automatic)
                .toolbarTopEdge()
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days, id: \.0) { day, scripts in
                            Text(day.uppercased())
                                .font(.system(size: 11.5, weight: .semibold)).kerning(0.8)
                                .foregroundStyle(Palette.secondary)
                                .padding(.leading, 4).padding(.bottom, 8)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(scripts.enumerated()), id: \.element.id) { index, script in
                                    if index > 0 { Rectangle().fill(Ink.line).frame(height: 1) }
                                    ScriptRow(script: script, reading: prompter.isOpen && prompter.current?.id == script.id)
                                }
                            }
                            .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.04), lineWidth: 1))
                            .padding(.bottom, 26)
                        }
                    }
                    .frame(maxWidth: M.columnMaxWidth)
                    .padding(.horizontal, M.columnMinMargin)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.automatic)
                .toolbarTopEdge()
            }
        }
        .overlay(alignment: .top) { ActionBar(composing: $composing, grid: $grid) }
        .overlay(alignment: .bottom) {
            if let problem = prompter.problem, !prompter.isOpen {
                Text(problem).font(Fonts.chip).foregroundStyle(Palette.answerText)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Palette.chip))
                    .padding(.bottom, 18)
            }
        }
        .onChange(of: composing) { _, open in if open { prompter.editing = .init(text: "", date: Date()); composing = false } }
        .sheet(item: $prompter.editing) { script in ScriptSheet(script: script) }
    }
}

/// The toolbar band's buttons, where Home has its counters.
private struct ActionBar: View {
    @Binding var composing: Bool
    @Binding var grid: Bool
    @Environment(Store.self) private var store
    @ObservedObject private var prompter = TeleprompterModel.shared
    @State private var quick = false

    var body: some View {
        HStack(spacing: 8) {
            Button { composing = true } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).contentShape(Circle())
                    .glassCircle()
            }
            .buttonStyle(.plain).help("New script").accessibilityLabel("New script")
            ViewSwitch(grid: $grid)
            Spacer(minLength: 8)
            GlassPill(title: "Quick settings", symbol: "slider.horizontal.3", on: quick) { quick.toggle() }
                .popover(isPresented: $quick, arrowEdge: .bottom) { QuickSettings() }
        }
        .padding(.horizontal, 16)
        .padding(.leading, store.sidebarVisible ? 0 : M.sidebarToggleCenter.x + M.glassButtonDiameter / 2 - 4)
        .frame(height: M.toolbarHeight)
    }
}

/// Grid or list, one glass capsule with the chosen side lit.
private struct ViewSwitch: View {
    @Binding var grid: Bool
    var body: some View {
        HStack(spacing: 2) {
            side("square.grid.2x2", "Show as grid", on: grid) { grid = true }
            side("list.bullet", "Show as list", on: !grid) { grid = false }
        }
        .padding(2)
        .glassCapsule()
    }
    private func side(_ symbol: String, _ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.smooth(duration: 0.2)) { action() } }) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(on ? 1 : 0.75))
                .frame(width: 38, height: 30)
                .background(Capsule().fill(Color.white.opacity(on ? 0.14 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A script as a card: a preview of its words on top, its first line and when you read it below.
private struct ScriptCard: View {
    let script: TeleprompterModel.Script
    let reading: Bool
    @State private var hovering = false
    private var title: String {
        let first = script.text.split(whereSeparator: { $0 == "\n" || $0 == "." || $0 == "?" || $0 == "!" }).first.map(String.init) ?? script.text
        return first.trimmingCharacters(in: .whitespaces)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(script.text)
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Palette.answerText.opacity(0.85))
                .lineSpacing(1.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(14)
                .frame(height: 128)
                .clipped()
                .background(Color.black.opacity(0.25))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(Palette.rowTitle).lineLimit(1)
                Text(reading ? "Reading now" : Self.when(script.date))
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(1)
                Text("\(script.words) words").font(.system(size: 11.5)).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Ink.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(reading ? 0.35 : hovering ? 0.14 : 0.06), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { TeleprompterModel.shared.open(script) }
        .contextMenu {
            Button("Read") { TeleprompterModel.shared.open(script) }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(script.text, forType: .string)
            }
            Divider()
            Button("Delete", role: .destructive) { TeleprompterModel.shared.delete(script) }
        }
        .help("Read this script")
    }
    static func when(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "Today, \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday, \(time)" }
        return date.formatted(.dateTime.day().month(.abbreviated)) + ", " + time
    }
}

/// A Liquid Glass capsule: icon and short label.
private struct GlassPill: View {
    let title: String
    let symbol: String
    var on = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12.5, weight: .semibold))
                Text(title).font(.system(size: 12.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(Color.white.opacity(on ? 0.16 : 0)))
            .contentShape(Capsule())
            .glassCapsule()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct QuickSettings: View {
    @ObservedObject private var prompter = TeleprompterModel.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("QUICK SETTINGS").font(.system(size: 11, weight: .bold)).kerning(0.6).foregroundStyle(.secondary)
            Text("Scrolling").foregroundStyle(.secondary)
            Picker("Scrolling", selection: $prompter.followVoice) {
                Text("Follow my voice").tag(true)
                Text("Steady speed").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            row("Speed") {
                Slider(value: $prompter.speed, in: 1...5, step: 0.5).frame(width: 130).disabled(prompter.followVoice)
                Text("\(prompter.speed.formatted(.number.precision(.fractionLength(0...1)))) w/s").monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            }
            row("Font size") {
                Slider(value: $prompter.fontSize, in: 16...48, step: 1).frame(width: 130)
                Text("\(Int(prompter.fontSize))").monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            }
            Divider()
            Text("APPEARANCE").font(.system(size: 11, weight: .bold)).kerning(0.6).foregroundStyle(.secondary)
            Toggle("Solid background", isOn: $prompter.solidBackground).toggleStyle(.switch)
                .help("Off: frosted glass, so you can see what's behind the card.")
            row("Opacity") {
                Slider(value: $prompter.backgroundOpacity, in: 0.1...1).frame(width: 130)
                Text("\(Int((prompter.backgroundOpacity * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            }
            row("Background") {
                HStack(spacing: 8) {
                    ForEach(TeleprompterModel.CardColor.allCases) { color in
                        Button { prompter.cardColor = color } label: {
                            Circle().fill(color.color)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                                .overlay {
                                    if prompter.cardColor == color {
                                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(color.isLight ? .black : .white)
                                    }
                                }
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.plain).help(color.name).accessibilityLabel(color.name)
                    }
                    Button("Reset") { prompter.resetAppearance() }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                }
            }
            row("Presets") {
                Picker("Presets", selection: Binding(get: { prompter.look }, set: { prompter.look = $0 })) {
                    ForEach(TeleprompterModel.Look.allCases) { look in
                        Text(look.name).tag(look).disabled(look == .custom)
                    }
                }
                .labelsHidden().frame(width: 150)
            }
            Divider()
            Toggle("Pause on hover", isOn: $prompter.pauseOnHover).toggleStyle(.switch)
            Toggle("Follow mouse", isOn: $prompter.followMouse).toggleStyle(.switch)
            Toggle("Hide from screen sharing", isOn: $prompter.hideFromSharing).toggleStyle(.switch)
        }
        .font(.system(size: 13))
        .padding(16)
        .frame(width: 300)
    }
    private func row<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack { Text(title); Spacer(); control() }
    }
}

/// New script (empty) or the prompter's ✎ (the script you're reading; saving continues from
/// the same place). Dressed like the rest of the window: the warm page, a card for the text,
/// glass and capsule buttons.
private struct ScriptSheet: View {
    let script: TeleprompterModel.Script
    @State private var text = ""
    @FocusState private var focused: Bool
    private var isNew: Bool { !TeleprompterModel.shared.scripts.contains { $0.id == script.id } }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var words: Int { text.split(whereSeparator: { $0.isWhitespace }).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(isNew ? "New script" : "Edit script").font(.system(size: 17, weight: .bold)).foregroundStyle(Palette.rowTitle)
                Spacer()
                Text(words == 1 ? "1 word" : "\(words) words").font(.system(size: 12)).foregroundStyle(Palette.secondary).monospacedDigit()
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 15)).foregroundStyle(Palette.answerText)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(.horizontal, 12).padding(.vertical, 12)
                if text.isEmpty {
                    Text("Type or paste what you want to say. Words in [brackets] are notes and get skipped.")
                        .font(.system(size: 15)).foregroundStyle(Palette.secondary)
                        .padding(.horizontal, 17).padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 540, height: 260)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
            HStack(spacing: 10) {
                Button { if let clip = NSPasteboard.general.string(forType: .string) { text = clip } } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "doc.on.clipboard").font(.system(size: 12.5, weight: .semibold))
                        Text("Paste from Clipboard").font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 32)
                    .contentShape(Capsule()).glassCapsule()
                }
                .buttonStyle(.plain)
                Spacer()
                Button("Cancel") { TeleprompterModel.shared.editing = nil }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.chipText)
                    .padding(.horizontal, 8)
                    .keyboardShortcut(.cancelAction)
                Button {
                    let model = TeleprompterModel.shared
                    model.editing = nil
                    model.save(script, text: text)
                } label: {
                    Text(isNew ? "Start" : "Save and continue")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(empty ? Palette.secondary : Color.black)
                        .padding(.horizontal, 18).frame(height: 32)
                        .background(Capsule().fill(empty ? Ink.control : Color.white))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(empty)
            }
        }
        .padding(22)
        .background(Palette.content)
        .presentationBackground(Palette.content)
        .environment(\.colorScheme, .dark)
        .onAppear { text = script.text; focused = true }
    }
}

/// The time, the script, its length; copy and delete on the right. Click to read it again.
private struct ScriptRow: View {
    let script: TeleprompterModel.Script
    let reading: Bool
    @State private var copied = false
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(script.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(script.text)
                    .font(.system(size: 14.5)).foregroundStyle(Palette.answerText)
                    .lineSpacing(2).lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(reading ? "\(script.words) words · reading now" : "\(script.words) words")
                    .font(.system(size: 11.5)).foregroundStyle(reading ? Palette.answerText : Palette.secondary)
            }
            HStack(spacing: 6) {
                icon(copied ? "checkmark" : "doc.on.doc", copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(script.text, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                }
                icon("trash", "Delete") { TeleprompterModel.shared.delete(script) }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(reading || hovering ? Color.white.opacity(0.04) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { TeleprompterModel.shared.open(script) }
        .help("Read this script")
    }

    private func icon(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.chipText)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Palette.chip))
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
