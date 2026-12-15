#!/usr/bin/env bash
# Real macOS Look Up verification for the two reader text views.
# Opens an isolated window, selects Chinese and English words, invokes the
# native "Look Up" context-menu item, and captures the system dictionary panel.
# Exit codes: 0 = verified, 2 = system dictionary unavailable/inconclusive.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
OUT="${1:-$ROOT/build/lookup-test}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    echo "Run ./build.sh --test first, or set POEMENT_APP." >&2
    exit 1
fi

mkdir -p "$TMP/home" "$TMP/guard-state" "$TMP/guard-legacy" "$OUT"
HOME="$TMP/home" "$APP" --lookup-test "$OUT" --library-dir "$ROOT/data" --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy"
