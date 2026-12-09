#!/usr/bin/env bash
# Builds a Developer ID–signed, notarized and stapled BetterCleaner-<version>.dmg in build/.
#
# One-time setup (see README › Release):
#   1. A "Developer ID Application" certificate for your team in your login keychain.
#   2. Notary credentials saved in the keychain:
#        xcrun notarytool store-credentials BetterCleaner --apple-id <you@example.com> --team-id <TEAMID>
#
# Usage:
#   TEAM_ID=ABCDE12345 scripts/build-dmg.sh
#
# Options (environment variables):
#   TEAM_ID          required: your 10-character Apple team ID
#   NOTARY_PROFILE   keychain profile from `notarytool store-credentials` (default: BetterCleaner)
#   SKIP_NOTARIZE=1  sign and package only, e.g. to test the script without waiting for Apple
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
BUILD="$ROOT/build"
NOTARY_PROFILE="${NOTARY_PROFILE:-BetterCleaner}"
SKIP_NOTARIZE="${SKIP_NOTARIZE:-0}"

APP_ID="com.bettercleaner.app"
HELPER_ID="com.bettercleaner.helper"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# --- Checks -----------------------------------------------------------------------------------

[[ "$(uname)" == "Darwin" ]] || fail "This script runs on macOS."
[[ -n "${TEAM_ID:-}" ]] || fail "Set TEAM_ID to your Apple team ID, e.g. TEAM_ID=ABCDE12345 $0"
[[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || fail "TEAM_ID should be 10 upper-case letters and digits."
for tool in xcodegen xcodebuild hdiutil codesign; do
    command -v "$tool" >/dev/null || fail "$tool not found (brew install xcodegen; Xcode for the rest)."
done

# The signing identity, picked by team so other certificates in the keychain don't get in the way.
IDENTITY="$(security find-identity -v -p codesigning \
    | grep "Developer ID Application" | grep "($TEAM_ID)" | head -n 1 | awk '{print $2}')"
[[ -n "$IDENTITY" ]] || fail "No \"Developer ID Application\" certificate for team $TEAM_ID in the keychain."

if [[ "$SKIP_NOTARIZE" != "1" ]]; then
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
        || fail "Notary profile \"$NOTARY_PROFILE\" not found. Run: xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <you> --team-id $TEAM_ID"
fi

VERSION="$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml)"
[[ -n "$VERSION" ]] || fail "Couldn't read MARKETING_VERSION from project.yml."
DMG="$BUILD/BetterCleaner-$VERSION.dmg"

notarize() { # notarize <file>: submits, waits, and prints Apple's log if it's rejected
    local file="$1" result="$BUILD/notary-result.plist" id status
    xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist \
        >"$result" || { cat "$result"; fail "Notarization submission failed for $(basename "$file")."; }
    id="$(/usr/libexec/PlistBuddy -c 'Print :id' "$result")"
    status="$(/usr/libexec/PlistBuddy -c 'Print :status' "$result")"
    if [[ "$status" != "Accepted" ]]; then
        xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" || true
        fail "Apple rejected $(basename "$file") with status $status (submission $id). The log above says why."
    fi
    echo "Accepted ($id)"
}

# --- Build ------------------------------------------------------------------------------------

step "Generating the Xcode project (version $VERSION)"
rm -rf "$BUILD"
mkdir -p "$BUILD"
xcodegen generate --quiet

step "Archiving (Release, Developer ID, hardened runtime)"
xcodebuild archive \
    -project BetterCleaner.xcodeproj \
    -scheme BetterCleaner \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$BUILD/BetterCleaner.xcarchive" \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="Developer ID Application" \
    PROVISIONING_PROFILE_SPECIFIER="" \
    OTHER_CODE_SIGN_FLAGS="--timestamp" \
    >"$BUILD/archive.log" 2>&1 \
    || { grep -E 'error:' "$BUILD/archive.log" | head -n 20; fail "Archive failed. Full log: build/archive.log"; }

step "Exporting the app"
cat > "$BUILD/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>teamID</key><string>$TEAM_ID</string>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive \
    -archivePath "$BUILD/BetterCleaner.xcarchive" \
    -exportOptionsPlist "$BUILD/ExportOptions.plist" \
    -exportPath "$BUILD/export" >"$BUILD/export.log" 2>&1 \
    || fail "Export failed. Full log: build/export.log"
APP="$BUILD/export/BetterCleaner.app"
[[ -d "$APP" ]] || fail "Export produced no BetterCleaner.app."

# --- Verify -----------------------------------------------------------------------------------

step "Checking signatures"
HELPER="$APP/Contents/MacOS/BetterCleanerHelper"
PLIST="$APP/Contents/Library/LaunchDaemons/$HELPER_ID.plist"
[[ -x "$HELPER" ]] || fail "The helper is missing from Contents/MacOS."
[[ -f "$PLIST" ]] || fail "The helper's launchd plist is missing from Contents/Library/LaunchDaemons."

codesign --verify --deep --strict --verbose=2 "$APP"

check_signature() { # check_signature <path> <identifier>
    local info
    info="$(codesign -dvv "$1" 2>&1)"
    grep -q "^Identifier=$2$" <<<"$info" || fail "$(basename "$1") is signed as $(grep '^Identifier=' <<<"$info"), expected $2."
    grep -q "^TeamIdentifier=$TEAM_ID$" <<<"$info" || fail "$(basename "$1") isn't signed by team $TEAM_ID."
    grep -q "^Authority=Developer ID Application" <<<"$info" || fail "$(basename "$1") isn't signed with Developer ID."
    grep -q "flags=.*runtime" <<<"$info" || fail "$(basename "$1") doesn't have the hardened runtime."
    grep -q "^Timestamp=" <<<"$info" || fail "$(basename "$1") has no secure timestamp."
    echo "$(basename "$1"): $2, team $TEAM_ID, Developer ID, hardened runtime"
}
check_signature "$APP" "$APP_ID"
check_signature "$HELPER" "$HELPER_ID"

# --- Notarize the app, then the DMG -----------------------------------------------------------

if [[ "$SKIP_NOTARIZE" != "1" ]]; then
    step "Notarizing the app (usually a few minutes)"
    ditto -c -k --keepParent "$APP" "$BUILD/BetterCleaner.zip"
    notarize "$BUILD/BetterCleaner.zip"
    xcrun stapler staple "$APP"
    rm "$BUILD/BetterCleaner.zip"
fi

step "Building the disk image"
STAGING="$BUILD/dmg"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/BetterCleaner.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "BetterCleaner" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGING"
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [[ "$SKIP_NOTARIZE" != "1" ]]; then
    step "Notarizing the disk image"
    notarize "$DMG"
    xcrun stapler staple "$DMG"

    step "Gatekeeper check"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
    spctl --assess --type execute --verbose=2 "$APP"
fi

step "Done"
echo "$DMG"
if [[ "$SKIP_NOTARIZE" == "1" ]]; then
    echo "(not notarized: Gatekeeper will block it on other Macs)"
fi
