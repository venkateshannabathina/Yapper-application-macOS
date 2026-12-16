#!/bin/bash
# Yapper local development loop.
#
#   ./dev.sh watch   Build, launch, then rebuild + relaunch + run unit tests on every save
#   ./dev.sh run     Build once and (re)launch the app
#   ./dev.sh test    Compile and run the unit tests (no microphone, no permissions)
#   ./dev.sh check   Two-process persistence check against an isolated profile
#   ./dev.sh logs    Stream the running app's log (subsystem studio.yapper.local)
#   ./dev.sh build   Build build/Yapper.app only
#   ./dev.sh fake-site  Point "login via browser" at a test sign-in site on this Mac until Ctrl-C
#
# Environment overrides: YAPPER_SIGN_IDENTITY, SDKROOT (see below).
set -euo pipefail
cd "$(dirname "$0")"

# --- Toolchain ---------------------------------------------------------------
# With only the Command Line Tools (no Xcode), the macOS 27 SDK cannot expand
# SwiftUI's @State macro (its compiler plugin ships with Xcode only). The 26.x
# SDK bundled with the Command Line Tools builds this app cleanly.
if [ -z "${SDKROOT:-}" ] && [ "$(xcode-select -p 2>/dev/null)" = /Library/Developer/CommandLineTools ]; then
    sdk=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk 2>/dev/null | tail -1 || true)
    [ -n "$sdk" ] || sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
    if [ -d "$sdk" ]; then export SDKROOT=$sdk; fi
fi

# --- Signing -----------------------------------------------------------------
# Prefer the self-signed "Yapper Local Dev" certificate in the login keychain:
# it never changes between builds, so macOS keeps Microphone, Speech,
# Accessibility and Input Monitoring grants across rebuilds.
if [ -z "${YAPPER_SIGN_IDENTITY:-}" ]; then
    hash=$(security find-certificate -c "Yapper Local Dev" -Z 2>/dev/null | awk '/^SHA-1 hash:/ {print $3; exit}' || true)
    if [ -n "$hash" ]; then export YAPPER_SIGN_IDENTITY=$hash; fi
fi

app=build/Yapper.app
target="$(uname -m)-apple-macosx14.0"

# --- Unit tests: "<test file in tests/>|<app sources it needs>" ---------------
TESTS=(
    "account-check|native/AccountProtocol.swift"
    "app-flow-check|native/AppFlow.swift"
    "app-location-check|native/AppLocation.swift"
    "day-groups-check|native/DayGroups.swift"
    "feedback-check|native/FeedbackReport.swift"
    "insights-check|native/DictationStats.swift"
    "audio-level|native/AudioLevelMeter.swift"
    "cues-check|native/Cues.swift"
    "data-folder-check|native/DataFolder.swift"
    "bluetooth-earbuds-check|native/BluetoothEarbuds.swift native/Microphones.swift native/AudioHardware.swift"
    "edge-voice-check|native/EdgeVoice.swift"
    "live-mode-check|native/LiveMode.swift native/AudioOutputs.swift native/LiveSwitch.swift native/AudioHardware.swift"
    "long-dictation-check|native/SpeechSegments.swift"
    "modern-speech-check|native/ModernSpeech.swift"
    "native-format|native/TranscriptProcessor.swift"
    "onboarding-path-check|native/OnboardingPath.swift"
    "native-profile|native/ProfileStore.swift native/TranscriptProcessor.swift"
    "reply-match-check|native/ReplyMatch.swift"
    "script-follower-check|native/ScriptFollower.swift"
    "system-audio-mix-check|native/SystemAudio.swift"
    "recording-bar|native/BarMotion.swift native/BarSurface.swift native/RecordingBar.swift native/AudioLevelMeter.swift native/IslandNotice.swift"
    "island-notice-check|native/IslandNotice.swift native/Island.swift native/BarMotion.swift native/AudioOutputs.swift native/LiveMode.swift native/AudioHardware.swift"
    "saved-file-check|native/SavedFile.swift"
    "session-file-check|native/SessionFile.swift native/AccountProtocol.swift native/DataFolder.swift"
    "shortcut-config-check|native/Shortcuts.swift native/FnKey.swift native/MouseButtons.swift native/Microphones.swift native/AudioHardware.swift"
    "speech-attempts-check|native/SpeechAttempts.swift"
    "text-delivery-check|native/TextDelivery.swift"
)

