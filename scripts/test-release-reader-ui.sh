#!/usr/bin/env bash
# Real-window verification of the RELEASE build in isolation (1.7.1 §7).
# Launches randomly re-identified, ad-hoc re-signed copies of build/Poement.app
# with temporary official-poems fixtures and drives them only through OS-level
# events, Accessibility metadata and real window capture + Vision OCR.  No test
# switch/test build is used; the production binary is checked as shipped.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REL_APP="${POEMENT_RELEASE_APP:-$ROOT/build/Poement.app}"
OUT="${1:-$ROOT/build-test/release-reader-ui}"
TMP="$(mktemp -d)"
CURRENT_PID=""
DRIVER="$TMP/release-reader-driver"
cleanup() {
    if [[ -n "$CURRENT_PID" ]] && kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
        kill -TERM "$CURRENT_PID" >/dev/null 2>&1 || true
        sleep 0.3
        kill -KILL "$CURRENT_PID" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

if [[ ! -d "$REL_APP" || ! -x "$REL_APP/Contents/MacOS/Poement" ]]; then
    echo "ERROR: release app not found: $REL_APP" >&2
    exit 1
fi
mkdir -p "$OUT"
swiftc -O -swift-version 5 "$ROOT/scripts/release-reader-driver.swift" \
    -framework AppKit -framework ApplicationServices -framework Vision -framework CoreGraphics \
    -o "$DRIVER"

fail=0
blocked=0

run_case() {
    local name="$1" poem_id="$2" theme="$3" appearance="$4" font="$5" size="$6" long="$7" browser="$8"
    shift 8
    local T="$TMP/$name"
    local LIB="$T/lib" HOME_DIR="$T/home" CASE_OUT="$OUT/$name"
    mkdir -p "$LIB" "$HOME_DIR" "$CASE_OUT"
    local APP="$T/PoementRelease-$name.app"
    cp -R "$REL_APP" "$APP"
    local RID="com.piankeshi.desktop.releaseui.$name.$(uuidgen | tr '[:upper:]' '[:lower:]' | tr -d '-')"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $RID" "$APP/Contents/Info.plist"
    codesign --force --deep --sign - "$APP" >/dev/null 2>&1
    cp "$ROOT/data/public-poems.json" "$LIB/public-poems.json"
    printf '[]\n' > "$LIB/my-poems.json"
    printf '{"version":1,"excerpts":[]}\n' > "$LIB/excerpts.json"
    printf '{"version":1}\n' > "$LIB/revisit-state.json"
    printf '{"version":1,"excludedPoemKeys":[],"hiddenPoemKeys":[]}\n' > "$LIB/poem-preferences.json"
    printf '{"version":1,"entries":[],"pendingIDs":[]}\n' > "$LIB/recycle-bin.json"
    printf '{"favorited":[],"unfavorited":[]}\n' > "$LIB/favorites.json"
    python3 - "$LIB" "$poem_id" "$theme" "$font" "$size" "$long" <<'PY'
import json, pathlib, sys
lib, poem_id, theme, font, size, long = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4], float(sys.argv[5]), sys.argv[6] == "1"
key = f"public:{poem_id}"
other = "public:cp-26d573765f9527e5c72b" if poem_id != "cp-26d573765f9527e5c72b" else "public:foreign300-frost-13"
(lib / "reading-state.json").write_text(json.dumps({
    "recentPoemKeys": [other, key], "readPoemKeys": [other, key],
    "lastDisplayedKey": key, "pinnedPoemKey": key, "pinExpiresAt": None, "pinUntilManual": True
}, ensure_ascii=False, indent=2) + "\n")
settings = {
    "intervalMinutes": 5.0, "paused": True, "scope": "all",
    "visualTheme": theme, "followSystemAppearance": False,
    "fontStyle": font, "fontSize": size, "titleFontSize": size + 2,
    "autoWidth": False, "width": 360.0, "right": 200.0, "top": 769.0,
    "textColorHex": "#E3DFD5" if theme == "nightInk" else "#26231F",
    "showTranslation": True, "readingMode": "zh-first", "foreignDisplayMode": "bilingual",
    "classicalLayoutMode": "left", "classicalCentered": False, "minimalMode": False,
    "seasonalSelection": False, "longPoemMode": "scroll",
    "enableFadeTransition": False, "pauseOnHoverOrScroll": True,
    "balanceCategories": False, "balanceAuthors": False, "useSqrtAuthorWeight": True,
    "showHoverControls": True, "revisitExcerptsEnabled": False
}
(lib / "settings.json").write_text(json.dumps(settings, ensure_ascii=False, indent=2) + "\n")
PY
    local LOG="$CASE_OUT/app.log"
    local DLOG="$CASE_OUT/driver.log"
    local passargs=(--library-dir "$LIB")
    if [[ "$name" == *always* ]]; then
        passargs+=(-AppleShowScrollBars Always)
    fi
    if [[ "$name" == browser-dark ]]; then
        passargs+=(-AppleInterfaceStyle Dark)
    fi
    echo "===== release-reader $name poem=$poem_id theme=$theme appearance=$appearance font=$font/$size long=$long browser=$browser ====="
    HOME="$HOME_DIR" "$APP/Contents/MacOS/Poement" "${passargs[@]}" > "$LOG" 2>&1 &
    CURRENT_PID=$!
    local drvargs=("$CURRENT_PID" "$CASE_OUT" "$appearance" "$name")
    drvargs+=("$@")
    if [[ "$browser" == "1" ]]; then drvargs+=(--browser); fi
    set +e
    "$DRIVER" "${drvargs[@]}" > "$DLOG" 2>&1
    local rc=$?
    set -e
    cat "$DLOG"
    if [[ "$rc" -eq 2 ]]; then
        blocked=1
    elif [[ "$rc" -ne 0 ]]; then
        fail=1
    fi
    if kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
        kill -TERM "$CURRENT_PID" >/dev/null 2>&1 || true
        sleep 0.3
        kill -KILL "$CURRENT_PID" >/dev/null 2>&1 || true
    fi
    wait "$CURRENT_PID" 2>/dev/null || true
    CURRENT_PID=""
}

