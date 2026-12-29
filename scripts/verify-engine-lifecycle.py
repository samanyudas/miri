#!/usr/bin/env python3
"""Model-check the engine lifecycle model in verification/engine-lifecycle with TLC.

The steps and the meaning of each result are in .claude/skills/verify-engine-lifecycle/SKILL.md.
Exit status: 0 when every rule gives its expected result, 1 when a result differs, 2 when the
tools or a run fail.
"""
import argparse
import concurrent.futures
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import tlc_runner  # noqa: E402

ROOT = tlc_runner.ROOT
MODEL = ROOT / "verification" / "engine-lifecycle"
SPEC = MODEL / "EngineLifecycle.tla"

INVARIANTS = [
    "StopStands",
    "LicenseStands",
    "TrustStands",
    "SavedStopMatches",
    "QuitLeavesNoEngine",
    "OneEngine",
    "StoppedMeansNoEngine",
    "WaitingIsShown",
    "StoppedNeedsReason",
    "RecoveryPollBounded",
    "RevocationStopProtected",
    "ConflictDoesNotRestart",
    "MissingPermissionWaits",
    "MissingPermissionKeepsRecovery",
]
PROPERTIES = [
    "QuitFinishes",
    "BlockedPollStops",
    "BlockedEngineStops",
    "CompetingManagerStops",
    "BlockedPollResumes",
    "PendingRecoveryCompletes",
    "RecoveryPollStops",
]
# Rules that the current code breaks. Each one is a reported finding, not a modeling error.
KNOWN_FINDINGS: set[str] = set()
# Each mutant changes one step of the model the way a plausible code change would, and must break its rule.
MUTANTS = {
    "restart_without_waiting": "OneEngine",
    "stop_reports_stopped_early": "StoppedMeansNoEngine",
    "no_kill_timer": "QuitFinishes",
    "activate_ignores_stopped": "StopStands",
    "supervisor_ignores_license": "LicenseStands",
    "license_keeps_poll": "WaitingIsShown",
    "supervisor_ignores_trust": "TrustStands",
    "no_trust_monitor": "BlockedEngineStops",
    "layout_ignores_quitting": "QuitLeavesNoEngine",
    "license_recovery_ignores_stopping": "StoppedNeedsReason",
    "cancel_blocks_recovery_probe": "PendingRecoveryCompletes",
    "quit_drops_trust_monitor": "RevocationStopProtected",
    "license_stop_ignores_revocation": "RevocationStopProtected",
    "conflict_restarts": "ConflictDoesNotRestart",
    "no_competing_monitor": "CompetingManagerStops",
    "missing_permission_fails": "MissingPermissionWaits",
    "missing_permission_drops_recovery": "MissingPermissionKeepsRecovery",
}

JVM_FLAGS = tlc_runner.JVM_FLAGS
PROPERTY_JVM_FLAGS = tlc_runner.C2_JVM_FLAGS
DISTINCT_STATES_RE = tlc_runner.DISTINCT_STATES_RE
tools = tlc_runner.tools
parse_shard = tlc_runner.parse_shard

# Ordered heaviest-first so round-robin sharding balances CI shards evenly.
HEAVY_PROPERTIES_ORDER = (
    "BlockedPollResumes",
    "CompetingManagerStops",
    "RecoveryPollStops",
    "BlockedEngineStops",
    "PendingRecoveryCompletes",
    "BlockedPollStops",
    "QuitFinishes",
)


def _ordered_properties() -> list[str]:
    rank = {name: i for i, name in enumerate(HEAVY_PROPERTIES_ORDER)}
    return sorted(PROPERTIES, key=lambda name: (rank.get(name, len(rank)), PROPERTIES.index(name)))


def _tlc_jvm_and_workers(properties: list[str], mutant: str) -> tuple[list[str], int]:
    if properties and mutant == "none":
        workers = max(1, min(4, os.cpu_count() or 1))
        return PROPERTY_JVM_FLAGS, workers
    return JVM_FLAGS, 1


def run_tlc(java: str, jar: str, rule: str, mutant: str) -> tuple[str, str, str]:
    """Checks one rule. Returns the rule, "holds" or "breaks", and TLC's output."""
    invariants = [rule] if rule in INVARIANTS else []
    properties = [rule] if rule in PROPERTIES else []
    verdict, output = run_tlc_rules(java, jar, invariants, properties, mutant)
    return rule, verdict, output


def run_tlc_rules(
    java: str, jar: str, invariants: list[str], properties: list[str], mutant: str
) -> tuple[str, str]:
    """Checks one or more rules in a single TLC JVM. Returns ("holds"|"breaks"|"error", output)."""
    jvm_flags, workers = _tlc_jvm_and_workers(properties, mutant)
    return tlc_runner.run_tlc_rules(
        java,
        jar,
        SPEC,
        invariants,
        properties,
        mutant,
        check_deadlock=True,
        jvm_flags=jvm_flags,
        workers=workers,
        timeout_hint="The model's state space is probably unbounded. Check the bounds in EngineLifecycle.tla before anything else.",
    )


