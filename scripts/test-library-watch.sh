#!/usr/bin/env bash
# Run the production file-watcher integration test against the built app.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build/Poement.app/Contents/MacOS/Poement}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    echo "Run ./build.sh first, or set POEMENT_APP." >&2
    exit 1
fi

mkdir -p "$TMP/home"
HOME="$TMP/home" "$APP" --library-watch-test
