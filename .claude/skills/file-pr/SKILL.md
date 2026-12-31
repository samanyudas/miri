---
name: file-pr
description: Open or update pull requests for Miri and its Paneru fork, including verified screenshots or video in descriptions and authorized comments.
---

# File a Miri or Paneru fork pull request

## Choose the repository

- For Miri app changes and engine pin updates, target `main` in [samanyudas/miri](https://github.com/samanyudas/miri).
- For engine changes, branch from and target `miri/v0.6.1` in [samanyudas/paneru](https://github.com/samanyudas/paneru).
  Pass `--repo samanyudas/paneru` to `gh pr` commands for the fork.
  When creating the PR, also pass `--base miri/v0.6.1` because the fork defaults to a different branch.
  The `testing` branch is for upstream contributions to `karinushka/paneru`.
  Follow the [engine contribution rules](../../../CONTRIBUTING.md#plan-the-change) and read `vendor/paneru/AGENTS.md` for engine checks.

After the fork PR merges, pin `vendor/paneru` to the merged commit in a separate Miri PR.
Link the fork PR and name the pinned commit in the Miri description.
Run `make compat` from the Miri root to check the pin.

## Prepare the PR

- Check whether the branch already has a PR.
  Update that PR if it exists.
- Review the full diff against the base branch.
  Keep the PR to one purpose.
- For Miri, follow [Verify](../../../CONTRIBUTING.md#verify) and [Open a pull request](../../../CONTRIBUTING.md#open-a-pull-request).
- Use the `leaving-pr-comments` skill before opening a PR or posting a comment.
- Write a conventional commit title that describes the outcome.
  Start with the problem and briefly explain the solution.
  Use the [Miri PR template](../../../.github/PULL_REQUEST_TEMPLATE.md) for Miri PRs.
  Put each issue reference on its own line.
  Use `Refs #N` for delivered work and `Part of #N` for partial or documentation-only work.
  In a fork PR, qualify Miri issue references, for example `Part of samanyudas/miri#N`.
- For a user-visible change, [update the changelog](../../../CONTRIBUTING.md#update-the-changelog).
- Report observed results, skipped checks and their reasons.
  Keep automated evidence separate from manual permission grants and hardware checks.
  End with the model and harness that made the changes.
- Check the title, description and attachments for private details.
  Open unfinished work as a draft and name what remains.

## Publish visual evidence

Follow [Capture evidence](../../../docs/AI-CONTRIBUTIONS.md#capture-evidence) with [verify-miri](../verify-miri/SKILL.md).
Use `capture` or `record` with disposable windows.
Inspect each file before upload.
Use the upload helper for all window evidence.
Never upload snapshots or commit PR-only media.

For UI changes, put the comparison in the PR description.
An authorized comment can use the same table.

```md
| Before | After |
| --- | --- |
| ![Before](./before.png) | ![After](./after.png) |
```

Use the actual capture filenames in the table.
For motion or timing changes, put each short video reference, such as `![](./before.mp4)`, in its own paragraph.
Identify both builds, the action and the observed difference.

Run the commands below from the Miri repository root.
Set `<repo>` to `samanyudas/miri` or `samanyudas/paneru` and use the PR number from that repository.
The helper defaults to `samanyudas/miri` even when the evidence shows an engine change.
The helper checks the captured bytes against each run manifest and publishes immediately with `gh --attach`.

- **Replace the description.** Start with the latest complete description and preserve existing text.
  Run `.claude/skills/verify-miri/scripts/verify-miri upload --repo <repo> --pr <N> --body-file <description.md> <before-path> <after-path>`.
- **Post a new comment.** Use only when authorized.
  Run `.claude/skills/verify-miri/scripts/verify-miri upload --repo <repo> --pr <N> --comment-file <comment.md> <before-path> <after-path>`.

Check the rendered attachments on GitHub before handoff.
If the command fails, inspect the PR before retrying because GitHub can publish partial results.
