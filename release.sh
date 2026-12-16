#!/bin/bash
# Publish a Yapper release: Developer ID build, Apple notarization, DMG and Sparkle appcast.
#
#   ./release.sh check          List what is still missing before you can release
#   ./release.sh setup          Fetch Sparkle into vendor/Sparkle (pinned version, checked fingerprint)
#   ./release.sh 0.6            Release version 0.6 (Developer ID, notarized: opens with no warning)
#   ./release.sh preview 0.6    Release 0.6 signed with "Yapper Local Dev" instead: not notarized,
#                               so people allow it once (Privacy & Security → Open Anyway)
#   ./release.sh publish        Copy the DMGs and appcast.xml into the website (YAPPER_SITE_DIR)
#   ./release.sh notarize-test  Build with the Developer ID and have Apple notarize it, as a dry run:
#                               no version bump, no DMG, no appcast. Leaves build/Yapper.app stapled.
#
# Settings: release.env. Results in build/releases/: Yapper-<version>.dmg and appcast.xml.
# Publish them to the website; every installed copy then updates itself. Release notes: put
# Yapper-<version>.html (or .md) in build/releases before releasing.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=release.env
source ./release.env

SPARKLE_VERSION=2.10.1
SPARKLE_SHA256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
releases=build/releases
plist=native/Info.plist

say() { printf '\033[1m[release]\033[0m %s\n' "$*"; }
die() { printf '\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || true; }

# Same toolchain choice as dev.sh: with only the Command Line Tools, the macOS 26 SDK.
if [ -z "${SDKROOT:-}" ] && [ "$(xcode-select -p 2>/dev/null)" = /Library/Developer/CommandLineTools ]; then
    sdk=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk 2>/dev/null | tail -1 || true)
    if [ -n "$sdk" ]; then export SDKROOT=$sdk; fi
fi

local_identity() {
    security find-certificate -c "Yapper Local Dev" -Z 2>/dev/null | awk '/^SHA-1 hash:/ {print $3; exit}' || true
}

# Whether a released DMG is a preview: previews are signed with "Yapper Local Dev", stable
# releases with the Developer ID.
is_preview_dmg() {
    ! codesign -dv --verbose=2 "$1" 2>&1 | grep -q '^Authority=Developer ID Application:'
}

# The newest DMG in build/releases, or the newest stable one with "stable".
newest_dmg() {
    local dmg found=
    for dmg in $(ls "$releases"/Yapper-*.dmg 2>/dev/null | sort -V); do
        if [ "${1:-}" != stable ] || ! is_preview_dmg "$dmg"; then found=$dmg; fi
    done
    printf '%s' "$found"
}

# The certificate a signed file was signed with, as its SHA-1 (empty when unsigned).
signer_of() {
    codesign -d --extract-certificates="$2/cert" "$1" >/dev/null 2>&1 || return 0
    [ -f "$2/cert0" ] && shasum -a 1 "$2/cert0" | cut -d' ' -f1 | tr '[:lower:]' '[:upper:]'
}

developer_id() {
    if [ -n "${YAPPER_SIGN_IDENTITY:-}" ]; then printf '%s\n' "$YAPPER_SIGN_IDENTITY"; return; fi
    security find-identity -v -p codesigning | awk '/"Developer ID Application:/ {print $2; exit}'
}