# 春怨《Spring Grievance》 id in official library; 采花 id "foreign300-frost-13".
SHORT_ID="cp-26d573765f9527e5c72b"
LONG_ID="foreign300-frost-13"
want_case() {
    [[ -z "${POEMENT_RELEASE_CASES:-}" || " ${POEMENT_RELEASE_CASES} " == *" $1 "* ]]
}
if want_case short-dark; then run_case short-dark "$SHORT_ID" nightInk dark kaiti 20 0 0 "打起黄莺儿" "打起黄莺儿"; fi
if want_case short-light; then run_case short-light "$SHORT_ID" warmPaper light kaiti 20 0 0 "打起黄莺儿" "打起黄莺儿"; fi
if want_case long-dark; then run_case long-dark "$LONG_ID" nightInk dark kaiti 20 1 0 "清晨我离开你" "I LEFT you in the morning" "清晨我离开你"; fi
if want_case long-light; then run_case long-light "$LONG_ID" warmPaper light songti 22 1 0 "清晨我离开你" "I LEFT you in the morning" "清晨我离开你"; fi
if want_case short-light-always; then run_case short-light-always "$SHORT_ID" warmPaper light kaiti 22 0 0 "打起黄莺儿" "打起黄莺儿"; fi
if want_case browser-light; then run_case browser-light "$SHORT_ID" warmPaper light kaiti 20 0 1 "独坐幽篁里" "弹琴复长啸"; fi
if want_case browser-dark; then run_case browser-dark "$LONG_ID" nightInk dark kaiti 20 0 1 "独坐幽篁里" "弹琴复长啸"; fi

if [[ "$fail" -ne 0 ]]; then
    echo "RELEASE-READER-UI FAIL (logs in $OUT)" >&2
    exit 1
fi
if [[ "$blocked" -ne 0 ]]; then
    echo "RELEASE-READER-UI BLOCKED (session locked or accessibility unavailable; logs in $OUT)" >&2
    exit 2
fi
echo "RELEASE-READER-UI PASS isolated-release full-reader short/long dark/light kaiti/songti20/22 scrollbars-auto/always resize reopen browser-light/dark body-crop-OCR"