def check_all_rules(
    java: str,
    jar: str,
    include_mutants: bool,
    runner=run_tlc_rules,
    single_runner=run_tlc,
    shard: tuple[int, int] | None = None,
) -> list[tuple[str, str, str, str]]:
    """Checks all baseline rules (batching invariants into one JVM when no findings are expected) plus mutants."""
    all_rules = INVARIANTS + PROPERTIES
    all_mutant_jobs = [(rule, mutant) for mutant, rule in MUTANTS.items()] if include_mutants else []
    mutant_jobs = tlc_runner.select_shard(all_mutant_jobs, shard)
    run_invariants = shard is None or shard[0] == 1
    batch_none = not KNOWN_FINDINGS and bool(INVARIANTS)

    if batch_none:
        # Batch multiple temporal properties only when there is at most one; checking multiple liveness tableaux
        # in one JVM serializes them. Each baseline property uses multi-worker C2 TLC, so run properties sequentially
        # to give TLC all available cores without oversubscribing, then fan out fast single-worker invariants/mutants.
        batched_properties = PROPERTIES if len(PROPERTIES) <= 1 else []
        parallel_properties = [] if batched_properties else tlc_runner.select_shard(_ordered_properties(), shard)
        batched_rules = (INVARIANTS + batched_properties) if run_invariants else []

        property_results = [
            ("none", *single_runner(java, jar, prop, "none"))
            for prop in parallel_properties
        ]
        # Restore original PROPERTIES order when unsharded so output order matches existing expectations.
        if shard is None and parallel_properties:
            by_prop = {rule: entry for entry in property_results for _, rule, _, _ in [entry]}
            property_results = [by_prop[prop] for prop in PROPERTIES]

        with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
            combined_future = (
                pool.submit(runner, java, jar, INVARIANTS, batched_properties, "none")
                if run_invariants
                else None
            )
            mutant_futures = [
                (mutant, rule, pool.submit(single_runner, java, jar, rule, mutant))
                for rule, mutant in mutant_jobs
            ]
            none_results: list[tuple[str, str, str, str]] = []
            if combined_future is not None:
                verdict, output = combined_future.result()
                if verdict == "holds":
                    none_results = [("none", rule, "holds", output) for rule in batched_rules]
                elif verdict == "error":
                    none_results = [("none", batched_rules[0], "error", output)]
                else:
                    # Combined run found a violation; isolate per-rule verdicts and counterexample traces.
                    none_results = [
                        ("none", *res)
                        for res in pool.map(lambda rule: single_runner(java, jar, rule, "none"), batched_rules)
                    ]
            mutant_results = [(mutant, *future.result()) for mutant, _, future in mutant_futures]
        return none_results + property_results + mutant_results

    selected_rules = tlc_runner.select_shard(all_rules, shard)
    jobs = [(rule, "none") for rule in selected_rules] + mutant_jobs
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        return list(pool.map(lambda job: (job[1], *single_runner(java, jar, *job)), jobs))


FIELDS = [
    "app",
    "engine",
    "proc",
    "alive",
    "exitQueued",
    "stoppedByUser",
    "trustRevoked",
    "trustStale",
    "otherSetupBlocker",
    "blockersShown",
    "licenseBlocked",
    "leaseCheckPending",
    "recoveryPending",
    "monitorMode",
    "stopDeadline",
    "stopUntightened",
    "polling",
    "restartAfterStop",
    "completions",
]


def trace(output: str) -> list[str]:
    """The counterexample as one line for each step, with the fields a reader needs."""
    return tlc_runner.format_field_trace(
        output,
        FIELDS,
        r'<<[^>]*>>|\{[^}]*\}|"[^"]*"|\w+',
        verbose_stutter=True,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mutants", action="store_true", help="also check that each mutant breaks its rule")
    parser.add_argument("--quiet", action="store_true", help="leave counterexamples out")
    parser.add_argument("--traces", action="store_true", help="also print the path of each mutant")
    parser.add_argument("--summary-md", type=Path, help="append a Markdown verification summary row to this path")
    parser.add_argument("--shard", help="run only shard K/N of the rules and mutants (for example 1/3)")
    args = parser.parse_args()

    try:
        shard = parse_shard(args.shard)
    except ValueError as error:
        parser.error(str(error))

    java, jar = tools()
    results = check_all_rules(java, jar, include_mutants=args.mutants, shard=shard)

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
        # A mutant that breaks its rule is expected, so its path prints only with --traces.
        if verdict == "breaks" and (status == "UNEXPECTED" or (status == "finding" and not args.quiet) or args.traces):
            for line in trace(output):
                print(f"          {line}")
    # A run that breaks a rule stops early, so only a rule that holds explores every state.
    distinct_states = "?"
    for mutant, rule, verdict, output in results:
        found = DISTINCT_STATES_RE.search(output)
        if mutant == "none" and verdict == "holds" and found:
            distinct_states = found.group(1)
            print(f"State space: {distinct_states} distinct states, every one checked for {rule}.")
            break

    if args.summary_md:
        rules_ok = sum(1 for m, _, v, _ in results if m == "none" and v == "holds")
        rules_total = sum(1 for m, _, _, _ in results if m == "none")
        mutants_ok = sum(1 for m, _, v, _ in results if m != "none" and v == "breaks")
        mutants_total = sum(1 for m, _, _, _ in results if m != "none")
        shard_suffix = f" (shard {shard[0]}/{shard[1]})" if shard else ""
        with args.summary_md.open("a", encoding="utf-8") as fh:
            fh.write(f"\n### Miri TLA+ models{shard_suffix}\n\n")
            fh.write("| Model | Distinct states | Rules | Mutants caught |\n")
            fh.write("| --- | ---: | ---: | ---: |\n")
            fh.write(f"| `engine-lifecycle` (`EngineLifecycle.tla`) | {distinct_states} | {rules_ok}/{rules_total} | {mutants_ok}/{mutants_total} |\n")

    if unexpected:
        print("A result differs from the expected one. Read the skill's 'Read the result' section.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
