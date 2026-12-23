# Proposal

## Why

The Admin editor still supports a mode that production never uses: no session, no Auth, its own Save and its own dirty state. 106 test constructions run that mode, including the admission matrix, so part of the suite checks behavior that operators never get. One legacy test even asserts the opposite of production. This is TASK-59, and it follows the reopening fix of TASK-58, now on `main`.

## What Changes

- The editor has one operating model. A session and the Auth owner are required to build it, and the session-less Save, dirty state, fields and target are removed.
- A caller must state the activation it acts for. Today a caller can omit it, and production silently refuses the request.
- The editor screen has one closing and authority policy, the one its route provides. The fallback that pops the page on its own is removed.
- The tests and shared harnesses move to the production model, with real Auth, activation, version tokens and Create UUIDs. Assertions that hold only in the legacy mode are replaced and listed in the PR.
- State that is always true, never read or written twice is removed or derived, such as the session's `ready`. The execution identity and result of each operation are kept in one place instead of two parallel fields per operation.
- The editor stays owned by the application. design.md explains why an owner per route is not adopted.

Operators see no change in behavior.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `command-execution-concurrency`: `Admin editor hydration cannot erase accepted work` says that a detail Load refuses to replace a dirty draft. Only the legacy mode refuses the Load. Production admits it and preserves the edits while the editor stays current and authorized, as `editor-session-state` already requires. Authority loss still discards them. The wording is aligned with that behavior.

## Impact

- `AdminSubmissionEditorViewModel`, `AdminEditorSession`, `AdminSubmissionEditorScreen` and the editor's registration in `lib/config/dependencies.dart`.
- Editor tests, the admission harness, the route and Sync harnesses, the shared repository fake, and one native integration test with its controlled transport.
- No change to dependencies, repositories, Auth, Edge Functions, database, routing or public submission.
