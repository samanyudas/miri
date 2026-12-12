import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

SCRIPTS = Path(__file__).resolve().parents[1]


def load_module(name: str, filename: str):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / filename)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


APPCAST = load_module("generate_appcast", "generate-appcast.py")
CASK = load_module("render_homebrew_cask", "render-homebrew-cask.py")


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


if __name__ == "__main__":
    unittest.main()
