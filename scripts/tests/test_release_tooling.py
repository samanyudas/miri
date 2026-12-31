import importlib.util
from pathlib import Path
import re
import subprocess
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
CHANGELOG = load_module("changelog", "changelog.py")
CHANGELOG_SAMPLE = """# Changelog

## [Unreleased]

### Added

- New.

## [0.1.0] - 2026-12-12

### Fixed

- Old.

[Unreleased]: https://github.com/samanyudas/miri/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/samanyudas/miri/releases/tag/v0.1.0
"""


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

    def test_appcast_styles_detail_only_for_bold_headline_entries_and_strips_pr_links(self):
        md = (
            "### Fixed\n"
            "- **Fixed: Duplicate Accessibility prompt** ([#635](https://github.com/samanyudas/miri/pull/635))\n"
            "  Skipped the extra prompt on macOS before 27.3.\n"
            "- **Added: Selftests for `Miri.app` bundles**\n"
            "  Release builds now verify LaunchServices startup.\n"
            "- Ordinary wrapped bullet\n"
            "  continuation line stays plain.\n"
        )
        html_out = APPCAST.markdown_to_release_notes_html(md)
        self.assertNotIn("github.com/samanyudas/miri", html_out)
        self.assertIn(
            '<li><strong>Fixed: Duplicate Accessibility prompt</strong><span class="detail">Skipped the extra prompt on macOS before 27.3.</span></li>',
            html_out,
        )
        self.assertIn(
            '<li><strong>Added: Selftests for <code>Miri.app</code> bundles</strong><span class="detail">Release builds now verify LaunchServices startup.</span></li>',
            html_out,
        )
        self.assertIn("<li>Ordinary wrapped bullet continuation line stays plain.</li>", html_out)
        self.assertNotIn('<span class="detail">continuation line', html_out)

    def test_appcast_rejects_unresolved_todo_placeholder(self):
        with self.assertRaises(ValueError):
            APPCAST.markdown_to_release_notes_html(
                "### Changed\n- **Changed: Example**\n  TODO: describe this change before publishing.\n"
            )

    def test_render_homebrew_cask_validates_and_formats(self):
        sha = "a" * 64
        rendered = CASK.render_cask(version="v1.2.3", sha256=sha.upper())
        self.assertIn('version "1.2.3"', rendered)
        self.assertIn(f'sha256 "{sha}"', rendered)
        self.assertIn('url "https://releases.miriwm.app/v#{version}/Miri-#{version}.dmg"', rendered)
        self.assertIn('homepage "https://miriwm.app"', rendered)
        self.assertIn('app "Miri.app"', rendered)
        self.assertIn('binary "#{appdir}/Miri.app/Contents/Resources/bin/miri"', rendered)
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

    def test_appcast_strips_every_pr_link_from_an_entry(self):
        html_out = APPCAST.markdown_to_release_notes_html(
            "- **Fixed two things** ([#645](https://github.com/samanyudas/miri/pull/645), "
            "[#646](https://github.com/samanyudas/miri/pull/646))\n"
            "  Both work now.\n"
        )
        self.assertIn(
            '<li><strong>Fixed two things</strong><span class="detail">Both work now.</span></li>',
            html_out,
        )

    def test_changelog_file_follows_keep_a_changelog(self):
        text = (SCRIPTS.parent / "CHANGELOG.md").read_text(encoding="utf-8")
        versions = re.findall(r"^## \[([^\]]+)\]", text, flags=re.MULTILINE)
        links = re.findall(r"^\[([^\]]+)\]: ", text, flags=re.MULTILINE)
        self.assertEqual(versions[0], "Unreleased")
        self.assertEqual(links, versions)
        for heading in re.findall(r"^## .*$", text, flags=re.MULTILINE)[1:]:
            self.assertRegex(heading, r"^## \[\d+\.\d+\.\d+[^\]]*\] - \d{4}-\d{2}-\d{2}( \[YANKED\])?$")

        types = ["Security", "Added", "Changed", "Deprecated", "Removed", "Fixed"]
        # Versions up to 0.1.6 predate Keep a Changelog and keep their original headings.
        for version in versions[: versions.index("0.1.6")]:
            used = re.findall(r"^### (.*)$", CHANGELOG.section(text, version), flags=re.MULTILINE)
            self.assertEqual(used, [name for name in types if name in used], version)

    def test_changelog_release_moves_unreleased_entries_and_links(self):
        cut = CHANGELOG.cut_release(CHANGELOG_SAMPLE, "0.2.0", "2027-01-05")
        self.assertEqual(
            cut,
            "# Changelog\n\n## [Unreleased]\n\n## [0.2.0] - 2027-01-05\n\n### Added\n\n- New.\n\n"
            "## [0.1.0] - 2026-12-12\n\n### Fixed\n\n- Old.\n\n"
            "[Unreleased]: https://github.com/samanyudas/miri/compare/v0.2.0...HEAD\n"
            "[0.2.0]: https://github.com/samanyudas/miri/compare/v0.1.0...v0.2.0\n"
            "[0.1.0]: https://github.com/samanyudas/miri/releases/tag/v0.1.0\n",
        )
        trailing_space = CHANGELOG_SAMPLE.replace("## [Unreleased]\n", "## [Unreleased] \n")
        self.assertEqual(CHANGELOG.cut_release(trailing_space, "0.2.0", "2027-01-05"), cut)
        for version, text in (("0.1.0", CHANGELOG_SAMPLE), ("v0.2.0", CHANGELOG_SAMPLE), ("0.3.0", cut)):
            with self.subTest(version=version), self.assertRaises(ValueError):
                CHANGELOG.cut_release(text, version, "2027-01-05")

    def test_changelog_notes_print_only_the_requested_version(self):
        self.assertEqual(CHANGELOG.release_notes(CHANGELOG_SAMPLE, "0.1.0"), "### Fixed\n\n- Old.\n")
        self.assertEqual(CHANGELOG.release_notes(CHANGELOG_SAMPLE, "0.2.0-beta.1"), "### Added\n\n- New.\n")
        with self.assertRaises(ValueError):
            CHANGELOG.release_notes(CHANGELOG_SAMPLE, "0.2.0")

    def test_changelog_cli_cuts_a_release_and_fails_without_entries(self):
        with tempfile.TemporaryDirectory() as tmp:
            changelog = Path(tmp) / "CHANGELOG.md"
            changelog.write_text(CHANGELOG_SAMPLE, encoding="utf-8")

            def run(*args: str) -> subprocess.CompletedProcess[str]:
                return subprocess.run(
                    [sys.executable, str(SCRIPTS / "changelog.py"), "--file", str(changelog), *args],
                    capture_output=True, text=True, timeout=10,
                )

            missing = run("notes", "0.2.0")
            self.assertEqual((missing.returncode, missing.stdout), (1, ""))
            self.assertIn("no entries for 0.2.0", missing.stderr)
            self.assertEqual(run("release", "0.2.0", "--date", "2027-01-05").returncode, 0)
            self.assertEqual(run("notes", "0.2.0").stdout, "### Added\n\n- New.\n")

    def test_selftest_scripts_expose_release_and_app_flags(self):
        for name in ("test-permission-prototype.sh", "test-window-recovery.sh"):
            script = SCRIPTS / name
            help_run = subprocess.run(
                [str(script), "--help"],
                capture_output=True,
                text=True,
                timeout=10,
                check=True,
            )
            self.assertIn("--release", help_run.stdout)
            self.assertIn("--app", help_run.stdout)
            self.assertIn("--fixture", help_run.stdout)

            bad_run = subprocess.run(
                [str(script), "--not-a-flag"],
                capture_output=True,
                text=True,
                timeout=10,
            )
            self.assertNotEqual(bad_run.returncode, 0)

    def test_release_build_script_and_workflows_keep_sparkle_and_publish_guards(self):
        repo_root = SCRIPTS.parent
        build_app = (SCRIPTS / "build-app.sh").read_text(encoding="utf-8")
        self.assertIn("<key>SUEnableAutomaticChecks</key><true/>", build_app)
        self.assertNotIn("<key>SUAutomaticallyUpdate</key><true/>", build_app)
        self.assertIn("<key>CFBundleURLTypes</key>", build_app)
        self.assertIn("<key>CFBundleURLSchemes</key><array><string>miri</string></array>", build_app)

        publish_wf = (repo_root / ".github" / "workflows" / "publish-release.yml").read_text(encoding="utf-8")
        self.assertIn("aws s3api list-objects-v2", publish_wf)
        self.assertIn("--output json", publish_wf)
        self.assertNotIn('if aws s3 cp "s3://${R2_BUCKET}/appcast.xml"', publish_wf)
        self.assertIn('"s3://${R2_BUCKET}/latest/Miri.dmg"', publish_wf)
        self.assertIn('--content-disposition "attachment; filename=\\"Miri-${version}.dmg\\""', publish_wf)
        latest_cmd_start = publish_wf.index('"s3://${R2_BUCKET}/latest/Miri.dmg"')
        appcast_cmd_start = publish_wf.index('aws s3 cp "$work/appcast.xml" "s3://${R2_BUCKET}/appcast.xml"')
        latest_block = publish_wf[latest_cmd_start:appcast_cmd_start]
        self.assertIn('--cache-control "public, max-age=60, must-revalidate"', latest_block)
        self.assertNotIn("immutable", latest_block)
        self.assertGreater(latest_cmd_start, publish_wf.index("scripts/generate-appcast.py"))

        release_wf = (repo_root / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
        self.assertIn('gh api --silent "repos/$GITHUB_REPOSITORY/releases/tags/$tag"', release_wf)
        self.assertIn('"(HTTP 404)"', release_wf)


if __name__ == "__main__":
    unittest.main()
