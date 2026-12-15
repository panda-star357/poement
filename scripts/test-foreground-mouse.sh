#!/usr/bin/env bash
# Best-effort real foreground automation for the RC4 revision.
#
# Launches an isolated, randomly re-identified and re-signed app copy through
# LaunchServices, then drives its real NSStatusItem / NSMenu / NSAlert windows
# with OS-level CGEvent mouse and keyboard events posted by an external helper
# (separate process, not NSApp.postEvent / performClick inside the app).
#
# No Orca, no TCC or system-permission changes, no real user data or real
# language domain writes.  The helper only uses the already-authorized local
# accessibility session and reports trust=true/false.
#
# A logged-in, UNLOCKED window-server session is required: while macOS is
# locked, the lock screen (loginwindow) owns input and foreground activation
# and clicks cannot reach the isolated app.  In that case the script exits 2
# with "FOREGROUND-MOUSE-TEST BLOCKED" instead of claiming success.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC_APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app}"
OUT_DIR="${1:-}"
TMP="$(mktemp -d)"
RANDOM_ID="com.piankeshi.desktop.rc4test.fg.$(uuidgen | tr '[:upper:]' '[:lower:]' | tr -d '-')"
APP="$TMP/PoementForegroundTest.app"
FIX="$TMP/fixture"
STATE="$TMP/language-state.json"
SHOTS="$TMP/shots"
cleanup() {
    pkill -f "$APP/Contents/MacOS/Poement" >/dev/null 2>&1 || true
    defaults delete "$RANDOM_ID" >/dev/null 2>&1 || true
    rm -rf "$TMP"
}
trap cleanup EXIT
if [[ ! -d "$SRC_APP" ]]; then echo "ERROR: app not found: $SRC_APP" >&2; exit 1; fi
cp -R "$SRC_APP" "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $RANDOM_ID" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
mkdir -p "$FIX" "$TMP/home" "$SHOTS" "$TMP/logs" "$TMP/guard-state" "$TMP/guard-legacy"
printf '{"AppleLanguages":["zh-Hans"]}\n' > "$STATE"
python3 - "$FIX" <<'PY'
import json, os, sys
fix=sys.argv[1]
def w(n,o):
    with open(os.path.join(fix,n),'w',encoding='utf-8') as f: json.dump(o,f,ensure_ascii=False,indent=2); f.write('\n')
w('public-poems.json',[{"id":"pub-one","title":"公版一","author":"甲作者","era":"现代","language":"zh","category":"modern-chinese","text":"公版一正文。"}])
priv=[{"id":"priv-long","title":"山中长题测试作品甲乙丙丁戊己庚辛壬癸","author":"测试作者","language":"zh","category":"contemporary","text":"长题私人诗正文。"}]
for i in range(1,6):
    priv.append({"id":f"trash-{i}","title":f"回收站诗{i}","author":"回收作者","language":"zh","category":"contemporary","text":f"回收站诗{i}正文。"})
