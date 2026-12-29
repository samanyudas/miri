#!/usr/bin/env python3
"""Model-check the LicenseManager TLA+ model in verification/license-manager with TLC.

The steps and the meaning of each result are in .claude/skills/verify-license-manager/SKILL.md.
Reuses the pinned Temurin 21 JRE and tla2tools 1.7.4 jar cached by
scripts/tlc_runner.py in ~/.cache/miri/verification.
"""
import argparse
import concurrent.futures
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import tlc_runner  # noqa: E402

ROOT = tlc_runner.ROOT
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

DISTINCT_STATES_RE = tlc_runner.DISTINCT_STATES_RE


def run_tlc(java: str, jar: str, rule: str, mutant: str) -> tuple[str, str, str]:
    invariants = [rule] if rule in INVARIANTS else []
    properties = [rule] if rule in PROPERTIES else []
    verdict, output = run_tlc_rules(java, jar, invariants, properties, mutant)
    return rule, verdict, output


def run_tlc_rules(
    java: str, jar: str, invariants: list[str], properties: list[str], mutant: str
) -> tuple[str, str]:
    return tlc_runner.run_tlc_rules(
        java,
        jar,
        SPEC,
        invariants,
        properties,
        mutant,
        check_deadlock=False,
    )


def check_all_rules(
    java: str,
    jar: str,
    include_mutants: bool,
    runner=run_tlc_rules,
    single_runner=run_tlc,
) -> list[tuple[str, str, str, str]]:
    """Checks all baseline rules (batched in one JVM when no findings are expected) plus mutants."""
    all_rules = INVARIANTS + PROPERTIES
    mutant_jobs = []
    if include_mutants:
        mutant_jobs = [(rule, mutant) for mutant, rule in MUTANTS.items()]
        mutant_jobs.append(("StaleValidationNeverRevokesNewer", "drop_stale_validate_guard"))
    batch_none = not KNOWN_FINDINGS

    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        if batch_none:
            combined_future = pool.submit(runner, java, jar, INVARIANTS, PROPERTIES, "none")
            mutant_futures = [
                (mutant, rule, pool.submit(single_runner, java, jar, rule, mutant))
                for rule, mutant in mutant_jobs
            ]
            verdict, output = combined_future.result()
            if verdict == "holds":
                none_results = [("none", rule, "holds", output) for rule in all_rules]
            elif verdict == "error":
                none_results = [("none", all_rules[0], "error", output)]
            else:
                none_results = [
                    ("none", *res)
                    for res in pool.map(lambda rule: single_runner(java, jar, rule, "none"), all_rules)
                ]
            mutant_results = [(mutant, *future.result()) for mutant, _, future in mutant_futures]
            return none_results + mutant_results

        jobs = [(rule, "none") for rule in all_rules] + mutant_jobs
        return list(pool.map(lambda job: (job[1], *single_runner(java, jar, *job)), jobs))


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
    return tlc_runner.format_field_trace(output, FIELDS, r'"[^"]*"|\w+')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mutants", action="store_true", help="also check that each mutant breaks its rule")
    parser.add_argument("--traces", action="store_true", help="also print the path of each mutant")
    parser.add_argument("--summary-md", type=Path, help="append a Markdown verification summary row to this path")
    args = parser.parse_args()

    java, jar = tlc_runner.tools()
    results = check_all_rules(java, jar, include_mutants=args.mutants)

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
        found = DISTINCT_STATES_RE.search(output)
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
