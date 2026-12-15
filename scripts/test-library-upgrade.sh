#!/usr/bin/env bash
# Run the public-library migration matrix against the built app.
#
# Everything is isolated under a temporary HOME and test root.  The real
# ~/Library/Application Support/PianKeShi directory is never read or written.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${POEMENT_APP:-$ROOT/build-test/Poement-Test.app/Contents/MacOS/Poement}"
OLD_PUBLIC="${POEMENT_OLD_PUBLIC:-}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/home" "$TMP/guard-state" "$TMP/guard-legacy"

if [[ ! -x "$APP" ]]; then
    echo "ERROR: app binary not found: $APP" >&2
    echo "Run ./build.sh --test first, or set POEMENT_APP." >&2
    exit 1
fi

if [[ -z "$OLD_PUBLIC" ]]; then
    OLD_PUBLIC="$TMP/public-poems-v1.6.0.json"
    if ! git -C "$ROOT" show v1.6.0:data/public-poems.json >"$OLD_PUBLIC" 2>/dev/null; then
        echo "ERROR: cannot read v1.6.0:data/public-poems.json from Git." >&2
        echo "A shallow clone may be missing the tag; pass POEMENT_OLD_PUBLIC=<file>." >&2
        exit 1
    fi
fi

EXPECTED_OLD_SHA="1a4b88c34dded01c3097af99f30c3992a7533299262ac4b17804b99e402d8915"
ACTUAL_OLD_SHA="$(shasum -a 256 "$OLD_PUBLIC" | awk '{print $1}')"
if [[ "$ACTUAL_OLD_SHA" != "$EXPECTED_OLD_SHA" ]]; then
    echo "ERROR: old public library SHA-256 is $ACTUAL_OLD_SHA" >&2
    echo "Expected the real v1.6.0 bytes: $EXPECTED_OLD_SHA" >&2
    exit 1
fi

pass=0
fail=0

run_scenario() {
    local scenario="$1"
    shift || true
    echo
    echo "===== $scenario ====="
    if HOME="$TMP/home" "$APP" \
        --library-upgrade-test "$scenario" \
        --test-root "$TMP" \
        --old-public "$OLD_PUBLIC" \
        --app-support-dir "$TMP/guard-state" \
        --legacy-library-dir "$TMP/guard-legacy" \
        "$@"; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
    fi
}

run_scenario fresh
run_scenario same
run_scenario official-old

echo
echo "===== restore drill: copy the official-old backup over public-poems.json ====="
restore_state="$TMP/official-old/state"
restore_backup="$(find "$restore_state/public-library-backups" -type f -name 'public-poems-*.json' | sort | tail -1)"
if [[ -z "$restore_backup" ]]; then
    echo "ERROR: no backup found for restore drill" >&2
    fail=$((fail + 1))
else
    cp "$restore_backup" "$restore_state/public-poems.json"
    restored_sha="$(shasum -a 256 "$restore_state/public-poems.json" | awk '{print $1}')"
    if [[ "$restored_sha" != "$EXPECTED_OLD_SHA" ]]; then
        echo "ERROR: restored backup hash is $restored_sha, expected $EXPECTED_OLD_SHA" >&2
        fail=$((fail + 1))
    else
        echo "Restored v1.6.0 bytes from backup: $restore_backup"
        run_scenario restore-check
    fi
fi

run_scenario user-modified
run_scenario force-replace
run_scenario corrupt
run_scenario legacy
run_scenario newer
run_scenario fail-backup
run_scenario fail-write
run_scenario fail-verify
run_scenario fail-rollback
run_scenario resume-after-rollback
run_scenario interrupt
run_scenario resume
run_scenario resume-again
run_scenario resume-nochange
run_scenario concurrent-before
run_scenario concurrent-after
run_scenario concurrent-restart
mkdir -p "$TMP/custom-dir"
run_scenario custom --custom-library-dir "$TMP/custom-dir"
run_scenario symlink
run_scenario backup-ops
run_scenario prune-old-new
run_scenario prune-old-new-fail-verify
run_scenario prune-cleanup-fail
run_scenario force-recover-commit
run_scenario force-recover-precommit
run_scenario force-recover-unknown
run_scenario force-recover-corrupt
run_scenario force-recover-mismatch
run_scenario force-concurrent-before
run_scenario protected-old-backup

echo
echo "Library upgrade matrix: ${pass} passed, ${fail} failed"
if [[ "$fail" -ne 0 ]]; then
    exit 1
fi
