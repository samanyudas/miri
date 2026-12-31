# Contributing to Miri

Miri is licensed under AGPL-3.0-or-later, and contributions are accepted under the same license.
Miri has no supported v1.0.0 release yet (pre-launch `v0.1.x` validation builds use Kelviq sandbox licensing), so check [PROGRESS.md](PROGRESS.md) and the open issues before you start.

## Set up

Follow the requirements and build steps in the [README](README.md#requirements).
Run `make setup` after every engine pin or toolchain change.
It also creates the **Miri Developer Local Signing** identity in its own keychain, so your Accessibility grant survives rebuilds.
Development builds are named Miri Developer with bundle identifier `io.github.samanyudas.miri.dev`, so they never replace an installed Miri release.
It reports each missing prerequisite with the command that fixes it.

## File an issue

File an issue only for a real need that you have evidence for.
Write the title as one plain sentence about what changes for the person using Miri.
Give every issue exactly one type label: `bug`, `enhancement`, `task`, or `decision`.
The [issue templates](.github/ISSUE_TEMPLATE) set the type label and list the required sections for each type.
When you file with `gh issue create`, write each required field label from the template as a `###` heading, such as `### Acceptance criteria`.

Each acceptance criterion states an observable result and how to check it.
Name the automated test, the `make` target, or the manual or hardware check from the [multi-monitor acceptance checklist](decisions/multi-monitor-acceptance-checklist.md).
If you cannot write acceptance criteria yet, file a `decision` issue for the open question, or ask Sam.

An agent files a bug-related issue only after it reproduces the problem on the surface a user sees.
The issue must include the exact runnable steps to reproduce, the build commit, and the observed failing output.
Do not file an unreproduced bug hypothesis from code reading or review as a `bug` or a `task`.
If the agent cannot reproduce the bug, it reports to Sam (or in the PR review) what it saw and what it tried, and it does not file the issue.
A feature names who asked for it, or the decision or issue it comes from.

## Take up an issue

Check the issue before you change code for it.

1. Read the issue and its comments with `gh issue view <number> --comments`.
2. Confirm that it meets [File an issue](#file-an-issue) and that you can check each acceptance criterion.
   If a criterion is missing or vague, comment with the gap and proposed criteria, add `needs-info`, and stop.
3. For a bug, reproduce it on the current `main` build, on the surface a user sees, before you change code.
   Comment with the build, the steps, and the observed result, and keep the failing output for the pull request.
   If the bug does not reproduce, comment with what you tried, add `needs-info`, and stop.
4. Map each acceptance criterion to the check that proves it.
   Add an automated test for each criterion that can have one, and name the manual or hardware check for each criterion that cannot.

Sam removes `needs-info` after answering, and the work continues from step 2.

## Plan the change

Discuss a substantial change in an issue first, using the task or feature template.
The issue states the outcome, acceptance criteria, and the verification level.
Read [release scope](decisions/release-scope.md) before you propose product behavior.
Some features are deliberately postponed or dropped.

Engine changes start on the fork's `miri/v0.6.1` branch in `samanyudas/paneru`.
Contribute compatibility fixes upstream where possible, then repin `vendor/paneru`.
Upgrade the engine one Paneru release tag at a time.

## Verify

Run `make check` before you open a pull request.
CI runs the same targets, so a local pass predicts a CI pass.
The pre-push hook that `make setup` installs runs `make pre-push`, the checks that finish in seconds, before every push.
First it rejects new commits that add a screen recording, or an image outside `assets/` and `Sources/`, unless Sam approved them.

| Target | What it proves |
| --- | --- |
| `make docs` | Relative links and heading anchors resolve, no em dash appears, and the agent map and handoff record are well formed. |
| `make harness-tests` | The docs check, the command guard, the CI skip rule, the pushed-media check, and the verification runners behave as documented. |
| `make shell`, `make actions` | Shell scripts and workflows pass ShellCheck and actionlint. |
| `make compat` | Declared macOS minimums agree, the Rust pin satisfies the engine, and the engine pin is published on the fork branch. |
| `make swift-lint`, `make engine-lint` | Swift formatting, rustfmt, and Clippy with warnings as errors. |
| `make strings` | Every interface text in `Sources` is localized where it stands, `Localization/Localizable.xcstrings` matches the strings the compiler extracts, and every string has a translation in each shipped language. |
| `make build`, `make test` | The signed app bundle builds, and the Swift and engine unit tests pass. |
| `make e2e` | The packaged app and engine run a real Accessibility observation through Launch Services, and with the Accessibility grant, the app recovers a stranded fixture window. |
| `make package` | Miri Developer packs into a DMG that mounts with valid signatures. |

Local Cargo development and test builds keep line numbers for backtraces.
To inspect variables in a debugger, run `CARGO_PROFILE_DEV_DEBUG=full make engine-test`.
Changing this setting recompiles the affected crates.

`make e2e` reports `observed-ungranted` on a Mac without the Accessibility grant, which is a pass.
It never establishes which permission entry controls the engine.
Proving permission attribution on a signed bundle requires manually toggling Miri in **System Settings > Privacy & Security** and comparing before-and-after checks.

For a focused test that reuses the local debug build, run `scripts/swift-debug.sh test --filter MiriCorePropertyTests`.
The helper keeps the same SDK and localization flags as `make strings`, `make build` and `make swift-test`.
A plain `swift test` can recompile unchanged files when these flags differ.

Interface text goes through the string catalog in `Localization/`.
Pass text to a `String` parameter as `String(localized: "...")`, because SwiftUI localizes only literals that it receives directly, such as in `Text("...")`.
Run `make strings-update` after you add or change interface text, and commit the catalog with the code.
A change that adds or edits interface text also adds its translation in every shipped language, in the same pull request.
Mark a translation that no native speaker has reviewed, such as a machine draft, as needing review.
[TRANSLATION.md](TRANSLATION.md) holds the glossary and says how to draft and review a translation.
Mark a literal that reads like text but is never shown, such as a file header, with `// Not interface text` on its line or the line above.
To see Miri in another language without changing the Mac's, run `verify-miri relaunch --language <code>` during a run.

Window behavior also needs hardware checks from the [multi-monitor acceptance checklist](decisions/multi-monitor-acceptance-checklist.md).
State which displays and arrangement you tested, and state what remains untested.

## Open a pull request

Use the [template](.github/PULL_REQUEST_TEMPLATE.md).
Write the title as a conventional commit in plain language, for example `fix(engine): stacked windows no longer go out of reach`.
Open unfinished work as a draft and name what is missing.
Leave version bumps to the maintainer.

Reference each issue on its own line.
Use `Refs` only when the pull request delivers what the issue asks for:

```text
Refs #123
```

Use `Part of` when the pull request only records decisions, changes documentation, or delivers part of the issue:

```text
Part of #124
```

These references link the pull request to the issue without changing its status.
Use issue references rather than GitHub closing keywords such as `Closes`, `Fixes`, or `Resolves`.
Closing keywords close the issue on merge before an agent verifies the landed change.

### Changes to existing checks

Tests, invariants, and proofs define what correct means, so a weaker one can let a broken change pass.
Keep a change to existing checks out of a refactoring or feature pull request, unless the new behavior requires it.
In the description, list each assertion, invariant, proof, or test condition that the pull request removes or loosens, and say why Miri no longer needs it.
If it removes or loosens none, a test cleanup says so.

The app's own checks need the same care.
When a change skips a check, reuses state, or trusts a cached value to save time, say which fact makes that safe, and put that fact in a test or a proof.

## Review and merge

Sam can read the diff and the verification evidence of any pull request.
Hardware-dependent behavior needs Sam's hardware result before merge.

An agent may merge a pull request once its CI checks pass and it meets the [definition of done](AGENTS.md#definition-of-done).
A change that people can see or feel needs its Before and After images or video in the description first.
If Sam asks to review a pull request first, wait for that review.
CodeRabbit posts a summary on each pull request.
Treat its findings as input, not as a review verdict.

## Issue lifecycle

Agents own issue verification and closure.
Implementation issues stay open until their changes have merged and an agent verifies every acceptance criterion on the landed code.
Investigation or decision issues can close once their required answer and evidence are recorded.
Neither a merged pull request nor a cross-reference proves completion.
GitHub Actions does not manage issue completion, and silence is never evidence of completion.

1. Read the issue's full acceptance criteria and the changes or answer that address them.
2. Record the verified artifact and, for code changes, the exact merged revision and applicable bundled engine pin.
3. Verify every criterion on that artifact.
   Follow the [evidence standards](docs/AI-CONTRIBUTIONS.md#evidence-standards) and the issue's required verification level.
   Window behavior needs the relevant native checks and any required [hardware checks](decisions/multi-monitor-acceptance-checklist.md).
   Record Sam's hardware results where required, and distinguish them from automated observations.
4. Post a concise issue comment with the verified artifact, applicable revisions, commands, observed results, evidence links, and remaining limits.
   If any criterion is incomplete, partial, or unverified, record the gaps and leave the issue open.
5. In the issue body, tick the checkbox of each criterion that the comment proves, with `gh issue edit <number> --body-file <file>`.
   Leave a criterion's box unticked while its evidence is missing or partial.
   Tick a box that another issue names, such as one on a parent issue, when its condition holds.
6. When evidence proves every criterion, close the issue with `gh issue close <number> --reason completed`.
7. Search [Known limitations](docs/limitations.md) for the issue number.
   Remove or narrow each entry that the verified fix clears, in a pull request.
   Keep the entry if the limitation remains, and add the gap that the issue comment records.

Close a verified issue without waiting for a release or reporter silence.
Release distribution acceptance, including installation and updates, remains separate from individual issue completion.
If an issue explicitly requires release distribution evidence, that criterion still needs verification before closure.
Sam continues to own releases.

The legacy labels `fixed (pending release)` and `please confirm close` record historical automation state, not completion proof.
During agent re-evaluation, remove either obsolete label if present, whether the issue stays open or closes.
Use `gh issue edit <number> --remove-label "<label>"` for each obsolete label present.

New issues start with `needs-triage`, and pull requests are not used as a triage surface.
Use these triage labels on GitHub issues (via `gh issue edit`):

- `needs-triage`: maintainer needs to evaluate this issue.
- `needs-info`: waiting for information, such as acceptance criteria or a reproduction.
- `ready-for-agent`: meets [File an issue](#file-an-issue) with checkable acceptance criteria and, for a bug, a recorded reproduction.
- `ready-for-human`: requires human implementation.
- `stuck`: blocked by something outside the tracker (such as unavailable hardware); comment with what it waits for and remove `stuck` when cleared.
- `wontfix`: will not be actioned.

## Update the changelog

[CHANGELOG.md](CHANGELOG.md) follows [Keep a Changelog 2.0.0](https://keepachangelog.com/en/2.0.0/) and is the source of the GitHub Release text and the notes in Miri's update window.
When a pull request changes something people can see or feel, add an entry under `Unreleased` in the same pull request.
Leave out internal work, such as refactors, tests, CI, and docs.
For an engine change, add the entry in the Miri pull request that pins it.

Write each entry as a bold headline with the pull request link, then one sentence that says what changed for the person using Miri:

```md
### Fixed

- **Floating windows stay floating after a restart** ([#745](https://github.com/samanyudas/miri/pull/745))
  Windows you float by hand no longer return to the tiled strip when Miri or its engine restarts.
```

- Use only these types, in this order: `Security`, `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`.
- Use `Fixed` when the old behavior was wrong, and `Changed` when it worked as intended.
- Start the sentence of a breaking change with `**Breaking:**`.
- When a fix repairs something that is still unreleased, update that entry instead of adding a new one.
- Add the pull request number after you open the pull request.

## Releases

Miri has no supported v1.0.0 release yet, though pre-launch `v0.1.x` validation builds are published on GitHub, Cloudflare R2, and `samanyudas/homebrew-tap` with Kelviq sandbox licensing.
The release path builds a Developer ID signed and notarized DMG with Sparkle 2 updates hosted on Cloudflare R2 and a Homebrew cask in `samanyudas/homebrew-tap`.
See [the release guide](docs/release.md) for prerequisites, credential owners, workflow steps, and remaining acceptance gaps.
Pushing a tag or publishing a release is Sam's decision, and the command guard blocks both for agents.

## Working with several agents

- Use one agent by default.
  Add agents only for a reason below.
- A fresh, read-only agent checks every change to engine behavior, recovery, permissions or licensing before merge.
  The agent that writes the code never edits the TLA+ rules that check it, as [Keep specs and code apart](AGENTS.md#keep-specs-and-code-apart) describes.
- Split work only when no two agents edit the same file.
  Engine work stays with one coding agent at a time, and one agent owns `Localizable.xcstrings`.
- A coordinating agent quotes Sam's decisions word for word in every brief.
- For a large change, give each reviewer one job: races and recovery, simplicity and scope, or what the user sees.

## Agent-assisted work

See [contributing with an agent](docs/AI-CONTRIBUTIONS.md).
Report security problems privately through [SECURITY.md](SECURITY.md).
