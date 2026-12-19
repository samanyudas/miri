"""Unit tests for scripts/verify-kani.py."""

from __future__ import annotations

import fcntl
import hashlib
import importlib.util
import io
import sys
import tarfile
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "verify-kani.py"
SPEC = importlib.util.spec_from_file_location("verify_kani", SCRIPT_PATH)
assert SPEC is not None and SPEC.loader is not None
verify_kani = importlib.util.module_from_spec(SPEC)
sys.modules["verify_kani"] = verify_kani
SPEC.loader.exec_module(verify_kani)


class VerifyKaniTests(unittest.TestCase):
    def test_release_for_supported_hosts(self) -> None:
        mac_url, mac_sha = verify_kani.release_for_host("Darwin", "arm64")
        linux_url, linux_sha = verify_kani.release_for_host("Linux", "x86_64")
        self.assertIn("aarch64-apple-darwin.tar.gz", mac_url)
        self.assertEqual(len(mac_sha), 64)
        self.assertIn("x86_64-unknown-linux-gnu.tar.gz", linux_url)
        self.assertEqual(len(linux_sha), 64)
        with self.assertRaises(RuntimeError):
            verify_kani.release_for_host("Windows", "AMD64")

    def test_parse_kani_output_extracts_harnesses_and_summary(self) -> None:
        sample = """\
Kani Rust Verifier 0.68.0 (standalone)
Checking harness kani_proofs::verify_a...
VERIFICATION:- SUCCESSFUL
Checking harness kani_proofs::verify_b...
VERIFICATION:- FAILED

Manual Harness Summary:
Complete - 1 successfully verified harnesses, 1 failures, 2 total.
"""
        passed, failed, total, entries = verify_kani.parse_kani_output(sample)
        self.assertEqual((passed, failed, total), (1, 1, 2))
        self.assertEqual(
            entries,
            [
                ("kani_proofs::verify_a", "SUCCESSFUL"),
                ("kani_proofs::verify_b", "FAILED"),
            ],
        )

    def test_parse_kani_output_tracks_parallel_threads(self) -> None:
        sample = """\
Kani Rust Verifier 0.68.0 (standalone)
Thread 3: Checking harness kani_proofs::verify_first...
Thread 1: Checking harness kani_proofs::verify_second...
Thread 1: 
VERIFICATION RESULT:
 ** 0 of 12 failed

VERIFICATION:- SUCCESSFUL
Thread 1: Checking harness kani_proofs::verify_third...
Thread 3: 
VERIFICATION RESULT:
 ** 1 of 10 failed

VERIFICATION:- FAILED
Thread 1: 
VERIFICATION RESULT:
 ** 0 of 8 failed

VERIFICATION:- SUCCESSFUL

Manual Harness Summary:
Complete - 2 successfully verified harnesses, 1 failures, 3 total.
"""
        passed, failed, total, entries = verify_kani.parse_kani_output(sample)
        self.assertEqual((passed, failed, total), (2, 1, 3))
        self.assertEqual(
            entries,
            [
                ("kani_proofs::verify_second", "SUCCESSFUL"),
                ("kani_proofs::verify_first", "FAILED"),
                ("kani_proofs::verify_third", "SUCCESSFUL"),
            ],
        )

    def test_main_rejects_missing_expected_harnesses(self) -> None:
        sample = """\
Checking harness kani_proofs::verify_round_px_total_and_signed...
VERIFICATION:- SUCCESSFUL
Complete - 1 successfully verified harnesses, 0 failures, 1 total.
"""
        with (
            mock.patch.object(
                verify_kani,
                "ensure_kani_driver",
                return_value=(Path("/fake/kani-driver"), Path("/fake")),
            ),
            mock.patch.object(
                verify_kani,
                "verify_file",
                return_value=(0, sample, ""),
            ),
        ):
            self.assertEqual(verify_kani.main([]), 1)

    def test_main_rejects_zero_harnesses(self) -> None:
        with (
            mock.patch.object(
                verify_kani,
                "ensure_kani_driver",
                return_value=(Path("/fake/kani-driver"), Path("/fake")),
            ),
            mock.patch.object(
                verify_kani,
                "verify_file",
                return_value=(0, "Complete - 0 successfully verified harnesses, 0 failures, 0 total.", ""),
            ),
        ):
            self.assertEqual(verify_kani.main(["--harness", "missing"]), 1)

    def test_main_accepts_all_expected_harnesses(self) -> None:
        lines = []
        for harness in verify_kani.EXPECTED_HARNESSES:
            lines.append(f"Checking harness {harness}...")
            lines.append("VERIFICATION:- SUCCESSFUL")
        n = len(verify_kani.EXPECTED_HARNESSES)
        lines.append(f"Complete - {n} successfully verified harnesses, 0 failures, {n} total.")
        sample = "\n".join(lines) + "\n"
        with (
            mock.patch.object(
                verify_kani,
                "ensure_kani_driver",
                return_value=(Path("/fake/kani-driver"), Path("/fake")),
            ),
            mock.patch.object(
                verify_kani,
                "verify_file",
                return_value=(0, sample, ""),
            ),
        ):
            self.assertEqual(verify_kani.main([]), 0)

    def test_main_rejects_partial_harness_filter_with_typo(self) -> None:
        sample = """\
Checking harness kani_proofs::verify_round_px_total_and_signed...
VERIFICATION:- SUCCESSFUL
Complete - 1 successfully verified harnesses, 0 failures, 1 total.
"""
        with (
            mock.patch.object(
                verify_kani,
                "ensure_kani_driver",
                return_value=(Path("/fake/kani-driver"), Path("/fake")),
            ),
            mock.patch.object(
                verify_kani,
                "verify_file",
                return_value=(0, sample, ""),
            ),
        ):
            self.assertEqual(
                verify_kani.main(
                    ["--harness", "verify_round_px_total_and_signed", "--harness", "typo_missing"]
                ),
                1,
            )
            self.assertEqual(
                verify_kani.main(["--harness", "verify_round_px_total_and_signed"]),
                0,
            )

    def test_extract_verified_bundle_stages_atomically_and_replaces_incomplete_cache(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            archive = root / "kani-test.tar.gz"
            bundle_name = f"kani-{verify_kani.KANI_VERSION}"
            with tarfile.open(archive, "w:gz") as tar:
                for rel in verify_kani.REQUIRED_BUNDLE_FILES:
                    payload = f"content:{rel}\n".encode("utf-8")
                    info = tarfile.TarInfo(name=f"{bundle_name}/{rel}")
                    info.size = len(payload)
                    info.mode = 0o755 if rel.startswith("bin/") else 0o644
                    tar.addfile(info, io.BytesIO(payload))
            sha256 = hashlib.sha256(archive.read_bytes()).hexdigest()

            kani_dir = root / bundle_name
            # Simulate an interrupted prior extraction leaving kani-driver present without cbmc.
            (kani_dir / "bin").mkdir(parents=True)
            (kani_dir / "bin" / "kani-driver").write_text("partial", encoding="utf-8")
            self.assertFalse(verify_kani.is_complete_bundle(kani_dir, sha256))

            verify_kani.extract_verified_bundle(archive, sha256, root, kani_dir)
            self.assertTrue(verify_kani.is_complete_bundle(kani_dir, sha256))
            for rel in verify_kani.REQUIRED_BUNDLE_FILES:
                self.assertEqual((kani_dir / rel).read_text(encoding="utf-8"), f"content:{rel}\n")

            # Tampering with a required binary or archive checksum must be rejected.
            (kani_dir / "bin" / "cbmc").unlink()
            self.assertFalse(verify_kani.is_complete_bundle(kani_dir, sha256))
            with self.assertRaises(RuntimeError):
                verify_kani.extract_verified_bundle(archive, "0" * 64, root, kani_dir)

    def test_extract_verified_bundle_locks_publication_against_concurrent_repair(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            archive = root / "kani-test.tar.gz"
            bundle_name = f"kani-{verify_kani.KANI_VERSION}"
            with tarfile.open(archive, "w:gz") as tar:
                for rel in verify_kani.REQUIRED_BUNDLE_FILES:
                    payload = f"content:{rel}\n".encode("utf-8")
                    info = tarfile.TarInfo(name=f"{bundle_name}/{rel}")
                    info.size = len(payload)
                    info.mode = 0o755 if rel.startswith("bin/") else 0o644
                    tar.addfile(info, io.BytesIO(payload))
            sha256 = hashlib.sha256(archive.read_bytes()).hexdigest()

            kani_dir = root / bundle_name
            (kani_dir / "bin").mkdir(parents=True)
            (kani_dir / "bin" / "kani-driver").write_text("partial", encoding="utf-8")

            worker_errors: list[BaseException] = []
            worker_saw_contention = threading.Event()
            worker_acquired_lock = threading.Event()
            real_cache_lock = verify_kani._cache_lock
            main_thread_id = threading.get_ident()
            lock_path = root / f".kani-{verify_kani.KANI_VERSION}.lock"

            def instrumented_cache_lock(lock_root: Path):
                ctx = real_cache_lock(lock_root)

                class _TrackedLock:
                    def __enter__(self_lock):
                        if threading.get_ident() != main_thread_id:
                            # Prove OS-level flock contention while main holds the lock;
                            # a no-op lock would acquire LOCK_NB here instead of blocking.
                            with lock_path.open("a+", encoding="utf-8") as probe:
                                try:
                                    fcntl.flock(probe.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                                except BlockingIOError:
                                    worker_saw_contention.set()
                                else:
                                    fcntl.flock(probe.fileno(), fcntl.LOCK_UN)
                                    raise AssertionError("expected nonblocking flock contention while main holds lock")
                        res = ctx.__enter__()
                        if threading.get_ident() != main_thread_id:
                            worker_acquired_lock.set()
                        return res

                    def __exit__(self_lock, exc_type, exc, tb):
                        return ctx.__exit__(exc_type, exc, tb)

                return _TrackedLock()

            def second_repair() -> None:
                try:
                    verify_kani.extract_verified_bundle(archive, sha256, root, kani_dir)
                except BaseException as exc:
                    worker_errors.append(exc)

            with mock.patch.object(verify_kani, "_cache_lock", side_effect=instrumented_cache_lock):
                with real_cache_lock(root):
                    worker = threading.Thread(target=second_repair)
                    worker.start()
                    self.assertTrue(
                        worker_saw_contention.wait(timeout=5),
                        "concurrent repair worker did not observe exclusive lock contention",
                    )
                    self.assertFalse(
                        worker_acquired_lock.is_set(),
                        "concurrent repair worker entered publication critical section while lock was held",
                    )
                    self.assertFalse(
                        verify_kani.is_complete_bundle(kani_dir, sha256),
                        "concurrent repair worker published bundle before acquiring lock",
                    )
                    verify_kani.extract_verified_bundle(
                        archive, sha256, root, kani_dir, _locked=True
                    )
                    published_inode = (kani_dir / "bin" / "kani-driver").stat().st_ino

            worker.join(timeout=10)
            self.assertFalse(worker.is_alive())
            self.assertTrue(worker_acquired_lock.is_set())
            self.assertEqual(worker_errors, [])
            self.assertTrue(verify_kani.is_complete_bundle(kani_dir, sha256))
            self.assertEqual(
                (kani_dir / "bin" / "kani-driver").stat().st_ino,
                published_inode,
            )


if __name__ == "__main__":
    unittest.main()
