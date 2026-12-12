import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case modes, voice, agents, privacy, account, about
    var id: Self { self }
    var title: String {
        switch self {
        case .modes: "Modes"
        case .voice: "Voice"
        case .agents: "Agents"
        case .privacy: "Privacy"
        case .account: "Account"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .modes: "waveform"
        case .voice: "mic.fill"
        case .agents: "sparkles"
        case .privacy: "lock.fill"
        case .account: "person.crop.circle"
        case .about: "info.circle"
        }
    }
}

struct SettingsWindow: View {
    @Bindable private var store = Store.shared
    /// When shown inside the Siri window, the back button occupies the top-left, so the sidebar
    /// drops its wordmark and imposes no window min-size.
    var embedded = false

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(tab: $store.settingsTab, embedded: embedded)
                .frame(width: 212)
                .background(Ink.sidebar)
                // Trailing hairline, like the Siri window's sidebar edge.
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Ink.edge)
                        .frame(width: 1 / (NSScreen.main?.backingScaleFactor ?? 2))
                }
            Group {
                switch store.settingsTab {
                case .modes: ModesPage()
                case .voice: VoicePage()
                case .agents: AgentsPage()
                case .privacy: PrivacyPage()
                case .account: AccountPage()
                case .about: AboutPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Ink.page)
        }
        .ignoresSafeArea()
        .frame(minWidth: embedded ? nil : 760, minHeight: embedded ? nil : 520)
        .font(Type.ui(13))
        .preferredColorScheme(.light)
    }
}

private struct Sidebar: View {
    @Binding var tab: SettingsTab
    var embedded = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if embedded {
                // The back button sits in this band; just clear the traffic-light row.
                Color.clear.frame(height: 52)
            } else {
                // App identity sits where the title would be; the title bar is hidden, like the Siri window.
                HStack(spacing: 8) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Ink.text)
                    Text("Yapper")
                        .font(Type.ui(15, .semibold))
                        .foregroundStyle(Ink.text)
                }
                .padding(.leading, 14)
                .padding(.top, 56)
                .padding(.bottom, 18)
            }

            VStack(spacing: 3) {
                ForEach(SettingsTab.allCases) { item in
                    SidebarItem(item: item, selected: item == tab) { tab = item }
                }
            }

            Spacer(minLength: 20)

            Divider().overlay(Ink.line).padding(.horizontal, 10)
            // Signing out lives on the Account page, behind a confirmation.
            Text("Yapper \(version)")
                .font(Type.ui(12))
                .foregroundStyle(Ink.muted)
                .padding(.horizontal, 14)
            .padding(.vertical, 14)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct SidebarItem: View {
    let item: SettingsTab
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: item.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Ink.text : Ink.muted)
                    .frame(width: 20)
                Text(item.title)
                    .font(Type.sidebarItem)
                    .foregroundStyle(Ink.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Ink.selection : (hovering ? Color.black.opacity(0.04) : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
