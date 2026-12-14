#!/usr/bin/env bash
# Prove that scripts/check-library.py rejects known-bad samples while accepting
# legitimate literary variants.  Everything runs in a temporary directory.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

CHECK=(python3 "$ROOT/scripts/check-library.py" --no-manifest)
pass=0
fail=0

expect_fail() {
    local name="$1"; shift
    if "$@" >"$TMP/out" 2>"$TMP/err"; then
        echo "FAIL: $name was accepted but should be rejected" >&2
        cat "$TMP/out" "$TMP/err" >&2
        fail=$((fail + 1))
    else
        if ! grep -q "ERROR" "$TMP/err"; then
            echo "FAIL: $name failed without an explicit ERROR" >&2
            cat "$TMP/out" "$TMP/err" >&2
            fail=$((fail + 1))
        else
            echo "PASS (rejected): $name"
            pass=$((pass + 1))
        fi
    fi
}

expect_pass() {
    local name="$1"; shift
    if "$@" >"$TMP/out" 2>"$TMP/err"; then
        echo "PASS (accepted): $name"
        pass=$((pass + 1))
    else
        echo "FAIL: $name was rejected but should be accepted" >&2
        cat "$TMP/out" "$TMP/err" >&2
        fail=$((fail + 1))
    fi
}

python3 - "$ROOT/data/public-poems.json" "$TMP" <<'PY'
import json, sys
from pathlib import Path
source = Path(sys.argv[1])
out = Path(sys.argv[2])
data = json.loads(source.read_text(encoding="utf-8"))

def write(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

# 1. Invalid JSON
(out / "invalid.json").write_text("[{\"id\":\n", encoding="utf-8")

# 2. Empty required field
sample = json.loads(json.dumps(data))
sample[0]["text"] = "   "
write("empty-text.json", sample)

# 3. Duplicate id
sample = json.loads(json.dumps(data))
sample[1]["id"] = sample[0]["id"]
write("duplicate-id.json", sample)

# 4. U+FFFD corruption
sample = json.loads(json.dumps(data))
sample[0]["text"] = sample[0]["text"] + "\ufffd"
write("fffd.json", sample)

# 5. Single-Han editorial bracket
sample = json.loads(json.dumps(data))
target = next(x for x in sample if x["id"] == "cp-421c8a963c276efc7ee8")
target["text"] = "[玄]" + target["text"]
write("bracket.json", sample)

# 6. Missing one entry (manifest count/id-set mismatch is tested separately)
sample = json.loads(json.dumps(data))
sample.pop()
write("missing-entry.json", sample)

# 7. A legitimate duplicate title+author with a different id and different text
sample = json.loads(json.dumps(data))
clone = json.loads(json.dumps(sample[0]))
clone["id"] = "synthetic-duplicate-title"
clone["text"] = clone["text"] + "\n不同正文"
sample.append(clone)
write("duplicate-title.json", sample)

# 8. A foreign poem without parallelLines must remain valid
sample = json.loads(json.dumps(data))
foreign = next(x for x in sample if x.get("category") == "foreign" and x.get("parallelLines"))
foreign.pop("parallelLines", None)
write("no-parallel.json", sample)

# 9. A whole-poem parallelLines pair with embedded newlines must remain valid
sample = json.loads(json.dumps(data))
foreign = next(x for x in sample if x["id"] == "tagore-stray-birds-1")
foreign["parallelLines"] = [{
    "zh": foreign.get("translation", ""),
    "en": foreign.get("text", ""),
}]
write("embedded-newline-pair.json", sample)
PY

expect_fail "invalid JSON" "${CHECK[@]}" --data "$TMP/invalid.json"
expect_fail "empty text" "${CHECK[@]}" --data "$TMP/empty-text.json"
expect_fail "duplicate id" "${CHECK[@]}" --data "$TMP/duplicate-id.json"
expect_fail "U+FFFD" "${CHECK[@]}" --data "$TMP/fffd.json"
expect_fail "single-Han bracket" "${CHECK[@]}" --data "$TMP/bracket.json"
expect_fail "manifest count mismatch" python3 "$ROOT/scripts/verify-library-manifest.py" \
    --manifest "$ROOT/data/public-library-manifest.json" \
    --data "$TMP/missing-entry.json"
expect_pass "legitimate duplicate title (warning only)" "${CHECK[@]}" --data "$TMP/duplicate-title.json"
expect_pass "foreign poem without parallelLines" "${CHECK[@]}" --data "$TMP/no-parallel.json"
expect_pass "whole-stanza parallel pair with newline" "${CHECK[@]}" --data "$TMP/embedded-newline-pair.json"

echo
echo "Bad-sample checks: ${pass} passed, ${fail} failed"
if [[ "$fail" -ne 0 ]]; then
    exit 1
fi
