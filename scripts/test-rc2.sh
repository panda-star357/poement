#!/usr/bin/env bash
# RC2 regression suite: settings persistence, concurrent-upgrade safety,
# privacy-scan gaps, and excerpt byte-exact round trips.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    exit 1
fi

mkdir -p "$TMP/home" "$TMP/guard-state" "$TMP/guard-legacy" "$TMP/state"
RC2_GUARD=(--app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy")

echo "=== RC2-1 settings persistence (in-process) ==="
HOME="$TMP/home" "$APP" --rc2-settings-test "${RC2_GUARD[@]}"

echo
echo "=== RC2-1 settings persistence (independent processes) ==="
HOME="$TMP/home" "$APP" --settings-write-test --library-dir "$TMP/state" "${RC2_GUARD[@]}"
HOME="$TMP/home" "$APP" --settings-read-test --library-dir "$TMP/state" "${RC2_GUARD[@]}"

echo
echo "=== RC2-3 privacy scan gaps ==="
"$ROOT/scripts/test-privacy-scan.sh"

echo
echo "=== RC2-4 excerpt byte-exact round trip and verification ==="
"$ROOT/scripts/test-excerpt.sh"

echo
echo "=== RC2-2 concurrent upgrade matrix (includes before/after/restart) ==="
"$ROOT/scripts/test-library-upgrade.sh"

echo
echo "RC2-TEST PASS"
