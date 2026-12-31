#!/usr/bin/env python3
"""Run bounded Kani/CBMC proofs for pure Paneru layout math.

Downloads and caches a pinned standalone Kani release in ~/.cache/miri/kani
(or $XDG_CACHE_HOME/miri/kani) and verifies the pure layout math harnesses in
vendor/paneru/crates/paneru-types/src/types/layout_math.rs.

Exit status: 0 when every expected harness succeeds, 1 when a proof fails or
expected harnesses are missing, 2 when tooling or setup fails.
"""

from __future__ import annotations

import argparse
import contextlib
import fcntl
import hashlib
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TARGET = (
    ROOT / "vendor" / "paneru" / "crates" / "paneru-types" / "src" / "types" / "layout_math.rs"
)

KANI_VERSION = "0.68.0"
KANI_RELEASE_BASE = (
    f"https://github.com/model-checking/kani/releases/download/kani-{KANI_VERSION}/"
)
KANI_RELEASES: dict[tuple[str, str], tuple[str, str]] = {
    ("Darwin", "arm64"): (
        KANI_RELEASE_BASE + f"kani-{KANI_VERSION}-aarch64-apple-darwin.tar.gz",
        "a5d39a5d5e748253a553aa62f295c6c397287927a28e5e32691d7ff2eda0c398",
    ),
    ("Linux", "x86_64"): (
        KANI_RELEASE_BASE + f"kani-{KANI_VERSION}-x86_64-unknown-linux-gnu.tar.gz",
        "32e2b484d73ede0bbf64a2cf0879c4259422497d8aec4ee67d448de9ae7843d3",
    ),
}

EXPECTED_HARNESSES: tuple[str, ...] = (
    "kani_proofs::verify_div_rem_nonneg_fast_paths_match_plain_division",
    "kani_proofs::verify_div_rem_nonneg_matches_plain_division_for_screen_sizes",
    "kani_proofs::verify_checked_mul_small_matches_checked_mul",
    "kani_proofs::verify_round_px_total_and_signed",
    "kani_proofs::verify_viewport_share_finite_and_safe",
    "kani_proofs::verify_effective_stack_limit_count_bounds",
    "kani_proofs::verify_effective_stack_limit_capacity_screen",
    "kani_proofs::verify_clamp_and_single_column_width_bounds",
    "kani_proofs::verify_tabs_column_width_bounds",
    "kani_proofs::verify_stack_column_width_bounds",
    "kani_proofs::verify_binpack_heights_no_panic_and_conservation",
    "kani_proofs::verify_binpack_heights_three_windows_conservation",
    "kani_proofs::verify_even_heights_no_panic_and_conservation",
    "kani_proofs::verify_stacked_rows_no_panic_and_contiguous",
    "kani_proofs::verify_overlapping_rows_no_panic_unrestricted",
    "kani_proofs::verify_overlapping_rows_geometry_invariants",
    "kani_proofs::verify_hold_minimum_heights_no_panic_unrestricted",
    "kani_proofs::verify_hold_minimum_heights_conservation_tied_pair",
    "kani_proofs::verify_hold_maximum_heights_no_panic_and_bounds",
    "kani_proofs::verify_hold_maximum_heights_conservation_one_taker",
    "kani_proofs::verify_hold_maximum_heights_conservation_two_takers",
)

# Bounded CBMC proofs on N<=4 pure math should finish well inside this budget.
KANI_TIMEOUT = 600
REQUIRED_BUNDLE_FILES: tuple[str, ...] = (
    "bin/kani-driver",
    "bin/kani-compiler",
    "bin/cbmc",
    "bin/kissat",
    "rust-toolchain-version",
)
VERIFIED_SHA_MARKER = ".verified-sha256"

SUMMARY_RE = re.compile(
    r"Complete - (\d+) successfully verified harnesses, (\d+) failures, (\d+) total\."
)
THREAD_PREFIX_RE = re.compile(r"^Thread (\d+):\s*(.*)$")
HARNESS_RE = re.compile(r"^Checking harness ([^\s.]+)\.\.\.$")
RESULT_RE = re.compile(r"^VERIFICATION:- (SUCCESSFUL|FAILED)$")


