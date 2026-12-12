import Foundation
import CryptoKit

// "login via browser": the standard OAuth 2.0 authorization-code flow with PKCE (RFC 7636),
// the same one Clerk, Auth0 and Supabase's OAuth server offer, so the website can use any of
// them or its own. Everything here is plain data in and out, so it is unit tested on its own
// (tests/account-check.swift); Account.swift does the browser and network parts; SessionFile.swift saves the session.

/// Where the website's sign-in lives. Set in Info.plist, or for development with
/// `defaults write studio.yapper.local YapperAuth… <value>` (see WEBSITE_LOGIN.md).
struct AuthConfig: Equatable {
    var authorizeURL: URL
    var tokenURL: URL
    var userInfoURL: URL?
    var clientID: String

    static let redirectURI = "yapper://auth/callback"
    static let scope = "openid profile email offline_access"
    static let keys = ["YapperAuthAuthorizeURL", "YapperAuthTokenURL", "YapperAuthUserInfoURL", "YapperAuthClientID"]

    /// Nil until the website's addresses and client ID are filled in.
    static func load(_ value: (String) -> String?) -> AuthConfig? {
        func text(_ key: String) -> String? {
            let v = value(key)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return v?.isEmpty == false ? v : nil
        }
        func address(_ key: String) -> URL? { text(key).flatMap(URL.init(string:)).flatMap { secure($0) ? $0 : nil } }
        guard let authorize = address("YapperAuthAuthorizeURL"), let token = address("YapperAuthTokenURL"),
              let clientID = text("YapperAuthClientID") else { return nil }
        return AuthConfig(authorizeURL: authorize, tokenURL: token, userInfoURL: address("YapperAuthUserInfoURL"), clientID: clientID)
    }

    /// A developer default wins over Info.plist.
    static func current() -> AuthConfig? {
        load { UserDefaults.standard.string(forKey: $0) ?? Bundle.main.object(forInfoDictionaryKey: $0) as? String }
    }

    /// HTTPS only, apart from a test site running on this Mac.
    static func secure(_ url: URL) -> Bool {
        if url.scheme == "https" { return url.host?.isEmpty == false }
        return url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "")
    }
}

/// The one-time secret that ties the browser's answer to the request this app made.
struct PKCE: Equatable {
    let verifier: String
    init(verifier: String = PKCE.random()) { self.verifier = verifier }
    var challenge: String { PKCE.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    /// 256 random bits, base64url: 43 characters, inside RFC 7636's 43–128 range.
    static func random() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { base64URL(Data($0)) } }
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// What the browser hands back on `yapper://auth/callback`.
enum AuthCallback: Equatable {
    case code(String, state: String)
    case failure(String, state: String?)
}

struct AuthTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    var idToken: String?
    func expired(at now: Date) -> Bool { expiresAt.map { now >= $0.addingTimeInterval(-60) } ?? false }
}

struct AccountUser: Codable, Equatable {
    var id: String
    var email: String?
    var name: String?
}

/// What SessionFile keeps between launches.
struct AccountSession: Codable, Equatable {
    var tokens: AuthTokens
    var user: AccountUser?
}

struct AuthError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

enum AuthProtocol {
    /// What a sign-in link this app didn't ask for (a stray, replayed or old one) says.
    /// Nothing while signed in or while a sign-in of this app's is under way, so it can't
    /// cancel the sign-in you're doing right now.
    static func strayLinkMessage(signedIn: Bool, signInPending: Bool) -> String? {
        signedIn || signInPending ? nil : "That sign-in link has expired. Try again."
    }

    /// The website's sign-in page, opened in the default browser.
    static func authorizeURL(_ config: AuthConfig, pkce: PKCE, state: String) -> URL {
        var parts = URLComponents(url: config.authorizeURL, resolvingAgainstBaseURL: false)!
        let existing = parts.percentEncodedQuery.map { $0.isEmpty ? [] : [$0] } ?? []
        parts.percentEncodedQuery = (existing + form([
            ("response_type", "code"), ("client_id", config.clientID), ("redirect_uri", AuthConfig.redirectURI),
            ("scope", AuthConfig.scope), ("state", state),
            ("code_challenge", pkce.challenge), ("code_challenge_method", "S256"),
        ])).joined(separator: "&")
        return parts.url!
    }

    /// Nil for any link that isn't the sign-in callback.
    static func parseCallback(_ url: URL) -> AuthCallback? {
        guard url.scheme?.lowercased() == "yapper", url.host?.lowercased() == "auth", url.path == "/callback" else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        let state = item("state")
        if let error = item("error") {
            return .failure(error == "access_denied" ? "Sign-in was cancelled." : item("error_description") ?? "Sign-in failed (\(error)).", state: state)
        }
        guard let code = item("code"), let state else { return .failure("The website's reply was incomplete. Try again.", state: state) }
        return .code(code, state: state)
    }

    static func tokenRequest(_ config: AuthConfig, code: String, pkce: PKCE) -> URLRequest {
        post(config.tokenURL, [("grant_type", "authorization_code"), ("code", code), ("redirect_uri", AuthConfig.redirectURI),
                               ("client_id", config.clientID), ("code_verifier", pkce.verifier)])
    }

    static func refreshRequest(_ config: AuthConfig, refreshToken: String) -> URLRequest {
        post(config.tokenURL, [("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", config.clientID)])
    }

    static func userInfoRequest(_ url: URL, accessToken: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// The token endpoint's JSON. A refresh may leave out the refresh token: the old one is kept.
    static func parseTokens(_ data: Data, status: Int, now: Date, previous: AuthTokens? = nil) throws -> AuthTokens {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let error = json["error"] as? String {
            throw AuthError(message: error == "invalid_grant" ? "That sign-in has expired. Sign in again." : json["error_description"] as? String ?? "Sign-in failed (\(error)).")
        }
        guard (200..<300).contains(status), let access = json["access_token"] as? String, !access.isEmpty else {
            throw AuthError(message: "The website didn't accept the sign-in (HTTP \(status)).")
        }
        let lifetime = (json["expires_in"] as? NSNumber)?.doubleValue ?? (json["expires_in"] as? String).flatMap(Double.init)
        return AuthTokens(accessToken: access,
                          refreshToken: json["refresh_token"] as? String ?? previous?.refreshToken,
                          expiresAt: lifetime.map { now.addingTimeInterval($0) },
                          idToken: json["id_token"] as? String ?? previous?.idToken)
    }

    /// OpenID Connect claims (`sub`, `email`, `name`), from the userinfo endpoint or an ID token.
    static func parseUser(_ data: Data) -> AccountUser? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let id = json["sub"] as? String ?? (json["id"] as? String) ?? (json["id"] as? NSNumber)?.stringValue
        guard let id, !id.isEmpty else { return nil }
        let name = json["name"] as? String ?? [json["given_name"], json["family_name"]].compactMap { $0 as? String }.joined(separator: " ")
        return AccountUser(id: id, email: json["email"] as? String, name: name.isEmpty ? nil : name)
    }

    /// The claims inside an ID token, read for display only: it came straight from the token
    /// endpoint over HTTPS, so its signature isn't checked here.
    static func claims(ofIDToken token: String) -> Data? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: text)
    }

    private static func post(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(form(fields).joined(separator: "&").utf8)
        return request
    }

    /// `name=value` pairs, escaping everything outside RFC 3986's unreserved set.
    private static func form(_ fields: [(String, String)]) -> [String] {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")" }
    }
}
