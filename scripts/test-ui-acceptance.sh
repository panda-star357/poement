#!/usr/bin/env bash
# Local GUI acceptance: real foreground management menu, modal NSAlert
# Esc/Return/Cancel, filtered confirmation, the Revisit Past Excerpts menu
# switch across restart, and the interface-language submenu structure.
# Requires a logged-in macOS window server session; not part of CI.
# The app-domain language preference is isolated to a temp file.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    exit 1
fi

mkdir -p "$TMP/home" "$TMP/shots" "$TMP/guard-state" "$TMP/guard-legacy"
STATE="$TMP/language-state.json"
if command -v caffeinate >/dev/null 2>&1; then
    HOME="$TMP/home" POEMENT_TEST_LANGUAGE_STATE="$STATE" caffeinate -d -i -m -u "$APP" --ui-acceptance-test "$TMP/shots" --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy"
else
    HOME="$TMP/home" POEMENT_TEST_LANGUAGE_STATE="$STATE" "$APP" --ui-acceptance-test "$TMP/shots" --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy"
fi
echo "UI-ACCEPTANCE-SUITE PASS"
