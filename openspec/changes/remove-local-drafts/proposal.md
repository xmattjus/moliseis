# Proposal

## Why

Local draft persistence for the public form and the Admin editor drives most of the complexity in the app's submission paths: checkpoints, durable staging, persisted receipts, recovery cards and identity binding. Every privacy change built on top of it, such as `delete-guest-account-data` and `clean-up-orphan-images`, has to account for drafts that outlive sessions and accounts. Removing it before those changes are implemented shrinks both the app and their plans.

## What Changes

- **BREAKING** The public form and the Admin editor keep their work only in memory. Closing the editor or the app discards unsaved work; an exit decision with «Esci senza salvare» and «Annulla» protects it. «Salva ed esci» disappears.
- On Android, the editor that launched the image picker, public or Admin, is restored with its fields and selected images after the system recreates the activity or ends the process, and the images the picker returned are added. Restored state is applied only for the same account and session and never starts remote work.
- Picked images are no longer copied into durable private staging. Upload and association receipts live in memory, so an Admin Save retry in the same editor skips confirmed work.
- The public form keeps one client submission identity while open, so a retry after a lost response stays deduplicated; after a restart a new identity is used.
- The Admin Dashboard recovery card and the persisted picker request disappear.
- **BREAKING** At the first start of the new version, drafts and staged files left by earlier versions are deleted without being submitted.

## Capabilities

### New Capabilities

- `editor-session-state`: in-memory editor work, the exit decision, Android restoration around image picking for both editors, and the deletion of legacy drafts.

### Modified Capabilities

- `content-submission-draft-persistence`: removed.
- `admin-draft-persistence`: removed.
- `content-submission-local-asset-staging`: removed.
- `admin-local-asset-staging`: removed.
- `editor-picker-restoration`: Admin persisted recovery and the Dashboard recovery card removed.
- `content-submission-navigation-lifecycle`: checkpoint-based exit, external boundaries, durable submission transition and persisted finalization removed.
- `content-submission-submit-orchestration`: durable attempt and finalization retry removed.
- `admin-submission-editor`: local hydration, Save and Exit, local discard boundaries and local preservation on Auth loss removed.

## Impact

- Flutter: removal of the four ObjectBox draft and staged-asset entities, their repositories and mappers; a simpler `ContentSubmissionViewModel` and `AdminDraftSession`; Android state restoration for both editors; removal of the Dashboard recovery card; about 60 test files removed or rewritten.
- Users: unsaved drafts no longer survive closing the app. Operators must save Admin work before updating.
- Related plans: `delete-guest-account-data` drops the draft discard before the request; `clean-up-orphan-images` drops the Admin receipt retry and its release gate.
- No backend change: server idempotency and Admin save idempotency stay as they are.
