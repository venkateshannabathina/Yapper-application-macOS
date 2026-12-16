#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p "$PWD/build/swift-cache"
# Use a real, stable Apple signing identity. Never replace a failed signed build
# with an ad-hoc signature (that would invalidate users' permission grants).
identity=${YAPPER_SIGN_IDENTITY:-}
release=${YAPPER_RELEASE:-0}
# A preview is a release build (its app ID, update feed, no development menus) signed with a
# certificate of your own instead of a Developer ID, so it isn't notarized: people allow it
# once in System Settings → Privacy & Security → Open Anyway. ./release.sh preview sets it.
preview=${YAPPER_PREVIEW:-0}
if [ "$preview" = 1 ]; then
    release=1
    [ -n "$identity" ] || { printf '%s\n' 'A preview needs YAPPER_SIGN_IDENTITY (./release.sh preview finds "Yapper Local Dev").' >&2; exit 1; }
fi
if [ -z "$identity" ]; then
    identities=$(security find-identity -v -p codesigning)
    if [ "$release" = 1 ]; then
        candidates=$(printf '%s\n' "$identities" | awk '/"Developer ID Application:/ {print $2}')
    else
        candidates=$(printf '%s\n' "$identities" | awk '/"Apple Development:/ {print $2}')
    fi
    count=$(printf '%s\n' "$candidates" | awk 'NF {n++} END {print n+0}')
    if [ "$count" = 1 ]; then identity=$candidates
    elif [ "$count" = 0 ] && [ "$release" != 1 ] && [ "${YAPPER_ALLOW_ADHOC:-0}" = 1 ]; then identity=-
    else
        printf '%s\n' 'Select a signing certificate with YAPPER_SIGN_IDENTITY. For temporary local builds only, set YAPPER_ALLOW_ADHOC=1.' >&2
        exit 1
    fi
fi
if [ "$identity" = - ] && [ "$release" = 1 ]; then
    printf '%s\n' 'A release requires a Developer ID Application certificate.' >&2; exit 1
fi
# Auto-updates: Sparkle from vendor/Sparkle (./release.sh setup). Builds without it have no updater.
sparkle=vendor/Sparkle/Sparkle.framework
sparkle_flags=
if [ -d "$sparkle" ]; then
    sparkle_flags="-F vendor/Sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks"
elif [ "$release" = 1 ]; then
    printf '%s\n' 'A release needs Sparkle for updates: run ./release.sh setup first.' >&2; exit 1
fi
if [ "$release" = 1 ] && { [ -z "${YAPPER_BUNDLE_ID:-}" ] || [ -z "${YAPPER_FEED_URL:-}" ]; }; then
    printf '%s\n' 'A release needs YAPPER_BUNDLE_ID and YAPPER_FEED_URL (use ./release.sh, which reads release.env).' >&2; exit 1
fi
# Development builds get YAPPER_DEV (developer-only menu items); releases never do.
dev_flags="-D YAPPER_DEV"
if [ "$release" = 1 ]; then dev_flags=; fi
staging=$(mktemp -d "$PWD/build/native-stage.XXXXXX")
app="$staging/Yapper.app"
bundle="$app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
# shellcheck disable=SC2086
swiftc -O -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/build/swift-cache" $sparkle_flags $dev_flags native/*.swift -o "$bundle/MacOS/Yapper"
# MCP server agents launch to report back (summaries shown under the dictation bubble).
swiftc -O -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/build/swift-cache" mcp/main.swift native/DataFolder.swift -o "$bundle/MacOS/yapper-mcp"
cp native/Info.plist "$bundle/Info.plist"
if [ "$release" = 1 ]; then
    # The published app's permanent ID (development builds stay studio.yapper.local) and the
    # appcast it checks for updates.
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $YAPPER_BUNDLE_ID" -c "Add :SUFeedURL string $YAPPER_FEED_URL" "$bundle/Info.plist"
    # Previews also take updates from the feed's "preview" channel; stable builds never see it
    # (Updates.swift, release.sh).
    if [ "$preview" = 1 ]; then /usr/libexec/PlistBuddy -c "Add :YapperUpdateChannel string preview" "$bundle/Info.plist"; fi
