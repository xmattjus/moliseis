# Design

## Context

- **Public form.** The application-scoped `ContentSubmissionViewModel` (about 1,600 lines) serializes checkpoints, staged-asset mutations, Android lost-data recovery and submit attempts against one ObjectBox draft slot and a private staging directory under `getApplicationSupportDirectory`.
- **Admin editor.** `AdminDraftSession` (about 1,350 lines) persists account- and session-bound drafts, unresolved Save intents and upload/association receipts, and the Dashboard offers recovery of an interrupted picker request.
- **Picker.** `image_picker` 1.2 runs the Android picker in a separate activity. `retrieveLostData` returns the picked files after the activity is recreated, with paths and picker metadata only: nothing says which screen, account or editor launched the picker. Today only the public form calls it and imports the result whichever screen launched the picker; Admin never calls it.
- **Restoration.** The router and application already declare restoration scopes, and one screen uses `RestorationMixin`. The Admin Workspace runs its own `Navigator` without a restoration scope, rebuilt for every verified authority, and opens the editor with `Navigator.push`; after process death GoRouter restores `/admin` but not the editor.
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

The Public form route owns one ViewModel for itself and its Progress child. A confirmed discard or clean departure releases that owner. Reopening ordinarily allocates a fresh owner and submission identity. Cancelling exit keeps the live owner. The root router’s `onExit` resolves that route’s exact owner even though its context sits above the page. The route creates its owner from a fresh initial state or from one eligible Android snapshot; Progress borrows that same owner and cannot start its own restoration.

*Alternative considered:* keeping a single in-progress draft only for the public form. It keeps most of the machinery for one case and still leaves drafts that outlive accounts.

The existing application layer owns Auth, picker, navigation and Save. The open Admin editor owns only its current editing state and operation authority. Server replay and conditional Update stay governed by `admin-submission-save-idempotency`.

### Android restoration of the public form only

Keep the one pending Public Android picker snapshot in the application restoration scope above the root Navigator. It carries fields, image paths, form and picker ownership, and the bound account when present. Keep the existing root GoRouter Sync gate: it may redirect startup to `/sync?from=…` before the form exists. The qualified form route consumes the snapshot once, after Sync admits the target and Auth initialization can establish ownership. While Sync runs or requires retry, the snapshot stays available. A startup lost-data read can finish before Sync or Auth, but no editor or media intake starts while the gate is active. Scope eligibility to this startup restoration. Once startup routing settles outside Sync, including when Sync is skipped, only the matching restored Public form may claim the snapshot while it waits for Auth or lost data. Any other settled destination, such as Home after an invalid `from`, clears the snapshot and marker and discards the associated lost-data response even if it arrives later. Leaving the matching route before adoption also discards both. Ordinary picker completion and successful adoption clear the pending state.

Before launching a recoverable pick, the form records `pickerPending` and the current account ID or an explicit signed-out owner in the same snapshot. It waits for the end of the frame before launching and clears the marker on normal completion. Picker ownership does not create an account or bind the submission identity. At Android startup, including recreation of the Flutter root, acquire `retrieveLostData` once before a new picker launch can replace the prior result. Keep an eligible response in memory only until the restored Public destination can validate its marker and owner. If restoration has no valid marker or points elsewhere, discard the files. A qualified form uses the same intake rules as ordinary selection in `submission-image-upload`.

After Auth initialization, restoration compares the current account or signed-out state with the picker owner and, when present, the submission's bound account. An absent owner record is distinct from an explicitly signed-out owner. A mismatch discards state and returned files. Restoration only rebuilds the form and never admits upload or submit. If the bucket is missing or unreadable, the form opens empty, discards any returned files and shows a warning through the project's custom snack bar (`showSnackBar` with `SnackBarType.warning`), the same path the form already uses for oversized photos, asking the user to pick the images again.

