import AppKit
import OSLog
import SwiftUI

/// Settings → About: the version, updates (Updates owns their state) and Send Feedback.
struct AboutPage: View {
    @EnvironmentObject private var model: FlowModel
    @Bindable private var store = Store.shared
    private let updates = Updates.shared

    var body: some View {
        SettingsPage(title: "About") {
            SettingsCard(label: "Updates") {
                SettingsRow(title: "Yapper \(FeedbackSender.version)", hint: updateHint) {
                    if case .ready = updates.pending {
                        Button("Restart to Update") { updates.update() }
                            .buttonStyle(SoftButtonStyle())
                    } else {
                        Button("Check for Updates") { updates.checkNow() }
                            .buttonStyle(SoftButtonStyle())
                            .disabled(!updates.available || !updates.canCheck)
                    }
                }
                if updates.available {
                    SettingsRow(title: "Install updates automatically",
                                hint: "Only the parts that changed are downloaded. Your settings, sign-in and permissions stay as they are.") {
                        Toggle("Install updates automatically", isOn: Binding(get: { updates.installAutomatically },
                                                                              set: { updates.installAutomatically = $0 }))
                            .labelsHidden().toggleStyle(.switch)
                    }
                }
            }
            SettingsCard(label: "Feedback") {
                SettingsRow(title: "Send feedback",
                            hint: "Tell us what's glitching or what you'd like. You can type it or dictate it.") {
                    Button("Send Feedback…") { store.feedbackOpen = true }
                        .buttonStyle(SoftButtonStyle())
                }
            }
        }
        .sheet(isPresented: $store.feedbackOpen) { FeedbackSheet().environmentObject(model) }
    }

    private var updateHint: String {
        guard updates.available else {
            #if YAPPER_DEV
            return "Development build: it updates when you rebuild with ./dev.sh, not from the website."
            #else
            return "Updates aren't set up in this build."
            #endif
        }
        switch updates.pending {
        case .ready(let version): return "Yapper \(version) is downloaded. Restart to install it, or it installs the next time Yapper quits."
        case .available(let version): return "Yapper \(version) is available."
        case .downloading(let version): return "Downloading Yapper \(version) in the background."
        case nil: break
        }
        guard let last = updates.lastChecked else { return "Yapper checks for updates every few hours." }
        let when = last.formatted(.relative(presentation: .named))
        return "Checks every few hours. Last checked \(when)."
    }
}

/// Bug or Idea, one box with a mic to dictate into it, Cancel and Send. Send goes straight to
/// the Yapper team when the build has a feedback database, otherwise it opens a ready email.
private struct FeedbackSheet: View {
    @EnvironmentObject private var model: FlowModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var mic = OB.MicListener()
    @State private var kind = FeedbackReport.Kind.bug
    @State private var message = ""
    @State private var before = ""
    @State private var attachLog = true
    @State private var sending = false
    @State private var problem = ""
    @FocusState private var focused: Bool

    private var listening: Bool { mic.state == .listening }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Send feedback").font(Type.ui(19, .semibold)).foregroundStyle(Ink.text)
            Picker("Kind", selection: $kind) {
                Text("Bug").tag(FeedbackReport.Kind.bug)
                Text("Idea").tag(FeedbackReport.Kind.idea)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 180)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $message)
                    .font(Type.ui(14))
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .disabled(listening || sending)
                    .accessibilityLabel("Your feedback")
                if message.isEmpty && !listening {
                    Text(kind == .bug ? "What happened, and what did you expect?" : "What would make Yapper better?")
                        .font(Type.ui(14)).foregroundStyle(Ink.muted)
                        .padding(.leading, 5).allowsHitTesting(false)
                }
            }
            .padding(12)
            .frame(height: 170)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.line, lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                Button(action: toggleMic) {
                    Image(systemName: listening ? "stop.circle.fill" : "mic")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(listening ? Ink.danger : Ink.muted)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(listening ? "Stop dictating" : "Dictate")
                .accessibilityLabel(listening ? "Stop dictating" : "Dictate")
                .padding(8)
                .disabled(sending)
            }
            Toggle("Include Yapper's log from the last 30 minutes", isOn: $attachLog)
                .font(Type.rowHint).foregroundStyle(Ink.muted)
            Text("Sends what you write and your Yapper and macOS versions\(attachLog ? ", plus the log," : "") to the Yapper team. Your dictations are never included.")
                .font(Type.rowHint).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            if case .blocked(let why) = mic.state { Text(why).font(Type.rowHint).foregroundStyle(Ink.danger) }
            if !problem.isEmpty {
                Text(problem).font(Type.rowHint).foregroundStyle(Ink.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { mic.stop(); dismiss() }
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(sending ? "Sending…" : "Send", action: send)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!FeedbackReport(message: message).canSend || listening || sending)
            }
        }
        .padding(26)
        .frame(width: 480)
        .background(Ink.page)
        .preferredColorScheme(.light)
        .onAppear { focused = true }
        .onDisappear { mic.stop() }
        // Words appear in the box as they're heard, after whatever was typed before.
        .onChange(of: mic.heard) { _, heard in if listening { message = join(before, heard) } }
    }

    private func join(_ a: String, _ b: String) -> String {
        if a.isEmpty || b.isEmpty || a.hasSuffix(" ") || a.hasSuffix("\n") { return a + b }
        return a + " " + b
    }

    private func toggleMic() {
        if listening {
            mic.finish { text in message = join(before, text) }
        } else {
            before = message
            problem = ""
            mic.start(deviceUID: model.settings["microphoneUID"] as? String, locale: model.locale, wholePhrase: true)
        }
    }

    private func send() {
        let report = FeedbackSender.report(kind: kind, message: message)
        sending = true; problem = ""
        FeedbackSender.send(report, attachLog: attachLog) { issue in
            sending = false
            if let issue { problem = issue } else { dismiss() }
        }
    }
}

