#!/usr/bin/env bash
# Two independent processes for the legacy Übersicht library: write recycle
# state, then read/restore it with a fresh process.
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
HOME="$TMP/home" "$APP" --legacy-recycle-probe write --test-root "$TMP" --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy" | tee "$TMP/write.log"
HOME="$TMP/home" "$APP" --legacy-recycle-probe read --test-root "$TMP" --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy" | tee "$TMP/read.log"

grep -q "LEGACY-WRITE displayed=1 stored=1" "$TMP/write.log"
grep -q "LEGACY-READ displayed=1 stored=1" "$TMP/read.log"
grep -q "LEGACY-RESTORE private=3 trash=0" "$TMP/read.log"
echo "LEGACY-RECYCLE-TEST PASS"