def cache_root() -> Path:
    override = os.environ.get("KANI_HOME")
    if override:
        return Path(override)
    return Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "miri" / "kani"


def release_for_host(system: str | None = None, machine: str | None = None) -> tuple[str, str]:
    key = (system or platform.system(), machine or platform.machine())
    if key not in KANI_RELEASES:
        raise RuntimeError(
            f"No pinned Kani {KANI_VERSION} bundle for {key}. "
            "Set KANI_DRIVER to an existing kani-driver binary."
        )
    return KANI_RELEASES[key]


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def is_complete_bundle(kani_dir: Path, expected_sha256: str) -> bool:
    marker = kani_dir / VERIFIED_SHA_MARKER
    if not marker.is_file():
        return False
    if marker.read_text(encoding="utf-8").strip() != expected_sha256:
        return False
    return all((kani_dir / rel).is_file() for rel in REQUIRED_BUNDLE_FILES)


def download_verified(url: str, sha256: str, destination: Path) -> None:
    if destination.is_file() and _sha256_file(destination) == sha256:
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    print(f"Downloading {url}", file=sys.stderr)
    with urllib.request.urlopen(url) as response:
        data = response.read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != sha256:
        raise RuntimeError(f"Checksum mismatch for {url}: expected {sha256}, got {digest}")
    fd, tmp_name = tempfile.mkstemp(
        dir=destination.parent,
        prefix=f".{destination.name}.",
        suffix=".tmp",
    )
    tmp = Path(tmp_name)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
        tmp.replace(destination)
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise


@contextlib.contextmanager
def _cache_lock(root: Path):
    root.mkdir(parents=True, exist_ok=True)
    lock_path = root / f".kani-{KANI_VERSION}.lock"
    with lock_path.open("a+", encoding="utf-8") as lock_file:
        fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)


def extract_verified_bundle(
    archive: Path,
    sha256: str,
    root: Path,
    kani_dir: Path,
    *,
    _locked: bool = False,
) -> None:
    if not archive.is_file():
        raise RuntimeError(f"Kani archive does not exist: {archive}")
    digest = _sha256_file(archive)
    if digest != sha256:
        raise RuntimeError(f"Checksum mismatch for {archive}: expected {sha256}, got {digest}")

    root.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(dir=root, prefix=f".kani-{KANI_VERSION}-stage-"))
    try:
        with tarfile.open(archive) as tar:
            tar.extractall(stage, filter="data")
        staged_dir = stage / kani_dir.name
        missing = [rel for rel in REQUIRED_BUNDLE_FILES if not (staged_dir / rel).is_file()]
        if missing:
            raise RuntimeError(
                f"Extracted Kani archive missing required files: {', '.join(missing)}"
            )
        (staged_dir / VERIFIED_SHA_MARKER).write_text(sha256 + "\n", encoding="utf-8")

        lock_ctx = contextlib.nullcontext() if _locked else _cache_lock(root)
        with lock_ctx:
            if is_complete_bundle(kani_dir, sha256):
                return
            if kani_dir.exists() or kani_dir.is_symlink():
                stale = Path(tempfile.mkdtemp(dir=root, prefix=f".kani-{KANI_VERSION}-stale-"))
                try:
                    stale.rmdir()
                    os.replace(kani_dir, stale)
                except OSError:
                    shutil.rmtree(stale, ignore_errors=True)
                    raise
                shutil.rmtree(stale, ignore_errors=True)
            os.replace(staged_dir, kani_dir)
    finally:
        shutil.rmtree(stage, ignore_errors=True)


