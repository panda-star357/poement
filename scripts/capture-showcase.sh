#!/usr/bin/env bash
# Regenerates the eight public README showcase images from isolated product
# renders (01–07 via the test build's |--capture-showcase| mode, same production
# views, no debug overlays) and the real mounted-DMG Finder window (08).
# Uses only the repository official-poems fixture; never reads user data.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/docs/images/showcase}"
TEST_APP="${POEMENT_TEST_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
DMG="${POEMENT_DMG:-$ROOT/build/Poement-macos-universal.dmg}"
TMP="$(mktemp -d)"
MOUNTED=0
cleanup() {
    osascript -e 'tell application "Finder" to close container window of disk "Poement"' >/dev/null 2>&1 || true
    if [[ "$MOUNTED" -eq 1 ]]; then
        hdiutil detach /Volumes/Poement -force >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

if [[ ! -x "$TEST_APP" ]]; then
    echo "ERROR: test app binary not found; run ./build.sh --test (showcase harness only exists in test build)" >&2
    exit 1
fi
if [[ ! -f "$DMG" ]]; then
    echo "ERROR: DMG not found; run ./build.sh --universal --zip --pkg --dmg" >&2
    exit 1
fi
mkdir -p "$OUT" "$TMP/lib" "$TMP/guard"
cp "$ROOT/data/public-poems.json" "$TMP/guard/public-poems.json"
printf '{"AppleLanguages":["zh-Hans"]}\n' > "$TMP/lang.json"

# 01–07: real product views composited over the harness's opaque backdrop.
POEMENT_TEST_LANGUAGE_STATE="$TMP/lang.json" POEMENT_TEST_SYSTEM_LANGUAGES=zh-Hans \
    "$TEST_APP" --capture-showcase "$OUT" \
    --library-dir "$TMP/guard" --app-support-dir "$TMP/guard" --legacy-library-dir "$TMP/guard"

# 08: real Finder window of the mounted final DMG.
if [[ -e /Volumes/Poement ]]; then
    echo "ERROR: /Volumes/Poement is already mounted" >&2
    exit 1
fi
hdiutil attach -readonly -noautoopen "$DMG" >/dev/null 2>&1
MOUNTED=1
sleep 1
osascript - <<'APPLESCRIPT'
tell application "Finder"
    tell disk "Poement"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {245, 140, 905, 588}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 128
        set text size of theViewOptions to 12
        set background picture of theViewOptions to file ".background:background.png"
        set position of item "Poement.app" of container window to {170, 210}
        set position of item "Applications" of container window to {490, 210}
        update without registering applications
    end tell
end tell
APPLESCRIPT
open -a Finder /Volumes/Poement
sleep 1.5
cat > "$TMP/topcheck.swift" <<'SW'
import AppKit
import CoreGraphics
import Foundation
let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
var topLayer0: (owner: String, name: String, x: Int, y: Int, w: Int, h: Int, id: Int)?
for w in info {
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    guard layer == 0 else { continue }
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    let name = w[kCGWindowName as String] as? String ?? ""
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    topLayer0 = (owner, name, Int(b["X"] as? Double ?? 0), Int(b["Y"] as? Double ?? 0), Int(b["Width"] as? Double ?? 0), Int(b["Height"] as? Double ?? 0), w[kCGWindowNumber as String] as? Int ?? 0)
    break
}
if let t = topLayer0, front == "Finder", t.owner == "Finder", t.name == "Poement", t.x == 245, t.y == 140, t.w == 660, t.h == 448 {
    print("TOP OK id=\(t.id) front=\(front)")
} else {
    print("TOP BAD front=\(front) window=\(String(describing: topLayer0))")
    exit(1)
}
SW
TOPCHECK="$(swift "$TMP/topcheck.swift")"
echo "$TOPCHECK"
if [[ "$TOPCHECK" != TOP\ OK* ]]; then
    echo "ERROR: Finder DMG window is not the verified topmost layer-0 window; refusing region capture" >&2
    exit 1
fi
/usr/sbin/screencapture -x -R 245,140,660,448 "$OUT/08-dmg-install.png"
osascript -e 'tell application "Finder" to close container window of disk "Poement"' >/dev/null 2>&1 || true
hdiutil detach /Volumes/Poement >/dev/null 2>&1 || true
MOUNTED=0
echo "SHOWCASE-IMAGES PASS dir=$OUT files=$(cd "$OUT" && ls 0*.png | wc -l | tr -d ' ')"
