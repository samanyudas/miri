## Summary

Describe what changes and why. For a fix, describe the behavior before and after.

## Related issues

<!-- Use one reference per line.
Use `Refs #123` when this PR delivers the issue.
Use `Part of #123` for decisions, docs, or partial work.
Keep issues open for agent verification after merge under CONTRIBUTING.md#issue-lifecycle.
Use references rather than closing keywords such as Closes, Fixes, or Resolves, which bypass that verification. -->

## Before and after

<!-- UI changes need before/after images. Motion or timing needs a short video.
Capture only disposable windows with verify-miri `capture` and `record`.
Reference each image by filename in the table.
Put each video reference in a separate paragraph.
Use verify-miri upload --pr <number> --body-file <complete-description.md> <files> to publish with gh --attach.
Check the rendered attachments on GitHub.
Never commit the files. See docs/AI-CONTRIBUTIONS.md#capture-evidence.
Write "No visible change" when nobody can see or feel the change. -->

| Before | After |
| --- | --- |
|  |  |

## Verification

<!-- List the commands you ran and their results. Paste the failing output from before the change when it exists.
State what you could not test, such as hardware, a second display, or a manual permission grant. -->

### Acceptance evidence

<!-- Add one row for each acceptance criterion of the linked issue, in the issue's words.
Check names the test, command, or live action that proves the criterion.
Result is what you observed, such as a test name that passed or the frames from `query state`.
Evidence kind is one of: automated, observed live, Sam's hardware check.
Write "not yet" in Result for a criterion you could not check, and say why.
See docs/AI-CONTRIBUTIONS.md#capture-evidence for how to capture window evidence without showing the desktop. -->

| Criterion | Check | Result | Evidence kind |
| --- | --- | --- | --- |
|  |  |  |  |

- [ ] `make check` passes locally, or the skipped targets are named with the reason.
- [ ] Behavior that unit tests cannot show was checked end to end, and the observed output is above.
- [ ] `PROGRESS.md` reflects the state after this PR.

## Release

<!-- User-visible effect, in one sentence for the release notes. Write "none" for internal changes. -->
