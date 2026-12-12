# Design

## Context

- **Public form.** `ContentSubmissionViewModel` (about 1,600 lines) serializes checkpoints, staged-asset mutations, Android lost-data recovery and submit attempts against one ObjectBox draft slot and a private staging directory under `getApplicationSupportDirectory`.
- **Admin editor.** `AdminDraftSession` (about 1,350 lines) persists account- and session-bound drafts, unresolved Save intents and upload/association receipts, and the Dashboard offers recovery of an interrupted picker request.
- **Picker.** `image_picker` 1.2 runs the Android picker in a separate activity. `retrieveLostData` returns the picked files after the activity is recreated, with paths and picker metadata only: nothing says which screen, account or editor launched the picker. Today only the public form calls it and imports the result whichever screen launched the picker; Admin never calls it.
- **Restoration.** The router already declares `restorationScopeId`, and one screen uses `RestorationMixin`. The Admin Workspace runs its own `Navigator` without a restoration scope, rebuilt for every verified authority, and opens the editor with `Navigator.push`; after process death GoRouter restores `/admin` but not the editor.
- **Server.** The hardened `submit-content` deduplicates by `(user_id, client_submission_id)`; Admin association replay deduplicates by exact receipt. Neither changes.

## Goals / Non-Goals

**Goals.**
- No local persistence of editor work, in either editor.
- The public form interrupted by the Android picker comes back with its work and the picked images.
- Picked images are imported only by the form that launched the picker.
- Fewer states for the privacy changes to handle.

**Non-Goals.**
- Recovering work after the user closes the app.
- Restoration on iOS, where the picker does not recreate the app.
- Restoring the Admin editor after activity recreation or process death. Few operators use it, and doing so would mean making the Workspace Navigator restorable and deferring restoration until authority is verified again.
- Changing server idempotency or the Admin moderation workflow.

## Decisions

### In-memory editors

Each editor holds its fields, its selected images as picker file references and, for Admin, its receipts in the ViewModel. Dirty state compares fields and the image list with the values at opening or at the last successful Save. Exit uses the shared unsaved-changes dialog with two choices.

*Alternative considered:* keeping a single in-progress draft only for the public form. It keeps most of the machinery for one case and still leaves drafts that outlive accounts.

The existing application layer owns Auth, picker, navigation and Save. The open Admin editor owns only its current editing state and operation authority. Server replay and conditional Update stay governed by `admin-submission-save-idempotency`.

### Android restoration of the public form only

The public form route becomes restorable and keeps fields, image references, the client submission identity and the identity bound to it in its restoration bucket, when already bound. Android saves the bucket in the activity's saved state, so it survives activity recreation and process death by the system, but not a user closing the app.

Before launching a recoverable pick, the form records `pickerPending` and the current account ID or an explicit signed-out owner in the same snapshot. It waits for the end of the frame before launching and clears the marker on normal completion. Picker ownership does not create an account or bind the submission identity. After restoration the form reads `retrieveLostData` once. It admits the result only with the restored marker and matching owner, using the same five-image limit and content deduplication as ordinary selection.

After Auth initialization, restoration compares the current account or signed-out state with the picker owner and, when present, the submission's bound account. An absent owner record is distinct from an explicitly signed-out owner. A mismatch discards state and returned files. Restoration only rebuilds the form and never admits upload or submit. If the bucket is missing or unreadable, the form opens empty, discards any returned files and shows a warning through the project's custom snack bar (`showSnackBar` with `SnackBarType.warning`), the same path the form already uses for oversized photos, asking the user to pick the images again.

The Android saved-state limit covers more than the form. Give the complete encoded Public snapshot a 64 KiB budget, including ownership, marker, fields and paths. Check the encoded size before writing it to the bucket. If it exceeds the budget, clear any stale snapshot and picker marker, keep the current editor in memory and warn before opening the picker that this selection cannot be recovered after interruption. The picker may still be used. The budget limits restoration only and does not change validation or submission limits.

*Alternative considered:* a temporary file holding the editor state during picking. It survives larger states but reintroduces local persistence and its cleanup.

### Admin is not restored