fi
if [ -n "$sparkle_flags" ]; then mkdir -p "$bundle/Frameworks"; ditto "$sparkle" "$bundle/Frameworks/Sparkle.framework"; fi
# The onboarding cards (Onboarding*.swift): the wordmark, the hand, the sky videos, the keyboard, the Claude mark.
cp native/Assets/OnboardingWordmark.svg native/Assets/OnboardingHand.png native/Assets/OnboardingWelcome.mp4 \
    native/Assets/OnboardingClouds.mp4 native/Assets/OnboardingKeyboard.jpg native/Assets/OnboardingClaude.svg "$bundle/Resources/"
cp native/Assets/Figtree.ttf native/Assets/Figtree-OFL.txt "$bundle/Resources/"
# The sidebar logo (SidebarView.swift).
cp native/Assets/YapperLogo.png "$bundle/Resources/"
# The start and stop sounds (Cues.swift).
cp native/Assets/CueStart.wav native/Assets/CueStop.wav native/Assets/Cues-LICENSE.txt "$bundle/Resources/"
if [ "$release" = 1 ]; then
    swift -module-cache-path "$PWD/build/swift-cache" native/Assets/generate-icon.swift native/Assets/YapperAppIcon.png "$bundle/Resources/YapperIcon.icns"
else
    # Development builds: no logo and their own name, so they're easy to tell from the real Yapper.
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" -c "Set :CFBundleName Yapper Build" -c "Set :CFBundleDisplayName Yapper Build" "$bundle/Info.plist"
fi
# Nested code first, inside out: Sparkle's helpers, then the framework, then yapper-mcp.
# Notarization needs every program in the app signed with the Developer ID and hardened runtime.
sign() {
    if [ "$release" = 1 ] && [ "$preview" != 1 ]; then codesign --force --sign "$identity" --options runtime --timestamp "$@"
    else codesign --force --sign "$identity" "$@"; fi
}
if [ -n "$sparkle_flags" ]; then
    nested="$bundle/Frameworks/Sparkle.framework/Versions/B"
    sign "$nested/XPCServices/Installer.xpc"
    sign --preserve-metadata=entitlements "$nested/XPCServices/Downloader.xpc"
    sign "$nested/Autoupdate"
    sign "$nested/Updater.app"
    sign "$bundle/Frameworks/Sparkle.framework"
fi
sign "$bundle/MacOS/yapper-mcp"
if [ "$release" = 1 ] && [ "$preview" != 1 ]; then
    codesign --force --sign "$identity" --options runtime --timestamp --entitlements native/Release.entitlements "$app"
    codesign -dv --verbose=4 "$app" 2>&1 | grep -q '^Authority=Developer ID Application:' || { printf '%s\n' 'Release requires Developer ID Application signing.' >&2; exit 1; }
else
    if [ "$identity" = - ]; then printf '%s\n' 'Warning: ad-hoc local build; macOS may require permissions again after a rebuild.' >&2; fi
    codesign --force --sign "$identity" "$app"
fi
codesign --verify --deep --strict "$app"
if [ -d "$PWD/build/Yapper.app" ]; then
    # Keep only the one build being replaced; older copies (~5 MB each) used to pile up forever.
    rm -rf "$PWD"/build/previous.*
    previous=$(mktemp -d "$PWD/build/previous.XXXXXX")
    mv "$PWD/build/Yapper.app" "$previous/Yapper.app"
fi
mv "$app" "$PWD/build/Yapper.app"
rmdir "$staging"
printf '%s\n' 'Built Yapper.app. Quit any older running version before launching this build.'