say() { printf '\033[1m[dev %s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }

build() {
    say "Building $app ..."
    local start=$SECONDS
    if ./build.sh; then say "Build OK ($((SECONDS - start))s)"; else say "BUILD FAILED"; return 1; fi
}

relaunch() {
    if pgrep -x Yapper >/dev/null; then
        pkill -x Yapper || true
        for _ in $(seq 50); do pgrep -x Yapper >/dev/null || break; sleep 0.1; done
        pkill -9 -x Yapper 2>/dev/null || true
    fi
    # Right after a quit, Launch Services can refuse with error -600 for a moment: retry.
    local try
    for try in 1 2 3 4 5; do
        if open "$app" 2>/dev/null; then say "Launched $app"; return 0; fi
        sleep 0.5
    done
    say "Couldn't launch $app (still watching; save again or run ./dev.sh run)"
}

run_tests() {
    local out=build/tests; mkdir -p "$out" build/swift-cache
    say "Compiling ${#TESTS[@]} unit tests ..."
    local entry name srcs pids=() failed=0
    for entry in "${TESTS[@]}"; do
        name=${entry%%|*}; srcs=${entry#*|}
        # -Onone keeps assert() active; the tests rely on it.
        # shellcheck disable=SC2086
        swiftc -Onone -target "$target" -module-cache-path build/swift-cache \
            $srcs "tests/$name.swift" -o "$out/$name" >"$out/$name.compile.log" 2>&1 &
        pids+=("$!")
    done
    local i=0
    for entry in "${TESTS[@]}"; do
        name=${entry%%|*}
        if ! wait "${pids[$i]}"; then
            printf '  \033[31mFAIL\033[0m %-24s does not compile:\n' "$name"; grep -m5 'error:' "$out/$name.compile.log" | sed 's/^/        /'
            failed=$((failed + 1))
        elif result=$(perl -e 'alarm 60; exec @ARGV' "$out/$name" 2>&1); then
            printf '  \033[32mPASS\033[0m %-24s %s\n' "$name" "$(printf '%s' "$result" | tail -1 | cut -c1-90)"
        else
            printf '  \033[31mFAIL\033[0m %-24s\n' "$name"; printf '%s\n' "$result" | tail -8 | sed 's/^/        /'
            failed=$((failed + 1))
        fi
        i=$((i + 1))
    done
    if [ "$failed" = 0 ]; then say "All ${#TESTS[@]} unit tests passed"; else say "$failed of ${#TESTS[@]} unit tests FAILED"; return 1; fi
}

persistence_check() {
    # Same as tests/native-check.sh, but against the current build (no rebuild).
    [ -x "$app/Contents/MacOS/Yapper" ] || build
    local profile; profile=$(mktemp -d "${TMPDIR:-/tmp}/yapper-native-check.XXXXXX")
    say "Persistence check (isolated profile, two processes)"
    YAPPER_DATA_DIR=$profile "$app/Contents/MacOS/Yapper" --check &&
        YAPPER_DATA_DIR=$profile "$app/Contents/MacOS/Yapper" --check
    local status=$?
    rm -rf "$profile"
    return $status
}

# --- Sign-in test site ----------------------------------------------------------
# tests/fake-login-site.py stands in for the website (WEBSITE_LOGIN.md). While it runs,
# the dev build's sign-in settings point at it; stopping it puts them back.
AUTH_KEYS=(YapperAuthAuthorizeURL YapperAuthTokenURL YapperAuthUserInfoURL YapperAuthClientID)
fake_site_stop() {
    if [ -n "${FAKE_SITE_PID:-}" ]; then kill "$FAKE_SITE_PID" 2>/dev/null || true; fi
    local key; for key in "${AUTH_KEYS[@]}"; do defaults delete studio.yapper.local "$key" 2>/dev/null || true; done
    say "Fake site stopped; sign-in uses the settings in Info.plist again"
}
fake_site() {
    local base=http://localhost:8787
    defaults write studio.yapper.local YapperAuthAuthorizeURL "$base/oauth/authorize"
    defaults write studio.yapper.local YapperAuthTokenURL "$base/oauth/token"
    defaults write studio.yapper.local YapperAuthUserInfoURL "$base/oauth/userinfo"
    defaults write studio.yapper.local YapperAuthClientID yapper-desktop-dev
    trap fake_site_stop EXIT
    trap 'exit 0' INT TERM
    say "In Yapper: Run onboarding… → login via browser (Ctrl-C here to stop)"
    /usr/bin/python3 -I tests/fake-login-site.py 8787 &
    FAKE_SITE_PID=$!
    wait "$FAKE_SITE_PID"
}

fingerprint() { find native mcp build.sh -type f -print0 | xargs -0 stat -f '%m %z %N' | md5; }

watch() {
    if [ -x "$app/Contents/MacOS/Yapper" ] && [ -z "$(find native mcp build.sh -newer "$app/Contents/MacOS/Yapper" -print -quit)" ]; then
        say "Build is up to date"; relaunch
    else
        build && relaunch || true
    fi
    run_tests || true
    local last; last=$(fingerprint)
    say "Watching native/ and mcp/ for changes (Ctrl-C to stop)"
    while sleep 1; do
        local now; now=$(fingerprint)
        [ "$now" = "$last" ] && continue
        sleep 0.5; now=$(fingerprint)   # let multi-file saves settle
        last=$now
        say "Change detected"
        if build; then relaunch; run_tests || true; fi
        say "Watching for changes ..."
    done
}

case "${1:-watch}" in
    build) build ;;
    run) build && relaunch ;;
    test) run_tests ;;
    check) persistence_check ;;
    logs) exec log stream --style compact --level info --predicate 'subsystem == "studio.yapper.local"' ;;
    watch) watch ;;
    fake-site) fake_site ;;
    *) sed -n '2,12p' "$0"; exit 2 ;;
esac
