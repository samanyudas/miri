# Agent instructions

Miri is a native macOS scrolling window manager (`Miri Developer`, `io.github.samanyudas.miri.dev`) with a bundled Paneru-based engine.
Read this map first, then the linked document for the area you touch.

## A note from Sam

I like ambitious ideas, simple systems, and software that feels obvious.
Do not preserve complexity just because it already exists.
Do not introduce machinery because it looks architecturally impressive.
Understand the real constraint, then fight for the smallest model that makes the correct behavior unsurprising.

Channel both "measure twice, cut once" and "yagni".
Fight scope creep.
Honor the developer's intent, minimally and realistically.

Think of the instructions below less as "hard rules", more as "good defaults".
The developer's preferences should be able to override anything here.

## Session handoff

1. Read **Objective**, **Next**, and **Blockers** in [PROGRESS.md](PROGRESS.md).
   The Claude Code SessionStart hook prints these sections.
   Check **Done** and **Last verification** for prior work on your task before you repeat it.
2. Before you stop, update `PROGRESS.md`, commit or list every change, and delete temporary files.

## Non-obvious locations and ownership

| Path | Role / gotcha |
| --- | --- |
| `Sources/AXFixture/` | Harmless window that selftests read and move. |
| `vendor/paneru/` | Engine submodule pinned on `samanyudas/paneru` branch `miri/v0.6.1`. Start fork PRs from `miri/v0.6.1` (`testing` in `vendor/paneru/AGENTS.md` is only for upstream `karinushka/paneru` PRs). |
| `verification/` | TLA+ models checked via `.claude/skills/verify-engine-lifecycle/`, `.claude/skills/verify-license-manager/`, and `.claude/skills/verify-paneru-invariants/`. |
| `docs/acceptance-ledger.md` | Recorded result of every acceptance check. |
| `docs/limitations.md` | Confirmed limitations with evidence; add when confirmed, remove when verified fixed. |
| `GLOSSARY.md` | Domain vocabulary; use its terms. |

Each fact has one owner: GitHub Issues own tasks and specs, `decisions/` owns product behavior, `docs/adr/` owns architecture, and `PROGRESS.md` holds only in-flight state.
Read `decisions/release-scope.md` before planning or building a feature.
If your change contradicts an ADR, state it explicitly instead of overriding it.

## Plan big tasks first

- A task is big if Sam says so, if it needs more than one PR, if it changes both the app and the engine, or if it adds a feature whose behavior Sam has not decided.
- Before writing code for a big task, ask Sam: "Do we break this down or not?"
  Include a recommendation and a short proposed split.
- Settle the open decisions and agree the plan with Sam.
  Then build one piece at a time.
- If a small task outgrows its plan, stop and ask the same question.
- In a full send, do not wait for an answer.
  Split the task, write the plan down, and build only what Sam asked for.
  Leave anything extra for Sam to decide.

## Keep specs and code apart

Follow this for every change to behavior that the TLA+ models in `verification/` check, or that needs a new model.

- The parent agent only coordinates: it writes no code and no TLA+.
  It starts a spec agent and a separate coding agent, each in its own worktree, preferably from different model families.
- The spec agent writes the TLA+ rules from Sam's decisions before coding starts.
- The coding agent must not edit `verification/`, `scripts/verify-*.py`, `scripts/tlc_runner.py`, or the `verify-engine-lifecycle`, `verify-license-manager` and `verify-paneru-invariants` skills, including `sync-commit`.
  The parent agent rejects any coding branch that does.
- After coding, a fresh spec agent checks that the model matches the code.
- Only Sam can approve weakening or deleting a rule.

