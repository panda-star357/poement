#!/usr/bin/env bash
# Real app-domain language test in an isolated, randomly re-identified and
# re-signed copy of Poement.  Uses a synthetic library, real NSMenu actions,
# real UserDefaults application domain, and NO POEMENT_TEST_LANGUAGE_STATE.
# Never writes com.piankeshi.desktop or the global domain.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC_APP="${POEMENT_APP:-$ROOT/build/Poement.app}"
SHOTS_DIR="${1:-}"
TMP="$(mktemp -d)"
RANDOM_ID="com.piankeshi.desktop.rc4test.$(uuidgen | tr '[:upper:]' '[:lower:]' | tr -d '-')"
APP="$TMP/PoementDomainTest.app"
FIX="$TMP/fixture"
cleanup() {
    defaults delete "$RANDOM_ID" >/dev/null 2>&1 || true
    rm -rf "$TMP"
}
trap cleanup EXIT
if [[ ! -d "$SRC_APP" ]]; then echo "ERROR: app bundle not found: $SRC_APP" >&2; exit 1; fi
cp -R "$SRC_APP" "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $RANDOM_ID" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
EXE="$APP/Contents/MacOS/Poement"
mkdir -p "$FIX" "$TMP/home"
if [[ -n "$SHOTS_DIR" ]]; then mkdir -p "$SHOTS_DIR"; fi
python3 - "$FIX" <<'PY'
import json, os, sys
fix=sys.argv[1]
def w(n,o):
    with open(os.path.join(fix,n),'w',encoding='utf-8') as f: json.dump(o,f,ensure_ascii=False,indent=2); f.write('\n')
w('public-poems.json',[{"id":"pub-one","title":"公版一","author":"甲作者","era":"现代","language":"zh","category":"modern-chinese","text":"公版一正文。"}])
w('my-poems.json',[{"id":"priv-long","title":"山中长题测试作品甲乙丙丁戊己庚辛壬癸","author":"测试作者","language":"zh","category":"contemporary","text":"长题私人诗正文。"}])
w('favorites.json',{"favorited":["public:pub-one"],"unfavorited":[]})
w('reading-state.json',{"recentPoemKeys":["public:pub-one"],"readPoemKeys":["public:pub-one"],"lastDisplayedKey":"public:pub-one"})
w('revisit-state.json',{"version":1})
w('excerpts.json',{"version":1,"excerpts":[]})
os.makedirs(os.path.join(fix,'backups'),exist_ok=True)
open(os.path.join(fix,'backups','existing-backup.json'),'w').write('{"sentinel":"keep-me"}\n')
PY

REAL_DOMAIN="com.piankeshi.desktop"
REAL_BEFORE="$(defaults read "$REAL_DOMAIN" AppleLanguages 2>/dev/null || true)"
GLOBAL_BEFORE="$(defaults read -g AppleLanguages 2>/dev/null || true)"
defaults delete "$RANDOM_ID" >/dev/null 2>&1 || true

run_probe() {
    local select_language="${1:-}"
    local capture_path="${2:-}"
    local -a args=(env -u POEMENT_TEST_LANGUAGE_STATE HOME="$TMP/home"
        POEMENT_RC4_LANGUAGE_PROBE=1 POEMENT_RC4_PROBE_DIR="$FIX"
        POEMENT_RC4_REAL_MENU=1)
    if [[ -n "$select_language" ]]; then args+=(POEMENT_RC4_SELECT_LANGUAGE="$select_language"); fi
    if [[ -n "$capture_path" ]]; then args+=(POEMENT_RC4_LANGUAGE_CAPTURE="$capture_path"); fi
    if command -v caffeinate >/dev/null 2>&1; then
        "${args[@]}" caffeinate -d -i -m -u "$EXE" --management-test
    else
        "${args[@]}" "$EXE" --management-test
    fi
}
expect() {
    local output="$1" needle="$2" label="$3"
    if ! grep -Fq "$needle" <<<"$output"; then
        echo "APPDOMAIN-LANGUAGE-TEST FAIL: $label" >&2; echo "missing: $needle" >&2; echo "$output" >&2; exit 1
    fi
}
domain_languages() { defaults read "$RANDOM_ID" AppleLanguages 2>/dev/null || true; }
expect_domain() {
    local expected="$1" label="$2" got
    got="$(domain_languages)"
    if [[ "$got" != *"$expected"* ]]; then
        echo "APPDOMAIN-LANGUAGE-TEST FAIL: $label (expected $expected, got: $got)" >&2; exit 1
    fi
}
expect_no_domain_languages() {
    local label="$1"
    if defaults read "$RANDOM_ID" AppleLanguages >/dev/null 2>&1; then
        echo "APPDOMAIN-LANGUAGE-TEST FAIL: $label (AppleLanguages still present)" >&2; exit 1
    fi
}

echo "APPDOMAIN randomBundleID=$RANDOM_ID source=$SRC_APP"

# 1. New random app domain, real system language (English): System Default, English UI.
OUT="$(run_probe)"
expect "$OUT" "LANG-PROBE bundle=$RANDOM_ID" "new app-domain random bundle"
expect "$OUT" "LANG-PROBE active=en selection=system preferred=en" "new app-domain follows real system"
expect "$OUT" "menu.before title=Interface Language checked=system" "new app-domain checked system"
expect "$OUT" "LANG-PROBE data.unchanged=true" "new app-domain data"
expect_no_domain_languages "initial domain has no AppleLanguages"

