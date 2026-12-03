import Foundation
import Observation

struct Source: Hashable {
    var domain: String
    var url: URL
}

struct Answer: Hashable {
    var text: String
    var links: [(title: String, url: URL)] = []
    var sources: [Source] = []

    static func == (a: Answer, b: Answer) -> Bool { a.text == b.text && a.links.map(\.title) == b.links.map(\.title) }
    func hash(into h: inout Hasher) { h.combine(text) }
}

struct Conversation: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var preview: String
    var prompt: String
    var answer: Answer?
    var section: String
}

@MainActor @Observable
final class Store {
    static let shared = Store()

    enum DisplayMode: String, CaseIterable, Identifiable {
        case conversations = "Conversations", recaps = "Recaps"
        var id: Self { self }
    }

    var displayMode: DisplayMode = .conversations
    var showSources = true
    var sidebarVisible = true
    /// When true, the main window shows the settings pages (with a back button) in place of Siri.
    var showingSettings = false
    var conversations: [Conversation]
    var selection: Conversation.ID?
    /// Observed state of the reference capture: the composer is replaced by this notice
    /// (CampoUIInternal key `siriClassicSiriUnavailableAlertMessage`).
    var unavailableNotice: String? = "Siri AI is not available. Open Settings to check the status."

    init() {
        let apple = URL(string: "https://www.apple.com")!
        conversations = [
            Conversation(title: "Weekend plans", preview: "Here are a few ideas for a relaxed weekend nearby.", prompt: "weekend plans", section: "October"),
            Conversation(title: "\u{201C}Remind me to call the dentist\u{201D}", preview: "Okay, I\u{2019}ll remind you tomorrow at 9 AM to call the dentist and confirm the appointment.", prompt: "remind me to call the dentist", section: "October"),
            Conversation(title: "Nearby coffee", preview: "For help with that, you\u{2019}ll need to turn on Location Services for \u{201C}Siri.\u{201D}", prompt: "nearby coffee", section: "October"),
            Conversation(title: "New Photo", preview: "", prompt: "new photo", section: "October"),
            Conversation(
                title: "Swift Resources",
                preview: "Here are links to learn Swift and SwiftUI from the official documentation: Swift.org, Apple Developer\u{2026}",
                prompt: "swift links",
                answer: Answer(
                    text: "Here are links to learn Swift and SwiftUI from the official documentation and tutorials:",
                    links: [
                        ("Swift.org", URL(string: "https://swift.org")!),
                        ("Apple Developer Documentation", URL(string: "https://developer.apple.com/documentation")!),
                        ("SwiftUI Tutorials", URL(string: "https://developer.apple.com/tutorials/swiftui")!),
                        ("The Swift Programming Language", URL(string: "https://docs.swift.org/swift-book")!),
                    ],
                    sources: [Source(domain: "apple.com", url: apple), Source(domain: "swift.org", url: URL(string: "https://swift.org")!),
                              Source(domain: "github.com", url: URL(string: "https://github.com")!), Source(domain: "docs.swift.org", url: URL(string: "https://docs.swift.org")!)]
                ),
                section: "October"),
            Conversation(title: "Timer", preview: "", prompt: "timer", section: "October"),
            Conversation(title: "Bonjour Siri", preview: "Hello.", prompt: "bonjour siri", section: "October"),
            Conversation(title: "Weather in Cupertino", preview: "It\u{2019}s currently 68\u{B0} and sunny in Cupertino.", prompt: "weather", section: "September"),
            Conversation(title: "Convert 5 miles to km", preview: "5 miles is about 8.05 kilometers.", prompt: "5 miles to km", section: "September"),
        ]
        // No sample selected: the main pane opens on Yapper's dictation thread.
        selection = nil
    }

    var sections: [(String, [Conversation])] {
        var order: [String] = []
        var map: [String: [Conversation]] = [:]
        for c in conversations {
            if map[c.section] == nil { order.append(c.section) }
            map[c.section, default: []].append(c)
        }
        return order.map { ($0, map[$0]!) }
    }

    var selected: Conversation? { conversations.first { $0.id == selection } }

    func newConversation() { selection = nil }

    func deleteAll() {
        conversations.removeAll()
        selection = nil
    }
}
