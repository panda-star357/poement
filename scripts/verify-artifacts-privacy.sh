#!/usr/bin/env bash
# Unpacks the final app, ZIP, PKG and DMG and runs the privacy file-name gate
# against every payload.  Never installs anything.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${1:-$ROOT/build}"
TMP="$(mktemp -d)"
MOUNT=""

cleanup() {
    if [[ -n "$MOUNT" && -d "$MOUNT" ]]; then
        hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

APP="$BUILD/Poement.app"
ZIP="$BUILD/Poement-macos-universal.zip"
PKG="$BUILD/Poement-macos-universal.pkg"
DMG="$BUILD/Poement-macos-universal.dmg"

for path in "$APP" "$ZIP" "$PKG" "$DMG"; do
    if [[ ! -e "$path" ]]; then
        echo "ERROR: missing artifact: $path" >&2
        exit 1
    fi
done

"$ROOT/scripts/privacy-scan.sh" --artifact "$APP" >/dev/null

mkdir -p "$TMP/zip"
ditto -x -k "$ZIP" "$TMP/zip"
"$ROOT/scripts/privacy-scan.sh" --artifact "$TMP/zip" >/dev/null

pkgutil --expand-full "$PKG" "$TMP/pkg" >/dev/null
"$ROOT/scripts/privacy-scan.sh" --artifact "$TMP/pkg" >/dev/null

mkdir -p "$TMP/dmg"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$TMP/dmg" "$DMG" >/dev/null
MOUNT="$TMP/dmg"
"$ROOT/scripts/privacy-scan.sh" --artifact "$MOUNT" >/dev/null

echo "ARTIFACT-PRIVACY PASS (app, zip, pkg, dmg)"
