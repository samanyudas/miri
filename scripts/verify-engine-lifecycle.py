#!/usr/bin/env python3
"""Model-check the engine lifecycle model in verification/engine-lifecycle with TLC.

The steps and the meaning of each result are in .claude/skills/verify-engine-lifecycle/SKILL.md.
Exit status: 0 when every rule gives its expected result, 1 when a result differs, 2 when the
tools or a run fail.
"""
import argparse
import concurrent.futures
import hashlib
import os
import platform
import re
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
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

TLA2TOOLS = (
    "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar",
    "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88",
)
TEMURIN = "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13%2B9/"
JRE = {
    ("Darwin", "arm64"): (
        TEMURIN + "OpenJDK21U-jre_aarch64_mac_hotspot_21.0.13_9.tar.gz",
        "225bab0a09491ef06835488cd942f5d2befa9a0410a2484f0c8bbcf7506ec09a",
        "jdk-21.0.13+9-jre/Contents/Home/bin/java",
    ),
    ("Linux", "x86_64"): (
        TEMURIN + "OpenJDK21U-jre_x64_linux_hotspot_21.0.13_9.tar.gz",
        "a535a1df9c6284d9618872984e026ae0352d1f7e9e0605425c0e6114f47351dd",
        "jdk-21.0.13+9-jre/bin/java",
    ),
}
# A full run takes about 2 seconds, so a run past this limit has a model with no bound.
TLC_TIMEOUT = 120
CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "miri" / "verification"


def download(url: str, sha256: str, destination: Path) -> None:
    if destination.exists() and hashlib.sha256(destination.read_bytes()).hexdigest() == sha256:
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    print(f"Downloading {url}", file=sys.stderr)
    with urllib.request.urlopen(url) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != sha256:
        sys.exit(f"Checksum mismatch for {url}")
    destination.write_bytes(data)


def tools() -> tuple[str, str]:
    """Returns the java binary and tla2tools.jar. JAVA and TLA2TOOLS override the pinned downloads."""
    jar = os.environ.get("TLA2TOOLS")
    if not jar:
        path = CACHE / "tla2tools-1.7.4.jar"
        download(*TLA2TOOLS, path)
        jar = str(path)
    java = os.environ.get("JAVA")
    if not java:
        key = (platform.system(), platform.machine())
        if key not in JRE:
            sys.exit(f"No pinned Java for {key}. Set JAVA to a Java 11 or later binary.")
        url, sha256, binary = JRE[key]
        archive = CACHE / Path(url).name
        java_path = CACHE / binary
        if not java_path.exists():
            download(url, sha256, archive)
            with tarfile.open(archive) as tar:
                tar.extractall(CACHE, filter="tar")
        java = str(java_path)
    return java, jar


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
    try:
        return _run_tlc_rules(java, jar, invariants, properties, mutant)
    except OSError as error:
        return "error", f"Java could not start: {error}"
    except subprocess.TimeoutExpired:
        return "error", (
            f"TLC ran longer than {TLC_TIMEOUT} seconds. The model's state space is probably unbounded. "
            "Check the bounds in EngineLifecycle.tla before anything else."
        )


# Short-lived single-worker TLC JVMs run in parallel for invariants and mutants; SerialGC + C1-only + bounded heap
# avoid startup overhead. Baseline temporal properties explore the full state graph and Büchi tableau, where C2 JIT
# + ParallelGC + multi-worker TLC cuts wall time by ~4x.
JVM_FLAGS = ["-XX:+UseSerialGC", "-Xms64m", "-Xmx256m", "-XX:TieredStopAtLevel=1"]
PROPERTY_JVM_FLAGS = ["-XX:+UseParallelGC", "-Xms64m", "-Xmx512m"]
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
DISTINCT_STATES_RE = re.compile(r"(?m)^\d+ states generated, (\d+) distinct states found, 0 states left on queue\.")


