#!/usr/bin/env python3
"""Generate the bundled public-library manifest.

The public library has its own revision number, independent of the app
version.  The manifest records the exact bytes shipped by this build and the
SHA-256 of every official public library found in the repository's release
tags.  Only real file bytes are hashed; Git blob IDs are never used.

Usage:
    python3 scripts/generate-library-manifest.py \
        --library-version 2026.12.1 \
        --revision-date 2026-12-14

The script is intentionally offline.  If Git tags are unavailable (shallow
clone), pass --no-tags and provide the existing known hashes with
--keep-known-from to preserve the old-library allow-list.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
from pathlib import Path
from typing import Dict, Iterable, List, Optional


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def id_set_sha256(ids: Iterable[str]) -> str:
    ordered = sorted(ids)
    payload = ("\n".join(ordered) + "\n").encode("utf-8")
    return sha256_bytes(payload)


def load_json(path: Path):
    with path.open("r", encoding="utf-8") as fh:
        return json.load(fh)


def git_tag_file_hashes(repo: Path, relative_path: str) -> Dict[str, List[str]]:
    """Return {sha256: [tag, ...]} for the file at each release tag."""
    try:
        tags = subprocess.check_output(
            ["git", "-C", str(repo), "tag", "--list", "--sort=version:refname"],
            text=True,
            stderr=subprocess.DEVNULL,
        ).split()
    except (OSError, subprocess.CalledProcessError):
        return {}

    found: Dict[str, List[str]] = {}
    for tag in tags:
        try:
            data = subprocess.check_output(
                ["git", "-C", str(repo), "show", f"{tag}:{relative_path}"],
                stderr=subprocess.DEVNULL,
            )
        except (OSError, subprocess.CalledProcessError):
            continue
        found.setdefault(sha256_bytes(data), []).append(tag)
    return found


def normalize_known_entries(
    tag_hashes: Dict[str, List[str]],
    current_sha: str,
    current_count: int,
) -> List[dict]:
    entries = []
    for digest, tags in sorted(tag_hashes.items()):
        if digest == current_sha:
            # The current revision is the target, not an old official library.
            continue
        entries.append(
            {
                "sha256": digest,
                "entryCount": current_count,
                "versions": tags,
            }
        )
    return entries


def existing_known_entries(path: Path) -> List[dict]:
    if not path.exists():
        return []
    try:
        manifest = load_json(path)
    except (OSError, ValueError):
        return []
    raw = manifest.get("knownOfficialLibraries", [])
    return raw if isinstance(raw, list) else []


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=str(Path(__file__).resolve().parent.parent))
    parser.add_argument("--data", default="data/public-poems.json")
    parser.add_argument("--notices", default="THIRD-PARTY-NOTICES.txt")
    parser.add_argument("--output", default="data/public-library-manifest.json")
    parser.add_argument("--library-version", required=True)
    parser.add_argument("--revision-date", required=True)
    parser.add_argument("--revision-note", action="append", default=[])
    parser.add_argument("--no-tags", action="store_true")
    parser.add_argument(
        "--keep-known-from",
        default=None,
        help="Reuse knownOfficialLibraries from this manifest when tags are unavailable.",
    )
    args = parser.parse_args()

    repo = Path(args.repo).resolve()
    data_path = (repo / args.data).resolve()
    notices_path = (repo / args.notices).resolve()
    output_path = (repo / args.output).resolve()

    data = load_json(data_path)
    if not isinstance(data, list):
        print("ERROR: public library must be a JSON array", file=sys.stderr)
        return 1

    current_sha = sha256_file(data_path)
    ids = []
    for index, item in enumerate(data):
        if not isinstance(item, dict):
            print(f"ERROR: entry {index + 1} is not an object", file=sys.stderr)
            return 1
        raw_id = item.get("id")
        if not isinstance(raw_id, str) or not raw_id.strip():
            print(f"ERROR: entry {index + 1} has no id", file=sys.stderr)
            return 1
        ids.append(raw_id.strip())
    current_count = len(ids)
    current_id_hash = id_set_sha256(ids)
    notices_sha = sha256_file(notices_path)

    if args.no_tags:
        if args.keep_known_from:
            known = existing_known_entries((repo / args.keep_known_from).resolve())
        else:
            known = []
        notice_hashes: List[str] = []
    else:
        tag_hashes = git_tag_file_hashes(repo, args.data)
        known = normalize_known_entries(tag_hashes, current_sha, current_count)
        notice_hashes = sorted(
            set(git_tag_file_hashes(repo, args.notices).keys()) - {notices_sha}
        )
        if not tag_hashes:
            print(
                "WARN: no Git tags available; knownOfficialLibraries is empty.",
                file=sys.stderr,
            )
        if args.keep_known_from:
            # Merge any hashes recorded in an older manifest that are no longer
            # reachable from tags (shallow clone or pruned history).
            merged = {entry.get("sha256"): entry for entry in known if entry.get("sha256")}
            for entry in existing_known_entries((repo / args.keep_known_from).resolve()):
                digest = entry.get("sha256")
                if digest and digest != current_sha and digest not in merged:
                    merged[digest] = entry
            known = sorted(merged.values(), key=lambda item: item.get("sha256", ""))

    manifest = {
        "schemaVersion": 1,
        "libraryVersion": args.library_version,
        "revisionDate": args.revision_date,
        "revisionNotes": args.revision_note,
        "publicPoems": {
            "file": "public-poems.json",
            "sha256": current_sha,
            "entryCount": current_count,
            "idSetSha256": current_id_hash,
        },
        "notices": {
            "file": "THIRD-PARTY-NOTICES.txt",
            "sha256": notices_sha,
        },
        "knownOfficialLibraries": known,
        "knownOfficialNotices": notice_hashes,
    }

    output_path.parent.mkdir(parents=True, exist_ok=True)
    with output_path.open("w", encoding="utf-8") as fh:
        json.dump(manifest, fh, ensure_ascii=False, indent=2, sort_keys=False)
        fh.write("\n")

    print(f"Wrote {output_path}")
    print(f"  libraryVersion={args.library_version}")
    print(f"  publicPoems.sha256={current_sha}")
    print(f"  publicPoems.entryCount={current_count}")
    print(f"  publicPoems.idSetSha256={current_id_hash}")
    print(f"  knownOfficialLibraries={len(known)}")
    print(f"  knownOfficialNotices={len(notice_hashes)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
