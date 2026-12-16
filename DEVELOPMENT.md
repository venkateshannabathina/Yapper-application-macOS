# Developing Yapper

How Yapper is built, changed and released. Read this once before your first change.

## One-time setup

1. Command Line Tools or Xcode (`xcode-select --install`). macOS 26 SDK or later.
2. A code-signing certificate, so macOS keeps your permission grants between builds. Any
   Apple Development certificate works, or a self-signed one named "Yapper Local Dev" made in
   Keychain Access → Certificate Assistant (type: Code Signing). `dev.sh` finds it.
3. `./release.sh setup` fetches Sparkle (auto-updates) into `vendor/`.

## Daily loop

```
./dev.sh watch
```

Builds, launches, and on every save rebuilds, relaunches and runs the unit tests. Other
commands: `./dev.sh test`, `./dev.sh run`, `./dev.sh logs`, `./dev.sh fake-site` (sign-in
against a test site on this Mac). `./dev.sh` alone lists them.

Development builds use the bundle ID `studio.yapper.local` and the Swift flag `YAPPER_DEV`,
which adds Yapper → Run onboarding… and Test insertion…. Release builds leave both out.

## How the app is put together

**Screens.** The window shows one of three screens, chosen only by `AppFlow.screen`
(`native/AppFlow.swift`, tested in `tests/app-flow-check.swift`):

| Screen | When |
|---|---|
| Sign-in | Sign-in is set up and nobody is signed in |
| Permissions | First-run setup isn't finished, or someone asked for it (banner, menu, Settings → Privacy) |
| Main | Everything else |

Setup shows once. A permission switched off later shows a banner in the main window rather
than taking it over. Signing out (Settings → Account, or Yapper → Sign Out) returns to
sign-in; signing back in goes straight to the main window. To add a screen, add it to
`AppScreen` and a rule to `AppFlow.screen` with a test, never a flag in a view.

**State has one owner.** `FlowModel` owns dictation, permissions and the screen; `Account`
owns the signed-in session (`SessionFile.swift`: a private file in its data folder, not the
Keychain, which asked for your password after every rebuild); `Store` owns window UI state such as the sidebar and
Settings tab; `Updates` owns Sparkle. Views read state and call methods on its owner; they
don't keep copies.

**Where things live.**

| Area | Files |
|---|---|
| Launch, menus, windows | `Host.swift`, `RootView.swift` |
| Sign-in (OAuth + PKCE) | `Account.swift`, `AccountProtocol.swift`, `WEBSITE_LOGIN.md` |
| Sign-in and permissions pages | `Onboarding.swift`, `PermissionDragHelper.swift` |
| Settings | `SettingsWindow.swift` and the `*Page.swift` files, `Design.swift` |
| Dictation | `Dictation.swift`, `SpeechSegments.swift`, `SpeechAttempts.swift`, `TextDelivery.swift`, `Shortcuts.swift`, `LiveSwitch.swift` (Live on/off) |
| Saved data | `ProfileStore.swift` (`~/Library/Application Support/Yapper/profile.json`) |
| Updates | `Updates.swift`, `release.sh` |

## Making a change

1. Branch from an up-to-date `main`: `git switch main && git pull && git switch -c fix/short-name`
   (`feature/…` for new things). `main` is always releasable: nothing is committed to it directly.
2. Keep `./dev.sh watch` running. Logic gets a test in `tests/` (add it to `TESTS` in `dev.sh`);
   screens get checked by hand in the running app, in light and dark mode.
3. Commit small steps, each message saying what changed and why.
4. Push and open a pull request. CI (`.github/workflows/ci.yml`) runs the tests, a
   development build and a compile of the release code. Merge when it's green.

Never commit secrets: signing keys, the Sparkle private key and the notary password stay in
your Keychain, and `.gitignore` blocks the usual files.

## Releasing

Releases go to mightystar.org: the website is the `mighty_star_web` repo, cloned next to this
one (`YAPPER_SITE_DIR` in `release.env`), and GitHub Pages publishes it on every push.

From an up-to-date `main`, with everything committed:

1. `./release.sh check` lists anything still missing. Fix those once.
2. Optional: release notes in `build/releases/Yapper-<version>.html`.
3. Build it. The build starts from scratch, so nothing from development builds gets in:
   - `./release.sh 0.7` with a Developer ID: notarized, opens with no warning.
   - `./release.sh preview 0.7` until then: signed with "Yapper Local Dev", not notarized, so
     people allow it once in System Settings → Privacy & Security → Open Anyway.
4. `./release.sh publish` copies the DMG and `appcast.xml` into the website and points its
   download button at the new DMG. Commit and push the website; installed copies update
   themselves within a day.
5. Commit `native/Info.plist` ("Release 0.7") and tag it: `git tag v0.7`.

Released copies keep their data in `~/Library/Application Support/Yapper`; development builds
use `Yapper Dev` (`native/DataFolder.swift`), so a downloaded copy on your Mac opens fresh,
like it does for everyone else. Quit the development build before opening it: both answer
the `yapper://` sign-in link and the dictation shortcuts.

Back up the Sparkle update key once (`vendor/Sparkle/bin/generate_keys -x key.txt`, kept
somewhere safe and out of the repo). Without it, installed copies can't be updated.
