#!/usr/bin/env bash
# Real desktop-window, OS-coordinate selection verification (1.7.1 §8).
#
# Launches an isolated, randomly re-identified and re-signed copy of the test
# app with a temporary official-poems library.  A disposable copy is raised
# above unrelated user windows only to receive OS-level CGEvent coordinates;
# no real user library, settings, or installed app is read or touched.
# If the macOS session is locked or accessibility is unavailable the app
# reports BLOCKED (exit 2) instead of claiming success.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC_APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app}"
OUT="${1:-$ROOT/build-test/desktop-selection-live}"
TMP="$(mktemp -d)"
CURRENT_PID=""
cleanup() {
    if [[ -n "$CURRENT_PID" ]] && kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
        kill -TERM "$CURRENT_PID" >/dev/null 2>&1 || true
        sleep 0.3
        kill -KILL "$CURRENT_PID" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

if [[ ! -d "$SRC_APP" ]]; then
    echo "ERROR: app bundle not found: $SRC_APP (run ./build.sh --test)" >&2
    exit 1
fi

mkdir -p "$OUT" "$TMP/home" "$TMP/guard-state" "$TMP/guard-legacy"
APP="$TMP/PoementSelectionLive.app"
cp -R "$SRC_APP" "$APP"
RANDOM_ID="com.piankeshi.desktop.selectiontest.fg.$(uuidgen | tr '[:upper:]' '[:lower:]' | tr -d '-')"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $RANDOM_ID" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
EXE="$APP/Contents/MacOS/Poement"

fail=0
blocked=0

run_scenario() {
    local name="$1" scenario="$2" appearance="$3"
    local LIB="$TMP/lib-$name"
    mkdir -p "$LIB" "$OUT/$name"
    cp "$ROOT/data/public-poems.json" "$LIB/public-poems.json"
    printf '[]\n' > "$LIB/my-poems.json"
    printf '{"version":1,"excerpts":[]}\n' > "$LIB/excerpts.json"
    printf '{"version":1}\n' > "$LIB/revisit-state.json"
    printf '{"version":1,"excludedPoemKeys":[],"hiddenPoemKeys":[]}\n' > "$LIB/poem-preferences.json"
    printf '{"version":1,"entries":[],"pendingIDs":[]}\n' > "$LIB/recycle-bin.json"
    printf '{"favorited":[],"unfavorited":[]}\n' > "$LIB/favorites.json"
    local poem_id="cp-26d573765f9527e5c72b"
    if [[ "$scenario" == "long" || "$scenario" == "gestures-long" ]]; then poem_id="foreign300-frost-13"; fi
    python3 - "$LIB" "$scenario" "$appearance" "$poem_id" <<'PY'
import json, pathlib, sys
lib, scenario, appearance, poem_id = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
rs = {
    "recentPoemKeys": [f"public:{poem_id}"],
    "readPoemKeys": [f"public:{poem_id}"],
    "lastDisplayedKey": f"public:{poem_id}",
    "pinnedPoemKey": None, "pinExpiresAt": None, "pinUntilManual": False
}
(lib / "reading-state.json").write_text(json.dumps(rs, ensure_ascii=False, indent=2) + "\n")
settings = {
    "intervalMinutes": 5.0, "paused": True, "scope": "all",
    "visualTheme": "nightInk" if appearance == "dark" else "warmPaper",
    "followSystemAppearance": False, "fontStyle": "kaiti",
    "fontSize": 20.0, "titleFontSize": 22.0, "autoWidth": False,
    "width": 280.0 if scenario == "gestures-long" else 360.0,
    "right": 230.0, "top": 600.0,
    "textColorHex": "#E3DFD5" if appearance == "dark" else "#26231F",
    "showTranslation": True, "readingMode": "zh-first", "foreignDisplayMode": "bilingual",
    "classicalLayoutMode": "vertical" if scenario in ("vertical", "gestures-vertical") else "left",
    "classicalCentered": False, "minimalMode": False, "seasonalSelection": False,
    "longPoemMode": "scroll", "enableFadeTransition": False, "pauseOnHoverOrScroll": True,
    "balanceCategories": False, "balanceAuthors": False, "useSqrtAuthorWeight": True,
    "showHoverControls": True, "revisitExcerptsEnabled": False
}
(lib / "settings.json").write_text(json.dumps(settings, ensure_ascii=False, indent=2) + "\n")
PY
    local STATE="$TMP/language-state.json"
    printf '{"AppleLanguages":["zh-Hans"]}\n' > "$STATE"
    local LOG="$OUT/$name/app.log"
    echo "===== desktop-selection-live $name (scenario=$scenario appearance=$appearance) ====="
    HOME="$TMP/home" \
    POEMENT_SELECTION_SCENARIO="$scenario" \
    POEMENT_READER_APPEARANCE="$appearance" \
    POEMENT_TEST_LANGUAGE_STATE="$STATE" \
    POEMENT_TEST_SYSTEM_LANGUAGES=zh-Hans \
    "$EXE" --desktop-selection-live "$OUT/$name" \
        --library-dir "$LIB" \
        --app-support-dir "$TMP/guard-state" \
        --legacy-library-dir "$TMP/guard-legacy" \
        > "$LOG" 2>&1 &
    CURRENT_PID=$!
    local waited=0 rc=""
    while [[ "$waited" -lt 450 ]]; do
        if grep -q 'DESKTOP-SELECTION-LIVE PASS' "$LOG" 2>/dev/null; then rc=0; break; fi
        if grep -q 'DESKTOP-SELECTION-LIVE FAIL' "$LOG" 2>/dev/null; then rc=1; break; fi
        if grep -q 'DESKTOP-SELECTION-LIVE BLOCKED' "$LOG" 2>/dev/null; then rc=2; break; fi
        if ! kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
            wait "$CURRENT_PID" || rc=$?
            rc="${rc:-1}"
            break
        fi
        sleep 0.1
        waited=$((waited + 1))
    done
    if [[ -z "$rc" ]]; then
        echo "TIMEOUT waiting for scenario $name" >&2
        rc=1
    fi
    cat "$LOG"
    if kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
        kill -TERM "$CURRENT_PID" >/dev/null 2>&1 || true
        sleep 0.2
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

if [[ -n "${POEMENT_SELECTION_SCENARIOS:-}" ]]; then
    for spec in $POEMENT_SELECTION_SCENARIOS; do
        name="${spec%%:*}"; rest="${spec#*:}"; scenario="${rest%%:*}"; appearance="${rest#*:}"
        run_scenario "$name" "$scenario" "$appearance"
    done
else
    run_scenario short-dark short dark
    run_scenario short-light short light
    run_scenario unlocked-dark unlocked dark
    run_scenario long-dark long dark
    run_scenario vertical-dark vertical dark
    run_scenario vertical-light vertical light
    run_scenario gestures-dark gestures dark
    run_scenario gestures-vertical-dark gestures-vertical dark
    run_scenario gestures-long-dark gestures-long dark
fi

if [[ "$fail" -ne 0 ]]; then
    echo "DESKTOP-SELECTION-FOREGROUND FAIL (logs in $OUT)" >&2
    exit 1
fi
if [[ "$blocked" -ne 0 ]]; then
    echo "DESKTOP-SELECTION-FOREGROUND BLOCKED (session locked or accessibility unavailable; logs in $OUT)" >&2
    exit 2
fi
echo "DESKTOP-SELECTION-FOREGROUND PASS scenarios=short(dark/light) unlocked long-scroll vertical(dark/light) gestures(horizontal/vertical/long-bilingual) real-os-cgevents=true"