Admin never calls `retrieveLostData` and its routes are not restorable. If Android recreates the activity or ends the process while an Admin picker is open, the app comes back to `/admin`, verifies authority again and shows the Dashboard. Unsaved fields and the picked images are lost; the operator reopens the submission and repeats the work. The persisted picker request, its nonce and the Dashboard recovery card are removed.

*Alternative considered:* restoring the Admin editor through the Workspace Navigator. It needs a restorable private Navigator, a deferred restoration after asynchronous authority checks and an owner for the returned images, which is most of the machinery being removed.

### Picked images

Picked files stay where `image_picker` placed them, in the app cache, and are referenced by path while the editor is open. Uploads read them directly. A cache file removed by the system before upload makes that image fail with the existing upload error, and the user picks it again.

### Submission identity and retries

The public form creates a client submission identity when it opens and keeps it, including through restoration, until a successful submit resets the form. Before any upload preparation or final submit, including an image-free submit, it binds that identity in memory to the account resolved for the admitted attempt through the existing guest lifecycle. An explicit, otherwise-valid submission from the same form retains its key. Only the hardened server guarantees deduplication. An unknown final outcome still offers return to the same form from Progress without immediate retry or automatic replay. Returning keeps the same fields, images and key. If the account changed, upload and submit are refused. An ordinary reopen starts a new identity, so submitting again may create a duplicate.

At accepted submit admission the form captures fields and reserves its position in the existing selection order synchronously. Finish image mutations already registered for the same form before freezing its ordered image list. Exclude later mutations. Only successfully accepted files enter the snapshot. The admitted attempt uses those captured fields and images without a checkpoint.

Admin keeps in memory, for the life of the editor, the Create UUID, the captured Save intent, the field version token of an Update and the upload and association receipts. A retry in the same editor replays the Create with the same UUID, skips confirmed uploads and associations, and resolves an ambiguous Update by read-back before any new write. A definitive rejection that identifies the receipt as unusable invalidates that receipt, so the next Save prepares the selected file again. A read-back confirms only the observed fields and token. Equality at the captured version leaves the old Update unresolved. Hydration preserves all unsaved fields, even when edited before a failed read and its retry. A fresh incompatible observation reports a conflict and leaves the fields in place without offering the removed side-by-side comparison or adopting its write version. Recovery of a previously admitted ambiguous Update remains a separate flow. Closing the editor drops everything; uploaded but unassociated images are left to orphan image cleanup.

### Legacy cleanup

The four entities are removed from the ObjectBox model in the same release; ObjectBox drops their data when it opens the store with the new model. The legacy staging directories are not deleted by the app: nothing reads them any more, and no cleanup code or upgrade test is written. Few public users are likely to have a draft; operators are alerted after the update and clear the app's data by hand. Nothing is uploaded or submitted.

## Risks / Trade-offs

- **Lost work when the app is closed.** → Exit decision inside the app; release notes tell operators to save Admin work before updating.
- **Lost Admin work when Android kills the app during picking.** → Accepted for a few operators; the operator repeats the edit. Saving before adding images avoids it.
- **Marker not saved before the picker covers the app.** → The form waits for the end of the frame before launching; device verification covers it. Without the marker the images are discarded, never misattributed.
- **Duplicate after a lost response.** → The same key protects an otherwise-valid attempt only on the hardened server. Progress keeps the existing fail-closed policy. Restarting outside picker restoration starts a new key.
- **Restoration size limit.** → Check the encoded snapshot against the form's budget and warn before launching an unrecoverable selection.
- **Orphaned staging files on public devices.** → Rare and private to the app; removed when the user clears app data or uninstalls.
- **Cache files evicted before upload.** → Existing per-image upload error and a new pick.
- **Large removal.** → Done in its own release, before the privacy changes, with device verification of the public picker path and of Admin images never reaching the public form.

## Migration Plan

1. Release the version with in-memory editors, Android restoration of the public form and the ObjectBox model without draft entities. Release notes ask operators to save Admin drafts before updating and to clear the app's data afterwards.
2. Update `delete-guest-account-data` and `clean-up-orphan-images` to drop the parts that depended on local drafts, before implementing them.

Rollback is a corrective release; drafts dropped at upgrade cannot be recovered.
