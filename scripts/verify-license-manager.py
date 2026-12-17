#!/usr/bin/env python3
"""Model-check the LicenseManager TLA+ model in verification/license-manager with TLC.

The steps and the meaning of each result are in .claude/skills/verify-license-manager/SKILL.md.
Reuses the pinned Temurin 21 JRE and tla2tools 1.7.4 jar cached by
scripts/verify-engine-lifecycle.py in ~/.cache/miri/verification.
"""
import argparse
import concurrent.futures
import importlib.util
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODEL = ROOT / "verification" / "license-manager"
SPEC = MODEL / "LicenseManager.tla"

INVARIANTS = [
    "StaleValidationNeverResurrects",
    "StaleValidationNeverRevokesNewer",
    "RevokedLicenseNeverAllowed",
    "PendingCachePreventsDoubleSeat",
    "SilentValidationSurfacesStorageError",
    "GateMatchesEffectiveBlockWhenReconciled",
    "BlockedGateHasNoLeaseTimer",
    "DueLeaseSchedulesRefreshRetry",
]
PROPERTIES: list[str] = []
KNOWN_FINDINGS: set[str] = set()
MUTANTS = {
    "drop_stale_validate_guard": "StaleValidationNeverResurrects",
    "drop_generation_guard": "StaleValidationNeverResurrects",
    "validate_revoked_pending_cleanup": "StaleValidationNeverResurrects",
    "drop_revoked_store": "RevokedLicenseNeverAllowed",
    "skip_pending_cache": "PendingCachePreventsDoubleSeat",
    "swallow_silent_save_error": "SilentValidationSurfacesStorageError",
    "skip_reconcile_on_clock": "GateMatchesEffectiveBlockWhenReconciled",
    "keep_timer_when_blocked": "BlockedGateHasNoLeaseTimer",
    "skip_refresh_retry_when_due": "DueLeaseSchedulesRefreshRetry",
}
TLC_TIMEOUT = 120


def load_tools() -> tuple[str, str]:
    spec = importlib.util.spec_from_file_location(
        "verify_engine_lifecycle", ROOT / "scripts" / "verify-engine-lifecycle.py"
    )
    module = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(module)
    return module.tools()


def run_tlc(java: str, jar: str, rule: str, mutant: str) -> tuple[str, str, str]:
    kind = "PROPERTY" if rule in PROPERTIES else "INVARIANT"
    try:
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / SPEC.name).write_bytes(SPEC.read_bytes())
            (Path(tmp) / "check.cfg").write_text(
                f'CHECK_DEADLOCK FALSE\nSPECIFICATION Spec\nCONSTANT Mutant = "{mutant}"\n{kind} {rule}\n'
            )
            result = subprocess.run(
                [
                    java,
                    "-XX:+UseParallelGC",
                    f"-Djava.io.tmpdir={tmp}",
                    "-cp",
                    jar,
                    "tlc2.TLC",
                    "-workers",
                    "1",
                    "-metadir",
                    "states",
                    "-config",
                    "check.cfg",
                    SPEC.name,
                ],
                cwd=tmp,
                capture_output=True,
                text=True,
                timeout=TLC_TIMEOUT,
            )
    except OSError as error:
        return rule, "error", f"Java could not start: {error}"
    except subprocess.TimeoutExpired:
        return rule, "error", f"TLC ran longer than {TLC_TIMEOUT} seconds."
    output = result.stdout + result.stderr
    if "Model checking completed. No error has been found." in output:
        return rule, "holds", output
    if re.search(rf"Invariant {rule} is violated|Temporal properties were violated", output):
        return rule, "breaks", output
    return rule, "error", output


STATE = re.compile(r"^State (\d+): <(\w+)|^State \d+: Stuttering|^Back to state \d+")
FIELDS = [
    "stored",
    "lease",
    "revoked",
    "cleanupPending",
    "pendingCache",
    "gate",
    "reconciled",
    "timer",
    "opGen",
    "bgActive",
    "bgInst",
    "bgGen",
    "notice",
]


def trace(output: str) -> list[str]:
    lines, step, record = [], None, ""

    def flush() -> None:
        if step is None:
            return
        values = []
        for field in FIELDS:
            found = re.search(rf"\b{field} \|-> (\"[^\"]*\"|\w+)", record)
            if found:
                values.append(f"{field}={found.group(1)}")
        lines.append(f"{step}: " + ", ".join(values))

    for line in output.splitlines():
        match = STATE.match(line)
        if match:
            flush()
            record = ""
            if match.group(2):
                step = f"{match.group(1)}. {match.group(2)}"
            else:
                step = None
                lines.append(line.strip())
            continue
        if step is not None:
            record += " " + line.strip()
    flush()
    return lines


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mutants", action="store_true", help="also check that each mutant breaks its rule")
    parser.add_argument("--traces", action="store_true", help="also print the path of each mutant")
    parser.add_argument("--summary-md", type=Path, help="append a Markdown verification summary row to this path")
    args = parser.parse_args()

    java, jar = load_tools()
    jobs = [(rule, "none") for rule in INVARIANTS + PROPERTIES]
    if args.mutants:
        jobs += [(rule, mutant) for mutant, rule in MUTANTS.items()]
        jobs.append(("StaleValidationNeverRevokesNewer", "drop_stale_validate_guard"))
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        results = list(pool.map(lambda job: (job[1], *run_tlc(java, jar, *job)), jobs))

    unexpected = False
    for mutant, rule, verdict, output in results:
        expected = "breaks" if rule in KNOWN_FINDINGS or mutant != "none" else "holds"
        label = rule if mutant == "none" else f"{rule} with mutant {mutant}"
        if verdict == "error":
            print(f"ERROR     {label}: TLC did not finish.\n{output}")
            return 2
        if verdict == expected:
            status = "finding" if mutant == "none" and verdict == "breaks" else "ok"
        else:
            status = "UNEXPECTED"
            unexpected = True
        print(f"{status:<11}{label} {verdict}")
        if verdict == "breaks" and (status == "UNEXPECTED" or status == "finding" or args.traces):
            for line in trace(output):
                print(f"          {line}")
    distinct_states = "?"
    for mutant, rule, verdict, output in results:
        found = re.search(r"(\d+) distinct states found", output)
        if mutant == "none" and verdict == "holds" and found:
            distinct_states = found.group(1)
            print(f"State space: {distinct_states} distinct states, every one checked for {rule}.")
            break

    if args.summary_md:
        rules_ok = sum(1 for m, _, v, _ in results if m == "none" and v == "holds")
        rules_total = len(INVARIANTS) + len(PROPERTIES)
        mutants_ok = sum(1 for m, _, v, _ in results if m != "none" and v == "breaks")
        mutants_total = (len(MUTANTS) + 1) if args.mutants else 0
        with args.summary_md.open("a", encoding="utf-8") as fh:
            fh.write(f"| `license-manager` (`LicenseManager.tla`) | {distinct_states} | {rules_ok}/{rules_total} | {mutants_ok}/{mutants_total} |\n")

    return 1 if unexpected else 0


if __name__ == "__main__":
    sys.exit(main())
