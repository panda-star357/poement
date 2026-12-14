#!/usr/bin/env bash
# Privacy gate for tracked sources and packaged artifacts.
#
# Usage:
#   ./scripts/privacy-scan.sh
#   ./scripts/privacy-scan.sh --artifact <app-or-unpacked-root> [--artifact ...]
#
# The default mode scans tracked files in the repository.  --artifact scans an
# already-unpacked .app / PKG payload / DMG mount so the same patterns protect
# ZIP, PKG and DMG output.  It never reads poem or excerpt contents.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

failed=0
artifact_file="$(mktemp)"
trap 'rm -f "$artifact_file"' EXIT

while [[ $# -gt 0 ]]; do
    case "$1" in
        --artifact)
            if [[ $# -lt 2 ]]; then
                echo "ERROR: --artifact requires a path." >&2
                exit 2
            fi
            printf '%s\n' "$2" >> "$artifact_file"
            shift 2
            ;;
        -h|--help)
            sed -n '2,12p' "$0"
            exit 0
            ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

private_name_re='(^|/)(my-poems\.json|my-poems-[^/]*\.json|settings\.json|favorites\.json|reading-state\.json|last-import\.json|excerpts\.json|excerpts-[^/]*\.json|revisit-state\.json|poem-preferences\.json|recycle-bin\.json|recycle-bin-[^/]*\.json|public-library-state\.json|public-library-upgrade\.json)$'
temp_name_re='(^|/)\.(my-poems|my-poems-[^/]*|settings|favorites|reading-state|last-import|excerpts|revisit-state|poem-preferences|recycle-bin|public-poems|public-library-state|public-library-upgrade)\.json\.tmp(\.[^/]*)?$|(^|/)\.(public-poems\.upgrade|public-poems\.rollback)\.[^/]*\.tmp$|(^|/)\.(my-poems|settings|favorites|reading-state|last-import|excerpts|revisit-state|poem-preferences|recycle-bin)\.[^/]*\.tmp$'
backup_dir_re='(^|/)(backups|public-library-backups|recycle-bin-backups|management-backups)(/|$)'
font_re='(^|/)[^/]+\.(ttf|otf|ttc|otc)$'

# 1. Explicit copyright notices must use the project identity.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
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

    # 3. Private runtime files, temp files, backups, or imported fonts must
    # never be tracked.  This catches both ordinary `git add` and `git add -f`.
    if git ls-files | grep -E "$private_name_re|$temp_name_re|$backup_dir_re|$font_re"; then
        echo "ERROR: private runtime file, temp file, backup, or font file is tracked." >&2
        failed=1
    fi

    # 4. Personal mail domains are not used in tracked source or docs.
    if git grep -n -E '[A-Za-z0-9._%+-]+@(gmail|outlook|qq|163|126)\.com' -- \
        Sources Resources docs scripts README.md README.en.md .github 2>/dev/null; then
        echo "ERROR: personal email address found." >&2
        failed=1
    fi
else
    if [[ ! -s "$artifact_file" ]]; then
        echo "ERROR: not inside a Git work tree and no --artifact path was given." >&2
        exit 2
    fi
fi

# 5. Packaged payloads must not contain private/temp/backup/font files.
while IFS= read -r root; do
    [[ -z "$root" ]] && continue
    if [[ ! -e "$root" ]]; then
        echo "ERROR: artifact path does not exist: $root" >&2
        failed=1
        continue
    fi
    while IFS= read -r -d '' path; do
        rel="${path#"$root"}"
        rel="${rel#/}"
        if [[ "$rel" =~ $private_name_re || "$rel" =~ $temp_name_re || "$rel" =~ $backup_dir_re || "$rel" =~ $font_re ]]; then
            echo "ERROR: private/temp/backup/font file found in artifact: $path" >&2
            failed=1
        fi
    done < <(find "$root" -print0)
done < "$artifact_file"

if [[ "$failed" -ne 0 ]]; then
    echo "Privacy scan FAILED." >&2
    exit 1
fi

echo "Privacy scan PASS."
