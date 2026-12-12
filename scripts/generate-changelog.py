#!/usr/bin/env python3
"""Generate CHANGELOG.md from published GitHub Releases.

Each changelog entry renders in a consistent two-line format:
- **Added: ...** (or **Fixed: ...** / **Improved: ...** / **Changed: ...**)
  One concise sentence explaining what changed.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from typing import Any

DEFAULT_REPO = "samanyudas/miri"

HTML_COMMENT_RE = re.compile(r"<!--.*?-->", re.DOTALL)
SEMVER_RE = re.compile(
    r"^v?(?P<major>\d+)\.(?P<minor>\d+)\.(?P<patch>\d+)(?:-(?P<pre>[0-9A-Za-z.-]+))?$"
)
PR_BULLET_RE = re.compile(
    r"^(?P<title>.+?)\s+by\s+@[A-Za-z0-9_-]+\s+in\s+(?P<url>https://github\.com/[^/\s]+/[^/\s]+/pull/(?P<number>\d+))\s*$"
)
CONVENTIONAL_RE = re.compile(
    r"^(?P<type>[a-zA-Z]+)(?:\((?P<scope>[^)]+)\))?(?P<breaking>!)?:\s*(?P<subject>.+)$"
)
BOLD_ONLY_RE = re.compile(
    r"^\*\*(?P<headline>[^*]+)\*\*(?:\s*\(\[#(?P<num>\d+)\]\((?P<url>https://[^)\s]+)\)\))?\s*$"
)
BOLD_COLON_RE = re.compile(r"^\*\*(?P<label>[^*]+?)(?::\*\*|\*\*(?::|\s+-))\s*(?P<detail>.+)$")
BOLD_LEAD_RE = re.compile(r"^\*\*(?P<label>[^*]+?)\*\*\s+(?P<rest>.+)$")
STANDALONE_BOLD_RE = re.compile(r"^\*\*([^*]+)\*\*\s*$")
MD_LINK_RE = re.compile(r"\[([^\]]+)\]\((https?://[^)\s]+)\)")

SECTION_ORDER = ("Added", "Fixed", "Improved", "Changed")

TYPE_MAP: dict[str, tuple[str, str]] = {
    "feat": ("Added", "Added"),
    "feature": ("Added", "Added"),
    "add": ("Added", "Added"),
    "fix": ("Fixed", "Fixed"),
    "bug": ("Fixed", "Fixed"),
    "perf": ("Improved", "Improved"),
    "refactor": ("Changed", "Changed"),
    "chore": ("Changed", "Changed"),
    "docs": ("Changed", "Changed"),
    "build": ("Changed", "Changed"),
    "ci": ("Changed", "Changed"),
    "test": ("Changed", "Changed"),
}

HEADING_SECTION_MAP: dict[str, tuple[str, str]] = {
    "what's new": ("Added", "Added"),
    "added": ("Added", "Added"),
    "features": ("Added", "Added"),
    "highlights": ("Added", "Added"),
    "bug fixes": ("Fixed", "Fixed"),
    "fixed": ("Fixed", "Fixed"),
    "fixes": ("Fixed", "Fixed"),
    "improved": ("Improved", "Improved"),
    "improvements": ("Improved", "Improved"),
    "performance": ("Improved", "Improved"),
    "changed": ("Changed", "Changed"),
    "changes": ("Changed", "Changed"),
    "other changes": ("Changed", "Changed"),
}

IGNORED_SECTIONS = {"install", "installation", "downloads", "checksums"}

KNOWN_VERBS = ("added", "fixed", "improved", "changed", "removed")


@dataclass(frozen=True)
class ChangelogEntry:
    section: str
    headline: str
    detail: str
    pr_number: int | None = None
    pr_url: str | None = None


def sanitize_text(text: str) -> str:
    """Remove banned em dashes and collapse internal newlines/whitespace."""
    cleaned = text.replace("\u2014", " - ")
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    return cleaned


def capitalize_first(text: str) -> str:
    if not text:
        return text
    first_word = text.split()[0]
    if any(ch.isupper() for ch in first_word[1:]):
        return text
    return text[0].upper() + text[1:]


def ensure_sentence(text: str) -> str:
    cleaned = sanitize_text(text)
    if not cleaned:
        return ""
    if cleaned[-1] not in ".!?":
        cleaned += "."
    return cleaned


def first_sentence(text: str, *, max_chars: int = 360) -> str:
    """Extract the first complete sentence from a paragraph without splitting on version dots."""
    cleaned = sanitize_text(text)
    if not cleaned:
        return ""
    # Split on sentence-ending punctuation followed by whitespace and an uppercase/quote/backtick start,
    # avoiding decimal version numbers like 27.3 or filenames like Miri.app.
    match = re.search(r"(?<![A-Z0-9])([.!?])(?=\s+(?:[A-Z\"'`(]|$))", cleaned)
    sentence = cleaned[: match.end(1)].strip() if match else cleaned
    if len(sentence) > max_chars:
        cutoff = sentence.rfind(" ", 0, max_chars - 3)
        if cutoff < max_chars // 2:
            cutoff = max_chars - 3
        sentence = sentence[:cutoff].rstrip(" ,;:-") + "..."
    return ensure_sentence(sentence)


def extract_pr_detail(body: str | None, *, scope: str | None = None, pr_number: int | None = None) -> str:
    """Extract a single readable sentence describing a PR from its body."""
    if body:
        normalized = HTML_COMMENT_RE.sub("", body.replace("\r\n", "\n"))
        # 1. Prefer the dedicated `## Release` one-sentence summary from the PR template.
        release_match = re.search(
            r"^#{2,3}\s+Release\s*$\n(?P<content>.*?)(?=^#{1,3}\s+|\Z)",
            normalized,
            flags=re.MULTILINE | re.DOTALL,
        )
        if release_match:
            release_lines = [
                line.strip()
                for line in release_match.group("content").splitlines()
                if line.strip() and not line.strip().startswith(">")
            ]
            release_text = sanitize_text(" ".join(release_lines))
            if release_text and release_text.lower().rstrip(".") not in {"none", "n/a", "internal"}:
                return first_sentence(release_text)
            normalized = normalized[: release_match.start()] + normalized[release_match.end() :]

        # 2. Fall back to the opening summary paragraph (skipping quote callouts, headings, lists, and code).
        paragraph: list[str] = []
        in_fence = False
        for raw_line in normalized.splitlines():
            line = raw_line.strip()
            if line.startswith(("```", "~~~")):
                in_fence = not in_fence
                continue
            if in_fence:
                continue
            if not line:
                if paragraph:
                    break
                continue
            if line.startswith((">", "#", "-", "*", "|")) or re.match(r"^\d+\.\s", line):
                if paragraph:
                    break
                continue
            if line.startswith(("Model:", "Reviewed with ", "Created with ", "Refs #", "Part of #")):
                continue
            if line.lower().rstrip(".") in {"none", "n/a", "internal", "no visible change"}:
                continue
            paragraph.append(line)

        if paragraph:
            # Strip inline markdown links to keep the one-line detail concise and self-contained.
            plain = MD_LINK_RE.sub(r"\1", " ".join(paragraph))
            extracted = first_sentence(plain)
            if extracted:
                return extracted

    if scope:
        return ensure_sentence(f"Updated {scope} behavior in this release")
    if pr_number is not None:
        return ensure_sentence(f"Included in pull request #{pr_number}")
    return "Included in this release."


def strip_markdown_bold(text: str) -> str:
    return re.sub(r"\*\*([^*]+)\*\*", r"\1", text)


def derive_narrative_headline(bullet: str, verb: str) -> str:
    """Derive a concise bold headline from a plain narrative bullet sentence."""
    clean_plain = sanitize_text(strip_markdown_bold(bullet))
    lead_match = BOLD_LEAD_RE.match(bullet.strip())
    if lead_match:
        label = sanitize_text(lead_match.group("label")).rstrip(":.")
        if label:
            return format_headline(verb, label)

    # Otherwise take the concise leading subject phrase before qualifiers.
    candidate = clean_plain
    for sep in (" (", " with ", " to ", " for ", " so ", " across ", ", "):
        idx = candidate.find(sep)
        if 10 <= idx <= 64:
            candidate = candidate[:idx]
            break
    if len(candidate) > 64:
        cut = candidate.rfind(" ", 0, 64)
        candidate = candidate[: cut if cut > 20 else 64]
    candidate = candidate.rstrip(" ,;:-.")
    return format_headline(verb, candidate)


def format_headline(verb: str, subject: str) -> str:
    cleaned = sanitize_text(subject).rstrip(".")
    lowered = cleaned.lower()
    for prefix in KNOWN_VERBS:
        if lowered.startswith(f"{prefix}:") or lowered.startswith(f"{prefix} "):
            return capitalize_first(cleaned)
    return f"{verb}: {capitalize_first(cleaned)}"


def parse_semver_key(tag_name: str, published_at: str) -> tuple[int, int, int, int, str, str]:
    match = SEMVER_RE.match(tag_name.strip())
    if not match:
        return (0, 0, 0, 0, "", published_at)
    pre = match.group("pre") or ""
    # Final releases sort above prereleases of the same version number.
    is_final = 1 if not pre else 0
    return (
        int(match.group("major")),
        int(match.group("minor")),
        int(match.group("patch")),
        is_final,
        pre,
        published_at,
    )


def parse_release_body(
    body: str,
    *,
    pr_details: dict[int, dict[str, Any]] | None = None,
) -> tuple[str | None, list[ChangelogEntry]]:
    """Parse a GitHub Release markdown body into an optional intro line and structured entries."""
    cleaned = HTML_COMMENT_RE.sub("", (body or "").replace("\r\n", "\n")).strip()
    if not cleaned:
        return None, []

    lines = cleaned.splitlines()
    intro: str | None = None
    entries: list[ChangelogEntry] = []
    current_section = "Changed"
    current_verb = "Changed"
    ignored_section = False
    seen_heading_or_bullet = False

    idx = 0
    while idx < len(lines):
        raw_line = lines[idx]
        line = raw_line.strip()
        idx += 1

        if not line:
            continue
        if line.startswith("**Full Changelog**:"):
            continue

        if line.startswith(("# ", "## ", "### ", "#### ")):
            seen_heading_or_bullet = True
            heading = re.sub(r"^#{1,4}\s+", "", line).strip()
            heading_lower = heading.lower()
            if heading_lower in IGNORED_SECTIONS:
                ignored_section = True
                continue
            ignored_section = False
            if heading_lower == "what's changed":
                current_section, current_verb = "Changed", "Changed"
                continue
            mapped = HEADING_SECTION_MAP.get(heading_lower)
            if mapped:
                current_section, current_verb = mapped
            else:
                current_section, current_verb = "Changed", "Changed"
            continue

        if ignored_section:
            continue

        bold_group = STANDALONE_BOLD_RE.match(line)
        if bold_group:
            seen_heading_or_bullet = True
            continue

        if line.startswith(("- ", "* ")):
            seen_heading_or_bullet = True
            item_text = line[2:].strip()

            # Check for explicit indented continuation detail line directly below the bullet.
            continuation_lines: list[str] = []
            while idx < len(lines):
                next_raw = lines[idx]
                next_stripped = next_raw.strip()
                if not next_stripped:
                    break
                if next_raw.startswith(("  ", "\t")) and not next_stripped.startswith(("- ", "* ")):
                    continuation_lines.append(next_stripped)
                    idx += 1
                else:
                    break

            # 1. Explicit two-line format: `- **Headline**` + indented detail line.
            bold_only = BOLD_ONLY_RE.match(item_text)
            if bold_only and continuation_lines:
                headline = sanitize_text(bold_only.group("headline"))
                pr_num = int(bold_only.group("num")) if bold_only.group("num") else None
                pr_url = bold_only.group("url")
                detail = ensure_sentence(" ".join(continuation_lines))
                section = infer_section_from_headline(headline, default=current_section)
                entries.append(
                    ChangelogEntry(
                        section=section,
                        headline=headline,
                        detail=detail,
                        pr_number=pr_num,
                        pr_url=pr_url,
                    )
                )
                continue

            # 2. GitHub auto-generated PR bullet: `* feat(scope): subject by @user in https://.../pull/N`.
            pr_match = PR_BULLET_RE.match(item_text)
            if pr_match:
                raw_title = pr_match.group("title").strip()
                pr_num = int(pr_match.group("number"))
                pr_url = pr_match.group("url")
                conv = CONVENTIONAL_RE.match(raw_title)
                scope: str | None = None
                if conv:
                    commit_type = conv.group("type").lower()
                    scope = conv.group("scope")
                    subject = conv.group("subject").strip()
                    section, verb = TYPE_MAP.get(commit_type, ("Changed", "Changed"))
                else:
                    subject = raw_title
                    section, verb = current_section, current_verb

                headline = format_headline(verb, subject)
                if continuation_lines:
                    detail = ensure_sentence(" ".join(continuation_lines))
                else:
                    pr_info = (pr_details or {}).get(pr_num, {})
                    detail = extract_pr_detail(pr_info.get("body"), scope=scope, pr_number=pr_num)
                entries.append(
                    ChangelogEntry(
                        section=section,
                        headline=headline,
                        detail=detail,
                        pr_number=pr_num,
                        pr_url=pr_url,
                    )
                )
                continue

            # 3. Inline bold-colon bullet: `- **Label:** Detail.`
            bold_colon = BOLD_COLON_RE.match(item_text)
            if bold_colon:
                label = sanitize_text(bold_colon.group("label")).rstrip(":")
                detail_text = bold_colon.group("detail")
                if continuation_lines:
                    detail_text = f"{detail_text} {' '.join(continuation_lines)}"
                headline = format_headline(current_verb, label)
                section = infer_section_from_headline(headline, default=current_section)
                entries.append(
                    ChangelogEntry(
                        section=section,
                        headline=headline,
                        detail=ensure_sentence(detail_text),
                    )
                )
                continue

            # 4. Plain narrative bullet: derive concise bold headline and keep full sentence as detail.
            headline = derive_narrative_headline(item_text, current_verb)
            detail_source = item_text
            if continuation_lines:
                detail_source = f"{detail_source} {' '.join(continuation_lines)}"
            detail = ensure_sentence(strip_markdown_bold(detail_source))
            entries.append(
                ChangelogEntry(
                    section=current_section,
                    headline=headline,
                    detail=detail,
                )
            )
            continue

        if not seen_heading_or_bullet and intro is None:
            intro = ensure_sentence(line)

    return intro, entries


def infer_section_from_headline(headline: str, *, default: str) -> str:
    lowered = headline.lower()
    if lowered.startswith(("added:", "added ")):
        return "Added"
    if lowered.startswith(("fixed:", "fixed ")):
        return "Fixed"
    if lowered.startswith(("improved:", "improved ")):
        return "Improved"
    if lowered.startswith(("changed:", "changed ", "removed:", "removed ")):
        return "Changed"
    return default


def filter_releases(
    releases: list[dict[str, Any]],
    *,
    include_prereleases: bool = False,
) -> list[dict[str, Any]]:
    filtered = [
        rel
        for rel in releases
        if not rel.get("draft", False)
        and (include_prereleases or not rel.get("prerelease", False))
        and rel.get("tag_name")
    ]
    filtered.sort(
        key=lambda rel: parse_semver_key(rel.get("tag_name", ""), rel.get("published_at") or ""),
        reverse=True,
    )
    return filtered


def collect_pr_numbers(
    releases: list[dict[str, Any]],
    *,
    include_prereleases: bool = False,
) -> list[int]:
    numbers: set[int] = set()
    for release in filter_releases(releases, include_prereleases=include_prereleases):
        body = (release.get("body") or "").replace("\r\n", "\n")
        for line in body.splitlines():
            stripped = line.strip()
            if stripped.startswith(("- ", "* ")):
                match = PR_BULLET_RE.match(stripped[2:].strip())
                if match:
                    numbers.add(int(match.group("number")))
    return sorted(numbers)


def fetch_releases_from_github(repo: str) -> list[dict[str, Any]]:
    raw = subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases"],
        text=True,
        timeout=60,
    )
    pages = json.loads(raw)
    releases: list[dict[str, Any]] = []
    for page in pages:
        if isinstance(page, list):
            releases.extend(page)
    return releases


def fetch_pr_details_from_github(repo: str, pr_numbers: list[int]) -> dict[int, dict[str, Any]]:
    details: dict[int, dict[str, Any]] = {}
    for number in pr_numbers:
        try:
            raw = subprocess.check_output(
                ["gh", "api", f"repos/{repo}/pulls/{number}"],
                text=True,
                stderr=subprocess.PIPE,
                timeout=30,
            )
            data = json.loads(raw)
            details[number] = {"title": data.get("title", ""), "body": data.get("body", "")}
        except (subprocess.SubprocessError, json.JSONDecodeError) as exc:
            print(f"Warning: could not fetch PR #{number}: {exc}", file=sys.stderr)
    return details


def render_changelog(
    releases: list[dict[str, Any]],
    *,
    repo: str = DEFAULT_REPO,
    include_prereleases: bool = False,
    pr_details: dict[int, dict[str, Any]] | None = None,
) -> str:
    filtered = filter_releases(releases, include_prereleases=include_prereleases)

    lines: list[str] = [
        "# Changelog",
        "",
        "<!-- Generated from published GitHub Releases by scripts/generate-changelog.py. Do not edit by hand. -->",
        "",
        "All notable changes to Miri are generated here from published GitHub Releases.",
    ]

    if not filtered:
        lines.extend(["", "No published releases yet."])
        return "\n".join(lines) + "\n"

    for release in filtered:
        tag = str(release["tag_name"]).strip()
        published_at = str(release.get("published_at") or release.get("created_at") or "")
        date_str = published_at[:10] if len(published_at) >= 10 else "Unreleased"
        release_url = str(release.get("html_url") or f"https://github.com/{repo}/releases/tag/{tag}")

        lines.extend(["", f"## [{tag}]({release_url}) - {date_str}"])

        intro, entries = parse_release_body(release.get("body") or "", pr_details=pr_details)
        if intro:
            lines.extend(["", intro])

        if not entries:
            lines.extend(
                [
                    "",
                    "### Changed",
                    "",
                    "- **Changed: Maintenance release**",
                    "  Bug fixes and improvements.",
                ]
            )
            continue

        grouped: dict[str, list[ChangelogEntry]] = {}
        for entry in entries:
            grouped.setdefault(entry.section, []).append(entry)

        ordered_sections = [s for s in SECTION_ORDER if s in grouped] + [
            s for s in grouped if s not in SECTION_ORDER
        ]
        for section in ordered_sections:
            lines.extend(["", f"### {section}", ""])
            for entry in grouped[section]:
                suffix = ""
                if entry.pr_number is not None and entry.pr_url:
                    suffix = f" ([#{entry.pr_number}]({entry.pr_url}))"
                lines.append(f"- **{entry.headline}**{suffix}")
                lines.append(f"  {entry.detail}")

    return "\n".join(lines) + "\n"


def write_text_atomic(output: Path, text: str) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{output.name}.", suffix=".tmp", dir=output.parent)
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, output)
    except BaseException:
        tmp_path.unlink(missing_ok=True)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=DEFAULT_REPO, help="GitHub repository in owner/name form")
    parser.add_argument(
        "--releases-file",
        type=Path,
        default=None,
        help="Optional JSON file containing GitHub Releases API output (defaults to fetching with gh api)",
    )
    parser.add_argument(
        "--pr-details-file",
        type=Path,
        default=None,
        help="Optional JSON file mapping PR number strings to {title, body} objects",
    )
    parser.add_argument(
        "--fetch-pr-details",
        action="store_true",
        help="Fetch PR descriptions via gh api for raw auto-generated PR bullets",
    )
    parser.add_argument(
        "--include-prereleases",
        action="store_true",
        help="Include published prereleases in the generated changelog",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("CHANGELOG.md"),
        help="Destination path for the generated changelog (default: CHANGELOG.md)",
    )
    args = parser.parse_args()

    if args.releases_file is not None:
        releases = json.loads(args.releases_file.read_text(encoding="utf-8"))
    else:
        releases = fetch_releases_from_github(args.repo)

    pr_details: dict[int, dict[str, Any]] = {}
    if args.pr_details_file is not None:
        raw_map = json.loads(args.pr_details_file.read_text(encoding="utf-8"))
        pr_details = {int(k): v for k, v in raw_map.items()}
    elif args.fetch_pr_details:
        pr_numbers = collect_pr_numbers(releases, include_prereleases=args.include_prereleases)
        if pr_numbers:
            pr_details = fetch_pr_details_from_github(args.repo, pr_numbers)

    rendered = render_changelog(
        releases,
        repo=args.repo,
        include_prereleases=args.include_prereleases,
        pr_details=pr_details,
    )
    write_text_atomic(args.output, rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
