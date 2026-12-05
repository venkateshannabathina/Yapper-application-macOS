#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p "$PWD/build/swift-cache"
# Use a real, stable Apple signing identity. Never replace a failed signed build
# with an ad-hoc signature (that would invalidate users' permission grants).
identity=${YAPPER_SIGN_IDENTITY:-}
release=${YAPPER_RELEASE:-0}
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
staging=$(mktemp -d "$PWD/build/native-stage.XXXXXX")
app="$staging/Yapper.app"
bundle="$app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
swiftc -O -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/build/swift-cache" native/*.swift -o "$bundle/MacOS/Yapper"
# MCP server agents launch to report back (summaries shown under the dictation bubble).
swiftc -O -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/build/swift-cache" mcp/yapper-mcp.swift -o "$bundle/MacOS/yapper-mcp"
cp native/Info.plist "$bundle/Info.plist"
cp native/Assets/OnboardingArt.png native/Assets/OnboardingWordmark.svg native/Assets/OnboardingSky.mp4 "$bundle/Resources/"
cp native/Assets/Figtree.ttf native/Assets/Figtree-OFL.txt "$bundle/Resources/"
swift -module-cache-path "$PWD/build/swift-cache" native/Assets/generate-icon.swift native/Assets/YapperIcon.svg "$bundle/Resources/YapperIcon.icns"
if [ "$release" = 1 ]; then
    codesign --force --sign "$identity" --options runtime --timestamp --entitlements native/Release.entitlements "$app"
    codesign -dv --verbose=4 "$app" 2>&1 | grep -q '^Authority=Developer ID Application:' || { printf '%s\n' 'Release requires Developer ID Application signing.' >&2; exit 1; }
else
    if [ "$identity" = - ]; then printf '%s\n' 'Warning: ad-hoc local build; macOS may require permissions again after a rebuild.' >&2; fi
    codesign --force --sign "$identity" "$app"
fi
codesign --verify --strict "$app"
if [ -d "$PWD/build/Yapper.app" ]; then
    # Keep only the one build being replaced; older copies (~5 MB each) used to pile up forever.
    rm -rf "$PWD"/build/previous.*
    previous=$(mktemp -d "$PWD/build/previous.XXXXXX")
    mv "$PWD/build/Yapper.app" "$previous/Yapper.app"
fi
mv "$app" "$PWD/build/Yapper.app"
rmdir "$staging"
printf '%s\n' 'Built Yapper.app. Quit any older running version before launching this build.'