w('my-poems.json',priv)
w('favorites.json',{"favorited":["public:pub-one"],"unfavorited":[]})
w('reading-state.json',{"recentPoemKeys":["public:pub-one"],"readPoemKeys":["public:pub-one"],"lastDisplayedKey":"public:pub-one"})
w('revisit-state.json',{"version":1})
w('excerpts.json',{"version":1,"excerpts":[]})
PY
# Trusted external event helper (compiled and run from this shell, not from the app).
cat > "$TMP/fg_event.swift" <<'SWIFT'
import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
setbuf(stdout, nil)
let a = CommandLine.arguments
let src = CGEventSource(stateID: .hidSystemState)
func point(_ xs: String, _ ys: String) -> CGPoint {
    let x = Double(xs)!, yAppKit = Double(ys)!
    let h = NSScreen.screens.first?.frame.height ?? 0
    return CGPoint(x: x, y: h - yAppKit)
}
if a.count >= 2 && a[1] == "trusted" {
    print("trusted=\(AXIsProcessTrusted())")
} else if a.count >= 2 && a[1] == "locked" {
    // The lock screen runs in loginwindow at a very high window layer and
    // covers the display; in that state synthetic clicks cannot reach apps.
    let screen = NSScreen.screens.first?.frame ?? .zero
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var locked = false
    var evidence = "no-loginwindow-window"
    for w in info {
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        let layer = w[kCGWindowLayer as String] as? Int ?? 0
        let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let width = bounds["Width"] as? Double ?? 0
        let height = bounds["Height"] as? Double ?? 0
        if owner == "loginwindow" && layer >= 2000 && width >= screen.width && height >= screen.height {
            locked = true
            evidence = "loginwindow layer=\(layer) bounds=\(Int(width))x\(Int(height))"
            break
        }
    }
    print("locked=\(locked) evidence=\(evidence)")
} else if a.count >= 4 && a[1] == "move" {
    let p = point(a[2], a[3])
    if let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left) {
        move.post(tap: .cghidEventTap)
        usleep(120000)
    }
} else if a.count >= 4 && a[1] == "click" {
    let p = point(a[2], a[3])
    if let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left) {
        move.post(tap: .cghidEventTap)
        usleep(120000)
    }
    if let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left) {
        down.post(tap: .cghidEventTap)
        usleep(70000)
    }
    if let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left) {
        up.post(tap: .cghidEventTap)
        usleep(120000)
    }
} else if a.count >= 3 && a[1] == "key" {
    let k = CGKeyCode(a[2])!
    if let down = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: true) {
        down.post(tap: .cghidEventTap)
        usleep(70000)
    }
    if let up = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: false) {
        up.post(tap: .cghidEventTap)
        usleep(100000)
    }
}
SWIFT
swiftc -swift-version 5 -framework AppKit -framework ApplicationServices -framework CoreGraphics "$TMP/fg_event.swift" -o "$TMP/fg_event" >/dev/null 2>&1
TRUST="$("$TMP/fg_event" trusted)"
LOCKED="$("$TMP/fg_event" locked)"
echo "FOREGROUND-MOUSE randomBundle=$RANDOM_ID helper $TRUST $LOCKED source=$SRC_APP"
if [[ "$TRUST" != "trusted=true" ]]; then
    echo "FOREGROUND-MOUSE-TEST BLOCKED reason=external-CGEvent-helper-lacks-existing-accessibility-authorization (no permission changes attempted)" >&2
    exit 2
fi
if [[ "$LOCKED" == locked=true* ]]; then
    echo "FOREGROUND-MOUSE-TEST BLOCKED reason=macOS-session-locked (${LOCKED#locked=true }) — lock screen owns input/foreground activation; real CGEvent clicks cannot reach an isolated app. No permission changes; no Orca." >&2
    exit 2
fi

cat > "$TMP/driver.py" <<'PY'
import os, subprocess, sys, time
log_path, helper, mode = sys.argv[1], sys.argv[2], sys.argv[3]
def emit(line):
    print(line, flush=True)
