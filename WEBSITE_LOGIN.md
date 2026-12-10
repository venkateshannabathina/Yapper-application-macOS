# Login via browser: what the website needs

"login via browser" on the welcome screen signs people in on Yapper's website, in their own
browser, then brings them back to the app. It is standard OAuth 2.0 with PKCE, the way desktop
apps such as Slack or Figma sign in. The app side is done (`native/Account.swift`,
`native/AccountProtocol.swift`). The website needs to provide the part below.

## The flow

1. The app opens the website's **authorize** page in the default browser, with a one-time
   `state` and a PKCE `code_challenge`.
2. The person signs in on the website, the same way as on the web (Google, email, anything).
3. The website redirects the browser to `yapper://auth/callback?code=…&state=…`. The browser
   asks to open Yapper, and macOS hands the link to the app.
4. The app checks `state`, then POSTs the `code` and its PKCE `code_verifier` to the **token**
   endpoint. It gets an access token and a refresh token back.
5. The app asks **userinfo** who signed in, saves the session privately in its data folder
   (`session.json`, readable only by your Mac account) and goes
   on to permissions the first time, or straight to the main window after that. Settings →
   Account → Sign Out (or Yapper → Sign Out) removes it and returns to the sign-in page.

## What the website must provide

An OAuth 2.0 **public client** for the desktop app:

- A client ID. There is no client secret, because a desktop app can't keep one hidden.
- Allowed redirect URI: exactly `yapper://auth/callback`
- Grant: authorization code, with PKCE `S256` **required**. Codes are single use and expire
  within a few minutes.
- Refresh tokens (scope `offline_access`). The app also asks for `openid profile email`.

Endpoints:

| Endpoint | Request | Reply |
|---|---|---|
| authorize (GET) | `response_type=code&client_id&redirect_uri&scope&state&code_challenge&code_challenge_method=S256` | redirect to `yapper://auth/callback?code=…&state=…` (same `state`), or `?error=access_denied&state=…` if cancelled |
| token (POST, form) | `grant_type=authorization_code&code&redirect_uri&client_id&code_verifier`, or `grant_type=refresh_token&refresh_token&client_id` | JSON `access_token`, `refresh_token`, `expires_in`, optional `id_token`; errors as `{"error": "invalid_grant"}` |
| userinfo (GET, optional) | `Authorization: Bearer <access token>` | JSON `sub`, `email`, `name` (without it, the app reads these from `id_token`) |

Ready-made options: Clerk (OAuth applications), Auth0 (a "Native" application), Supabase
(its OAuth server feature), or the website's own backend.

## Current setup: Auth0

- Tenant `yapper` (US) at `https://yapper.us.auth0.com`. Its dashboard is manage.auth0.com.
- Application "Yapper", type Native. Client ID `Zx49aY7I5xTEP802S3MLX3MXM4uOZvBC`, which is public;
  a native app has no client secret.
- Allowed callback URL: `yapper://auth/callback`.
- Grants: Authorization Code and Refresh Token. Implicit is off.
- Refresh tokens rotate (each one works once) and last at most one year.
- Sign-in methods: email and password, and Google.

Before launch:

- Google sign-in uses Auth0's shared development keys. Add your own Google OAuth client
  under Authentication → Social → google-oauth2.
- Auth0 shows people an extra "confirm sign-in for Yapper" screen, because `yapper://` links
  can't be verified. It is a security feature, so leave it on unless it bothers people.
- Set the login page's logo and colours under Branding → Universal Login.

## Connecting the app

Fill in the four keys in `native/Info.plist`:

```
YapperAuthAuthorizeURL   https://…/oauth/authorize
YapperAuthTokenURL       https://…/oauth/token
YapperAuthUserInfoURL    https://…/oauth/userinfo
YapperAuthClientID       <client id>
```

HTTPS only (plain `http` is accepted for `localhost`). While the keys are empty, the app
skips sign-in (rules in `native/AppFlow.swift`).

To call the website's API as the signed-in person, use `try await Account.shared.accessToken()`
and send it as `Authorization: Bearer …`. It refreshes the token when it has run out.

## Trying it without the website

```
./dev.sh fake-site
```

This runs `tests/fake-login-site.py` on `http://localhost:8787` with one test account and
points the dev build at it until you press Ctrl-C. Then sign out (Settings → Account), choose
login via browser, and press Continue on the page.
