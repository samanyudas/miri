import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

SCRIPTS = Path(__file__).resolve().parents[1]


def load_module(name: str, filename: str):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / filename)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


APPCAST = load_module("generate_appcast", "generate-appcast.py")
CASK = load_module("render_homebrew_cask", "render-homebrew-cask.py")
CHANGELOG = load_module("generate_changelog", "generate-changelog.py")


class ReleaseToolingTests(unittest.TestCase):
    def test_appcast_renders_inline_notes_and_preserves_previous_items(self):
        first = APPCAST.render_appcast(
            short_version="1.0.0",
            build_number="10",
            download_url="https://releases.miriwm.app/v1.0.0/Miri-1.0.0.dmg",
            ed_signature="sig-100",
            length=10_000_000,
            release_notes_markdown="### Highlights\n- First release with **Sparkle**.\n\n**Full Changelog**: https://github.com/samanyudas/miri/commits/v1.0.0\n",
            pub_date="Thu, 10 Dec 2026 10:00:00 +0000",
        )
        second = APPCAST.render_appcast(
            short_version="1.1.0",
            build_number="11",
            download_url="https://releases.miriwm.app/v1.1.0/Miri-1.1.0.dmg",
            ed_signature="sig-110",
            length=10_500_000,
            release_notes_markdown="<!-- generated -->\n## What's Changed\n### Other Changes\n* fix(setup): skip prompt by @samanyudas in https://github.com/samanyudas/miri/pull/635\n",
            pub_date="Fri, 11 Dec 2026 10:00:00 +0000",
            previous_xml=first,
        )
        root = ET.fromstring(second)
        self.assertEqual(root.findtext("./channel/link"), "https://miriwm.app")
        items = root.findall("./channel/item")
        self.assertEqual(len(items), 2)
        ns = {"sparkle": APPCAST.SPARKLE_NS}
        self.assertEqual(items[0].findtext("sparkle:shortVersionString", namespaces=ns), "1.1.0")
        self.assertEqual(items[0].findtext("sparkle:version", namespaces=ns), "11")
        self.assertIsNone(items[0].find("sparkle:releaseNotesLink", namespaces=ns))
        desc = items[0].findtext("description") or ""
        self.assertIn("<h3>What&#x27;s Changed</h3>", desc)
        self.assertIn("<li>fix(setup): skip prompt</li>", desc)
        self.assertNotIn("github.com/samanyudas/miri", desc)
        self.assertNotIn("Other Changes", desc)
        self.assertEqual(
            items[0].find("enclosure").attrib[f"{{{APPCAST.SPARKLE_NS}}}edSignature"],
            "sig-110",
        )
        self.assertEqual(items[1].findtext("sparkle:shortVersionString", namespaces=ns), "1.0.0")
        first_desc = items[1].findtext("description") or ""
        self.assertIn("<strong>Sparkle</strong>", first_desc)
        self.assertNotIn("Full Changelog", first_desc)

    def test_appcast_deduplicates_same_version_and_build(self):
        first = APPCAST.render_appcast(
            short_version="1.0.0",
            build_number="10",
            download_url="https://releases.miriwm.app/v1.0.0/Miri-1.0.0.dmg",
            ed_signature="sig-old",
            length=100,
        )
        updated = APPCAST.render_appcast(
            short_version="1.0.0",
            build_number="10",
            download_url="https://releases.miriwm.app/v1.0.0/Miri-1.0.0.dmg",
            ed_signature="sig-new",
            length=200,
            previous_xml=first,
        )
        root = ET.fromstring(updated)
        items = root.findall("./channel/item")
        self.assertEqual(len(items), 1)
        self.assertEqual(
            items[0].find("enclosure").attrib[f"{{{APPCAST.SPARKLE_NS}}}edSignature"],
            "sig-new",
        )

    def test_markdown_notes_escapes_html_and_handles_empty(self):
        html_out = APPCAST.markdown_to_release_notes_html("- Guard `<script>alert(1)</script>` safely")
        self.assertIn("&lt;script&gt;alert(1)&lt;/script&gt;", html_out)
        self.assertNotIn("<script>", html_out)
        self.assertIn("Bug fixes and improvements.", APPCAST.markdown_to_release_notes_html(""))

    def test_appcast_renders_two_line_bold_and_detail_bullets(self):
        md = (
            "### Fixed\n"
            "- **Fixed: Duplicate Accessibility prompt**\n"
            "  Skipped the extra prompt on macOS before 27.3.\n"
        )
        html_out = APPCAST.markdown_to_release_notes_html(md)
        self.assertIn(
            '<li><strong>Fixed: Duplicate Accessibility prompt</strong><span class="detail">Skipped the extra prompt on macOS before 27.3.</span></li>',
            html_out,
        )
        self.assertNotIn("<p>Skipped", html_out)

    def test_render_homebrew_cask_validates_and_formats(self):
        sha = "a" * 64
        rendered = CASK.render_cask(version="v1.2.3", sha256=sha.upper())
        self.assertIn('version "1.2.3"', rendered)
        self.assertIn(f'sha256 "{sha}"', rendered)
        self.assertIn('url "https://releases.miriwm.app/v#{version}/Miri-#{version}.dmg"', rendered)
        self.assertIn('homepage "https://miriwm.app"', rendered)
        self.assertIn('app "Miri.app"', rendered)
        self.assertIn("depends_on arch: :arm64", rendered)
        self.assertIn("depends_on macos: :sequoia", rendered)
        self.assertIn('uninstall quit: "io.github.samanyudas.miri"', rendered)
        self.assertNotIn(">= :sequoia", rendered)
        self.assertNotIn("auto_updates true", rendered)

        with self.assertRaises(ValueError):
            CASK.render_cask(version="1.2.3", sha256="not-a-sha")
        with self.assertRaises(ValueError):
            CASK.render_cask(version="bad version", sha256=sha)
        with self.assertRaises(ValueError):
            CASK.render_cask(version="1.2.3", sha256=sha, base_url="http://insecure.example")

    def test_appcast_cli_reads_dmg_size(self):
        with tempfile.TemporaryDirectory() as tmp:
            dmg = Path(tmp) / "Miri-1.0.0.dmg"
            dmg.write_bytes(b"0" * 1234)
            xml_text = APPCAST.render_appcast(
                short_version="1.0.0",
                build_number="1",
                download_url="https://releases.miriwm.app/v1.0.0/Miri-1.0.0.dmg",
                ed_signature="abc",
                length=dmg.stat().st_size,
            )
            self.assertIn('length="1234"', xml_text)

    def test_write_text_atomic_replaces_file_without_leaving_temp_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "nested" / "appcast.xml"
            APPCAST.write_text_atomic(out, "first\n")
            self.assertEqual(out.read_text(encoding="utf-8"), "first\n")
            APPCAST.write_text_atomic(out, "second\n")
            self.assertEqual(out.read_text(encoding="utf-8"), "second\n")
            self.assertEqual(list(out.parent.iterdir()), [out])

    def test_changelog_filters_drafts_prereleases_and_sorts_semver_descending(self):
        releases = [
            {
                "tag_name": "v0.1.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-10T10:00:00Z",
                "body": "### Added\n- **Added: Initial build**\n  First release.\n",
            },
            {
                "tag_name": "v0.2.0-beta.1",
                "draft": False,
                "prerelease": True,
                "published_at": "2026-12-11T10:00:00Z",
                "body": "* feat(ui): beta tweak by @samanyudas in https://github.com/samanyudas/miri/pull/999\n",
            },
            {
                "tag_name": "v0.1.2",
                "draft": True,
                "prerelease": False,
                "published_at": None,
                "body": "* fix(ci): draft item by @samanyudas in https://github.com/samanyudas/miri/pull/998\n",
            },
            {
                "tag_name": "v0.1.1",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-12T10:00:00Z",
                "body": "* fix(setup): skip duplicate prompt by @samanyudas in https://github.com/samanyudas/miri/pull/635\n",
            },
        ]
        self.assertEqual(CHANGELOG.collect_pr_numbers(releases), [635])
        self.assertEqual(CHANGELOG.collect_pr_numbers(releases, include_prereleases=True), [635, 999])

        rendered = CHANGELOG.render_changelog(
            releases,
            pr_details={
                635: {
                    "body": "On macOS 15 through 27.2, opening Settings popped a second prompt.\n\n## Release\nSkipped the redundant Accessibility prompt on macOS before 27.3.\n"
                }
            },
        )
        self.assertNotIn("v0.2.0-beta.1", rendered)
        self.assertNotIn("v0.1.2", rendered)
        self.assertLess(rendered.index("## [v0.1.1]"), rendered.index("## [v0.1.0]"))
        self.assertIn(
            "- **Fixed: Skip duplicate prompt** ([#635](https://github.com/samanyudas/miri/pull/635))\n"
            "  Skipped the redundant Accessibility prompt on macOS before 27.3.",
            rendered,
        )

    def test_changelog_formats_pr_summary_fallback_and_strips_em_dash(self):
        releases = [
            {
                "tag_name": "v1.0.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-12T18:00:00Z",
                "body": (
                    "## What's Changed\n"
                    "### Other Changes\n"
                    "* feat(homebrew): quit and reopen Miri on cask upgrades by @samanyudas in https://github.com/samanyudas/miri/pull/637\n"
                    "* perf(engine): cut idle CPU usage by @samanyudas in https://github.com/samanyudas/miri/pull/638\n"
                    "### Install\n"
                    "- **Homebrew:** `brew install --cask samanyudas/tap/miri`\n"
                ),
            }
        ]
        rendered = CHANGELOG.render_changelog(
            releases,
            pr_details={
                637: {
                    "body": "During upgrades \u2014 Homebrew left the old process running. Second sentence ignored."
                },
                638: {"body": "## Release\nnone\n"},
            },
        )
        self.assertNotIn("\u2014", rendered)
        self.assertNotIn("brew install --cask", rendered)
        self.assertIn("### Added\n\n- **Added: Quit and reopen Miri on cask upgrades**", rendered)
        self.assertIn("  During upgrades - Homebrew left the old process running.", rendered)
        self.assertIn("### Improved\n\n- **Improved: Cut idle CPU usage**", rendered)
        self.assertIn("  Updated engine behavior in this release.", rendered)

    def test_changelog_preserves_authored_two_line_and_narrative_entries(self):
        releases = [
            {
                "tag_name": "v0.1.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-12T08:00:00Z",
                "body": (
                    "First release of **Miri**.\n\n"
                    "### Highlights\n"
                    "**Scrolling strip**\n"
                    "- Infinite horizontal window strip with spring motion.\n"
                    "- **Window Rules:** Keep specific apps tiled or floating.\n"
                    "### Fixed\n"
                    "- **Fixed: Stranded windows after crashes**\n"
                    "  Miri now restores off-screen windows automatically on launch.\n"
                ),
            }
        ]
        rendered = CHANGELOG.render_changelog(releases)
        self.assertIn("First release of **Miri**.", rendered)
        self.assertIn(
            "- **Added: Infinite horizontal window strip**\n"
            "  Infinite horizontal window strip with spring motion.",
            rendered,
        )
        self.assertIn(
            "- **Added: Window Rules**\n"
            "  Keep specific apps tiled or floating.",
            rendered,
        )
        self.assertIn(
            "- **Fixed: Stranded windows after crashes**\n"
            "  Miri now restores off-screen windows automatically on launch.",
            rendered,
        )


if __name__ == "__main__":
    unittest.main()
