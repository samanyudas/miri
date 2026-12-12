#!/usr/bin/env python3
"""Generate or update Miri's Sparkle 2 appcast.xml for a release DMG."""

from __future__ import annotations

import argparse
import email.utils
import os
import tempfile
from datetime import datetime, timezone
from pathlib import Path
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)


def build_item(
    *,
    short_version: str,
    build_number: str,
    download_url: str,
    ed_signature: str,
    length: int,
    minimum_macos: str,
    release_notes_url: str,
    pub_date: str,
) -> ET.Element:
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {short_version}"
    ET.SubElement(item, "pubDate").text = pub_date
    ET.SubElement(item, f"{{{SPARKLE_NS}}}version").text = build_number
    ET.SubElement(item, f"{{{SPARKLE_NS}}}shortVersionString").text = short_version
    ET.SubElement(item, f"{{{SPARKLE_NS}}}minimumSystemVersion").text = minimum_macos
    ET.SubElement(item, f"{{{SPARKLE_NS}}}releaseNotesLink").text = release_notes_url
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
    release_notes_url: str = "",
    pub_date: str | None = None,
    previous_xml: str | None = None,
    max_items: int = 20,
) -> str:
    if pub_date is None:
        pub_date = email.utils.format_datetime(datetime.now(timezone.utc))

    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Miri"
    ET.SubElement(channel, "link").text = "https://github.com/samanyudas/miri"
    ET.SubElement(channel, "description").text = "Miri macOS scrolling window manager releases."
    ET.SubElement(channel, "language").text = "en"

    new_item = build_item(
        short_version=short_version,
        build_number=build_number,
        download_url=download_url,
        ed_signature=ed_signature,
        length=length,
        minimum_macos=minimum_macos,
        release_notes_url=release_notes_url or f"https://github.com/samanyudas/miri/releases/tag/v{short_version}",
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
    parser.add_argument("--release-notes-url", default="")
    parser.add_argument("--previous", type=Path, default=None, help="Optional existing appcast.xml to preserve older items")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    previous_xml = None
    if args.previous and args.previous.is_file():
        previous_xml = args.previous.read_text(encoding="utf-8")

    xml_text = render_appcast(
        short_version=args.version,
        build_number=args.build_number,
        download_url=args.download_url,
        ed_signature=args.ed_signature,
        length=args.dmg.stat().st_size,
        minimum_macos=args.minimum_macos,
        release_notes_url=args.release_notes_url,
        previous_xml=previous_xml,
    )
    write_text_atomic(args.output, xml_text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
