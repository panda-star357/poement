#!/usr/bin/env python3
"""Offline quality and integrity checks for Poement's public library.

Blocking errors:
  * invalid JSON / not an array
  * missing or empty id/title/author/text
  * duplicate ids
  * U+FFFD, U+FFFE, U+FFFF, private-use characters or control characters
  * a single Han character wrapped in square brackets (the v1.6.0 correction
    notation used by seven Tang poems)
  * inconsistent parallelLines
  * manifest hash / count / id-set mismatch
  * unexpected foreign count or translation-credit count when requested

Warnings (reported, never auto-fixed):
  * other square-bracket notes such as the translator's note in 《希望》
  * duplicate title+author groups and identical texts (literary variants are
    retained; this script never deduplicates)
  * all-caps English titles, English first words, missing sources
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Dict, Iterable, List, Tuple

SINGLE_HAN_BRACKET = re.compile(r"\[([\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff])\]")
ANY_BRACKET = re.compile(r"\[[^\]]{0,80}\]")
ALL_CAPS = re.compile(r"^[A-Z0-9][A-Z0-9 '’\-—:;,.!?&()/]*$")
ENGLISH_FIRST_WORD = re.compile(r"^[A-Za-z][A-Za-z'’\-]*")
CONTROL_ALLOWED = {"\n", "\t", "\r"}


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def id_set_sha256(ids: Iterable[str]) -> str:
    payload = ("\n".join(sorted(ids)) + "\n").encode("utf-8")
    return sha256_bytes(payload)


def nonempty_lines(text: str) -> List[str]:
    return [line.strip() for line in text.splitlines() if line.strip()]


def corrupt_scalars(value: str) -> List[str]:
    found = []
    for ch in value:
        cp = ord(ch)
        if cp in (0xFFFD, 0xFFFE, 0xFFFF):
            found.append(f"U+{cp:04X}")
        elif 0xE000 <= cp <= 0xF8FF:
            found.append(f"private-use U+{cp:04X}")
        elif cp < 0x20 and ch not in CONTROL_ALLOWED:
            found.append(f"control U+{cp:04X}")
    return found


def snippet(text: str, needle: str, radius: int = 18) -> str:
    index = text.find(needle)
    if index < 0:
        return text[:60].replace("\n", "\\n")
    start = max(0, index - radius)
    end = min(len(text), index + len(needle) + radius)
    return text[start:end].replace("\n", "\\n")


def json_report_path(value: str) -> Path:
    return Path(value).expanduser().resolve()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=str(Path(__file__).resolve().parent.parent))
    parser.add_argument("--data", default="data/public-poems.json")
    parser.add_argument("--manifest", default="data/public-library-manifest.json")
    parser.add_argument("--no-manifest", action="store_true")
    parser.add_argument("--notices", default="THIRD-PARTY-NOTICES.txt")
    parser.add_argument("--expect-total", type=int, default=None)
    parser.add_argument("--expect-foreign", type=int, default=None)
    parser.add_argument(
        "--expect-credit",
        action="append",
        default=[],
        metavar="LABEL=COUNT",
        help="Require a translationCredit label count (foreign category only).",
    )
    parser.add_argument("--report-json", default=None)
    parser.add_argument(
        "--brackets-as-warnings",
        action="store_true",
        help="Downgrade single-Han bracketed characters to warnings (not for release).",
    )
    args = parser.parse_args()

    repo = Path(args.repo).resolve()
    data_path = (repo / args.data).resolve()
    manifest_path = (repo / args.manifest).resolve()
    notices_path = (repo / args.notices).resolve()

    errors: List[str] = []
    warnings: List[str] = []
    stats: Dict[str, Any] = {}

    try:
        raw_bytes = data_path.read_bytes()
    except OSError as exc:
        print(f"ERROR: cannot read {data_path}: {exc}", file=sys.stderr)
        return 1

    try:
        data = json.loads(raw_bytes.decode("utf-8"))
    except (UnicodeDecodeError, ValueError) as exc:
        print(f"ERROR: invalid JSON in {data_path}: {exc}", file=sys.stderr)
        return 1

    if not isinstance(data, list):
        print("ERROR: public library must be a JSON array", file=sys.stderr)
        return 1

    # Manifest checks -----------------------------------------------------
    if not args.no_manifest:
        if not manifest_path.exists():
            errors.append(f"manifest not found: {manifest_path}")
        else:
            try:
                manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            except (OSError, ValueError) as exc:
                errors.append(f"cannot read manifest: {exc}")
                manifest = {}
            if manifest:
                spec = manifest.get("publicPoems", {})
                if not isinstance(spec, dict):
                    errors.append("manifest.publicPoems must be an object")
                    spec = {}
                actual_sha = sha256_bytes(raw_bytes)
                if spec.get("sha256") != actual_sha:
                    errors.append(
                        "manifest publicPoems.sha256 mismatch: "
                        f"manifest={spec.get('sha256')} actual={actual_sha}"
                    )
                if spec.get("entryCount") != len(data):
                    errors.append(
                        "manifest publicPoems.entryCount mismatch: "
                        f"manifest={spec.get('entryCount')} actual={len(data)}"
                    )
                notices_spec = manifest.get("notices", {})
                if isinstance(notices_spec, dict) and notices_path.exists():
                    actual_notices = sha256_file(notices_path)
                    if notices_spec.get("sha256") != actual_notices:
                        errors.append(
                            "manifest notices.sha256 mismatch: "
                            f"manifest={notices_spec.get('sha256')} actual={actual_notices}"
                        )
                stats["libraryVersion"] = manifest.get("libraryVersion")
                stats["manifestSHA256"] = spec.get("sha256")

    # Entry checks --------------------------------------------------------
    ids: List[str] = []
    id_to_index: Dict[str, int] = {}
    categories = Counter()
    credits = Counter()
    foreign = []
    parallel_foreign = 0
    no_parallel_foreign = 0
    all_caps_titles = []
    english_first_words = Counter()
    bracket_single = []
    bracket_other = []
    variant_reports = []
    duplicate_title_author = defaultdict(list)
    duplicate_text = defaultdict(list)
    exact_text_hash: Dict[str, str] = {}

    for index, item in enumerate(data):
        label = f"entry {index + 1}"
        if not isinstance(item, dict):
            errors.append(f"{label} is not a JSON object")
            continue

        raw_id = item.get("id")
        if not isinstance(raw_id, str) or not raw_id.strip():
            errors.append(f"{label} has no non-empty id")
            raw_id = ""
        poem_id = raw_id.strip()
        if poem_id:
            if poem_id in id_to_index:
                errors.append(
                    f"duplicate id {poem_id!r} at entries {id_to_index[poem_id] + 1} and {index + 1}"
                )
            else:
                id_to_index[poem_id] = index
            ids.append(poem_id)

        for field in ("title", "author", "text"):
            value = item.get(field)
            if not isinstance(value, str) or not value.strip():
                errors.append(f"{poem_id or label} has empty {field}")

        title = item.get("title") if isinstance(item.get("title"), str) else ""
        author = item.get("author") if isinstance(item.get("author"), str) else ""
        text = item.get("text") if isinstance(item.get("text"), str) else ""
        translation = item.get("translation") if isinstance(item.get("translation"), str) else ""
        category = item.get("category") if isinstance(item.get("category"), str) else ""
        categories[category] += 1

        # Known literary variants are reported, never merged or rewritten.
        # Restrict to Li Bai so unrelated ci titles such as He Zhu's
        # 《将进酒・梅花引》 are not misclassified as variants.
        if ("静夜思" in title and author == "李白") or ("将进酒" in title and author == "李白"):
            variant_reports.append(
                {
                    "id": poem_id,
                    "title": title,
                    "author": author,
                    "textSHA256": sha256_bytes(text.encode("utf-8")),
                    "firstLine": text.splitlines()[0] if text.splitlines() else "",
                }
            )

        for field_name, field_value in item.items():
            if not isinstance(field_value, str):
                continue
            bad = corrupt_scalars(field_value)
            if bad:
                errors.append(
                    f"{poem_id or label} field {field_name!r} contains corrupt character(s): "
                    f"{', '.join(sorted(set(bad)))}"
                )

        for match in SINGLE_HAN_BRACKET.finditer(text):
            message = (
                f"{poem_id or label} ({title}) has a single-Han bracket "
                f"{match.group(0)!r}: {snippet(text, match.group(0))}"
            )
            if args.brackets_as_warnings:
                warnings.append(message)
            else:
                errors.append(message)
            bracket_single.append(
                {
                    "id": poem_id,
                    "title": title,
                    "match": match.group(0),
                    "snippet": snippet(text, match.group(0)),
                }
            )
        for match in ANY_BRACKET.finditer(text):
            if SINGLE_HAN_BRACKET.fullmatch(match.group(0)):
                continue
            bracket_other.append(
                {
                    "id": poem_id,
                    "title": title,
                    "match": match.group(0),
                    "snippet": snippet(text, match.group(0)),
                }
            )
        if bracket_other and not args.brackets_as_warnings:
            # Other bracketed material is not an error; the report groups it.
            pass

        if category == "foreign":
            foreign.append(item)
            credit = item.get("translationCredit")
            if isinstance(credit, str) and credit.strip():
                credits[credit.strip()] += 1
            else:
                credits["<missing>"] += 1
            pairs = item.get("parallelLines")
            if isinstance(pairs, list) and pairs:
                parallel_foreign += 1
            else:
                no_parallel_foreign += 1
            first = ENGLISH_FIRST_WORD.match(title.strip())
            if first:
                english_first_words[first.group(0).lower()] += 1
            if not isinstance(item.get("source"), str) or not item["source"].strip():
                warnings.append(f"{poem_id or label} ({title}) has no source")
            if not isinstance(item.get("rights"), str) or not item["rights"].strip():
                warnings.append(f"{poem_id or label} ({title}) has no rights field")

        if len(re.findall(r"[A-Za-z]", title)) >= 2 and ALL_CAPS.fullmatch(title):
            all_caps_titles.append({"id": poem_id, "title": title, "author": author})

        pairs = item.get("parallelLines")
        if pairs is not None:
            if not isinstance(pairs, list) or not pairs:
                errors.append(f"{poem_id or label} has invalid parallelLines (must be a non-empty array)")
            else:
                zh_parts = []
                en_parts = []
                for pair_index, pair in enumerate(pairs):
                    if not isinstance(pair, dict):
                        errors.append(f"{poem_id or label} parallelLines[{pair_index}] is not an object")
                        continue
                    zh = pair.get("zh")
                    en = pair.get("en")
                    if not isinstance(zh, str) or not zh.strip():
                        errors.append(f"{poem_id or label} parallelLines[{pair_index}] has empty zh")
                    else:
                        # A single pair may intentionally contain embedded newlines
                        # (a whole stanza/whole poem aligned as one unit).  Do not
                        # force every translation into one pair per physical line.
                        zh_parts.append(zh.strip())
                    if not isinstance(en, str) or not en.strip():
                        errors.append(f"{poem_id or label} parallelLines[{pair_index}] has empty en")
                    else:
                        en_parts.append(en.strip())
                expected_zh = "\n".join(nonempty_lines(translation))
                expected_en = "\n".join(nonempty_lines(text))
                if zh_parts and "\n".join(zh_parts) != expected_zh:
                    errors.append(
                        f"{poem_id or label} parallelLines zh does not match translation content"
                    )
                if en_parts and "\n".join(en_parts) != expected_en:
                    errors.append(
                        f"{poem_id or label} parallelLines en does not match text content"
                    )

        key = (title.strip().lower(), author.strip().lower())
        if key[0] or key[1]:
            duplicate_title_author[key].append(poem_id or label)
        if text.strip():
            digest = sha256_bytes(text.strip().encode("utf-8"))
            if digest in exact_text_hash:
                duplicate_text[digest].append(poem_id or label)
            else:
                exact_text_hash[digest] = poem_id or label

    if len(set(ids)) != len(ids):
        # Already reported as duplicate ids; keep a clear summary.
        errors.append("public library contains duplicate ids")

    actual_id_hash = id_set_sha256(ids)
    stats.update(
        {
            "total": len(data),
            "uniqueIds": len(set(ids)),
            "idSetSHA256": actual_id_hash,
            "categories": dict(sorted(categories.items())),
            "foreign": len(foreign),
            "foreignWithParallelLines": parallel_foreign,
            "foreignWithoutParallelLines": no_parallel_foreign,
            "translationCredits": dict(sorted(credits.items())),
            "allCapsTitles": len(all_caps_titles),
            "englishFirstWords": dict(sorted(english_first_words.items())),
            "bracketSingleHan": len(bracket_single),
            "bracketOther": len(bracket_other),
            "variantReports": len(variant_reports),
            "duplicateTitleAuthorGroups": sum(
                1 for group in duplicate_title_author.values() if len(group) > 1
            ),
            "duplicateTextGroups": sum(1 for group in duplicate_text.values() if len(group) > 1),
        }
    )

    if args.expect_total is not None and len(data) != args.expect_total:
        errors.append(f"expected total {args.expect_total}, got {len(data)}")
    if args.expect_foreign is not None and len(foreign) != args.expect_foreign:
        errors.append(f"expected foreign count {args.expect_foreign}, got {len(foreign)}")
    for spec in args.expect_credit:
        if "=" not in spec:
            errors.append(f"invalid --expect-credit value: {spec!r}")
            continue
        label, count_text = spec.rsplit("=", 1)
        try:
            expected = int(count_text)
        except ValueError:
            errors.append(f"invalid --expect-credit count: {spec!r}")
            continue
        actual = credits.get(label, 0)
        if actual != expected:
            errors.append(
                f"translationCredit {label!r}: expected {expected}, got {actual}"
            )

    # Duplicate report (warnings only) -----------------------------------
    duplicate_groups = []
    for (title, author), group in sorted(duplicate_title_author.items()):
        if len(group) > 1:
            duplicate_groups.append(
                {"title": title, "author": author, "ids": group, "count": len(group)}
            )
    if duplicate_groups:
        warnings.append(
            f"{len(duplicate_groups)} duplicate title+author group(s); reviewed, not deduplicated"
        )
    text_groups = []
    for digest, group in duplicate_text.items():
        if len(group) > 1:
            text_groups.append({"textSHA256": digest, "ids": group, "count": len(group)})
    if text_groups:
        warnings.append(
            f"{len(text_groups)} identical-text group(s); reviewed, not deduplicated"
        )

    for entry in bracket_other:
        warnings.append(
            f"{entry['id']} ({entry['title']}) contains bracketed note {entry['match']!r}; "
            "kept as an editorial note"
        )

    if all_caps_titles:
        warnings.append(
            f"{len(all_caps_titles)} all-caps English title(s); reported only, not rewritten"
        )

    # Output --------------------------------------------------------------
    report = {
        "ok": not errors,
        "errors": errors,
        "warnings": warnings,
        "stats": stats,
        "bracketSingleHan": bracket_single,
        "bracketOther": bracket_other,
        "variantReports": variant_reports,
        "duplicateTitleAuthorGroups": duplicate_groups,
        "duplicateTextGroups": text_groups,
        "allCapsTitles": all_caps_titles,
    }

    if args.report_json:
        report_path = json_report_path(args.report_json)
        report_path.parent.mkdir(parents=True, exist_ok=True)
        report_path.write_text(
            json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        print(f"Report written: {report_path}")

    print("Library quality summary")
    print(f"  total={stats['total']} uniqueIds={stats['uniqueIds']}")
    print(f"  categories={stats['categories']}")
    print(f"  foreign={stats['foreign']} parallel={parallel_foreign} noParallel={no_parallel_foreign}")
    print(f"  translationCredits={stats['translationCredits']}")
    print(f"  allCapsTitles={len(all_caps_titles)} duplicateTextGroups={len(text_groups)}")
    print(f"  bracketSingleHan={len(bracket_single)} bracketOther={len(bracket_other)}")
    print(f"  variantReports={len(variant_reports)} (reported only, never merged)")
    for variant in variant_reports:
        print(f"    VARIANT: {variant['id']} | {variant['title']} | {variant['author']} | {variant['firstLine']}")

    if warnings:
        print(f"\nWARNINGS ({len(warnings)}):")
        for warning in warnings:
            print(f"  WARN: {warning}")
    if errors:
        print(f"\nERRORS ({len(errors)}):", file=sys.stderr)
        for error in errors:
            print(f"  ERROR: {error}", file=sys.stderr)
        print("\nLibrary quality check FAILED.", file=sys.stderr)
        return 1

    print("\nLibrary quality check PASS.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
