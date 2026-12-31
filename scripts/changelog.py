#!/usr/bin/env python3
"""Move CHANGELOG.md's Unreleased entries into a version, or print one version's notes.

CHANGELOG.md is written by hand and is the source of the GitHub Release text, which Sparkle then shows.
"""

from __future__ import annotations

import argparse
from datetime import date
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO_URL = "https://github.com/samanyudas/miri"
VERSION_RE = re.compile(r"\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?")
UNRELEASED_LINK_RE = re.compile(r"^\[Unreleased\]: \S+/compare/v(\S+)\.\.\.HEAD$", re.MULTILINE)


def section(text: str, name: str) -> str | None:
    """Return the entries under `## [name]`, or None when the changelog has no such heading."""
    match = re.search(
        rf"^## \[{re.escape(name)}\][^\n]*\n(.*?)(?=^## |^\[[^\]\n]+\]: |\Z)",
        text,
        flags=re.MULTILINE | re.DOTALL,
    )
    return match.group(1).strip() if match else None


def release_notes(text: str, version: str) -> str:
    notes = section(text, version)
    # A prerelease ships what is pending, so its changes stay under Unreleased for the final version.
    if notes is None and "-" in version:
        notes = section(text, "Unreleased")
    if not notes:
        raise ValueError(f"CHANGELOG.md has no entries for {version}. See the release steps in docs/release.md.")
    return notes + "\n"


def cut_release(text: str, version: str, day: str) -> str:
    if not VERSION_RE.fullmatch(version):
        raise ValueError(f"Invalid version: {version}")
    if section(text, version) is not None:
        raise ValueError(f"CHANGELOG.md already has a section for {version}.")
    if not section(text, "Unreleased"):
        raise ValueError("CHANGELOG.md has no entries under Unreleased.")
    link = UNRELEASED_LINK_RE.search(text)
    if not link:
        raise ValueError("CHANGELOG.md has no [Unreleased] compare link.")
    links = (
        f"[Unreleased]: {REPO_URL}/compare/v{version}...HEAD\n"
        f"[{version}]: {REPO_URL}/compare/v{link.group(1)}...v{version}"
    )
    text = text[: link.start()] + links + text[link.end() :]
    headings = f"## [Unreleased]\n\n## [{version}] - {day}\n"
    return re.sub(r"^## \[Unreleased\][^\n]*\n", headings, text, count=1, flags=re.MULTILINE)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--file", type=Path, default=ROOT / "CHANGELOG.md")
    commands = parser.add_subparsers(dest="command", required=True)
    release = commands.add_parser("release", help="Move the Unreleased entries into a dated version")
    release.add_argument("version", help="Version without a leading v")
    release.add_argument("--date", type=date.fromisoformat, default=date.today(), help="YYYY-MM-DD (default: today)")
    notes = commands.add_parser("notes", help="Print one version's entries for its GitHub Release")
    notes.add_argument("version", help="Version without a leading v")
    args = parser.parse_args(argv)

    text = args.file.read_text(encoding="utf-8")
    try:
        if args.command == "release":
            args.file.write_text(cut_release(text, args.version, args.date.isoformat()), encoding="utf-8")
        else:
            sys.stdout.write(release_notes(text, args.version))
    except ValueError as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
