#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

failed=0

# 1. Explicit copyright notices must use the project identity.
if git grep -n -E '©[[:space:]]*[0-9]{4}|Copyright \(c\) [0-9]{4}' -- \
    Sources Resources README.md README.en.md docs/INSTALL.md LICENSE 2>/dev/null \
    | grep -v 'Poement Contributors'; then
    echo "ERROR: copyright line without 'Poement Contributors'." >&2
    failed=1
fi

# 2. No local home-directory paths in tracked sources, scripts, or docs.
if git grep -n -E '/Users/[^/]+/' -- \
    Sources Resources docs scripts build.sh .github README.md README.en.md \
    ':!scripts/privacy-scan.sh' 2>/dev/null; then
    echo "ERROR: local absolute home path found." >&2
    failed=1
fi

# 3. Private runtime files, backups, or imported fonts must never be tracked.
if git ls-files | grep -iE '(^|/)(my-poems\.json|my-poems-.*\.json|settings\.json|favorites\.json|reading-state\.json|last-import\.json)$|(^|/)backups/|\.(ttf|otf|ttc|otc)$'; then
    echo "ERROR: private runtime file, backup, or font file is tracked." >&2
    failed=1
fi

# 4. Personal mail domains are not used in tracked source or docs.
if git grep -n -E '[A-Za-z0-9._%+-]+@(gmail|outlook|qq|163|126)\.com' -- \
    Sources Resources docs scripts README.md README.en.md .github 2>/dev/null; then
    echo "ERROR: personal email address found." >&2
    failed=1
fi

if [[ "$failed" -ne 0 ]]; then
    echo "Privacy scan FAILED." >&2
    exit 1
fi

echo "Privacy scan PASS."
