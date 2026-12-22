# Proposal

## Why

An administrator who leaves submission A while its candidate search or preview is still pending, and then opens submission B, gets an empty editor. B's detail is never requested, not even after A's work finishes. The same happens after an authority change that overtakes a mutation or a detail read. This is NF-01 in TASK-58, and it must be fixed before TASK-59 simplifies editor ownership.

Three smaller mismatches from the same audit mislead the operator or the maintainer: a message that promises a local draft that no longer exists (NF-02), an error that asks to reload a screen that has no reload command (NF-04), and a routing requirement that still promises durable recovery (NF-05).

## What Changes

- Opening an existing submission always leads to its own detail request, to a visible waiting state with a usable Back, or to an explicit failure. An editor that has not requested its detail never looks ready.
- While work from an earlier editor is still pending, the new editor waits and then loads automatically, at most once per opening. The earlier work keeps its reservation and its original settlement. Explicit Retry and reload stay available as today.
- If an assertion has stopped the shared editor, the new editor says so instead of waiting for work that has already ended.
- Work from an earlier editor no longer blocks Back in the new one. Today a pending mutation or detail read does.
- Back is allowed during the first detail load when nothing else blocks departure (NF-03).
- A detail read that has ended never keeps Back blocked. Today it does after an unexpected error, or when the operator types during a reload.
- The failed-verification message in the Admin area stops promising a local draft.
- The "no longer pending" moderation error tells the operator to return to the list and reopen the submission.
- The restart requirement in `canonical-app-routing` matches the in-memory contract of `editor-session-state`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `admin-submission-editor`: opening an existing submission has an explicit waiting state and at most one automatic detail request; a first load, a finished read and an earlier editor's work do not block departure; a rejected status transition gives a step the operator can take.
- `canonical-app-routing`: restart reaches Admin through a fresh presentation and recovers no private work; the failed-verification message promises no local draft.

## Impact

- `AdminSubmissionEditorRoute`: initial load and waiting presentation.
- `AdminSubmissionEditorViewModel`: departure eligibility, the end of a detail read, and a read-only signal that the owner has stopped. Operation admission is unchanged.
- `AdminEditorSession`: clears the pending mark of a detail read when that read ends.
- Copy in `AdminSubmissionEditorScreen` and `AdminWorkspaceScreen`.
- Workspace, editor and admission tests.
- No change to dependencies, repositories, Edge Functions, database or public navigation.
