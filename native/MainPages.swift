import SwiftUI

/// Live dictation: whether it's on, a switch, and how to use it.
struct LivePage: View {
    @EnvironmentObject private var model: FlowModel

    var body: some View {
        MainPageScroll {
            PageTitle(title: "Live dictation", intro: "Talk through your earphones while you're away from the keyboard. Yapper types what you say, and can send it for you.")
            MainCard {
                MainRow(title: model.liveOn ? "Live dictation is on" : "Live dictation is off",
                        detail: model.liveOn ? "Double-tap your earbuds to talk." : "Connect earphones, then turn it on.") {
                    Button(model.liveOn ? "Turn Off" : "Turn On") { model.toggleLive() }
                        .buttonStyle(SoftButtonStyle())
                }
                Rectangle().fill(Palette.divider).frame(height: 1)
                MainRow(title: "Shortcut", detail: "Press Control and Option together twice to turn it on or off.") { EmptyView() }
                Rectangle().fill(Palette.divider).frame(height: 1)
                MainRow(title: "Talk", detail: "Double-tap your earbuds, or press the wired earphone button. Tap again to stop.") { EmptyView() }
            }
        }
    }
}

/// Insights: a few numbers worked out from your dictations, on this Mac only.
struct InsightsPage: View {
    @EnvironmentObject private var model: FlowModel

    var body: some View {
        let stats = DictationStats(model.history.map { ($0.date, $0.text) })
        MainPageScroll {
            PageTitle(title: "Insights", intro: "Worked out from your dictations on this Mac.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                StatCard(value: stats.totalWords.formatted(), label: "Words dictated")
                StatCard(value: stats.weekWords.formatted(), label: "Words in the last 7 days")
                StatCard(value: stats.dictations.formatted(), label: "Dictations")
                StatCard(value: stats.streak == 1 ? "1 day" : "\(stats.streak) days", label: "Streak")
            }
        }
    }
}

private struct PageTitle: View {
    let title: String
    let intro: String
    var body: some View {
        Text(title).font(.system(size: 30, weight: .bold)).foregroundStyle(Palette.rowTitle).padding(.bottom, 8)
        Text(intro).font(.system(size: 14)).foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 26)
    }
}

private struct MainRow<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var control: Control
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Palette.rowTitle)
                Text(detail).font(.system(size: 13)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }
}

private struct StatCard: View {
    let value: String
    let label: String
    var body: some View {
        MainCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(value).font(.system(size: 28, weight: .bold)).foregroundStyle(Palette.rowTitle)
                Text(label).font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
            .padding(20)
        }
    }
}
