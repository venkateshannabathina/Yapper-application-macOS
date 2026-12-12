import SwiftUI

/// Home: every dictation, newest first, in one box per day (Today, Yesterday, then dates), with
/// its time and a copy button. An assistant's summary sits under the dictations sent to it.
struct ConversationView: View {
    @EnvironmentObject private var model: FlowModel

    private var days: [(String, [TranscriptEntry])] {
        var order: [String] = [], groups: [String: [TranscriptEntry]] = [:]
        for entry in model.history.sorted(by: { $0.date > $1.date }) {
            let day = Self.day(entry.date)
            if groups[day] == nil { order.append(day) }
            groups[day, default: []].append(entry)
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
        if model.history.isEmpty {
            VStack(spacing: 6) {
                Text("Yapper").font(Fonts.answer).foregroundStyle(Palette.answerText)
                Text("Dictate anywhere and it lands here.").font(Fonts.chip).foregroundStyle(Palette.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days, id: \.0) { day, entries in
                        Text(day.uppercased())
                            .font(.system(size: 11.5, weight: .semibold)).kerning(0.8)
                            .foregroundStyle(Palette.secondary)
                            .padding(.leading, 4).padding(.bottom, 8)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 { Rectangle().fill(Ink.line).frame(height: 1) }
                                DictationRow(entry: entry)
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
                .frame(maxWidth: .infinity)   // the column sits in the middle of the page
            }
            .scrollIndicators(.automatic)
            .toolbarTopEdge()
            .overlay(alignment: .top) { StatBar(stats: DictationStats(model.history.map { ($0.date, $0.text) })) }
        }
    }
}

/// The counters in the toolbar band: words and dictations on the left, the streak on the right.
/// Worked out from your dictations on this Mac; they roll up to each new total.
private struct StatBar: View {
    let stats: DictationStats
    @Environment(Store.self) private var store
    var body: some View {
        HStack(spacing: 8) {
            StatPill(value: stats.totalWords, label: stats.totalWords == 1 ? "word" : "words", symbol: "text.bubble.fill",
                     colors: [Palette.hex(0x8B5CF6), Palette.hex(0x3B82F6)])
            StatPill(value: stats.dictations, label: stats.dictations == 1 ? "dictation" : "dictations", symbol: "waveform",
                     colors: [Palette.hex(0x14B8A6), Palette.hex(0x22C55E)])
            Spacer(minLength: 8)
            StatPill(value: stats.streak, label: stats.streak == 1 ? "day streak" : "day streak", symbol: "flame.fill",
                     colors: [Palette.hex(0xF97316), Palette.hex(0xEC4899)])
        }
        .padding(.horizontal, 16)
        // With the sidebar closed, clear of the traffic lights and the sidebar button.
        .padding(.leading, store.sidebarVisible ? 0 : M.sidebarToggleCenter.x + M.glassButtonDiameter / 2 - 4)
        .frame(height: M.toolbarHeight)
    }
}

/// A glossy gradient capsule: an icon, a number that rolls up to its value, and a label.
private struct StatPill: View {
    let value: Int
    let label: String
    let symbol: String
    let colors: [Color]
    @State private var shown = 0

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
            Text(shown.formatted())
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(shown)))
            Text(label)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .opacity(0.85)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background {
            Capsule().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            // The shine: a soft highlight across the top half.
            Capsule().fill(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0)], startPoint: .top, endPoint: .center))
        }
        .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
        .shadow(color: (colors.last ?? .clear).opacity(0.45), radius: 8, y: 2)
        .onAppear { roll(to: value) }
        .onChange(of: value) { _, new in roll(to: new) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }

    private func roll(to target: Int) {
        withAnimation(.spring(response: 0.9, dampingFraction: 0.85)) { shown = target }
    }
}

