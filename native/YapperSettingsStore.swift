import Foundation
import Observation

/// Typed, observable access to the newer settings (Live sending, sounds, agents,
/// read-aloud). They are saved in the profile's settings like every other setting: FlowModel
/// owns the profile, and this store writes through it (see `attach`).
@MainActor @Observable
final class YapperSettingsStore {
    /// One store for the whole app, so the chat's speaker button and Settings stay in step.
    static let shared = YapperSettingsStore()

    // MARK: Modes: Live sending, and Hands-free's silence safety net (Dictation, via Host.syncVoice)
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
    // MARK: Voice
    /// Chimes when a Live recording starts and stops listening.
    var sounds: Bool { didSet { save("sounds", sounds) } }
    /// Dictations also record what this Mac plays, like the other side of a call (SystemAudio.swift).
    var systemAudio: Bool { didSet { save("systemAudio", systemAudio) } }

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
        /// Saved as "handsFreeOnly" from before Live had its own name.
        case handsFreeOnly, always, never
        var id: Self { self }
        var label: String {
            switch self {
            case .handsFreeOnly: "Live only"
            case .always: "Always"
            case .never: "Never"
            }
        }
    }
    var connectedAgents: Set<String> { didSet { save("connectedAgents", Array(connectedAgents)) } }
    var summaryStyle: SummaryStyle { didSet { save("summaryStyle", summaryStyle.rawValue) } }
    var readAloud: ReadAloud { didSet { save("readAloud", readAloud.rawValue) } }
    /// The voice summaries are read in: "" (Automatic), "edge:<Edge voice>", or a Mac voice's
    /// identifier (see ReadingVoice).
    var readingVoice: String { didSet { save("readingVoice", readingVoice) } }
    /// How it reads: percent faster or slower, Hz higher or lower, and loudness.
    var readingRate: Int { didSet { save("readingRate", readingRate) } }
    var readingPitch: Int { didSet { save("readingPitch", readingPitch) } }
    var readingVolume: Double { didSet { save("readingVolume", readingVolume) } }
    static let readingRates = -50...50
    static let readingPitches = -50...50
    static let readingVolumes = 0.1...1.0

    // MARK: Persistence (through FlowModel)
    @ObservationIgnored private weak var model: FlowModel?
    /// True while values are being loaded from the profile, so loading doesn't write them back.
    @ObservationIgnored private var loading = false
    private static let keys = ["autoSend", "sendKey", "silenceStop", "sounds", "connectedAgents", "summaryStyle", "readAloud", "readingVoice"]

    private init() {
        autoSend = true; sendKey = .returnKey; silenceStop = .off; sounds = true; systemAudio = false
        connectedAgents = []; summaryStyle = .adhd; readAloud = .handsFreeOnly; readingVoice = ""
        readingRate = 0; readingPitch = 0; readingVolume = 1
    }

    /// Connects the store to the profile. Values saved by earlier versions in UserDefaults are
    /// copied into the profile once (only keys the profile doesn't have yet), then removed.
    func attach(_ model: FlowModel, legacy: UserDefaults = .standard) {
        self.model = model
        let carried = Self.keys.compactMap { key in model.settings[key] == nil ? legacy.object(forKey: key).map { (key, $0) } : nil }
        if !carried.isEmpty, model.change({ p in
            var s = p["settings"] as? [String: Any] ?? [:]
            for (key, value) in carried { s[key] = value }
            p["settings"] = s
        }) { Self.keys.forEach(legacy.removeObject) }
        let s = model.settings
        loading = true; defer { loading = false }
        autoSend = s["autoSend"] as? Bool ?? true
        sendKey = SendKey(rawValue: s["sendKey"] as? String ?? "") ?? .returnKey
        silenceStop = SilenceStop(rawValue: s["silenceStop"] as? Int ?? 0) ?? .off
        sounds = s["sounds"] as? Bool ?? true
        systemAudio = s["systemAudio"] as? Bool ?? false
        connectedAgents = Set(s["connectedAgents"] as? [String] ?? [])
        summaryStyle = SummaryStyle(rawValue: s["summaryStyle"] as? String ?? "") ?? .adhd
        readAloud = ReadAloud(rawValue: s["readAloud"] as? String ?? "") ?? .handsFreeOnly
        readingVoice = s["readingVoice"] as? String ?? ""
        readingRate = (s["readingRate"] as? Int ?? 0).clamped(to: Self.readingRates)
        readingPitch = (s["readingPitch"] as? Int ?? 0).clamped(to: Self.readingPitches)
        readingVolume = (s["readingVolume"] as? Double ?? 1).clamped(to: Self.readingVolumes)
    }

    private func save(_ key: String, _ value: Any) {
        guard !loading, let model else { return }
        model.setSetting(key, value)
    }

    func isConnected(_ agent: Agent) -> Bool { connectedAgents.contains(agent.rawValue) }

    /// Placeholder until the MCP connection flow exists: records the user's choice only.
    func toggleConnection(_ agent: Agent) {
        if connectedAgents.contains(agent.rawValue) { connectedAgents.remove(agent.rawValue) }
        else { connectedAgents.insert(agent.rawValue) }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
