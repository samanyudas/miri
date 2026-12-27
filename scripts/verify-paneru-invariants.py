#!/usr/bin/env python3
"""Model-check Paneru state-machine TLA+ specs with TLC.

The steps and the meaning of each result are in .claude/skills/verify-paneru-invariants/SKILL.md.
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


def load_tools() -> tuple[str, str]:
    spec = importlib.util.spec_from_file_location(
        "verify_engine_lifecycle", ROOT / "scripts" / "verify-engine-lifecycle.py"
    )
    module = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(module)
    return module.tools()


MODELS = {
    "focus-history": {
        "spec": ROOT / "verification" / "focus-history" / "FocusLifecycle.tla",
        "invariants": [
            "FocusSingletonValid",
            "VisitHistoryWellFormed",
            "BatchNotificationSuppressed",
            "SteppingNeverSwallowsClick",
            "HiddenAppNeverReactivated",
            "CloseFocusesVisibleSurvivor",
        ],
        "properties": [],
        "findings_on_none": set(),
        "mutants": [
            ("stale_stepping", "breaks:SteppingNeverSwallowsClick"),
            ("per_entity_hide", "breaks:HiddenAppNeverReactivated"),
            ("no_floating_survivor", "breaks:CloseFocusesVisibleSurvivor"),
            ("forget_keeps_intermediate_stepping", "breaks:SteppingNeverSwallowsClick"),
            ("non_step_keeps_stepping", "breaks:SteppingNeverSwallowsClick"),
        ],
    },
    "drag-tiling": {
        "spec": ROOT / "verification" / "drag-tiling" / "DragDropTiling.tla",
        "invariants": [
            "UndoDoesNotCorruptActiveDrag",
            "UndoOriginMatchesStrip",
            "SnapCandidateSurvivesJitter",
            "DeadWindowDropPreservesMaximized",
        ],
        "properties": ["DragEventuallyIdle"],
        "findings_on_none": set(),
        "mutants": [
            ("keep_undo_on_new_drag", "breaks:UndoDoesNotCorruptActiveDrag"),
            ("stale_undo_origin", "breaks:UndoOriginMatchesStrip"),
            ("drop_snap_candidate_on_jitter", "breaks:SnapCandidateSurvivesJitter"),
            ("expire_during_settling", "breaks:SnapCandidateSurvivesJitter"),
            ("drop_without_home_check", "breaks:DeadWindowDropPreservesMaximized"),
        ],
    },
    "window-writer": {
        "spec": ROOT / "verification" / "window-writer" / "WindowWriter.tla",
        "invariants": [
            "NoLostWorkOnRetire",
            "FinishOncePerWriteBurst",
            "FlushImpliesQuiescent",
            "RetryPreservesAppliedFrom",
            "ExternalReadClearsSizeLimited",
            "QuiescentFrameMatchesOS",
            "SkippedRequestIsInPlace",
        ],
        "properties": [],
        "findings_on_none": set(),
        "mutants": [
            ("retire_without_lock", "breaks:NoLostWorkOnRetire"),
            ("finish_without_write", "breaks:FinishOncePerWriteBurst"),
            ("flush_ignores_questions", "breaks:FlushImpliesQuiescent"),
            ("stale_retry_from", "breaks:RetryPreservesAppliedFrom"),
            ("keep_size_limited", "breaks:ExternalReadClearsSizeLimited"),
            ("drop_retry_unanswered", "breaks:QuiescentFrameMatchesOS"),
            ("skip_rolled_back_frame", "breaks:SkippedRequestIsInPlace"),
        ],
    },
    "capture-access": {
        "spec": ROOT / "verification" / "capture-access" / "CaptureAccess.tla",
        "invariants": [
            "NoSliceCaptureAfterRefusal",
            "NoCoverCaptureAfterRefusal",
            "RefusalClearsSliceQueue",
            "RefusedStandsAcrossPreflightFlap",
            "StaleRefusalNeverPoisonsFreshEpoch",
        ],
        "properties": [],
        "findings_on_none": set(),
        "mutants": [
            ("renewal_ignores_refusal", "breaks:NoSliceCaptureAfterRefusal"),
            ("slice_preflight_flap", "breaks:RefusedStandsAcrossPreflightFlap"),
            ("cover_preflight_flap", "breaks:NoCoverCaptureAfterRefusal"),
            ("drop_delayed_slice_refusal", "breaks:NoSliceCaptureAfterRefusal"),
            ("drop_delayed_cover_refusal", "breaks:NoCoverCaptureAfterRefusal"),
            ("drop_slice_refusal_when_off", "breaks:NoSliceCaptureAfterRefusal"),
            ("drop_cover_refusal_when_off", "breaks:NoCoverCaptureAfterRefusal"),
            ("keep_reload_flag_on_refusal", "breaks:NoCoverCaptureAfterRefusal"),
            ("stale_refusal_poisons_epoch", "breaks:StaleRefusalNeverPoisonsFreshEpoch"),
        ],
    },
    "display-reconcile": {
        "spec": ROOT / "verification" / "display-reconcile" / "DisplayReconcile.tla",
        "invariants": [
            "SettlingDefersTiledFrames",
            "BurstPreservesInitialFreeze",
            "AbsentHomeSurvivesFinalPass",
            "TransferOnlyOnFinalPass",
            "RulesOnlyOnFinalPass",
            "IncompleteScanNeverAppliesBeforeRetriesExhausted",
            "EmptyScanNeverWipesDisplays",
        ],
        "properties": ["ReconcileEventuallyQuiescent"],
        "findings_on_none": set(),
        "mutants": [
            ("refreeze_on_burst_restart", "breaks:BurstPreservesInitialFreeze"),
            ("process_frames_while_settling", "breaks:SettlingDefersTiledFrames"),
            ("drop_absent_home_on_final", "breaks:AbsentHomeSurvivesFinalPass"),
            ("transfer_on_first_pass", "breaks:TransferOnlyOnFinalPass"),
            ("rules_on_first_pass", "breaks:RulesOnlyOnFinalPass"),
            ("apply_incomplete_immediately", "breaks:IncompleteScanNeverAppliesBeforeRetriesExhausted"),
            ("no_reset_retries_on_final", "breaks:IncompleteScanNeverAppliesBeforeRetriesExhausted"),
            ("apply_empty_on_exhaustion", "breaks:EmptyScanNeverWipesDisplays"),
        ],
    },
    "cover-morph": {
        "spec": ROOT / "verification" / "cover-morph" / "CoverMorph.tla",
        "invariants": [
            "NeverUnveilWiderThanPresented",
            "StaleAskNeverInstalls",
            "NoPendingWithoutAccess",
            "RefusedMaximizeNeverMovesTowardRejectedWidth",
            "WaitingPicturesRest",
            "CoverOverlayMatchesStage",
        ],
        "properties": ["CoverEventuallyDrops"],
        "findings_on_none": set(),
        "mutants": [
            ("unveil_before_width_fits", "breaks:NeverUnveilWiderThanPresented"),
            ("stale_turn_generation_installs", "breaks:StaleAskNeverInstalls"),
            ("keep_pending_on_retitle", "breaks:StaleAskNeverInstalls"),
            ("keep_pending_on_turn", "breaks:StaleAskNeverInstalls"),
            ("keep_pending_on_refusal", "breaks:NoPendingWithoutAccess"),
            ("ignore_refusing_wait", "breaks:RefusedMaximizeNeverMovesTowardRejectedWidth"),
            ("turn_waiting_from_target", "breaks:RefusedMaximizeNeverMovesTowardRejectedWidth"),
            ("turn_maximize_without_waiting", "breaks:RefusedMaximizeNeverMovesTowardRejectedWidth"),
            ("unveil_while_waiting", "breaks:WaitingPicturesRest"),
            ("wedge_on_refused_wait", "breaks:CoverEventuallyDrops"),
            ("drop_landing_timeout", "breaks:CoverEventuallyDrops"),
            ("orphan_cover_on_abort", "breaks:CoverOverlayMatchesStage"),
        ],
    },
    "swipe-settle": {
        "spec": ROOT / "verification" / "swipe-settle" / "SwipeSettle.tla",
        "invariants": [
            "StaleGenerationNeverDispatches",
            "NoUnboundedPendingQueue",
            "NoOvershootOrDriftOnCancel",
        ],
        "properties": [
            "InFlightEventuallyClears",
            "SettlingEventuallyIdle",
        ],
        "findings_on_none": set(),
        "mutants": [
            ("stale_generation_dispatches", "breaks:StaleGenerationNeverDispatches"),
            ("boundary_after_page_dispatch", "breaks:StaleGenerationNeverDispatches"),
            ("keep_paging_on_workspace_switch", "breaks:StaleGenerationNeverDispatches"),
            ("keep_paging_on_config_reload", "breaks:StaleGenerationNeverDispatches"),
            ("unbounded_pending_queue", "breaks:NoUnboundedPendingQueue"),
            ("drop_touchdown_idle_timer", "breaks:InFlightEventuallyClears"),
            ("strand_pending_after_confirm", "breaks:InFlightEventuallyClears"),
            ("drop_awaiting_focus_timeout", "breaks:InFlightEventuallyClears"),
            ("wedge_dispatched_on_key_preempt", "breaks:InFlightEventuallyClears"),
            ("drop_held_fingers_timeout", "breaks:SettlingEventuallyIdle"),
            ("wedge_settle_ease", "breaks:SettlingEventuallyIdle"),
            ("keep_manual_offset_on_swipe", "breaks:NoOvershootOrDriftOnCancel"),
            ("orphan_cover_swipe_on_cancel", "breaks:NoOvershootOrDriftOnCancel"),
            ("keep_scrolling_on_keyboard_reposition", "breaks:NoOvershootOrDriftOnCancel"),
        ],
    },
}

STATE_RE = re.compile(r"^State (\d+): <(\w+)|^State \d+: Stuttering|^Back to state \d+")
JVM_FLAGS = ["-XX:+UseSerialGC", "-Xms64m", "-Xmx256m", "-XX:TieredStopAtLevel=1"]
LARGE_LIVENESS_JVM_FLAGS = ["-XX:+UseParallelGC", "-Xms64m", "-Xmx512m"]
# Heaviest models first (cover-morph has 119k states, swipe-settle has 2 liveness properties) so 2 shards balance well.
HEAVY_MODELS_ORDER = (
    "cover-morph",
    "swipe-settle",
    "window-writer",
    "capture-access",
    "focus-history",
    "display-reconcile",
    "drag-tiling",
)
DISTINCT_STATES_RE = re.compile(r"(?m)^\d+ states generated, (\d+) distinct states found, 0 states left on queue\.")


def parse_shard(raw: str | None) -> tuple[int, int] | None:
    if raw is None:
        return None
    match = re.fullmatch(r"(\d+)/(\d+)", raw)
    if not match:
        raise ValueError(f"invalid --shard {raw!r}; expected K/N (for example 1/2)")
    index, total = int(match.group(1)), int(match.group(2))
    if total < 1 or not (1 <= index <= total):
        raise ValueError(f"invalid --shard {raw!r}; K must be in 1..N")
    return index, total


def select_models(shard: tuple[int, int] | None) -> list[str]:
    names = list(MODELS.keys())
    if shard is None:
        return names
    rank = {name: i for i, name in enumerate(HEAVY_MODELS_ORDER)}
    ordered = sorted(names, key=lambda name: (rank.get(name, len(rank)), names.index(name)))
    index, total = shard
    picked = {name for i, name in enumerate(ordered) if (i % total) == (index - 1)}
    return [name for name in names if name in picked]


def run_tlc(java: str, jar: str, spec: Path, rule: str, kind: str, mutant: str) -> tuple[str, str]:
    invariants = [rule] if kind == "INVARIANT" else []
    properties = [rule] if kind == "PROPERTY" else []
    return run_tlc_rules(java, jar, spec, invariants, properties, mutant)


def run_tlc_rules(
    java: str, jar: str, spec: Path, invariants: list[str], properties: list[str], mutant: str
) -> tuple[str, str]:
    # CoverMorph explores 119k states with a liveness property; C2 + ParallelGC speeds it up cleanly.
    use_c2 = mutant == "none" and bool(properties) and spec.name == "CoverMorph.tla"
    jvm_flags = LARGE_LIVENESS_JVM_FLAGS if use_c2 else JVM_FLAGS
    workers = max(1, min(4, os.cpu_count() or 1)) if use_c2 else 1
    try:
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / spec.name).write_bytes(spec.read_bytes())
            cfg_lines = ["CHECK_DEADLOCK FALSE", "SPECIFICATION Spec", f'CONSTANT Mutant = "{mutant}"']
            cfg_lines += [f"INVARIANT {rule}" for rule in invariants]
            cfg_lines += [f"PROPERTY {rule}" for rule in properties]
            (Path(tmp) / "check.cfg").write_text("\n".join(cfg_lines) + "\n")
            result = subprocess.run(
                [
                    java,
                    *jvm_flags,
                    f"-Djava.io.tmpdir={tmp}",
                    "-cp",
                    jar,
                    "tlc2.TLC",
                    "-workers",
                    str(workers),
                    "-metadir",
                    "states",
                    "-config",
                    "check.cfg",
                    spec.name,
                ],
                cwd=tmp,
                capture_output=True,
                text=True,
                timeout=120,
            )
    except OSError as error:
        return "error", f"Java could not start: {error}"
    except subprocess.TimeoutExpired:
        return "error", f"TLC ran longer than 120 seconds for {spec.name}."
    output = result.stdout + result.stderr
    if "Model checking completed. No error has been found." in output:
        return "holds", output
    if re.search(r"Invariant \w+ is violated|Temporal properties were violated", output):
        return "breaks", output
    return "error", output


def check_all_models(
    java: str,
    jar: str,
    runner=run_tlc_rules,
    single_runner=run_tlc,
    shard: tuple[int, int] | None = None,
):
    """Checks selected models in MODELS, batching Mutant=none rules per model into one TLC JVM."""
    single_jobs = []
    combined_specs = []
    for name in select_models(shard):
        cfg = MODELS[name]
        spec = cfg["spec"]
        rules = [(r, "INVARIANT") for r in cfg["invariants"]] + [
            (r, "PROPERTY") for r in cfg["properties"]
        ]
        if not cfg["findings_on_none"]:
            combined_specs.append((name, spec, cfg["invariants"], cfg["properties"], rules, "none"))
        else:
            for r, kind in rules:
                single_jobs.append((name, spec, r, kind, "none"))
        for mutant, mode in cfg["mutants"]:
            if mode == "all_hold":
                combined_specs.append((name, spec, cfg["invariants"], cfg["properties"], rules, mutant))
            elif mode.startswith("breaks:"):
                target_rule = mode.split(":", 1)[1]
                kind = "PROPERTY" if target_rule in cfg["properties"] else "INVARIANT"
                single_jobs.append((name, spec, target_rule, kind, mutant))

    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        combined_futures = [
            (
                name,
                spec,
                rules,
                mutant,
                pool.submit(runner, java, jar, spec, invariants, properties, mutant),
            )
            for name, spec, invariants, properties, rules, mutant in combined_specs
        ]
        single_futures = [
            (job, pool.submit(single_runner, java, jar, job[1], job[2], job[3], job[4]))
            for job in single_jobs
        ]

        fallback_entries = []
        for name, spec, rules, mutant, future in combined_futures:
            verdict, output = future.result()
            if verdict == "holds":
                fallback_entries.append(
                    ("ready", [(name, spec, rule, kind, mutant, "holds", output) for rule, kind in rules])
                )
            elif verdict == "error":
                first_rule, first_kind = rules[0]
                fallback_entries.append(
                    ("ready", [(name, spec, first_rule, first_kind, mutant, "error", output)])
                )
            else:
                jobs = [(name, spec, rule, kind, mutant) for rule, kind in rules]
                futs = [
                    (j, pool.submit(single_runner, java, jar, j[1], j[2], j[3], j[4]))
                    for j in jobs
                ]
                fallback_entries.append(("pending", futs))

        for entry_kind, payload in fallback_entries:
            if entry_kind == "ready":
                results.extend(payload)
            else:
                for j, f in payload:
                    results.append((*j, *f.result()))

        for job, future in single_futures:
            results.append((*job, *future.result()))
    return results


def short_trace(output: str) -> list[str]:
    steps = []
    for line in output.splitlines():
        m = STATE_RE.match(line)
        if m and m.group(2):
            steps.append(f"{m.group(1)}. {m.group(2)}")
        elif m:
            steps.append(line.strip())
    return steps


def full_trace(output: str) -> list[str]:
    lines: list[str] = []
    step: str | None = None
    record: list[str] = []

    def flush() -> None:
        if step is not None:
            body = " ".join(record).strip()
            lines.append(f"{step}: {body}" if body else step)

    for raw in output.splitlines():
        m = STATE_RE.match(raw)
        if m:
            flush()
            record = []
            if m.group(2):
                step = f"{m.group(1)}. {m.group(2)}"
            else:
                step = None
                lines.append(raw.strip())
            continue
        if step is not None:
            stripped = raw.strip()
            if not stripped or re.match(r"^\d+ states generated\b", stripped) or stripped.startswith(
                ("Finished ", "Model checking", "The depth", "The average")
            ):
                flush()
                step = None
                record = []
            else:
                record.append(stripped)
    flush()
    return lines


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--traces", action="store_true", help="print state values for every counterexample step")
    parser.add_argument("--summary-md", type=Path, help="append a Markdown verification summary table to this path")
    parser.add_argument("--shard", help="run only shard K/N of the models (for example 1/2)")
    args = parser.parse_args()

    try:
        shard = parse_shard(args.shard)
    except ValueError as error:
        parser.error(str(error))

    java, jar = load_tools()
    selected_models = select_models(shard)
    results = check_all_models(java, jar, shard=shard)

    unexpected = False
    summary_rows: list[str] = []
    for model_name in selected_models:
        cfg = MODELS[model_name]
        print(f"\n=== {model_name} ({cfg['spec'].name}) ===")
        states_printed = False
        distinct_states = "?"
        rules_ok = 0
        rules_total = len(cfg["invariants"]) + len(cfg["properties"])
        mutants_ok = 0
        mutants_total = len(cfg["mutants"])
        for name, _spec, rule, _kind, mutant, verdict, output in results:
            if name != model_name:
                continue
            if verdict == "error":
                print(f"ERROR      {rule} (Mutant={mutant}):\n{output}")
                return 2
            if mutant == "none":
                expected = "breaks" if rule in cfg["findings_on_none"] else "holds"
                tag = "finding" if verdict == "breaks" and expected == "breaks" else ("ok" if verdict == expected else "UNEXPECTED")
                if tag == "ok":
                    rules_ok += 1
            elif mutant == "fix_all":
                expected = "holds"
                tag = "ok (fix)" if verdict == "holds" else "UNEXPECTED"
            else:
                expected = "breaks"
                tag = "ok (mut)" if verdict == "breaks" else "UNEXPECTED"
                if tag == "ok (mut)":
                    mutants_ok += 1
            if tag == "UNEXPECTED":
                unexpected = True
            label = rule if mutant == "none" else f"{rule} [Mutant={mutant}]"
            print(f"{tag:<12}{label:<44}{verdict}")
            if verdict == "breaks" and (mutant == "none" or tag == "UNEXPECTED" or args.traces):
                if args.traces:
                    for line in full_trace(output):
                        print(f"            {line}")
                else:
                    print(f"            trace: {' -> '.join(short_trace(output))}")
            if not states_printed and verdict == "holds" and mutant == "none":
                m = DISTINCT_STATES_RE.search(output)
                if m:
                    distinct_states = m.group(1)
                    print(f"            state space (Mutant=none): {distinct_states} distinct states")
                    states_printed = True
        for name, _spec, rule, _kind, mutant, verdict, output in results:
            if name == model_name and mutant == "fix_all" and verdict == "holds":
                m = DISTINCT_STATES_RE.search(output)
                if m:
                    print(f"            state space (Mutant=fix_all): {m.group(1)} distinct states verified")
                    break
        summary_rows.append(
            f"| `{model_name}` (`{cfg['spec'].name}`) | {distinct_states} | {rules_ok}/{rules_total} | {mutants_ok}/{mutants_total} |"
        )

    if args.summary_md:
        shard_suffix = f" (shard {shard[0]}/{shard[1]})" if shard else ""
        with args.summary_md.open("a", encoding="utf-8") as fh:
            fh.write(f"\n### Paneru TLA+ models{shard_suffix}\n\n")
            fh.write("| Model | Distinct states | Rules | Mutants caught |\n")
            fh.write("| --- | ---: | ---: | ---: |\n")
            for row in summary_rows:
                fh.write(row + "\n")

    return 1 if unexpected else 0


if __name__ == "__main__":
    sys.exit(main())
