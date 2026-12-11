# Yapper

<img src="native/Assets/YapperAppIcon.png" width="112" alt="Yapper hand logo icon">

An original macOS voice-dictation application inspired by the public desktop experience of Wispr Flow. No Wispr source code, service credentials, or proprietary backend is required.

## Develop

See `DEVELOPMENT.md`: one-time setup, the `./dev.sh watch` loop, how screens and state are organised, branches and pull requests, and releasing with `./release.sh`.

## Run

Requires macOS 14 or later. Quit any running Yapper, then open `build/Yapper.app` or double-click `run.command`. The launcher uses an existing signed app without rebuilding; a source checkout builds it first. New users should use a notarized release and keep the app in Applications.

The installer is generated with `sh package-dmg.sh`. Open the resulting `Yapper.dmg`, drag Yapper to Applications, eject the disk image, and launch Yapper from Applications. The image contains only the signed app and the Applications shortcut, not source files or a saved profile.

For development, `./build.sh` compiles the app for the host architecture and signs it with the single available Apple Development certificate. If multiple are installed, set `YAPPER_SIGN_IDENTITY` to the intended signing identity. Keep the bundle identifier `studio.yapper.local` and certificate consistent across updates; changing either can require renewed permission grants. `YAPPER_ALLOW_ADHOC=1` is an explicit temporary local fallback only.

For distribution outside the App Store, obtain a Developer ID Application certificate, then run `YAPPER_RELEASE=1 ./build.sh` (with `YAPPER_SIGN_IDENTITY` if needed). This mode uses Hardened Runtime, a secure timestamp and the audio-input entitlement. Submit the resulting app archive to Apple's notary service, staple the ticket to the app, verify it with Gatekeeper, and distribute that verified app. Development-signed builds are not notarized public releases.

## Implemented in this build

- Compact 8:11 portrait window with dictation history and a simple Settings button in the upper-right corner.
- Native, multi-resolution Dock icon generated from the editable Fn keycap SVG during each build.
- White rounded portrait frame, macOS traffic lights, serif transcripts, a six-dot history scroll control with no duplicate native scrollbar, a curved bottom-right resize grip that preserves the 8:11 ratio, and a small shortcut hint.
- Dictate opens directly to history with a single copy action per transcript. No search, account, greeting, name, metrics or promotional card.
- Native speech recognition, editable push-to-talk and hands-free shortcuts (defaults Fn and Control + Option + Shift + D), Escape cancellation, recording indicator, and Accessibility text insertion when permitted.
- Hands-free and Live are separate modes; see `HANDS_FREE_AND_LIVE.md`. Pressing the hands-free shortcut once starts or stops Hands-free, which pastes without Return. Pressing it twice quickly turns Live on or off, which needs earphones as the sound output.
- Dynamic Island notices: the recording pill springs open into a bubble copied from the iOS 17 Dynamic Island Figma banners, for Live on/off and for earphones connecting (with battery when macOS knows it), disconnecting or taking over the sound (with ↩ to switch back), then folds back. They wait while you dictate. Settings → Voice → Device notices.
- While Live is on, the earbuds' Play/Pause gesture (double-tap on realme Buds T300) or the wired earphone's middle button starts a recording, and the next gesture or press stops it. Live pastes, presses Return, and reads the agent's answer in the earphones. While Live is off, both controls stay with music. On the earbuds' own mic a Live recording ends after 2 s of quiet, because a second gesture would go to Siri. Otherwise Live uses a non-Bluetooth microphone to keep the media controls working. Device compatibility requires the gesture to reach macOS as a media key or a remote playback command.
- Settings → Shortcuts → Change opens a native editor with up to four key bindings per mode, Fn alone support, validation, reset, and local persistence.
- Native floating recording bar with hover expansion, tooltips, ten-bar audio meter, processing spinner, and animated edge docking. See `RECORDING_BAR.md`.
- Existing local vocabulary and style data remain compatible with the native formatter, but their separate screens are no longer exposed.
- Scratchpad is no longer exposed in the interface. Previously saved notes are preserved in the local profile.
- Settings has only Shortcuts, Microphone, My languages, App Language, and Theme. Microphone selection applies to this app's input engine; the active dictation language uses Apple Speech's supported locales. English, Japanese, and Telugu are available for the main app interface, and light/dark/system themes are supported.
- New users sign in through Yapper's website in their browser (`WEBSITE_LOGIN.md`), then see a live permissions screen once. Continue becomes available when all four permissions are granted; "Set up later" skips it. Returning users go straight to the main window; if a permission is later switched off, a banner says what stops working and Fix reopens the permissions screen. Settings → Account shows who is signed in and signs out. The in-app help explains how to add Yapper if it does not appear in System Settings and reveals the exact app in Finder. No permissions are granted without the user's approval.

## Architecture

| Layer | Implementation |
|---|---|
| Desktop | Swift, AppKit, NSHostingView, Carbon shortcut registration |
| Audio | AVAudioEngine and Apple Speech: on macOS 26+ the on-device SpeechAnalyzer engine (works with macOS Dictation off), otherwise SFSpeechRecognizer, on-device first with a retry on Apple's server |
| Delivery | Captures the focused Accessibility element and selection at release; native insertion or clipboard-preserving Command-V fallback, with Copy text recovery |
| UI | SwiftUI views, SF Symbols, native AppKit NSTextView; no HTML or WebKit |
| Formatting | Native Swift dictionary, snippet and style transformations; dashboard is not required for external dictation |
| Storage | Versioned JSON profile, atomic writes, revision checks and local file locking |

Data flow: microphone → Apple Speech → transcript formatting → history (if enabled) → insertion or copy recovery. No microphone recording is written to disk by Yapper. Apple Speech may use an online service for languages without on-device support, and to retry a piece the on-device model failed on.

See `SYSTEM_WIDE_DICTATION.md` for the reference findings, architecture and cross-app acceptance tests. Settings → Key access supports live shortcut capture and keyboard testing, standalone left/right modifiers, and ordinary keyboard chords on connected keyboards.

Installed Yapper stores its own profile in `~/Library/Application Support/Yapper/profile.json`. It does not import prototype FlowDesk history or settings. The old FlowDesk profile remains untouched, and subsequent Yapper launches preserve the installed app's own history. The app does not read or modify a Wispr profile.

## Tests

`./dev.sh test` compiles and runs every unit test, including the screen rules in `tests/app-flow-check.swift`. CI runs them on every pull request.

Run `swiftc native/ProfileStore.swift native/TranscriptProcessor.swift tests/native-profile.swift -o /tmp/yapper-profile-check && /tmp/yapper-profile-check` to test the native profile, migration compatibility, formatting and note versions. Run `sh tests/native-check.sh` in an interactive Mac session to check persistence between two isolated application processes. Neither test requests microphone access.

Native bar geometry, state transitions, audio-level smoothing, and edge docking are covered by automated checks. Live microphone use and external-app insertion still require manual verification in an interactive Mac session. Team sync, cloud accounts, meeting transcription and command mode are outside this build. The product is not affiliated with Wispr Flow.
