import SwiftUI

struct SidebarView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.sections, id: \.0) { section, items in
                    Text(section)
                        .font(Fonts.sectionHeader)
                        .foregroundStyle(Palette.secondary)
                        .padding(.leading, M.sectionHeaderX)
                        .frame(width: M.rowWidth, height: M.sectionHeaderHeight, alignment: .topLeading)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(items) { convo in
                        ConversationRow(conversation: convo, selected: store.selection == convo.id)
                            .onTapGesture { store.selection = convo.id }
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

private struct ConversationRow: View {
    let conversation: Conversation
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: M.titleSubtitleSpacing) {
            Text(conversation.title)
                .font(Fonts.rowTitle)
                .foregroundStyle(Palette.rowTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !conversation.preview.isEmpty {
                Text(conversation.preview)
                    .font(Fonts.rowSubtitle)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .previewLineHeight()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
            Button("Pin") {}
            Button("Rename") {}
            Divider()
            Button("Delete", role: .destructive) {}
        }
    }
}
