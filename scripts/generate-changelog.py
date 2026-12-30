#!/usr/bin/env python3
"""Generate CHANGELOG.md from published GitHub Releases and format draft release notes.

Each changelog entry uses a two-line format:
- **Added: ...** (or **Fixed: ...** / **Improved: ...** / **Changed: ...** / **Breaking: ...**)
  One concise sentence explaining what changed.

Published releases are the single source of truth for both Sparkle release notes and CHANGELOG.md.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from typing import Any

DEFAULT_REPO = "samanyudas/miri"

HTML_COMMENT_RE = re.compile(r"<!--.*?-->", re.DOTALL)
SEMVER_RE = re.compile(
    r"^v?(?P<major>\d+)\.(?P<minor>\d+)\.(?P<patch>\d+)(?:-(?P<pre>[0-9A-Za-z.-]+))?$"
)
PR_BULLET_RE = re.compile(
    r"^(?P<title>.+?)\s+by\s+@[\w.\-\[\]]+\s+in\s+(?P<url>https://github\.com/[^/\s]+/[^/\s]+/pull/(?P<number>\d+))\s*$"
)
CONVENTIONAL_RE = re.compile(
    r"^(?P<type>[a-zA-Z]+)(?P<breaking_pre>!)?(?:\((?P<scope>[^)]+)\))?(?P<breaking>!)?:\s*(?P<subject>.+)$"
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

IGNORED_SECTIONS = {"install", "installation", "downloads", "checksums", "new contributors"}

INTERNAL_CONVENTIONAL_TYPES = frozenset({"chore", "ci", "docs", "test"})

KNOWN_VERBS = ("added", "fixed", "improved", "changed", "removed", "breaking")

DRAFT_DETAIL_PLACEHOLDER = "TODO: describe this user-visible change in one sentence before publishing."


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
    cleaned = capitalize_first(sanitize_text(text))
    if not cleaned:
        return ""
    if cleaned[-1] not in ".!?":
        cleaned += "."
    return cleaned


def first_sentence(text: str, *, max_chars: int = 360) -> str:
    """Extract the first complete sentence without splitting on version dots or filenames."""
    cleaned = sanitize_text(text)
    if not cleaned:
        return ""
    match = re.search(r"(?<![A-Z0-9])([.!?])(?=\s+(?:[A-Z\"'`(]|$))", cleaned)
    sentence = cleaned[: match.end(1)].strip() if match else cleaned
    if len(sentence) > max_chars:
        cutoff = sentence.rfind(" ", 0, max_chars - 3)
        if cutoff < max_chars // 2:
            cutoff = max_chars - 3
        sentence = sentence[:cutoff].rstrip(" ,;:-") + "..."
    return ensure_sentence(sentence)


FOOTER_LINE_PREFIXES = ("model:", "reviewed with ", "created with ")


def extract_pr_release_note(body: str | None) -> tuple[str, str | None]:
    """Classify a PR's explicit `## Release` first paragraph for draft-release prefill.

    Returns ("summary", sentence), ("internal", None), or ("missing", None).
    """
    if not body:
        return ("missing", None)
    normalized = HTML_COMMENT_RE.sub("", body.replace("\r\n", "\n"))
    release_match = re.search(
        r"^#{2,3}\s+Release\s*$\n(?P<content>.*?)(?=^#{1,3}\s+|\Z)",
        normalized,
        flags=re.MULTILINE | re.DOTALL,
    )
    if not release_match:
        return ("missing", None)
    paragraph_lines: list[str] = []
    for raw_line in release_match.group("content").splitlines():
        line = raw_line.strip()
        if not line:
            if paragraph_lines:
                break
            continue
        if line.startswith(">") or line.lower().startswith(FOOTER_LINE_PREFIXES):
            if paragraph_lines:
                break
            continue
        paragraph_lines.append(line)
    release_text = sanitize_text(" ".join(paragraph_lines))
    if not release_text:
        return ("missing", None)
    if release_text.lower().rstrip(".") in {"none", "n/a", "internal"}:
        return ("internal", None)
    return ("summary", first_sentence(MD_LINK_RE.sub(r"\1", release_text)))


def strip_markdown_bold(text: str) -> str:
    return re.sub(r"\*\*([^*]+)\*\*", r"\1", text)


def derive_narrative_headline(bullet: str, verb: str) -> str:
    """Derive a concise bold headline from a legacy plain narrative bullet."""
    clean_plain = sanitize_text(strip_markdown_bold(bullet))
    lead_match = BOLD_LEAD_RE.match(bullet.strip())
    if lead_match:
        label = sanitize_text(lead_match.group("label")).rstrip(":.")
        if label:
            return format_headline(verb, label)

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


def _prerelease_sort_key(pre: str) -> tuple[tuple[int, int | str], ...]:
    """Compare SemVer 2.0.0 prerelease identifiers (numeric parts numerically, below alphanumeric)."""
    if not pre:
        return ()
    parts: list[tuple[int, int | str]] = []
    for part in pre.split("."):
        if part.isdigit():
            parts.append((0, int(part)))
        else:
            parts.append((1, part))
    return tuple(parts)


def parse_semver_key(
    tag_name: str, published_at: str
) -> tuple[int, int, int, int, tuple[tuple[int, int | str], ...], str]:
    match = SEMVER_RE.match(tag_name.strip())
    if not match:
        return (0, 0, 0, 0, (), published_at)
    pre = match.group("pre") or ""
    is_final = 1 if not pre else 0
    return (
        int(match.group("major")),
        int(match.group("minor")),
        int(match.group("patch")),
        is_final,
        _prerelease_sort_key(pre),
        published_at,
    )


def infer_section_from_headline(headline: str, *, default: str) -> str:
    lowered = headline.lower()
    if lowered.startswith(("added:", "added ")):
        return "Added"
    if lowered.startswith(("fixed:", "fixed ")):
        return "Fixed"
    if lowered.startswith(("improved:", "improved ")):
        return "Improved"
    if lowered.startswith(("changed:", "changed ", "removed:", "removed ", "breaking:", "breaking ")):
        return "Changed"
    return default


def _is_internal_pr_title(raw_title: str) -> bool:
    conv = CONVENTIONAL_RE.match(raw_title)
    if not conv:
        return False
    if conv.group("breaking") == "!" or conv.group("breaking_pre") == "!":
        return False
    return conv.group("type").lower() in INTERNAL_CONVENTIONAL_TYPES


def _parse_pr_bullet_fields(
    raw_title: str,
    *,
    default_section: str,
    default_verb: str,
) -> tuple[str, str, str | None]:
    conv = CONVENTIONAL_RE.match(raw_title)
    scope: str | None = None
    if conv:
        commit_type = conv.group("type").lower()
        scope = conv.group("scope")
        subject = conv.group("subject").strip()
        if conv.group("breaking") == "!" or conv.group("breaking_pre") == "!":
            return "Changed", format_headline("Breaking", subject), scope
        section, verb = TYPE_MAP.get(commit_type, ("Changed", "Changed"))
        return section, format_headline(verb, subject), scope
    return default_section, format_headline(default_verb, raw_title), None


def _legacy_pr_detail(scope: str | None, pr_number: int) -> str:
    if scope:
        return ensure_sentence(f"{capitalize_first(scope)} update included in pull request #{pr_number}")
    return ensure_sentence(f"Included in pull request #{pr_number}")


def parse_release_body(
    body: str,
    *,
    draft_pr_bodies: dict[int, str] | None = None,
    strict: bool = False,
) -> tuple[str | None, list[ChangelogEntry]]:
    """Parse a GitHub Release markdown body into an optional intro line and two-line entries."""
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

        if STANDALONE_BOLD_RE.match(line):
            seen_heading_or_bullet = True
            continue

        if line.startswith(("- ", "* ")):
            seen_heading_or_bullet = True
            item_text = line[2:].strip()

            # Collect indented continuation lines (including indented sub-bullets) belonging to this item.
            continuation_lines: list[str] = []
            continuation_is_sub_bullets = False
            while idx < len(lines):
                next_raw = lines[idx]
                next_stripped = next_raw.strip()
                if not next_stripped:
                    break
                if next_raw.startswith(("  ", "\t")):
                    if next_stripped.startswith(("- ", "* ")):
                        continuation_is_sub_bullets = True
                        continuation_lines.append(next_stripped[2:].strip().rstrip(".;"))
                    else:
                        continuation_lines.append(next_stripped)
                    idx += 1
                else:
                    break

            joined_continuation = (
                "; ".join(continuation_lines) if continuation_is_sub_bullets else " ".join(continuation_lines)
            )

            # 1. Reviewed two-line entry: `- **Headline**` + indented detail line.
            bold_only = BOLD_ONLY_RE.match(item_text)
            if bold_only:
                if not continuation_lines:
                    if strict:
                        raise ValueError(f"Release entry is missing its one-line detail: {item_text}")
                    continue
                headline = sanitize_text(bold_only.group("headline"))
                pr_num = int(bold_only.group("num")) if bold_only.group("num") else None
                pr_url = bold_only.group("url")
                detail = ensure_sentence(joined_continuation)
                if strict and re.search(r"\bTODO:", detail):
                    raise ValueError(f"Release entry still contains an unresolved TODO placeholder: {detail}")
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
                if strict and draft_pr_bodies is None:
                    raise ValueError(f"Unreviewed auto-generated PR bullet in release body: {item_text}")
                raw_title = pr_match.group("title").strip()
                pr_num = int(pr_match.group("number"))
                pr_url = pr_match.group("url")
                section, headline, scope = _parse_pr_bullet_fields(
                    raw_title,
                    default_section=current_section,
                    default_verb=current_verb,
                )
                if continuation_lines:
                    detail = ensure_sentence(joined_continuation)
                elif draft_pr_bodies is not None:
                    kind, summary = extract_pr_release_note(draft_pr_bodies.get(pr_num))
                    if kind == "internal":
                        continue
                    if kind == "missing" and _is_internal_pr_title(raw_title):
                        continue
                    detail = summary or DRAFT_DETAIL_PLACEHOLDER
                else:
                    detail = _legacy_pr_detail(scope, pr_num)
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

            if strict:
                raise ValueError(f"Release entry is not in two-line bold-headline format: {item_text}")

            # 3. Inline bold-colon bullet: `- **Label:** Detail.` or `- **Label** - Detail.`
            bold_colon = BOLD_COLON_RE.match(item_text)
            if bold_colon:
                label = sanitize_text(bold_colon.group("label")).rstrip(":")
                detail_text = bold_colon.group("detail")
                if continuation_lines:
                    detail_text = f"{detail_text} {joined_continuation}"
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

            # 4. Legacy plain narrative bullet.
            headline = derive_narrative_headline(item_text, current_verb)
            detail_source = item_text
            if continuation_lines:
                detail_source = f"{detail_source} {joined_continuation}"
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


def collect_pr_numbers_from_markdown(markdown: str) -> list[int]:
    numbers: set[int] = set()
    cleaned = HTML_COMMENT_RE.sub("", (markdown or "").replace("\r\n", "\n"))
    ignored = False
    for raw_line in cleaned.splitlines():
        line = raw_line.strip()
        if line.startswith(("# ", "## ", "### ", "#### ")):
            heading = re.sub(r"^#{1,4}\s+", "", line).strip().lower()
            ignored = heading in IGNORED_SECTIONS
            continue
        if ignored or not line.startswith(("- ", "* ")):
            continue
        match = PR_BULLET_RE.match(line[2:].strip())
        if match:
            numbers.add(int(match.group("number")))
    return sorted(numbers)


def fetch_releases_from_github(repo: str) -> list[dict[str, Any]]:
    raw = subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases"],
        text=True,
        stderr=subprocess.PIPE,
        timeout=60,
    )
    pages = json.loads(raw)
    releases: list[dict[str, Any]] = []
    for page in pages:
        if isinstance(page, list):
            releases.extend(page)
    return releases


def fetch_pr_bodies_from_github(repo: str, pr_numbers: list[int]) -> dict[int, str]:
    """Fetch PR bodies for draft-release prefill. Fails loudly on API or permission errors."""
    bodies: dict[int, str] = {}
    for number in pr_numbers:
        raw = subprocess.check_output(
            ["gh", "api", f"repos/{repo}/pulls/{number}"],
            text=True,
            stderr=subprocess.PIPE,
            timeout=30,
        )
        data = json.loads(raw)
        bodies[number] = str(data.get("body") or "")
    return bodies


def render_entries_markdown(entries: list[ChangelogEntry]) -> list[str]:
    if not entries:
        return [
            "### Changed",
            "",
            "- **Changed: Maintenance release**",
            "  Bug fixes and improvements.",
        ]

    grouped: dict[str, list[ChangelogEntry]] = {}
    for entry in entries:
        grouped.setdefault(entry.section, []).append(entry)

    ordered_sections = [s for s in SECTION_ORDER if s in grouped] + [
        s for s in grouped if s not in SECTION_ORDER
    ]
    lines: list[str] = []
    for section in ordered_sections:
        if lines:
            lines.append("")
        lines.extend([f"### {section}", ""])
        for entry in grouped[section]:
            suffix = ""
            if entry.pr_number is not None and entry.pr_url:
                suffix = f" ([#{entry.pr_number}]({entry.pr_url}))"
            lines.append(f"- **{entry.headline}**{suffix}")
            lines.append(f"  {entry.detail}")
    return lines


def format_draft_release_notes(
    raw_markdown: str,
    *,
    pr_bodies: dict[int, str] | None = None,
) -> str:
    """Convert GitHub's generated draft notes into reviewed two-line bold-headline + detail entries."""
    intro, entries = parse_release_body(raw_markdown, draft_pr_bodies=pr_bodies or {})
    lines: list[str] = []
    if intro:
        lines.extend([intro, ""])
    if not entries:
        lines.extend(
            [
                "### Changed",
                "",
                "- **Changed: Release summary**",
                f"  {DRAFT_DETAIL_PLACEHOLDER}",
            ]
        )
    else:
        lines.extend(render_entries_markdown(entries))
    return "\n".join(lines) + "\n"


