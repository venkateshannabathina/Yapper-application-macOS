import AppKit
import OSLog
import SwiftUI

/// Settings → About: the version, updates (Updates owns their state) and Send Feedback.
struct AboutPage: View {
    @Bindable private var store = Store.shared
    private let updates = Updates.shared

    var body: some View {
        SettingsPage(title: "About") {
            SettingsCard(label: "Updates") {
                SettingsRow(title: "Yapper \(FeedbackSender.version)", hint: updateHint) {
                    Button("Check for Updates") { updates.checkNow() }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(!updates.available || !updates.canCheck)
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
                            hint: "Tell us what's glitching or what you'd like. It opens an email with your Yapper and macOS versions filled in.") {
                    Button("Send Feedback…") { store.feedbackOpen = true }
                        .buttonStyle(SoftButtonStyle())
                }
            }
        }
        .sheet(isPresented: $store.feedbackOpen) { FeedbackSheet() }
    }

    private var updateHint: String {
        guard updates.available else {
            #if YAPPER_DEV
            return "Development build: it updates when you rebuild with ./dev.sh, not from the website."
            #else
            return "Updates aren't set up in this build."
            #endif
        }
        guard let last = updates.lastChecked else { return "Yapper checks for updates once a day." }
        let when = last.formatted(.relative(presentation: .named))
        return "Checks once a day. Last checked \(when)."
    }
}

private struct FeedbackSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var kind = FeedbackReport.Kind.bug
    @State private var message = ""
    @State private var attachLog = true
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Send Feedback").font(Type.ui(17, .semibold)).foregroundStyle(Ink.text)
            Picker("Kind", selection: $kind) {
                ForEach(FeedbackReport.Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Text(kind == .bug ? "What happened, and what did you expect? For example: \"Holding Fn did nothing the first time after lunch.\""
                              : "What would make Yapper better for you?")
                .font(Type.rowHint).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $message)
                .font(Type.ui(13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Ink.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .frame(minHeight: 140)
                .accessibilityLabel("Your feedback")
            Toggle("Attach Yapper's log from the last 30 minutes (no transcripts)", isOn: $attachLog)
                .font(Type.rowHint).foregroundStyle(Ink.muted)
            if !problem.isEmpty {
                Text(problem).font(Type.rowHint).foregroundStyle(Ink.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Send…") {
                    var report = FeedbackSender.report(kind: kind, message: message)
                    if let issue = FeedbackSender.send(&report, attachLog: attachLog) { problem = issue }
                    else { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!FeedbackReport(message: message).canSend)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Ink.page)
        .preferredColorScheme(.dark)
    }
}

/// Opens the feedback email: in Mail with the log attached, or with a mailto: link (no log;
/// the log is shown in Finder to attach by hand) when Mail isn't set up.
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

    /// Nil when the email opened; otherwise what went wrong, for the sheet.
    static func send(_ report: inout FeedbackReport, attachLog: Bool) -> String? {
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