setup() {
    if [ "$(cat vendor/Sparkle/VERSION 2>/dev/null)" = "$SPARKLE_VERSION" ]; then
        say "Sparkle $SPARKLE_VERSION is already in vendor/Sparkle"; return
    fi
    local tmp; tmp=$(mktemp -d "${TMPDIR:-/tmp}/yapper-sparkle.XXXXXX")
    mkdir "$tmp/archive" "$tmp/unpacked"
    say "Downloading Sparkle $SPARKLE_VERSION from its GitHub releases ..."
    curl -sSL --fail -o "$tmp/archive/Sparkle.tar.xz" \
        "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
    if [ "$(shasum -a 256 "$tmp/archive/Sparkle.tar.xz" | cut -d' ' -f1)" != "$SPARKLE_SHA256" ]; then
        rm -rf "$tmp"; die "The download doesn't match Sparkle's published fingerprint. Nothing was installed."
    fi
    tar -xJf "$tmp/archive/Sparkle.tar.xz" -C "$tmp/unpacked"
    rm -rf vendor/Sparkle && mkdir -p vendor/Sparkle
    ditto "$tmp/unpacked/Sparkle.framework" vendor/Sparkle/Sparkle.framework
    ditto "$tmp/unpacked/bin" vendor/Sparkle/bin
    cp "$tmp/unpacked/LICENSE" vendor/Sparkle/LICENSE
    printf '%s\n' "$SPARKLE_VERSION" > vendor/Sparkle/VERSION
    rm -rf "$tmp"
    say "Sparkle $SPARKLE_VERSION is in vendor/Sparkle"
}

# Prints every requirement; fails if any is missing. "preview" needs the local certificate
# in place of the Developer ID and notarization.
check() {
    local mode=${1:-release} missing=0
    ok() { printf '  \033[32m✓\033[0m %s\n' "$1"; }
    todo() { printf '  \033[31m✗\033[0m %s\n      %s\n' "$1" "$2"; missing=1; }
    note() { printf '  \033[33m!\033[0m %s\n      %s\n' "$1" "$2"; }

    if [ "$mode" = preview ]; then
        if [ -n "$(local_identity)" ]; then ok "Signing certificate \"Yapper Local Dev\" (preview: not notarized)"
        else todo "Signing certificate" "Create \"Yapper Local Dev\" (DEVELOPMENT.md, one-time setup)."; fi
        note "No Developer ID" "People see \"Apple could not verify Yapper\" once and allow it in System Settings → Privacy & Security → Open Anyway."
    else
        if [ -n "$(developer_id)" ]; then ok "Developer ID Application certificate"
        else todo "Developer ID Application certificate" "Join the Apple Developer Program, create one at developer.apple.com → Certificates, and open the downloaded file. Until then: ./release.sh preview <version>"; fi

        if [ -z "${YAPPER_NOTARY_PROFILE:-}" ]; then todo "Notarization login" "Set YAPPER_NOTARY_PROFILE in release.env."
        elif xcrun notarytool history --keychain-profile "$YAPPER_NOTARY_PROFILE" >/dev/null 2>&1; then ok "Notarization login (\"$YAPPER_NOTARY_PROFILE\")"
        else todo "Notarization login" "Run: xcrun notarytool store-credentials $YAPPER_NOTARY_PROFILE --apple-id <your Apple ID> --team-id <team ID>  (it asks for an app-specific password from account.apple.com; needs internet)"; fi
    fi

    if [ -d vendor/Sparkle/Sparkle.framework ]; then ok "Sparkle $(cat vendor/Sparkle/VERSION 2>/dev/null)"
    else todo "Sparkle" "Run: ./release.sh setup"; fi

    # Only looks the key up: reading it (generate_keys -p) makes macOS ask for your password.
    # generate_appcast reads it once per release; choose Always Allow there.
    local key; key=$(info SUPublicEDKey)
    if [ -n "$key" ] && security find-generic-password -s "https://sparkle-project.org" -a ed25519 >/dev/null 2>&1; then
        ok "Update signing key (in your Keychain; SUPublicEDKey is set)"
    else todo "Update signing key" "Run vendor/Sparkle/bin/generate_keys and put the SUPublicEDKey it prints into native/Info.plist."; fi

    case "${YAPPER_BUNDLE_ID:-}" in
        "") todo "App ID" "Set YAPPER_BUNDLE_ID in release.env, e.g. com.yourdomain.yapper" ;;
        *.local) todo "App ID" "YAPPER_BUNDLE_ID is the development ID. Pick the permanent one." ;;
        *) ok "App ID $YAPPER_BUNDLE_ID" ;;
    esac
    case "${YAPPER_FEED_URL:-}" in
        https://?*) ok "Update feed $YAPPER_FEED_URL" ;;
        *) todo "Update feed" "Set YAPPER_FEED_URL in release.env to an https:// address on your website." ;;
    esac
    case "${YAPPER_DOWNLOAD_URL:-}" in
        https://?*/) ok "Download folder $YAPPER_DOWNLOAD_URL" ;;
        *) todo "Download folder" "Set YAPPER_DOWNLOAD_URL in release.env to an https:// folder ending in /." ;;
    esac

    if [ -n "$(info YapperAuthAuthorizeURL)" ] && [ -n "$(info YapperAuthClientID)" ]; then ok "Website sign-in"
    else note "Website sign-in isn't set up" "Releases still work, but onboarding skips login (see WEBSITE_LOGIN.md)."; fi
    return "$missing"
}

