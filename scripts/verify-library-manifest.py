#!/usr/bin/env python3
"""Verify that data/public-library-manifest.json matches the shipped files.

This check is offline and deterministic.  It is run by build.sh and CI before
the library is copied into the app bundle.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

HEX_LENGTH = 64


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def id_set_sha256(ids) -> str:
    payload = ("\n".join(sorted(ids)) + "\n").encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def fail(message: str) -> int:
    print(f"ERROR: {message}", file=sys.stderr)
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=str(Path(__file__).resolve().parent.parent))
    parser.add_argument("--manifest", default="data/public-library-manifest.json")
    parser.add_argument("--data", default="data/public-poems.json")
    parser.add_argument("--notices", default="THIRD-PARTY-NOTICES.txt")
    args = parser.parse_args()

    repo = Path(args.repo).resolve()
    manifest_path = (repo / args.manifest).resolve()
    data_path = (repo / args.data).resolve()
    notices_path = (repo / args.notices).resolve()

    if not manifest_path.exists():
        return fail(f"manifest not found: {manifest_path}")
    if not data_path.exists():
        return fail(f"public library not found: {data_path}")

    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        return fail(f"cannot read manifest: {exc}")

    if manifest.get("schemaVersion") != 1:
        return fail(f"unsupported manifest schemaVersion: {manifest.get('schemaVersion')!r}")
    if not isinstance(manifest.get("libraryVersion"), str) or not manifest["libraryVersion"].strip():
        return fail("libraryVersion must be a non-empty string")

    spec = manifest.get("publicPoems")
    if not isinstance(spec, dict):
        return fail("publicPoems must be an object")
    if spec.get("file") != "public-poems.json":
        return fail("publicPoems.file must be public-poems.json")

    actual_sha = sha256_file(data_path)
    if spec.get("sha256") != actual_sha:
        return fail(
            "publicPoems.sha256 mismatch: "
            f"manifest={spec.get('sha256')} actual={actual_sha}"
        )

    try:
        data = json.loads(data_path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        return fail(f"public library is not valid JSON: {exc}")
    if not isinstance(data, list):
        return fail("public library must be a JSON array")

    ids = []
    for index, item in enumerate(data):
        if not isinstance(item, dict):
            return fail(f"entry {index + 1} is not an object")
        raw_id = item.get("id")
        if not isinstance(raw_id, str) or not raw_id.strip():
            return fail(f"entry {index + 1} has no id")
        ids.append(raw_id.strip())
    if len(set(ids)) != len(ids):
        return fail("public library contains duplicate ids")

    if spec.get("entryCount") != len(data):
        return fail(
            "publicPoems.entryCount mismatch: "
            f"manifest={spec.get('entryCount')} actual={len(data)}"
        )
    actual_id_hash = id_set_sha256(ids)
    if spec.get("idSetSha256") != actual_id_hash:
        return fail(
            "publicPoems.idSetSha256 mismatch: "
            f"manifest={spec.get('idSetSha256')} actual={actual_id_hash}"
        )

    notices_spec = manifest.get("notices")
    if not isinstance(notices_spec, dict):
        return fail("notices must be an object")
    if notices_spec.get("file") != "THIRD-PARTY-NOTICES.txt":
        return fail("notices.file must be THIRD-PARTY-NOTICES.txt")
    if not notices_path.exists():
        return fail(f"notices file not found: {notices_path}")
    actual_notices_sha = sha256_file(notices_path)
    if notices_spec.get("sha256") != actual_notices_sha:
        return fail(
            "notices.sha256 mismatch: "
            f"manifest={notices_spec.get('sha256')} actual={actual_notices_sha}"
        )

    known = manifest.get("knownOfficialLibraries", [])
    if not isinstance(known, list):
        return fail("knownOfficialLibraries must be an array")
    for entry in known:
        digest = entry.get("sha256") if isinstance(entry, dict) else None
        if not isinstance(digest, str) or len(digest) != HEX_LENGTH:
            return fail(f"invalid knownOfficialLibraries entry: {entry!r}")
        if digest == actual_sha:
            return fail("current library hash must not be listed as an older official library")
        if not isinstance(entry.get("versions"), list) or not entry["versions"]:
            return fail(f"known official library {digest} has no versions")

    print("Library manifest PASS.")
    print(f"  libraryVersion={manifest['libraryVersion']}")
    print(f"  sha256={actual_sha}")
    print(f"  entryCount={len(data)}")
    print(f"  idSetSha256={actual_id_hash}")
    print(f"  knownOfficialLibraries={len(known)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