The Android saved-state limit covers more than the form. Give the complete encoded Public snapshot a 64 KiB budget, including ownership, marker, fields and paths. Check the encoded size before writing it to the bucket. If it exceeds the budget, clear any stale snapshot and picker marker, keep the current editor in memory and warn before opening the picker that an Android interruption can lose all unsaved form work, including current fields and already selected images. The picker may still be used. The budget applies only to restoration. The device acceptance test must exercise cold restoration through the real root Sync redirect with a due sync, in addition to the direct restoration path.

*Alternative considered:* a temporary file holding the editor state during picking. It survives larger states but reintroduces local persistence and its cleanup.

### Admin is not restored

Admin never calls `retrieveLostData` and its routes are not restorable. If Android recreates the activity or ends the process while an Admin picker is open, the app comes back to `/admin`, verifies authority again and shows the Dashboard. Unsaved fields and the picked images are lost; the operator reopens the submission and repeats the work. The persisted picker request, its nonce and the Dashboard recovery card are removed.

*Alternative considered:* restoring the Admin editor through the Workspace Navigator. It needs a restorable private Navigator, a deferred restoration after asynchronous authority checks and an owner for the returned images, which is most of the machinery being removed.

### Picked images

Picked files stay where `image_picker` placed them, in the app cache, and are referenced by path while the editor is open. Uploads read them directly. A cache file removed by the system before preview or upload yields the existing unavailable-image or upload feedback, and the user can pick it again.

Public and Admin use `submission-image-upload` for eligibility, order, Cloudinary preparation and direct upload. They reuse the existing clients and keep separate final requests and recovery policies. Admin supplies the current remote association count to shared intake. An associated image is counted once. A new editor starts with zero remote associations from its own target identity. An existing editor needs the complete association count from its current qualified observation for the same account, activation and target. Missing or superseded capacity blocks further selection without truncating accepted work. The server still enforces the final capacity after concurrent changes. A Public remove callback qualifies its mounted consumer, editor, form identity, index and digest before admission. Deferred removal resolves the captured digest only in the captured form.

### Submission identity and retries

The public form creates a client submission identity when it opens and keeps it, including through restoration, until a successful submit resets the form. Before any upload preparation or final submit, including an image-free submit, it binds that identity in memory to the account resolved for the admitted attempt through the existing guest lifecycle. An explicit, otherwise-valid submission from the same form retains its key. Only the hardened server guarantees deduplication. An unknown final outcome still offers return to the same form from Progress without immediate retry or automatic replay. Returning keeps the same fields, images and key. If the account changed, upload and submit are refused. An ordinary reopen starts a new identity, so submitting again may create a duplicate. Process-restored idle Progress explains that the earlier send may have arrived and that sending again can duplicate it; it offers return without resending.

At accepted submit admission the form captures fields and reserves its position in the existing selection order synchronously. Finish image mutations already registered for the same form before freezing its ordered image list. Exclude later mutations. Only successfully accepted files enter the snapshot. The admitted attempt uses those captured fields and images without a checkpoint.

Admin keeps in memory, for the life of the editor, the Create UUID, the captured Save intent, the field version token of an Update and the upload and association receipts. A retry in the same editor replays the Create with the same UUID, skips confirmed uploads and associations, and resolves an ambiguous Update by read-back before any new write. A definitive rejection that identifies the receipt as unusable invalidates that receipt, so the next Save prepares the selected file again. A read-back confirms only the observed fields and token. Equality at the captured version leaves the old Update unresolved. Hydration preserves all unsaved fields, even when edited before a failed read and its retry. A fresh incompatible pending observation preserves local fields and displays the existing grouped comparison in memory. The operator can adopt the observed editable fields in memory or choose `Mantieni i miei campi` to accept only the qualifying observed version as the comparison baseline. Copy explains that a later Save can replace the shown remote fields. The choice performs no write; a separate Save captures the exact reviewed version and remains conditional. New edits, read admission or authority loss invalidate an unconsumed choice. An unresolved Update keeps its own recovery rules. A final observation blocks mutation while preserving its unresolved intent. Closing the editor drops everything; uploaded but unassociated images are left to orphan image cleanup.

