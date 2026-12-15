#!/usr/bin/env bash
# Production release smoke in isolation:
#   * launches the REAL release bundle (no test build, no test flags) with
#     --library-dir pointing at a temporary fixture under sandbox-exec that
#     denies the real PianKeShi/Übersicht directories and the real Poement
#     preferences plist
#   * checks the process stays alive, creates its state in the fixture, and
#     leaves fixture public/private library bytes untouched
#   * verifies an old test switch is rejected before any data/GUI access
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REL_APP="${1:-$ROOT/build/Poement.app}"
TMP="$(mktemp -d)"
APP_PID=""
cleanup() {
    if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" >/dev/null 2>&1; then
        kill -TERM "$APP_PID" >/dev/null 2>&1 || true
        sleep 0.3
        kill -KILL "$APP_PID" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

if [[ ! -d "$REL_APP" || ! -x "$REL_APP/Contents/MacOS/Poement" ]]; then
    echo "ERROR: release app not found: $REL_APP" >&2
    exit 1
fi

COPY="$TMP/PoementReleaseSmoke.app"
LIB="$TMP/library"
mkdir -p "$TMP/home" "$LIB"
cp -R "$REL_APP" "$COPY"
RANDOM_ID="com.piankeshi.desktop.releasesmoke.$(uuidgen | tr '[:upper:]' '[:lower:]' | tr -d '-')"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $RANDOM_ID" "$COPY/Contents/Info.plist"
codesign --force --deep --sign - "$COPY" >/dev/null 2>&1
codesign --verify --deep --strict "$COPY"
EXE="$COPY/Contents/MacOS/Poement"

cp "$ROOT/data/public-poems.json" "$LIB/public-poems.json"
cp "$ROOT/data/my-poems.example.json" "$LIB/my-poems.json"
PUBLIC_BEFORE="$(shasum -a 256 "$LIB/public-poems.json" | awk '{print $1}')"
PRIVATE_BEFORE="$(shasum -a 256 "$LIB/my-poems.json" | awk '{print $1}')"

# The sandbox denies the real personal data locations.  The release app is
# expected to run normally using only the temporary --library-dir fixture.
cat > "$TMP/profile.sb" <<EOF
(version 1)
(allow default)
(deny file-read* file-write* (subpath "$HOME/Library/Application Support/PianKeShi"))
(deny file-read* file-write* (subpath "$HOME/Library/Application Support/Übersicht"))
(deny file-read* file-write* (literal "$HOME/Library/Preferences/com.piankeshi.desktop.plist"))
(deny file-read* file-write* (literal "$HOME/Library/Preferences/com.piankeshi.desktop.selftest.plist"))
EOF

sandbox-exec -f "$TMP/profile.sb" "$EXE" --library-dir "$LIB" >"$TMP/app.out" 2>"$TMP/app.err" &
APP_PID=$!

READY=0
for _ in $(seq 1 100); do
    if ! kill -0 "$APP_PID" >/dev/null 2>&1; then
        echo "RELEASE-SMOKE FAIL: app exited early" >&2
        echo "--- stdout ---" >&2; cat "$TMP/app.out" >&2 || true
        echo "--- stderr ---" >&2; cat "$TMP/app.err" >&2 || true
        exit 1
    fi
    if [[ -f "$LIB/settings.json" ]]; then
        READY=1
        break
    fi
    sleep 0.1
done
if [[ "$READY" -ne 1 ]]; then
    echo "RELEASE-SMOKE FAIL: app did not initialize temporary library settings" >&2
    echo "--- stderr ---" >&2; cat "$TMP/app.err" >&2 || true
    exit 1
fi
sleep 3
if ! kill -0 "$APP_PID" >/dev/null 2>&1; then
    echo "RELEASE-SMOKE FAIL: app was not stable after startup" >&2
    echo "--- stderr ---" >&2; cat "$TMP/app.err" >&2 || true
    exit 1
fi
RSS_KB="$(ps -o rss= -p "$APP_PID" | tr -d ' ')"
[[ -n "$RSS_KB" && "$RSS_KB" -gt 5000 ]]
# Prove the real release app actually registered its desktop card/status UI
# with the WindowServer.  Desktop-level card windows are included by
# optionAll (excludeDesktopElements would hide them).
WINDOW_CHECK="$(APP_PID="$APP_PID" swift -e '
import CoreGraphics
import Foundation
let pid = Int(ProcessInfo.processInfo.environment["APP_PID"] ?? "-1") ?? -1
let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
let own = info.filter { (($0[kCGWindowOwnerPID as String] as? Int) == pid) }
let onscreen = own.filter { (($0[kCGWindowIsOnscreen as String] as? Int) ?? 0) == 1 }
func isLarge(_ w: [String: Any]) -> Bool {
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    return (b["Width"] as? Double ?? 0) >= 120 && (b["Height"] as? Double ?? 0) >= 120
}
let largeAny = own.filter(isLarge)
let largeOn = onscreen.filter(isLarge)
print("\(own.count) \(onscreen.count) \(largeAny.count) \(largeOn.count)")
' 2>/dev/null || echo "0 0 0 0")"
read -r WIN_TOTAL WIN_ONSCREEN WIN_LARGE WIN_LARGE_ONSCREEN <<<"$WINDOW_CHECK"
if [[ "${WIN_LARGE:-0}" -lt 1 ]]; then
    echo "RELEASE-SMOKE FAIL: release app registered no desktop window with the WindowServer (total=${WIN_TOTAL:-?} onscreen=${WIN_ONSCREEN:-?} large=${WIN_LARGE:-?} largeOnscreen=${WIN_LARGE_ONSCREEN:-?})" >&2
    echo "--- stderr ---" >&2; cat "$TMP/app.err" >&2 || true
    exit 1
fi
if [[ -s "$TMP/app.err" ]]; then
    echo "--- app stderr ---" >&2; cat "$TMP/app.err" >&2
fi

PUBLIC_AFTER="$(shasum -a 256 "$LIB/public-poems.json" | awk '{print $1}')"
PRIVATE_AFTER="$(shasum -a 256 "$LIB/my-poems.json" | awk '{print $1}')"
if [[ "$PUBLIC_BEFORE" != "$PUBLIC_AFTER" || "$PRIVATE_BEFORE" != "$PRIVATE_AFTER" ]]; then
    echo "RELEASE-SMOKE FAIL: release startup modified fixture library bytes" >&2
    exit 1
fi
if [[ ! -s "$LIB/settings.json" ]]; then
    echo "RELEASE-SMOKE FAIL: settings.json was not created in temporary library" >&2
    exit 1
fi
if find "$LIB" -name '*.tmp*' -o -name 'public-library-upgrade.json' | grep -q .; then
    echo "RELEASE-SMOKE FAIL: leftover temporary/upgrade file in temporary library" >&2
    exit 1
fi

kill -TERM "$APP_PID" >/dev/null 2>&1 || true
for _ in $(seq 1 50); do
    kill -0 "$APP_PID" >/dev/null 2>&1 || break
    sleep 0.1
done
if kill -0 "$APP_PID" >/dev/null 2>&1; then
    kill -KILL "$APP_PID" >/dev/null 2>&1 || true
fi
APP_PID=""

# Old test switches must be rejected before touching anything or launching the GUI.
REJECT_DIR="$TMP/rejected-library"
set +e
sandbox-exec -f "$TMP/profile.sb" "$EXE" --library-dir "$REJECT_DIR" --management-test >"$TMP/reject.out" 2>"$TMP/reject.err"
REJECT_RC=$?
set -e
if [[ "$REJECT_RC" -ne 2 ]]; then
    echo "RELEASE-SMOKE FAIL: old test switch exit code was $REJECT_RC, expected 2" >&2
    cat "$TMP/reject.err" >&2 || true
    exit 1
fi
if ! grep -Fq "unsupported option: --management-test" "$TMP/reject.err"; then
    echo "RELEASE-SMOKE FAIL: old test switch rejection message missing" >&2
    cat "$TMP/reject.err" >&2 || true
    exit 1
fi
if [[ -e "$REJECT_DIR" ]]; then
    echo "RELEASE-SMOKE FAIL: rejected test switch created/touched a library directory" >&2
    exit 1
fi
set +e
sandbox-exec -f "$TMP/profile.sb" "$EXE" --app-support-dir "$TMP/reject-support" >"$TMP/reject2.out" 2>"$TMP/reject2.err"
REJECT2_RC=$?
set -e
if [[ "$REJECT2_RC" -ne 2 || -e "$TMP/reject-support" ]]; then
    echo "RELEASE-SMOKE FAIL: hidden test isolation flag was accepted" >&2
    cat "$TMP/reject2.err" >&2 || true
    exit 1
fi

echo "RELEASE-SMOKE PASS bundle=$REL_APP randomBundle=$RANDOM_ID sandbox=denied-real-data libraryDir=temp settingsCreated=true rssKB=$RSS_KB uiWindows=$WIN_TOTAL uiOnScreen=$WIN_ONSCREEN uiLarge=$WIN_LARGE uiLargeOnScreen=$WIN_LARGE_ONSCREEN fixturePublicUnchanged=true fixturePrivateUnchanged=true oldTestSwitchRejected=true hiddenIsolationFlagRejected=true"
