# Design

## Context

- **Public form.** `ContentSubmissionViewModel` (about 1,600 lines) serializes checkpoints, staged-asset mutations, Android lost-data recovery and submit attempts against one ObjectBox draft slot and a private staging directory under `getApplicationSupportDirectory`.
- **Admin editor.** `AdminDraftSession` (about 1,350 lines) persists account- and session-bound drafts, unresolved Save intents and upload/association receipts, and the Dashboard offers recovery of an interrupted picker request.
- **Picker.** `image_picker` 1.2 runs the Android picker in a separate activity. `retrieveLostData` returns the picked files after the activity is recreated; today only the public form calls it.
- **Restoration.** The router already declares `restorationScopeId`, and one screen uses `RestorationMixin`.
- **Server.** `submit-content` deduplicates by `client_submission_id`; Admin association replay deduplicates by exact receipt. Neither changes.

## Goals / Non-Goals

**Goals.**
- No local persistence of editor work, in either editor.
- An editor interrupted by the Android picker comes back with its work, in both editors.
- Fewer states for the privacy changes to handle.

**Non-Goals.**
- Recovering work after the user closes the app.
- Restoration on iOS, where the picker does not recreate the app.
- Changing server idempotency or the Admin moderation workflow.

## Decisions

### In-memory editors

Each editor holds its fields, its selected images as picker file references and, for Admin, its receipts in the ViewModel. Dirty state compares fields and the image list with the values at opening or at the last successful Save. Exit uses the shared unsaved-changes dialog with two choices.

*Alternative considered:* keeping a single in-progress draft only for the public form. It keeps most of the machinery for one case and still leaves drafts that outlive accounts.

### Android restoration through Flutter state restoration

Both editor routes become restorable and keep fields, image references, the account and session identifiers and the submission identity in their restoration bucket. Android saves the bucket in the activity's saved state, so it survives activity recreation and process death by the system, but not a user closing the app. After restoration the editor calls `retrieveLostData` once and adds the returned files to the restored image list. Admin uses the same call; the persisted Admin picker request, its nonce and the Dashboard recovery card are removed.

Only one editor can launch the picker at a time, so the returned files belong to the editor on top of the restored route stack; no other screen calls `retrieveLostData`.

Restored state is applied only if the current account and session match the stored identifiers; otherwise state and returned files are dropped. Restoration only rebuilds the editor and never admits Save, submit or upload.

The Android saved state has a size limit of about 1 MB. Restoration data stays small: image references are paths, and the rich description is the largest field. If writing or reading the bucket fails, the editor opens without it and shows a notice.

*Alternative considered:* a temporary file holding the editor state during picking. It survives larger states but reintroduces local persistence and its cleanup.

### Picked images

Picked files stay where `image_picker` placed them, in the app cache, and are referenced by path while the editor is open. Uploads read them directly. A cache file removed by the system before upload makes that image fail with the existing upload error, and the user picks it again.

### Submission identity and retries

The public form creates a client submission identity when it opens and keeps it, including through restoration, until a successful submit resets the form. A retry after a lost response in the same form is deduplicated. After a restart the identity is new, so a resubmission may create a duplicate, accepted as rare.

Admin keeps receipts in memory. A retry in the same editor skips confirmed uploads and associations; closing the editor drops them, and uploaded but unassociated images are left to orphan image cleanup.

### Legacy cleanup

At the first start of the new version, the app deletes the four ObjectBox entity types' rows and both staging directories, then removes the entities from the ObjectBox model. Nothing is uploaded or submitted.

## Risks / Trade-offs

- **Lost work when the app is closed.** → Exit decision inside the app; release notes tell operators to save Admin work before updating.
- **Duplicate after a restart following a lost response.** → Rare; server idempotency still covers retries in the same form.
- **Restoration size limit.** → Small payload; explicit notice when state cannot be restored.
- **Cache files evicted before upload.** → Existing per-image upload error and a new pick.
- **Large removal.** → Done in its own release, before the privacy changes, with device verification of both picker paths.

## Migration Plan

1. Release the version with in-memory editors, Android restoration and legacy cleanup. Release notes ask operators to save Admin drafts before updating.
2. Update `delete-guest-account-data` and `clean-up-orphan-images` to drop the parts that depended on local drafts, before implementing them.

Rollback is a corrective release; drafts deleted at upgrade cannot be recovered.