# 2. Real menu action -> Simplified Chinese writes actual app-domain AppleLanguages.
OUT="$(run_probe zh-Hans "${SHOTS_DIR:+$TMP/zh-menu.png}")"
expect "$OUT" "LANG-PROBE bundle=$RANDOM_ID" "random bundle id observed"
expect "$OUT" "LANG-PROBE real_menu=1 capture=true" "real NSMenu action for Chinese"
expect "$OUT" "LANG-PROBE action=zh-Hans selection=zh-Hans preferred=zh-Hans checked=zh-Hans" "Chinese menu action result"
expect "$OUT" "prompt=Restart Poement to apply the language" "Chinese switch restart prompt (English UI)"
expect "$OUT" "LANG-PROBE data.unchanged=true" "Chinese switch data"
expect_domain "zh-Hans" "domain after Chinese action"
[[ -n "$SHOTS_DIR" && -f "$TMP/zh-menu.png" ]] && cp "$TMP/zh-menu.png" "$SHOTS_DIR/appdomain-language-zh-selected.png"

# 3. New process (restart) reads actual app domain -> Chinese UI, Chinese checked.
OUT="$(run_probe)"
expect "$OUT" "LANG-PROBE bundle=$RANDOM_ID" "restart Chinese bundle"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=zh-Hans preferred=zh-Hans" "restart Chinese UI"
expect "$OUT" "menu.before title=界面语言 checked=zh-Hans" "restart Chinese checked"
expect "$OUT" "LANG-PROBE data.unchanged=true" "restart Chinese data"

# 4. Real menu action -> English.
OUT="$(run_probe en "${SHOTS_DIR:+$TMP/en-menu.png}")"
expect "$OUT" "LANG-PROBE real_menu=1 capture=true" "real NSMenu action for English"
expect "$OUT" "LANG-PROBE action=en selection=en preferred=en checked=en" "English menu action result"
expect "$OUT" "prompt=重新启动 Poement 以应用语言" "English switch restart prompt"
expect_domain "en" "domain after English action"
[[ -n "$SHOTS_DIR" && -f "$TMP/en-menu.png" ]] && cp "$TMP/en-menu.png" "$SHOTS_DIR/appdomain-language-en-selected.png"
OUT="$(run_probe)"
expect "$OUT" "LANG-PROBE active=en selection=en preferred=en" "restart English UI"
expect "$OUT" "menu.before title=Interface Language checked=en" "restart English checked"

# 5. Unsupported-leading app-domain preference list: fr,zh-Hans,en -> Chinese.
defaults write "$RANDOM_ID" AppleLanguages -array fr zh-Hans en
OUT="$(run_probe)"
expect "$OUT" "LANG-PROBE bundle=$RANDOM_ID" "real domain bundle"
expect "$OUT" "LANG-PROBE active=zh-Hans selection=zh-Hans preferred=zh-Hans" "real app-domain fr,zh-Hans,en selects Chinese"
expect "$OUT" "LANG-PROBE supported fr,zh-Hans,en=>zh-Hans fr,en,zh-Hans=>en zh-Hant-TW=>zh-Hans ja,ko=>en" "supported preference scan"
expect "$OUT" "menu.before title=界面语言 checked=zh-Hans" "real app-domain checked Chinese"

# 6. Real menu action -> System Default clears the actual app-domain override; restart follows real system (English).
OUT="$(run_probe system)"
expect "$OUT" "LANG-PROBE real_menu=1 capture=true" "real NSMenu action for System Default"
expect "$OUT" "LANG-PROBE action=system selection=system preferred=en checked=system" "System Default clears override"
expect "$OUT" "prompt=重新启动 Poement 以应用语言" "System Default restart prompt"
expect_no_domain_languages "domain after System Default"
OUT="$(run_probe)"
expect "$OUT" "LANG-PROBE bundle=$RANDOM_ID" "cleared domain bundle"
expect "$OUT" "LANG-PROBE active=en selection=system preferred=en" "restart follows real system after clearing override"
expect "$OUT" "menu.before title=Interface Language checked=system" "restart System Default checked"
expect "$OUT" "LANG-PROBE data.unchanged=true" "final data unchanged"

# 7. Real Poement domain and global language untouched by all of the above.
REAL_AFTER="$(defaults read "$REAL_DOMAIN" AppleLanguages 2>/dev/null || true)"
GLOBAL_AFTER="$(defaults read -g AppleLanguages 2>/dev/null || true)"
[[ "$REAL_BEFORE" == "$REAL_AFTER" ]] || { echo "APPDOMAIN-LANGUAGE-TEST FAIL: real Poement domain changed" >&2; exit 1; }
[[ "$GLOBAL_BEFORE" == "$GLOBAL_AFTER" ]] || { echo "APPDOMAIN-LANGUAGE-TEST FAIL: global AppleLanguages changed" >&2; exit 1; }

echo "APPDOMAIN-LANGUAGE-TEST PASS randomBundle=$RANDOM_ID realMenuActions=zh-Hans/en/system appDomain=zh-Hans/en/cleared restart=true fr-zh-en=zh-Hans realDomainUntouched=true globalUntouched=true"
