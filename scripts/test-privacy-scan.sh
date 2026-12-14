#!/usr/bin/env bash
# Proves that private/temp/backup names are ignored by git, rejected when
# force-added, rejected inside unpacked artifacts, and that normal source and
# documentation files are not false-positived.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

REPO="$TMP/repo"
mkdir -p "$REPO/data" "$REPO/scripts" "$REPO/Sources" "$REPO/docs/images"
cp "$ROOT/.gitignore" "$REPO/.gitignore"
cp "$ROOT/scripts/privacy-scan.sh" "$REPO/scripts/privacy-scan.sh"
chmod +x "$REPO/scripts/privacy-scan.sh"

cd "$REPO"
git init -q
git config user.email test@example.invalid
git config user.name test

printf 'let value = 1\n' > Sources/App.swift
printf 'not really a png\n' > docs/images/cover.png
printf '[]\n' > docs/example.json

# Runtime private files and every atomic-write form seen in the app.
printf '{"version":1}\n' > data/poem-preferences.json
printf '{"version":1,"entries":[]}\n' > data/recycle-bin.json
printf '{"version":1,"excerpts":[]}\n' > data/excerpts.json
printf '{"version":1,"excerpts":[]}\n' > data/.excerpts.json.tmp.1234
printf '{"version":1}\n' > data/.revisit-state.json.tmp.5678
printf '[]\n' > data/excerpts-20261214-000000-001.json
printf '[]\n' > data/.my-poems.json.tmp.42
printf '[]\n' > data/.public-poems.upgrade.42.uuid.tmp
mkdir -p data/backups data/public-library-backups data/recycle-bin-backups
printf '[]\n' > data/backups/my-poems-20261214-000000-001.json
printf 'x\n' > data/sample.ttf

git add .
if git ls-files | grep -E 'poem-preferences|recycle-bin\.json|excerpts|revisit-state|\.tmp|backups/|\.ttf'; then
    echo "PRIVACY-SCAN-TEST FAIL: ordinary git add tracked a private/temp/backup/font file." >&2
    exit 1
fi
./scripts/privacy-scan.sh >/dev/null
echo "ordinary add ignored private files"

git add -f data/.excerpts.json.tmp.1234
if ./scripts/privacy-scan.sh >/dev/null 2>&1; then
    echo "PRIVACY-SCAN-TEST FAIL: force-added temp file was not rejected." >&2
    exit 1
fi
git rm --cached -q -f data/.excerpts.json.tmp.1234
echo "force-added temp file rejected"

# Artifact (unpacked app) checks.
ART="$TMP/artifact/Poement.app"
mkdir -p "$ART/Contents/Resources/DefaultLibrary" "$ART/Contents/Resources/docs/images"
cp Sources/App.swift "$ART/Contents/Resources/App.swift"
cp docs/images/cover.png "$ART/Contents/Resources/docs/images/cover.png"
./scripts/privacy-scan.sh --artifact "$TMP/artifact" >/dev/null
echo "clean artifact accepted"

printf '{"version":1}\n' > "$ART/Contents/Resources/.revisit-state.json.tmp.999"
if ./scripts/privacy-scan.sh --artifact "$TMP/artifact" >/dev/null 2>&1; then
    echo "PRIVACY-SCAN-TEST FAIL: temp file inside artifact was not rejected." >&2
    exit 1
fi
rm -f "$ART/Contents/Resources/.revisit-state.json.tmp.999"
printf '[]\n' > "$ART/Contents/Resources/DefaultLibrary/excerpts-20261214-000000-001.json"
if ./scripts/privacy-scan.sh --artifact "$TMP/artifact" >/dev/null 2>&1; then
    echo "PRIVACY-SCAN-TEST FAIL: excerpt backup inside artifact was not rejected." >&2
    exit 1
fi
rm -f "$ART/Contents/Resources/DefaultLibrary/excerpts-20261214-000000-001.json"
printf 'x\n' > "$ART/Contents/Resources/sample.ttf"
if ./scripts/privacy-scan.sh --artifact "$TMP/artifact" >/dev/null 2>&1; then
    echo "PRIVACY-SCAN-TEST FAIL: font file inside artifact was not rejected." >&2
    exit 1
fi
rm -f "$ART/Contents/Resources/sample.ttf"
echo "artifact private-file checks rejected"

echo "PRIVACY-SCAN-TEST PASS"
