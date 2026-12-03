import Foundation
import Observation

/// Every Yapper setting, persisted in UserDefaults.
/// Keys marked "repo key" match `FlowModel.settings` in the existing Yapper app, so this store
/// can replace or feed those values when the window is moved into `native/`.
@MainActor @Observable
final class YapperSettingsStore {
    // MARK: Modes — shortcuts (edited in the Shortcuts sheet)
    /// Hold to talk: press and hold any of these, speak, release. Any one triggers it.
    var holdShortcuts: [KeyCombo] { didSet { saveCombos("holdShortcuts", holdShortcuts) } }
    /// Hands-free: tap any of these to start, tap again to stop.
    var handsFreeShortcuts: [KeyCombo] { didSet { saveCombos("handsFreeShortcuts", handsFreeShortcuts) } }

    static let defaultHold: [KeyCombo] = [.function]
    static let defaultHandsFree: [KeyCombo] = [.functionSpace]

    var holdSummary: String { holdShortcuts.isEmpty ? "None" : holdShortcuts.map(\.display).joined(separator: ", ") }
    var handsFreeSummary: String { handsFreeShortcuts.isEmpty ? "None" : handsFreeShortcuts.map(\.display).joined(separator: ", ") }

    func resetShortcuts() {
        holdShortcuts = Self.defaultHold
        handsFreeShortcuts = Self.defaultHandsFree
    }

    // MARK: Modes — Hands-free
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
    var earbudDoubleTap: Bool { didSet { save("bluetoothEarbudsEnabled", earbudDoubleTap) } } // repo key
    var autoSend: Bool { didSet { save("autoSend", autoSend) } }
    var sendKey: SendKey { didSet { save("sendKey", sendKey.rawValue) } }
    var silenceStop: SilenceStop { didSet { save("silenceStop", silenceStop.rawValue) } }
    /// Fixed by design, not a setting: the window in which a double-tap cancels an auto-send.
    let cancelWindow: Double = 1.5

    // MARK: Voice
    var microphoneUID: String { didSet { save("microphoneUID", microphoneUID) } } // repo key; "" = auto
    var languages: [String] { didSet { save("preferredLanguages", languages) } }
    var sounds: Bool { didSet { save("sounds", sounds) } }

    // MARK: Agents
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

    // MARK: Privacy
    var keepHistory: Bool { didSet { save("saveHistory", keepHistory) } } // repo key
    private(set) var historyCount: Int

    // MARK: Init / persistence
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        holdShortcuts = Self.loadCombos("holdShortcuts", from: defaults) ?? Self.defaultHold
        handsFreeShortcuts = Self.loadCombos("handsFreeShortcuts", from: defaults) ?? Self.defaultHandsFree
        earbudDoubleTap = defaults.object(forKey: "bluetoothEarbudsEnabled") as? Bool ?? true
        autoSend = defaults.object(forKey: "autoSend") as? Bool ?? true
        sendKey = SendKey(rawValue: defaults.string(forKey: "sendKey") ?? "") ?? .returnKey
        silenceStop = SilenceStop(rawValue: defaults.integer(forKey: "silenceStop")) ?? .off
        microphoneUID = defaults.string(forKey: "microphoneUID") ?? ""
        languages = defaults.stringArray(forKey: "preferredLanguages") ?? ["en-US"]
        sounds = defaults.object(forKey: "sounds") as? Bool ?? true
        connectedAgents = Set(defaults.stringArray(forKey: "connectedAgents") ?? [])
        summaryStyle = SummaryStyle(rawValue: defaults.string(forKey: "summaryStyle") ?? "") ?? .adhd
        readAloud = ReadAloud(rawValue: defaults.string(forKey: "readAloud") ?? "") ?? .handsFreeOnly
        keepHistory = defaults.object(forKey: "saveHistory") as? Bool ?? true
        historyCount = defaults.integer(forKey: "historyCount")
    }

    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }

    private func saveCombos(_ key: String, _ combos: [KeyCombo]) {
        defaults.set(try? JSONEncoder().encode(combos), forKey: key)
    }
    private static func loadCombos(_ key: String, from defaults: UserDefaults) -> [KeyCombo]? {
        guard let data = defaults.data(forKey: key),
              let combos = try? JSONDecoder().decode([KeyCombo].self, from: data) else { return nil }
        return combos
    }

    func isConnected(_ agent: Agent) -> Bool { connectedAgents.contains(agent.rawValue) }

    /// Placeholder until the MCP connection flow exists: records the user's choice only.
    func toggleConnection(_ agent: Agent) {
        if connectedAgents.contains(agent.rawValue) { connectedAgents.remove(agent.rawValue) }
        else { connectedAgents.insert(agent.rawValue) }
    }

    /// Hook for the real history store in the Yapper app.
    var onDeleteHistory: (() -> Void)?
    func deleteAllHistory() {
        onDeleteHistory?()
        historyCount = 0
        defaults.set(0, forKey: "historyCount")
    }
}
