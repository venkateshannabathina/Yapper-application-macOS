import AppKit
import os

/// Who is signed in to Yapper's website. Owns the browser sign-in and the saved session
/// (SessionFile.swift); the protocol details live in AccountProtocol.swift.
@MainActor final class Account: ObservableObject {
    static let shared = Account()

    enum Phase: Equatable { case idle, waitingForBrowser, signingIn, failed(String) }
    private struct Attempt { let config: AuthConfig; let pkce: PKCE }

    @Published private(set) var session: AccountSession? { didSet { if (oldValue == nil) != (session == nil) { onSignInChange?() } } }
    @Published private(set) var phase: Phase = .idle
    /// Called after signing in or out; Host routes the window from it (AppFlow).
    var onSignInChange: (() -> Void)?
    var signedIn: Bool { session != nil }
    var user: AccountUser? { session?.user }
    /// False until the website's sign-in addresses are filled in (WEBSITE_LOGIN.md).
    var configured: Bool { AuthConfig.current() != nil }

    /// Sign-in pages opened since launch, by their `state`; clicking twice leaves both usable.
    private var attempts: [String: Attempt] = [:]
    private var refreshing: Task<String, Error>?
    private let log = Logger(subsystem: "studio.yapper.local", category: "Account")

    private init() { session = SessionFile.load() }

    /// Opens the website's sign-in page in the default browser. The website sends people
    /// back to `yapper://auth/callback`, which arrives in `handle(_:)`.
    func signIn() {
        guard let config = AuthConfig.current() else { phase = .failed("Sign-in isn't set up in this build yet."); return }
        claimCallback()
        let attempt = Attempt(config: config, pkce: PKCE()), state = PKCE.random()
        guard NSWorkspace.shared.open(AuthProtocol.authorizeURL(config, pkce: attempt.pkce, state: state)) else {
            phase = .failed("Couldn't open your browser."); return
        }
        attempts[state] = attempt
        phase = .waitingForBrowser
        log.notice("Opened the sign-in page on \(config.authorizeURL.host ?? "?", privacy: .public)")
    }

    /// The browser's answer. False for links that aren't the sign-in callback.
    /// For a browser that didn't open: puts a fresh sign-in link on the clipboard to paste into
    /// one, and waits for it like `signIn()` does.
    @discardableResult func copySignInLink() -> Bool {
        guard let config = AuthConfig.current() else { phase = .failed("Sign-in isn't set up in this build yet."); return false }
        claimCallback()
        let attempt = Attempt(config: config, pkce: PKCE()), state = PKCE.random()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AuthProtocol.authorizeURL(config, pkce: attempt.pkce, state: state).absoluteString, forType: .string)
        attempts[state] = attempt
        phase = .waitingForBrowser
        return true
    }

    /// Every copy of Yapper (an installed one and a development build, say) answers `yapper://`,
    /// and macOS sends the website's callback to whichever it picks, which then ignores a sign-in
    /// it didn't start. So the copy that starts one makes itself the handler first.
    private func claimCallback() {
        let me = Bundle.main.bundleURL
        if NSWorkspace.shared.urlForApplication(toOpen: URL(string: "yapper://auth/callback")!) == me { return }
        NSWorkspace.shared.setDefaultApplication(at: me, toOpenURLsWithScheme: "yapper") { [log] error in
            if let error { log.error("Couldn't take the yapper:// sign-in callback: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Back on the "Waiting for browser…" card. The page already opened still works if finished.
    func cancelSignIn() {
        if phase == .waitingForBrowser { phase = .idle }
    }

    @discardableResult func handle(_ url: URL) -> Bool {
        guard let callback = AuthProtocol.parseCallback(url) else { return false }
        let state: String?
        switch callback { case .code(_, let s): state = s; case .failure(_, let s): state = s }
        // Only a page this app opened counts, so a stray or replayed link can't sign anyone in.
        guard let state, let attempt = attempts[state] else {
            log.notice("Ignored a sign-in callback this app didn't ask for")
            if let message = AuthProtocol.strayLinkMessage(signedIn: signedIn, signInPending: !attempts.isEmpty || phase == .signingIn) {
                phase = .failed(message)
            }
            return true
        }
        attempts[state] = nil
        switch callback {
        case .failure(let message, _): phase = .failed(message)
        case .code(let code, _):
            phase = .signingIn
            Task { await finish(code: code, attempt: attempt) }
        }
        return true
    }

    func signOut() {
        SessionFile.delete()
        refreshing?.cancel(); refreshing = nil
        attempts = [:]; session = nil; phase = .idle
        log.notice("Signed out")
    }

    /// A current access token for calls to the website, refreshed first when it has run out.
    func accessToken() async throws -> String {
        guard let session else { throw AuthError(message: "Not signed in.") }
        guard session.tokens.expired(at: Date()) else { return session.tokens.accessToken }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await refresh(session) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func finish(code: String, attempt: Attempt) async {
        do {
            let (data, response) = try await URLSession.shared.data(for: AuthProtocol.tokenRequest(attempt.config, code: code, pkce: attempt.pkce))
            let tokens = try AuthProtocol.parseTokens(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, now: Date())
            let session = AccountSession(tokens: tokens, user: await fetchUser(attempt.config, tokens))
            try SessionFile.save(session)
            attempts = [:]
            self.session = session
            phase = .idle
            log.notice("Signed in")
        } catch {
            log.error("Sign-in failed: \(error.localizedDescription, privacy: .public)")
            phase = .failed(Self.describe(error))
        }
    }

    private func fetchUser(_ config: AuthConfig, _ tokens: AuthTokens) async -> AccountUser? {
        if let url = config.userInfoURL,
           let reply = try? await URLSession.shared.data(for: AuthProtocol.userInfoRequest(url, accessToken: tokens.accessToken)),
           (reply.1 as? HTTPURLResponse)?.statusCode == 200, let user = AuthProtocol.parseUser(reply.0) { return user }
        return tokens.idToken.flatMap(AuthProtocol.claims(ofIDToken:)).flatMap(AuthProtocol.parseUser)
    }

    private func refresh(_ old: AccountSession) async throws -> String {
        guard let config = AuthConfig.current(), let refreshToken = old.tokens.refreshToken else {
            signOut(); throw AuthError(message: "Sign in again.")
        }
        let (data, response) = try await URLSession.shared.data(for: AuthProtocol.refreshRequest(config, refreshToken: refreshToken))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let tokens: AuthTokens
        do { tokens = try AuthProtocol.parseTokens(data, status: status, now: Date(), previous: old.tokens) }
        catch { if status == 400 || status == 401 { signOut() }; throw error }   // a rejected refresh ends the session
        var updated = old
        updated.tokens = tokens
        try SessionFile.save(updated)
        session = updated
        return tokens.accessToken
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? AuthError { return error.message }
        if error is URLError { return "Couldn't reach the website. Check your connection and try again." }
        return error.localizedDescription
    }
}
