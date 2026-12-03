import SwiftUI

/// The main pane: the current session's dictations as bubbles, with an assistant's summary under
/// the ones sent to it. A new session shows a short prompt until its first dictation.
struct ConversationView: View {
    @EnvironmentObject private var model: FlowModel

    var body: some View {
        let entries = model.currentEntries
        if entries.isEmpty {
            VStack(spacing: 6) {
                Text("New Session").font(Fonts.answer).foregroundStyle(Palette.answerText)
                Text("Dictate anywhere and it lands here.").font(Fonts.chip).foregroundStyle(Palette.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // A fresh thread per session, so switching starts at that session's latest dictation.
            DictationThread(transcripts: entries.reversed()).id(model.currentSessionID)
        }
    }
}

private struct UserBubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Fonts.bubble)
            .foregroundStyle(Palette.bubbleText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, M.bubbleHPad)
            .padding(.vertical, 7)
            .frame(minHeight: M.bubbleHeight)
            .background {
                // One line: a 33 pt capsule, as in Siri. Longer dictations wrap into a rounded bubble.
                ZStack {
                    RoundedRectangle(cornerRadius: M.bubbleHeight / 2, style: .continuous).fill(Palette.bubble)
                    BubbleTail().fill(Palette.bubble)
                }
            }
            .textSelection(.enabled)
    }
}

/// Yapper's dictated transcripts, oldest first like a chat, shown as Siri user bubbles. A new
/// dictation appears at the bottom and the thread scrolls down to it.
private struct DictationThread: View {
    let transcripts: [TranscriptEntry]
    private static let end = "thread-end"

    var body: some View {
        GeometryReader { geo in
            let column = M.columnWidth(forPane: geo.size.width)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .trailing, spacing: 14) {
                        ForEach(transcripts) { entry in
                            VStack(alignment: .trailing, spacing: 0) {
                                UserBubble(text: entry.text)
                                    .frame(maxWidth: column * 0.8, alignment: .trailing)
                                    .help(entry.date.formatted(date: .abbreviated, time: .shortened))
                                // Sent to an assistant: its summary sits under the bubble, like Siri's answer.
                                if let agent = entry.agent {
                                    AgentReplyView(agent: agent, reply: entry.reply, sent: entry.date, expectsReply: entry.requestID != nil)
                                        .padding(.top, M.answerTop - M.bubbleTop - M.bubbleHeight)
                                        .padding(.bottom, 18)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .id(entry.id)
                        }
                        // Scroll target below the newest entry, so its chip and speaker button
                        // stop clear of the window's bottom edge.
                        Color.clear.frame(height: 40).id(Self.end)
                    }
                    .padding(.top, M.bubbleTop - M.toolbarHeight)
                    .padding(.trailing, M.bubbleColumnInset)
                    .frame(width: column, alignment: .trailing)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.automatic)
                .toolbarTopEdge()
                .onAppear { DispatchQueue.main.async { proxy.scrollTo(Self.end, anchor: .bottom) } }
                .onChange(of: transcripts.last?.id) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
                }
                // An agent's summary arriving under the latest bubble makes it taller; keep it in view.
                .onChange(of: transcripts.last?.reply?.summary) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
                }
            }
        }
    }
}

/// An assistant's report in Siri's answer layout: one sentence, short bullets, then a chip
/// naming who answered. Until the report arrives it says the request is with the assistant.
private struct AgentReplyView: View {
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
                    .font(Fonts.answer)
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

/// Tail measured from the @2x capture: it leaves the bottom edge ≈12.5 pt from the right,
/// curls to a rounded tip ≈4 pt inside the right edge and 4 pt below the bubble, and
/// rejoins the right side ≈9 pt above the bottom. Drawn separately so winding never cuts a notch.
private struct BubbleTail: Shape {
    func path(in r: CGRect) -> Path {
        Path { t in
            t.move(to: CGPoint(x: r.maxX - 14, y: r.maxY - 2))
            t.addQuadCurve(to: CGPoint(x: r.maxX - 4.5, y: r.maxY + 3.5),
                           control: CGPoint(x: r.maxX - 8, y: r.maxY + 0.5))
            t.addQuadCurve(to: CGPoint(x: r.maxX - 2.5, y: r.maxY + 2.5),
                           control: CGPoint(x: r.maxX - 2.5, y: r.maxY + 4.8))
            t.addQuadCurve(to: CGPoint(x: r.maxX - 1, y: r.maxY - 10),
                           control: CGPoint(x: r.maxX - 4.5, y: r.maxY - 3))
            t.addLine(to: CGPoint(x: r.maxX - 14, y: r.maxY - 10))
            t.closeSubpath()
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