def parse_shard(raw: str | None) -> tuple[int, int] | None:
    if raw is None:
        return None
    match = re.fullmatch(r"(\d+)/(\d+)", raw)
    if not match:
        raise ValueError(f"invalid --shard {raw!r}; expected K/N (for example 1/3)")
    index, total = int(match.group(1)), int(match.group(2))
    if total < 1 or not (1 <= index <= total):
        raise ValueError(f"invalid --shard {raw!r}; K must be in 1..N")
    return index, total


def _ordered_properties() -> list[str]:
    rank = {name: i for i, name in enumerate(HEAVY_PROPERTIES_ORDER)}
    return sorted(PROPERTIES, key=lambda name: (rank.get(name, len(rank)), PROPERTIES.index(name)))


def _select_shard(items: list, shard: tuple[int, int] | None) -> list:
    if shard is None:
        return items
    index, total = shard
    return [item for i, item in enumerate(items) if (i % total) == (index - 1)]


def _tlc_jvm_and_workers(properties: list[str], mutant: str) -> tuple[list[str], int]:
    if properties and mutant == "none":
        workers = max(1, min(4, os.cpu_count() or 1))
        return PROPERTY_JVM_FLAGS, workers
    return JVM_FLAGS, 1


def _run_tlc_rules(
    java: str, jar: str, invariants: list[str], properties: list[str], mutant: str
) -> tuple[str, str]:
    jvm_flags, workers = _tlc_jvm_and_workers(properties, mutant)
    with tempfile.TemporaryDirectory() as tmp:
        # TLC looks for the config next to the spec, so both go in the scratch folder.
        (Path(tmp) / SPEC.name).write_bytes(SPEC.read_bytes())
        cfg_lines = ["SPECIFICATION Spec", f'CONSTANT Mutant = "{mutant}"']
        cfg_lines += [f"INVARIANT {rule}" for rule in invariants]
        cfg_lines += [f"PROPERTY {rule}" for rule in properties]
        (Path(tmp) / "check.cfg").write_text("\n".join(cfg_lines) + "\n")
        result = subprocess.run(
            [java, *jvm_flags, f"-Djava.io.tmpdir={tmp}", "-cp", jar, "tlc2.TLC",
             "-workers", str(workers), "-metadir", "states", "-config", "check.cfg", SPEC.name],
            cwd=tmp, capture_output=True, text=True, timeout=TLC_TIMEOUT,
        )
    output = result.stdout + result.stderr
    if "Model checking completed. No error has been found." in output:
        return "holds", output
    if re.search(r"Invariant \w+ is violated|Temporal properties were violated", output):
        return "breaks", output
    return "error", output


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
    mutant_jobs = _select_shard(all_mutant_jobs, shard)
    run_invariants = shard is None or shard[0] == 1
    batch_none = not KNOWN_FINDINGS and bool(INVARIANTS)

    if batch_none:
        # Batch multiple temporal properties only when there is at most one; checking multiple liveness tableaux
        # in one JVM serializes them. Each baseline property uses multi-worker C2 TLC, so run properties sequentially
        # to give TLC all available cores without oversubscribing, then fan out fast single-worker invariants/mutants.
        batched_properties = PROPERTIES if len(PROPERTIES) <= 1 else []
        parallel_properties = [] if batched_properties else _select_shard(_ordered_properties(), shard)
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

    selected_rules = _select_shard(all_rules, shard)
    jobs = [(rule, "none") for rule in selected_rules] + mutant_jobs
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        return list(pool.map(lambda job: (job[1], *single_runner(java, jar, *job)), jobs))


STATE = re.compile(r"^State (\d+): <(\w+)|^State \d+: Stuttering|^Back to state \d+")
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
    lines, step, record = [], None, ""

    def flush() -> None:
        if step is None:
            return
        values = []
        for field in FIELDS:
            found = re.search(rf"\b{field} \|-> (<<[^>]*>>|\{{[^}}]*\}}|\"[^\"]*\"|\w+)", record)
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
            elif "Stuttering" in line:
                step = None
                lines.append("   then nothing more happens, forever")
            else:
                step = None
                lines.append(f"   then {line.split(':', 1)[0].lower()}, and the steps from there repeat forever")
            continue
        if step is not None:
            record += " " + line.strip()
    flush()
    return lines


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
