import SwiftUI

struct ConversationView: View {
    @Environment(Store.self) private var store
    @EnvironmentObject private var model: FlowModel

    var body: some View {
        ZStack(alignment: .bottom) {
            if let convo = store.selected {
                GeometryReader { geo in
                    let column = M.columnWidth(forPane: geo.size.width)
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Spacer(minLength: 0)
                                UserBubble(text: convo.prompt)
                            }
                            .padding(.top, M.bubbleTop - M.toolbarHeight)
                            .padding(.trailing, M.bubbleColumnInset)

                            AnswerView(answer: convo.answer ?? Answer(text: convo.preview.isEmpty ? "Okay." : convo.preview))
                                .padding(.top, M.answerTop - M.bubbleTop - M.bubbleHeight)
                        }
                        // Reading column: at most 600 pt, centred, never closer than 30 pt to either side.
                        .frame(width: column, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 60)
                    }
                    .scrollIndicators(.automatic)
                    .toolbarTopEdge()
                }
            } else {
                DictationThread(transcripts: model.history.reversed())
            }

            if let notice = store.unavailableNotice {
                Text(notice)
                    .font(Fonts.footer)
                    .foregroundStyle(Palette.footerText)
                    .padding(.bottom, M.footerBaselineFromBottom)
                    .frame(maxWidth: .infinity)
                    // Bubbles scrolling under the notice fade out instead of colliding with it.
                    .background(alignment: .bottom) {
                        LinearGradient(stops: [.init(color: Palette.content.opacity(0), location: 0),
                                               .init(color: Palette.content, location: 0.55)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: 70)
                            .allowsHitTesting(false)
                    }
            }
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
                        // stop above the footer notice rather than under it.
                        Color.clear.frame(height: 90).id(Self.end)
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
    /// Codex runs and read-back answers allow up to 10 minutes; Claude also reports over MCP.
    private let patience: TimeInterval = 11 * 60

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reply, reply.failed {
                Text(reply.summary).font(Fonts.chip).foregroundStyle(Palette.chipText)
            } else if let reply {
                Text(reply.summary)
                    .font(Fonts.answer)
                    .foregroundStyle(Palette.answerText)
                    .lineSpacing(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !reply.bullets.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(reply.bullets.indices, id: \.self) { i in
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Circle()
                                    .fill(Palette.bullet)
                                    .frame(width: M.bulletDiameter, height: M.bulletDiameter)
                                    .frame(width: M.listTextIndent, alignment: .leading)
                                    .offset(x: 1, y: -4)
                                Text(reply.bullets[i])
                                    .font(Fonts.answer)
                                    .foregroundStyle(Palette.answerText)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.top, M.answerToListGap)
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
                            Button("Open \(agent)") { Agent.allCases.first { $0.name == agent }?.appURL.map { NSWorkspace.shared.open($0) } }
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

private struct AnswerView: View {
    let answer: Answer
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(answer.text)
                .font(Fonts.answer)
                .foregroundStyle(Palette.answerText)
                .lineSpacing(0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if !answer.links.isEmpty {
                VStack(alignment: .leading, spacing: M.listRowPitch - M.listRowHeight) {
                    ForEach(answer.links, id: \.title) { link in
                        HStack(spacing: 0) {
                            Circle()
                                .fill(Palette.bullet)
                                .frame(width: M.bulletDiameter, height: M.bulletDiameter)
                                .frame(width: M.listTextIndent, alignment: .leading)
                                .offset(x: 1)
                            Button { openURL(link.url) } label: {
                                Text(link.title)
                                    .font(Fonts.answer)
                                    .underline()
                                    .foregroundStyle(Palette.answerText)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(.isLink)
                        }
                        .frame(height: M.listRowHeight)
                    }
                }
                .padding(.top, M.answerToListGap)
            }

            if store.showSources, let first = answer.sources.first {
                HStack(spacing: M.chipSpacing) {
                    Button { openURL(first.url) } label: { Chip(text: first.domain) }
                        .buttonStyle(.plain)
                    if answer.sources.count > 1 {
                        Chip(text: "+\(answer.sources.count - 1)", square: true)
                            .accessibilityLabel("+\(answer.sources.count - 1) sources")
                    }
                }
                .padding(.top, M.listToSourcesGap)
                .offset(x: -2)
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
    var square = false
    var body: some View {
        Text(text)
            .font(Fonts.chip)
            .foregroundStyle(Palette.chipText)
            .padding(.horizontal, square ? 4 : M.chipHPad)
            .frame(minWidth: M.chipHeight, minHeight: M.chipHeight)
            .background(Capsule().fill(Palette.chip))
    }
}
