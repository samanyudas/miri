#!/usr/bin/env python3
"""Decide which optional CI jobs need to run for the diff since the given revision.

Outputs `swift`, `strings`, `engine`, `app`, `verify`, `verify_engine_lifecycle`,
`verify_license_manager`, and `verify_paneru` booleans for GITHUB_OUTPUT.
Any unrecognized path or empty diff enables all jobs so CI never silently skips a check.
"""
import subprocess
import sys

# The Linux lint job still checks these prefixes and files, so they run no optional jobs.
# Anything unrecognized, including a path these lists forget, runs all optional jobs.
LINT_ONLY_PREFIXES = (
    "docs/",
    "decisions/",
    ".github/ISSUE_TEMPLATE/",
    ".claude/",
    ".agents/",
    "scripts/tests/",
)
LINT_ONLY_FILES = {
    "scripts/check-docs.py",
    "scripts/check-compat.py",
    "scripts/check-pushed-media.py",
    "scripts/check-swift-invariants.py",
    "scripts/generate-appcast.py",
    "scripts/generate-changelog.py",
    "scripts/render-homebrew-cask.py",
    ".github/workflows/changelog.yml",
    ".github/workflows/nightly.yml",
    ".github/workflows/publish-release.yml",
    ".github/workflows/release.yml",
}
VERIFY_ENGINE_LIFECYCLE_PREFIXES = ("verification/engine-lifecycle/",)
VERIFY_LICENSE_MANAGER_PREFIXES = ("verification/license-manager/",)
VERIFY_PANERU_PREFIXES = (
    "verification/capture-access/",
    "verification/cover-morph/",
    "verification/display-reconcile/",
    "verification/drag-tiling/",
    "verification/focus-history/",
    "verification/swipe-settle/",
    "verification/window-writer/",
)
VERIFY_ENGINE_LIFECYCLE_FILES = {"scripts/verify-engine-lifecycle.py"}
VERIFY_LICENSE_MANAGER_FILES = {"scripts/verify-license-manager.py"}
VERIFY_PANERU_FILES = {"scripts/verify-paneru-invariants.py"}
# scripts/tlc_runner.py provides shared TLC/Java download and execution helpers imported by all verify scripts.
VERIFY_SHARED_FILES = {"scripts/tlc_runner.py"}
VERIFY_ONLY_PREFIXES = (
    "verification/",
    "scripts/verify-",
)

SWIFT_ONLY_PREFIXES = ("Tests/",)
SWIFT_ONLY_FILES = {".swift-format"}
SWIFT_AND_STRINGS_FILES = {
    "scripts/sync-strings.sh",
    "scripts/check-strings.py",
}

SWIFT_AND_APP_PREFIXES = ("Sources/", "Localization/")
SWIFT_AND_APP_FILES = {"Package.swift", "scripts/fetch-sparkle.sh"}
# Swift files modeled by verification/engine-lifecycle/EngineLifecycle.tla and
# verification/license-manager/LicenseManager.tla. `scripts/check-compat.py` verifies
# that every path listed under `### Modeled code` in those skills stays covered here.
VERIFY_ENGINE_LIFECYCLE_SWIFT_FILES = {
    "Sources/MiriCore/Engine.swift",
    "Sources/MiriCore/EngineProcess.swift",
    "Sources/MiriCore/AppLifecyclePolicy.swift",
    "Sources/MiriCore/KelviqLicense.swift",
    "Sources/MiriCore/LicenseManager.swift",
    "Sources/MiriCore/SetupChecker.swift",
    "Sources/Miri/SetupProbe.swift",
    "Sources/Miri/AppModel.swift",
    "Sources/Miri/AppModelConfiguration.swift",
    "Sources/Miri/AppModelSetup.swift",
    "Sources/Miri/AppPresentation.swift",
    "Sources/Miri/App.swift",
    "Sources/Miri/ApplicationShortcuts.swift",
    "Sources/Miri/WindowPresenter.swift",
    "Sources/Miri/LicenseSettings.swift",
    "Sources/Miri/LicenseGateView.swift",
    "Sources/Miri/Views.swift",
    "Sources/Miri/SettingsWindow.swift",
    "Sources/Miri/GeneralSettings.swift",
    "Sources/Miri/DiagnosticsSettings.swift",
    "Sources/Miri/InitialSetup.swift",
}
VERIFY_LICENSE_MANAGER_SWIFT_FILES = {
    "Sources/MiriCore/KelviqLicense.swift",
    "Sources/MiriCore/LicenseManager.swift",
    "Sources/Miri/LicenseSettings.swift",
    "Sources/Miri/LicenseGateView.swift",
    "Sources/Miri/AppModel.swift",
    "Sources/Miri/AppModelSetup.swift",
}
VERIFY_MODELED_SWIFT_FILES = VERIFY_ENGINE_LIFECYCLE_SWIFT_FILES | VERIFY_LICENSE_MANAGER_SWIFT_FILES