def render_changelog(
    releases: list[dict[str, Any]],
    *,
    repo: str = DEFAULT_REPO,
    include_prereleases: bool = False,
    strict: bool = False,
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

        intro, entries = parse_release_body(release.get("body") or "", strict=strict)
        if intro:
            lines.extend(["", intro])
        lines.append("")
        lines.extend(render_entries_markdown(entries))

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


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=DEFAULT_REPO, help="GitHub repository in owner/name form")
    parser.add_argument(
        "--format-draft",
        action="store_true",
        help="Format raw GitHub generated release notes into two-line draft entries using PR ## Release lines",
    )
    parser.add_argument(
        "--input",
        type=Path,
        default=None,
        help="Input Markdown file for --format-draft",
    )
    parser.add_argument(
        "--pr-bodies-file",
        type=Path,
        default=None,
        help="Optional JSON map of PR number strings to body text (used with --format-draft; defaults to gh api)",
    )
    parser.add_argument(
        "--releases-file",
        type=Path,
        default=None,
        help="Optional JSON file containing GitHub Releases API output (defaults to fetching with gh api)",
    )
    parser.add_argument(
        "--include-prereleases",
        action="store_true",
        help="Include published prereleases in the generated changelog",
    )
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Fail if any release entry is not in the reviewed two-line bold-headline format",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("CHANGELOG.md"),
        help="Destination path for the generated file (default: CHANGELOG.md)",
    )
    args = parser.parse_args(argv)

    if args.format_draft:
        if args.input is None:
            parser.error("--format-draft requires --input")
        raw_markdown = args.input.read_text(encoding="utf-8")
        if args.pr_bodies_file is not None:
            raw_map = json.loads(args.pr_bodies_file.read_text(encoding="utf-8"))
            pr_bodies = {int(k): str(v) for k, v in raw_map.items()}
        else:
            pr_numbers = collect_pr_numbers_from_markdown(raw_markdown)
            pr_bodies = fetch_pr_bodies_from_github(args.repo, pr_numbers) if pr_numbers else {}
        rendered = format_draft_release_notes(raw_markdown, pr_bodies=pr_bodies)
        write_text_atomic(args.output, rendered)
        return 0

    if args.releases_file is not None:
        releases = json.loads(args.releases_file.read_text(encoding="utf-8"))
    else:
        releases = fetch_releases_from_github(args.repo)

    rendered = render_changelog(
        releases,
        repo=args.repo,
        include_prereleases=args.include_prereleases,
        strict=args.strict,
    )
    write_text_atomic(args.output, rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