notarize() {
    say "Notarizing $(basename "$1") with Apple (usually a few minutes) ..."
    local out status id
    out=$(xcrun notarytool submit "$1" --keychain-profile "$YAPPER_NOTARY_PROFILE" --wait --output-format json) || true
    status=$(printf '%s' "$out" | plutil -extract status raw -o - - 2>/dev/null || true)
    if [ "$status" != Accepted ]; then
        id=$(printf '%s' "$out" | plutil -extract id raw -o - - 2>/dev/null || true)
        if [ -n "$id" ]; then xcrun notarytool log "$id" --keychain-profile "$YAPPER_NOTARY_PROFILE" || true; fi
        die "Apple didn't accept $(basename "$1") (status: ${status:-no answer}). The log above says why."
    fi
}

# macOS ties people's microphone, Accessibility, Input Monitoring and Speech permissions to
# the certificate an app is signed with. An update signed with a different certificate than
# the last release makes every user grant them all again, so it needs saying yes to once.
signer_check() {
    local last; last=$(newest_dmg)
    [ -n "$last" ] || return 0
    local tmp; tmp=$(mktemp -d "${TMPDIR:-/tmp}/yapper-signer.XXXXXX")
    local before; before=$(signer_of "$last" "$tmp")
    rm -rf "$tmp"
    # The identity is a SHA-1 (what release.sh finds) or a certificate name (YAPPER_SIGN_IDENTITY).
    local now=$1
    if ! [[ $now =~ ^[0-9A-Fa-f]{40}$ ]]; then
        now=$(security find-certificate -c "$1" -Z 2>/dev/null | awk '/^SHA-1 hash:/ {print $3; exit}' || true)
    fi
    now=$(printf '%s' "$now" | tr '[:lower:]' '[:upper:]')
    if [ -n "$before" ] && [ ${#now} -eq 40 ] && [ "$before" != "$now" ] && [ "${YAPPER_ALLOW_SIGNER_CHANGE:-0}" != 1 ]; then
        die "$(basename "$last") was signed with a different certificate. Everyone who updates will have to allow the microphone, Accessibility, Input Monitoring and Speech Recognition again. If that's intended (e.g. the first Developer ID release), tell your users, then run again with YAPPER_ALLOW_SIGNER_CHANGE=1."
    fi
}

release() {
    local version=$1 mode=${2:-release}
    [[ $version =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || die "Give a version like 0.6 or 1.0.1"
    say "Checking everything a $mode needs ..."
    check "$mode" || die "Fix the items marked ✗ above, then run this again."
    [ -z "$(git status --porcelain -- native mcp build.sh release.sh package-dmg.sh)" ] || die "Commit your changes first, so the release matches a commit."
    local dmg="$releases/Yapper-$version.dmg"
    [ ! -e "$dmg" ] || die "$dmg already exists: each version is released once."
    # Sparkle offers whatever has the higher build number, so a lower version would be an "update".
    local current; current=$(info CFBundleShortVersionString)
    if [ -n "$current" ]; then
        if [ "$current" = "$version" ] || [ "$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)" != "$version" ]; then
            die "Version $version isn't above the current $current."
        fi
    fi
    local current_build; current_build=$(info CFBundleVersion)
    [[ $current_build =~ ^[0-9]+$ ]] || die "CFBundleVersion in $plist isn't a number: \"$current_build\"."

    local identity
    if [ "$mode" = preview ]; then identity=$(local_identity); else identity=$(developer_id); fi
    signer_check "$identity"

    # If anything below fails, put Info.plist back and remove the half-made DMG, so the same
    # command can simply be run again.
    local saved; saved=$(mktemp "${TMPDIR:-/tmp}/yapper-info.XXXXXX")
    cp "$plist" "$saved"
    released=0
    trap 'if [ "$released" != 1 ]; then cp "'"$saved"'" "'"$plist"'"; rm -f "'"$dmg"'"; say "Release stopped: native/Info.plist restored, nothing left in '"$releases"'."; fi; rm -f "'"$saved"'"' EXIT

    # Sparkle compares build numbers, so every release gets the next one.
    local build=$(( current_build + 1 ))
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $build" "$plist"
    say "Version $version (build $build) written to native/Info.plist: commit it with this release."

    # A fresh build: nothing left over from development builds.
    rm -rf build/native-stage.* build/previous.* build/Yapper.app
    local app=build/Yapper.app
    mkdir -p "$releases"
    if [ "$mode" = preview ]; then
        say "Building the preview with \"Yapper Local Dev\" ..."
        YAPPER_PREVIEW=1 YAPPER_SIGN_IDENTITY="$identity" YAPPER_BUNDLE_ID="$YAPPER_BUNDLE_ID" YAPPER_FEED_URL="$YAPPER_FEED_URL" ./build.sh
        sh ./package-dmg.sh "$dmg"
        codesign --force --sign "$identity" "$dmg"
    else
        say "Building with the Developer ID ..."
        YAPPER_RELEASE=1 YAPPER_SIGN_IDENTITY="$identity" YAPPER_BUNDLE_ID="$YAPPER_BUNDLE_ID" YAPPER_FEED_URL="$YAPPER_FEED_URL" ./build.sh
        local work; work=$(mktemp -d "${TMPDIR:-/tmp}/yapper-release.XXXXXX")
        # The app is notarized and stapled by itself too, so it opens offline once copied out of the DMG.
        ditto -c -k --keepParent "$app" "$work/Yapper.zip"
        notarize "$work/Yapper.zip"
        xcrun stapler staple "$app"
        rm -rf "$work"

        sh ./package-dmg.sh "$dmg"
        codesign --force --sign "$identity" --timestamp "$dmg"
        notarize "$dmg"
        xcrun stapler staple "$dmg"
        spctl --assess --type open --context context:primary-signature --verbose "$dmg"
    fi

    say "Signing the update with your key and writing the appcast ..."
    say "(macOS asks to let generate_appcast use the key: choose Always Allow, and it won't ask again.)"
    # Once a stable release exists, previews go on the "preview" channel, which only previews
    # take (Updates.swift). Until then every copy out there is a preview without that channel,
    # so previews stay on the default channel to keep reaching them.
    local channel=()
    if [ "$mode" = preview ] && [ -n "$(newest_dmg stable)" ]; then channel=(--channel preview); fi
    vendor/Sparkle/bin/generate_appcast --download-url-prefix "$YAPPER_DOWNLOAD_URL" "${channel[@]+"${channel[@]}"}" "$releases"
    released=1

    say "Released Yapper $version. Next: ./release.sh publish, then commit and push the website."
    printf '  %-40s -> %s\n' "$dmg" "$YAPPER_DOWNLOAD_URL$(basename "$dmg")" "$releases/appcast.xml" "$YAPPER_FEED_URL"
    say "Keep build/releases: older DMGs there let Sparkle make small delta updates."
    say "The development build was replaced by the release; ./dev.sh run brings it back."
}

# A dry run of the signing and notarization half of a release, to check the certificate,
# the notary login and that Apple accepts the app. Changes no version and publishes nothing.
notarize_test() {
    local missing=0
    [ -n "$(developer_id)" ] || { printf '  ✗ No Developer ID Application certificate in your Keychain.\n'; missing=1; }
    xcrun notarytool history --keychain-profile "$YAPPER_NOTARY_PROFILE" >/dev/null 2>&1 \
        || { printf '  ✗ No notarization login "%s" (see ./release.sh check).\n' "$YAPPER_NOTARY_PROFILE"; missing=1; }
    [ -d vendor/Sparkle/Sparkle.framework ] || { printf '  ✗ Sparkle missing: ./release.sh setup\n'; missing=1; }
    [ "$missing" = 0 ] || die "Fix the items above, then run this again."
    local identity app=build/Yapper.app work
    identity=$(developer_id)
    say "Building with the Developer ID (test, version unchanged) ..."
    rm -rf build/native-stage.*
    YAPPER_RELEASE=1 YAPPER_SIGN_IDENTITY="$identity" YAPPER_BUNDLE_ID="$YAPPER_BUNDLE_ID" YAPPER_FEED_URL="$YAPPER_FEED_URL" ./build.sh
    work=$(mktemp -d "${TMPDIR:-/tmp}/yapper-notarize-test.XXXXXX")
    ditto -c -k --keepParent "$app" "$work/Yapper.zip"
    notarize "$work/Yapper.zip"
    rm -rf "$work"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=4 "$app"
    say "Apple notarized the test build and Gatekeeper accepts it. You're ready for ./release.sh <version>."
    say "(build/Yapper.app is now this release-ID build; ./dev.sh run brings the development build back.)"
}

# Copies the release files into the website and points its download links at the newest DMG
# (any href="downloads/Yapper-<version>.dmg"). Commit and push the website yourself.
publish() {
    [ -n "${YAPPER_SITE_DIR:-}" ] && [ -d "$YAPPER_SITE_DIR" ] || die "Set YAPPER_SITE_DIR in release.env to your website's folder."
    [ -f "$releases/appcast.xml" ] || die "Nothing released yet: run ./release.sh <version> (or preview <version>) first."
    # The website offers the newest stable release; previews only until the first stable one.
    local latest; latest=$(newest_dmg stable)
    [ -n "$latest" ] || latest=$(newest_dmg)
    mkdir -p "$YAPPER_SITE_DIR/downloads"
    cp "$releases"/Yapper-*.dmg "$YAPPER_SITE_DIR/downloads/"
    if ls "$releases"/*.delta >/dev/null 2>&1; then cp "$releases"/*.delta "$YAPPER_SITE_DIR/downloads/"; fi
    if ls "$releases"/Yapper-*.html >/dev/null 2>&1; then cp "$releases"/Yapper-*.html "$YAPPER_SITE_DIR/downloads/"; fi
    cp "$releases/appcast.xml" "$YAPPER_SITE_DIR/appcast.xml"
    local page
    for page in "$YAPPER_SITE_DIR"/*.html; do
        [ -e "$page" ] || continue
        sed -i '' -E "s#href=\"downloads/Yapper-[0-9.]+\.dmg\"#href=\"downloads/$(basename "$latest")\"#g" "$page"
    done
    say "Copied $(basename "$latest") and appcast.xml into $YAPPER_SITE_DIR. Review, commit and push it:"
    git -C "$YAPPER_SITE_DIR" status --short
}

case "${1:-}" in
    check) check "${2:-release}" && say "Ready to release." ;;
    setup) setup ;;
    preview) [ -n "${2:-}" ] || die "Give a version: ./release.sh preview 0.6"; release "$2" preview ;;
    publish) publish ;;
    notarize-test) notarize_test ;;
    ""|-h|--help|help) sed -n '2,15p' "$0" ;;
    *) release "$1" ;;
esac