ENGINE_VERIFY_PREFIXES = ("vendor/paneru/",)
ENGINE_VERIFY_FILES = {"vendor/paneru"}
ENGINE_AND_APP_PREFIXES = (".cargo/",)
ENGINE_AND_APP_FILES = {"rust-toolchain.toml", ".gitmodules"}

APP_ONLY_PREFIXES = ("assets/",)
APP_ONLY_FILES = {
    "LICENSE",
    "scripts/build-app.sh",
    "scripts/package-dmg.sh",
    "scripts/test-permission-prototype.sh",
    "scripts/test-window-recovery.sh",
    "scripts/live-lock.py",
}

VERIFY_DOMAIN_JOBS = frozenset({"verify_engine_lifecycle", "verify_license_manager", "verify_paneru"})
ALL_JOBS = frozenset({"swift", "strings", "engine", "app", "verify"}) | VERIFY_DOMAIN_JOBS


def jobs_for_path(path: str) -> frozenset[str]:
    if path.endswith(".md") or path.startswith(LINT_ONLY_PREFIXES) or path in LINT_ONLY_FILES:
        return frozenset()
    if path in VERIFY_SHARED_FILES:
        return frozenset({"verify"}) | VERIFY_DOMAIN_JOBS
    if path.startswith(VERIFY_ENGINE_LIFECYCLE_PREFIXES) or path in VERIFY_ENGINE_LIFECYCLE_FILES:
        return frozenset({"verify", "verify_engine_lifecycle"})
    if path.startswith(VERIFY_LICENSE_MANAGER_PREFIXES) or path in VERIFY_LICENSE_MANAGER_FILES:
        return frozenset({"verify", "verify_license_manager"})
    if path.startswith(VERIFY_PANERU_PREFIXES) or path in VERIFY_PANERU_FILES:
        return frozenset({"verify", "verify_paneru"})
    if path.startswith(VERIFY_ONLY_PREFIXES):
        return frozenset({"verify"}) | VERIFY_DOMAIN_JOBS
    if path.startswith(SWIFT_ONLY_PREFIXES) or path in SWIFT_ONLY_FILES:
        return frozenset({"swift"})
    if path in SWIFT_AND_STRINGS_FILES:
        return frozenset({"swift", "strings"})
    if path in VERIFY_MODELED_SWIFT_FILES:
        jobs = {"swift", "strings", "app", "verify"}
        if path in VERIFY_ENGINE_LIFECYCLE_SWIFT_FILES:
            jobs.add("verify_engine_lifecycle")
        if path in VERIFY_LICENSE_MANAGER_SWIFT_FILES:
            jobs.add("verify_license_manager")
        return frozenset(jobs)
    if path.startswith(SWIFT_AND_APP_PREFIXES) or path in SWIFT_AND_APP_FILES:
        return frozenset({"swift", "strings", "app"})
    if path.startswith(ENGINE_VERIFY_PREFIXES) or path in ENGINE_VERIFY_FILES:
        return frozenset({"engine", "app", "verify", "verify_paneru"})
    if path.startswith(ENGINE_AND_APP_PREFIXES) or path in ENGINE_AND_APP_FILES:
        return frozenset({"engine", "app"})
    if path.startswith(APP_ONLY_PREFIXES) or path in APP_ONLY_FILES:
        return frozenset({"app"})
    return ALL_JOBS


def needed_jobs(paths: list[str]) -> set[str]:
    if not paths:
        return set(ALL_JOBS)
    selected: set[str] = set()
    for path in paths:
        selected.update(jobs_for_path(path))
    # `make strings` runs as a conditional step inside the `swift` job in ci.yml.
    assert "strings" not in selected or "swift" in selected, (
        f"`strings` requires `swift` to run, got {sorted(selected)}"
    )
    assert ("verify" in selected) == bool(selected & VERIFY_DOMAIN_JOBS), (
        f"`verify` aggregate must agree with domain flags, got {sorted(selected)}"
    )
    return selected


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: ci-needs-native.py BASE_REVISION", file=sys.stderr)
        return 2
    # Without --no-renames, a file moved into docs/ would hide the source path it removed.
    diff = subprocess.run(["git", "diff", "--name-only", "--no-renames", sys.argv[1], "HEAD"],
                          capture_output=True, text=True)
    if diff.returncode != 0:
        print(diff.stderr, end="", file=sys.stderr)
        return 1
    paths = diff.stdout.splitlines()
    selected = needed_jobs(paths)
    for path in paths:
        jobs = sorted(jobs_for_path(path))
        label = ",".join(jobs) if jobs else "none"
        print(f"runs {label}: {path}", file=sys.stderr)
    for job in (
        "swift",
        "strings",
        "engine",
        "app",
        "verify",
        "verify_engine_lifecycle",
        "verify_license_manager",
        "verify_paneru",
    ):
        print(f"{job}={'true' if job in selected else 'false'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