### Legacy cleanup

Remove the four draft/staging entity declarations and regenerate the ObjectBox model with the repository's `build_runner` workflow. Verify the intended retired UIDs and stable IDs for surviving entities in the generated diff. ObjectBox applies entity removals when it opens the existing store with the generated model. See [ObjectBox Data Model Updates](https://docs.objectbox.io/advanced/data-model-updates) and [Meta Model, IDs, and UIDs](https://docs.objectbox.io/advanced/meta-model-ids-and-uids).

At startup remove only `content_submission/staged` and `admin_submission/staged` under the application support directory. Check each segment without following links and keep deletion inside the two owned roots. Missing roots count as clean. A failure is locally diagnosable without private paths, leaves normal startup usable and is retried on a later startup. Use an upgrade fixture containing the previous ObjectBox model and both staging trees; verify that drafts and files go away, other data survive and no content is uploaded or submitted.

## Risks / Trade-offs

- **Lost work when the app is closed.** → Exit decision inside the app.
- **Lost Admin work when Android kills the app during picking.** → Accepted for a few operators; the operator repeats the edit. Saving before adding images avoids it.
- **Marker not saved before the picker covers the app.** → The form waits for the end of the frame before launching; device verification covers it. Without the marker the images are discarded, never misattributed.
- **Duplicate after a lost response.** → The same key protects an otherwise-valid attempt only on the hardened server. Progress keeps the existing fail-closed policy. Restarting outside picker restoration starts a new key.
- **Restoration size limit.** → Check the encoded snapshot against the form's budget and warn before launching an unrecoverable selection.
- **Interrupted legacy file cleanup.** → Remaining work is retried on a subsequent startup; the editors never load legacy files.
- **Cache files evicted before upload.** → Existing per-image upload error and a new pick.
- **Large removal.** → Done in its own release, before the privacy changes, with device verification of the public picker path and of Admin images never reaching the public form.

## Migration Plan

1. Implement and verify the Public Android and upgrade paths. Release the in-memory editors and legacy cleanup. Operator communication is handled outside this change.
2. Close #67 with the OpenSpec v2 reconciliation, canonical sync and archive after implementation acceptance. Use `/opsx:sync` for the canonical reconciliation. Its retirement guard protects prose outside Purpose and Requirements, so reconcile the obsolete `Delivery Boundary` in the same closure before applying the retirement. Confirm that editor ownership, attribution and server replay remain specified before removing that prose and running `openspec archive remove-local-drafts`. Keep the published canonical spec intact during planning.
3. `lazy-guest-identity` was synced by #62. Once its remaining website prerequisite has been verified, its archival is metadata-only using `openspec archive lazy-guest-identity --skip-specs`. Do not reapply its historical deltas before or after #67.
4. Only after #67 is closed, rebase and update #59, #64, #65 and #66 against the reconciled canonical specs, then implement them. #64 keeps the open-editor retired-receipt retry; #59 keeps Auth deletion and recovery.

During canonical reconciliation in step 2, replace these existing Purpose paragraphs with the text below. OpenSpec v2 applies delta requirements but retains existing canonical Purpose text, so apply these three replacements directly as part of the accepted implementation's closure.

| Capability | Replacement Purpose |
| --- | --- |
| `admin-submission-editor` | Define the account-owned Admin editor, remote Save and conflict recovery within its open in-memory session, and navigation around admitted work. |
| `content-submission-navigation-lifecycle` | Define single-flight exit, external navigation and submission progress for the route-owned Public form. |
| `content-submission-submit-orchestration` | Define how a Public submit uses an immutable snapshot captured from the open form, uploads its images in order, and validates the server acknowledgement. |

Rollback is a corrective release; drafts dropped at upgrade cannot be recovered.
