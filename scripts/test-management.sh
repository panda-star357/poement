#!/usr/bin/env bash
# Poetry management regression: favorites, exclusion, hiding, recycle bin,
# restart, conflict handling, multi-select, context menu, undo, Cmd+A,
# and the real desktop right-click menu.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build/Poement.app/Contents/MacOS/Poement}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    exit 1
fi

mkdir -p "$TMP/home"

echo "=== Management model, recycle bin, conflicts, browser batch/undo ==="
HOME="$TMP/home" "$APP" --management-test

echo
echo "=== Desktop card right-click menu ==="
HOME="$TMP/home" "$APP" --desktop-menu-test

echo
echo "=== Legacy library recycle across independent processes ==="
"$ROOT/scripts/test-legacy-recycle.sh"

echo
echo "MANAGEMENT-SUITE PASS"
