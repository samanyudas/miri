import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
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

    def test_changelog_filters_drafts_prereleases_and_sorts_semver_including_prerelease_numbers(self):
        releases = [
            {
                "tag_name": "v0.1.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-10T10:00:00Z",
                "body": "### Added\n- **Added: Initial build**\n  First release.\n",
            },
            {
                "tag_name": "v1.0.0-rc.2",
                "draft": False,
                "prerelease": True,
                "published_at": "2026-12-11T10:00:00Z",
                "body": "### Fixed\n- **Fixed: RC 2 fix**\n  Second candidate.\n",
            },
            {
                "tag_name": "v1.0.0-rc.10",
                "draft": False,
                "prerelease": True,
                "published_at": "2026-12-11T12:00:00Z",
                "body": "### Fixed\n- **Fixed: RC 10 fix**\n  Tenth candidate.\n",
            },
            {
                "tag_name": "v0.1.2",
                "draft": True,
                "prerelease": False,
                "published_at": None,
                "body": "### Fixed\n- **Fixed: Draft item**\n  Should be ignored.\n",
            },
            {
                "tag_name": "v0.1.1",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-12T10:00:00Z",
                "body": "### Fixed\n- **Fixed: Skip duplicate prompt** ([#635](https://github.com/samanyudas/miri/pull/635))\n  Skipped the redundant Accessibility prompt on macOS before 27.3.\n",
            },
        ]
        rendered = CHANGELOG.render_changelog(releases)
        self.assertNotIn("v1.0.0-rc.2", rendered)
        self.assertNotIn("v1.0.0-rc.10", rendered)
        self.assertNotIn("v0.1.2", rendered)
        self.assertLess(rendered.index("## [v0.1.1]"), rendered.index("## [v0.1.0]"))
        self.assertIn(
            "- **Fixed: Skip duplicate prompt** ([#635](https://github.com/samanyudas/miri/pull/635))\n"
            "  Skipped the redundant Accessibility prompt on macOS before 27.3.",
            rendered,
        )

        with_pre = CHANGELOG.render_changelog(releases, include_prereleases=True)
        self.assertLess(with_pre.index("## [v1.0.0-rc.10]"), with_pre.index("## [v1.0.0-rc.2]"))

    def test_changelog_handles_bot_authors_new_contributors_breaking_changes_and_sub_bullets(self):
        releases = [
            {
                "tag_name": "v1.0.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-12T18:00:00Z",
                "body": (
                    "## What's Changed\n"
                    "* fix(engine): stop crash on resize by @dependabot[bot] in https://github.com/samanyudas/miri/pull/700\n"
                    "* feat(platform)!: drop macOS 14 support by @samanyudas in https://github.com/samanyudas/miri/pull/701\n"
                    "### Fixed\n"
                    "- **Fixed: Window focus after hide**\n"
                    "  - avoids empty focus on hide\n"
                    "  - keeps floating windows reachable\n"
                    "### Added\n"
                    "- **Smart gaps** - Keeps outer padding \u2014 even on secondary displays.\n"
                    "## New Contributors\n"
                    "* @newbie made their first contribution in https://github.com/samanyudas/miri/pull/702\n"
                    "### Install\n"
                    "- **Homebrew:** `brew install --cask samanyudas/tap/miri`\n"
                ),
            }
        ]
        rendered = CHANGELOG.render_changelog(releases)
        self.assertNotIn("\u2014", rendered)
        self.assertNotIn("newbie", rendered)
        self.assertNotIn("brew install --cask", rendered)
        self.assertIn(
            "- **Fixed: Stop crash on resize** ([#700](https://github.com/samanyudas/miri/pull/700))\n"
            "  Engine update included in pull request #700.",
            rendered,
        )
        self.assertIn(
            "### Changed\n\n- **Breaking: Drop macOS 14 support** ([#701](https://github.com/samanyudas/miri/pull/701))",
            rendered,
        )
        self.assertIn(
            "- **Fixed: Window focus after hide**\n"
            "  Avoids empty focus on hide; keeps floating windows reachable.",
            rendered,
        )
        self.assertIn(
            "- **Added: Smart gaps**\n"
            "  Keeps outer padding - even on secondary displays.",
            rendered,
        )

    def test_changelog_strict_mode_rejects_unreviewed_and_todo_entries(self):
        unreviewed = [
            {
                "tag_name": "v1.0.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-12T18:00:00Z",
                "body": "* feat(ui): raw bullet by @samanyudas in https://github.com/samanyudas/miri/pull/710\n",
            }
        ]
        with self.assertRaises(ValueError):
            CHANGELOG.render_changelog(unreviewed, strict=True)

        unresolved = [
            {
                "tag_name": "v1.0.0",
                "draft": False,
                "prerelease": False,
                "published_at": "2026-12-12T18:00:00Z",
                "body": f"### Added\n- **Added: New feature**\n  {CHANGELOG.DRAFT_DETAIL_PLACEHOLDER}\n",
            }
        ]
        with self.assertRaises(ValueError):
            CHANGELOG.render_changelog(unresolved, strict=True)

    def test_changelog_draft_formatter_handles_footers_internal_drops_empty_draft_and_fetch_errors(self):
        raw_notes = (
            "## What's Changed\n"
            "* feat(homebrew): quit and reopen Miri on upgrade by @samanyudas in https://github.com/samanyudas/miri/pull/637\n"
            "* fix(setup): skip redundant prompt by @dependabot[bot] in https://github.com/samanyudas/miri/pull/635\n"
            "* docs(release): record prerequisites by @samanyudas in https://github.com/samanyudas/miri/pull/640\n"
            "## New Contributors\n"
            "* @someone made their first contribution in https://github.com/samanyudas/miri/pull/999\n"
        )
        self.assertEqual(CHANGELOG.collect_pr_numbers_from_markdown(raw_notes), [635, 637, 640])
        draft = CHANGELOG.format_draft_release_notes(
            raw_notes,
            pr_bodies={
                637: (
                    "## Summary\nOld bug.\n\n"
                    "## Release\n\n"
                    "Homebrew now quits and reopens Miri during upgrades.\n\n"
                    "Model: Gemini 4 Neon (XHigh) | Harness: Antigravity (T3 Code)\n"
                ),
                635: "## Summary\nMissing release section.\n",
                640: (
                    "## Summary\nInternal docs update.\n\n"
                    "## Release\n\n"
                    "none\n\n"
                    "Model: Gemini 4 Neon (XHigh) | Harness: Antigravity (T3 Code)\n\n"
                    "Reviewed with opus-loop: 2 rounds with claude-opus-5-5 on high.\n"
                ),
            },
        )
        self.assertIn(
            "- **Added: Quit and reopen Miri on upgrade** ([#637](https://github.com/samanyudas/miri/pull/637))\n"
            "  Homebrew now quits and reopens Miri during upgrades.",
            draft,
        )
        self.assertIn(
            "- **Fixed: Skip redundant prompt** ([#635](https://github.com/samanyudas/miri/pull/635))\n"
            f"  {CHANGELOG.DRAFT_DETAIL_PLACEHOLDER}",
            draft,
        )
        self.assertNotIn("#640", draft)
        self.assertNotIn("Model:", draft)
        self.assertNotIn("opus-loop", draft)
        self.assertNotIn("Old bug", draft)

        all_internal = CHANGELOG.format_draft_release_notes(
            "* docs(release): internal change by @samanyudas in https://github.com/samanyudas/miri/pull/640\n",
            pr_bodies={640: "## Release\n\nnone\n\nModel: Gemini 4 Neon\n"},
        )
        self.assertIn(CHANGELOG.DRAFT_DETAIL_PLACEHOLDER, all_internal)
        self.assertNotIn("Maintenance release", all_internal)

        with mock.patch.object(
            CHANGELOG.subprocess,
            "check_output",
            side_effect=subprocess.CalledProcessError(1, "gh"),
        ):
            with self.assertRaises(subprocess.CalledProcessError):
                CHANGELOG.fetch_pr_bodies_from_github("samanyudas/miri", [637])

    def test_changelog_cli_main_writes_atomically_from_releases_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            releases_file = tmp_dir / "releases.json"
            output_file = tmp_dir / "out" / "CHANGELOG.md"
            releases_file.write_text(
                json.dumps(
                    [
                        {
                            "tag_name": "v1.0.0",
                            "draft": False,
                            "prerelease": False,
                            "published_at": "2026-12-12T18:00:00Z",
                            "body": "### Added\n- **Added: First stable release**\n  Miri v1.0.0 is ready for daily use.\n",
                        }
                    ]
                ),
                encoding="utf-8",
            )
            rc = CHANGELOG.main(["--releases-file", str(releases_file), "--output", str(output_file)])
            self.assertEqual(rc, 0)
            text = output_file.read_text(encoding="utf-8")
            self.assertIn("## [v1.0.0](https://github.com/samanyudas/miri/releases/tag/v1.0.0) - 2026-12-12", text)
            self.assertIn("  Miri v1.0.0 is ready for daily use.", text)
            self.assertEqual(list(output_file.parent.iterdir()), [output_file])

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

    def test_changelog_draft_formatter_omits_unlabeled_internal_types_unless_breaking_or_explicit(self):
        raw_notes = (
            "## What's Changed\n"
            "* docs: update PROGRESS.md by @samanyudas in https://github.com/samanyudas/miri/pull/638\n"
            "* chore(ci): bump ShellCheck pin by @samanyudas in https://github.com/samanyudas/miri/pull/641\n"
            "* ci: tighten cache key by @samanyudas in https://github.com/samanyudas/miri/pull/648\n"
            "* test(core): add coverage by @samanyudas in https://github.com/samanyudas/miri/pull/649\n"
            "* chore(deps): upgrade Sparkle by @samanyudas in https://github.com/samanyudas/miri/pull/650\n"
            "* chore(platform)!: require macOS 15.4 by @samanyudas in https://github.com/samanyudas/miri/pull/651\n"
            "* fix(licensing): guard restarts by @samanyudas in https://github.com/samanyudas/miri/pull/646\n"
        )
        draft = CHANGELOG.format_draft_release_notes(
            raw_notes,
            pr_bodies={
                638: "## Summary\nUpdated progress notes.\n",
                641: "## Summary\nCI pin bump.\n",
                648: "",
                649: "## Summary\nUnit test only.\n",
                650: "## Release\nUpdated Sparkle updater framework.\n",
                651: "## Summary\nMinimum OS bump.\n",
                646: "## Release\nStopped engine restarts after an offline lease expires.\n",
            },
        )
        for omitted in ("#638", "#641", "#648", "#649"):
            self.assertNotIn(omitted, draft)
        self.assertIn(
            "- **Changed: Upgrade Sparkle** ([#650](https://github.com/samanyudas/miri/pull/650))\n"
            "  Updated Sparkle updater framework.",
            draft,
        )
        self.assertIn(
            "- **Breaking: Require macOS 15.4** ([#651](https://github.com/samanyudas/miri/pull/651))\n"
            f"  {CHANGELOG.DRAFT_DETAIL_PLACEHOLDER}",
            draft,
        )
        self.assertIn(
            "- **Fixed: Guard restarts** ([#646](https://github.com/samanyudas/miri/pull/646))\n"
            "  Stopped engine restarts after an offline lease expires.",
            draft,
        )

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
