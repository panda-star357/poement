#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${1:-$ROOT/Resources/AppIcon-source.png}"
CLEAN="$ROOT/Resources/AppIcon-1024.png"
ICONSET="$ROOT/build/AppIcon.iconset"

if [[ ! -f "$SOURCE" ]]; then
    echo "Icon source not found: $SOURCE" >&2
    exit 1
fi

echo "Rebuilding clean 1024 px artwork..."
swift "$ROOT/scripts/rebuild-app-icon.swift" "$SOURCE" "$CLEAN"

rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$CLEAN" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$CLEAN" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
echo "Wrote Resources/AppIcon.icns"
