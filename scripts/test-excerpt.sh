#!/usr/bin/env bash
# Exercise private excerpts: capture, snapshots, source edit/delete, remove/undo,
# corrupt/write failures, revisit boundaries, and browser list/search.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    echo "Run ./build.sh --test first, or set POEMENT_APP." >&2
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
HOME="$TMP/home" "$APP" --excerpt-test --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy"