def event(*args):
    r = subprocess.run([helper, *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"helper {args} failed: {r.stderr}")
def wait_for(substr, timeout=12.0):
    deadline = time.time() + timeout
    pos = 0
    buf = ""
    while time.time() < deadline:
        if os.path.exists(log_path):
            with open(log_path, 'r', encoding='utf-8', errors='replace') as f:
                f.seek(pos)
                chunk = f.read()
                pos = f.tell()
            if chunk:
                buf += chunk
                while '\n' in buf:
                    line, buf = buf.split('\n', 1)
                    emit(line)
                    if substr in line:
                        return line
        time.sleep(0.05)
    raise TimeoutError(f"timeout waiting for {substr!r}; tail={buf!r}")
def frame(line, kind):
    parts = line.split()
    assert parts[1] == kind, line
    x, y, w, h = [float(v) for v in parts[2:6]]
    return x + w / 2.0, y + h / 2.0
def wait_pass(substr="FOREGROUND-MOUSE mode=", timeout=15.0):
    line = wait_for(substr, timeout)
    if "pass=true" not in line:
        raise RuntimeError(f"mode result not passing: {line}")
    return line
if mode.startswith("trash-"):
    line = wait_for("FRAME empty-trash", 12.0)
    x, y = frame(line, "empty-trash")
    print(f"DRIVER click empty-trash at {x:.1f},{y:.1f}", flush=True)
    event("click", str(x), str(y))
    wait_for("ALERT_OPEN", 8.0)
    if mode == "trash-cancel-mouse":
        line = wait_for("FRAME cancel", 6.0)
        x, y = frame(line, "cancel")
        print(f"DRIVER click cancel at {x:.1f},{y:.1f}", flush=True)
        event("click", str(x), str(y))
    elif mode == "trash-esc":
        print("DRIVER key esc", flush=True)
        event("key", "53")
    else:
        print("DRIVER key return", flush=True)
        event("key", "36")
    wait_pass()
elif mode.startswith("revisit-"):
    if "verify" in mode:
        wait_pass("FOREGROUND-MOUSE restart=", 12.0)
    else:
        line = wait_for("FRAME status", 12.0)
        x, y = frame(line, "status")
        print(f"DRIVER click status item at {x:.1f},{y:.1f}", flush=True)
        event("click", str(x), str(y))
        line = wait_for("FRAME rotation", 8.0)
        x, y = frame(line, "rotation")
        print(f"DRIVER hover rotation at {x:.1f},{y:.1f}", flush=True)
        event("move", str(x), str(y))
        line = wait_for("FRAME strategy", 8.0)
        x, y = frame(line, "strategy")
        print(f"DRIVER hover strategy at {x:.1f},{y:.1f}", flush=True)
        event("move", str(x), str(y))
        line = wait_for("FRAME revisit", 8.0)
        x, y = frame(line, "revisit")
        print(f"DRIVER click revisit at {x:.1f},{y:.1f}", flush=True)
        event("click", str(x), str(y))
        wait_pass()
else:
    raise RuntimeError("unknown mode")
PY

run_mode() {
    local mode="$1"
    local log="$TMP/logs/$mode.log"
    local err="$TMP/logs/$mode.err"
    rm -f "$log" "$err"
    caffeinate -d -i -m -u -t 45 open -n \
        --env HOME="$TMP/home" \
        --env POEMENT_RC4_FOREGROUND_MOUSE="$mode" \
        --env POEMENT_RC4_PROBE_DIR="$FIX" \
        --env POEMENT_TEST_LANGUAGE_STATE="$STATE" \
        --env POEMENT_TEST_SYSTEM_LANGUAGES=zh-Hans \
        -o "$log" --stderr "$err" \
        -a "$APP" --args --ui-acceptance-test "$SHOTS" --app-support-dir "$TMP/guard-state" --legacy-library-dir "$TMP/guard-legacy"
    if ! python3 "$TMP/driver.py" "$log" "$TMP/fg_event" "$mode"; then
        echo "--- stdout ($mode) ---" >&2; cat "$log" 2>/dev/null >&2 || true
        echo "--- stderr ($mode) ---" >&2; cat "$err" 2>/dev/null >&2 || true
        exit 1
    fi
    if [[ -s "$err" ]]; then echo "--- stderr ($mode) ---" >&2; cat "$err" >&2; fi
    for _ in $(seq 1 50); do
        pgrep -f "$APP/Contents/MacOS/Poement" >/dev/null 2>&1 || break
        sleep 0.1
    done
}

run_mode revisit-verify-off
run_mode revisit-enable
run_mode revisit-verify-on
run_mode revisit-disable
run_mode revisit-verify-off
run_mode trash-esc
run_mode trash-return
run_mode trash-cancel-mouse

if [[ -n "$OUT_DIR" ]]; then
    mkdir -p "$OUT_DIR"
    cp "$TMP/logs"/*.log "$TMP/logs"/*.err "$OUT_DIR"/ 2>/dev/null || true
    [[ -f "$SHOTS/foreground-revisit-menu-before-click.png" ]] && cp "$SHOTS/foreground-revisit-menu-before-click.png" "$OUT_DIR/"
fi
echo "FOREGROUND-MOUSE-TEST PASS randomBundle=$RANDOM_ID modes=revisit-verify-off/enable/verify-on/disable/verify-off/trash-esc/trash-return/trash-cancel-mouse automation=external-CGEvent-real-mouse/keyboard no-Orca no-permission-changes"
