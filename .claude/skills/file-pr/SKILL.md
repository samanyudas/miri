---
name: file-pr
description: Open or update a Miri pull request, including verified before and after screenshots or video in the description or an authorized comment.
---

# File a Miri pull request

## Prepare the PR

- Check whether the branch already has a PR.
  Update that PR if it exists.
- Review the full diff against the base branch.
  Keep the PR to one purpose.
- Follow [Verify](../../../CONTRIBUTING.md#verify) and [Open a pull request](../../../CONTRIBUTING.md#open-a-pull-request).
  Use the `leaving-pr-comments` skill before opening a PR or posting a comment.
- Write a conventional commit title that describes the outcome.
  Start the [PR description](../../../.github/PULL_REQUEST_TEMPLATE.md) with the problem and briefly explain the solution.
  Put each issue reference on its own line.
  Use `Refs #N` for delivered work and `Part of #N` for partial or documentation-only work.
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

Run the appropriate command from the repository root.
The helper checks the captured bytes against each run manifest and publishes immediately with `gh --attach`.

- **Replace the description.** Start with the latest complete description and preserve existing text.
  Run `.claude/skills/verify-miri/scripts/verify-miri upload --pr <N> --body-file <description.md> <before-path> <after-path>`.
- **Post a new comment.** Use only when authorized.
  Run `.claude/skills/verify-miri/scripts/verify-miri upload --pr <N> --comment-file <comment.md> <before-path> <after-path>`.

Check the rendered attachments on GitHub before handoff.
If the command fails, inspect the PR before retrying because GitHub can publish partial results.
