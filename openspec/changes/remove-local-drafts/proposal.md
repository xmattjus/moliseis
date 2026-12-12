# Proposal

## Why

Local draft persistence for the public form and the Admin editor drives most of the complexity in the app's submission paths: checkpoints, durable staging, persisted receipts, recovery cards and identity binding. Every privacy change built on top of it, such as `delete-guest-account-data` and `clean-up-orphan-images`, has to account for drafts that outlive sessions and accounts. Removing it before those changes are implemented shrinks both the app and their plans.

## What Changes

- **BREAKING** The public form and the Admin editor keep their work only in memory. Closing the editor or the app discards unsaved work; an exit decision with «Esci senza salvare» and «Annulla» protects it. «Salva ed esci» disappears.
- On Android, the public form is restored with its fields and selected images after the system recreates the activity or ends the process while its image picker is open. The returned images are added only if the form recorded, before launching the picker, that it was the one picking. A picker snapshot can cross the root Sync gate and is consumed by the new form instance only for its recorded owner, including a form opened while signed out. Restoration starts no remote work.
- **BREAKING** The Admin editor is not restored after activity recreation or process death: the app returns to the Dashboard and unsaved Admin work and picked images are lost. Admin never reads the picker's lost data.
- Picked images are no longer copied into durable private staging. The Admin Create UUID, Save intent, Update version token and receipts live in memory, so a retry in the same editor neither duplicates a Create nor repeats confirmed work.
- The Public form keeps one client submission identity bound in memory to its account. The hardened server deduplicates otherwise-valid requests with the same key. An ambiguous response still offers return to the form without immediate retry.
- The Admin Dashboard recovery card and the persisted picker request disappear.
- **BREAKING** The updated ObjectBox model drops legacy drafts and staging descriptors. The app removes both legacy staging directories on upgrade without uploading or submitting their contents.

## Capabilities

### New Capabilities

- `editor-session-state`: in-memory editor work, the exit decision, Android restoration of the public form around image picking, Admin Save outcomes within the open editor, and legacy draft cleanup.

- `submission-image-upload`: shared Public and Admin image intake, Cloudinary preparation and direct upload.

### Modified Capabilities

- `content-submission-draft-persistence`: removed.
- `admin-draft-persistence`: removed.
- `content-submission-local-asset-staging`: removed.
- `admin-local-asset-staging`: removed.
- `editor-picker-restoration`: Admin persisted recovery, the picker nonce and the Dashboard recovery card removed; Admin still performs no lost-media recovery.
- `content-submission-navigation-lifecycle`: checkpoint-based exit, external boundaries, durable submission transition and persisted finalization removed.
- `unsaved-changes-dialog`: the two editors share Discard and Exit and Cancel with copy for in-memory work.
- `content-submission-submit-orchestration`: durable attempt and finalization retry removed.
- `admin-submission-editor`: local hydration, Save and Exit, local discard boundaries, local preservation on Auth loss and durable Update recovery removed. Review of conflicting fields, Keep Local and subsequent versioned Save use the open editor's in-memory state.
- `command-execution-concurrency`: remove the Admin retirement checkpoint allowance while preserving private settlement of entered work.
- `guest-identity-lifecycle`: retain account binding with in-memory and picker-restored forms.
- `image-presentation`: apply local preview failure handling to live picker files, with reselection for unavailable files.
- `application-observability`: retain diagnostic isolation and connectivity handling on the surviving write and association paths.
- `session-replay-privacy`: retain the existing protection for private fields rendered by the picker-restored Public form.

## Impact

- Flutter: removal of the four ObjectBox draft and staged-asset entities, their repositories and mappers; a simpler `ContentSubmissionViewModel` and `AdminDraftSession`; Android state restoration for the public form; removal of the Dashboard recovery card; about 60 test files removed or rewritten.
- Users: unsaved drafts no longer survive closing the app. Operators must save Admin work before updating.
- Sequence: implement, verify and close #67 with its specs synced and its change archived before revising or implementing #59, #64, #65 or #66. Rebase and reconcile each related plan against the new canonical specs first. #59 removes the durable-draft discard dependency. #64 retains the in-memory invalidation of a rejected receipt and its open-editor destruction gate.
- No backend change: server idempotency and Admin save idempotency stay as they are.