Read [Working with several agents](CONTRIBUTING.md#working-with-several-agents) before you start another agent.

## Commands

| Command | Runs |
| --- | --- |
| `make setup` | Engine checkout, pre-push hook, pinned Rust, local signing identity, prerequisite report. |
| `make pre-push` | `make lint`, Swift formatting, and engine formatting (run by the pre-push hook). |
| `make lint` | Docs links/style, harness tests, ShellCheck, actionlint, version compatibility (works on Linux). |
| `make native` | Swift/engine lint, build, unit tests, e2e selftests, DMG packaging (needs macOS 27 arm64). |
| `make check` | `make lint` + `make native` (gate before a PR). |
| `make build`, `make test`, `make e2e`, `make package` | Individual `make native` stages (`make test` = `make swift-test` + `make engine-test`). |
| `make format` | Formats Swift sources with `.swift-format`. |
| `make verify` | Runs all TLA+ model checks (`verify-engine-lifecycle`, `verify-license-manager`, `verify-paneru-invariants`). |
| `make verify-engine-lifecycle` | Model-checks engine start, stop, restart, and quit. |
| `make verify-license-manager` | Model-checks LicenseManager async validation, activation caching, revocation cleanup, and offline lease gating. |
| `make verify-paneru-invariants` | Model-checks Paneru focus history, async window writer, capture access, resize-cover morph, swipe/settling, virtual desktops, overview desktop bar, and gesture routing invariants (8 models). |
| `make verify-kani` | Runs bounded Kani/CBMC pure-math proofs for `binpack_heights` and `ColumnSizing` in `vendor/paneru/crates/paneru-types/src/types/layout_math.rs`. |

[Coordinate checks](docs/AI-CONTRIBUTIONS.md#coordinate-checks) when agents share a Mac.
Run `cargo` from the repo root (including engine checks from `vendor/paneru/AGENTS.md`) so `rust-toolchain.toml` and `.cargo/config.toml` apply.
Fix pre-push hook failures instead of skipping them.
Before any step that touches the real desktop (including `make e2e`), take the [live-test lock](docs/AI-CONTRIBUTIONS.md#take-the-live-test-lock).

## Issues and pull requests

- Follow [File an issue](CONTRIBUTING.md#file-an-issue) (one type label: `bug`, `enhancement`, `task`, or `decision`, all template sections, plain-sentence title; reproduce bugs on the user surface first) and [Take up an issue](CONTRIBUTING.md#take-up-an-issue) (confirm you can check every acceptance criterion and reproduce bugs on `main` before editing; otherwise comment, add `needs-info`, and stop).
- Use the repository's [file-pr skill](.claude/skills/file-pr/SKILL.md) for Miri and Paneru fork PRs.
- PRs: conventional commit titles in plain language, problem-first body ending with the model and harness, one request per PR, `Refs #N` for delivered issues (not `Closes`/`Fixes`/`Resolves`) and `Part of #N` for partial or docs-only PRs.
  UI changes need before/after screenshots of disposable windows.
  Motion changes need a short video.
  Follow [Capture evidence](docs/AI-CONTRIBUTIONS.md#capture-evidence) before handoff.
  Use `verify-miri upload --repo <owner/repo> --pr <N> --body-file <complete-description.md> <files>` to publish the description with `gh --attach`.
  For the engine fork, pass `--repo samanyudas/paneru`.
  Verify the attachments on GitHub.
  Never commit PR-only media.

## Definition of done

- Acceptance criteria hold on the real artifact, `make check` passes (or skipped targets are named with reasons), bug fixes include before/after output, `PROGRESS.md` is updated, and completed issues follow the [issue lifecycle](CONTRIBUTING.md#issue-lifecycle) (tick criteria checkboxes before closing).
- Keep automated observations, manual permission grants, and hardware checks separate in reports.

## Hard boundaries

`.claude/hooks/guard-command.py` (Claude Code) and `.agents/hooks/guard-command.py` (Antigravity) block these, and all other agents must honor them without workarounds:

- No pushing to or deleting `main`, force pushing (`--force`, `-f`, or `+refspec`; `--force-with-lease` is allowed on your own feature branch, never on `main` or shared branches), `--no-verify`, or pushing tags.
- No `gh pr merge --admin`, release changes, or repository setting changes (Sam releases).
- No `git reset --hard` or `git clean -f`.
- No `tccutil reset` or `defaults write` (Miri never changes privacy permissions or macOS settings).
- No committing screen recordings anywhere or images outside `assets/` and `Sources/` without a `Media-approved-by: Sam` trailer after Sam approves those exact files.

If you need any of these, stop and ask Sam.

## Writing rules

- Never use the em dash character (`make docs` rejects it).
- Put each sentence on its own line in Markdown.
- Never edit generated files by hand.
- Add user-visible changes to `CHANGELOG.md` by hand, as described in [Update the changelog](CONTRIBUTING.md#update-the-changelog).
  Sam approved this exception to his global rule against editing `CHANGELOG.md`.

## Deeper docs

- [CONTRIBUTING.md](CONTRIBUTING.md) - workflow, review/merge, issue lifecycle, and triage labels.
- [docs/AI-CONTRIBUTIONS.md](docs/AI-CONTRIBUTIONS.md) - evidence standards and live-test lock.