/// Delivers feedback: into the Yapper team's Supabase table (Info.plist `YapperSupabaseURL`
/// and `YapperSupabaseKey`, see supabase/feedback.sql), or, without one, as an email in Mail with the log attached (a
/// mailto: link, log shown in Finder, when Mail isn't set up).
@MainActor enum FeedbackSender {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    static func report(kind: FeedbackReport.Kind, message: String) -> FeedbackReport {
        let info = ProcessInfo.processInfo
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return FeedbackReport(kind: kind, message: message, appVersion: version,
                              build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
                              system: "macOS \(info.operatingSystemVersionString)",
                              machine: String(cString: model))
    }

    /// Saves the feedback in the Yapper team's Supabase table when the build has one, else
    /// opens an email. `done` gets nil on success, or what went wrong, for the sheet.
    static func send(_ report: FeedbackReport, attachLog: Bool, done: @escaping @MainActor (String?) -> Void) {
        guard let place = FeedbackReport.Destination(Bundle.main.infoDictionary ?? [:]) else {
            var copy = report; done(openEmail(&copy, attachLog: attachLog)); return
        }
        let log = attachLog ? writeLog().flatMap { try? String(contentsOf: $0, encoding: .utf8) } : nil
        URLSession.shared.dataTask(with: place.request(report.row(log: log))) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let ok = error == nil && (200..<300).contains(status)
            let detail = error?.localizedDescription ?? data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if !ok { feedbackLog.error("Feedback not sent: HTTP \(status) \(detail, privacy: .public)") }
            let issue: String? = ok ? nil : (error != nil ? "Couldn't reach the internet. Check your connection and try again."
                                                          : "Feedback couldn't be sent right now. Try again in a minute.")
            Task { @MainActor in done(issue) }
        }.resume()
    }

    /// Nil when the email opened; otherwise what went wrong.
    private static func openEmail(_ report: inout FeedbackReport, attachLog: Bool) -> String? {
        let recipient = FeedbackReport.recipient(Bundle.main.infoDictionary ?? [:])
        let log = attachLog ? writeLog() : nil
        report.logName = log?.lastPathComponent
        if let mail = NSSharingService(named: .composeEmail), mail.canPerform(withItems: [report.body]) {
            mail.recipients = recipient.isEmpty ? [] : [recipient]
            mail.subject = report.subject
            mail.perform(withItems: [report.body] + (log.map { [$0] } ?? []))
            return nil
        }
        guard let link = report.mailto(to: recipient), NSWorkspace.shared.open(link) else {
            return "No email app is set up on this Mac. Write to us from any email account\(recipient.isEmpty ? "" : " at \(recipient)")."
        }
        if let log { NSWorkspace.shared.activateFileViewerSelecting([log]) }
        return nil
    }

    /// Yapper's own log lines from the last 30 minutes. Transcripts are never logged in the clear.
    private static func writeLog() -> URL? {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return nil }
        let since = store.position(date: Date().addingTimeInterval(-30 * 60))
        guard let entries = try? store.getEntries(at: since) else { return nil }
        let stamp = Date.ISO8601FormatStyle(timeZone: .current).dateTimeSeparator(.space)
        var lines: [String] = []
        for case let entry as OSLogEntryLog in entries where entry.subsystem == "studio.yapper.local" {
            lines.append("\(entry.date.formatted(stamp)) [\(entry.category)] \(entry.composedMessage)")
        }
        if lines.isEmpty { lines = ["(No Yapper log lines in the last 30 minutes.)"] }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Yapper-\(version)-log.txt")
        do { try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }
}
private let feedbackLog = Logger(subsystem: "studio.yapper.local", category: "Feedback")
