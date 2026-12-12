import Foundation

@main struct AccountCheck {
    static func main() {
        // PKCE: RFC 7636 appendix B's worked example, and fresh verifiers.
        let rfc = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        assert(rfc.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let a = PKCE(), b = PKCE()
        assert(a.verifier.count == 43 && a != b)
        assert(a.verifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })

        // Config: all of authorize, token and client ID, HTTPS except a site on this Mac.
        let values = ["YapperAuthAuthorizeURL": "https://example.com/oauth/authorize?prompt=login",
                      "YapperAuthTokenURL": "https://example.com/oauth/token", "YapperAuthClientID": " yapper-desktop "]
        let config = AuthConfig.load { values[$0] }!
        assert(config.clientID == "yapper-desktop" && config.userInfoURL == nil)
        assert(AuthConfig.load { _ in nil } == nil)
        assert(AuthConfig.load { $0 == "YapperAuthClientID" ? "" : values[$0] } == nil)
        assert(AuthConfig.load { $0 == "YapperAuthTokenURL" ? "http://example.com/oauth/token" : values[$0] } == nil)
        assert(AuthConfig.load { $0 == "YapperAuthTokenURL" ? "http://localhost:8787/oauth/token" : values[$0] } != nil)
        assert(!AuthConfig.secure(URL(string: "http://localhost.example.com/x")!))
        assert(!AuthConfig.secure(URL(string: "javascript:alert(1)")!))

        // The sign-in page address keeps the site's own query and adds the OAuth fields.
        let url = AuthProtocol.authorizeURL(config, pkce: rfc, state: "st&ate")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        func q(_ name: String) -> String? { items.first { $0.name == name }?.value }
        assert(url.host == "example.com" && url.path == "/oauth/authorize")
        assert(q("prompt") == "login" && q("response_type") == "code" && q("client_id") == "yapper-desktop")
        assert(q("redirect_uri") == "yapper://auth/callback" && q("state") == "st&ate")
        assert(q("code_challenge") == rfc.challenge && q("code_challenge_method") == "S256")
        assert(q("scope") == "openid profile email offline_access")
        assert(url.absoluteString.contains("redirect_uri=yapper%3A%2F%2Fauth%2Fcallback"))

        // The browser's answer.
        func callback(_ text: String) -> AuthCallback? { AuthProtocol.parseCallback(URL(string: text)!) }
        assert(callback("yapper://auth/callback?code=abc&state=xyz") == .code("abc", state: "xyz"))
        assert(callback("YAPPER://Auth/callback?state=xyz&code=abc") == .code("abc", state: "xyz"))
        assert(callback("yapper://auth/callback?error=access_denied&state=xyz") == .failure("Sign-in was cancelled.", state: "xyz"))
        assert(callback("yapper://auth/callback?error=server_error&error_description=Down%20for%20a%20bit&state=xyz") == .failure("Down for a bit", state: "xyz"))
        assert(callback("yapper://auth/callback?code=abc") == .failure("The website's reply was incomplete. Try again.", state: nil))
        assert(callback("yapper://auth/callback") == .failure("The website's reply was incomplete. Try again.", state: nil))
        assert(callback("yapper://other/callback?code=abc&state=xyz") == nil)
        assert(callback("yapper://auth/elsewhere?code=abc&state=xyz") == nil)
        assert(callback("https://auth/callback?code=abc&state=xyz") == nil)

        // Token requests: form-encoded, verifier included, nothing left unescaped.
        let request = AuthProtocol.tokenRequest(config, code: "c/d+e", pkce: rfc)
        assert(request.httpMethod == "POST" && request.url == config.tokenURL)
        assert(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        assert(String(data: request.httpBody!, encoding: .utf8) == "grant_type=authorization_code&code=c%2Fd%2Be&redirect_uri=yapper%3A%2F%2Fauth%2Fcallback&client_id=yapper-desktop&code_verifier=dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        assert(String(data: AuthProtocol.refreshRequest(config, refreshToken: "R 1").httpBody!, encoding: .utf8) == "grant_type=refresh_token&refresh_token=R%201&client_id=yapper-desktop")

        // Token replies.
        let now = Date(timeIntervalSince1970: 1_000_000)
        let tokens = try! AuthProtocol.parseTokens(Data(#"{"access_token":"A","refresh_token":"R","expires_in":3600,"id_token":"I","token_type":"Bearer"}"#.utf8), status: 200, now: now)
        assert(tokens == AuthTokens(accessToken: "A", refreshToken: "R", expiresAt: now.addingTimeInterval(3600), idToken: "I"))
        assert(!tokens.expired(at: now) && tokens.expired(at: now.addingTimeInterval(3550)))
        let refreshed = try! AuthProtocol.parseTokens(Data(#"{"access_token":"B","expires_in":"60"}"#.utf8), status: 200, now: now, previous: tokens)
        assert(refreshed.accessToken == "B" && refreshed.refreshToken == "R" && refreshed.idToken == "I" && refreshed.expiresAt == now.addingTimeInterval(60))
        func failure(_ json: String, _ status: Int) -> String? {
            do { _ = try AuthProtocol.parseTokens(Data(json.utf8), status: status, now: now); return nil }
            catch { return (error as? AuthError)?.message }
        }
        assert(failure(#"{"error":"invalid_grant"}"#, 400) == "That sign-in has expired. Sign in again.")
        assert(failure(#"{"error":"invalid_client","error_description":"Unknown app"}"#, 401) == "Unknown app")
        assert(failure("<html>bad gateway</html>", 502) == "The website didn't accept the sign-in (HTTP 502).")
        assert(failure(#"{"access_token":"A"}"#, 500) != nil)
        assert(failure(#"{"access_token":""}"#, 200) != nil)

        // Who signed in: userinfo, or the ID token's claims.
        assert(AuthProtocol.parseUser(Data(#"{"sub":"u1","email":"a@example.com","name":"Ada"}"#.utf8)) == AccountUser(id: "u1", email: "a@example.com", name: "Ada"))
        assert(AuthProtocol.parseUser(Data(#"{"id":42,"given_name":"Ada","family_name":"Lovelace"}"#.utf8)) == AccountUser(id: "42", email: nil, name: "Ada Lovelace"))
        assert(AuthProtocol.parseUser(Data(#"{"email":"a@example.com"}"#.utf8)) == nil)
        let claims = PKCE.base64URL(Data(#"{"sub":"u2","email":"b@example.com"}"#.utf8))
        let user = AuthProtocol.claims(ofIDToken: "header.\(claims).signature").flatMap(AuthProtocol.parseUser)
        assert(user == AccountUser(id: "u2", email: "b@example.com", name: nil))
        assert(AuthProtocol.claims(ofIDToken: "not-a-token") == nil)

        // A stray sign-in link never cancels a sign-in under way, nor a signed-in session.
        assert(AuthProtocol.strayLinkMessage(signedIn: false, signInPending: false) != nil)
        assert(AuthProtocol.strayLinkMessage(signedIn: false, signInPending: true) == nil)
        assert(AuthProtocol.strayLinkMessage(signedIn: true, signInPending: false) == nil)

        // What the Keychain stores survives a round trip.
        let session = AccountSession(tokens: tokens, user: user)
        assert(try! JSONDecoder().decode(AccountSession.self, from: JSONEncoder().encode(session)) == session)
        print("PASS account: PKCE (RFC 7636 vector), config, sign-in URL, callback, token requests and replies, user, session")
    }
}