/// The time, the words, and a copy button; an assistant's summary underneath when there is one.
private struct DictationRow: View {
    let entry: TranscriptEntry
    @State private var copied = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 10) {
                Text(entry.text)
                    .font(.system(size: 14.5)).foregroundStyle(Palette.answerText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let agent = entry.agent {
                    AgentReplyView(agent: agent, reply: entry.reply, sent: entry.date, expectsReply: entry.requestID != nil)
                }
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.chipText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Palette.chip))
            }
            .buttonStyle(.plain)
            .help(copied ? "Copied" : "Copy")
            .accessibilityLabel("Copy")
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }
}



/// An assistant's report in Siri's answer layout: one sentence, short bullets, then a chip
/// naming who answered. Until the report arrives it says the request is with the assistant.
struct AgentReplyView: View {
    let agent: String
    let reply: TranscriptEntry.Reply?
    let sent: Date
    /// False when the message went into an open chat that can't report back (ChatGPT's chat).
    let expectsReply: Bool
    /// Codex runs take up to 10 minutes and read-back answers up to 30; Claude may also report over MCP.
    private var patience: TimeInterval { agent == "ChatGPT" ? 11 * 60 : 31 * 60 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reply, reply.failed {
                Text(reply.summary).font(Fonts.chip).foregroundStyle(Palette.chipText)
            } else if let reply {
                Text(reply.summary)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.answerText)
                    .lineSpacing(0.5)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                // Two lines only: what was done (above), then one suggestion, quieter.
                if let suggestion = reply.bullets.first {
                    Label {
                        Text(suggestion)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    } icon: {
                        Image(systemName: "lightbulb")
                    }
                    .font(Fonts.chip)
                    .foregroundStyle(Palette.chipText)
                    .lineLimit(2)
                    .padding(.top, 8)
                }
                HStack(spacing: 6) {
                    Chip(text: agent)
                    ReadAloudButton(reply: reply)
                }
                .padding(.top, M.listToSourcesGap)
                .offset(x: -2)
            } else if !expectsReply {
                Text("Sent to your open \(agent) chat").font(Fonts.chip).foregroundStyle(Palette.chipText)
            } else {
                // Re-checked every 30 s so a request that never reports stops saying "working".
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    if context.date.timeIntervalSince(sent) < patience {
                        Text(agent == "ChatGPT" ? "ChatGPT is working on it…" : "Sent to \(agent) · waiting for its summary…")
                            .font(Fonts.chip).foregroundStyle(Palette.chipText)
                    } else {
                        HStack(spacing: 6) {
                            Text("No summary came back.").font(Fonts.chip).foregroundStyle(Palette.chipText)
                            Button("Open \(agent)") { if let url = Agent.allCases.first(where: { $0.name == agent })?.appURL { NSWorkspace.shared.open(url) } }
                                .buttonStyle(.plain).font(Fonts.chip).foregroundStyle(Palette.answerText)
                        }
                    }
                }
            }
        }
    }
}


/// Beside the source chip: switches "Read summary aloud" on or off. Turning it on reads this
/// summary straight away; turning it off stops any reading.
private struct ReadAloudButton: View {
    let reply: TranscriptEntry.Reply
    private var settings: YapperSettingsStore { .shared }
    private var on: Bool { settings.readAloud != .never }

    var body: some View {
        Button {
            if on { settings.readAloud = .never; Speaker.shared.stop() }
            else { settings.readAloud = .handsFreeOnly; Speaker.shared.say(Speaker.passage(reply)) }
        } label: {
            Image(systemName: on ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.chipText)
                .frame(width: M.chipHeight, height: M.chipHeight)
                .background(Circle().fill(Palette.chip))
        }
        .buttonStyle(.plain)
        .help(on ? "Read aloud is on. Click to turn it off." : "Read aloud is off. Click to turn it on and hear this.")
        .accessibilityLabel(on ? "Turn off read aloud" : "Turn on read aloud")
    }
}

private struct Chip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Fonts.chip)
            .foregroundStyle(Palette.chipText)
            .padding(.horizontal, M.chipHPad)
            .frame(minWidth: M.chipHeight, minHeight: M.chipHeight)
            .background(Capsule().fill(Palette.chip))
    }
}
