#!/usr/bin/env python3
"""Print the release notes for one version from CHANGELOG.md.

    scripts/release_notes.py 4.0        # notes for 4.0
    scripts/release_notes.py            # the newest release in the file

Exits with an error if the version has no entry, so a release can't ship without notes.
"""
import pathlib
import sys

text = (pathlib.Path(__file__).resolve().parent.parent / "CHANGELOG.md").read_text(encoding="utf-8")
releases, version, items = [], None, []
for raw in text.splitlines():
    line = raw.strip()
    if line.startswith("## "):
        if version:
            releases.append((version, items))
        version, items = line[3:].strip(), []
    elif version and line[:2] in ("- ", "* "):
        items.append(line[2:].strip())
if version:
    releases.append((version, items))

wanted = sys.argv[1] if len(sys.argv) > 1 else (releases[0][0] if releases else None)
for v, its in releases:
    if v == wanted:
        print(f"## What's new in {v}\n")
        print("\n".join(f"- {i}" for i in its))
        sys.exit(0)
sys.exit(f"No changelog entry for {wanted}")
