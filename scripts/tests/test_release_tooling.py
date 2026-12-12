import importlib.util
from pathlib import Path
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
    def test_appcast_renders_new_item_and_preserves_previous_items(self):
        first = APPCAST.render_appcast(
            short_version="1.0.0",
            build_number="10",
            download_url="https://github.com/samanyudas/miri/releases/download/v1.0.0/Miri-1.0.0.dmg",
            ed_signature="sig-100",
            length=10_000_000,
            pub_date="Thu, 10 Dec 2026 10:00:00 +0000",
        )
        second = APPCAST.render_appcast(
            short_version="1.1.0",
            build_number="11",
            download_url="https://github.com/samanyudas/miri/releases/download/v1.1.0/Miri-1.1.0.dmg",
            ed_signature="sig-110",
            length=10_500_000,
            pub_date="Fri, 11 Dec 2026 10:00:00 +0000",
            previous_xml=first,
        )
        root = ET.fromstring(second)
        items = root.findall("./channel/item")
        self.assertEqual(len(items), 2)
        ns = {"sparkle": APPCAST.SPARKLE_NS}
        self.assertEqual(items[0].findtext("sparkle:shortVersionString", namespaces=ns), "1.1.0")
        self.assertEqual(items[0].findtext("sparkle:version", namespaces=ns), "11")
        self.assertEqual(
            items[0].find("enclosure").attrib[f"{{{APPCAST.SPARKLE_NS}}}edSignature"],
            "sig-110",
        )
        self.assertEqual(items[1].findtext("sparkle:shortVersionString", namespaces=ns), "1.0.0")

    def test_appcast_deduplicates_same_version_and_build(self):
        first = APPCAST.render_appcast(
            short_version="1.0.0",
            build_number="10",
            download_url="https://example.com/Miri-1.0.0.dmg",
            ed_signature="sig-old",
            length=100,
        )
        updated = APPCAST.render_appcast(
            short_version="1.0.0",
            build_number="10",
            download_url="https://example.com/Miri-1.0.0.dmg",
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

    def test_render_homebrew_cask_validates_and_formats(self):
        sha = "a" * 64
        rendered = CASK.render_cask(version="v1.2.3", sha256=sha.upper())
        self.assertIn('version "1.2.3"', rendered)
        self.assertIn(f'sha256 "{sha}"', rendered)
        self.assertIn('app "Miri.app"', rendered)
        self.assertIn('depends_on arch: :arm64', rendered)
        self.assertNotIn("auto_updates true", rendered)

        with self.assertRaises(ValueError):
            CASK.render_cask(version="1.2.3", sha256="not-a-sha")
        with self.assertRaises(ValueError):
            CASK.render_cask(version="bad version", sha256=sha)

    def test_appcast_cli_reads_dmg_size(self):
        with tempfile.TemporaryDirectory() as tmp:
            dmg = Path(tmp) / "Miri-1.0.0.dmg"
            dmg.write_bytes(b"0" * 1234)
            xml_text = APPCAST.render_appcast(
                short_version="1.0.0",
                build_number="1",
                download_url="https://example.com/Miri-1.0.0.dmg",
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


if __name__ == "__main__":
    unittest.main()
