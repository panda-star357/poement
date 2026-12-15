#!/usr/bin/env bash
# Isolated real-window verification of the desktop paperclip pin control.
# Uses randomly re-identified test-app copies, temporary official-poems
# libraries only, OS-level mouse coordinates and real window captures.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="${POEMENT_TEST_APP:-$ROOT/build-test/Poement-Test.app}"
OUT="${1:-$ROOT/build-test/desktop-pin-live}"
TMP="$(mktemp -d)"
CURRENT_PID=""
cleanup() {
    if [[ -n "$CURRENT_PID" ]] && kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
        kill -TERM "$CURRENT_PID" >/dev/null 2>&1 || true
        sleep 0.2
        kill -KILL "$CURRENT_PID" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT
if [[ ! -d "$APP_SRC" ]]; then
    echo "ERROR: test app not found: $APP_SRC (run ./build.sh --test)" >&2
    exit 1
fi
mkdir -p "$OUT" "$TMP/home" "$TMP/guard-state" "$TMP/guard-legacy"
printf '{"AppleLanguages":["zh-Hans"]}\n' > "$TMP/language-state.json"
APP="$TMP/PoementPinLive.app"
cp -R "$APP_SRC" "$APP"
RANDOM_ID="com.piankeshi.desktop.pintest.$(uuidgen | tr '[:upper:]' '[:lower:]' | tr -d '-')"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $RANDOM_ID" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
EXE="$APP/Contents/MacOS/Poement"

fail=0
blocked=0

prepare_lib() {
    local lib="$1" poem_id="$2" theme="$3" appearance="$4" layout="$5" minimal="$6" paused="$7" mode="${8:-normal}"
    rm -rf "$lib"
    mkdir -p "$lib"
    cp "$ROOT/data/public-poems.json" "$lib/public-poems.json"
    printf '[]\n' > "$lib/my-poems.json"
    printf '{"version":1,"excerpts":[]}\n' > "$lib/excerpts.json"
    printf '{"version":1}\n' > "$lib/revisit-state.json"
    printf '{"version":1,"excludedPoemKeys":[],"hiddenPoemKeys":[]}\n' > "$lib/poem-preferences.json"
    printf '{"version":1,"entries":[],"pendingIDs":[]}\n' > "$lib/recycle-bin.json"
    printf '{"favorited":[],"unfavorited":[]}\n' > "$lib/favorites.json"
    python3 - "$lib" "$poem_id" "$theme" "$appearance" "$layout" "$minimal" "$paused" "$mode" <<'PY'
import json, pathlib, sys, time
lib = pathlib.Path(sys.argv[1])
poem_id, theme, appearance, layout, minimal, paused, mode = sys.argv[2:9]
key = f"public:{poem_id}"
rs = {
    "recentPoemKeys": [key], "readPoemKeys": [key], "lastDisplayedKey": key,
    "pinnedPoemKey": None, "pinExpiresAt": None, "pinUntilManual": False
}
if mode == "expiring":
    rs["pinnedPoemKey"] = key
    rs["pinExpiresAt"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 5.0))
    rs["pinUntilManual"] = False
elif mode == "today":
    rs["pinnedPoemKey"] = key
    rs["pinExpiresAt"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 12 * 3600.0))
    rs["pinUntilManual"] = False
(lib / "reading-state.json").write_text(json.dumps(rs, ensure_ascii=False, indent=2) + "\n")
settings = {
    "intervalMinutes": 5.0, "paused": paused == "1", "scope": "all",
    "visualTheme": theme, "followSystemAppearance": False,
    "fontStyle": "kaiti", "fontSize": 20.0, "titleFontSize": 22.0,
    "autoWidth": False, "width": 360.0, "right": 230.0, "top": 600.0,
    "textColorHex": "#E3DFD5" if theme == "nightInk" else "#26231F",
    "showTranslation": True, "readingMode": "zh-first", "foreignDisplayMode": "bilingual",
    "classicalLayoutMode": layout, "classicalCentered": False,
    "minimalMode": minimal == "1", "seasonalSelection": False,
    "longPoemMode": "scroll", "enableFadeTransition": False, "pauseOnHoverOrScroll": False,
    "balanceCategories": False, "balanceAuthors": False, "useSqrtAuthorWeight": True,
    "showHoverControls": True, "revisitExcerptsEnabled": False
}
(lib / "settings.json").write_text(json.dumps(settings, ensure_ascii=False, indent=2) + "\n")
PY
}

