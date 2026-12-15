#!/usr/bin/env bash
# Isolated real-window full-reader render verification across dark/light,
# themes, Kaiti/Songti 20/22, short classical + long bilingual Frost poem,
# and both system scroller styles (Automatic/overlay and Always/legacy).
# The fixture library is a temporary copy of the repository's official
# public-poems.json; no real user library is read or written.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
OUT="${1:-$ROOT/build-test/reader-ui}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$APP" ]]; then
    echo "ERROR: test app binary not found: $APP (run ./build.sh --test)" >&2
    exit 1
fi

LIB="$TMP/library"
mkdir -p "$LIB" "$TMP/home" "$TMP/guard-state" "$TMP/guard-legacy" "$OUT"
cp "$ROOT/data/public-poems.json" "$LIB/public-poems.json"
printf '[]\n' > "$LIB/my-poems.json"
printf '{"version":1,"excerpts":[]}\n' > "$LIB/excerpts.json"
printf '{"version":1}\n' > "$LIB/revisit-state.json"
printf '{"version":1,"excludedPoemKeys":[],"hiddenPoemKeys":[]}\n' > "$LIB/poem-preferences.json"
printf '{"version":1,"entries":[],"pendingIDs":[]}\n' > "$LIB/recycle-bin.json"

fail=0
blocked=0
for appearance in dark light; do
    for scrollmode in auto always; do
        if [[ -n "${POEMENT_READER_LANG:-}" ]]; then
            export POEMENT_TEST_SYSTEM_LANGUAGES="$POEMENT_READER_LANG"
            printf '{"AppleLanguages":["%s"]}\n' "$POEMENT_READER_LANG" > "$TMP/language-state.json"
            export POEMENT_TEST_LANGUAGE_STATE="$TMP/language-state.json"
        fi
        args=(--reader-render-test "$OUT/$appearance-$scrollmode"
            --library-dir "$LIB"
            --app-support-dir "$TMP/guard-state"
            --legacy-library-dir "$TMP/guard-legacy")
        if [[ "$scrollmode" == "always" ]]; then
            args+=(-AppleShowScrollBars Always)
            scroller_env="legacy"
        else
            args+=(-AppleShowScrollBars Automatic)
            scroller_env="overlay"
        fi
        echo "===== reader-ui appearance=$appearance scrollbars=$scrollmode ====="
        set +e
        HOME="$TMP/home" POEMENT_READER_APPEARANCE="$appearance" POEMENT_READER_SCROLLER_STYLE="$scroller_env" "$APP" "${args[@]}" > "$OUT/$appearance-$scrollmode.log" 2>&1
        rc=$?
        set -e
        cat "$OUT/$appearance-$scrollmode.log"
        if [[ "$rc" -eq 2 ]]; then
            blocked=1
        elif [[ "$rc" -ne 0 ]]; then
            fail=1
        fi
    done
done

if [[ "$fail" -ne 0 ]]; then
    echo "READER-UI-TEST FAIL (see logs in $OUT)" >&2
    exit 1
fi
if [[ "$blocked" -ne 0 ]]; then
    echo "READER-UI-TEST BLOCKED: structural frame/layout checks passed, but real-window body screenshots/OCR require an unlocked macOS session (see logs in $OUT)" >&2
    exit 2
fi
echo "READER-UI-TEST PASS dark/light themes kaiti/songti 20/22 short+long scroll=auto/always real-window-crop-OCR"
