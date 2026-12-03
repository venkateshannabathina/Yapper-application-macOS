import Foundation
import Observation

/// Settings from the new design that Yapper's dictation doesn't use yet, persisted in
/// UserDefaults. Everything Yapper already supports (shortcuts, earbuds, recording bar,
/// microphone, languages, history) is read and written through FlowModel instead.
@MainActor @Observable
final class YapperSettingsStore {
    /// One store for the whole app, so the chat's speaker button and Settings stay in step.
    static let shared = YapperSettingsStore()

    // MARK: Modes — Hands-free (not yet wired to dictation)
    enum SendKey: String, CaseIterable, Identifiable {
        case returnKey, commandReturn
        var id: Self { self }
        var label: String { self == .returnKey ? "Return" : "⌘ Return" }
    }
    enum SilenceStop: Int, CaseIterable, Identifiable {
        case off = 0, tenSeconds = 10, thirtySeconds = 30
        var id: Self { self }
        var label: String { self == .off ? "Off" : "\(rawValue) seconds" }
    }
    var autoSend: Bool { didSet { save("autoSend", autoSend) } }
    var sendKey: SendKey { didSet { save("sendKey", sendKey.rawValue) } }
    var silenceStop: SilenceStop { didSet { save("silenceStop", silenceStop.rawValue) } }
    /// Fixed by design, not a setting: the window in which a double-tap cancels an auto-send.
    let cancelWindow: Double = 1.5

    // MARK: Voice (not yet wired to dictation)
    var sounds: Bool { didSet { save("sounds", sounds) } }

    // MARK: Agents (placeholder until the MCP connection flow exists)
    enum Agent: String, CaseIterable, Identifiable {
        case claude, chatGPT, codex, antigravity
        var id: Self { self }
        var name: String {
            switch self {
            case .claude: "Claude"
            case .chatGPT: "ChatGPT"
            case .codex: "Codex"
            case .antigravity: "Antigravity"
            }
        }
    }
    enum SummaryStyle: String, CaseIterable, Identifiable {
        case adhd, detailed
        var id: Self { self }
        var label: String { self == .adhd ? "ADHD" : "Detailed" }
    }
    enum ReadAloud: String, CaseIterable, Identifiable {
        case handsFreeOnly, always, never
        var id: Self { self }
        var label: String {
            switch self {
            case .handsFreeOnly: "Hands-free only"
            case .always: "Always"
            case .never: "Never"
            }
        }
    }
    var connectedAgents: Set<String> { didSet { save("connectedAgents", Array(connectedAgents)) } }
    var summaryStyle: SummaryStyle { didSet { save("summaryStyle", summaryStyle.rawValue) } }
    var readAloud: ReadAloud { didSet { save("readAloud", readAloud.rawValue) } }

    // MARK: Init / persistence
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoSend = defaults.object(forKey: "autoSend") as? Bool ?? true
        sendKey = SendKey(rawValue: defaults.string(forKey: "sendKey") ?? "") ?? .returnKey
        silenceStop = SilenceStop(rawValue: defaults.integer(forKey: "silenceStop")) ?? .off
        sounds = defaults.object(forKey: "sounds") as? Bool ?? true
        connectedAgents = Set(defaults.stringArray(forKey: "connectedAgents") ?? [])
        summaryStyle = SummaryStyle(rawValue: defaults.string(forKey: "summaryStyle") ?? "") ?? .adhd
        readAloud = ReadAloud(rawValue: defaults.string(forKey: "readAloud") ?? "") ?? .handsFreeOnly
    }

    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }

    func isConnected(_ agent: Agent) -> Bool { connectedAgents.contains(agent.rawValue) }

    /// Placeholder until the MCP connection flow exists: records the user's choice only.
    func toggleConnection(_ agent: Agent) {
        if connectedAgents.contains(agent.rawValue) { connectedAgents.remove(agent.rawValue) }
        else { connectedAgents.insert(agent.rawValue) }
    }
}
