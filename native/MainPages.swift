import SwiftUI

/// Live dictate: one line on what it's for, the keys that turn it on, and once it is on, the new
/// session its dictations go into (newest first).
struct LivePage: View {
    @EnvironmentObject private var model: FlowModel

    var body: some View {
        MainPageScroll {
            Text("Talk through your earphones, away from your keyboard, and Yapper types and sends it for you.")
                .font(.system(size: 15)).foregroundStyle(Palette.answerText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 18)
            HStack(spacing: 8) {
                KeyCap(label: "control")
                Text("+").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.secondary)
                KeyCap(label: "option")
                Text(model.liveOn ? "Double-press again to turn it off" : "Double-press to start")
                    .font(.system(size: 13)).foregroundStyle(Palette.secondary).padding(.leading, 6)
            }
            .padding(.bottom, 28)
            if model.liveOn { LiveSession(entries: model.currentEntries) }
        }
    }
}

/// The session Live started: a box that fills as you talk.
private struct LiveSession: View {
    let entries: [TranscriptEntry]
    var body: some View {
        Text("NEW SESSION")
            .font(.system(size: 11.5, weight: .semibold)).kerning(0.8)
            .foregroundStyle(Palette.secondary)
            .padding(.leading, 4).padding(.bottom, 8)
        MainCard {
            if entries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Live dictate is on").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Palette.rowTitle)
                    Text("Double-tap your earbuds to talk. What you say appears here.")
                        .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Rectangle().fill(Ink.line).frame(height: 1) }
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(entry.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                            .frame(width: 64, alignment: .leading)
                        Text(entry.text)
                            .font(.system(size: 14.5)).foregroundStyle(Palette.answerText)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 14)
                }
            }
        }
    }
}

/// A keyboard key, drawn like the one on the keyboard.
private struct KeyCap: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Palette.rowTitle)
            .padding(.horizontal, 12)
            .frame(minWidth: 64, minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Ink.control))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 0, y: 2)
    }
}




/// A page's scrolling column: left-aligned, capped width, clear of the toolbar band.
struct MainPageScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.top, M.toolbarHeight + 18)
                .padding(.bottom, 36)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .background(Palette.content)
    }
}

/// A raised rounded card, in the settings pages' style.
struct MainCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.04), lineWidth: 1))
    }
}