def ensure_toolchain_link(kani_dir: Path, *, allow_install: bool = True) -> None:
    tc_version_file = kani_dir / "rust-toolchain-version"
    if not tc_version_file.is_file():
        raise RuntimeError(f"Missing Kani toolchain marker: {tc_version_file}")
    toolchain = tc_version_file.read_text(encoding="utf-8").strip()
    if not toolchain:
        raise RuntimeError(f"Empty Kani toolchain marker: {tc_version_file}")

    link = kani_dir / "toolchain"
    if link.exists() and (link / "bin" / "rustc").is_file():
        return

    rustc = find_rustup_rustc(toolchain)
    if rustc is None:
        if not allow_install:
            raise RuntimeError(
                f"Kani requires rustup toolchain '{toolchain}'. "
                f"Install it with: rustup toolchain install {toolchain} --profile minimal --no-self-update"
            )
        print(f"Installing Kani pinned nightly toolchain {toolchain}", file=sys.stderr)
        install = subprocess.run(
            ["rustup", "toolchain", "install", toolchain, "--profile", "minimal", "--no-self-update"],
            check=False,
        )
        if install.returncode != 0:
            raise RuntimeError(f"Failed to install rustup toolchain {toolchain}")
        rustc = find_rustup_rustc(toolchain)
        if rustc is None:
            raise RuntimeError(f"rustup could not locate rustc for toolchain {toolchain}")

    tc_root = Path(rustc).resolve().parent.parent
    tmp_link = kani_dir / f".toolchain.{os.getpid()}"
    if tmp_link.is_symlink() or tmp_link.exists():
        tmp_link.unlink()
    tmp_link.symlink_to(tc_root)
    tmp_link.replace(link)


