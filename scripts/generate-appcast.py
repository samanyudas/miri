#!/usr/bin/env python3
"""Generate or update Miri's Sparkle 2 appcast.xml for a release DMG."""

from __future__ import annotations

import argparse
import email.utils
import html
import os
import re
import tempfile
from datetime import datetime, timezone
from pathlib import Path
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)

HTML_COMMENT_RE = re.compile(r"<!--.*?-->", re.DOTALL)
PR_LINK_RE = re.compile(r"\s+by\s+@[\w.\-\[\]]+\s+in\s+https://github\.com/\S+")
MD_PR_LINK = r"\[#\d+\]\(https://github\.com/[^)\s]+/pull/\d+\)"
MD_PR_SUFFIX_RE = re.compile(rf"\s*\({MD_PR_LINK}(?:, {MD_PR_LINK})*\)\s*$")
MD_LINK_RE = re.compile(r"\[([^\]]+)\]\((https?://[^)\s]+)\)")
MD_CODE_RE = re.compile(r"`([^`]+)`")
MD_BOLD_RE = re.compile(r"\*\*([^*]+)\*\*")
BOLD_ONLY_LI_RE = re.compile(r"^<li><strong>(?:(?!</strong>).)+</strong></li>$")
UNRESOLVED_TODO_RE = re.compile(r"\bTODO:")

NOTES_STYLE = (
    "<style>"
    "body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;font-size:13px;line-height:1.5;"
    "color:#1d1d1f;margin:0;padding:4px 2px;}"
    "h3{font-size:14px;font-weight:600;margin:12px 0 6px;}h3:first-child{margin-top:0;}"
    "h4{font-size:13px;font-weight:600;margin:10px 0 4px;}"
    "p{margin:0 0 8px;}ul{margin:0 0 10px;padding-left:18px;}li{margin:4px 0;}"
    ".detail{display:block;color:#6e6e73;margin-top:2px;}"
    "code{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;"
    "background:rgba(127,127,127,0.14);padding:1px 4px;border-radius:4px;}"
    "a{color:#0066cc;text-decoration:none;}"
    "@media(prefers-color-scheme:dark){body{color:#f5f5f7;}.detail{color:#a1a1a6;}a{color:#4da3ff;}}"
    "</style>"
)


def _format_inline_markdown(text: str) -> str:
    escaped = html.escape(text, quote=True)
    escaped = MD_CODE_RE.sub(r"<code>\1</code>", escaped)
    escaped = MD_BOLD_RE.sub(r"<strong>\1</strong>", escaped)
    escaped = MD_LINK_RE.sub(r'<a href="\2">\1</a>', escaped)
    return escaped


def markdown_to_release_notes_html(markdown: str) -> str:
    """Convert GitHub Release markdown into self-contained HTML for Sparkle's update sheet."""
    cleaned = HTML_COMMENT_RE.sub("", markdown or "").strip()
    if UNRESOLVED_TODO_RE.search(cleaned):
        raise ValueError("Release notes still contain an unresolved TODO: placeholder.")
    parts: list[str] = []
    in_list = False

    def close_list() -> None:
        nonlocal in_list
        if in_list:
            parts.append("</ul>")
            in_list = False

    for raw_line in cleaned.splitlines():
        line = raw_line.strip()
        if not line:
            close_list()
            continue
        # Drop GitHub's Full Changelog link so notes stay clean and work if the source repo is private.
        if line.startswith("**Full Changelog**:"):
            close_list()
            continue
        if line.startswith("### "):
            close_list()
            heading = line[4:].strip()
            if heading.lower() == "other changes":
                continue
            parts.append(f"<h4>{_format_inline_markdown(heading)}</h4>")
            continue
        if line.startswith("## "):
            close_list()
            parts.append(f"<h3>{_format_inline_markdown(line[3:].strip())}</h3>")
            continue
        if line.startswith("# "):
            close_list()
            parts.append(f"<h3>{_format_inline_markdown(line[2:].strip())}</h3>")
            continue
        if line.startswith(("- ", "* ")):
            item_text = MD_PR_SUFFIX_RE.sub("", PR_LINK_RE.sub("", line[2:].strip()))
            if not in_list:
                parts.append("<ul>")
                in_list = True
            parts.append(f"<li>{_format_inline_markdown(item_text)}</li>")
            continue
        if in_list and raw_line.startswith(("  ", "\t")) and parts and parts[-1].endswith("</li>"):
            if BOLD_ONLY_LI_RE.match(parts[-1]):
                detail_html = f'<span class="detail">{_format_inline_markdown(line)}</span>'
                parts[-1] = parts[-1][:-5] + detail_html + "</li>"
            else:
                parts[-1] = parts[-1][:-5] + " " + _format_inline_markdown(line) + "</li>"
            continue
        close_list()
        parts.append(f"<p>{_format_inline_markdown(line)}</p>")

    close_list()
    if not parts:
        parts.append("<p>Bug fixes and improvements.</p>")
    return NOTES_STYLE + "".join(parts)


