#!/usr/bin/env python3
"""Render the Homebrew Cask definition (Casks/miri.rb) for a published release."""

from __future__ import annotations

import argparse
from pathlib import Path
import re

SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$")


def render_cask(*, version: str, sha256: str) -> str:
    version = version.removeprefix("v")
    sha256 = sha256.strip().lower()
    if not VERSION_RE.match(version):
        raise ValueError(f"Invalid version: {version}")
    if not SHA256_RE.match(sha256):
        raise ValueError(f"Invalid sha256: {sha256}")

    # auto_updates is intentionally omitted so `brew upgrade --cask miri` always updates
    # Homebrew-managed installs while Miri disables Sparkle for Homebrew installs.
    return f'''cask "miri" do
  arch arm: "arm64"

  version "{version}"
  sha256 "{sha256}"

  url "https://github.com/samanyudas/miri/releases/download/v#{{version}}/Miri-#{{version}}.dmg"
  name "Miri"
  desc "Native macOS scrolling window manager"
  homepage "https://github.com/samanyudas/miri"

  depends_on arch: :arm64
  depends_on macos: ">= :sequoia"

  app "Miri.app"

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
    parser.add_argument("--output", type=Path, default=None)
    args = parser.parse_args()

    rendered = render_cask(version=args.version, sha256=args.sha256)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding="utf-8")
    else:
        print(rendered, end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
