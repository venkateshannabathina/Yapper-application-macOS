import SwiftUI

/// Your sessions, most recent first, grouped by when they were last used. Picking one shows its
/// dictations; new dictations join it.
struct SidebarView: View {
    @EnvironmentObject private var model: FlowModel
    @State private var deleting: DictationSession?

    private static let month: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("LLLL"); return f }()
    private static let monthYear: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("LLLL yyyy"); return f }()

    private static func section(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        if days < 7 { return "Previous 7 Days" }
        if days < 30 { return "Previous 30 Days" }
        return (calendar.component(.year, from: date) == calendar.component(.year, from: Date()) ? month : monthYear).string(from: date)
    }

    private var sections: [(String, [DictationSession])] {
        var order: [String] = [], groups: [String: [DictationSession]] = [:]
        for session in model.sessions {
            let title = Self.section(for: session.updated)
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(session)
        }
        return order.map { ($0, groups[$0]!) }
    }

    var body: some View {
        let current = model.currentSessionID
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                // A new session that has no dictations yet still shows where you are.
                if !model.sessions.contains(where: { $0.id == current }) {
                    NewSessionRow().padding(.bottom, 6)
                }
                ForEach(sections, id: \.0) { section, items in
                    Text(section)
                        .font(Fonts.sectionHeader)
                        .foregroundStyle(Palette.secondary)
                        .padding(.leading, M.sectionHeaderX)
                        .frame(width: M.rowWidth, height: M.sectionHeaderHeight, alignment: .topLeading)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(items) { session in
                        SessionRow(session: session, selected: session.id == current, delete: { deleting = session })
                            .onTapGesture { model.selectSession(session.id) }
                    }
                }
            }
        }
        .scrollIndicators(.visible)
        .contentMargins(.bottom, 16, for: .scrollContent)
        .contentMargins(.bottom, 16, for: .scrollIndicators)
        .toolbarTopEdge()
        .accessibilityLabel("Sessions")
        .confirmationDialog("Delete this session?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { session in
            Button("Delete \(session.entries.count == 1 ? "1 Dictation" : "\(session.entries.count) Dictations")", role: .destructive) { model.deleteSession(session.id) }
        } message: { _ in
            Text("Its dictations and summaries are removed from Yapper. This can't be undone.")
        }
    }
}

extension View {
    /// Lets content scroll under the 52 pt toolbar band, blurred there; the resting first
    /// item still starts at y = 52. macOS 26 blurs it with the system's soft edge, which shows
    /// nothing while nothing is under the toolbar; older systems use `TopEdgeBlur`.
    @ViewBuilder func toolbarTopEdge() -> some View {
        if #available(macOS 26.0, *) {
            self.safeAreaBar(edge: .top, spacing: 0) {
                Color.clear.frame(height: M.toolbarHeight)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self.contentMargins(.top, M.toolbarHeight, for: .scrollContent)   // pre-macOS 26
        }
    }

    /// Exact 13 pt preview line pitch on macOS 26+; tight line spacing before that.
    @ViewBuilder func previewLineHeight() -> some View {
        if #available(macOS 26.0, *) { self.lineHeight(.exact(points: 13)) } else { self.lineSpacing(-1) }
    }
}

/// The selected row for a session that has nothing in it yet.
private struct NewSessionRow: View {
    var body: some View {
        RowLayout(title: "New Session", subtitle: "Dictate to start", selected: true)
    }
}

private struct SessionRow: View {
    let session: DictationSession
    let selected: Bool
    let delete: () -> Void

    /// The latest assistant summary when there is one, otherwise how much is in it and when.
    private var subtitle: String {
        if let summary = session.entries.first(where: { $0.reply != nil })?.reply?.summary { return summary }
        let count = session.entries.count == 1 ? "1 dictation" : "\(session.entries.count) dictations"
        return "\(count) · \(session.updated.formatted(date: .abbreviated, time: .shortened))"
    }

    var body: some View {
        RowLayout(title: session.title, subtitle: subtitle, selected: selected)
            .contextMenu {
                Button("Copy Session") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.entries.reversed().map(\.text).joined(separator: "\n\n"), forType: .string)
                }
                Divider()
                Button("Delete Session…", role: .destructive, action: delete)
            }
    }
}

private struct RowLayout: View {
    let title: String
    let subtitle: String
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: M.titleSubtitleSpacing) {
            Text(title)
                .font(Fonts.rowTitle)
                .foregroundStyle(Palette.rowTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(subtitle)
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
