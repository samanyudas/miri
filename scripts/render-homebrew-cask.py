#!/usr/bin/env python3
"""Render the Homebrew Cask definition (Casks/miri.rb) for a published release."""

from __future__ import annotations

import argparse
from pathlib import Path
import re

SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$")
DEFAULT_BASE_URL = "https://releases.miriwm.app"
DEFAULT_HOMEPAGE = "https://miriwm.app"


def render_cask(
    *,
    version: str,
    sha256: str,
    base_url: str = DEFAULT_BASE_URL,
    homepage: str = DEFAULT_HOMEPAGE,
) -> str:
    version = version.removeprefix("v")
    sha256 = sha256.strip().lower()
    base_url = base_url.strip().rstrip("/")
    homepage = homepage.strip().rstrip("/")
    if not VERSION_RE.match(version):
        raise ValueError(f"Invalid version: {version}")
    if not SHA256_RE.match(sha256):
        raise ValueError(f"Invalid sha256: {sha256}")
    if not base_url.startswith("https://"):
        raise ValueError(f"Invalid base_url: {base_url}")

    # auto_updates is intentionally omitted so `brew upgrade --cask miri` always updates
    # Homebrew-managed installs while Miri disables Sparkle for Homebrew installs.
    return f'''cask "miri" do
  arch arm: "arm64"

  version "{version}"
  sha256 "{sha256}"

  url "{base_url}/v#{{version}}/Miri-#{{version}}.dmg"
  name "Miri"
  desc "Native macOS scrolling window manager"
  homepage "{homepage}"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Miri.app"

  uninstall quit: "io.github.samanyudas.miri"

  uninstall_preflight do
    target = "#{{appdir}}/Miri.app/Contents/MacOS/Miri"
    running = system_command(
      "/usr/bin/pgrep",
      args: ["-qx", "-f", "^#{{Regexp.escape(target)}}( |$)"],
      must_succeed: false,
      print_stderr: false,
    ).success?
    File.write(File.join(ENV.fetch("TMPDIR", "/tmp"), "miri-brew-relaunch-#{{Process.uid}}"), "1") if running
  end

  preflight do
    target = "#{{appdir}}/Miri.app/Contents/MacOS/Miri"
    running = system_command(
      "/usr/bin/pgrep",
      args: ["-qx", "-f", "^#{{Regexp.escape(target)}}( |$)"],
      must_succeed: false,
      print_stderr: false,
    ).success?
    next unless running

    File.write(File.join(ENV.fetch("TMPDIR", "/tmp"), "miri-brew-relaunch-#{{Process.uid}}"), "1")
    system_command(
      "/usr/bin/osascript",
      args: ["-e", 'tell application id "io.github.samanyudas.miri" to quit'],
      must_succeed: false,
      print_stderr: false,
    )
    20.times do
      still_running = system_command(
        "/usr/bin/pgrep",
        args: ["-qx", "-f", "^#{{Regexp.escape(target)}}( |$)"],
        must_succeed: false,
        print_stderr: false,
      ).success?
      break unless still_running

      sleep 0.25
    end
  end

  postflight do
    marker = File.join(ENV.fetch("TMPDIR", "/tmp"), "miri-brew-relaunch-#{{Process.uid}}")
    if File.exist?(marker)
      recent = (Time.now - File.mtime(marker)) < 120
      File.delete(marker)
      system_command "/usr/bin/open", args: ["#{{appdir}}/Miri.app"] if recent
    end
  end

  zap trash: [
    "~/Library/Application Support/Miri",
    "~/Library/Preferences/io.github.samanyudas.miri.plist",
  ]
end
'''


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--base-url", default=DEFAULT_BASE_URL)
    parser.add_argument("--homepage", default=DEFAULT_HOMEPAGE)
    parser.add_argument("--output", type=Path, default=None)
    args = parser.parse_args()

    rendered = render_cask(
        version=args.version,
        sha256=args.sha256,
        base_url=args.base_url,
        homepage=args.homepage,
    )
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding="utf-8")
    else:
        print(rendered, end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