def find_rustup_rustc(toolchain: str) -> str | None:
    proc = subprocess.run(
        ["rustup", "which", "--toolchain", toolchain, "rustc"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        return None
    path = proc.stdout.strip()
    return path if path and Path(path).is_file() else None


def ensure_kani_driver(*, allow_install: bool = True) -> tuple[Path, Path]:
    override = os.environ.get("KANI_DRIVER")
    if override:
        driver = Path(override).resolve()
        if not driver.is_file():
            raise RuntimeError(f"KANI_DRIVER does not exist: {driver}")
        return driver, driver.parent.parent

    root = cache_root()
    url, sha256 = release_for_host()
    kani_dir = root / f"kani-{KANI_VERSION}"
    driver = kani_dir / "bin" / "kani-driver"
    with _cache_lock(root):
        if not is_complete_bundle(kani_dir, sha256):
            archive = root / Path(url).name
            download_verified(url, sha256, archive)
            extract_verified_bundle(archive, sha256, root, kani_dir, _locked=True)
        ensure_toolchain_link(kani_dir, allow_install=allow_install)
    return driver, kani_dir


def parse_kani_output(stdout: str) -> tuple[int, int, int, list[tuple[str, str]]]:
    """Parses sequential or parallel (`-j`) Kani stdout into (passed, failed, total, entries)."""
    harnesses: list[tuple[str, str]] = []
    current_by_thread: dict[str, str] = {}
    active_thread = "main"
    for raw_line in stdout.splitlines():
        line = raw_line.strip()
        m_thread = THREAD_PREFIX_RE.match(line)
        if m_thread:
            active_thread = m_thread.group(1)
            line = m_thread.group(2).strip()
            if not line:
                continue
        m_harness = HARNESS_RE.match(line)
        if m_harness:
            current_by_thread[active_thread] = m_harness.group(1)
            continue
        m_result = RESULT_RE.match(line)
        if m_result:
            name = current_by_thread.pop(active_thread, None)
            if name is not None:
                harnesses.append((name, m_result.group(1)))

    m_summary = SUMMARY_RE.search(stdout)
    if m_summary:
        passed = int(m_summary.group(1))
        failed = int(m_summary.group(2))
        total = int(m_summary.group(3))
        return passed, failed, total, harnesses

    passed = sum(1 for _, v in harnesses if v == "SUCCESSFUL")
    failed = sum(1 for _, v in harnesses if v != "SUCCESSFUL")
    return passed, failed, len(harnesses), harnesses


def verify_file(
    driver: Path,
    kani_dir: Path,
    target: Path,
    *,
    harnesses: list[str] | None = None,
    jobs: int | None = None,
    timeout: int = KANI_TIMEOUT,
) -> tuple[int, str, str]:
    if not target.is_file():
        raise RuntimeError(f"Target Rust file does not exist: {target}")

    with tempfile.TemporaryDirectory(prefix="miri-kani-") as tmpdir:
        worker_count = jobs if jobs is not None else max(1, os.cpu_count() or 1)
        cmd = [
            str(driver),
            "--target-dir",
            tmpdir,
            "--no-assertion-reach-checks",
            "--output-format",
            "terse",
        ]
        if worker_count > 1:
            cmd.extend(["-j", str(worker_count)])
        for h in harnesses or []:
            cmd.extend(["--harness", h])
        cmd.append(str(target))

        env = os.environ.copy()
        env["KANI_HOME"] = str(kani_dir.parent)
        env["PATH"] = f"{kani_dir / 'bin'}:{env.get('PATH', '')}"
        existing_rustflags = env.get("RUSTFLAGS", "").strip()
        edition_flag = "--edition=2024"
        env["RUSTFLAGS"] = (
            f"{existing_rustflags} {edition_flag}".strip() if existing_rustflags else edition_flag
        )

        proc = subprocess.run(
            cmd,
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        return proc.returncode, proc.stdout, proc.stderr


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify pure Paneru layout math proofs with Kani.")
    parser.add_argument(
        "--file",
        type=Path,
        default=DEFAULT_TARGET,
        help="Path to the standalone Rust module containing #[cfg(kani)] harnesses.",
    )
    parser.add_argument(
        "--harness",
        action="append",
        default=[],
        help="Verify only harnesses matching this filter (repeatable).",
    )
    parser.add_argument(
        "-j",
        "--jobs",
        type=int,
        default=None,
        help="Number of parallel CBMC worker threads (default: Kani automatic).",
    )
    parser.add_argument(
        "--no-install",
        action="store_true",
        help="Fail instead of installing Kani's pinned nightly toolchain via rustup.",
    )
    parser.add_argument(
        "--timeout",
        type=int,
        default=KANI_TIMEOUT,
        help=f"Timeout in seconds for Kani verification (default: {KANI_TIMEOUT}).",
    )
    args = parser.parse_args(argv)

    try:
        driver, kani_dir = ensure_kani_driver(allow_install=not args.no_install)
        rc, stdout, stderr = verify_file(
            driver,
            kani_dir,
            args.file,
            harnesses=args.harness,
            jobs=args.jobs,
            timeout=args.timeout,
        )
    except subprocess.TimeoutExpired:
        print(f"Kani verification timed out after {args.timeout}s", file=sys.stderr)
        return 2
    except RuntimeError as exc:
        print(str(exc), file=sys.stderr)
        return 2

    passed, failed, total, entries = parse_kani_output(stdout)
    for name, verdict in entries:
        print(f"  {verdict:<10} {name}")
    print(f"Kani summary: {passed} verified, {failed} failed, {total} total")

    if rc != 0:
        if stdout.strip():
            print(stdout, file=sys.stderr)
        if stderr.strip():
            print(stderr, file=sys.stderr)
        return 1 if total > 0 else 2

    if total == 0 or failed > 0 or passed != total:
        print(
            f"Unexpected Kani result: passed={passed}, failed={failed}, total={total}",
            file=sys.stderr,
        )
        return 1

    verified_names = {name for name, verdict in entries if verdict == "SUCCESSFUL"}
    if args.harness:
        unmatched = [
            flt for flt in args.harness if not any(flt in name for name in verified_names)
        ]
        if unmatched:
            print(
                "Unmatched --harness filter(s): " + ", ".join(unmatched),
                file=sys.stderr,
            )
            return 1
    elif args.file.resolve() == DEFAULT_TARGET.resolve():
        missing = [h for h in EXPECTED_HARNESSES if h not in verified_names]
        if missing:
            print(
                "Missing expected Kani harnesses: " + ", ".join(missing),
                file=sys.stderr,
            )
            return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
