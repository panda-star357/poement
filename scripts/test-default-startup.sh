#!/usr/bin/env bash
# Exercise the real default startup path with an injected temporary root.
# This deliberately does NOT use --library-dir, so bootstrapLibraryIfNeeded()
# and resolveLibraryDirectory() follow the same path as a normal first launch.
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

mkdir -p "$TMP/home" "$TMP/state" "$TMP/legacy"
HOME="$TMP/home" "$APP" --startup-test --app-support-dir "$TMP/state" --legacy-library-dir "$TMP/legacy"