run_case() {
    local name="$1" scenario="$2" appearance="$3" lib="$4"
    shift 4
    if [[ -n "${POEMENT_PIN_ONLY:-}" && "$name" != "$POEMENT_PIN_ONLY" ]]; then
        return 0
    fi
    local CASE_OUT="$OUT/$name"
    mkdir -p "$CASE_OUT"
    local LOG="$CASE_OUT/app.log"
    echo "===== desktop-pin-live $name (scenario=$scenario appearance=$appearance) ====="
    HOME="$TMP/home" \
    POEMENT_PIN_SCENARIO="$scenario" \
    POEMENT_READER_APPEARANCE="$appearance" \
    POEMENT_TEST_LANGUAGE_STATE="$TMP/language-state.json" \
    POEMENT_TEST_SYSTEM_LANGUAGES=zh-Hans \
    "$@" \
    "$EXE" --desktop-pin-live "$CASE_OUT" \
        --library-dir "$lib" \
        --app-support-dir "$TMP/guard-state" \
        --legacy-library-dir "$TMP/guard-legacy" \
        > "$LOG" 2>&1 &
    CURRENT_PID=$!
    local waited=0 rc=""
    while [[ "$waited" -lt 600 ]]; do
        if grep -q 'DESKTOP-PIN-LIVE PASS' "$LOG" 2>/dev/null; then rc=0; break; fi
        if grep -q 'DESKTOP-PIN-LIVE FAIL' "$LOG" 2>/dev/null; then rc=1; break; fi
        if grep -q 'DESKTOP-PIN-LIVE BLOCKED' "$LOG" 2>/dev/null; then rc=2; break; fi
        if ! kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
            if wait "$CURRENT_PID"; then rc=0; else rc=$?; fi
            break
        fi
        sleep 0.1
        waited=$((waited + 1))
    done
    if [[ -z "$rc" ]]; then
        echo "TIMEOUT waiting for $name" >&2
        rc=1
    fi
    cat "$LOG"
    if kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
        kill -TERM "$CURRENT_PID" >/dev/null 2>&1 || true
        sleep 0.25
        kill -KILL "$CURRENT_PID" >/dev/null 2>&1 || true
    fi
    wait "$CURRENT_PID" 2>/dev/null || true
    CURRENT_PID=""
    if [[ "$rc" -eq 2 ]]; then
        blocked=1
    elif [[ "$rc" -ne 0 ]]; then
        fail=1
    fi
}

run_toggle() {
    local name="$1" appearance="$2" theme="$3" layout="$4" minimal="$5"
    local lib="$TMP/lib-$name"
    prepare_lib "$lib" "cp-26d573765f9527e5c72b" "$theme" "$appearance" "$layout" "$minimal" "0"
    run_case "$name" "toggle" "$appearance" "$lib"
}

# Horizontal/vertical × dark/light + minimal variants.
run_toggle toggle-dark-horizontal dark nightInk left 0
run_toggle light-horizontal light warmPaper left 0
run_toggle vertical-dark dark nightInk vertical 0
run_toggle vertical-light light celadon vertical 0
run_toggle minimal-horizontal-dark dark nightInk left 1
run_toggle minimal-vertical-light light moonWhite vertical 1

# Long bilingual poem (《采花》) in dark/light: row alignment, eyebrow
# truncation and body/selection geometry on a tall card.
LIB_LONG_DARK="$TMP/lib-long-dark"
prepare_lib "$LIB_LONG_DARK" "foreign300-frost-13" nightInk dark left 0 0
run_case long-dark toggle dark "$LIB_LONG_DARK"
LIB_LONG_LIGHT="$TMP/lib-long-light"
prepare_lib "$LIB_LONG_LIGHT" "foreign300-frost-13" warmPaper light left 0 0
run_case long-light toggle light "$LIB_LONG_LIGHT"

# Originally paused setting must remain paused after pin/unpin.
LIB_PAUSED="$TMP/lib-paused"
prepare_lib "$LIB_PAUSED" "cp-26d573765f9527e5c72b" nightInk dark left 0 1
run_case paused-dark paused dark "$LIB_PAUSED"

# Today pin started from persisted reading-state is visible/clickable too.
LIB_TODAY="$TMP/lib-today"
prepare_lib "$LIB_TODAY" "cp-26d573765f9527e5c72b" nightInk dark left 0 0 "today"
run_case today-dark today dark "$LIB_TODAY"

# Timed pin started from persisted reading-state expires on its real timer.
LIB_EXPIRY="$TMP/lib-expiry"
prepare_lib "$LIB_EXPIRY" "cp-26d573765f9527e5c72b" nightInk dark left 0 0 "expiring"
run_case expiry-dark expiry dark "$LIB_EXPIRY"

# Pinned poem survives a real process restart (shared library directory).
LIB_RESTART="$TMP/lib-restart"
prepare_lib "$LIB_RESTART" "cp-26d573765f9527e5c72b" nightInk dark left 0 0
run_case restart-write restart-write dark "$LIB_RESTART"
run_case restart-verify restart-verify dark "$LIB_RESTART" env "POEMENT_PIN_EXPECT_KEY=public:cp-26d573765f9527e5c72b"

if [[ "$fail" -ne 0 ]]; then
    echo "DESKTOP-PIN-LIVE SUITE FAIL (logs in $OUT)" >&2
    exit 1
fi
if [[ "$blocked" -ne 0 ]]; then
    echo "DESKTOP-PIN-LIVE SUITE BLOCKED (session locked or accessibility unavailable; logs in $OUT)" >&2
    exit 2
fi
echo "DESKTOP-PIN-LIVE SUITE PASS scenarios=horizontal-dark/light vertical-dark/light minimal-horizontal-dark minimal-vertical-light long-dark/light paused today expiry restart real-os-click=true"
