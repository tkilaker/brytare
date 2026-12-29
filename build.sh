#!/bin/sh
# ./build.sh check      compiles without signing, in a temporary folder. Installs and starts nothing.
# ./build.sh register   once per app id: builds for iOS, which makes Xcode register the id with HomeKit.
# ./build.sh install    builds, signs, checks and installs the app and the `hem` command, then starts it.
# BIN_DIR=... ./build.sh install puts `hem` somewhere else than ~/bin.
# register and install need Xcode signed in to your Apple account, and Config/Local.xcconfig (see README.md).
set -eu
cd "$(dirname "$0")"
mode="${1:-}"
case "$mode" in check|register|install) ;; *) sed -n '2,6p' "$0"; exit 2 ;; esac

out=$(mktemp -d "${TMPDIR:-/tmp}/brytare.XXXXXX")
trap 'rm -rf "$out"' EXIT
set -- -project Brytare.xcodeproj -scheme Brytare -configuration Release -derivedDataPath "$out" -quiet

if [ "$mode" = check ]; then
    xcodebuild "$@" -destination 'generic/platform=macOS,variant=Mac Catalyst' CODE_SIGNING_ALLOWED=NO build
    app=$(find "$out/Build/Products" -maxdepth 2 -name Brytare.app)
    file "$app/Contents/MacOS/Brytare"
    echo "Compiled. Nothing was installed or started."
    exit 0
fi

[ -f Config/Local.xcconfig ] ||
    { echo "Copy Config/Local.example.xcconfig to Config/Local.xcconfig and fill it in first." >&2; exit 1; }

if [ "$mode" = register ]; then
    xcodebuild "$@" -destination 'generic/platform=iOS' -allowProvisioningUpdates build
    echo "Registered. Now run: ./build.sh install"
    exit 0
fi

xcodebuild "$@" -destination 'platform=macOS,variant=Mac Catalyst' \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration build ||
    { echo "If it said that the entitlement com.apple.developer.homekit was not found, run ./build.sh register once." >&2; exit 1; }
app=$(find "$out/Build/Products" -maxdepth 2 -name Brytare.app)
codesign --verify --strict "$app"
codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q com.apple.developer.homekit ||
    { echo "The signing has no permission for Apple Home. Nothing was installed." >&2; exit 1; }
[ -f "$app/Contents/embedded.provisionprofile" ] ||
    { echo "The signing profile is missing. Nothing was installed." >&2; exit 1; }

pkill -x Brytare || true
bin="${BIN_DIR:-$HOME/bin}"
mkdir -p "$HOME/Applications" "$bin"
rm -rf "$HOME/Applications/Brytare.app"
ditto "$app" "$HOME/Applications/Brytare.app"
install -m 755 cli/hem "$bin/hem"
open "$HOME/Applications/Brytare.app"
echo "Installed. If macOS asks about Apple Home, allow it. Then run: $bin/hem status"
