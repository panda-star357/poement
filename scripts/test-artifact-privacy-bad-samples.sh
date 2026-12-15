#!/usr/bin/env bash
# Unpacks the built APP, ZIP, PKG and DMG payloads, proves clean privacy scans
# pass, then injects a private/temp/backup/font bad sample into each unpacked
# payload and proves privacy-scan.sh rejects it.  Only temporary copies are
# modified; nothing is installed or written back into build/.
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

mkdir -p "$TMP/app" "$TMP/zip" "$TMP/dmg-copy" "$TMP/dmg-mount"
ditto "$APP" "$TMP/app/Poement.app"
ditto -x -k "$ZIP" "$TMP/zip"
pkgutil --expand-full "$PKG" "$TMP/pkg" >/dev/null
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$TMP/dmg-mount" "$DMG" >/dev/null
MOUNT="$TMP/dmg-mount"
ditto "$MOUNT" "$TMP/dmg-copy"
hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
MOUNT=""

scan_clean() {
    local label="$1" root="$2"
    if ! "$ROOT/scripts/privacy-scan.sh" --artifact "$root" >/dev/null; then
        echo "ARTIFACT-PRIVACY-BAD-SAMPLE FAIL: clean $label rejected" >&2
        exit 1
    fi
    echo "clean $label accepted"
}

expect_rejected() {
    local label="$1" root="$2" kind="$3"
    if "$ROOT/scripts/privacy-scan.sh" --artifact "$root" >"$TMP/out" 2>"$TMP/err"; then
        echo "ARTIFACT-PRIVACY-BAD-SAMPLE FAIL: $label accepted bad sample ($kind)" >&2
        exit 1
    fi
    if [[ "$kind" == "temp" ]]; then
        if ! grep -q 'private/temp/backup/font file found in artifact' "$TMP/err"; then
            echo "ARTIFACT-PRIVACY-BAD-SAMPLE FAIL: $label failed without privacy error" >&2
            cat "$TMP/err" >&2
            exit 1
        fi
    fi
    echo "bad sample rejected: $label ($kind)"
}

scan_clean "APP payload" "$TMP/app"
scan_clean "ZIP payload" "$TMP/zip"
scan_clean "PKG payload" "$TMP/pkg"
scan_clean "DMG payload copy" "$TMP/dmg-copy"

inject_and_check() {
    local label="$1" app_dir="$2" rel="$3" content="$4" kind="$5" root="$6"
    local target="$app_dir/$rel"
    mkdir -p "$(dirname "$target")"
    printf '%s\n' "$content" > "$target"
    expect_rejected "$label" "$root" "$kind"
    rm -f "$target"
    rmdir "$(dirname "$target")" 2>/dev/null || true
    scan_clean "$label after cleanup" "$root"
}

inject_and_check "APP payload" "$TMP/app/Poement.app" "Contents/Resources/.revisit-state.json.tmp.999" '{"x":1}' temp "$TMP/app"
inject_and_check "ZIP payload" "$TMP/zip/Poement.app" "Contents/Resources/DefaultLibrary/excerpts-20261214-000000-001.json" '[]' temp "$TMP/zip"
inject_and_check "PKG payload" "$TMP/pkg/Payload/Poement.app" "Contents/Resources/DefaultLibrary/poem-preferences.json" '{"version":1}' temp "$TMP/pkg"
inject_and_check "DMG payload copy" "$TMP/dmg-copy/Poement.app" "Contents/Resources/DefaultLibrary/recycle-bin.json" '{"version":1}' temp "$TMP/dmg-copy"
inject_and_check "DMG payload copy font" "$TMP/dmg-copy/Poement.app" "Contents/Resources/DefaultLibrary/sample.ttf" 'x' temp "$TMP/dmg-copy"

echo "ARTIFACT-PRIVACY-BAD-SAMPLE PASS app/zip/pkg/dmg clean+rejected"
