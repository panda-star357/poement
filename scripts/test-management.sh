#!/usr/bin/env bash
# Poetry management regression: favorites, exclusion, hiding, recycle bin,
# restart, conflict handling, multi-select, context menu, undo, Cmd+A,
# and the real desktop right-click menu.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    exit 1
fi

mkdir -p "$TMP/home" "$TMP/guard-state" "$TMP/guard-legacy"
# Several assertions check exact Simplified Chinese warning/menu copy.  Pin the
# isolated app-domain test language instead of depending on the runner's system
# language or the developer's real Poement app-domain preference.
STATE="$TMP/language-state.json"
printf '{"AppleLanguages":["zh-Hans"]}\n' > "$STATE"
export POEMENT_TEST_SYSTEM_LANGUAGES=zh-Hans
export POEMENT_TEST_LANGUAGE_STATE="$STATE"

echo "=== Management model, recycle bin, conflicts, browser batch/undo ==="
HOME="$TMP/home" "$APP" --management-test --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy"

echo
echo "=== Desktop card right-click menu ==="
HOME="$TMP/home" "$APP" --desktop-menu-test --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy"

echo
echo "=== Legacy library recycle across independent processes ==="
"$ROOT/scripts/test-legacy-recycle.sh"

echo
echo "MANAGEMENT-SUITE PASS"