def build_item(
    *,
    short_version: str,
    build_number: str,
    download_url: str,
    ed_signature: str,
    length: int,
    minimum_macos: str,
    release_notes_markdown: str,
    pub_date: str,
) -> ET.Element:
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {short_version}"
    ET.SubElement(item, "pubDate").text = pub_date
    ET.SubElement(item, f"{{{SPARKLE_NS}}}version").text = build_number
    ET.SubElement(item, f"{{{SPARKLE_NS}}}shortVersionString").text = short_version
    ET.SubElement(item, f"{{{SPARKLE_NS}}}minimumSystemVersion").text = minimum_macos
    ET.SubElement(item, "description").text = markdown_to_release_notes_html(release_notes_markdown)
    ET.SubElement(
        item,
        "enclosure",
        {
            "url": download_url,
            f"{{{SPARKLE_NS}}}edSignature": ed_signature,
            "length": str(length),
            "type": "application/octet-stream",
        },
    )
    return item


def render_appcast(
    *,
    short_version: str,
    build_number: str,
    download_url: str,
    ed_signature: str,
    length: int,
    minimum_macos: str = "15.0",
    release_notes_markdown: str = "",
    pub_date: str | None = None,
    previous_xml: str | None = None,
    max_items: int = 20,
) -> str:
    if pub_date is None:
        pub_date = email.utils.format_datetime(datetime.now(timezone.utc))

    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Miri"
    ET.SubElement(channel, "link").text = "https://miriwm.app"
    ET.SubElement(channel, "description").text = "Miri macOS scrolling window manager releases."
    ET.SubElement(channel, "language").text = "en"

    new_item = build_item(
        short_version=short_version,
        build_number=build_number,
        download_url=download_url,
        ed_signature=ed_signature,
        length=length,
        minimum_macos=minimum_macos,
        release_notes_markdown=release_notes_markdown,
        pub_date=pub_date,
    )
    channel.append(new_item)

    if previous_xml:
        prev_root = ET.fromstring(previous_xml)
        prev_channel = prev_root.find("channel")
        if prev_channel is not None:
            kept = 1
            for existing in prev_channel.findall("item"):
                if kept >= max_items:
                    break
                existing_short = existing.findtext(f"{{{SPARKLE_NS}}}shortVersionString")
                existing_build = existing.findtext(f"{{{SPARKLE_NS}}}version")
                if existing_short == short_version and existing_build == build_number:
                    continue
                channel.append(existing)
                kept += 1

    ET.indent(rss, space="  ")
    return '<?xml version="1.0" encoding="utf-8"?>\n' + ET.tostring(rss, encoding="unicode") + "\n"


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
    parser.add_argument("--version", required=True, help="Short semver string without leading v")
    parser.add_argument("--build-number", required=True, help="Monotonic CFBundleVersion")
    parser.add_argument("--dmg", required=True, type=Path, help="Path to the signed release DMG")
    parser.add_argument("--ed-signature", required=True, help="Sparkle Ed25519 signature")
    parser.add_argument("--download-url", required=True, help="Direct HTTPS download URL for the DMG")
    parser.add_argument("--minimum-macos", default="15.0")
    parser.add_argument(
        "--release-notes-file",
        type=Path,
        default=None,
        help="Optional Markdown file rendered inline as Sparkle release notes",
    )
    parser.add_argument("--previous", type=Path, default=None, help="Optional existing appcast.xml to preserve older items")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    previous_xml = None
    if args.previous and args.previous.is_file():
        previous_xml = args.previous.read_text(encoding="utf-8")

    release_notes_markdown = ""
    if args.release_notes_file and args.release_notes_file.is_file():
        release_notes_markdown = args.release_notes_file.read_text(encoding="utf-8")

    xml_text = render_appcast(
        short_version=args.version,
        build_number=args.build_number,
        download_url=args.download_url,
        ed_signature=args.ed_signature,
        length=args.dmg.stat().st_size,
        minimum_macos=args.minimum_macos,
        release_notes_markdown=release_notes_markdown,
        previous_xml=previous_xml,
    )
    write_text_atomic(args.output, xml_text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
