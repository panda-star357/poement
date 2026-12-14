#!/usr/bin/env bash
# Isolated interface-language regression: new-user default, upgraded macOS
# per-app override, menu switching, restart, and true System Default restore.
# The app's own app-domain language preference is redirected to a temp JSON
# file via POEMENT_TEST_LANGUAGE_STATE; the real user preference is only read.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build/Poement.app/Contents/MacOS/Poement}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FIX="$TMP/fixture"
STATE="$TMP/language-state.json"
mkdir -p "$FIX" "$TMP/home"

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    exit 1
fi

python3 - "$FIX" <<'PY'
import json, os, sys
fix = sys.argv[1]
def write(name, obj):
    with open(os.path.join(fix, name), "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=2)
        f.write("\n")
write("public-poems.json", [
    {"id": "pub-one", "title": "公版一", "author": "甲作者", "era": "现代", "language": "zh", "category": "modern-chinese", "text": "公版一正文。"}
])
write("my-poems.json", [
    {"id": "priv-long", "title": "山中长题测试作品甲乙丙丁戊己庚辛壬癸", "author": "测试作者", "language": "zh", "category": "contemporary", "text": "长题私人诗正文。"}
])
write("favorites.json", {"favorited": ["public:pub-one"], "unfavorited": []})
write("reading-state.json", {"recentPoemKeys": ["public:pub-one"], "readPoemKeys": ["public:pub-one"], "lastDisplayedKey": "public:pub-one"})
write("revisit-state.json", {"version": 1})
write("excerpts.json", {"version": 1, "excerpts": []})
os.makedirs(os.path.join(fix, "backups"), exist_ok=True)
with open(os.path.join(fix, "backups", "existing-backup.json"), "w") as f:
    f.write('{"sentinel":"keep-me"}\n')
PY

REAL_BEFORE="$(defaults read com.piankeshi.desktop AppleLanguages 2>/dev/null || true)"

run_probe() {
    local system_languages="$1"
    local select_language="${2:-}"
    if [[ -n "$select_language" ]]; then
        HOME="$TMP/home" \
            POEMENT_RC4_LANGUAGE_PROBE=1 \
            POEMENT_RC4_PROBE_DIR="$FIX" \
            POEMENT_TEST_LANGUAGE_STATE="$STATE" \
            POEMENT_TEST_SYSTEM_LANGUAGES="$system_languages" \
            POEMENT_RC4_SELECT_LANGUAGE="$select_language" \
            "$APP" --management-test
    else
        HOME="$TMP/home" \
            POEMENT_RC4_LANGUAGE_PROBE=1 \
            POEMENT_RC4_PROBE_DIR="$FIX" \
            POEMENT_TEST_LANGUAGE_STATE="$STATE" \
            POEMENT_TEST_SYSTEM_LANGUAGES="$system_languages" \
            "$APP" --management-test
    fi
}

expect() {
    local output="$1" needle="$2" label="$3"
    if ! grep -Fq "$needle" <<<"$output"; then
        echo "INTERFACE-LANGUAGE-TEST FAIL: $label" >&2
        echo "missing: $needle" >&2
        echo "$output" >&2
        exit 1
    fi
}

# 1. New install: no app-domain override, English system -> English UI, System checked.
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=en selection=system preferred=en" "new user English system"
expect "$OUT" "menu.before title=Interface Language checked=system" "new user English menu"
expect "$OUT" "LANG-PROBE data.unchanged=true" "new user English data"

# 2. New install: Chinese system -> Chinese UI, System checked.
OUT="$(run_probe zh-Hans)"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=system preferred=zh-Hans" "new user Chinese system"
expect "$OUT" "menu.before title=界面语言 checked=system" "new user Chinese menu"
expect "$OUT" "LANG-PROBE data.unchanged=true" "new user Chinese data"

# 3. Upgrade: existing macOS per-app override zh-Hans on an English system.
printf '{"AppleLanguages":["zh-Hans"]}\n' > "$STATE"
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=zh-Hans preferred=zh-Hans" "upgraded Chinese override"
expect "$OUT" "menu.before title=界面语言 checked=zh-Hans" "upgraded checked Chinese"
expect "$OUT" "LANG-PROBE data.unchanged=true" "upgraded data"

# 4. Switch to English through the real language submenu action; prompt + restart.
OUT="$(run_probe en-US en)"
expect "$OUT" "LANG-PROBE action=en selection=en preferred=en checked=en" "switch to English"
expect "$OUT" "prompt=重新启动 Poement 以应用语言" "English switch restart prompt"
expect "$OUT" "LANG-PROBE data.unchanged=true" "English switch data"
python3 - "$STATE" <<'PY'
import json,sys
obj=json.load(open(sys.argv[1]))
assert obj.get("AppleLanguages")==["en"], obj
PY
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=en selection=en preferred=en" "restart English"
expect "$OUT" "menu.before title=Interface Language checked=en" "restart English checked"
expect "$OUT" "LANG-PROBE data.unchanged=true" "restart English data"

# 5. Switch to Simplified Chinese, cross-process restart.
OUT="$(run_probe en-US zh-Hans)"
expect "$OUT" "LANG-PROBE action=zh-Hans selection=zh-Hans preferred=zh-Hans checked=zh-Hans" "switch to Chinese"
expect "$OUT" "LANG-PROBE data.unchanged=true" "Chinese switch data"
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=zh-Hans preferred=zh-Hans" "restart Chinese"
expect "$OUT" "menu.before title=界面语言 checked=zh-Hans" "restart Chinese checked"

# 6. Follow System removes the old app-domain override; English system restores English.
OUT="$(run_probe en-US system)"
expect "$OUT" "LANG-PROBE action=system selection=system preferred=en checked=system" "Follow System from Chinese"
expect "$OUT" "prompt=重新启动 Poement 以应用语言" "Follow System restart prompt"
expect "$OUT" "LANG-PROBE data.unchanged=true" "Follow System data"
python3 - "$STATE" <<'PY'
import json,sys
obj=json.load(open(sys.argv[1]))
assert "AppleLanguages" not in obj, obj
PY
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=en selection=system preferred=en" "restart System on English"
expect "$OUT" "menu.before title=Interface Language checked=system" "System English checked"

# 7. Change simulated system language while still following System.
OUT="$(run_probe zh-Hans)"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=system preferred=zh-Hans" "restart System on Chinese"
expect "$OUT" "menu.before title=界面语言 checked=system" "System Chinese checked"
expect "$OUT" "LANG-PROBE data.unchanged=true" "System Chinese data"

# 7b. Region/unsupported-leading preference lists select the first supported language.
rm -f "$STATE"
OUT="$(run_probe "fr,zh-Hans,en")"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=system preferred=zh-Hans" "system fr,zh-Hans,en selects zh-Hans"
expect "$OUT" "supported fr,zh-Hans,en=>zh-Hans fr,en,zh-Hans=>en zh-Hant-TW=>zh-Hans ja,ko=>en" "supportedCode scan/variants/fallback"
printf '{"AppleLanguages":["fr","zh-Hans","en"]}\n' > "$STATE"
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=zh-Hans preferred=zh-Hans" "app-domain fr,zh-Hans,en selects zh-Hans"
expect "$OUT" "menu.before title=界面语言 checked=zh-Hans" "app-domain fr,zh-Hans,en checked Chinese"
printf '{"AppleLanguages":["fr","en","zh-Hans"]}\n' > "$STATE"
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=en selection=en preferred=en" "app-domain fr,en,zh-Hans selects English"
printf '{"AppleLanguages":["zh_CN","en"]}\n' > "$STATE"
OUT="$(run_probe en-US)"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=zh-Hans preferred=zh-Hans" "app-domain zh_CN variant selects zh-Hans"

# 8. Never modify the real user's Poement per-app language while testing.
REAL_AFTER="$(defaults read com.piankeshi.desktop AppleLanguages 2>/dev/null || true)"
if [[ "$REAL_BEFORE" != "$REAL_AFTER" ]]; then
    echo "INTERFACE-LANGUAGE-TEST FAIL: real app-domain AppleLanguages changed" >&2
    echo "before: $REAL_BEFORE" >&2
    echo "after:  $REAL_AFTER" >&2
    exit 1
fi

echo "INTERFACE-LANGUAGE-TEST PASS new=system/english/chinese upgrade=zh-hans switch=en/zh system-restore=en/zh cross-process=true data-unchanged=true real-prefs-untouched=true"
