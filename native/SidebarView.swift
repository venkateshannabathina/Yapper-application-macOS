import SwiftUI

/// Your dictations, newest first, grouped by month. Picking one scrolls the thread to it.
struct SidebarView: View {
    @Environment(Store.self) private var store
    @EnvironmentObject private var model: FlowModel

    private static let month: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("LLLL"); return f }()
    private static let monthYear: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("LLLL yyyy"); return f }()

    private var sections: [(String, [TranscriptEntry])] {
        let calendar = Calendar.current, thisYear = calendar.component(.year, from: Date())
        var order: [String] = [], groups: [String: [TranscriptEntry]] = [:]
        for entry in model.history {
            let title = (calendar.component(.year, from: entry.date) == thisYear ? Self.month : Self.monthYear).string(from: entry.date)
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(entry)
        }
        return order.map { ($0, groups[$0]!) }
    }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections, id: \.0) { section, items in
                    Text(section)
                        .font(Fonts.sectionHeader)
                        .foregroundStyle(Palette.secondary)
                        .padding(.leading, M.sectionHeaderX)
                        .frame(width: M.rowWidth, height: M.sectionHeaderHeight, alignment: .topLeading)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(items) { entry in
                        DictationRow(entry: entry, selected: store.focusedEntry == entry.id)
                            .onTapGesture { store.focusedEntry = entry.id }
                    }
                }
            }
        }
        .scrollIndicators(.visible)
        .contentMargins(.bottom, 16, for: .scrollContent)
        .contentMargins(.bottom, 16, for: .scrollIndicators)
        .toolbarTopEdge()
        .accessibilityLabel("Sidebar")
    }
}

extension View {
    /// Lets content scroll under the 52 pt toolbar band (where `TopEdgeBlur` blurs it);
    /// the resting first item still starts at y = 52.
    @ViewBuilder func toolbarTopEdge() -> some View {
        if #available(macOS 26.0, *) {
            self.safeAreaBar(edge: .top, spacing: 0) {
                Color.clear.frame(height: M.toolbarHeight)
            }
        } else {
            self.contentMargins(.top, M.toolbarHeight, for: .scrollContent)   // pre-macOS 26
        }
    }

    /// Exact 13 pt preview line pitch on macOS 26+; tight line spacing before that.
    @ViewBuilder func previewLineHeight() -> some View {
        if #available(macOS 26.0, *) { self.lineHeight(.exact(points: 13)) } else { self.lineSpacing(-1) }
    }
}

private struct DictationRow: View {
    let entry: TranscriptEntry
    let selected: Bool

    /// The assistant's summary when there is one, otherwise where the dictation went.
    private var preview: String {
        if let reply = entry.reply { return reply.summary }
        if let agent = entry.agent { return "Sent to \(agent)" }
        return entry.date.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: M.titleSubtitleSpacing) {
            Text(entry.text)
                .font(Fonts.rowTitle)
                .foregroundStyle(Palette.rowTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(preview)
                .font(Fonts.rowSubtitle)
                .foregroundStyle(Palette.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .previewLineHeight()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, M.textInset)
        .frame(width: M.cellWidth, height: M.conversationRowHeight, alignment: .leading)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: M.selectionRadius, style: .continuous)
                    .fill(Palette.selection)
            }
        }
        .padding(.leading, M.cellInset)
        .frame(width: M.rowWidth, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
            }
        }
    }
}
